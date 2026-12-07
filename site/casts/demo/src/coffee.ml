type drink = Espresso | Latte | Flat_white | Filter

type order = { id : int; customer : string; drinks : drink list }

let price = function
  | Espresso -> 2.5
  | Latte -> 3.8
  | Flat_white -> 3.6
  | Filter -> 3.

let total order = List.fold_left (fun sum drink -> sum +. price drink) 0. order.drinks

let orders =
  [
    { id = 1; customer = "Xavier"; drinks = [ Flat_white; Espresso ] };
    { id = 2; customer = "Jane"; drinks = [ Filter ] };
    { id = 3; customer = "Gabriel"; drinks = [ Latte; Latte; Espresso ] };
  ]

let find id = List.find_opt (fun order -> order.id = id) orders

let receipt order = Printf.sprintf "%s: %.2f" order.customer (total order)
