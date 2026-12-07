(** A connection to a neotop server. *)

type t
type response = (string * Neotop_nrepl.Bencode.t) list

exception Closed
(** The server went away in the middle of a request. *)

val connect : ?host:string -> int -> t

val of_fd : Unix.file_descr -> t
(** On a socket that's connected already. *)

val close : t -> unit

val send : t -> string -> response -> string
(** Sends a request for the op with these fields, and answers with its id. *)

val await : ?deadline:float -> t -> string -> (response -> unit) -> unit
(** Hands over the responses to the request with that id, up to the one
    that says [done]. Raises [Neotop_nrepl.Transport.Timeout] past the
    deadline, after which the request can be awaited again. *)

val ask : ?deadline:float -> t -> string -> response -> response
(** The final response to a request. *)

val interrupt : t -> string -> unit
(** Asks for the evaluation with that id to be interrupted, without waiting
    for the answer. *)

val has_status : string -> response -> bool
val str : string -> response -> string option
