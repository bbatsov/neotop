(* The lexer, the keys, the history and the line editor, which draws on a
   terminal made up for the tests. *)

open Neotop_client
open Check

(* Lexer *)

let () =
  let ends code = Lexer.ends_phrase (Lexer.lex code) in
  check "a terminator ends a phrase" (ends "1 + 2;;");
  check "nothing else does" (not (ends "1 + 2"));
  check "a terminator in a string doesn't" (not (ends "\"1;;\""));
  check "nor in a comment" (not (ends "1 (* ;; *)"));
  check "nor in a quoted string" (not (ends "{|1;;|}" || ends "{id|1;;|}|id};;x"));
  check "a comment may follow it" (ends "1;; (* done *)");
  check "an open string swallows it" (not (ends "\"abc;;"));
  check "an open comment too" (not (ends "(* abc;;"));
  check "a quote in a character is no string" (ends "'\"';;");
  check "nor is a prime in a name" (ends "let f x' = x';;");
  check "an escaped quote stays in the string" (not (ends "\"a\\\";;"))

let kinds code =
  List.map (fun (t : Lexer.token) -> (t.kind, String.sub code t.start (t.stop - t.start))) (Lexer.lex code).tokens

let () =
  check "a polymorphic variant's tag is one token" (kinds "`Circle 1." = Lexer.[ (Uident, "`Circle"); (Number, "1.") ])

let () =
  check "a binding operator is one keyword"
    (kinds "let* x = y and+ z = w" |> List.filter (fun (k, _) -> k = Lexer.Keyword) |> List.map snd = [ "let*"; "and+" ])

let () =
  check "tokens"
    (kinds "let x = List.map f 1.5e-3 'a' \"s\" (* c *) ~l:Some 'b;;"
    = Lexer.[
        (Keyword, "let"); (Lident, "x"); (Operator, "="); (Lident, "List.map"); (Lident, "f");
        (Number, "1.5e-3"); (Char, "'a'"); (String, "\"s\""); (Comment, "(* c *)");
        (Label, "~l:"); (Uident, "Some"); (Typevar, "'b"); (Terminator, ";;");
      ]);
  check "a directive starts a phrase"
    (kinds "#use \"f\";; #show x" = Lexer.[ (Directive, "#use"); (String, "\"f\""); (Terminator, ";;"); (Directive, "#show"); (Lident, "x") ]);
  check "elsewhere # is an operator" (kinds "o#m" = Lexer.[ (Lident, "o"); (Operator, "#"); (Lident, "m") ]);
  check "comments nest" (kinds "(* a (* b *) c *) 1" = Lexer.[ (Comment, "(* a (* b *) c *)"); (Number, "1") ]);
  check "an open string is unfinished" (Lexer.lex "\"abc").unfinished

let () =
  let prefix code = Lexer.prefix_at (Lexer.lex code) (String.length code) in
  check "a qualified name" (prefix "f List.ma" = Some (2, "List.ma"));
  check "a plain name" (prefix "x + fo" = Some (4, "fo"));
  check "a field" (prefix "r.fie" = Some (2, "fie"));
  check "a directive" (prefix "#us" = Some (0, "#us"));
  check "nothing in a string" (prefix "\"List.ma" = None);
  check "nothing for a number" (prefix "12" = None);
  check "nothing after a space" (prefix "f " = None);
  let argument code = Lexer.argument_at (Lexer.lex code) (String.length code) in
  check "the string of a directive" (argument "#require \"st" = Some (10, "require", "st"));
  check "its last package" (argument "#require \"str,un" = Some (14, "require", "un"));
  check "a file's path" (argument "1;; #use \"src/fo" = Some (10, "use", "src/fo"));
  check "not once the string is closed" (argument "#use \"a.ml\"" = None);
  check "any other string is no argument" (argument "print \"st" = None)

let () =
  let head code = Lexer.head_at (Lexer.lex code) (String.length code) in
  check "the function before its arguments" (head "List.map f " = Some "List.map");
  check "from inside an argument" (head "List.map (fun x -> x + " = Some "List.map");
  check "after a binding" (head "let y = f x" = Some "f");
  check "past an argument in parentheses" (head "f (g a) " = Some "f");
  check "after a pipe" (head "x |> List.iter print_" = Some "List.iter");
  check "the phrase before doesn't count" (head "f x;; 1 + " = None);
  check "no function, no head" (head "1 + " = None);
  check "nor in a string" (head "f \"x" = None);
  let call code =
    Option.map (fun (c : Lexer.call) -> (c.head, c.given, c.label)) (Lexer.call_at (Lexer.lex code) (String.length code))
  in
  check "no arguments yet" (call "f " = Some ("f", [], None));
  check "the arguments before the cursor" (call "f a (b c) " = Some ("f", [ ""; "" ], None));
  check "but not the one being typed" (call "f a b" = Some ("f", [ "" ], None));
  check "arguments with labels" (call "f ~x:1 ~y a " = Some ("f", [ "x"; "y"; "" ], None));
  check "a label being given its value" (call "f a ~x:" = Some ("f", [ "" ], Some "x"));
  check "and while that's typed" (call "f a ~x:fo" = Some ("f", [ "" ], Some "x"));
  check "inside an argument in brackets" (call "f a (g 1 + " = Some ("f", [ "" ], None));
  check "which may have a label" (call "f a ~x:(fun y -> y + " = Some ("f", [ "" ], Some "x"));
  check "the cursor inside an argument is still in that one"
    (Option.map (fun (c : Lexer.call) -> c.given) (Lexer.call_at (Lexer.lex "f abc def") 4) = Some []);
  check "an optional argument" (call "f ?x:None a " = Some ("f", [ "x"; "" ], None))

let () =
  let matching code = Lexer.matching (Lexer.lex code) in
  check "the delimiter before the cursor" (matching "(a (b))" 7 = Some (0, 6));
  check "the one at the cursor" (matching "(a (b))" 3 = Some (3, 5));
  check "one without a match" (matching "(a" 1 = None)

let () =
  let colors = !Theme.colors in
  Theme.colors := true;
  check_string "highlighting" ~expected:"\027[35mlet\027[0m x = \027[36m1\027[0m" (Theme.highlight "let x = 1");
  check_string "a value's modules are colored as modules"
    ~expected:"\027[33mList\027[0m.map \027[33mA.B\027[0m.c r.f" (Theme.highlight "List.map A.B.c r.f");
  (* Settings: a theme, and looks of one's own. *)
  let truecolor = !Theme.truecolor in
  let problems = ref [] in
  let settings lines = Config.parse ~report:(fun line message -> problems := (line, message) :: !problems) lines in
  Theme.truecolor := true;
  let s = settings [ "# mine"; ""; "theme = tokyo-night"; "keys = vi"; "color.number = bright-red bold" ] in
  check "the settings say which keys" (s.vi && !problems = []);
  check_string "a theme has colors of its own, and a setting goes over it"
    ~expected:"\027[38;2;187;154;247mlet\027[0m x = \027[1;91m1\027[0m" (Theme.highlight "let x = 1");
  Theme.truecolor := false;
  check_string "which become the nearest of 256 where that's all there is"
    ~expected:"\027[38;5;141mlet\027[0m" (Theme.highlight "let");
  check "grays go to the gray ramp" (Theme.nearest_256 (0x56, 0x5f, 0x89) = 60 && Theme.nearest_256 (128, 128, 128) = 244);
  ignore (settings [ "theme = nope"; "color.keyword = #12"; "keys"; "colour.x = red"; "color.string = #00ff00 italic" ]);
  check "what's wrong gets reported with its line, and the rest counts"
    (List.rev_map fst !problems = [ 1; 2; 3; 4 ] && (problems := []; true)
    && Theme.sgr Theme.String = "3;38;5;46");
  ignore (settings [ "color.selected = red"; "color.error = #12_456" ]);
  check "a color alone keeps what the style has besides" (Theme.sgr Theme.Selected = "7;31");
  Theme.colors := false;
  check "and without colors no setting counts" (Theme.sgr Theme.Selected = "7" && Theme.sgr Theme.Error = "4");
  Theme.colors := true;
  Theme.truecolor := truecolor;
  Theme.theme := Theme.default;
  Theme.overrides := [];
  Theme.colors := false;
  check_string "and none of it" ~expected:"let x = 1" (Theme.highlight "let x = 1");
  check "without colors, what has to stand out still does"
    (Theme.sgr Theme.Error = "4" && Theme.sgr Theme.Selected = "7" && Theme.sgr Theme.Faint = "");
  Theme.colors := colors

(* Indentation: each sample, with its indentation taken away, comes back
   as it's written here. *)

let () =
  let strip code =
    String.split_on_char '\n' code |> List.map String.trim |> String.concat "\n"
  in
  let stays name code = check_string ("indenting " ^ name) ~expected:code (Indent.phrase (strip code)) in
  stays "a let" "let f x =\n  x + 1;;";
  stays "a let in a let"
    "let f x =\n  let y =\n    x + 1\n  in\n  let z = 2 in\n  y + z;;";
  stays "definitions one after another" "let x = 1\nlet y =\n  2\nlet z = 3";
  stays "let and and" "let rec f x =\n  g x\nand g x =\n  f x";
  stays "a match"
    "let f x =\n  match x with\n  | None -> 0\n  | Some y ->\n      let z = y in\n      z + 1";
  stays "a function" "let area = function\n  | Circle r -> r\n  | Rect (w, h) ->\n      w *. h;;";
  stays "a match in a match's arm"
    "match a with\n| A ->\n    match b with\n    | B -> 1\n    | C -> 2";
  stays "try" "try\n  f ()\nwith\n| Not_found -> 0\n| Exit -> 1";
  stays "if" "let f x =\n  if x then\n    1\n  else if y then\n    2\n  else\n    3";
  stays "if in a sequence" "let () =\n  if x then\n    f ();\n  g ();\n  h ()";
  stays "a variant" "type shape =\n  | Circle of float\n  | Rect of float * float";
  stays "a record" "type t = {\n  name : string;\n  age : int;\n}\nlet x = 1";
  stays "a list" "let xs =\n  [ 1;\n    2;\n    3 ]";
  stays "brackets that end a line" "let xs = [\n  1;\n  2;\n]";
  stays "a module"
    "module M = struct\n  type t = int\n  let x = 1\n  let f y =\n    y + x\nend\nlet z = M.x";
  stays "a signature" "module type S = sig\n  type t\n  val f : t -> t\nend";
  stays "begin and end" "let f x =\n  if x then begin\n    g ();\n    h ()\n  end;\n  k ()";
  stays "loops" "let () =\n  for i = 1 to 10 do\n    print_int i\n  done;\n  while true do\n    ()\n  done";
  stays "a fun in an application" "let () =\n  List.iter (fun x ->\n    print_int x)";
  stays "a fun after an operator" "let f =\n  xs |> List.map (fun x ->\n    x + 1)";
  stays "binding operators" "let f x =\n  let* y = x in\n  let+ z = y\n  and+ w = y in\n  z + w";
  stays "let open and a local module" "let f x =\n  let open List in\n  let module M = Map in\n  x";
  stays "a comment" "let f x =\n  (* about x *)\n  x";
  stays "a comment between definitions" "let x =\n  1\n\n(* about y *)\nlet y = 2";
  stays "a terminator on its own line" "let f x =\n  x\n;;";
  check_string "a string's lines are left alone" ~expected:"let s =\n  \"a\n      b\""
    (Indent.phrase "let s =\n\"a\n      b\"");
  check_string "and a comment's" ~expected:"(* a\n     b *)\nlet x = 1" (Indent.phrase "(* a\n     b *)\n  let x = 1");
  let at code = Indent.line (Lexer.lex code) (String.length code) in
  check "a new line after = goes in" (at "let f x =\n" = 2);
  check "after an arm's arrow further" (at "match x with\n| A ->\n" = 4);
  check "and after with at the arms" (at "let f x =\n  match x with\n" = 2);
  check "after a whole definition it's at the margin" (at "let x = 1 in\n" = 0);
  check "inside brackets it lines up with what's in them" (at "foo (bar,\n" = 5)

(* Keys *)

(* What was typed: the next byte of it, and whether there's more. *)
let input_of s =
  let pos = ref 0 in
  let next _ =
    if !pos < String.length s then (
      incr pos;
      Some s.[!pos - 1])
    else None
  in
  (next, fun _ -> !pos < String.length s)

let keys s =
  let input, _ = input_of s in
  let rec go acc = match Keys.decode input with Keys.Eof -> List.rev acc | key -> go (key :: acc) in
  go []

let () =
  check "characters" (keys "a\xc3\xa9" = [ Char "a"; Char "\xc3\xa9" ]);
  check "control keys" (keys "\r\t\x03\x7f\n" = [ Enter; Tab; Ctrl 'c'; Backspace; Ctrl 'j' ]);
  check "arrows" (keys "\027[A\027[B\027[C\027[D\027OA" = [ Up; Down; Right; Left; Up ]);
  check "with modifiers" (keys "\027[1;5D\027[1;3C" = [ Word_left; Word_right ]);
  check "the rest of the keypad" (keys "\027[3~\027[H\027[F\027[Z" = [ Delete; Home; End; Backtab ]);
  check "meta" (keys "\027b\027\r\027\x7f" = [ Meta 'b'; Meta_enter; Meta_backspace ]);
  check "escape on its own" (keys "\027" = [ Escape ]);
  check "a paste" (keys "\027[200~let x\r= 1\027[201~a" = [ Paste "let x\r= 1"; Char "a" ])

(* History *)

let () =
  let file = Filename.concat (Filename.temp_dir "neotop" "history") "dir/history" in
  let history = History.load ~file () in
  List.iter (History.add history) [ "1;;"; "let f x =\n  x \\ 2;;"; "let f x =\n  x \\ 2;;"; "" ];
  check "newest first, no repeats" (history.entries = [ "let f x =\n  x \\ 2;;"; "1;;" ]);
  check "kept between runs" ((History.load ~file ()).entries = history.entries)

(* A terminal with just enough of one to see what the editor drew. *)

module Screen = struct
  type t = { columns : int; rows : Bytes.t array; mutable row : int; mutable column : int }

  let create columns =
    { columns; rows = Array.init 40 (fun _ -> Bytes.make columns ' '); row = 0; column = 0 }

  let write t s =
    let n = String.length s in
    let rec go i =
      if i < n then
        match s.[i] with
        | '\027' when i + 1 < n && s.[i + 1] = '[' ->
            let rec final j = if s.[j] >= '@' then j else final (j + 1) in
            let stop = final (i + 2) in
            let count = Option.value ~default:1 (int_of_string_opt (String.sub s (i + 2) (stop - i - 2))) in
            (match s.[stop] with
            | 'A' -> t.row <- max 0 (t.row - count)
            | 'B' -> t.row <- t.row + count
            | 'C' -> t.column <- min (t.columns - 1) (t.column + count)
            | 'H' ->
                t.row <- 0;
                t.column <- 0
            | 'J' ->
                let from = if count = 2 then 0 else t.row in
                if count <> 2 then Bytes.fill t.rows.(t.row) t.column (t.columns - t.column) ' ';
                Array.iteri (fun i row -> if i > from || count = 2 then Bytes.fill row 0 t.columns ' ') t.rows
            | _ -> ());
            go (stop + 1)
        | '\r' ->
            t.column <- 0;
            go (i + 1)
        | '\n' ->
            t.row <- t.row + 1;
            go (i + 1)
        | c ->
            (* Like a real one, it wraps when the next character comes. *)
            if t.column >= t.columns then (
              t.column <- 0;
              t.row <- t.row + 1);
            Bytes.set t.rows.(t.row) t.column c;
            t.column <- t.column + 1;
            go (i + 1)
    in
    go 0

  let trim_right s =
    let rec stop i = if i > 0 && s.[i - 1] = ' ' then stop (i - 1) else i in
    String.sub s 0 (stop (String.length s))

  let lines t =
    let lines = Array.to_list (Array.map (fun row -> trim_right (Bytes.to_string row)) t.rows) in
    let rec drop = function "" :: rest -> drop rest | lines -> lines in
    List.rev (drop (List.rev lines))

  let terminal ?(typed = "") t : Terminal.t =
    let input, ready = input_of typed in
    { input; ready; output = write t; size = (fun () -> (10, t.columns)); resized = (fun () -> false) }
end

(* The editor *)

let editor ?vi ?(history = []) ?(names = [ "List.map"; "List.map2"; "List.mapi"; "List.iter" ]) () =
  let complete ?directive ?labels_of prefix =
    (if directive = Some "require" then [ "str"; "stdlib-shims" ]
     else if labels_of = Some "ListLabels.map" then [ "f" ]
     else if labels_of <> None then []
     else names)
    |> List.filter (String.starts_with ~prefix)
    |> List.map (fun name -> { Editor.name; detail = "a type" })
  in
  (* The parameter after the ones given stands out. *)
  let hint (call : Lexer.call) : Editor.hint =
    if call.head = "List.map" then
      [ ("List.map : ", false); ("('a -> 'b)", call.given = []); (" -> ", false); ("'a list", List.length call.given = 1); (" -> 'b list", false) ]
    else []
  in
  Editor.create ?vi ~complete ~hint { History.entries = history; file = None }

let feed editor s = List.map (Editor.feed editor) (keys s)

let typed ?history s =
  let editor = editor ?history ?names:None () in
  ignore (feed editor s);
  Editor.text editor

(* vi's keys: what's typed, with an ESC wherever the string has one. *)
let vi ?history s =
  let editor = editor ~vi:true ?history ?names:None () in
  List.iteri
    (fun i part ->
      if i > 0 then ignore (Editor.feed editor Keys.Escape);
      ignore (feed editor part))
    (String.split_on_char '\027' s);
  editor

let () =
  let text s = Editor.text (vi s) in
  check_string "vi starts in insert mode" ~expected:"let x = 1" (text "let x = 1");
  check_string "ESC goes to command mode, where the keys move" ~expected:"let Yx = 1X" (text "let x = 1\027aX\0270wiY");
  check_string "h and l stay on the line" ~expected:"Yab\ncdX" (text "ab\ncd\027llllaX\027kkhhhhhiY");
  check_string "b, e and $" ~expected:"foo.Zbar_baYz quxX" (text "foo.bar_baz qux\027$aX\027bbeiY\0270wwiZ");
  check_string "e gets past a word that ends in a wider character" ~expected:"a\xc3\xa9 bX" (text "a\xc3\xa9 b\0270eeaX");
  check_string "dw on a line's last word leaves the line break" ~expected:"a \n  c" (text "a b\n  c\027ggwdw");
  check_string "x and X delete a character" ~expected:"ac" (text "abcd\027xX");
  check_string "dw, and de" ~expected:"three" (text "one two three\0270dwde" |> String.trim);
  check_string "D deletes the rest of the line" ~expected:"a c" (text "a bbb c dd\0270wdwwD" |> String.trim);
  check_string "db and d$" ~expected:"a c" (text "a bbb c dd\0270wwdbwd$" |> String.trim);
  check_string "cw changes a word and keeps the space" ~expected:"let y = 1" (text "let x = 1\0270wcwy");
  check_string "C changes the rest of the line" ~expected:"let z" (text "let x = 1\0270wCz");
  check_string "dd takes the line out" ~expected:"a\nc" (text "a\nb\nc\027kdd");
  check_string "the last one too" ~expected:"a\nb" (text "a\nb\nc\027dd");
  check_string "p puts it back under the cursor's line" ~expected:"b\na\nc" (text "a\nb\nc\027kkddp");
  check_string "and P above it" ~expected:"a\nc\nb\nc" (text "a\nb\nc\027yykP");
  check_string "p after x swaps characters" ~expected:"ba" (text "ab\0270xp");
  check_string "cc keeps the line's indentation" ~expected:"let f x =\n  y" (text "let f x =\nx + 1\027ccy");
  check_string "o opens a line, indented" ~expected:"let f x =\n  y" (text "let f x =\027oy");
  check_string "O opens one above" ~expected:"a\nb" (text "b\027Oa");
  check_string "I and A" ~expected:"<ab>" (text "ab\027I<\027A>");
  check_string "r replaces a character" ~expected:"abX" (text "abc\027rX");
  check_string "u undoes" ~expected:"abc" (text "abc\0270Du");
  check_string "gg and G" ~expected:"Ya\nbX" (text "a\nb\027ggiY\027GaX");
  check_string "ESC forgets a command that was started" ~expected:"ab" (text "ab\027d\027");
  check "Enter still sends the phrase"
    (let editor = vi "1;;\027" in
     Editor.feed editor Keys.Enter = Editor.Submit "1;;");
  check_string "k recalls the history" ~expected:"old;;" (Editor.text (vi ~history:[ "old;;" ] "\027k"));
  let screen = Screen.create 40 in
  let editor = vi "ab\027" in
  Editor.draw editor (Screen.terminal screen);
  check "in command mode the cursor is on the last character" ((screen.row, screen.column) = (0, 3))

let drawn ?(columns = 40) ?(hint = false) ?final editor =
  let screen = Screen.create columns in
  let term = Screen.terminal screen in
  Editor.draw editor term;
  if hint then ignore (Editor.refresh_hint editor);
  Editor.draw ?final editor term;
  (Screen.lines screen, (screen.row, screen.column))

let () =
  let e = editor () in
  check "Enter before the terminator starts a line" (feed e "let f x =\r" = List.init 10 (fun _ -> Editor.Continue));
  check "Enter after it sends the phrase" (List.mem (Editor.Submit "let f x =\n  x;;") (feed e "x;;\r"));
  check_string "Enter on nothing does nothing" ~expected:"" (typed "\r");
  check_string "a new line starts where the code puts it" ~expected:"let f x =\n  match x with\n  | A ->\n      1"
    (typed "let f x =\rmatch x with\r| A ->\r1");
  check_string "a word that closes something moves its line back" ~expected:"let f x =\n  let y =\n    1\n  in"
    (typed "let f x =\rlet y =\r1\rin");
  check_string "and one that only starts like it moves it forth again"
    ~expected:"let f x =\n  let y =\n    1\n    int_of_string" (typed "let f x =\rlet y =\r1\rint_of_string");
  check_string "a bar goes under the match" ~expected:"let f = function\n  | A -> 1\n  | B" (typed "let f = function\r| A -> 1\r| B");
  check_string "a definition after another starts where that one did"
    ~expected:"module M = struct\n  let x = 1\n  let y = 2\n  type t" (typed "module M = struct\rlet x = 1\rlet y = 2\rtype t");
  check_string "end goes under what it ends" ~expected:"module M = struct\n  let x = 1\nend" (typed "module M = struct\rlet x = 1\rend");
  check_string "a line moved by hand takes the next one with it" ~expected:"let x =\n  f a\n    b\n    c"
    (typed "let x =\rf a\r\tb\rc");
  check_string "until something opens on it" ~expected:"let x =\n  f a\n    (b,\n     c"
    (typed "let x =\rf a\r\t(b,\rc");
  check_string "a line broken in two has both parts in place" ~expected:"let f x =\n  x"
    (typed "let f x =x\027[D\n");
  check_string "M-q indents the phrase again" ~expected:"let f x =\n  if x then\n    1\n  else\n    2"
    (typed "\027[200~let f x =\nif x then\n1\nelse\n2\027[201~\027q");
  check_string "C-j starts a line even after a terminator" ~expected:"1;;\n" (typed "1;;\n");
  check_string "TAB at the start of a line indents it further" ~expected:"a\n  b" (typed "a\r\tb");
  check_string "and to where it belongs when it's short of that" ~expected:"let x =\n  1"
    (typed "\027[200~let x =\n1\027[201~\027[D\t");
  check_string "Shift-TAB takes a step back" ~expected:"let x =\n1" (typed "let x =\r\027[Z1");
  check_string "a paste doesn't send anything" ~expected:"1;;\n2;;\n" (typed "\027[200~1;;\r\n2;;\r\027[201~");
  check "C-d on nothing ends the input" (feed (editor ()) "\x04" = [ Editor.End_of_input ]);
  check_string "and deletes otherwise" ~expected:"b" (typed "ab\x01\x04");
  check "C-c interrupts" (feed (editor ()) "abc\x03" |> List.mem Editor.Interrupt)

let () =
  check_string "moving and inserting" ~expected:"hello, world" (typed "hello world\x01\027f,");
  check_string "killing to the end of the line" ~expected:"hello" (typed "hello world\x01\027f\x0b");
  check_string "and yanking it back" ~expected:"hello world" (typed "hello world\x01\027f\x0b\x19");
  check_string "killing a word" ~expected:"hello " (typed "hello world\x17");
  check_string "killing to the start of the line" ~expected:"a\n" (typed "a\rbcd\x15");
  check_string "backspace takes a whole character" ~expected:"a" (typed "a\xc3\xa9\x7f");
  check_string "undo takes back a run of typing" ~expected:"" (typed "hello\x1f");
  check_string "and an edit" ~expected:"hello world" (typed "hello world\x17\x1f");
  check_string "up and down move between lines" ~expected:"aXbc\nd" (typed "abc\rd\027[AX")

let () =
  check_string "TAB completes as far as the candidates agree" ~expected:"List.map" (typed "List.ma\t");
  check_string "and then goes through them" ~expected:"List.map2" (typed "List.ma\t\t\t");
  check_string "backwards too" ~expected:"List.mapi" (typed "List.ma\t\027[Z");
  check_string "all the way when there's one" ~expected:"List.iter" (typed "List.it\t");
  check_string "escape puts back what was typed" ~expected:"List.map" (typed "List.ma\t\t\t\027");
  check_string "Enter takes the candidate and stays" ~expected:"List.map2" (typed "List.ma\t\t\t\r");
  check_string "typing goes on" ~expected:"List.map2 f" (typed "List.ma\t\t\t f");
  check_string "and narrows what's on offer" ~expected:"List.mapi" (typed "List.\tmapi\t");
  check "the escapes of a character" (kinds "'\\n' '\\'' '\\x41' x" = Lexer.[ (Char, "'\\n'"); (Char, "'\\''"); (Char, "'\\x41'"); (Lident, "x") ]);
  check_string "after a tilde, the labels of the function being applied" ~expected:"ListLabels.map ~f"
    (typed "ListLabels.map ~\t");
  check_string "and no values" ~expected:"List.map ~Li" (typed "List.map ~Li\t");
  check_string "a directive's string gets what the directive takes" ~expected:"#require \"str" (typed "#require \"st\t\t");
  check_string "nothing to complete, nothing happens" ~expected:"Lisp.x" (typed "Lisp.x\t")

let () =
  let history = [ "List.map succ [1];;"; "2;;"; "1;;" ] in
  check_string "down with nothing newer stays put" ~expected:"" (typed ~history "\027[B");
  check_string "up goes back in history" ~expected:"2;;" (typed ~history "\027[A\027[A");
  check_string "down comes back to what was typed" ~expected:"dra" (typed ~history "dra\027[A\027[A\027[B\027[B");
  check_string "C-r searches it" ~expected:"List.map succ [1];;" (typed ~history "\x12succ");
  check_string "again for an older one" ~expected:"1;;" (typed ~history "\x12;;\x12\x12");
  check_string "C-g gives up" ~expected:"dra" (typed ~history "dra\x12succ\x07");
  check_string "any other key takes what it found" ~expected:"List.map succ [1];" (typed ~history "\x12succ\x7f\x05\x7f")

let () =
  let draw ?columns ?hint ?final s =
    let editor = editor () in
    ignore (feed editor s);
    drawn ?columns ?hint ?final editor
  in
  check "the prompt and the text" (draw "let x = 1" = ([ "# let x = 1" ], (0, 11)));
  check "more lines" (draw "let x =\r1" = ([ "# let x ="; "    1" ], (1, 5)));
  check "the cursor where it was left" (draw "let x =\r1\027[A" = ([ "# let x ="; "    1" ], (0, 5)));
  check "a long line wraps" (draw ~columns:10 "abcdefghijkl" = ([ "# abcdefgh"; "ijkl" ], (1, 4)));
  check "one that just fits puts the cursor on the next row"
    (draw ~columns:10 "abcdefgh" = ([ "# abcdefgh" ], (1, 0)));
  check "the menu goes under the input"
    (draw "List.ma\t" = ([ "# List.map"; " List.map   a type"; " List.map2  a type"; " List.mapi  a type" ], (0, 10)));
  check "with a count of what doesn't fit"
    (let editor = editor ~names:(List.init 12 (Printf.sprintf "x%02d")) () in
     ignore (feed editor "x\t");
     match List.rev (fst (drawn editor)) with last :: _ -> last = " and 7 more" | [] -> false);
  check "and so does the hint"
    (draw ~hint:true "List.map f " = ([ "# List.map f"; "List.map : ('a -> 'b) -> 'a list -> 'b" ], (0, 13)));
  check "neither is left behind"
    (draw ~hint:true ~final:true "List.map f " = ([ "# List.map f" ], (1, 0)));
  check "what's taller than the terminal shows the cursor's part"
    (draw "1\r2\r3\r4\r5\r6\r7\r8\r9\r10\r11\r12"
    = ([ "  4"; "  5"; "  6"; "  7"; "  8"; "  9"; "  10"; "  11"; "  12" ], (8, 4)))

let () =
  let read ?(history = []) input =
    let editor = editor ~history () in
    let screen = Screen.create 40 in
    let result = Editor.read editor (Screen.terminal ~typed:input screen) in
    (result, Screen.lines screen)
  in
  check "reading a phrase" (read "1 +\r2;;\r" = (Editor.Phrase "1 +\n2;;", [ "# 1 +"; "  2;;" ]));
  check "an interrupt leaves the line there" (read "abc\x03" = (Editor.Interrupted, [ "# abc" ]));
  check "the end of the input" (read "\x04" = (Editor.Eof, [ "#" ]));
  check "a terminal that went away" (read "" = (Editor.Eof, [ "#" ]));
  check "shorter text leaves nothing of the longer" (read "a\rb\rc\x7f\x7f\x7f\x7f;;\r" = (Editor.Phrase "a;;", [ "# a;;" ]));
  (* Only what changed gets written. *)
  let e = editor () and screen = Screen.create 40 and written = Buffer.create 256 in
  let term = Screen.terminal screen in
  let term = { term with output = (fun s -> Buffer.add_string written s; term.output s) } in
  ignore (feed e "let x =\r1");
  Editor.draw e term;
  Buffer.clear written;
  ignore (feed e "2");
  Editor.draw e term;
  check "a key writes its row and not the ones above it"
    (contains ~sub:"12" (Buffer.contents written) && not (contains ~sub:"let" (Buffer.contents written)));
  check "and the screen has it all" (Screen.lines screen = [ "# let x ="; "    12" ] && (screen.row, screen.column) = (1, 6));
  ignore (feed e "\027[A\005\x7f");
  Editor.draw e term;
  check "a change further up draws from there"
    (Screen.lines screen = [ "# let x"; "    12" ] && (screen.row, screen.column) = (0, 8));
  Buffer.clear written;
  Editor.draw e term;
  check "nothing new writes no rows" (not (contains ~sub:"let" (Buffer.contents written)));
  (* A window that changes size gets the input drawn again for it. *)
  let columns = ref 40 and resized = ref true in
  let screen = Screen.create 40 in
  let term = Screen.terminal ~typed:"abcdefghijkl" screen in
  let term =
    {
      term with
      size = (fun () -> (10, !columns));
      resized = (fun () -> let was = !resized in resized := false; if was then columns := 10; was);
    }
  in
  ignore (Editor.read (editor ()) term);
  check "a resize draws the input for the new width" (Screen.lines screen = [ "# abcdefgh"; "ijkl" ]);
  (* An error gets marked in the phrase, drawn again where it is. *)
  let colors = !Theme.colors in
  Theme.colors := true;
  let marked = editor () and screen = Screen.create 40 and written = Buffer.create 256 in
  let term = Screen.terminal ~typed:"\027[200~  1 + \"a\";;\027[201~\r" screen in
  let term = { term with output = (fun s -> Buffer.add_string written s; term.output s) } in
  check "a phrase to mark" (Editor.read marked term = Editor.Phrase "1 + \"a\";;");
  Buffer.clear written;
  Editor.underline marked term 4 7;
  check "the error is underlined in the phrase" (contains ~sub:"\027[4;31m\"a\"\027[0m" (Buffer.contents written));
  check "which stays where it was" (Screen.lines screen = [ "#   1 + \"a\";;" ] && screen.row = 1);
  Theme.colors := colors;
  let editor = editor () in
  ignore (Editor.read editor (Screen.terminal ~typed:"1;;\r" (Screen.create 40)));
  check "what was read is in the history"
    (Editor.read editor (Screen.terminal ~typed:"\027[A\r" (Screen.create 40)) = Editor.Phrase "1;;")

let () = finish ()
