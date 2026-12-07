type t = {
  fd : Unix.file_descr;
  write_lock : Mutex.t;
  mutable closed : bool;
  mutable pending : string;
  mutable pos : int;  (* how much of [pending] has been handed over *)
  chunk : Bytes.t;
}

exception Timeout

let of_fd fd =
  { fd; write_lock = Mutex.create (); closed = false; pending = ""; pos = 0; chunk = Bytes.create 65536 }

let connect ?(host = "127.0.0.1") port =
  let fd = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  (try
     Unix.setsockopt fd Unix.TCP_NODELAY true;
     Unix.connect fd (Unix.ADDR_INET (Unix.inet_addr_of_string host, port))
   with e ->
     Unix.close fd;
     raise e);
  of_fd fd

let write_all fd s =
  let rec go pos =
    if pos < String.length s then
      match Unix.write_substring fd s pos (String.length s - pos) with
      | n -> go (pos + n)
      | exception Unix.Unix_error (Unix.EINTR, _, _) -> go pos
  in
  go 0

let send t msg =
  let s = Bencode.encode msg in
  (* The descriptor of a closed connection may be another one's by now. *)
  Mutex.protect t.write_lock (fun () -> if not t.closed then write_all t.fd s)

let rec wait_readable t deadline =
  let left = deadline -. Unix.gettimeofday () in
  if left <= 0. then raise Timeout;
  match Unix.select [ t.fd ] [] [] left with
  | [], _, _ -> raise Timeout
  | _ -> ()
  | exception Unix.Unix_error (Unix.EINTR, _, _) -> wait_readable t deadline

let rec recv ?deadline t =
  match Bencode.decode ~pos:t.pos t.pending with
  | Some (msg, next) ->
      t.pos <- next;
      Some msg
  | None -> (
      Option.iter (wait_readable t) deadline;
      match Unix.read t.fd t.chunk 0 (Bytes.length t.chunk) with
      | 0 -> None
      | n ->
          t.pending <- String.sub t.pending t.pos (String.length t.pending - t.pos) ^ Bytes.sub_string t.chunk 0 n;
          t.pos <- 0;
          recv ?deadline t
      | exception Unix.Unix_error (Unix.EINTR, _, _) -> recv ?deadline t
      | exception Unix.Unix_error ((Unix.ECONNRESET | Unix.EBADF), _, _) ->
          None)

let close t =
  Mutex.protect t.write_lock (fun () ->
      if not t.closed then (
        t.closed <- true;
        try Unix.close t.fd with Unix.Unix_error _ -> ()))
