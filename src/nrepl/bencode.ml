type t =
  | Int of int
  | Str of string
  | List of t list
  | Dict of (string * t) list

exception Error of string

let buf_add_int buf n = Buffer.add_string buf (string_of_int n)

let rec encode_into buf = function
  | Int n ->
      Buffer.add_char buf 'i';
      buf_add_int buf n;
      Buffer.add_char buf 'e'
  | Str s ->
      buf_add_int buf (String.length s);
      Buffer.add_char buf ':';
      Buffer.add_string buf s
  | List xs ->
      Buffer.add_char buf 'l';
      List.iter (encode_into buf) xs;
      Buffer.add_char buf 'e'
  | Dict pairs ->
      let sorted =
        List.sort (fun (a, _) (b, _) -> String.compare a b) pairs
      in
      Buffer.add_char buf 'd';
      List.iter
        (fun (k, v) ->
          encode_into buf (Str k);
          encode_into buf v)
        sorted;
      Buffer.add_char buf 'e'

let encode v =
  let buf = Buffer.create 64 in
  encode_into buf v;
  Buffer.contents buf

(* The decoder answers None for truncated input and raises Error for input
   that is not bencode.

   We use an exception for "need more bytes" so the recursive helpers
   below can bail out cleanly. *)
exception Truncated

let decode ?(pos = 0) str =
  let len = String.length str in
  let need i =
    if i >= len then raise Truncated
  in
  let find_char c start =
    match String.index_from_opt str start c with
    | None -> raise Truncated
    | Some i -> i
  in
  let parse_int_to_e start =
    let e_idx = find_char 'e' start in
    let s = String.sub str start (e_idx - start) in
    let n =
      try int_of_string s
      with _ -> raise (Error ("bad integer: " ^ s))
    in
    (n, e_idx + 1)
  in
  let rec parse i =
    need i;
    match str.[i] with
    | 'i' ->
        let n, j = parse_int_to_e (i + 1) in
        (Int n, j)
    | '0' .. '9' ->
        let colon = find_char ':' i in
        let blen =
          try int_of_string (String.sub str i (colon - i))
          with _ -> raise (Error "bad bytestring length")
        in
        if blen < 0 then raise (Error "negative bytestring length");
        let data_start = colon + 1 in
        let data_end = data_start + blen in
        if data_end > len then raise Truncated;
        (Str (String.sub str data_start blen), data_end)
    | 'l' ->
        let rec loop acc j =
          need j;
          if str.[j] = 'e' then (List (List.rev acc), j + 1)
          else
            let v, j' = parse j in
            loop (v :: acc) j'
        in
        loop [] (i + 1)
    | 'd' ->
        let rec loop acc j =
          need j;
          if str.[j] = 'e' then (Dict (List.rev acc), j + 1)
          else
            let k, j1 = parse j in
            let v, j2 = parse j1 in
            let key =
              match k with
              | Str s -> s
              | _ -> raise (Error "non-string dict key")
            in
            loop ((key, v) :: acc) j2
        in
        loop [] (i + 1)
    | c -> raise (Error (Printf.sprintf "unexpected byte %C at %d" c i))
  in
  try Some (parse pos) with Truncated -> None

let dict_get key alist = List.assoc_opt key alist

let dict_get_str key alist =
  match dict_get key alist with
  | Some (Str s) -> Some s
  | _ -> None
