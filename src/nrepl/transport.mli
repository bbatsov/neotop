(** Bencode messages over a socket. *)

type t

val of_fd : Unix.file_descr -> t

val connect : ?host:string -> int -> t
(** Connects to a server on [host], 127.0.0.1 unless given. Raises
    [Unix.Unix_error] when nothing listens there. *)

val write_all : Unix.file_descr -> string -> unit
(** Writes the whole string, however many writes and signals that takes. *)

val send : t -> Bencode.t -> unit
(** Safe to call from several threads. *)

exception Timeout

val recv : ?deadline:float -> t -> Bencode.t option
(** The next message, or [None] once the other side has closed. With a
    [deadline], a [Unix.gettimeofday] time, raises [Timeout] when nothing
    whole has arrived by then. Only one thread may read. *)

val close : t -> unit
