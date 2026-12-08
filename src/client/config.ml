(* The settings, from a file of lines like

     theme = tokyo-night
     keys = vi
     color.keyword = #c678dd bold

   Lines that start with a # are comments. *)

type t = { mutable vi : bool }

let file () =
  let dir =
    match Sys.getenv_opt "XDG_CONFIG_HOME" with
    | Some dir when dir <> "" -> Some dir
    | _ -> Option.map (fun home -> Filename.concat home ".config") (Sys.getenv_opt "HOME")
  in
  Option.map (fun dir -> Filename.concat (Filename.concat dir "neotop") "config") dir

(* Applies one setting, or says what's wrong with it. *)
let set t key value =
  match key with
  | "theme" -> (
      match List.assoc_opt value Theme.themes with
      | Some theme -> Ok (Theme.theme := theme)
      | None ->
          Error
            (Printf.sprintf "there's no theme called %s, only %s" value
               (String.concat ", " (List.map fst Theme.themes))))
  | "keys" -> (
      match value with
      | "vi" -> Ok (t.vi <- true)
      | "emacs" -> Ok (t.vi <- false)
      | _ -> Error "keys is emacs or vi")
  | _ when String.starts_with ~prefix:"color." key -> (
      let name = String.sub key 6 (String.length key - 6) in
      match (List.assoc_opt name Theme.names, Theme.look_of_string value) with
      | None, _ -> Error (Printf.sprintf "there's no style called %s" name)
      | _, None -> Error (Printf.sprintf "%s isn't a color: it takes a name like red or bright-blue, or #rrggbb, and bold, faint, italic, underline or reverse" value)
      | Some style, Some look -> Ok (Theme.overrides := (style, look) :: List.remove_assq style !Theme.overrides))
  | _ -> Error (Printf.sprintf "there's no setting called %s" key)

(* Reads the settings from lines. What's wrong with a line gets reported
   with its number, and the other lines still count. *)
let parse ?(report = fun _ _ -> ()) lines =
  let t = { vi = false } in
  List.iteri
    (fun i line ->
      let line = String.trim line in
      if line <> "" && line.[0] <> '#' then
        match String.index_opt line '=' with
        | None -> report (i + 1) "a setting is written name = value"
        | Some eq -> (
            let key = String.trim (String.sub line 0 eq) in
            let value = String.trim (String.sub line (eq + 1) (String.length line - eq - 1)) in
            match set t key value with Ok () -> () | Error message -> report (i + 1) message))
    lines;
  t

let load () =
  match file () with
  | Some file when Sys.file_exists file -> (
      let report line message = Printf.eprintf "neotop: %s, line %d: %s\n%!" file line message in
      match In_channel.with_open_text file In_channel.input_lines with
      | lines -> parse ~report lines
      | exception Sys_error message ->
          Printf.eprintf "neotop: %s\n%!" message;
          parse [])
  | _ -> parse []
