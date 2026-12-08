(** The line editor. *)

type t

type candidate = { name : string; detail : string }
(** A completion, and what to say about it: its type or its kind. *)

type hint = (string * bool) list
(** A line to show under the input, in pieces: each one's text, and whether
    it stands out. *)

val create :
  ?vi:bool ->
  ?complete:(?directive:string -> ?labels_of:string -> string -> candidate list) ->
  ?hint:(Lexer.call -> hint) ->
  History.t ->
  t
(** [complete] gives the completions of a prefix, which is the start of a
    name, of the string that [directive] takes, or of a label of the
    function [labels_of] names. [hint] gives the line to
    show under the input for a function being applied. With [vi] the keys
    are vi's, starting in insert mode. *)

type result = Phrase of string | Interrupted | Eof

val read : t -> Terminal.t -> result
(** Reads a phrase, up to its terminator, and adds it to the history. The
    terminal has to be in raw mode: see [Terminal.with_raw]. *)

val underline : t -> Terminal.t -> int -> int -> unit
(** Marks where an error is in the phrase [read] just answered with, between
    two of its offsets, by drawing it again over itself. Only right after
    [read], before anything else gets printed. *)

(** {1 The parts of [read]} *)

type outcome = Continue | Submit of string | Interrupt | End_of_input | Clear_screen

val feed : t -> Keys.t -> outcome
val refresh_hint : t -> bool
val draw : ?final:bool -> t -> Terminal.t -> unit
val text : t -> string
