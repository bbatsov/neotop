(* The command line. *)

open Neotop_nrepl

let usage =
  {|neotop [OPTIONS]              the REPL, on a toplevel of its own
neotop COMMAND [OPTIONS] [ARG]

Commands, which talk to the server .nrepl-port names:
  eval CODE | -        evaluate the phrases in CODE, or on standard input
  load FILE            evaluate a file's phrases
  type EXPR            the type of an expression, without evaluating it
  doc NAME             the signature, doc comment and location of a name
  complete PREFIX      what PREFIX completes to
  reload               build the dune project and load its libraries again
  interrupt            stop the evaluation that's running
  server               start a server that stays up, and write .nrepl-port

Options:
  -p, --port PORT      the server to talk to, or for server to listen on
  --format text|json   how the commands print, text by default
  --timeout SECONDS    interrupt an evaluation that takes longer
  --dune               load the dune project's libraries, as dune utop does
  -require PACKAGE     load a findlib package, as #require does

And of ocaml's own, for the REPL and server:
  -I DIR, -init FILE, -noinit, -open MODULE, -ppx COMMAND, -w LIST,
  -warn-error LIST, -rectypes, -principal, -strict-sequence, -strict-formats,
  -short-paths, -nolabels, -no-app-funct, -unsafe
  --version, --help

Exit status: 0, 1 when the code failed or nothing was found, 2 for a bad
command line, 3 with no server to talk to, 124 for a timeout.|}

type options = {
  mutable port : int option;
  mutable json : bool;
  mutable timeout : float option;
  mutable server_args : string list;  (** In reverse. *)
  mutable args : string list;  (** In reverse. *)
}

let bad_usage message =
  Printf.eprintf "neotop: %s\nTry neotop --help.\n" message;
  exit 2

let parse argv =
  let o = { port = None; json = false; timeout = None; server_args = []; args = [] } in
  let number name f s = match f s with Some n -> n | None -> bad_usage (name ^ " takes a number") in
  let rec go = function
    | [] -> ()
    | ("-p" | "--port") :: n :: rest ->
        o.port <- Some (number "--port" int_of_string_opt n);
        go rest
    | "--format" :: "json" :: rest -> o.json <- true; go rest
    | "--format" :: "text" :: rest -> o.json <- false; go rest
    | "--format" :: _ -> bad_usage "--format takes text or json"
    | "--timeout" :: n :: rest ->
        o.timeout <- Some (number "--timeout" float_of_string_opt n);
        go rest
    | (("-I" | "-init" | "-open" | "-ppx" | "-w" | "-warn-error" | "-require") as flag) :: value :: rest ->
        o.server_args <- value :: flag :: o.server_args;
        go rest
    | (( "-noinit" | "--dune" | "-rectypes" | "-principal" | "-strict-sequence" | "-strict-formats"
       | "-short-paths" | "-nolabels" | "-no-app-funct" | "-unsafe" ) as flag)
      :: rest ->
        o.server_args <- flag :: o.server_args;
        go rest
    | ("-p" | "--port" | "--timeout" | "-I" | "-init" | "-open" | "-ppx" | "-w" | "-warn-error" | "-require") :: [] ->
        bad_usage "missing value for the last option"
    | ("--help" | "-help" | "-h") :: _ -> print_endline usage; exit 0
    | ("--version" | "-version") :: _ ->
        Printf.printf "neotop %s\n" Version.neotop;
        exit 0
    | "-" :: rest -> o.args <- "-" :: o.args; go rest
    | "--" :: rest -> o.args <- List.rev_append rest o.args
    | arg :: _ when String.length arg > 1 && arg.[0] = '-' -> bad_usage ("unknown option " ^ arg)
    | arg :: rest -> o.args <- arg :: o.args; go rest
  in
  go argv;
  o

let connect o =
  let port =
    match o.port with
    | Some _ as p -> p
    | None -> Discovery.find_port ()
  in
  match port with
  | None ->
      prerr_endline "neotop: no server here. Start one with: neotop server";
      exit 3
  | Some port -> (
      try Client.connect port
      with Unix.Unix_error (e, _, _) ->
        Printf.eprintf "neotop: no server on port %d (%s)\n" port (Unix.error_message e);
        exit 3)

let one_arg o what =
  match o.args with
  | [ arg ] -> arg
  | [] -> bad_usage ("missing " ^ what)
  | _ -> bad_usage ("too many arguments, expected " ^ what)

let evaluate ?(input = true) o op fields =
  let client = connect o in
  let out = Buffer.create 256 and err = Buffer.create 256 in
  let print_out s = print_string s; flush stdout in
  let print_err s = flush stdout; prerr_string s; flush stderr in
  (* Code that reads gets our standard input, unless that's where the code
     came from. *)
  let on_need_input, tick =
    if input then Evaluation.forward_input client else (Evaluation.send_eof client, ignore)
  in
  let run = Evaluation.run ?timeout:o.timeout ~on_need_input ~tick in
  let result =
    if o.json then
      run ~on_out:(Buffer.add_string out) ~on_err:(Buffer.add_string err) ~on_value:ignore client op fields
    else run ~on_out:print_out ~on_err:print_err ~on_value:(fun v -> print_out (v ^ "\n")) client op fields
  in
  if o.json then
    print_endline
      (Json.to_string
         (Json.Object
            [
              ("status", Json.String (Evaluation.status_name result.status));
              ("values", Json.List (List.map (fun v -> Json.String v) result.values));
              ("out", Json.String (Buffer.contents out));
              ("err", Json.String (Buffer.contents err));
            ]));
  match result.status with
  | Ok -> 0
  | Failed | Interrupted -> 1
  | Timed_out ->
      if not o.json then prerr_endline "neotop: timed out";
      124

let eval o =
  let code, input =
    match one_arg o "the code to evaluate" with
    | "-" -> (In_channel.input_all stdin, false)
    | code -> (code, true)
  in
  evaluate ~input o "eval" [ ("code", Bencode.Str code) ]

let load o =
  let file = one_arg o "the file to load" in
  (* The contents, not only the path: the server may not see our files. *)
  match In_channel.with_open_bin file In_channel.input_all with
  | code -> evaluate o "load-file" [ ("file", Bencode.Str code); ("file-path", Bencode.Str file) ]
  | exception Sys_error message ->
      Printf.eprintf "neotop: %s\n" message;
      1

let reload o =
  if o.args <> [] then bad_usage "reload takes no arguments";
  evaluate o "eval" [ ("code", Bencode.Str "#reload;;") ]

let type_of o =
  let code = one_arg o "an expression" in
  let r = Client.ask (connect o) "ocaml/type-of" [ ("code", Bencode.Str code) ] in
  match Client.str "type" r with
  | Some ty ->
      print_endline (if o.json then Json.to_string (Json.Object [ ("type", Json.String ty) ]) else ty);
      0
  | None ->
      let message = Option.value ~default:"" (Client.str "err" r) in
      if o.json then print_endline (Json.to_string (Json.Object [ ("error", Json.String message) ]))
      else prerr_string message;
      1

let doc o =
  let name = one_arg o "a name" in
  let r = Client.ask (connect o) "lookup" [ ("sym", Bencode.Str name) ] in
  match Bencode.dict_get "info" r with
  | Some (Bencode.Dict info) ->
      (* Without the copy of sig that's there for other clients. *)
      if o.json then
        print_endline (Json.to_string (Json.of_bencode (Bencode.Dict (List.remove_assoc "arglists-str" info))))
      else (
        Option.iter print_endline (Bencode.dict_get_str "sig" info);
        Option.iter (fun d -> print_newline (); print_endline d) (Bencode.dict_get_str "doc" info);
        match (Bencode.dict_get_str "file" info, Bencode.dict_get "line" info) with
        | Some file, Some (Bencode.Int line) -> Printf.printf "\n%s:%d\n" file line
        | _ -> ());
      0
  | _ ->
      Printf.eprintf "neotop: nothing known about %s\n" name;
      1

let complete o =
  let prefix = one_arg o "a prefix" in
  let r = Client.ask (connect o) "completions" [ ("prefix", Bencode.Str prefix) ] in
  let candidates = match Bencode.dict_get "completions" r with Some (Bencode.List l) -> l | _ -> [] in
  if o.json then print_endline (Json.to_string (Json.of_bencode (Bencode.List candidates)))
  else
    List.iter
      (function
        | Bencode.Dict c ->
            let field k = Option.value ~default:"" (Bencode.dict_get_str k c) in
            let line = String.concat "\t" [ field "candidate"; field "type"; field "sig" ] in
            print_endline (String.trim line)
        | _ -> ())
      candidates;
  if candidates = [] then 1 else 0

let interrupt o =
  let r = Client.ask (connect o) "interrupt" [] in
  if Client.has_status "session-idle" r then (
    prerr_endline "neotop: nothing is running";
    1)
  else 0

let server o =
  let port = match o.port with Some p -> [ "--port"; string_of_int p ] | None -> [] in
  Launch.exec (port @ List.rev o.server_args)

let repl o =
  if o.args <> [] then bad_usage ("unknown command " ^ List.hd (List.rev o.args));
  match o.port with
  | Some _ ->
      Repl.run (connect o);
      0
  | None -> (
      (* A build can take a while, with nothing to show for it. *)
      if List.mem "--dune" o.server_args && Unix.isatty Unix.stdout then
        print_endline (Theme.paint Theme.Faint "Building and loading the dune project...");
      match Launch.start (List.rev o.server_args) with
      | Error message ->
          Printf.eprintf "neotop: %s\n" message;
          3
      | Ok server ->
          Repl.run server.client;
          Launch.stop server)

let commands =
  [
    ("eval", eval); ("load", load); ("type", type_of); ("doc", doc);
    ("complete", complete); ("reload", reload); ("interrupt", interrupt); ("server", server);
  ]

let main () =
  (* Started with standard input closed, the first thing we open, the
     socket, would be file descriptor 0, and get read as input. *)
  (match Unix.fstat Unix.stdin with
  | _ -> ()
  | exception Unix.Unix_error _ -> ignore (Unix.openfile "/dev/null" [ Unix.O_RDONLY ] 0));
  let run () =
    match List.tl (Array.to_list Sys.argv) with
    | command :: rest when List.mem_assoc command commands -> (List.assoc command commands) (parse rest)
    | argv -> repl (parse argv)
  in
  match run () with
  | status -> exit status
  | exception Client.Closed ->
      prerr_endline "neotop: the server went away";
      exit 3
