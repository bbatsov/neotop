(* The client's lexer against the compiler's, over the standard library's
   sources: wherever the compiler sees a string, a character, a comment, a
   number, a keyword or a terminator, so should we, and nowhere else. *)

open Check

type kind = String | Char | Comment | Number | Keyword | Terminator

let name = function
  | String -> "string" | Char -> "character" | Comment -> "comment" | Number -> "number"
  | Keyword -> "keyword" | Terminator -> "terminator"

(* A line like # 1 "sys.ml.in" tells the compiler where the code came from,
   and it reads past it. *)
let in_line_directive source at =
  let start = match String.rindex_from_opt source (max 0 (at - 1)) '\n' with Some nl when at > 0 -> nl + 1 | _ -> 0 in
  start + 1 < String.length source && source.[start] = '#' && source.[start + 1] >= '0' && source.[start + 1] <= '9'

let ours source =
  List.filter_map
    (fun (t : Neotop_client.Lexer.token) ->
      let kind =
        if in_line_directive source t.start then None
        else
        match t.kind with
        | String -> Some String
        | Char -> Some Char
        | Comment -> Some Comment
        | Number -> Some Number
        | Keyword -> Some Keyword
        | Terminator -> Some Terminator
        | _ -> None
      in
      Option.map (fun kind -> (kind, t.start, t.stop)) kind)
    (Neotop_client.Lexer.lex source).tokens

let theirs source =
  let lexbuf = Lexing.from_string source in
  Lexer.init ();
  let rec go acc =
    let token = Lexer.token_with_comments lexbuf in
    let at kind = (kind, lexbuf.lex_start_p.pos_cnum, lexbuf.lex_curr_p.pos_cnum) :: acc in
    match token with
    | Parser.EOF -> List.rev acc
    | STRING _ -> go (at String)
    | CHAR _ -> go (at Char)
    | COMMENT (_, loc) -> go ((Comment, loc.loc_start.pos_cnum, loc.loc_end.pos_cnum) :: acc)
    | DOCSTRING doc ->
        let loc = Docstrings.docstring_loc doc in
        go ((Comment, loc.loc_start.pos_cnum, loc.loc_end.pos_cnum) :: acc)
    | INT _ | FLOAT _ -> go (at Number)
    | SEMISEMI -> go (at Terminator)
    | EOL -> go acc
    | token ->
        (* A keyword is a token that reads as a word. *)
        let text = Lexing.lexeme lexbuf in
        go (if text <> "" && text.[0] >= 'a' && text.[0] <= 'z'
               && (match token with LIDENT _ -> false | _ -> true)
            then at Keyword else acc)
  in
  go []

let () =
  let dir = Config.standard_library in
  let files =
    Sys.readdir dir |> Array.to_list
    |> List.filter (fun f -> Filename.check_suffix f ".ml" || Filename.check_suffix f ".mli")
    |> List.sort compare
  in
  check "the standard library's sources are there" (List.length files > 50);
  List.iter
    (fun file ->
      let source = In_channel.with_open_bin (Filename.concat dir file) In_channel.input_all in
      match theirs source with
      | exception _ -> ()
      | theirs ->
          let rec compare = function
            | a :: ours, b :: theirs when a = b -> compare (ours, theirs)
            | [], [] -> ()
            | ours, theirs ->
                let show = function
                  | (kind, start, stop) :: _ ->
                      Printf.sprintf "a %s at %d, %S" (name kind) start
                        (String.sub source start (min 40 (stop - start)))
                  | [] -> "nothing"
                in
                check (Printf.sprintf "%s: we see %s where the compiler sees %s" file (show ours) (show theirs)) false
          in
          compare (ours source, theirs))
    files;
  finish ()
