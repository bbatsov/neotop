(** Completion from the toplevel's environment. *)

type candidate = {
  name : string;  (** The whole text to put in place of the prefix. *)
  kind : string;
  detail : string option;  (** A value's type, a field's, a constructor's. *)
}

val complete : string -> candidate list
