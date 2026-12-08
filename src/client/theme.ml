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

let sgr style =
  match style with
  | Selected -> "7"
  | Matching -> "1;4"
  | Error -> if !colors then "4;31" else "4"
  | Active -> "1"
  | _ when not !colors -> ""
  | Plain -> ""
  | Keyword -> "35"
  | String -> "32"
  | Comment -> "90"
  | Number -> "36"
  | Constructor -> "33"
  | Directive -> "1;35"
  | Variable -> "36"
  | Prompt -> "1;34"
  | Faint -> "2"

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
