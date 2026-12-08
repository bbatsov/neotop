(* Where a line of OCaml should start, going by the tokens before it. It
   doesn't parse: it keeps a stack of what's still open (a let, a match, a
   bracket) and each line starts where the innermost one says. That gets
   the common shapes right, and what it gets wrong TAB and the space bar
   can still fix. *)

type kind =
  | Let  (* a let, up to its in *)
  | Item  (* a type, a module, an exception and the like *)
  | Structure  (* struct, sig, object *)
  | Begin  (* begin and do *)
  | Paren
  | Match  (* match, try, function *)
  | If
  | Fun

(* [base] is where what closes the block goes, and the arms for a match.
   [inner] is where the lines inside it start. *)
type block = { kind : kind; base : int; mutable inner : int }

type token = {
  text : string;
  kind : Lexer.kind;
  column : int;
  first : bool;  (* the first thing on its line *)
  line_indent : int;
  same_line_next : int option;  (* the column of what follows on the line *)
}

let step = 2

let tokens (lexed : Lexer.t) upto =
  let s = lexed.source in
  let line_start i = match String.rindex_from_opt s (i - 1) '\n' with Some nl -> nl + 1 | None -> 0 in
  let rec spaces i = if i < String.length s && (s.[i] = ' ' || s.[i] = '\t') then spaces (i + 1) else i in
  let rec go = function
    | (t : Lexer.token) :: rest when t.start < upto ->
        let start = line_start t.start in
        let indent = spaces start - start in
        let same_line_next =
          match rest with
          | (next : Lexer.token) :: _ when line_start next.start = start -> Some (next.start - start)
          | _ -> None
        in
        {
          text = String.sub s t.start (t.stop - t.start);
          kind = t.kind;
          column = t.start - start;
          first = t.start - start = indent;
          line_indent = indent;
          same_line_next;
        }
        :: go rest
    | _ -> []
  in
  go lexed.tokens

(* Whether an expression or a definition can end with this token, which is
   what tells a new definition from a let inside an expression. *)
let ends_expression = function
  | None -> true
  | Some t -> (
      match t.kind with
      | Lident | Uident | Number | String | Char | Close | Typevar | Terminator -> true
      | Keyword -> List.mem t.text [ "end"; "done"; "true"; "false"; "struct"; "sig"; "object" ]
      | _ -> false)

let item_keywords = [ "type"; "module"; "exception"; "external"; "val"; "open"; "include"; "class" ]
(* let and and, and the binding operators made from them: let*, and+. *)
let binds word text =
  text = word || (String.starts_with ~prefix:word text && not (Lexer.is_ident text.[String.length word]))

let is_let = binds "let"
let is_and = binds "and"

(* What a bracket, a begin or a struct encloses stays inside it. *)
let boundary (b : block) = match b.kind with Paren | Begin | Structure -> true | _ -> false

(* The innermost block of a kind, short of the nearest boundary unless
   it's a boundary we're after. *)
let rec nearest wanted = function
  | [] -> None
  | (b : block) :: rest ->
      if wanted b.kind then Some b else if boundary b then None else nearest wanted rest

let rec nearest_across wanted = function
  | [] -> None
  | (b : block) :: rest -> if wanted b.kind then Some b else nearest_across wanted rest

(* Drops blocks up to the innermost one of a kind, and that one too when
   [inclusive]. Without one the stack stays as it was. *)
let pop_to ?(across = false) ~inclusive wanted stack =
  let rec go = function
    | [] -> None
    | (b : block) :: rest as all ->
        if wanted b.kind then Some (if inclusive then rest else all)
        else if boundary b && not across then None
        else go rest
  in
  Option.value ~default:stack (go stack)

let rec skip_branches = function
  | ({ kind = If | Fun; _ } : block) :: rest -> skip_branches rest
  | stack -> stack

let rec to_structure = function
  | ({ kind = Structure; _ } : block) :: _ as stack -> stack
  | _ :: rest -> to_structure rest
  | [] -> []

let starts_item previous t =
  t.kind = Lexer.Keyword && (is_let t.text || List.mem t.text item_keywords) && ends_expression previous

let advance stack previous t =
  let anchor = if t.first then t.column else t.line_indent in
  let push kind base inner = { kind; base; inner } :: stack in
  match (t.kind, t.text) with
  | Terminator, _ -> []
  | Keyword, _ when starts_item previous t ->
      { kind = (if is_let t.text then Let else Item); base = anchor; inner = anchor + (2 * step) }
      :: to_structure stack
  | Keyword, text when is_let text -> push Let anchor (anchor + (2 * step))
  | Operator, "=" ->
      (match stack with
      | ({ kind = Let | Item; _ } as b) :: _ -> b.inner <- b.base + step
      | _ -> ());
      stack
  | Keyword, "in" -> pop_to ~inclusive:true (fun k -> k = Let) stack
  | Keyword, text when is_and text ->
      let stack = pop_to ~inclusive:false (fun k -> k = Let || k = Item) stack in
      (match stack with
      | ({ kind = Let | Item; _ } as b) :: _ -> b.inner <- b.base + (2 * step)
      | _ -> ());
      stack
  | Keyword, ("struct" | "sig" | "object") -> push Structure t.line_indent (t.line_indent + step)
  | Keyword, ("begin" | "do") -> push Begin t.line_indent (t.line_indent + step)
  | Keyword, ("end" | "done") -> pop_to ~across:true ~inclusive:true (fun k -> k = Structure || k = Begin) stack
  | Open, _ -> (
      (* With something after the bracket on its line, what's inside lines
         up with that. *)
      match t.same_line_next with
      | Some column -> push Paren t.column column
      | None -> push Paren t.line_indent (t.line_indent + step))
  | Close, _ -> pop_to ~across:true ~inclusive:true (fun k -> k = Paren) stack
  | Keyword, (("match" | "try" | "function") as text) ->
      let arm = if t.first then t.column else t.line_indent + step in
      push Match arm (if text = "function" then arm else arm + step)
  | Keyword, "with" ->
      (* The arms come next. *)
      (match skip_branches stack with ({ kind = Match; _ } as b) :: _ -> b.inner <- b.base | _ -> ());
      stack
  | Operator, "|" ->
      let stack = skip_branches stack in
      (match stack with ({ kind = Match; _ } as b) :: _ -> b.inner <- b.base + step | _ -> ());
      stack
  | Operator, "->" ->
      (match stack with
      | ({ kind = Match; _ } as b) :: _ -> b.inner <- b.base + (2 * step)
      | ({ kind = Fun; _ } as b) :: _ -> b.inner <- b.base + step
      | _ -> ());
      stack
  | Keyword, "fun" -> push Fun t.line_indent (t.line_indent + (2 * step))
  | Keyword, "if" -> push If anchor (anchor + step)
  | Keyword, ("then" | "else") -> pop_to ~inclusive:false (fun k -> k = If) stack
  | Separator, ";" ->
      let rec drop = function ({ kind = If; _ } : block) :: rest -> drop rest | stack -> stack in
      drop stack
  | _ -> stack

(* The state at an offset: what's open, and the last token before it. *)
let state lexed upto =
  List.fold_left
    (fun (stack, previous) t ->
      if t.kind = Lexer.Comment then (stack, previous) else (advance stack previous t, Some t))
    ([], None) (tokens lexed upto)

let line (lexed : Lexer.t) start =
  let s = lexed.source in
  let rec spaces i = if i < String.length s && (s.[i] = ' ' || s.[i] = '\t') then spaces (i + 1) else i in
  let current = spaces start - start in
  let in_text =
    List.exists
      (fun (t : Lexer.token) -> (t.kind = String || t.kind = Comment) && t.start < start && start < t.stop)
      lexed.tokens
  in
  (* The lines of a string or a comment are as they were written. *)
  if in_text then current
  else
    let stack, previous = state lexed start in
    let inner = match stack with b :: _ -> b.inner | [] -> 0 in
    let base found = match found with Some (b : block) -> b.base | None -> inner in
    let first =
      (* The token the line starts with, if it has one. A comment goes
         where the code after it does. *)
      let from = spaces start in
      let blank = from >= String.length s || s.[from] = '\n' in
      match List.find_opt (fun (t : Lexer.token) -> t.start >= from && t.kind <> Comment) lexed.tokens with
      | Some t when (not blank) && (t.start = from || List.exists (fun (c : Lexer.token) -> c.kind = Comment && c.start = from) lexed.tokens) ->
          Some
            {
              text = String.sub s t.start (t.stop - t.start);
              kind = t.kind;
              column = 0;
              first = true;
              line_indent = 0;
              same_line_next = None;
            }
      | _ -> None
    in
    match first with
    | None -> inner
    | Some t -> (
        match (t.kind, t.text) with
        | Terminator, _ -> 0
        | Close, _ -> base (nearest_across (fun k -> k = Paren) stack)
        | Keyword, ("end" | "done") -> base (nearest_across (fun k -> k = Structure || k = Begin) stack)
        | Keyword, "in" -> base (nearest (fun k -> k = Let) stack)
        | Keyword, text when is_and text -> base (nearest (fun k -> k = Let || k = Item) stack)
        | Keyword, ("then" | "else") -> base (nearest (fun k -> k = If) stack)
        | Keyword, "with" -> (
            match skip_branches stack with { kind = Match; base; _ } :: _ -> base | _ -> inner)
        | Operator, "|" -> (
            match skip_branches stack with
            | { kind = Match; base; _ } :: _ -> base
            | { kind = Let | Item; base; _ } :: _ -> base + step
            | _ -> inner)
        | Keyword, _ when starts_item previous t -> (
            match to_structure stack with b :: _ -> b.inner | [] -> 0)
        | _ -> inner)

(* A phrase with every line where [line] puts it. *)
let phrase text =
  let rec go text start =
    let lexed = Lexer.lex text in
    let rec spaces i = if i < String.length text && (text.[i] = ' ' || text.[i] = '\t') then spaces (i + 1) else i in
    let content = spaces start in
    let blank = content >= String.length text || text.[content] = '\n' in
    let indent = if blank then 0 else line lexed start in
    let text =
      String.sub text 0 start ^ String.make indent ' ' ^ String.sub text content (String.length text - content)
    in
    match String.index_from_opt text (start + indent) '\n' with
    | Some nl -> go text (nl + 1)
    | None -> text
  in
  go text 0
