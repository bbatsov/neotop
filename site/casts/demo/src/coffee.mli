(** A small coffee shop, to have something to play with. *)

type drink = Espresso | Latte | Flat_white | Filter

type order = { id : int; customer : string; drinks : drink list }

val price : drink -> float
(** What a drink costs. *)

val total : order -> float
(** [total order] is what the order's drinks cost together. *)

val orders : order list
(** Today's orders. *)

val find : int -> order option
(** [find id] is the order with that id, if there is one. *)

val receipt : order -> string
(** A line about an order: who it's for and what it comes to. *)
