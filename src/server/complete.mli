(** Completion from the toplevel's environment. *)

type candidate = {
  name : string;  (** The whole text to put in place of the prefix. *)
  kind : string;
  detail : string option;  (** A value's type, a field's, a constructor's. *)
}

val complete : string -> candidate list

val argument : directive:string -> string -> candidate list
(** What the string a directive takes could be, given how it starts:
    packages for [require], files for the directives that take one. The
    directive comes without its [#]. *)
