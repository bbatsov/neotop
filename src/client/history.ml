(* What was entered before, newest first, kept in a file between runs. *)

type t = { mutable entries : string list; file : string option }

let limit = 1000

let default_file () =
  let state =
    match Sys.getenv_opt "XDG_STATE_HOME" with
    | Some dir when dir <> "" -> Some dir
    | _ -> Option.map (fun home -> Filename.concat home ".local/state") (Sys.getenv_opt "HOME")
  in
  Option.map (fun dir -> Filename.concat (Filename.concat dir "neotop") "history") state

(* An entry is a line of the file, so its own newlines are escaped. *)
let escape entry =
  String.concat "\\n" (String.split_on_char '\n' (String.concat "\\\\" (String.split_on_char '\\' entry)))

let unescape line =
  let out = Buffer.create (String.length line) in
  let rec go i =
    if i < String.length line then
      if line.[i] = '\\' && i + 1 < String.length line then (
        Buffer.add_char out (if line.[i + 1] = 'n' then '\n' else line.[i + 1]);
        go (i + 2))
      else (
        Buffer.add_char out line.[i];
        go (i + 1))
  in
  go 0;
  Buffer.contents out

let rec mkdir_p dir =
  if not (Sys.file_exists dir) then (
    mkdir_p (Filename.dirname dir);
    Unix.mkdir dir 0o700)

(* History is a convenience: a file that can't be written is no reason to
   stop the REPL. *)
let write flags file entries =
  try
    mkdir_p (Filename.dirname file);
    Out_channel.with_open_gen flags 0o600 file (fun ch ->
        List.iter (fun entry -> Out_channel.output_string ch (escape entry ^ "\n")) entries)
  with Sys_error _ | Unix.Unix_error _ -> ()

let load ?file () =
  let file = match file with Some _ -> file | None -> default_file () in
  let lines =
    match file with
    | Some file when Sys.file_exists file -> (
        try In_channel.with_open_bin file In_channel.input_lines with Sys_error _ -> [])
    | _ -> []
  in
  let entries = List.rev_map unescape (List.filter (fun line -> line <> "") lines) in
  let entries =
    if List.length entries > 2 * limit then (
      let kept = List.filteri (fun i _ -> i < limit) entries in
      Option.iter (fun file -> write [ Open_wronly; Open_creat; Open_trunc ] file (List.rev kept)) file;
      kept)
    else entries
  in
  { entries; file }

let add t entry =
  if entry <> "" && List.nth_opt t.entries 0 <> Some entry then (
    t.entries <- entry :: t.entries;
    Option.iter (fun file -> write [ Open_wronly; Open_creat; Open_append ] file [ entry ]) t.file)
