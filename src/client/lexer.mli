(** OCaml's tokens, as far as a line editor needs them. It lexes and never
    parses, and it never fails. *)

type kind =
  | Keyword
  | Lident  (** a value's name, with the modules that qualify it *)
  | Uident  (** a constructor's or a module's *)
  | Number
  | String
  | Char
  | Comment
  | Operator
  | Open
  | Close
  | Separator  (** a comma or a semicolon *)
  | Terminator  (** the double semicolon *)
  | Directive
  | Label
  | Typevar

type token = { kind : kind; start : int; stop : int }
(** [stop] is the offset after the token's last byte. *)

type t = { source : string; tokens : token list; unfinished : bool }
(** A text and its tokens. [unfinished] says a string or a comment is still
    open at the end. *)

val lex : string -> t

val ends_phrase : t -> bool
(** Whether the last thing in the text is the terminator of a phrase. *)

val prefix_at : t -> int -> (int * string) option
(** The name to complete before that offset, and where it starts. *)

val argument_at : t -> int -> (int * string * string) option
(** For an offset in the string a directive takes: where the part to
    complete starts, the directive's name and that part. *)

type call = { head : string; given : string list; label : string option }
(** A function being applied: its name, the arguments before the one at the
    cursor, as the label of each or an empty string for one without, and
    the label of the one at the cursor when it has one. *)

val call_at : t -> int -> call option
(** The application around that offset. *)

val head_at : t -> int -> string option
(** The name of the function being applied around that offset. *)

val matching : t -> int -> (int * int) option
(** The offsets of the delimiter at or before that offset and of the one
    that matches it. *)

val is_ident : char -> bool
(** Whether a name can have that character in it. *)

val char_length : string -> int -> int
(** The bytes of the UTF-8 character starting at that offset. *)

val find_from : string -> int -> string -> int option
(** Where a substring first is, from that offset on. *)
