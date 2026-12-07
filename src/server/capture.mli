(** The toplevel's standard streams.

    Once [init] has run, file descriptors 0, 1 and 2 are pipes. What gets
    written to 1 and 2 goes to the sink, or to the server's own stdout and
    stderr when there is none. *)

type stream = Out | Err

val init : unit -> unit
(** Starts the threads that read the pipes, so the signals they shouldn't
    get have to be blocked by then. *)

val set_sink : (stream -> string -> unit) option -> unit

val drain : unit -> unit
(** Flushes the channels and hands the sink everything written so far. *)

val feed_stdin : string -> unit

val real_stdin : Unix.file_descr
(** What stdin was when the server started. *)

val print : string -> unit
(** Writes to the server's own stdout. *)

val log : string -> unit
(** Writes to the server's own stderr. *)
