(* The styles there are, and what they look like. *)

type style =
  | Plain
  | Keyword
  | String
  | Comment
  | Number
  | Constructor
  | Directive
  | Variable
  | Prompt
  | Faint
  | Selected
  | Matching
  | Error
  | Active

(* https://no-color.org *)
let colors = ref (Option.value ~default:"" (Sys.getenv_opt "NO_COLOR") = "")

(* A color of the terminal's own sixteen, which follow its palette, or one
   that's the same everywhere. *)
type color = Ansi of int | Rgb of int * int * int

(* How a style looks: its color, and the attributes as SGR's numbers, 1
   for bold, 2 faint, 3 italic, 4 underlined, 7 reversed. *)
type look = { color : color option; attributes : int list }

type theme = style -> look

let look ?(attributes = []) ?color () = { color; attributes }
let ansi n = look ~color:(Ansi n) ()
let rgb ?attributes hex = look ?attributes ~color:(Rgb (hex lsr 16, (hex lsr 8) land 255, hex land 255)) ()

(* What no theme changes: these have to stay visible without colors. *)
let fixed = function
  | Selected -> Some (look ~attributes:[ 7 ] ())
  | Matching -> Some (look ~attributes:[ 1; 4 ] ())
  | Active -> Some (look ~attributes:[ 1 ] ())
  | _ -> None

(* The terminal's own colors, so it looks right on any background. *)
let default : theme = function
  | Keyword -> ansi 5
  | String -> ansi 2
  | Comment -> ansi 8
  | Number | Variable -> ansi 6
  | Constructor -> ansi 3
  | Directive -> look ~attributes:[ 1 ] ~color:(Ansi 5) ()
  | Prompt -> look ~attributes:[ 1 ] ~color:(Ansi 4) ()
  | Error -> look ~attributes:[ 4 ] ~color:(Ansi 1) ()
  | Faint -> look ~attributes:[ 2 ] ()
  | _ -> look ()

(* keyword, string, comment, number, constructor, directive, variable,
   prompt, error *)
let palette (k, s, c, n, u, d, v, p, e) : theme = function
  | Keyword -> rgb k
  | String -> rgb s
  | Comment -> rgb c
  | Number -> rgb n
  | Constructor -> rgb u
  | Directive -> rgb ~attributes:[ 1 ] d
  | Variable -> rgb v
  | Prompt -> rgb ~attributes:[ 1 ] p
  | Error -> rgb ~attributes:[ 4 ] e
  | Faint -> look ~attributes:[ 2 ] ()
  | _ -> look ()

let themes =
  [
    ("default", default);
    ("tokyo-night", palette (0xbb9af7, 0x9ece6a, 0x565f89, 0xff9e64, 0x2ac3de, 0x7dcfff, 0xe0af68, 0x7aa2f7, 0xf7768e));
    ("zenburn", palette (0xf0dfaf, 0xcc9393, 0x7f9f7f, 0x8cd0d3, 0x7cb8bb, 0x94bff3, 0xdfaf8f, 0xf0dfaf, 0xdca3a3));
    ("solarized-dark", palette (0x859900, 0x2aa198, 0x586e75, 0xd33682, 0xb58900, 0xcb4b16, 0x268bd2, 0x268bd2, 0xdc322f));
    ("solarized-light", palette (0x859900, 0x2aa198, 0x93a1a1, 0xd33682, 0xb58900, 0xcb4b16, 0x268bd2, 0x268bd2, 0xdc322f));
  ]

let theme = ref default

(* Styles a setting gave a look of their own, over the theme's. *)
let overrides : (style * look) list ref = ref []

let names =
  [
    ("keyword", Keyword); ("string", String); ("comment", Comment); ("number", Number);
    ("constructor", Constructor); ("directive", Directive); ("variable", Variable); ("prompt", Prompt);
    ("error", Error); ("hint", Faint); ("selected", Selected); ("matching", Matching); ("active", Active);
  ]

let ansi_names = [ "black"; "red"; "green"; "yellow"; "blue"; "magenta"; "cyan"; "white" ]

(* A look as a setting has it: words, each an attribute or a color, which
   is one of the terminal's by name or any as #rrggbb. *)
let look_of_string s =
  let index name = List.find_index (( = ) name) ansi_names in
  let word look w =
    Option.bind look @@ fun look ->
    let attribute n = Some { look with attributes = look.attributes @ [ n ] } in
    let color c = Some { look with color = Some c } in
    match w with
    | "bold" -> attribute 1
    | "faint" -> attribute 2
    | "italic" -> attribute 3
    | "underline" -> attribute 4
    | "reverse" -> attribute 7
    | _ when String.length w = 7 && w.[0] = '#' && not (String.contains w '_') -> (
        match int_of_string_opt ("0x" ^ String.sub w 1 6) with
        | Some hex -> Some { look with color = (rgb hex).color }
        | None -> None)
    | _ when String.starts_with ~prefix:"bright-" w ->
        Option.bind (index (String.sub w 7 (String.length w - 7))) (fun n -> color (Ansi (n + 8)))
    | _ -> Option.bind (index w) (fun n -> color (Ansi n))
  in
  List.fold_left word (Some (look ())) (List.filter (( <> ) "") (String.split_on_char ' ' s))

(* Terminals that take any color say so. The others get the nearest of
   the 256 that nearly all of them have. *)
let truecolor = ref (match Sys.getenv_opt "COLORTERM" with Some ("truecolor" | "24bit") -> true | _ -> false)

let nearest_256 (r, g, b) =
  let levels = [| 0; 95; 135; 175; 215; 255 |] in
  let level v =
    let best = ref 0 in
    Array.iteri (fun i l -> if abs (l - v) < abs (levels.(!best) - v) then best := i) levels;
    !best
  in
  let distance (x, y, z) = ((x - r) * (x - r)) + ((y - g) * (y - g)) + ((z - b) * (z - b)) in
  let cr, cg, cb = (level r, level g, level b) in
  let gray = max 0 (min 23 (((r + g + b) / 3 - 3) / 10)) in
  let shade = 8 + (10 * gray) in
  if distance (shade, shade, shade) < distance (levels.(cr), levels.(cg), levels.(cb)) then 232 + gray
  else 16 + (36 * cr) + (6 * cg) + cb

let sgr style =
  let usual = match fixed style with Some look -> look | None -> !theme style in
  (* A setting that only names a color keeps the style's attributes, and
     without colors no setting counts: the selection and an error have to
     stay marked. *)
  let { color; attributes } =
    match List.assq_opt style !overrides with
    | Some look when !colors -> if look.attributes = [] then { look with attributes = usual.attributes } else look
    | _ -> usual
  in
  let color =
    match color with
    | Some _ when not !colors -> []
    | None -> []
    | Some (Ansi n) -> [ string_of_int (if n < 8 then 30 + n else 82 + n) ]
    | Some (Rgb (r, g, b)) ->
        if !truecolor then [ Printf.sprintf "38;2;%d;%d;%d" r g b ]
        else [ Printf.sprintf "38;5;%d" (nearest_256 (r, g, b)) ]
  in
  (* Without colors only what has to stand out does. *)
  let attributes =
    if !colors || fixed style <> None || style = Error then List.map string_of_int attributes else []
  in
  String.concat ";" (attributes @ color)

let paint style text =
  match sgr style with
  | "" -> text
  | code -> Printf.sprintf "\027[%sm%s\027[0m" code text

let of_kind : Lexer.kind -> style = function
  | Keyword -> Keyword
  | String | Char -> String
  | Comment -> Comment
  | Number -> Number
  | Uident -> Constructor
  | Directive -> Directive
  | Label | Typevar -> Variable
  | Lident | Operator | Open | Close | Separator | Terminator -> Plain

(* The style of every byte of some code. *)
let styles (lexed : Lexer.t) =
  let styles = Array.make (String.length lexed.source) Plain in
  List.iter
    (fun (t : Lexer.token) ->
      Array.fill styles t.start (t.stop - t.start) (of_kind t.kind);
      (* The modules that qualify a value look like modules anywhere. *)
      if t.kind = Lident then
        match String.rindex_from_opt lexed.source (t.stop - 1) '.' with
        | Some dot when dot > t.start -> Array.fill styles t.start (dot - t.start) Constructor
        | _ -> ())
    lexed.tokens;
  styles

(* Code with its colors, for what gets printed and not edited. *)
let highlight code =
  let styles = styles (Lexer.lex code) in
  let out = Buffer.create (String.length code * 2) in
  let rec go start i =
    if i >= String.length code || styles.(i) <> styles.(start) then (
      Buffer.add_string out (paint styles.(start) (String.sub code start (i - start)));
      if i < String.length code then go i (i + 1))
    else go start (i + 1)
  in
  if code <> "" then go 0 1;
  Buffer.contents out
