(** The bencode codec nREPL speaks on the wire. *)

type t =
  | Int of int
  | Str of string
  | List of t list
  | Dict of (string * t) list
      (** Entries stay in the order they were read. The encoder sorts them
          by key, as bencode requires. *)

exception Error of string

val encode : t -> string

val decode : ?pos:int -> string -> (t * int) option
(** [decode ?pos s] reads the value at [pos], and answers with it and the
    index after it, or [None] when [s] ends in the middle of a value, so a
    reader can wait for more bytes and try again. Raises [Error] on input
    that isn't bencode. *)

val dict_get : string -> (string * t) list -> t option
val dict_get_str : string -> (string * t) list -> string option
