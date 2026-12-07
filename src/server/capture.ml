type stream = Out | Err

let real_stdin = Unix.dup ~cloexec:true Unix.stdin
let real_stdout = Unix.dup ~cloexec:true Unix.stdout
let real_stderr = Unix.dup ~cloexec:true Unix.stderr

(* Held by whoever reads a pipe, so that [drain] and the pump threads never
   deliver the same stream's output out of order. *)
let lock = Mutex.create ()
let sink : (stream -> string -> unit) option ref = ref None
let pipes : (stream * Unix.file_descr) list ref = ref []
let stdin_writer = ref None
let chunk = Bytes.create 65536

(* Nobody to tell when there's nowhere left to write to. *)
let write fd s = try Neotop_nrepl.Transport.write_all fd s with Unix.Unix_error _ -> ()
let print = write real_stdout
let log = write real_stderr

let deliver stream s =
  match !sink with
  | Some f -> ( try f stream s with Sys.Break as e -> raise e | _ -> ())
  | None -> write (match stream with Out -> real_stdout | Err -> real_stderr) s

let readable fd =
  match Unix.select [ fd ] [] [] 0. with
  | [], _, _ -> false
  | _ -> true
  | exception Unix.Unix_error (Unix.EINTR, _, _) -> false

(* Call with [lock] held. *)
let read_some stream fd =
  match Unix.read fd chunk 0 (Bytes.length chunk) with
  | 0 -> ()
  | n -> deliver stream (Bytes.sub_string chunk 0 n)
  | exception Unix.Unix_error (Unix.EINTR, _, _) -> ()

let pump (stream, fd) =
  while true do
    (try ignore (Unix.select [ fd ] [] [] (-1.))
     with Unix.Unix_error (Unix.EINTR, _, _) -> ());
    Mutex.protect lock (fun () -> if readable fd then read_some stream fd)
  done

let redirect stream target =
  let r, w = Unix.pipe ~cloexec:true () in
  Unix.dup2 w target;
  Unix.close w;
  pipes := (stream, r) :: !pipes;
  ignore (Thread.create pump (stream, r))

let init () =
  flush stdout;
  flush stderr;
  redirect Out Unix.stdout;
  redirect Err Unix.stderr;
  let r, w = Unix.pipe ~cloexec:true () in
  Unix.dup2 r Unix.stdin;
  Unix.close r;
  stdin_writer := Some w

let set_sink s = Mutex.protect lock (fun () -> sink := s)

let drain () =
  Format.pp_print_flush Format.std_formatter ();
  Format.pp_print_flush Format.err_formatter ();
  flush stdout;
  flush stderr;
  Mutex.protect lock (fun () ->
      List.iter
        (fun (stream, fd) ->
          while readable fd do
            read_some stream fd
          done)
        !pipes)

let feed_stdin s = Option.iter (fun fd -> write fd s) !stdin_writer
