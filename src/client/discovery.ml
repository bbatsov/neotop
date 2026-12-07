let port_file = ".nrepl-port"

(* The port in the nearest .nrepl-port, from the current directory up. *)
let find_port () =
  let rec search dir =
    let file = Filename.concat dir port_file in
    let port =
      if Sys.file_exists file then
        try int_of_string_opt (String.trim (In_channel.with_open_text file In_channel.input_all))
        with Sys_error _ -> None
      else None
    in
    match port with
    | Some _ -> port
    | None ->
        let parent = Filename.dirname dir in
        if parent = dir then None else search parent
  in
  search (Sys.getcwd ())
