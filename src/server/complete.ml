type candidate = { name : string; kind : string; detail : string option }

let keywords =
  [
    "and"; "as"; "assert"; "begin"; "class"; "constraint"; "do"; "done";
    "downto"; "effect"; "else"; "end"; "exception"; "external"; "false";
    "for"; "fun"; "function"; "functor"; "if"; "in"; "include"; "inherit";
    "initializer"; "lazy"; "let"; "match"; "method"; "module"; "mutable";
    "new"; "nonrec"; "object"; "of"; "open"; "private"; "rec"; "sig";
    "struct"; "then"; "to"; "true"; "try"; "type"; "val"; "virtual"; "when";
    "while"; "with";
  ]

let is_word name =
  name <> ""
  && match name.[0] with 'a' .. 'z' | 'A' .. 'Z' | '_' -> true | _ -> false

let contains_double_underscore s =
  let rec go i = i + 1 < String.length s && ((s.[i] = '_' && s.[i + 1] = '_') || go (i + 1)) in
  go 0

(* The modules on the load path that nothing has loaded yet. *)
let modules_on_load_path () =
  List.concat_map
    (fun dir ->
      match Sys.readdir dir with
      | files ->
          Array.to_list files
          |> List.filter_map (fun f ->
                 if Filename.check_suffix f ".cmi" then
                   Some (String.capitalize_ascii (Filename.chop_suffix f ".cmi"))
                 else None)
      | exception Sys_error _ -> [])
    (Load_path.get_path_list ())

let type_string env ty =
  try Some (Evaluator.print env Printtyp.type_scheme ty) with _ -> None

let in_env prefix =
  let env = !Toploop.toplevel_env in
  let qualifier, base =
    match String.rindex_opt prefix '.' with
    | Some i ->
        ( Some (String.sub prefix 0 i),
          String.sub prefix (i + 1) (String.length prefix - i - 1) )
    | None -> (None, prefix)
  in
  let lid =
    Option.bind qualifier (fun q -> Longident.unflatten (String.split_on_char '.' q))
  in
  if qualifier <> None && lid = None then []
  else
    let matches name =
      String.starts_with ~prefix:base name
      && is_word name
      && (contains_double_underscore base || not (contains_double_underscore name))
    in
    let full name = match qualifier with Some q -> q ^ "." ^ name | None -> name in
    let add kind ?ty name acc =
      if matches name then { name = full name; kind; detail = Option.bind ty (type_string env) } :: acc
      else acc
    in
    let fold f = try f lid env [] with Not_found | Env.Error _ -> [] in
    let values =
      fold
        (Env.fold_values (fun name _ (vd : Types.value_description) acc ->
             add "value" ~ty:vd.val_type name acc))
    in
    let constructors =
      fold
        (Env.fold_constructors (fun (c : Data_types.constructor_description) acc ->
             add "constructor" ~ty:c.cstr_res c.cstr_name acc))
    in
    let labels =
      fold
        (Env.fold_labels (fun (l : Data_types.label_description) acc ->
             add "field" ~ty:l.lbl_arg l.lbl_name acc))
    in
    let types = fold (Env.fold_types (fun name _ _ acc -> add "type" name acc)) in
    let modules = fold (Env.fold_modules (fun name _ _ acc -> add "module" name acc)) in
    let modtypes =
      fold (Env.fold_modtypes (fun name _ _ acc -> add "module-type" name acc))
    in
    let unqualified =
      if qualifier <> None then []
      else
        List.fold_left (fun acc m -> add "module" m acc) [] (modules_on_load_path ())
        @ if base = "" then [] else List.fold_left (fun acc k -> add "keyword" k acc) [] keywords
    in
    List.concat [ values; constructors; labels; types; modules; modtypes; unqualified ]

let directives prefix =
  Toploop.all_directive_names ()
  |> List.filter_map (fun d ->
         let name = "#" ^ d in
         if String.starts_with ~prefix name then
           Some { name; kind = "directive"; detail = None }
         else None)

let complete prefix =
  let candidates =
    if String.starts_with ~prefix:"#" prefix then directives prefix else in_env prefix
  in
  (* The environment lists what's shadowed too, newest first, so the first
     candidate of a name and kind is the one in scope. *)
  let seen = Hashtbl.create 64 in
  List.filter
    (fun c ->
      let key = (c.name, c.kind) in
      if Hashtbl.mem seen key then false
      else (
        Hashtbl.add seen key ();
        true))
    candidates
  |> List.stable_sort (fun a b -> String.compare a.name b.name)

(* What can go in the string a directive takes: a findlib package for
   #require, and a file for the ones that read or load one. *)

let packages prefix =
  Fl_package_base.list_packages ()
  |> List.filter (String.starts_with ~prefix)
  |> List.map (fun name ->
         (* A description can run to several lines, and the first says it. *)
         let detail =
           match String.split_on_char '\n' (Findlib.package_property [] name "description") with
           | line :: _ -> Some (String.trim line)
           | [] | (exception Not_found) -> None
         in
         { name; kind = "package"; detail })

let files prefix =
  (* What was typed of the directory stays as it was typed. *)
  let dir, base =
    match String.rindex_opt prefix '/' with
    | Some slash -> (String.sub prefix 0 (slash + 1), String.sub prefix (slash + 1) (String.length prefix - slash - 1))
    | None -> ("", prefix)
  in
  match Sys.readdir (if dir = "" then "." else dir) with
  | exception Sys_error _ -> []
  | entries ->
      Array.to_list entries
      |> List.filter (fun entry ->
             String.starts_with ~prefix:base entry && (base <> "" || entry.[0] <> '.'))
      |> List.map (fun entry ->
             let name = dir ^ entry in
             if try Sys.is_directory name with Sys_error _ -> false then
               { name = name ^ "/"; kind = "directory"; detail = None }
             else { name; kind = "file"; detail = None })

let argument ~directive prefix =
  let candidates =
    match directive with
    | "require" -> packages prefix
    | "use" | "use_output" | "mod_use" | "load" | "load_rec" | "directory" | "remove_directory" | "cd" ->
        files prefix
    | _ -> []
  in
  List.sort (fun a b -> String.compare a.name b.name) candidates
