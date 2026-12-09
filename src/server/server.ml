open Neotop_nrepl
module B = Bencode

(* Sessions. They share the one toplevel, see PLAN.md. *)

let sessions : (string, unit) Hashtbl.t = Hashtbl.create 8
let sessions_lock = Mutex.create ()
let random = lazy (Random.State.make_self_init ())

let new_session () =
  let r = Lazy.force random in
  let hex n = Printf.sprintf "%0*x" n (Random.State.bits r land ((1 lsl (4 * n)) - 1)) in
  let id =
    String.concat "-" [ hex 4 ^ hex 4; hex 4; "4" ^ hex 3; "a" ^ hex 3; hex 4 ^ hex 4 ^ hex 4 ]
  in
  Mutex.protect sessions_lock (fun () -> Hashtbl.replace sessions id ());
  id

(* The evaluator's queue. Requests come from the connections' threads and
   run one at a time on the main thread, which waits on a pipe instead of a
   condition variable so that a signal wakes it up. *)

type job = { id : string option; interruptible : bool; run : unit -> unit }

let queue : job Queue.t = Queue.create ()
let queue_lock = Mutex.create ()
let current : job option ref = ref None

(* The job an interrupt is on its way to. The signal says nothing about
   that itself, and may arrive once the job is over. *)
let target : job option ref = ref None
let wake_r, wake_w = Unix.pipe ~cloexec:true ()

let submit job =
  Mutex.protect queue_lock (fun () -> Queue.push job queue);
  ignore (Unix.write_substring wake_w "x" 0 1)

(* Responses *)

let respond conn request ?(status = []) fields =
  let copy key acc =
    match B.dict_get key request with Some v -> (key, v) :: acc | None -> acc
  in
  let fields = copy "id" (copy "session" fields) in
  let fields =
    if status = [] then fields
    else ("status", B.List (List.map (fun s -> B.Str s) status)) :: fields
  in
  try Transport.send conn (B.Dict fields)
  with Unix.Unix_error _ | Sys_error _ -> ()

let finish conn request ?(status = []) fields =
  respond conn request ~status:(status @ [ "done" ]) fields

(* Ops *)

let log_exception e = Capture.log (Printf.sprintf "neotop-server: %s\n" (Printexc.to_string e))

(* Hands [k] the request's field, or says that it's missing. *)
let required key conn request k =
  match B.dict_get_str key request with
  | Some value -> k value
  | None -> finish conn request ~status:[ "error"; "no-" ^ key ] []

(* A value goes without the line break the toplevel ends it with. Every
   nREPL client puts one after a value itself. *)
let chomp s = if String.ends_with ~suffix:"\n" s then String.sub s 0 (String.length s - 1) else s

(* What nREPL calls ex: the name of the exception, or Error for what the
   compiler turned down. Calva only tells a failed load-file by it. *)
let ex_of message =
  let prefix = "Exception: " in
  let name =
    if String.starts_with ~prefix message then
      let from = String.length prefix in
      let rec stop i =
        if i < String.length message
           && match message.[i] with 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' | '\'' | '.' -> true | _ -> false
        then stop (i + 1)
        else i
      in
      let name = String.sub message from (stop from - from) in
      if String.ends_with ~suffix:"." name then String.sub name 0 (String.length name - 1) else name
    else "Error"
  in
  if message = "Interrupted.\n" then [] else [ ("ex", B.Str name) ]

let eval conn request ?name code =
  let run () =
    Capture.drain ();
    Capture.set_sink
      (Some
         (fun stream s ->
           respond conn request
             [ ((match stream with Capture.Out -> "out" | Err -> "err"), B.Str s) ]));
    Capture.on_input_wanted (Some (fun () -> respond conn request ~status:[ "need-input" ] []));
    let outcome =
      Fun.protect
        ~finally:(fun () ->
          Capture.on_input_wanted None;
          Capture.set_sink None)
        (fun () ->
          let outcome =
            Evaluator.eval ?name
              ~on_value:(fun v -> respond conn request [ ("value", B.Str (chomp v)) ])
              ~on_error:(fun at e ->
                let location =
                  match at with
                  | Some (l : Evaluator.location) ->
                      [
                        ( "ocaml/location",
                          B.Dict
                            [
                              ("start", B.Int l.start); ("end", B.Int l.stop); ("line", B.Int l.line);
                              ("column", B.Int l.column);
                            ] );
                      ]
                  | None -> []
                in
                respond conn request ((("err", B.Str e) :: ex_of e) @ location))
              code
          in
          Capture.drain ();
          outcome)
    in
    finish conn request
      ~status:
        (match outcome with
        | Evaluator.Ok -> []
        | Failed -> [ "eval-error" ]
        | Interrupted -> [ "interrupted" ])
      []
  in
  submit { id = B.dict_get_str "id" request; interruptible = true; run }

let load_file conn request =
  match (B.dict_get_str "file" request, B.dict_get_str "file-path" request) with
  | Some code, path -> eval conn request ?name:path code
  | None, Some path -> (
      match In_channel.with_open_bin path In_channel.input_all with
      | code -> eval conn request ~name:path code
      | exception Sys_error e ->
          finish conn request ~status:[ "eval-error" ] [ ("err", B.Str (e ^ "\n")) ])
  | None, None -> finish conn request ~status:[ "error"; "no-file" ] []

let on_evaluator conn request run =
  let run () =
    try run ()
    with
    | Sys.Break as e -> raise e
    | e ->
        finish conn request ~status:[ "error" ]
          [ ("err", B.Str (Printexc.to_string e ^ "\n")) ]
  in
  submit { id = B.dict_get_str "id" request; interruptible = false; run }

(* The labels of a function's parameters, for completing after a ~. *)
let labels sym prefix =
  match Option.bind (Lookup.eldoc ~given:[] ~label:None sym) (B.dict_get "params") with
  | Some (B.List params) ->
      List.filter_map
        (function
          | B.Dict p -> (
              match B.dict_get_str "label" p with
              | Some name when String.starts_with ~prefix name ->
                  Some { Complete.name; kind = "label"; detail = B.dict_get_str "type" p }
              | _ -> None)
          | _ -> None)
        params
  | _ -> []

let completions conn request =
  let prefix = Option.value ~default:"" (B.dict_get_str "prefix" request) in
  on_evaluator conn request (fun () ->
      let candidates =
        List.map
          (fun (c : Complete.candidate) ->
            B.Dict
              ([ ("candidate", B.Str c.name); ("type", B.Str c.kind) ]
              @ match c.detail with Some d -> [ ("sig", B.Str d) ] | None -> []))
          (match (B.dict_get_str "ocaml/directive" request, B.dict_get_str "ocaml/labels-of" request) with
          | Some directive, _ -> Complete.argument ~directive prefix
          | None, Some sym -> labels sym prefix
          | None, None -> Complete.complete prefix)
      in
      finish conn request [ ("completions", B.List candidates) ])

let lookup conn request =
  required "sym" conn request @@ fun sym ->
  on_evaluator conn request (fun () ->
      match Lookup.lookup sym with
      | Some info -> finish conn request [ ("info", B.Dict info) ]
      | None -> finish conn request ~status:[ "no-info" ] [])

let eldoc conn request =
  required "sym" conn request @@ fun sym ->
  let given =
    match B.dict_get "given" request with
    | Some (B.List l) -> List.filter_map (function B.Str s -> Some s | _ -> None) l
    | _ -> []
  in
  on_evaluator conn request (fun () ->
      match Lookup.eldoc ~given ~label:(B.dict_get_str "label" request) sym with
      | Some info -> finish conn request info
      | None -> finish conn request ~status:[ "no-eldoc" ] [])

let type_of conn request =
  required "code" conn request @@ fun code ->
  on_evaluator conn request (fun () ->
      match Evaluator.type_of code with
      | Ok ty -> finish conn request [ ("type", B.Str ty) ]
      | Error message -> finish conn request ~status:[ "type-error" ] [ ("err", B.Str message) ])

(* The signal is one the server sends itself, for the evaluator's thread
   to get. Not SIGINT: that one is the terminal's. *)
let interrupt conn request =
  let wanted = B.dict_get_str "interrupt-id" request in
  let status =
    Mutex.protect queue_lock (fun () ->
        match !current with
        | Some job when job.interruptible ->
            if wanted = None || wanted = job.id then (
              target := Some job;
              Unix.kill (Unix.getpid ()) Sys.sigusr1;
              [])
            else [ "interrupt-id-mismatch" ]
        | _ -> [ "session-idle" ])
  in
  finish conn request ~status []

let clone conn request = finish conn request [ ("new-session", B.Str (new_session ())) ]

let close conn request =
  Option.iter
    (fun id -> Mutex.protect sessions_lock (fun () -> Hashtbl.remove sessions id))
    (B.dict_get_str "session" request);
  finish conn request ~status:[ "session-closed" ] []

let ls_sessions conn request =
  let ids =
    Mutex.protect sessions_lock (fun () -> Hashtbl.fold (fun id () acc -> B.Str id :: acc) sessions [])
  in
  finish conn request [ ("sessions", B.List ids) ]

let stdin conn request =
  Option.iter Capture.feed_stdin (B.dict_get_str "stdin" request);
  finish conn request []

let ops =
  [
    ("clone", clone); ("close", close); ("completions", completions);
    ("eval", fun conn request -> required "code" conn request (eval conn request));
    ("interrupt", interrupt); ("load-file", load_file); ("lookup", lookup);
    ("ls-sessions", ls_sessions); ("ocaml/eldoc", eldoc); ("ocaml/type-of", type_of); ("stdin", stdin);
  ]

let describe conn request =
  let names = List.sort compare ("describe" :: List.map fst ops) in
  finish conn request
    [
      (* A dict and not a list, since that's where CIDER and Calva look ops up. *)
      ("ops", B.Dict (List.map (fun op -> (op, B.Dict [])) names));
      ("versions", B.Dict [ ("neotop", B.Str Version.neotop); ("ocaml", B.Str Sys.ocaml_version) ]);
      ("aux", B.Dict [ ("cwd", B.Str (Sys.getcwd ())); ("sessions", B.Str "shared") ]);
    ]

let handle conn request =
  let known_session =
    match B.dict_get_str "session" request with
    | None -> true
    | Some id -> Mutex.protect sessions_lock (fun () -> Hashtbl.mem sessions id)
  in
  let op = Option.value ~default:"" (B.dict_get_str "op" request) in
  if (not known_session) && op <> "clone" then finish conn request ~status:[ "error"; "unknown-session" ] []
  else
    match List.assoc_opt op (("describe", describe) :: ops) with
    | Some run -> run conn request
    | None -> finish conn request ~status:[ "error"; "unknown-op" ] [ ("op", B.Str op) ]

(* Connections *)

let serve fd =
  let conn = Transport.of_fd fd in
  let rec loop () =
    match Transport.recv conn with
    | Some (B.Dict request) ->
        (try handle conn request with e -> log_exception e);
        loop ()
    | Some _ -> loop ()
    | None | (exception B.Error _) -> Transport.close conn
  in
  loop ()

let accept_loop socket =
  while true do
    match Unix.accept ~cloexec:true socket with
    | fd, _ ->
        Unix.setsockopt fd Unix.TCP_NODELAY true;
        ignore (Thread.create serve fd)
    | exception Unix.Unix_error (Unix.EINTR, _, _) -> ()
  done

let listen port =
  let socket = Unix.socket ~cloexec:true Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.setsockopt socket Unix.SO_REUSEADDR true;
  Unix.bind socket (Unix.ADDR_INET (Unix.inet_addr_loopback, port));
  Unix.listen socket 16;
  match Unix.getsockname socket with
  | Unix.ADDR_INET (_, port) -> (socket, port)
  | Unix.ADDR_UNIX _ -> assert false

let write_port_file port =
  (* The code can change the directory before the server exits. *)
  let port_file = Filename.concat (Sys.getcwd ()) ".nrepl-port" in
  Out_channel.with_open_text port_file (fun oc -> output_string oc (string_of_int port));
  at_exit (fun () ->
      match In_channel.with_open_text port_file In_channel.input_all with
      | contents when String.trim contents = string_of_int port -> Sys.remove port_file
      | _ | (exception Sys_error _) -> ())

(* The evaluator's loop *)

let step () =
  let job =
    Mutex.protect queue_lock (fun () ->
        current := Queue.take_opt queue;
        !current)
  in
  match job with
  | None ->
      let buf = Bytes.create 64 in
      (try ignore (Unix.read wake_r buf 0 64)
       with Unix.Unix_error (Unix.EINTR, _, _) -> ())
  | Some job ->
      Evaluator.clear_interrupt ();
      (try job.run () with Sys.Break -> () | e -> log_exception e);
      Mutex.protect queue_lock (fun () -> current := None)

let run_evaluator () =
  while true do
    (* A break that got out of a job has done what it came for. *)
    try step () with Sys.Break -> ()
  done

(* Both handlers run on the evaluator's thread, in the middle of whatever
   it's doing, so they take no locks. *)

let on_interrupt _ =
  let aimed_at = !target in
  target := None;
  match (!current, aimed_at) with
  | Some job, Some target when job == target -> Evaluator.interrupt ()
  | _ -> ()

(* Ctrl-C in the terminal the server was started from: it stops what's
   running, and the server when nothing is. *)
let on_sigint ~exit_when_idle _ =
  match !current with
  | Some job -> if job.interruptible then Evaluator.interrupt ()
  | None -> if exit_when_idle then exit 0

let main () =
  let port = ref 0 in
  let port_file = ref true in
  let client_on_stdin = ref false in
  let include_dirs = ref [] in
  let init = ref `Default in
  let dune = ref false in
  let requires = ref [] and opens = ref [] in
  let warnings ~error spec = ignore (Warnings.parse_options error spec) in
  let spec =
    Arg.align
      [
        ("--port", Arg.Set_int port, "PORT Listen on PORT, any free one by default");
        ("--no-port-file", Arg.Clear port_file, " Don't write .nrepl-port");
        ( "--client-on-stdin",
          Arg.Set client_on_stdin,
          " Serve the one client whose socket is standard input, and exit with it" );
        ("-I", Arg.String (fun d -> include_dirs := d :: !include_dirs), "DIR Add DIR to the load path");
        ("-init", Arg.String (fun f -> init := `File f), "FILE Load FILE instead of the default init file");
        ("-noinit", Arg.Unit (fun () -> init := `None), " Don't load an init file");
        ("--dune", Arg.Set dune, " Load the libraries of the dune project in this directory");
        ( "-require",
          Arg.String (fun p -> requires := p :: !requires),
          "PACKAGE Load a findlib package, as #require does" );
        ( "-open",
          Arg.String (fun m -> opens := m :: !opens),
          "MODULE Open MODULE before anything else" );
        ("-ppx", Arg.String (fun c -> Clflags.all_ppx := !Clflags.all_ppx @ [ c ]), "COMMAND Pipe phrases through a preprocessor");
        ("-w", Arg.String (warnings ~error:false), "LIST Enable or disable warnings");
        ("-warn-error", Arg.String (warnings ~error:true), "LIST Turn warnings into errors");
        ("-rectypes", Arg.Set Clflags.recursive_types, " Allow arbitrary recursive types");
        ("-principal", Arg.Set Clflags.principal, " Check that types are principal");
        ("-strict-sequence", Arg.Set Clflags.strict_sequence, " The left of a sequence has to be unit");
        ("-strict-formats", Arg.Set Clflags.strict_formats, " Reject legacy format strings");
        ("-short-paths", Arg.Clear Clflags.real_paths, " Shorten paths in types");
        ("-nolabels", Arg.Set Clflags.classic, " Ignore labels that aren't optional");
        ("-no-app-funct", Arg.Clear Clflags.applicative_functors, " Deactivate applicative functors");
        ("-unsafe", Arg.Set Clflags.unsafe, " Don't check the bounds of arrays and strings");
        ( "-version",
          Arg.Unit
            (fun () ->
              Printf.printf "neotop %s, OCaml %s\n" Version.neotop Sys.ocaml_version;
              exit 0),
          " Print the version and exit" );
      ]
  in
  Arg.parse spec
    (fun arg -> raise (Arg.Bad ("unexpected argument " ^ arg)))
    "neotop-server [OPTIONS]\n\nThe OCaml toplevel behind an nREPL server.\n";
  let exit_when_idle = Unix.isatty Unix.stdin in
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  (* Only the evaluator gets signals: the threads started from here on
     inherit the mask. *)
  let signals = [ Sys.sigint; Sys.sigterm; Sys.sigusr1 ] in
  ignore (Thread.sigmask Unix.SIG_BLOCK signals);
  let listening = if !client_on_stdin then None else Some (listen !port) in
  Capture.init ();
  (match listening with
  | Some (socket, _) -> ignore (Thread.create accept_loop socket)
  | None ->
      ignore
        (Thread.create
           (fun () ->
             serve Capture.real_stdin;
             exit 0)
           ()));
  Sys.set_signal Sys.sigusr1 (Sys.Signal_handle on_interrupt);
  (* A client that started the server shares its terminal, and so its
     Ctrl-C. That client says what it wants interrupted. *)
  Sys.set_signal Sys.sigint
    (Sys.Signal_handle (if !client_on_stdin then ignore else on_sigint ~exit_when_idle));
  Sys.set_signal Sys.sigterm (Sys.Signal_handle (fun _ -> exit 0));
  ignore (Thread.sigmask Unix.SIG_UNBLOCK signals);
  Evaluator.init ~include_dirs:(List.rev !include_dirs);
  Lookup.add_directive ();
  if not (Evaluator.require (List.rev !requires)) then exit 1;
  if !dune && not (Evaluator.load_dune_project ()) then (
    Capture.log "neotop-server: dune couldn't load the project\n";
    exit 1);
  if not (Evaluator.open_modules (List.rev !opens)) then exit 1;
  Option.iter
    (fun (_, port) ->
      if !port_file then write_port_file port;
      Capture.print
        (Printf.sprintf "nREPL server started on port %d on host 127.0.0.1 - nrepl://127.0.0.1:%d\n" port
           port))
    listening;
  (* Clients can connect by now: the init file may take its time. *)
  Evaluator.load_init_file !init;
  run_evaluator ()
