(** What the toplevel knows about a name. *)

val lookup : string -> (string * Neotop_nrepl.Bencode.t) list option
(** The [info] of nREPL's [lookup] for a value, constructor, type, module
    or module type: its [name], [kind] and [sig], the [doc] comment when
    there is one, and the [file], [line] and [column] it was defined at. *)

val add_directive : unit -> unit
(** Adds [#doc], which prints that for a name. *)
