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

(* Standard input is a pipe the server writes to. Closing the end it
   writes to is the end of input, until [open_stdin] puts a new pipe in. *)
let stdin_lock = Mutex.create ()

let open_stdin () =
  Mutex.protect stdin_lock (fun () ->
      if !stdin_writer = None then (
        let r, w = Unix.pipe ~cloexec:true () in
        Unix.dup2 r Unix.stdin;
        Unix.close r;
        stdin_writer := Some w))

(* Nothing says that code is waiting for input, but a read holds the
   lock of [stdin] while it waits. So one thread keeps asking for that
   lock, with a read of nothing, and another one looks at how it's doing:
   a request that's still out after a while, with nothing in the pipe to
   read, is somebody waiting. That misses what reads the file descriptor
   without the channel. *)
let watch_lock = Mutex.create ()
let watched : (unit -> unit) option ref = ref None
let watching = Condition.create ()
let probing = ref false
let probe = Condition.create ()

let rec prober () =
  Mutex.protect watch_lock (fun () ->
      while not !probing do
        Condition.wait probe watch_lock
      done);
  (try ignore (input stdin Bytes.empty 0 0) with Sys_error _ -> ());
  Mutex.protect watch_lock (fun () -> probing := false);
  prober ()

(* Whether the wait going on has been reported. The reader can take the
   lock again for its next read before the request that's out gets it, so
   it's new input that makes a wait a new one. *)
let told = ref false

let rec watcher () =
  Mutex.protect watch_lock (fun () ->
      while !watched = None do
        Condition.wait watching watch_lock
      done);
  Thread.delay 0.05;
  Mutex.protect watch_lock (fun () ->
      if not !probing then (
        probing := true;
        told := false;
        Condition.signal probe)
      else if not (!told || readable Unix.stdin) then (
        Option.iter (fun f -> try f () with _ -> ()) !watched;
        told := true));
  watcher ()

let feed_stdin s =
  if s = "" then
    Mutex.protect stdin_lock (fun () ->
        Option.iter Unix.close !stdin_writer;
        stdin_writer := None)
  else (
    open_stdin ();
    (* On a copy of the descriptor: the write can wait for the reader,
       which is no time to hold the lock, and without it an end of input
       from another connection could close the descriptor under us. *)
    match Mutex.protect stdin_lock (fun () -> Option.map (Unix.dup ~cloexec:true) !stdin_writer) with
    | Some fd -> Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> write fd s)
    | None -> ());
  Mutex.protect watch_lock (fun () -> told := false)

let on_input_wanted f =
  if f <> None then open_stdin ();
  Mutex.protect watch_lock (fun () ->
      watched := f;
      Condition.signal watching)

let init () =
  flush stdout;
  flush stderr;
  redirect Out Unix.stdout;
  redirect Err Unix.stderr;
  open_stdin ();
  ignore (Thread.create prober ());
  ignore (Thread.create watcher ())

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

