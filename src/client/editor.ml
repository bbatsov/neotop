(* The line editor: a phrase of any number of lines, edited with Emacs's
   keys, with its colors, a completion menu and a line under it for the
   type of what's being applied. It only knows about a Terminal.t, so the
   tests can stand in for the real one. *)

type candidate = { name : string; detail : string }

(* What goes under the input: pieces of text, with the ones that stand
   out, as the parameter being filled in does. *)
type hint = (string * bool) list

type menu = {
  candidates : candidate array;
  mutable selected : int;  (* -1 until one is picked *)
  start : int;  (* where the name being completed starts *)
  original : string;  (* what was typed of it *)
}

type search = {
  mutable query : string;
  mutable index : int;
  mutable failing : bool;
  saved : string * int;
}

type t = {
  history : History.t;
  complete : ?directive:string -> ?labels_of:string -> string -> candidate list;
  hint_for : Lexer.call -> hint;
  mutable text : string;
  mutable lexed : Lexer.t;  (* [text]'s tokens, kept up by [set] *)
  mutable cursor : int;
  mutable undo : (string * int) list;
  mutable typing : bool;  (* the last key inserted a character *)
  mutable electric : (int * int) option;
      (* the line a typed word just moved, and where it started before *)
  mutable kill : string;
  mutable menu : menu option;
  mutable search : search option;
  mutable hint : hint;
  mutable hint_call : Lexer.call option;
  hints : (Lexer.call, hint) Hashtbl.t;
  mutable entry : int;  (* the history entry being shown, -1 for none *)
  mutable draft : string;
  mutable drawn : string list;  (* the rows drawn last *)
  mutable drawn_row : int;  (* the cursor's row in them *)
  mutable final_rows : int;  (* the rows the phrase took when it was sent *)
  vi : bool;
  mutable command : bool;  (* vi's command mode, and not its insert mode *)
  mutable pending : string;  (* the key a vi command started with and still waits on: d, c, y, g or r *)
}

type outcome = Continue | Submit of string | Interrupt | End_of_input | Clear_screen
type result = Phrase of string | Interrupted | Eof

let create ?(vi = false) ?(complete = fun ?directive:_ ?labels_of:_ _ -> []) ?(hint = fun _ -> []) history =
  {
    history; complete; hint_for = hint; text = ""; lexed = Lexer.lex ""; cursor = 0; undo = []; typing = false;
    electric = None;
    kill = ""; menu = None; search = None; hint = []; hint_call = None;
    hints = Hashtbl.create 16; entry = -1; draft = ""; drawn = []; drawn_row = 0;
    final_rows = 0; vi; command = false; pending = "";
  }

let text t = t.text

(* Text *)

let length t = String.length t.text
let is_word = Lexer.is_ident

let width_of u =
  let c = Uchar.to_int u in
  if (c >= 0x300 && c <= 0x36f) || (c >= 0x200b && c <= 0x200f) || (c >= 0xfe00 && c <= 0xfe0f)
  then 0
  else if
    (c >= 0x1100 && c <= 0x115f) || (c >= 0x2e80 && c <= 0xa4cf) || (c >= 0xac00 && c <= 0xd7a3)
    || (c >= 0xf900 && c <= 0xfaff) || (c >= 0xfe30 && c <= 0xfe4f) || (c >= 0xff00 && c <= 0xff60)
    || (c >= 0xffe0 && c <= 0xffe6) || (c >= 0x1f300 && c <= 0x1faff) || (c >= 0x20000 && c <= 0x3fffd)
  then 2
  else 1

(* Calls [f] with each character of [s] between two offsets: where it
   starts, what to show for it and how many columns that takes. *)
let each_char s from upto f =
  let rec go i =
    if i < upto then (
      if s.[i] < ' ' || s.[i] = '\127' then (
        f i (if s.[i] = '\t' then " " else "?") 1;
        go (i + 1))
      else
        let decoded = String.get_utf_8_uchar s i in
        let len = Uchar.utf_decode_length decoded in
        f i (String.sub s i len) (width_of (Uchar.utf_decode_uchar decoded));
        go (i + len))
  in
  go from

let width s =
  let total = ref 0 in
  each_char s 0 (String.length s) (fun _ _ w -> total := !total + w);
  !total

(* The start of [s] that fits in so many columns. *)
let fit s columns =
  let stop = ref 0 and used = ref 0 in
  each_char s 0 (String.length s) (fun i _ w ->
      if !used + w <= columns && !stop = i then (
        used := !used + w;
        stop := i + Lexer.char_length s i));
  String.sub s 0 !stop

let previous t i =
  let rec back i = if i > 0 && Char.code t.text.[i] land 0xc0 = 0x80 then back (i - 1) else i in
  if i = 0 then 0 else back (i - 1)

let next t i = if i >= length t then i else i + Lexer.char_length t.text i

let line_start t i =
  match String.rindex_from_opt t.text (i - 1) '\n' with Some nl -> nl + 1 | None -> 0

let line_end t i = match String.index_from_opt t.text i '\n' with Some nl -> nl | None -> length t

let word_start t i =
  let rec skip p i = if i > 0 && p t.text.[i - 1] then skip p (i - 1) else i in
  skip is_word (skip (fun c -> not (is_word c)) i)

let word_end t i =
  let rec skip p i = if i < length t && p t.text.[i] then skip p (i + 1) else i in
  skip is_word (skip (fun c -> not (is_word c)) i)

(* Edits *)

let set t text cursor =
  if text <> t.text then (
    t.text <- text;
    t.lexed <- Lexer.lex text);
  t.cursor <- cursor

let remember t = t.undo <- (t.text, t.cursor) :: t.undo

let replace t from upto s =
  set t (String.sub t.text 0 from ^ s ^ String.sub t.text upto (length t - upto)) (from + String.length s)

let insert t s =
  remember t;
  replace t t.cursor t.cursor s

let delete t from upto =
  if from < upto then (
    remember t;
    replace t from upto "")

let kill t from upto =
  if from < upto then (
    t.kill <- String.sub t.text from (upto - from);
    delete t from upto)

(* Indentation *)

let indentation t start =
  let rec spaces i = if i < length t && t.text.[i] = ' ' then spaces (i + 1) else i in
  spaces start - start

(* Starts a line with so many spaces. The cursor stays on the character
   it was on, or goes to the first one when it was before it. *)
let indent_line t start n =
  let have = indentation t start in
  if have <> n then
    let cursor = if t.cursor >= start + have then t.cursor + n - have else start + n in
    set t
      (String.sub t.text 0 start ^ String.make n ' '
      ^ String.sub t.text (start + have) (length t - start - have))
      cursor
  else if t.cursor < start + n then t.cursor <- start + n

(* A new line starts where the code before it says it should. When the
   line before was moved from where it belonged, as the rest of a long
   application is, and nothing opened or closed on it, the new one goes
   under it. *)
let newline t =
  let before = line_start t t.cursor in
  let moved = indentation t before - Indent.line t.lexed before in
  insert t "\n";
  let want = Indent.line t.lexed t.cursor in
  let follows = String.trim (String.sub t.text before (t.cursor - before)) <> "" && want = indentation t before - moved in
  indent_line t t.cursor (if follows then want + moved else want)

(* The words that close something or start a definition, and so may
   belong further left than where their line was started: typing one
   moves its line there. A longer word that only starts like one, as int
   does, moves it back. *)
let closing =
  [
    "end"; "done"; "in"; "and"; "with"; "then"; "else"; "|"; ")"; "]"; "}"; ";;"; "let"; "type"; "module";
    "exception"; "external"; "val"; "open"; "include"; "class";
  ]

let electric t was =
  let start = line_start t t.cursor in
  let typed = String.trim (String.sub t.text start (t.cursor - start)) in
  if List.mem typed closing then (
    t.electric <- (match was with Some (line, _) when line = start -> was | _ -> Some (start, indentation t start));
    indent_line t start (Indent.line t.lexed start))
  else
    match was with
    | Some (line, before)
      when line = start
           && String.for_all is_word typed
           && List.exists (fun word -> String.starts_with ~prefix:word typed) closing ->
        indent_line t start before
    | _ -> ()

(* Every line of the phrase, indented again. *)
let reindent t =
  let start = line_start t t.cursor in
  let number = List.length (String.split_on_char '\n' (String.sub t.text 0 start)) - 1 in
  let offset = max 0 (t.cursor - start - indentation t start) in
  remember t;
  set t (Indent.phrase t.text) 0;
  let rec nth start n = if n = 0 then start else nth (line_end t start + 1) (n - 1) in
  let start = nth 0 number in
  t.cursor <- min (line_end t start) (start + indentation t start + offset)

let vertical t delta =
  let start = line_start t t.cursor in
  let column = width (String.sub t.text start (t.cursor - start)) in
  let target =
    if delta < 0 then line_start t (start - 1) else min (length t) (line_end t t.cursor + 1)
  in
  let line = String.sub t.text target (line_end t target - target) in
  t.cursor <- target + String.length (fit line column)

(* History *)

let recall t delta =
  let target = t.entry + delta in
  if target = -1 then (
    t.entry <- -1;
    set t t.draft (String.length t.draft))
  else if target >= 0 then
    match List.nth_opt t.history.entries target with
    | Some entry ->
        if t.entry = -1 then t.draft <- t.text;
        t.entry <- target;
        set t entry (String.length entry)
    | _ -> ()

let contains s sub = Lexer.find_from s 0 sub <> None

let search_from t s from =
  let rec find i = function
    | [] -> None
    | entry :: rest -> if i >= from && contains entry s.query then Some (i, entry) else find (i + 1) rest
  in
  match if s.query = "" then None else find 0 t.history.entries with
  | Some (i, entry) ->
      s.index <- i;
      s.failing <- false;
      set t entry (String.length entry)
  | None -> s.failing <- s.query <> ""

(* Completion *)

let common_prefix a b =
  let rec go i = if i < String.length a && i < String.length b && a.[i] = b.[i] then go (i + 1) else i in
  String.sub a 0 (go 0)

(* Opens the menu for the name at the cursor. TAB also completes as far
   as the candidates agree, and all the way when there's only one. *)
let offer t ~tab =
  t.menu <- None;
  (* After a ~ or a ?, the labels of the function being applied. *)
  let label start =
    if start > 0 && (t.text.[start - 1] = '~' || t.text.[start - 1] = '?') then
      Lexer.head_at t.lexed (start - 1)
    else None
  in
  let target =
    match Lexer.argument_at t.lexed t.cursor with
    | Some (start, directive, prefix) -> Some (start, prefix, Some directive, None)
    | None -> (
        match Lexer.prefix_at t.lexed t.cursor with
        | Some (start, prefix) -> Some (start, prefix, None, label start)
        | None -> Option.map (fun _ -> (t.cursor, "", None, label t.cursor)) (label t.cursor))
  in
  match target with
  | None -> ()
  | Some (start, prefix, directive, labels_of) -> (
      match t.complete ?directive ?labels_of prefix with
      | [] -> ()
      | [ only ] when tab ->
          remember t;
          replace t start t.cursor only.name
      | first :: rest as candidates ->
          let common = List.fold_left (fun acc c -> common_prefix acc c.name) first.name rest in
          let original =
            if tab && String.length common > String.length prefix && String.starts_with ~prefix common
            then (
              remember t;
              replace t start t.cursor common;
              common)
            else prefix
          in
          t.menu <- Some { candidates = Array.of_list candidates; selected = -1; start; original })

let select t menu delta =
  let n = Array.length menu.candidates in
  menu.selected <-
    (if menu.selected < 0 then if delta > 0 then 0 else n - 1 else (menu.selected + delta + n) mod n);
  replace t menu.start t.cursor menu.candidates.(menu.selected).name

(* Keys *)

let normal t (key : Keys.t) =
  let typing = t.typing and was = t.electric in
  t.typing <- false;
  t.electric <- None;
  match key with
  | Char c ->
      (* A run of typing is undone as one. *)
      if not typing then remember t;
      t.typing <- true;
      replace t t.cursor t.cursor c;
      electric t was;
      Continue
  | Paste s ->
      (* Terminals send a pasted line break as a carriage return. *)
      let text = Buffer.create (String.length s) in
      String.iteri
        (fun i c ->
          if c = '\r' then Buffer.add_char text '\n'
          else if not (c = '\n' && i > 0 && s.[i - 1] = '\r') then Buffer.add_char text c)
        s;
      insert t (Buffer.contents text);
      Continue
  | Enter ->
      if Lexer.ends_phrase t.lexed then Submit (String.trim t.text)
      else (
        if String.trim t.text <> "" then newline t;
        Continue)
  | Ctrl 'j' | Meta_enter -> newline t; Continue
  | Tab ->
      let start = line_start t t.cursor in
      (* With nothing before it to complete, it indents: to where the line
         belongs, and from there a step further each time. *)
      if String.trim (String.sub t.text start (t.cursor - start)) = "" then (
        let have = indentation t start and want = Indent.line t.lexed start in
        remember t;
        indent_line t start (if have < want then want else have + 2))
      else offer t ~tab:true;
      Continue
  | Backtab ->
      let start = line_start t t.cursor in
      if String.trim (String.sub t.text start (t.cursor - start)) = "" then (
        remember t;
        indent_line t start (max 0 (indentation t start - 2)));
      Continue
  | Meta 'q' -> reindent t; Continue
  | Backspace -> delete t (previous t t.cursor) t.cursor; Continue
  | Ctrl 'd' when t.text = "" -> End_of_input
  | Delete | Ctrl 'd' -> delete t t.cursor (next t t.cursor); Continue
  | Left | Ctrl 'b' -> t.cursor <- previous t t.cursor; Continue
  | Right | Ctrl 'f' -> t.cursor <- next t t.cursor; Continue
  | Word_left | Meta 'b' -> t.cursor <- word_start t t.cursor; Continue
  | Word_right | Meta 'f' -> t.cursor <- word_end t t.cursor; Continue
  | Home | Ctrl 'a' -> t.cursor <- line_start t t.cursor; Continue
  | End | Ctrl 'e' -> t.cursor <- line_end t t.cursor; Continue
  | Meta '<' -> t.cursor <- 0; Continue
  | Meta '>' -> t.cursor <- length t; Continue
  | Up | Ctrl 'p' -> if line_start t t.cursor = 0 then recall t 1 else vertical t (-1); Continue
  | Down | Ctrl 'n' -> if line_end t t.cursor = length t then recall t (-1) else vertical t 1; Continue
  | Ctrl 'k' ->
      let stop = line_end t t.cursor in
      kill t t.cursor (if stop = t.cursor then next t stop else stop);
      Continue
  | Ctrl 'u' -> kill t (line_start t t.cursor) t.cursor; Continue
  | Ctrl 'w' | Meta_backspace -> kill t (word_start t t.cursor) t.cursor; Continue
  | Meta 'd' -> kill t t.cursor (word_end t t.cursor); Continue
  | Ctrl 'y' -> insert t t.kill; Continue
  | Ctrl '_' ->
      (match t.undo with
      | (text, cursor) :: rest ->
          t.undo <- rest;
          set t text cursor
      | [] -> ());
      Continue
  | Ctrl 'r' ->
      t.search <- Some { query = ""; index = 0; failing = false; saved = (t.text, t.cursor) };
      Continue
  | Ctrl 'l' -> Clear_screen
  | Ctrl 'c' -> Interrupt
  | Eof -> End_of_input
  | _ -> Continue

let in_menu t menu (key : Keys.t) =
  match key with
  | Tab | Down | Ctrl 'n' -> select t menu 1; Continue
  | Backtab | Up | Ctrl 'p' -> select t menu (-1); Continue
  | Enter when menu.selected >= 0 -> t.menu <- None; Continue
  | Escape | Ctrl 'g' ->
      replace t menu.start t.cursor menu.original;
      t.menu <- None;
      Continue
  | Char c when Lexer.is_ident c.[0] ->
      (* Typing narrows what's on offer, without asking again. *)
      let outcome = normal t key in
      let prefix = String.sub t.text menu.start (t.cursor - menu.start) in
      let left = List.filter (fun c -> String.starts_with ~prefix c.name) (Array.to_list menu.candidates) in
      t.menu <-
        (if left = [] then None
         else Some { menu with candidates = Array.of_list left; selected = -1; original = prefix });
      outcome
  | Char _ | Backspace ->
      let outcome = normal t key in
      offer t ~tab:false;
      outcome
  | _ ->
      t.menu <- None;
      normal t key

let in_search t s (key : Keys.t) =
  match key with
  | Char c ->
      s.query <- s.query ^ c;
      search_from t s s.index;
      Continue
  | Backspace ->
      s.query <- String.sub s.query 0 (max 0 (String.length s.query - 1));
      search_from t s 0;
      Continue
  | Ctrl 'r' -> search_from t s (s.index + 1); Continue
  | Escape | Ctrl 'g' ->
      set t (fst s.saved) (snd s.saved);
      t.search <- None;
      Continue
  | _ ->
      t.search <- None;
      normal t key

(* vi's keys. Insert mode is the keys above, with ESC leaving it. Command
   mode has the motions and the operators people's fingers know: no
   counts, no registers, no visual mode. *)

let blank c = c = ' ' || c = '\t' || c = '\n'

(* vi's words: a run of what names are made of, or a run of anything else
   that isn't a space. *)
let word_class c = if blank c then 0 else if is_word c || c >= '\128' then 1 else 2

let vi_next_word t i =
  let n = length t in
  let rec skip p i = if i < n && p t.text.[i] then skip p (i + 1) else i in
  let i = if i < n then (let k = word_class t.text.[i] in skip (fun c -> k <> 0 && word_class c = k) i) else i in
  skip blank i

let vi_previous_word t i =
  let rec skip p i = if i > 0 && p t.text.[i - 1] then skip p (i - 1) else i in
  let i = skip blank i in
  if i = 0 then 0 else (let k = word_class t.text.[i - 1] in skip (fun c -> word_class c = k) i)

(* The last character of the word, the next one's when already there. *)
let vi_word_last t i =
  let n = length t in
  let rec skip p i = if i < n && p t.text.[i] then skip p (i + 1) else i in
  let i = skip blank (next t i) in
  if i >= n then n
  else (let k = word_class t.text.[i] in previous t (skip (fun c -> word_class c = k) i))

let first_nonblank t i =
  let start = line_start t i in
  start + indentation t start

(* In command mode the cursor is on a character, not after the last. *)
let on_character t =
  let stop = line_end t t.cursor in
  if t.cursor = stop && stop > line_start t stop then t.cursor <- previous t stop

(* Where a motion goes, and whether an operator takes the character there
   too. *)
let motion t (key : Keys.t) =
  let within a b i = max a (min b i) in
  let start = line_start t t.cursor and stop = line_end t t.cursor in
  match key with
  | Char "h" | Left | Backspace -> Some (within start stop (previous t t.cursor), false)
  | Char ("l" | " ") | Right -> Some (within start stop (next t t.cursor), false)
  | Char "w" -> Some (vi_next_word t t.cursor, false)
  | Char "b" -> Some (vi_previous_word t t.cursor, false)
  | Char "e" -> Some (vi_word_last t t.cursor, true)
  | Char "0" | Home -> Some (start, false)
  | Char "^" -> Some (first_nonblank t t.cursor, false)
  | Char "$" | End -> Some (stop, false)
  | Char "G" -> Some (length t, false)
  | _ -> None

let insert_mode t =
  t.command <- false;
  Continue

(* The whole line the cursor is on, for dd, cc and yy. It's kept with a
   line break at its end, which is how p knows to put it on a line of its
   own. *)
let line_wise t (operator : string) =
  let start = line_start t t.cursor and stop = line_end t t.cursor in
  t.kill <- String.sub t.text start (stop - start) ^ "\n";
  match operator with
  | "d" ->
      (* With its line break: the one after it, or else the one before. *)
      let from, upto =
        if stop < length t then (start, stop + 1) else if start > 0 then (start - 1, stop) else (start, stop)
      in
      delete t from upto;
      t.cursor <- first_nonblank t (min t.cursor (length t));
      Continue
  | "c" ->
      let from = start + indentation t start in
      delete t from stop;
      t.cursor <- from;
      insert_mode t
  | _ -> Continue

let operate t operator (target, inclusive) =
  let from = min t.cursor target and upto = max t.cursor target in
  let upto = if inclusive then next t upto else upto in
  if from < upto then t.kill <- String.sub t.text from (upto - from);
  match operator with
  | "y" -> t.cursor <- from; Continue
  | _ ->
      delete t from upto;
      t.cursor <- from;
      if operator = "c" then insert_mode t else Continue

let put t ~after =
  if t.kill <> "" then
    if t.kill.[String.length t.kill - 1] = '\n' then (
      let lines = String.sub t.kill 0 (String.length t.kill - 1) in
      if after then (
        t.cursor <- line_end t t.cursor;
        insert t ("\n" ^ lines);
        t.cursor <- t.cursor - String.length lines)
      else (
        t.cursor <- line_start t t.cursor;
        insert t t.kill;
        t.cursor <- t.cursor - String.length t.kill);
      t.cursor <- first_nonblank t t.cursor)
    else (
      if after && t.cursor < line_end t t.cursor then t.cursor <- next t t.cursor;
      insert t t.kill;
      t.cursor <- previous t t.cursor)

let rec vi_command t (key : Keys.t) =
  let pending = t.pending in
  t.pending <- "";
  let stop = line_end t t.cursor in
  match (pending, key) with
  | _, Escape -> Continue
  | "r", Char c ->
      if t.cursor < stop then (
        remember t;
        replace t t.cursor (next t t.cursor) c;
        t.cursor <- previous t t.cursor);
      Continue
  | "g", Char "g" -> t.cursor <- 0; Continue
  | ("d" | "c" | "y"), Char c when c = pending -> line_wise t pending
  | ("d" | "c" | "y"), _ -> (
      (* cw changes up to the end of the word, and leaves the space. *)
      let word () =
        let k = word_class t.text.[t.cursor] in
        let rec skip i = if i < stop && word_class t.text.[i] = k then skip (i + 1) else i in
        Some (skip t.cursor, false)
      in
      let target =
        if pending = "c" && key = Char "w" && t.cursor < stop && not (blank t.text.[t.cursor]) then word ()
        else
          match motion t key with
          (* The last word of a line goes without the line break. *)
          | Some (target, _) when key = Char "w" && target > stop && t.cursor < stop -> Some (stop, false)
          | target -> target
      in
      match target with Some target -> operate t pending target | None -> Continue)
  | _, Char (("d" | "c" | "y" | "g" | "r") as c) -> t.pending <- c; Continue
  | _, Char "i" -> insert_mode t
  | _, Char "a" -> if t.cursor < stop then t.cursor <- next t t.cursor; insert_mode t
  | _, Char "I" -> t.cursor <- first_nonblank t t.cursor; insert_mode t
  | _, Char "A" -> t.cursor <- stop; insert_mode t
  | _, Char "o" -> t.cursor <- stop; newline t; insert_mode t
  | _, Char "O" ->
      let start = line_start t t.cursor in
      t.cursor <- start;
      insert t "\n";
      t.cursor <- start;
      indent_line t start (Indent.line t.lexed start);
      insert_mode t
  | _, (Char "x" | Delete) -> kill t t.cursor (min stop (next t t.cursor)); Continue
  | _, Char "X" -> kill t (max (line_start t t.cursor) (previous t t.cursor)) t.cursor; Continue
  | _, Char "s" -> kill t t.cursor (min stop (next t t.cursor)); insert_mode t
  | _, Char "D" -> kill t t.cursor stop; Continue
  | _, Char "C" -> kill t t.cursor stop; insert_mode t
  | _, Char "S" -> line_wise t "c"
  | _, Char "p" -> put t ~after:true; Continue
  | _, Char "P" -> put t ~after:false; Continue
  | _, Char "u" -> normal t (Ctrl '_')
  | _, Char "j" -> normal t Down
  | _, Char "k" -> normal t Up
  | _, Char "/" -> normal t (Ctrl 'r')
  | _, (Char _ | Tab | Backtab | Paste _) -> (
      match motion t key with
      | Some (target, _) -> t.cursor <- target; Continue
      | None -> Continue)
  | _ -> (
      match motion t key with
      | Some (target, _) -> t.cursor <- target; Continue
      | None -> normal t key)

and vi t (key : Keys.t) =
  if t.command then (
    let outcome = vi_command t key in
    if t.command then on_character t;
    outcome)
  else
    match key with
    | Escape ->
        t.command <- true;
        t.typing <- false;
        if t.cursor > line_start t t.cursor then t.cursor <- previous t t.cursor;
        Continue
    | _ -> normal t key

let feed t key =
  match (t.search, t.menu) with
  | Some s, _ -> in_search t s key
  | None, Some menu -> in_menu t menu key
  | None, None -> if t.vi then vi t key else normal t key

(* What goes under the input when there's no menu: the type of the
   function being applied. Answers whether it changed. *)
let refresh_hint t =
  let call = if t.menu = None && t.search = None then Lexer.call_at t.lexed t.cursor else None in
  if call = t.hint_call then false
  else (
    t.hint_call <- call;
    let lookup call =
      match Hashtbl.find_opt t.hints call with
      | Some hint -> hint
      | None ->
          let hint = t.hint_for call in
          Hashtbl.replace t.hints call hint;
          hint
    in
    t.hint <- Option.fold ~none:[] ~some:lookup call;
    true)

(* Drawing *)

let menu_rows = 8

(* The rows of the input, each as it goes to the terminal, and the row
   and column the cursor is at. *)
let input_rows ?error t ~columns =
  let styles = Theme.styles t.lexed in
  (match error with
  | Some (start, stop) ->
      for i = max 0 start to min stop (length t) - 1 do
        styles.(i) <- Theme.Error
      done
  | None ->
      Option.iter
        (fun (a, b) ->
          styles.(a) <- Theme.Matching;
          styles.(b) <- Theme.Matching)
        (Lexer.matching t.lexed t.cursor));
  let rows = ref [] and row = Buffer.create 128 and run = Buffer.create 64 in
  let style = ref Theme.Plain and column = ref 0 and at = ref (0, 0) in
  let flush () =
    Buffer.add_string row (Theme.paint !style (Buffer.contents run));
    Buffer.clear run
  in
  let break () =
    flush ();
    rows := Buffer.contents row :: !rows;
    Buffer.clear row;
    column := 0
  in
  let put s text w =
    if !column + w > columns then break ();
    if s <> !style then (
      flush ();
      style := s);
    Buffer.add_string run text;
    column := !column + w
  in
  let mark () =
    if !column >= columns then break ();
    at := (List.length !rows, !column)
  in
  let rec line start =
    if start = 0 then put Theme.Prompt "# " 2 else put Theme.Plain "  " 2;
    let stop = line_end t start in
    each_char t.text start stop (fun i text w ->
        if i = t.cursor then mark ();
        put styles.(i) text w);
    if t.cursor = stop then mark ();
    break ();
    if stop < length t then line (stop + 1)
  in
  line 0;
  (List.rev !rows, !at)

(* What's under the input: the menu when it's open, else a line for the
   search or the hint. *)
let extra_rows t ~columns ~height =
  let faint s = Theme.paint Theme.Faint (fit s (columns - 1)) in
  match (t.search, t.menu) with
  | Some s, _ -> [ faint (Printf.sprintf "%ssearch: %s" (if s.failing then "failing " else "") s.query) ]
  | None, Some menu ->
      let shown = min (Array.length menu.candidates) (max 1 (min menu_rows height)) in
      let first = max 0 (min (menu.selected - (shown / 2)) (Array.length menu.candidates - shown)) in
      let window = Array.to_list (Array.sub menu.candidates first shown) in
      let widest = List.fold_left (fun w c -> max w (width c.name)) 0 window in
      let name_width = min widest (max 1 (columns - 3)) in
      let hidden = Array.length menu.candidates - shown in
      List.mapi
        (fun i c ->
          let name = fit c.name name_width in
          let name = " " ^ name ^ String.make (name_width - width name + 1) ' ' in
          let detail = fit c.detail (max 0 (columns - name_width - 4)) in
          Theme.paint (if first + i = menu.selected then Theme.Selected else Theme.Plain) name
          ^ " " ^ Theme.paint Theme.Faint detail)
        window
      @ if hidden > 0 then [ faint (Printf.sprintf " and %d more" hidden) ] else []
  | None, None ->
      if t.hint = [] then []
      else
        (* As much of it as fits, each piece in its own style. *)
        let room = ref (columns - 1) in
        [
          String.concat ""
            (List.map
               (fun (text, stands_out) ->
                 let text = fit text !room in
                 room := !room - width text;
                 Theme.paint (if stands_out then Theme.Active else Theme.Faint) text)
               t.hint);
        ]

let draw ?(final = false) t (term : Terminal.t) =
  let height, columns = term.size () in
  let rows, (row, column) = input_rows t ~columns in
  let extra = if final then [] else extra_rows t ~columns ~height:(height / 2) in
  (* An input taller than the terminal shows the part the cursor is in. *)
  let room = if final then max_int else max 1 (height - 1 - List.length extra) in
  let total = List.length rows in
  let top = max 0 (min row (total - room)) in
  let rows = List.filteri (fun i _ -> i >= top && i < top + room) rows in
  let row = row - top in
  let all = rows @ extra in
  let out = Buffer.create 1024 in
  let add = Buffer.add_string out in
  let at = ref t.drawn_row in
  let go_to target =
    if target > !at then add (Printf.sprintf "\027[%dB" (target - !at))
    else if target < !at then add (Printf.sprintf "\027[%dA" (!at - target));
    at := target
  in
  (* Only the rows from the first one that changed get written, which is
     often just the one being typed on. *)
  let rec same i = function a :: x, b :: y when a = b -> same (i + 1) (x, y) | _ -> i in
  let first = same 0 (t.drawn, all) in
  let before = List.length t.drawn and now = List.length all in
  let changed = List.filteri (fun i _ -> i >= first) all in
  add "\027[?25l";
  if first < before || before = 0 then (
    go_to first;
    add "\r\027[J";
    add (String.concat "\r\n" changed))
  else if first < now then (
    (* More rows under the ones that are there. *)
    go_to (before - 1);
    add "\r\n";
    add (String.concat "\r\n" changed));
  if first < before || first < now || before = 0 then at := if first < now then now - 1 else first;
  if final then (
    go_to (now - 1);
    add "\r\n";
    if t.vi then add "\027[0 q";
    t.final_rows <- List.length rows;
    t.drawn <- [];
    t.drawn_row <- 0)
  else (
    go_to row;
    add "\r";
    if column > 0 then add (Printf.sprintf "\027[%dC" column);
    (* The cursor's shape says which of vi's modes this is: a block for
       commands, a bar for inserting. *)
    if t.vi then add (if t.command then "\027[2 q" else "\027[6 q");
    t.drawn <- all;
    t.drawn_row <- row);
  add "\027[?25h";
  term.output (Buffer.contents out)

(* Draws the phrase that was just sent again, over itself, with the part
   of it an error is in marked. That only works while nothing's been
   printed under it and all of it is still on the screen. The offsets are
   the phrase's, which starts at the first thing typed that isn't a
   space. *)
let underline t (term : Terminal.t) start stop =
  let height, columns = term.size () in
  if t.final_rows > 0 && t.final_rows < height then (
    let rec lead i = if i < length t && String.trim (String.make 1 t.text.[i]) = "" then lead (i + 1) else i in
    let lead = lead 0 in
    let rows, _ = input_rows ~error:(lead + start, lead + stop) t ~columns in
    term.output (Printf.sprintf "\027[%dA\r\027[J%s\r\n" t.final_rows (String.concat "\r\n" rows)))

(* Reads a phrase. The terminal has to be in raw mode. *)
let read t (term : Terminal.t) =
  set t "" 0;
  t.undo <- [];
  t.menu <- None;
  t.search <- None;
  t.hint <- [];
  t.hint_call <- None;
  t.entry <- -1;
  t.command <- false;
  t.pending <- "";
  t.drawn <- [];
  t.drawn_row <- 0;
  (* What a name means can change with every evaluation. *)
  Hashtbl.reset t.hints;
  let finish result =
    draw ~final:true t term;
    result
  in
  let rec loop () =
    (* With more keys waiting there's no point in drawing for this one. The
       hint takes asking the server, so it waits for a pause in the typing. *)
    if not (term.ready 0.) then (
      draw t term;
      if (not (term.ready 0.1)) && refresh_hint t then draw t term);
    (* A window that changed size while nothing was typed gets the input
       drawn for the new one. *)
    let rec wait () =
      if (not (term.ready (-1.))) && term.resized () then (
        t.drawn <- [];
        draw t term;
        wait ())
    in
    wait ();
    match feed t (Keys.decode term.input) with
    | Continue -> loop ()
    | Clear_screen ->
        term.output "\027[H\027[2J";
        t.drawn <- [];
        t.drawn_row <- 0;
        loop ()
    | Submit phrase ->
        History.add t.history phrase;
        finish (Phrase phrase)
    | Interrupt -> finish Interrupted
    | End_of_input -> finish Eof
  in
  loop ()
