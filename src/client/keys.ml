(* What the terminal sends, turned into keys. *)

type t =
  | Char of string  (* a character, in UTF-8 *)
  | Ctrl of char
  | Meta of char
  | Meta_enter
  | Meta_backspace
  | Enter
  | Tab
  | Backtab
  | Backspace
  | Delete
  | Up
  | Down
  | Left
  | Right
  | Home
  | End
  | Word_left
  | Word_right
  | Paste of string
  | Escape
  | Eof
  | Unknown

(* An escape sequence comes in one piece, so a lone ESC is one that
   nothing follows for this long. *)
let escape_timeout = Some 0.05

let csi params final =
  let modified = String.contains params ';' in
  match (final, params) with
  | 'A', _ -> Up
  | 'B', _ -> Down
  | 'C', _ -> if modified then Word_right else Right
  | 'D', _ -> if modified then Word_left else Left
  | 'H', _ | '~', ("1" | "7") -> Home
  | 'F', _ | '~', ("4" | "8") -> End
  | 'Z', _ -> Backtab
  | '~', "3" -> Delete
  | _ -> Unknown

(* Bracketed paste: everything up to the sequence that closes it. *)
let paste input =
  let closing = "\027[201~" in
  let text = Buffer.create 256 in
  let rec read () =
    let length = Buffer.length text - String.length closing in
    if length >= 0 && Buffer.sub text length (String.length closing) = closing then
      Buffer.sub text 0 length
    else
      match input (Some 1.) with
      | Some c -> Buffer.add_char text c; read ()
      | None -> Buffer.contents text
  in
  Paste (read ())

let escape input =
  match input escape_timeout with
  | None | Some '\027' -> Escape
  | Some ('[' | 'O') ->
      let params = Buffer.create 8 in
      let rec read () =
        match input escape_timeout with
        | Some c when c >= '0' && c <= '?' -> Buffer.add_char params c; read ()
        | Some c -> if Buffer.contents params = "200" && c = '~' then paste input
                    else csi (Buffer.contents params) c
        | None -> Unknown
      in
      read ()
  | Some '\r' -> Meta_enter
  | Some ('\127' | '\b') -> Meta_backspace
  | Some c -> Meta c

(* [input] gives the next byte, or nothing when there's none within the
   timeout it's given. With no timeout, nothing means the terminal is gone. *)
let decode input =
  match input None with
  | None -> Eof
  | Some '\r' -> Enter
  | Some '\t' -> Tab
  | Some ('\127' | '\b') -> Backspace
  | Some '\027' -> escape input
  | Some c when c < ' ' -> Ctrl (Char.lowercase_ascii (Char.chr (Char.code c lor 0x40)))
  | Some c ->
      let bytes = Buffer.create 4 in
      Buffer.add_char bytes c;
      for _ = 2 to Uchar.utf_8_decode_length_of_byte c do
        Option.iter (Buffer.add_char bytes) (input escape_timeout)
      done;
      Char (Buffer.contents bytes)
