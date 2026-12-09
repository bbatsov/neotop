(* The REPL. On a terminal it reads phrases with the line editor. Anywhere
   else, a pipe or a terminal that can't do much, it reads plain lines. *)

open Neotop_nrepl

let capable () =
  Unix.isatty Unix.stdin && Unix.isatty Unix.stdout
  && match Sys.getenv_opt "TERM" with None | Some ("" | "dumb") -> false | Some _ -> true

let banner client =
  (match Bencode.dict_get "versions" (Client.ask client "describe" []) with
  | Some (Bencode.Dict v) ->
      Printf.printf "neotop %s, OCaml %s\n"
        (Option.value ~default:"?" (Bencode.dict_get_str "neotop" v))
        (Option.value ~default:"?" (Bencode.dict_get_str "ocaml" v))
  | _ -> ());
  print_string "Enter #help;; for help.\n\n"

(* Plain lines: a phrase ends with the line that ends it. *)
let read_plain ~prompt =
  let phrase = Buffer.create 256 in
  (* Only a line with a terminator, or the end of the comment after one,
     can end a phrase. The others aren't worth lexing it all again for. *)
  let may_end line = Lexer.find_from line 0 ";;" <> None || Lexer.find_from line 0 "*)" <> None in
  let rec read () =
    let fresh = Buffer.length phrase = 0 in
    if prompt then (
      print_string (if fresh then "# " else "  ");
      flush stdout);
    match In_channel.input_line stdin with
    | None -> if fresh then None else Some (Buffer.contents phrase)
    | Some line when fresh && String.trim line = "" -> read ()
    | Some line ->
        if not fresh then Buffer.add_char phrase '\n';
        Buffer.add_string phrase line;
        if may_end line && Lexer.ends_phrase (Lexer.lex (Buffer.contents phrase)) then
          Some (Buffer.contents phrase)
        else read ()
    | exception Sys.Break ->
        print_string "\nInterrupted.\n";
        Buffer.clear phrase;
        read ()
  in
  (* Ctrl-C only raises here, where there's a line to give up on. *)
  Sys.catch_break true;
  Fun.protect ~finally:(fun () -> Sys.set_signal Sys.sigint Sys.Signal_ignore) read

(* What the editor asks the server. A server that's busy evaluating for
   someone else answers late, and the editor doesn't wait for it. *)
let ask client ~wait op fields =
  try Some (Client.ask ~deadline:(Unix.gettimeofday () +. wait) client op fields)
  with Transport.Timeout -> None

let complete client ?directive ?labels_of prefix =
  let context =
    Option.fold ~none:[] ~some:(fun d -> [ ("ocaml/directive", Bencode.Str d) ]) directive
    @ Option.fold ~none:[] ~some:(fun f -> [ ("ocaml/labels-of", Bencode.Str f) ]) labels_of
  in
  match ask client ~wait:1. "completions" (("prefix", Bencode.Str prefix) :: context) with
  | None -> []
  | Some response -> (
      match Bencode.dict_get "completions" response with
      | Some (Bencode.List candidates) ->
          List.filter_map
            (function
              | Bencode.Dict c ->
                  let detail =
                    match Bencode.dict_get_str "sig" c with
                    | Some _ as s -> s
                    | None -> Bencode.dict_get_str "type" c
                  in
                  Option.map
                    (fun name -> { Editor.name; detail = Option.value ~default:"" detail })
                    (Bencode.dict_get_str "candidate" c)
              | _ -> None)
            candidates
      | _ -> [])

(* The line under the input: what the function being applied takes, with
   the parameter the argument at the cursor goes into standing out. For
   what isn't a function, a constructor say, its signature. *)
let hint client (call : Lexer.call) : Editor.hint =
  let fields =
    [ ("sym", Bencode.Str call.head); ("given", Bencode.List (List.map (fun l -> Bencode.Str l) call.given)) ]
    @ Option.fold ~none:[] ~some:(fun l -> [ ("label", Bencode.Str l) ]) call.label
  in
  let eldoc = ask client ~wait:0.3 "ocaml/eldoc" fields in
  match Option.map (fun r -> (Bencode.dict_get "params" r, Bencode.dict_get_str "return" r)) eldoc with
  | Some (Some (Bencode.List params), Some return) ->
      let active = match Option.bind eldoc (Bencode.dict_get "active") with Some (Bencode.Int i) -> i | _ -> -1 in
      let param i = function
        | Bencode.Dict p ->
            let ty = Option.value ~default:"?" (Bencode.dict_get_str "type" p) in
            let text =
              match Bencode.dict_get_str "label" p with
              | Some l -> (if Bencode.dict_get "optional" p = None then "~" else "?") ^ l ^ ":" ^ ty
              | None -> ty
            in
            [ (text, i = active); (" -> ", false) ]
        | _ -> []
      in
      ((call.head ^ " : ", false) :: List.concat (List.mapi param params)) @ [ (return, false) ]
  | _ -> (
      match
        Option.bind (ask client ~wait:0.3 "lookup" [ ("sym", Bencode.Str call.head) ]) (Bencode.dict_get "info")
      with
      | Some (Bencode.Dict info) -> (
          match Bencode.dict_get_str "sig" info with
          | Some s -> [ (String.concat " " (List.map String.trim (String.split_on_char '\n' s)), false) ]
          | None -> [])
      | _ -> [])

(* What's typed while an evaluation runs is for the program's standard
   input. *)
let forward_stdin client =
  let buffer = Bytes.create 4096 and closed = ref false in
  fun () ->
    if not !closed then
      match Unix.select [ Unix.stdin ] [] [] 0. with
      | [], _, _ -> ()
      | _ -> (
          match Unix.read Unix.stdin buffer 0 (Bytes.length buffer) with
          | 0 -> closed := true
          | n -> ignore (Client.send client "stdin" [ ("stdin", Bencode.Str (Bytes.sub_string buffer 0 n)) ]))

let run client =
  let tty = Unix.isatty Unix.stdin in
  let editing = capable () in
  let settings = if editing then Config.load () else Config.parse [] in
  if tty then banner client;
  (* Ctrl-C never ends the REPL. What it does depends on where it comes:
     see [read_plain] and [Evaluation.run]. The editor gets it as a key. *)
  Sys.set_signal Sys.sigint Sys.Signal_ignore;
  (* Whether the output so far ends a line, since the editor draws from
     the start of one. *)
  let fresh = ref true in
  let print channel s =
    if s <> "" then (
      flush stdout;
      output_string channel s;
      flush channel;
      fresh := s.[String.length s - 1] = '\n')
  in
  (* Where an error is gets marked in the phrase itself, while that's
     still the last thing on the screen. *)
  let printed = ref false and mark = ref (fun _ _ -> ()) in
  let print channel s =
    printed := !printed || s <> "";
    print channel s
  in
  let evaluate code =
    printed := false;
    ignore
      (Evaluation.run
         ?tick:(if editing then Some (forward_stdin client) else None)
         ?on_need_input:(if editing then None else Some (Evaluation.send_line client))
         ~on_error_at:(fun start stop -> if not !printed then !mark start stop)
         ~on_out:(print stdout) ~on_err:(print stderr)
         ~on_value:(fun v -> print stdout ((if editing then Theme.highlight v else v) ^ "\n"))
         client "eval" [ ("code", Bencode.Str code) ])
  in
  let read =
    if editing then (
      (* Leaving through [exit] is what puts the terminal back. *)
      List.iter
        (fun signal -> Sys.set_signal signal (Sys.Signal_handle (fun _ -> exit 1)))
        [ Sys.sigterm; Sys.sighup ];
      let editor = Editor.create ~vi:settings.vi ~complete:(complete client) ~hint:(hint client) (History.load ()) in
      let term = Terminal.stdio () in
      mark := Editor.underline editor term;
      let rec read () =
        if not !fresh then print stdout "\n";
        flush stdout;
        match Terminal.with_raw (fun () -> Editor.read editor term) with
        | Editor.Phrase code -> Some code
        | Editor.Interrupted -> read ()
        | Editor.Eof -> None
      in
      read)
    else fun () ->
      match read_plain ~prompt:tty with
      | None -> if tty then print_newline (); None
      | code -> code
  in
  let rec loop () =
    match read () with
    | None -> ()
    | Some code ->
        evaluate code;
        loop ()
  in
  try loop () with Client.Closed -> ()
