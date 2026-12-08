(* Enough of OCaml's lexical structure for a line editor: where a phrase
   ends, what to color, which delimiters match and what the cursor is on.
   It doesn't parse, on purpose, and it never fails: anything it doesn't
   know is an operator. *)

type kind =
  | Keyword
  | Lident
  | Uident
  | Number
  | String
  | Char
  | Comment
  | Operator
  | Open
  | Close
  | Separator
  | Terminator
  | Directive
  | Label
  | Typevar

type token = { kind : kind; start : int; stop : int }
type t = { source : string; tokens : token list; unfinished : bool }

let keywords = Hashtbl.create 64

let () =
  List.iter
    (fun keyword -> Hashtbl.replace keywords keyword ())
    [
      "and"; "as"; "asr"; "assert"; "begin"; "class"; "constraint"; "do"; "done";
      "downto"; "effect"; "else"; "end"; "exception"; "external"; "false"; "for";
      "fun"; "function"; "functor"; "if"; "in"; "include"; "inherit";
      "initializer"; "land"; "lazy"; "let"; "lor"; "lsl"; "lsr"; "lxor"; "match";
      "method"; "mod"; "module"; "mutable"; "new"; "nonrec"; "object"; "of";
      "open"; "or"; "private"; "rec"; "sig"; "struct"; "then"; "to"; "true";
      "try"; "type"; "val"; "virtual"; "when"; "while"; "with";
    ]

let is_lower c = (c >= 'a' && c <= 'z') || c = '_' || c >= '\128'
let is_upper c = c >= 'A' && c <= 'Z'
let is_digit c = c >= '0' && c <= '9'
let is_ident c = is_lower c || is_upper c || is_digit c || c = '\''
let is_operator c = String.contains "!$%&*+-./:<=>?@^|~#\\`" c

(* The bytes of the UTF-8 character that starts at [i]. A byte that can't
   start one counts as a character by itself. *)
let char_length s i = min (max 1 (Uchar.utf_8_decode_length_of_byte s.[i])) (String.length s - i)

let find_from s from sub =
  let n = String.length s and m = String.length sub in
  let rec same i j = j = m || (s.[i + j] = sub.[j] && same i (j + 1)) in
  let rec go i = if i + m > n then None else if same i 0 then Some i else go (i + 1) in
  go from

let lex s =
  let n = String.length s in
  let at i c = i < n && s.[i] = c in
  let has i p = i < n && p s.[i] in
  let unfinished = ref false in
  let open_ended () = unfinished := true; n in
  let rec while_ p i = if has i p then while_ p (i + 1) else i in
  let rec string_end i =
    if i >= n then open_ended ()
    else
      match s.[i] with
      | '"' -> i + 1
      | '\\' -> string_end (i + 2)
      | _ -> string_end (i + 1)
  in
  (* For the "{id|" that opens a quoted string at [i], where it ends. *)
  let quoted_end i =
    let bar = while_ (fun c -> (c >= 'a' && c <= 'z') || c = '_') (i + 1) in
    if at bar '|' then
      let close = "|" ^ String.sub s (i + 1) (bar - i - 1) ^ "}" in
      match find_from s (bar + 1) close with
      | Some j -> Some (j + String.length close)
      | None -> Some (open_ended ())
    else None
  in
  let rec comment_end i depth =
    if i >= n then open_ended ()
    else if at i '(' && at (i + 1) '*' then comment_end (i + 2) (depth + 1)
    else if at i '*' && at (i + 1) ')' then
      if depth = 0 then i + 2 else comment_end (i + 2) (depth - 1)
    else if at i '"' then comment_end (string_end (i + 1)) depth
    else comment_end (i + 1) depth
  in
  (* A module path: capitalized components, and whatever name follows the
     last dot. *)
  let rec path_end i =
    let stop = while_ is_ident i in
    if is_upper s.[i] && at stop '.' && has (stop + 1) (fun c -> is_lower c || is_upper c)
    then path_end (stop + 1)
    else (stop, if is_upper s.[i] then Uident else Lident)
  in
  let quote i =
    if at (i + 1) '\\' then
      (* The longest escape is seven characters. *)
      match String.index_from_opt s (min n (i + 3)) '\'' with
      | Some j when j < i + 9 -> (j + 1, Char)
      | _ -> (i + 1, Operator)
    else if i + 1 < n && at (i + 1 + char_length s (i + 1)) '\'' then
      (i + 2 + char_length s (i + 1), Char)
    else if has (i + 1) (fun c -> is_lower c || is_upper c) then
      (while_ is_ident (i + 1), Typevar)
    else (i + 1, Operator)
  in
  let rec number_end i =
    if has i (fun c -> is_ident c || c = '.') then
      let exponent = String.contains "eEpP" s.[i] && has (i + 1) (fun c -> c = '+' || c = '-') in
      number_end (if exponent then i + 2 else i + 1)
    else i
  in
  (* [fresh] says nothing but comments came since the phrase began, which
     is where a # starts a directive. *)
  let rec go i fresh tokens =
    if i >= n then List.rev tokens
    else
      let c = s.[i] in
      if c = ' ' || c = '\n' || c = '\t' || c = '\r' then go (i + 1) fresh tokens
      else
        let stop, kind =
          if c = '(' && at (i + 1) '*' then (comment_end (i + 2) 0, Comment)
          else if c = '"' then (string_end (i + 1), String)
          else if c = '\'' then quote i
          else if is_digit c then (number_end i, Number)
          else if is_upper c then path_end i
          else if is_lower c then
            let stop = while_ is_ident i in
            let word = String.sub s i (stop - i) in
            (* let* and and+ are binding operators: a keyword each. *)
            if (word = "let" || word = "and") && has stop (String.contains "$&*+-/<=>@^|") then
              (while_ is_operator stop, Keyword)
            else (stop, if Hashtbl.mem keywords word then Keyword else Lident)
          else if c = '#' && fresh then (while_ is_ident (i + 1), Directive)
          else if c = ';' then if at (i + 1) ';' then (i + 2, Terminator) else (i + 1, Separator)
          else if c = ',' then (i + 1, Separator)
          else if c = '{' then
            match quoted_end i with Some stop -> (stop, String) | None -> (i + 1, Open)
          else if c = '(' || c = '[' then (i + 1, Open)
          else if c = ')' || c = ']' || c = '}' then (i + 1, Close)
          else if (c = '~' || c = '?') && has (i + 1) is_lower then
            let stop = while_ is_ident (i + 1) in
            ((if at stop ':' && not (at (stop + 1) ':') then stop + 1 else stop), Label)
          else if c = '`' && has (i + 1) (fun c -> is_lower c || is_upper c) then
            (* A polymorphic variant's tag. *)
            (while_ is_ident (i + 1), Uident)
          else if is_operator c then (while_ is_operator i, Operator)
          else (i + char_length s i, Operator)
        in
        let fresh = kind = Terminator || (kind = Comment && fresh) in
        go stop fresh ({ kind; start = i; stop } :: tokens)
  in
  let tokens = go 0 true [] in
  { source = s; tokens; unfinished = !unfinished }

(* The toplevel reads up to a ";;", and so do we: Enter after one sends
   the phrase, and anywhere else it starts a new line. *)
let ends_phrase { tokens; unfinished; _ } =
  (not unfinished)
  &&
  match List.rev (List.filter (fun t -> t.kind <> Comment) tokens) with
  | { kind = Terminator; _ } :: _ -> true
  | _ -> false

let in_text { tokens; unfinished; _ } cursor =
  let last = match List.rev tokens with t :: _ -> Some t | [] -> None in
  List.exists
    (fun t ->
      (t.kind = String || t.kind = Comment)
      && t.start < cursor
      && (cursor < t.stop || (unfinished && Some t = last)))
    tokens

(* What completion would complete: the name that ends at the cursor, with
   the modules that qualify it, or a directive. Answers with where it
   starts as well. *)
let prefix_at ({ source = s; _ } as lexed) cursor =
  if in_text lexed cursor then None
  else
    let rec back i = if i > 0 && (is_ident s.[i - 1] || s.[i - 1] = '.') then back (i - 1) else i in
    let start = back cursor in
    (* In "r.field" only the field is a name to complete. *)
    let rec qualified start =
      match String.index_from_opt s start '.' with
      | Some dot when dot < cursor && not (is_upper s.[start]) -> qualified (dot + 1)
      | _ -> start
    in
    let start = qualified start in
    let directive = List.exists (fun t -> t.kind = Directive && t.start = start - 1) lexed.tokens in
    let start = if directive then start - 1 else start in
    if start >= cursor || is_digit s.[start] then None
    else Some (start, String.sub s start (cursor - start))

(* The string a directive takes, when the cursor is in it: where what's
   being typed starts, the directive without its #, and what's typed.
   #require takes several packages with commas between them. *)
let argument_at { source = s; tokens; unfinished } cursor =
  let rec find = function
    | { kind = Directive; start; stop } :: ({ kind = String; _ } as string) :: rest
      when s.[string.start] = '"'
           && string.start < cursor
           && (cursor < string.stop || (unfinished && rest = [])) ->
        let rec back i = if i > string.start + 1 && s.[i - 1] <> ',' then back (i - 1) else i in
        let from = back cursor in
        Some (from, String.sub s (start + 1) (stop - start - 1), String.sub s from (cursor - from))
    | _ :: rest -> find rest
    | [] -> None
  in
  find tokens

type call = { head : string; given : string list; label : string option }

(* The function whose arguments the cursor is among, or failing that the
   one applied around it, with the arguments it has before the one at the
   cursor: for each its label, or nothing. It's a guess from the tokens: it
   walks back to where the application starts and takes the name there. *)
let call_at ({ source = s; _ } as lexed) cursor =
  if in_text lexed cursor then None
  else
    let text t = String.sub s t.start (t.stop - t.start) in
    (* A label without its ~ or ?, and whether a value follows it. *)
    let label t =
      let text = text t in
      let colon = text.[String.length text - 1] = ':' in
      (String.sub text 1 (String.length text - if colon then 2 else 1), colon)
    in
    (* An application so far, leftmost first: each part's label and, for a
       name, the name. It's one when it starts with a name. *)
    let finish inside current = function
      | (_, Some head) :: arguments -> Some (head, List.map fst arguments, inside, current)
      | _ -> None
    in
    (* [inside] says the cursor is in a bracket that's an argument of the
       application being walked, and [current] is that argument's label.
       [seeking] means there was no application at this level, and we're
       after the delimiter that encloses it. *)
    let rec walk depth parts seeking inside current = function
      | [] -> finish inside current parts
      | t :: rest -> (
          match t.kind with
          | Comment -> walk depth parts seeking inside current rest
          | Close ->
              let parts = if depth = 0 && not seeking then ("", None) :: parts else parts in
              walk (depth + 1) parts seeking inside current rest
          | Open when depth > 0 -> walk (depth - 1) parts seeking inside current rest
          | Open -> (
              match finish inside current parts with
              | Some _ as found -> found
              | None -> walk 0 [] false true None rest)
          | Terminator -> finish inside current parts
          | _ when depth > 0 || seeking -> walk depth parts seeking inside current rest
          | Lident | Uident -> walk depth (("", Some (text t)) :: parts) false inside current rest
          | Number | String | Char | Typevar -> walk depth (("", None) :: parts) false inside current rest
          | Label -> (
              match (label t, parts) with
              | (name, true), [] when inside && current = None -> walk depth parts false inside (Some name) rest
              | (name, true), (_, value) :: parts -> walk depth ((name, value) :: parts) false inside current rest
              | (name, _), parts -> walk depth ((name, None) :: parts) false inside current rest)
          | Keyword | Operator | Separator | Directive -> (
              match finish inside current parts with
              | Some _ as found -> found
              | None -> walk depth [] true inside current rest))
    in
    let before = List.rev (List.filter (fun t -> t.start < cursor && t.kind <> Comment) lexed.tokens) in
    match walk 0 [] false false None before with
    | None -> None
    | Some (head, arguments, true, current) -> Some { head; given = arguments; label = current }
    | Some (head, arguments, false, _) -> (
        (* An argument the cursor is right after is the one being typed. *)
        let typing = match before with t :: _ -> t.stop >= cursor && t.kind <> Close | [] -> false in
        match List.rev arguments with
        | last :: given when typing -> Some { head; given = List.rev given; label = (if last = "" then None else Some last) }
        | _ -> Some { head; given = arguments; label = None })

let head_at lexed cursor = Option.map (fun call -> call.head) (call_at lexed cursor)

(* The delimiter at the cursor, or the one just before it, and its match. *)
let matching lexed cursor =
  let rec pairs stack found = function
    | [] -> found
    | ({ kind = Open; _ } as t) :: rest -> pairs (t :: stack) found rest
    | ({ kind = Close; _ } as t) :: rest -> (
        match stack with
        | o :: stack -> pairs stack ((o, t) :: found) rest
        | [] -> pairs [] found rest)
    | _ :: rest -> pairs stack found rest
  in
  let pairs = pairs [] [] lexed.tokens in
  let offsets (o, c) = (o.start, c.start) in
  match List.find_opt (fun (_, c) -> c.stop = cursor) pairs with
  | Some pair -> Some (offsets pair)
  | None -> Option.map offsets (List.find_opt (fun (o, _) -> o.start = cursor) pairs)
