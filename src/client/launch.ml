(* Starting neotop-server. *)

let server_command () =
  match Sys.getenv_opt "NEOTOP_SERVER" with
  | Some command -> command
  | None ->
      let dir = Filename.dirname Sys.executable_name in
      (* Next to the client when installed, and in dune's build directory. *)
      [ "neotop-server"; "server_main.bc" ]
      |> List.map (Filename.concat dir)
      |> List.find_opt Sys.file_exists
      |> Option.value ~default:"neotop-server"

(* Replaces the client with a server that stays up until it's stopped. *)
let exec args =
  let command = server_command () in
  try Unix.execvp command (Array.of_list (command :: args))
  with Unix.Unix_error (e, _, _) ->
    Printf.eprintf "neotop: can't start %s: %s\n" command (Unix.error_message e);
    exit 3

type server = { pid : int; client : Client.t }

(* A server of the client's own, on a socket only the two of them have:
   it's the server's standard input. The server exits when it closes. *)
let start args =
  let command = server_command () in
  let ours, theirs = Unix.socketpair ~cloexec:true Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  let argv = Array.of_list (command :: "--client-on-stdin" :: args) in
  match Unix.create_process command argv theirs Unix.stdout Unix.stderr with
  | exception Unix.Unix_error (e, _, _) ->
      Unix.close ours;
      Unix.close theirs;
      Error (Printf.sprintf "can't start %s: %s" command (Unix.error_message e))
  | pid ->
      Unix.close theirs;
      Ok { pid; client = Client.of_fd ours }

(* Answers with the server's exit status, which is the toplevel's: what
   the code gave [exit], say. *)
let stop server =
  Client.close server.client;
  match Unix.waitpid [] server.pid with
  | _, Unix.WEXITED status -> status
  | _, (Unix.WSIGNALED _ | Unix.WSTOPPED _) -> 1
  | exception Unix.Unix_error _ -> 0
