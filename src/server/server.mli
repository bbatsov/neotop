(** The nREPL server around the toplevel. *)

val main : unit -> unit
(** Parses the command line, starts listening and runs the toplevel on the
    calling thread, which has to be the program's main one. Doesn't return.
    A custom toplevel is a bytecode executable that links the libraries it
    wants and calls this. *)
