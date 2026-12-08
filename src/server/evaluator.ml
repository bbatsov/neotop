type outcome = Ok | Failed | Interrupted

let broke = ref false

(* Only while this is set does an interrupt raise [Sys.Break]. Anywhere
   else it would cut short the server's own work, a response half written
   say, so there it only sets [broke]. *)
let interruptible = ref false

let interrupt () =
  broke := true;
  if !interruptible then raise Sys.Break

let clear_interrupt () = broke := false

let interruptibly f =
  match
    interruptible := true;
    f ()
  with
  | v ->
      interruptible := false;
      v
  | exception e ->
      interruptible := false;
      raise e
let toplevel_name = "//toplevel//"
let buf = Buffer.create 1024
let ppf = Format.formatter_of_buffer buf

let take () =
  Format.pp_print_flush ppf ();
  let s = Buffer.contents buf in
  Buffer.clear buf;
  s

let print env pp x =
  Printtyp.wrap_printing_env ~error:false env @@ fun () ->
  let b = Buffer.create 128 in
  let f = Format.formatter_of_buffer b in
  Format.pp_set_margin f 1_000_000;
  pp f x;
  Format.pp_print_flush f ();
  Buffer.contents b

(* What #reload fails with: an error of its own, so that the evaluation
   counts as failed. dune has said what's wrong by then. *)
exception Reload_failed

let report exn =
  try
    match exn with
    | Reload_failed -> Format.fprintf ppf "Error: dune couldn't build the project.@."
    | _ -> Location.report_exception ppf exn
  with _ -> Format.fprintf ppf "Exception: %s@." (Printexc.to_string exn)

let init ~include_dirs =
  Sys.interactive := true;
  Clflags.include_dirs := List.rev_append include_dirs !Clflags.include_dirs;
  Toploop.set_paths ();
  Toploop.initialize_toplevel_env ();
  (* What topfind's own script does, plus the libraries the server links,
     which [#require] must not load a second time. *)
  Topfind.add_predicates [ "byte"; "toploop"; "mt"; "mt_posix" ];
  List.iter
    (fun pkg -> try Topfind.don't_load_deeply [ pkg ] with _ -> ())
    [ "unix"; "threads.posix"; "compiler-libs.toplevel"; "findlib" ]

(* The attributes of the values phrases bound, by name. The doc comment is
   among them, and the environment doesn't keep it. *)
let attributes : (string, Parsetree.attributes) Hashtbl.t = Hashtbl.create 64

let record = function
  | Parsetree.Ptop_dir _ -> ()
  | Ptop_def items ->
      List.iter
        (fun (item : Parsetree.structure_item) ->
          match item.pstr_desc with
          | Pstr_value (_, bindings) ->
              List.iter
                (fun (vb : Parsetree.value_binding) ->
                  match vb.pvb_pat.ppat_desc with
                  | Ppat_var name | Ppat_constraint ({ ppat_desc = Ppat_var name; _ }, _) ->
                      Hashtbl.replace attributes name.txt vb.pvb_attributes
                  | _ -> ())
                bindings
          | _ -> ())
        items

let setup_lexbuf name code =
  let lb = Lexing.from_string code in
  Location.init lb name;
  Location.input_name := name;
  Location.input_lexbuf := Some lb;
  lb

(* Runs phrases for what they do, showing only what goes wrong. *)
let use_silently input =
  (try ignore (interruptibly (fun () -> Toploop.use_silently ppf input))
   with Sys.Break -> () | e -> report e);
  Capture.drain ();
  Capture.log (take ())

(* -open, done as a phrase once the packages and the project are loaded,
   so that it can name a module of theirs. Says whether it worked, having
   said what's wrong. *)
let open_modules modules =
  let ok =
    List.for_all
      (fun m ->
        try interruptibly (fun () -> Toploop.use_silently ppf (Toploop.String ("open " ^ m ^ ";;")))
        with Sys.Break -> false | e -> report e; false)
      modules
  in
  Capture.drain ();
  Capture.log (take ());
  ok

let load_init_file which =
  let exists f = if Sys.file_exists f then Some f else None in
  let home f = Option.bind (Sys.getenv_opt "HOME") (fun h -> exists (Filename.concat h f)) in
  let xdg () =
    match Sys.getenv_opt "XDG_CONFIG_HOME" with
    | Some dir when dir <> "" -> exists (Filename.concat dir "ocaml/init.ml")
    | _ -> home ".config/ocaml/init.ml"
  in
  let first fs = List.find_map (fun f -> f ()) fs in
  let file =
    match which with
    | `None -> None
    | `File f -> Some f
    | `Default ->
        first [ (fun () -> exists ".ocamlinit"); xdg; (fun () -> home ".ocamlinit") ]
  in
  Option.iter (fun f -> use_silently (Toploop.File f)) file

(* Libraries the server links. Loading one again would give the toplevel
   a second copy of its own state. *)
let linked = [ "stdlib"; "unix"; "threads"; "findlib"; "findlib_top"; "ocamlcommon"; "ocamlbytecomp"; "ocamltoplevel" ]

let load_dune_project () =
  let ch = Unix.open_process_args_in "dune" [| "dune"; "ocaml"; "top" |] in
  let directives = In_channel.input_lines ch in
  match Unix.close_process_in ch with
  | Unix.WEXITED 0 ->
      (* A library that's loaded again may have another interface by now,
         and the toplevel would hold the one it read against it. *)
      Env.reset_cache ();
      let wanted line =
        not
          (String.starts_with ~prefix:"#load" line
          && List.exists (fun lib -> String.ends_with ~suffix:("/" ^ lib ^ ".cma\";;") line) linked)
      in
      use_silently (Toploop.String (String.concat "\n" (List.filter wanted directives)));
      true
  | _ -> false

let () =
  Toploop.add_directive "reload"
    (Toploop.Directive_none (fun () -> if not (load_dune_project ()) then raise Reload_failed))
    {
      section = "Loading code";
      doc = "Build the dune project in this directory and load its libraries, again after a change.";
    }

type location = { start : int; stop : int; line : int; column : int }

(* Where in the code an error is, when it's one the compiler places. *)
let location_of name exn =
  match Location.error_of_exn exn with
  | Some (`Ok { main = { loc; _ }; _ }) when (not loc.loc_ghost) && loc.loc_start.pos_fname = name ->
      let start = loc.loc_start in
      Some
        {
          start = start.pos_cnum;
          stop = loc.loc_end.pos_cnum;
          line = start.pos_lnum;
          column = start.pos_cnum - start.pos_bol;
        }
  | _ | (exception _) -> None

(* Loads findlib packages, as #require would. Says whether it worked. *)
let require packages =
  packages = []
  ||
  (* Without what #require says about every directory and file. *)
  let log = !Topfind.log in
  Topfind.log := ignore;
  Fun.protect ~finally:(fun () -> Topfind.log := log) @@ fun () ->
  try
    interruptibly (fun () -> Topfind.load_deeply packages);
    true
  with
  | Sys.Break -> false
  | Fl_package_base.No_such_package (package, _) ->
      Capture.log (Printf.sprintf "neotop-server: there's no package %s\n" package);
      false
  | e ->
      report e;
      Capture.drain ();
      Capture.log (take ());
      false

let eval ?(name = toplevel_name) ~on_value ~on_error code =
  let failed_at = ref None in
  let emit ok =
    Capture.drain ();
    let s = take () in
    if s <> "" then if ok then on_value s else on_error !failed_at s
  in
  try
    Location.reset ();
    let lb = setup_lexbuf name code in
    match interruptibly (fun () -> !Toploop.parse_use_file lb) with
    | exception (Sys.Break as e) -> raise e
    | exception e ->
        report e;
        failed_at := location_of name e;
        emit false;
        Failed
    | phrases ->
        let rec run = function
          | [] -> Ok
          | _ :: _ when !broke ->
              (* Interrupted between two phrases, where nothing raises. *)
              on_error None "Interrupted.\n";
              Interrupted
          | phrase :: rest ->
              let snapshot = Btype.snapshot () in
              (* Location puts a blank line before every message after the
                 first, until it's told a new phrase has started. *)
              Location.reset ();
              let ok =
                try
                  let phrase, ok =
                    interruptibly (fun () ->
                        let phrase = Toploop.preprocess_phrase ppf phrase in
                        Env.reset_cache_toplevel ();
                        (phrase, Toploop.execute_phrase true ppf phrase))
                  in
                  if ok then record phrase;
                  ok
                with
                | Sys.Break as e -> raise e
                | Compenv.Exit_with_status status ->
                    (* What #quit raises. *)
                    exit status
                | e ->
                    Btype.backtrack snapshot;
                    report e;
                    failed_at := location_of name e;
                    false
              in
              emit ok;
              if !broke then Interrupted else if ok then run rest else Failed
        in
        run phrases
  with Sys.Break ->
    (try emit false with Sys.Break -> ());
    Interrupted

let type_of code =
  let snapshot = Btype.snapshot () in
  try
    Location.reset ();
    let lb = setup_lexbuf toplevel_name code in
    let env = !Toploop.toplevel_env in
    let expr = Typecore.type_expression env (Parse.expression lb) in
    Result.Ok (print env Printtyp.type_scheme expr.exp_type)
  with
  | Sys.Break as e -> raise e
  | e ->
      Btype.backtrack snapshot;
      report e;
      Result.Error (take ())
