(** The toplevel itself. Everything here runs on the one thread that owns
    [Toploop]. *)

type outcome = Ok | Failed | Interrupted

val init : include_dirs:string list -> unit

val load_init_file : [ `Default | `File of string | `None ] -> unit
(** Loads the init file the standard toplevel would: [.ocamlinit] in the
    current directory, then [ocaml/init.ml] in the XDG config directory,
    then [~/.ocamlinit]. *)

val load_dune_project : unit -> bool
(** Builds the libraries of the dune project in the current directory and
    loads them, as [dune utop] does: what [dune ocaml top] prints, run.
    False when dune couldn't, having said why on standard error. [#reload]
    does it again, for the libraries as they are by then. *)

val attributes : (string, Parsetree.attributes) Hashtbl.t
(** The attributes of the values that phrases bound, by name. *)

val interrupt : unit -> unit
(** For a signal handler on the evaluator's thread. Raises [Sys.Break] if
    the toplevel is parsing or running a phrase, and otherwise leaves a
    note that ends the evaluation before its next phrase. *)

val clear_interrupt : unit -> unit
(** Forgets an interrupt that came for nothing. Whoever starts an
    evaluation calls it first. *)

val require : string list -> bool
(** Loads findlib packages, as [#require] would, and says whether that
    worked. What went wrong goes to the log. *)

val open_modules : string list -> bool
(** Opens modules, as [-open] does, and says whether that worked. What went
    wrong goes to the log. *)

val toplevel_name : string
(** The file name in the locations of what was typed at the toplevel. *)

type location = { start : int; stop : int; line : int; column : int }
(** Where an error is: the offsets in the code it starts and ends at, and
    the line, from 1, and the column, from 0, of its start. *)

val eval :
  ?name:string ->
  on_value:(string -> unit) ->
  on_error:(location option -> string -> unit) ->
  string ->
  outcome
(** Evaluates every phrase in the code, as [#use] would, the last [;;]
    being optional. [on_value] gets what the toplevel printed for a phrase,
    [on_error] the message of the one that failed, which ends the
    evaluation, and where in the code the compiler places it. *)

val type_of : string -> (string, string) result
(** The type of an expression, without evaluating it. *)

val print : Env.t -> (Format.formatter -> 'a -> unit) -> 'a -> string
(** Prints on a single line, with names as short as that environment
    allows. *)
