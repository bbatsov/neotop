(** What the toplevel knows about a name. *)

val lookup : string -> (string * Neotop_nrepl.Bencode.t) list option
(** The [info] of nREPL's [lookup] for a value, constructor, type, module
    or module type: its [name], [kind] and [sig], the [doc] comment when
    there is one, and the [file], [line] and [column] it was defined at. *)

val eldoc : given:string list -> label:string option -> string -> (string * Neotop_nrepl.Bencode.t) list option
(** What a function takes, for showing while its arguments get typed:
    [params], each with its [type] and, when it has one, its [label] and
    whether it's [optional], the [return] type, and [active], the index of
    the parameter the argument being typed goes into. [given] has the label
    of each argument that's there already, or an empty string for one
    without, and [label] is the label of the one being typed. Nothing for
    what isn't a function. *)

val add_directive : unit -> unit
(** Adds [#doc], which prints that for a name, and utop's [#typeof]. *)
