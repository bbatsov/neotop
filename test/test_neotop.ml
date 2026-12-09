(* Unit tests for the wire format, and the server's ops against a real
   server process. *)

open Neotop_nrepl
open Neotop_client

open Check

(* Bencode *)

let () =
  let msg =
    Bencode.Dict
      [ ("op", Str "eval"); ("n", Int (-42)); ("l", List [ Str ""; Str "a:b"; Dict [] ]) ]
  in
  let encoded = Bencode.encode msg in
  check_string "keys are sorted" ~expected:"d1:ll0:3:a:bdee1:ni-42e2:op4:evale" encoded;
  (match Bencode.decode encoded with
  | Some (Bencode.Dict d, next) ->
      check "decodes what it encoded" (Bencode.dict_get_str "op" d = Some "eval");
      check "reads the whole value" (next = String.length encoded)
  | _ -> check "decodes a dict" false);
  check "a truncated value is not an error"
    (Bencode.decode (String.sub encoded 0 10) = None);
  check "junk is an error"
    (match Bencode.decode "x" with exception Bencode.Error _ -> true | _ -> false)

(* The server *)

let start args =
  match Launch.start args with Ok server -> server | Error message -> failwith message

(* A findlib package of the tests' own, with a description of two lines. *)
let () =
  let dir = Filename.temp_dir "neotop" "packages" in
  Unix.mkdir (Filename.concat dir "neotop-fake") 0o700;
  Out_channel.with_open_text (Filename.concat dir "neotop-fake/META") (fun oc ->
      output_string oc "description = \"A fake package.\nWith more to say.\"\n");
  let path = match Sys.getenv_opt "OCAMLPATH" with Some p when p <> "" -> dir ^ ":" ^ p | _ -> dir in
  Unix.putenv "OCAMLPATH" path

let server =
  (* Whole, for the test that starts a server from another directory. *)
  Unix.putenv "NEOTOP_SERVER" (Filename.concat (Sys.getcwd ()) Sys.argv.(1));
  start [ "-noinit" ]

let client = server.client

type evaluation = {
  values : string list;
  out : string;
  err : string;
  status : Evaluation.status;
  at : (int * int) option;  (* where the error is *)
}

let run ?(client = client) ?timeout op fields =
  let out = Buffer.create 64 and err = Buffer.create 64 and at = ref None in
  let r =
    Evaluation.run ?timeout
      ~on_error_at:(fun start stop -> at := Some (start, stop))
      ~on_out:(Buffer.add_string out) ~on_err:(Buffer.add_string err) ~on_value:ignore client op fields
  in
  { values = r.values; out = Buffer.contents out; err = Buffer.contents err; status = r.status; at = !at }

let eval ?client ?timeout code = run ?client ?timeout "eval" [ ("code", Bencode.Str code) ]

(* A server that listens, as [neotop server] starts it, for the tests that
   take more than one connection. *)
let listening =
  let r, w = Unix.pipe ~cloexec:true () in
  let pid =
    Unix.create_process Sys.argv.(1)
      [| Sys.argv.(1); "-noinit"; "--no-port-file" |]
      Unix.stdin w Unix.stderr
  in
  Unix.close w;
  let banner = Option.value ~default:"" (In_channel.input_line (Unix.in_channel_of_descr r)) in
  check "a server says where it listens, as nREPL's does"
    (String.starts_with ~prefix:"nREPL server started on port " banner);
  let port = Scanf.sscanf banner "nREPL server started on port %d" Fun.id in
  (pid, port)

let () =
  let r = Client.ask client "describe" [] in
  check "describe lists the ops"
    (match Bencode.dict_get "ops" r with
    | Some (Bencode.Dict ops) -> List.mem_assoc "eval" ops
    | _ -> false);
  check "describe has the OCaml version"
    (match Bencode.dict_get "versions" r with
    | Some (Bencode.Dict v) -> Bencode.dict_get_str "ocaml" v = Some Sys.ocaml_version
    | _ -> false)

let () =
  let r = eval "let x = 1;; x + 1" in
  check "a value per phrase, the last ;; optional"
    (r.values = [ "val x : int = 1"; "- : int = 2" ]);
  check "evaluations succeed" (r.status = Ok);
  let r = eval "x * 2;;" in
  check "bindings persist" (r.values = [ "- : int = 2" ])

let () =
  let order = ref [] in
  let note what s = order := (what, s) :: !order in
  ignore
    (Evaluation.run ~on_out:(note "out") ~on_err:(note "err") ~on_value:(note "value") client
       "eval"
       [ ("code", Bencode.Str "print_string \"a\";; prerr_string \"b\"; print_string \"c\"; 7") ]);
  check "output comes before the value of its phrase"
    (List.filter (fun (what, _) -> what <> "err") (List.rev !order)
    = [ ("out", "a"); ("value", "- : unit = ()"); ("out", "c"); ("value", "- : int = 7") ]);
  check "stderr comes as err" (List.mem ("err", "b") !order)

let () =
  let r = eval "let ok = 1;; 1 + \"a\";; let never = 2" in
  check "a type error fails the evaluation" (r.status = Failed);
  check "the error is the compiler's" (contains ~sub:"Error: This constant has type string" r.err);
  check "the error shows the code" (contains ~sub:"1 + \"a\"" r.err);
  check "and comes with where it is in the code" (r.at = Some (17, 20));
  check "phrases before the error ran" (r.values = [ "val ok : int = 1" ]);
  let r = eval "never" in
  check "phrases after the error didn't" (r.status = Failed);
  let r = eval "failwith \"boom\"" in
  check "an exception fails the evaluation" (r.status = Failed);
  check "and is nowhere in the code" (r.at = None);
  check_string "the exception prints as in the toplevel"
    ~expected:"Exception: Failure \"boom\".\n" r.err;
  let ex code =
    let id = Client.send client "eval" [ ("code", Bencode.Str code) ] in
    let ex = ref None in
    Client.await ~deadline:(Unix.gettimeofday () +. 5.) client id (fun r ->
        if Client.str "ex" r <> None then ex := Client.str "ex" r);
    !ex
  in
  check "an exception's name is the ex" (ex "failwith \"boom\"" = Some "Failure");
  check "also without an argument" (ex "raise Not_found" = Some "Not_found");
  check "what the compiler turns down is an Error" (ex "1 +" = Some "Error");
  check "and there's none without an error" (ex "1" = None);
  let r = eval "1 +" in
  check "a syntax error fails the evaluation" (r.status = Failed && contains ~sub:"Syntax error" r.err);
  check "and has a place too" (r.at = Some (3, 3));
  let r = eval "40 + 2" in
  check_string "no blank line after an earlier error" ~expected:"- : int = 42"
    (String.concat "" r.values)

let () =
  let id = Client.send client "eval" [ ("code", Bencode.Str "while true do ignore (ref 0) done") ] in
  Unix.sleepf 0.3;
  let r = Client.ask client "interrupt" [] in
  check "interrupt finds the evaluation" (not (Client.has_status "session-idle" r));
  let interrupted = ref false in
  Client.await ~deadline:(Unix.gettimeofday () +. 5.) client id (fun r ->
      if Client.has_status "interrupted" r then interrupted := true);
  check "the evaluation ends interrupted" !interrupted;
  check "the toplevel works after an interrupt" ((eval "1 + 1").values = [ "- : int = 2" ]);
  let r = Client.ask client "interrupt" [] in
  check "nothing to interrupt when idle" (Client.has_status "session-idle" r);
  let id = Client.send client "eval" [ ("code", Bencode.Str "Unix.sleepf 0.5") ] in
  Unix.sleepf 0.1;
  let r = Client.ask client "interrupt" [ ("interrupt-id", Bencode.Str "another") ] in
  check "an interrupt for another evaluation says so" (Client.has_status "interrupt-id-mismatch" r);
  let interrupted = ref false in
  Client.await ~deadline:(Unix.gettimeofday () +. 5.) client id (fun r ->
      if Client.has_status "interrupted" r then interrupted := true);
  check "and leaves the one that's running alone" (not !interrupted);
  let r = eval ~timeout:0.5 "while true do ignore (ref 0) done" in
  check "a timeout interrupts" (r.status = Timed_out);
  check "the toplevel works after a timeout" ((eval "2 + 2").values = [ "- : int = 4" ])

let busy seconds = Printf.sprintf "let t = Sys.time () in while Sys.time () -. t < %f do ignore (ref 0) done" seconds

let () =
  let id = Client.send client "eval" [ ("code", Bencode.Str "while true do print_string (String.make 10000 'x') done") ] in
  Unix.sleepf 0.3;
  for _ = 1 to 5 do
    ignore (Client.send client "interrupt" []);
    Unix.sleepf 0.01
  done;
  let finished = ref false in
  (try
     Client.await ~deadline:(Unix.gettimeofday () +. 5.) client id (fun r ->
         if Client.has_status "done" r then finished := true)
   with Transport.Timeout -> ());
  check "an evaluation interrupted many times still ends" !finished;
  Unix.sleepf 0.2;
  check "and the toplevel works after" ((eval "3 + 3").values = [ "- : int = 6" ])

let () =
  let port = snd listening in
  let gone = Client.connect port in
  ignore (Client.send gone "eval" [ ("code", Bencode.Str (busy 0.5 ^ "; 42")) ]);
  Unix.sleepf 0.1;
  Client.close gone;
  let next = Client.connect port in
  check "a new connection doesn't get the answers to one that left"
    ((eval ~client:next "1 + 1").values = [ "- : int = 2" ]);
  let null = Unix.openfile "/dev/null" [ Unix.O_WRONLY ] 0 in
  let pid =
    Unix.create_process Sys.argv.(2)
      [| Sys.argv.(2); "eval"; "-p"; string_of_int port; "while true do ignore (ref 0) done" |]
      Unix.stdin Unix.stdout null
  in
  Unix.sleepf 0.5;
  Unix.kill pid Sys.sigint;
  check "Ctrl-C ends neotop eval with 1" (snd (Unix.waitpid [] pid) = Unix.WEXITED 1);
  check "and stops the code" ((eval ~client:next ~timeout:5. "4 + 4").values = [ "- : int = 8" ]);
  (* The command, with [input] for its standard input. Gives back what it
     wrote to standard output. *)
  let neotop args input =
    let in_r, in_w = Unix.pipe ~cloexec:true () and out_r, out_w = Unix.pipe ~cloexec:true () in
    let pid =
      Unix.create_process Sys.argv.(2)
        (Array.of_list (Sys.argv.(2) :: (args @ [ "-p"; string_of_int port ])))
        in_r out_w null
    in
    Unix.close in_r;
    Unix.close out_w;
    let oc = Unix.out_channel_of_descr in_w in
    output_string oc input;
    close_out oc;
    let output = In_channel.input_all (Unix.in_channel_of_descr out_r) in
    ignore (Unix.waitpid [] pid);
    output
  in
  check_string "neotop eval hands its standard input to code that reads"
    ~expected:"- : string = \"typed\"\n"
    (neotop [ "eval"; "read_line ()" ] "typed\n");
  check_string "and the end of it" ~expected:"- : string = \"eof\"\n"
    (neotop [ "eval"; "try read_line () with End_of_file -> \"eof\"" ] "");
  check_string "code from standard input has nothing to read"
    ~expected:"- : string = \"eof\"\n"
    (neotop [ "eval"; "-" ] "try read_line () with End_of_file -> \"eof\"");
  check_string "a standard input that's closed is the end of input too"
    ~expected:"- : string = \"eof\"\n"
    (let out_r, out_w = Unix.pipe ~cloexec:true () in
     let pid =
       Unix.create_process "/bin/sh"
         [| "/bin/sh"; "-c"; "exec \"$0\" eval -p \"$1\" \"$2\" <&-"; Sys.argv.(2); string_of_int port;
            "try read_line () with End_of_file -> \"eof\"" |]
         Unix.stdin out_w null
     in
     Unix.close out_w;
     let output = In_channel.input_all (Unix.in_channel_of_descr out_r) in
     ignore (Unix.waitpid [] pid);
     output);
  (* A standard input with nothing to read that stays open. *)
  let idle_r, idle_w = Unix.pipe ~cloexec:true () in
  let started = Unix.gettimeofday () in
  let pid =
    Unix.create_process Sys.argv.(2)
      [| Sys.argv.(2); "eval"; "-p"; string_of_int port; "--timeout"; "0.5"; "read_line ()" |]
      idle_r null null
  in
  let status = snd (Unix.waitpid [] pid) in
  Unix.close idle_r;
  Unix.close idle_w;
  check "a timeout doesn't wait for input that isn't coming"
    (status = Unix.WEXITED 124 && Unix.gettimeofday () -. started < 4.);
  check_string "the REPL without a terminal hands over the line after the phrase"
    ~expected:"- : string = \"typed\"\n- : int = 2\n"
    (neotop [] "read_line ();;\ntyped\n1 + 1;;\n");
  Client.close next;
  Unix.kill (fst listening) Sys.sigterm;
  check "SIGTERM ends a server" (snd (Unix.waitpid [] (fst listening)) = Unix.WEXITED 0)

let candidates prefix =
  match Bencode.dict_get "completions" (Client.ask client "completions" [ ("prefix", Bencode.Str prefix) ]) with
  | Some (Bencode.List l) ->
      List.filter_map
        (function
          | Bencode.Dict c ->
              Some
                ( Option.get (Bencode.dict_get_str "candidate" c),
                  Option.get (Bencode.dict_get_str "type" c),
                  Bencode.dict_get_str "sig" c )
          | _ -> None)
        l
  | _ -> []

let () =
  check "completes a module's values, with their types"
    (List.mem ("List.map", "value", Some "('a -> 'b) -> 'a list -> 'b list") (candidates "List.ma"));
  check "completes modules" (List.mem ("List", "module", None) (candidates "Lis"));
  check "completes what the session defined" (List.mem ("x", "value", Some "int") (candidates "x"));
  check "completes constructors" (List.exists (fun (c, k, _) -> c = "Some" && k = "constructor") (candidates "So"));
  check "completes keywords" (List.mem ("match", "keyword", None) (candidates "mat"));
  check "completes directives" (List.mem ("#use", "directive", None) (candidates "#us"));
  check "completes nothing for a module that isn't there" (candidates "Nope.x" = [])

let () =
  let arguments directive prefix =
    match
      Bencode.dict_get "completions"
        (Client.ask client "completions"
           [ ("prefix", Bencode.Str prefix); ("ocaml/directive", Bencode.Str directive) ])
    with
    | Some (Bencode.List l) ->
        List.filter_map
          (function
            | Bencode.Dict c -> Some (Option.get (Bencode.dict_get_str "candidate" c), Option.get (Bencode.dict_get_str "type" c))
            | _ -> None)
          l
    | _ -> []
  in
  let details prefix =
    match
      Bencode.dict_get "completions"
        (Client.ask client "completions"
           [ ("prefix", Bencode.Str prefix); ("ocaml/directive", Bencode.Str "require") ])
    with
    | Some (Bencode.List l) ->
        List.filter_map (function Bencode.Dict c -> Bencode.dict_get_str "sig" c | _ -> None) l
    | _ -> []
  in
  check "a package's description is its first line" (details "neotop-fa" = [ "A fake package." ]);
  check "a function's labels complete"
    (match
       Bencode.dict_get "completions"
         (Client.ask client "completions"
            [ ("prefix", Bencode.Str "i"); ("ocaml/labels-of", Bencode.Str "ListLabels.fold_left") ])
     with
    | Some (Bencode.List [ Bencode.Dict c ]) ->
        Bencode.dict_get_str "candidate" c = Some "init" && Bencode.dict_get_str "type" c = Some "label"
    | _ -> false);
  check "#require completes to packages" (List.mem ("str", "package") (arguments "require" "st"));
  let dir = Filename.temp_dir "neotop" "files" in
  Unix.mkdir (Filename.concat dir "sub") 0o700;
  Out_channel.with_open_text (Filename.concat dir "one.ml") ignore;
  Out_channel.with_open_text (Filename.concat dir ".hidden") ignore;
  check "#use completes to files, with what was typed of the directory"
    (arguments "use" (dir ^ "/") = [ (dir ^ "/one.ml", "file"); (dir ^ "/sub/", "directory") ]);
  check "and to the ones that start as the name does" (arguments "use" (dir ^ "/o") = [ (dir ^ "/one.ml", "file") ]);
  check "other directives take nothing we know of" (arguments "help" "" = [])

let info sym =
  match Bencode.dict_get "info" (Client.ask client "lookup" [ ("sym", Bencode.Str sym) ]) with
  | Some (Bencode.Dict info) -> Some info
  | _ -> None

let () =
  (match info "List.map" with
  | Some i ->
      check_string "lookup has the signature" ~expected:"val map : ('a -> 'b) -> 'a list -> 'b list"
        (Option.value ~default:"" (Bencode.dict_get_str "sig" i));
      check "and has it where nREPL's lookup has the arguments"
        (Bencode.dict_get_str "arglists-str" i = Bencode.dict_get_str "sig" i);
      check "lookup has the doc comment"
        (contains ~sub:"applies function" (Option.value ~default:"" (Bencode.dict_get_str "doc" i)));
      check "lookup has the file"
        (String.ends_with ~suffix:"list.mli" (Option.value ~default:"" (Bencode.dict_get_str "file" i)));
      check "lookup has the line" (match Bencode.dict_get "line" i with Some (Bencode.Int n) -> n > 0 | _ -> false);
      check "and a column that counts from 1" (Bencode.dict_get "column" i = Some (Bencode.Int 1))
  | None -> check "lookup finds List.map" false);
  let r = eval "#doc List.map;;" in
  check "#doc prints the signature and the doc comment"
    (String.starts_with ~prefix:"val map : ('a -> 'b) -> 'a list -> 'b list\n\n[map f" r.out);
  check_string "#doc says so when there's nothing" ~expected:"Nothing known about Nope.x.\n" (eval "#doc Nope.x;;").out;
  check "#help knows about #doc" (contains ~sub:"#doc" (eval "#help;;").out);
  ignore (eval "(** Twice as much. *)\nlet double x = x * 2;;");
  check "lookup has the doc comment of what the toplevel defined"
    (Option.bind (info "double") (Bencode.dict_get_str "doc") = Some "Twice as much.");
  ignore (eval "let double x = x + x;;");
  check "and forgets it when the value is defined again"
    (Option.bind (info "double") (Bencode.dict_get_str "doc") = None);
  check "lookup finds types" (Option.bind (info "option") (Bencode.dict_get_str "kind") = Some "type");
  let eldoc ?label sym given =
    let r =
      Client.ask client "ocaml/eldoc"
        ([ ("sym", Bencode.Str sym); ("given", Bencode.List (List.map (fun l -> Bencode.Str l) given)) ]
        @ Option.fold ~none:[] ~some:(fun l -> [ ("label", Bencode.Str l) ]) label)
    in
    let params =
      match Bencode.dict_get "params" r with
      | Some (Bencode.List l) ->
          List.filter_map
            (function
              | Bencode.Dict p ->
                  Some
                    ((match Bencode.dict_get_str "label" p with
                     | Some l -> (if Bencode.dict_get "optional" p = None then "~" else "?") ^ l ^ ":"
                     | None -> "")
                    ^ Option.get (Bencode.dict_get_str "type" p))
              | _ -> None)
            l
      | _ -> []
    in
    (params, Bencode.dict_get_str "return" r, match Bencode.dict_get "active" r with Some (Bencode.Int i) -> i | _ -> -1)
  in
  check "eldoc has a function's parameters, and the next one"
    (eldoc "List.fold_left" [ "" ] = ([ "('acc -> 'a -> 'acc)"; "'acc"; "'a list" ], Some "'acc", 1));
  check "labels and optional parameters"
    (eldoc "ListLabels.fold_left" [ "" ] = ([ "~f:('acc -> 'a -> 'acc)"; "~init:'acc"; "'a list" ], Some "'acc", -1)
    && eldoc "ListLabels.fold_left" [] ~label:"init" = ([ "~f:('acc -> 'a -> 'acc)"; "~init:'acc"; "'a list" ], Some "'acc", 1)
    && eldoc "Hashtbl.create" [] = ([ "?random:bool"; "int" ], Some "('a, 'b) Hashtbl.t", 1));
  check "a label that's given is out of the way"
    (let _, _, active = eldoc "ListLabels.map" [ "f" ] in active = 1);
  check "an alias is spelled out in the parameter, where the type has it"
    (ignore (eval "let pick : ([> `A ] as 'a) list -> 'a = List.hd");
     eldoc "pick" [] = ([ "([> `A ] as 'a) list" ], Some "'a", 0));
  check "eldoc has nothing for what's no function"
    (Client.has_status "no-eldoc" (Client.ask client "ocaml/eldoc" [ ("sym", Bencode.Str "max_int") ]));
  check "lookup finds modules" (Option.bind (info "List") (Bencode.dict_get_str "kind") = Some "module");
  let field name key = Option.bind (info name) (Bencode.dict_get_str key) in
  check "a module's docs are the comment its file starts with"
    (match field "List" "doc" with Some doc -> String.starts_with ~prefix:"List operations." doc | None -> false);
  check "a standard library module goes by its name" (field "List" "sig" = Some "module List");
  ignore (eval "module L = List");
  check "an alias says what it's another name for" (field "L" "sig" = Some "module L = List");
  check "lookup finds constructors"
    (Option.bind (info "Some") (Bencode.dict_get_str "sig") = Some "Some : 'a -> 'a option");
  check "lookup finds nothing for an unknown name" (info "nope_nope" = None)

let () =
  let r = Client.ask client "ocaml/type-of" [ ("code", Bencode.Str "fun f -> List.map f [1; 2]") ] in
  check "type-of types an expression" (Client.str "type" r = Some "(int -> 'a) -> 'a list");
  let r = Client.ask client "ocaml/type-of" [ ("code", Bencode.Str "1 + \"a\"") ] in
  check "type-of reports a type error"
    (Client.has_status "type-error" r && contains ~sub:"Error" (Option.value ~default:"" (Client.str "err" r)))

let () =
  ignore (Client.ask client "stdin" [ ("stdin", Bencode.Str "hello\n") ]);
  check "stdin reaches the code" ((eval "read_line ()").values = [ "- : string = \"hello\"" ])

(* An eval of [code], with [answer] sent as stdin every time the server
   asks for input. Gives back the values and how many times it asked. *)
let eval_asking code answer =
  let id = Client.send client "eval" [ ("code", Bencode.Str code) ] in
  let values = ref [] and asked = ref 0 in
  Client.await ~deadline:(Unix.gettimeofday () +. 5.) client id (fun r ->
      Option.iter (fun v -> values := v :: !values) (Client.str "value" r);
      if Client.has_status "need-input" r then (
        incr asked;
        ignore (Client.send client "stdin" [ ("stdin", Bencode.Str answer) ])));
  (List.rev !values, !asked)

let () =
  check "code that waits for input makes the server ask for it"
    (eval_asking "read_line ()" "typed\n" = ([ "- : string = \"typed\"" ], 1));
  check "and again for every wait"
    (eval_asking "let a = read_line () in a ^ read_line ()" "ab\n" = ([ "- : string = \"abab\"" ], 2));
  check "an empty stdin is the end of input"
    (eval_asking "try read_line () with End_of_file -> \"eof\"" "" = ([ "- : string = \"eof\"" ], 1));
  check "and the next evaluation can read again"
    (eval_asking "read_line ()" "more\n" = ([ "- : string = \"more\"" ], 1));
  check "code that doesn't read gets asked nothing" (snd (eval_asking "Unix.sleepf 0.3" "") = 0)

let () =
  let file = Filename.temp_file "neotop" ".ml" in
  Out_channel.with_open_text file (fun oc -> output_string oc "let loaded = 41 + 1\n");
  let r = run "load-file" [ ("file-path", Bencode.Str file) ] in
  Sys.remove file;
  check "load-file evaluates the file" (r.values = [ "val loaded : int = 42" ]);
  let r = run "load-file" [ ("file-path", Bencode.Str "/no/such/file.ml") ] in
  check "load-file fails for a missing file" (r.status = Failed);
  let r = run "load-file" [ ("file", Bencode.Str "let sent = 1 +"); ("file-path", Bencode.Str "sent.ml") ] in
  check "load-file takes the contents, and names the file in errors"
    (r.status = Failed && contains ~sub:"File \"sent.ml\", line 1" r.err)

let () =
  let r = eval "#require \"str\";; Str.string_match (Str.regexp \"a+\") \"aaa\" 0" in
  check "#require loads a findlib package" (r.values = [ "- : bool = true" ])

let () =
  let session = Client.str "new-session" (Client.ask client "clone" []) in
  check "clone makes a session" (session <> None);
  let sessions = Client.ask client "ls-sessions" [] in
  check "ls-sessions lists it"
    (match Bencode.dict_get "sessions" sessions with
    | Some (Bencode.List l) -> List.mem (Bencode.Str (Option.get session)) l
    | _ -> false);
  let r = Client.ask client "eval" [ ("code", Bencode.Str "1"); ("session", Bencode.Str "nope") ] in
  check "an unknown session is an error" (Client.has_status "unknown-session" r);
  let r = Client.ask client "frobnicate" [] in
  check "an unknown op is an error" (Client.has_status "unknown-op" r && Client.has_status "done" r);
  check "and says which" (Client.str "op" r = Some "frobnicate")

let () =
  check "a server left alone exits with 0" (Launch.stop server = 0);
  check "the server exits with its client"
    (match Unix.kill server.pid 0 with exception Unix.Unix_error (Unix.ESRCH, _, _) -> true | () -> false);
  let init = Filename.temp_file "neotop" ".ml" in
  Out_channel.with_open_text init (fun ch -> output_string ch "print_newline ();;\nlet from_init = 1;;\n");
  let server = start [ "-init"; init ] in
  check "the init file gets loaded, and may print"
    ((eval ~client:server.client "from_init").values = [ "- : int = 1" ]);
  ignore (Launch.stop server);
  let server = start [ "-noinit" ] in
  check "#quit ends the server"
    (match eval ~client:server.client "#quit;;" with exception Client.Closed -> true | _ -> false);
  ignore (Launch.stop server);
  (* A dune project, loaded and loaded again after it changed. *)
  let project = Filename.temp_dir "neotop" "project" in
  let write name text = Out_channel.with_open_text (Filename.concat project name) (fun ch -> output_string ch text) in
  write "dune-project" "(lang dune 3.0)\n";
  write "dune" "(library (name shop))\n";
  write "shop.ml" "type drink = Tea\nlet price = function Tea -> 2\n";
  let home = Sys.getcwd () in
  Sys.chdir project;
  (* The tests run inside dune, and this one is a build of its own. *)
  Unix.putenv "INSIDE_DUNE" "";
  Unix.putenv "DUNE_ROOT" project;
  let server = start [ "-noinit" ] in
  Sys.chdir home;
  let dune = eval ~client:server.client in
  check "#reload builds a dune project and loads it"
    ((dune "#reload").status = Ok && (dune "Shop.price Shop.Tea").values = [ "- : int = 2" ]);
  write "shop.ml" "type drink = Tea | Mate\nlet price = function Tea -> 3 | Mate -> 4\n";
  check "and again after it changed, new types included"
    ((dune "#reload").status = Ok
    && (dune "Shop.price Shop.Tea, Shop.price Shop.Mate").values = [ "- : int * int = (3, 4)" ]);
  write "shop.ml" "let price = \n";
  check "a build that fails is an error, and what was loaded stays"
    (let r = dune "#reload" in
     r.status = Failed
     && contains ~sub:"shop.ml" r.err
     && contains ~sub:"dune couldn't build the project" r.err
     && (dune "Shop.price Shop.Mate").values = [ "- : int = 4" ]);
  ignore (Launch.stop server);
  (* ocaml's flags, and -require. *)
  let server =
    start [ "-noinit"; "-open"; "Printf"; "-open"; "Str"; "-require"; "str"; "-rectypes"; "-w"; "+a-70"; "-warn-error"; "+27" ]
  in
  let flagged = eval ~client:server.client in
  check "-open opens a module" ((flagged "sprintf \"%d\" 1").values = [ "- : string = \"1\"" ]);
  check "-require loads a package, and says nothing about it"
    (let r = flagged "Str.string_match (Str.regexp \"a\") \"a\" 0" in
     r.values = [ "- : bool = true" ] && r.out = "" && r.err = "");
  check "-open can name a module of a package that -require loads"
    ((flagged "string_match (regexp \"a\") \"a\" 0").values = [ "- : bool = true" ]);
  check "-rectypes allows recursive types" ((flagged "fun x -> x x").status = Ok);
  check "-w and -warn-error set the warnings"
    (let r = flagged "let f x = 1" in
     r.status = Failed && contains ~sub:"unused variable x" r.err);
  check "#typeof prints a signature, as in utop"
    ((flagged "#typeof \"List.map\"").out = "val map : ('a -> 'b) -> 'a list -> 'b list\n");
  ignore (Launch.stop server);
  let server = start [ "-noinit" ] in
  (try ignore (eval ~client:server.client "exit 3;;") with Client.Closed -> ());
  check "the server's exit status is the code's" (Launch.stop server = 3);
  finish ()
