(** Indentation for OCaml, from its tokens. *)

val line : Lexer.t -> int -> int
(** The spaces the line that starts at that offset should start with, going
    by the code before it and the token the line begins with. A line inside
    a string or a comment keeps the ones it has. *)

val phrase : string -> string
(** A text with every line indented again. *)
