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
(** Gives the toplevel's standard input more to read. An empty string is
    the end of input, for what's running now. *)

val on_input_wanted : (unit -> unit) option -> unit
(** What to call when code waits for standard input with nothing there to
    read, once for every wait. Setting it also opens standard input again
    after an end of input. *)

val real_stdin : Unix.file_descr
(** What stdin was when the server started. *)

val print : string -> unit
(** Writes to the server's own stdout. *)

val log : string -> unit
(** Writes to the server's own stderr. *)
