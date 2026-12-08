(* The terminal as the line editor sees it, and the real one. *)

type t = {
  input : float option -> char option;
  ready : float -> bool;
      (* whether there's input within so many seconds, or for a negative
         number, before something interrupts the wait, as a resize does *)
  output : string -> unit;
  size : unit -> int * int;
  resized : unit -> bool;  (* whether the size changed since the last time this was asked *)
}

(* SIGWINCH, which Sys has no name for. It's 28 on Linux and on macOS. *)
let sigwinch = 28

external size_of : Unix.file_descr -> int * int = "neotop_terminal_size"

let rec retry f = try f () with Unix.Unix_error (Unix.EINTR, _, _) -> retry f

let write s = Neotop_nrepl.Transport.write_all Unix.stdout s

let stdio () =
  let buffer = Bytes.create 1024 in
  let pos = ref 0 and len = ref 0 in
  let wait timeout =
    match retry (fun () -> Unix.select [ Unix.stdin ] [] [] timeout) with
    | [], _, _ -> false
    | _ -> true
  in
  let resized = ref false in
  Sys.set_signal sigwinch (Sys.Signal_handle (fun _ -> resized := true));
  (* A signal ends this wait, so a resize gets seen while nothing's typed. *)
  let ready timeout =
    !pos < !len
    || match Unix.select [ Unix.stdin ] [] [] timeout with
       | [], _, _ -> false
       | _ -> true
       | exception Unix.Unix_error (Unix.EINTR, _, _) -> false
  in
  let input timeout =
    if !pos >= !len && Option.fold ~none:true ~some:wait timeout then (
      len := retry (fun () -> Unix.read Unix.stdin buffer 0 (Bytes.length buffer));
      pos := 0);
    if !pos < !len then (
      incr pos;
      Some (Bytes.get buffer (!pos - 1)))
    else None
  in
  let size () = match size_of Unix.stdout with _, 0 -> (24, 80) | size -> size in
  let resized () =
    let was = !resized in
    resized := false;
    was
  in
  { input; ready; output = write; size; resized }

(* The terminal's settings from before raw mode, while it's on. *)
let saved = ref None

let restore () =
  Option.iter
    (fun attrs ->
      write "\027[?2004l";
      (* A resize's signal can end the wait for the output to drain. *)
      retry (fun () -> Unix.tcsetattr Unix.stdin Unix.TCSADRAIN attrs))
    !saved;
  saved := None

let () = at_exit restore

(* Runs [f] with the terminal handing over every key as it's typed,
   Ctrl-C included, and a paste marked as one. Puts it back as it was
   however [f] ends. *)
let with_raw f =
  let attrs = Unix.tcgetattr Unix.stdin in
  saved := Some attrs;
  retry (fun () ->
      Unix.tcsetattr Unix.stdin Unix.TCSADRAIN
        { attrs with c_icanon = false; c_echo = false; c_isig = false; c_ixon = false;
                     c_icrnl = false; c_vmin = 1; c_vtime = 0 });
  write "\027[?2004h";
  Fun.protect ~finally:restore f
