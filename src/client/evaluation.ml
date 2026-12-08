(* Following an evaluation's responses. *)

open Neotop_nrepl

type status = Ok | Failed | Interrupted | Timed_out

type result = { values : string list; status : status }

let status_name = function
  | Ok -> "ok"
  | Failed -> "error"
  | Interrupted -> "interrupted"
  | Timed_out -> "timeout"

(* Sends the request, which is an eval or a load-file, and follows it to
   its end. [on_out], [on_err] and [on_value] see everything as it comes,
   and [on_error_at] the offsets in the code of an error, before its
   message goes to [on_err].
   Ctrl-C interrupts the evaluation, and so does running past the timeout.
   [tick] gets called every now and then. *)
let run ?timeout ?(tick = ignore) ?(on_error_at = fun _ _ -> ()) ~on_out ~on_err ~on_value client op fields =
  let values = ref [] and status = ref Ok in
  let on_response r =
    Option.iter on_out (Client.str "out" r);
    (match Bencode.dict_get "ocaml/location" r with
    | Some (Bencode.Dict at) -> (
        match (Bencode.dict_get "start" at, Bencode.dict_get "end" at) with
        | Some (Bencode.Int start), Some (Bencode.Int stop) -> on_error_at start stop
        | _ -> ())
    | _ -> ());
    Option.iter on_err (Client.str "err" r);
    Option.iter (fun s -> values := s :: !values; on_value s) (Client.str "value" r);
    if Client.has_status "eval-error" r then status := Failed;
    if Client.has_status "interrupted" r then status := Interrupted
  in
  (* Ctrl-C only leaves a note, which the loop below finds. An exception
     could come in the middle of reading a response and lose half of it. *)
  let break = ref false in
  let handler = Sys.signal Sys.sigint (Sys.Signal_handle (fun _ -> break := true)) in
  Fun.protect ~finally:(fun () -> Sys.set_signal Sys.sigint handler) @@ fun () ->
  let id = Client.send client op fields in
  let limit = Option.map (fun t -> Unix.gettimeofday () +. t) timeout in
  let in_time () = Option.fold ~none:true ~some:(fun l -> Unix.gettimeofday () < l) limit in
  let rec wait () =
    let pause = Unix.gettimeofday () +. 0.05 in
    let deadline = Option.fold ~none:pause ~some:(Float.min pause) limit in
    try Client.await ~deadline client id on_response with
    | Transport.Timeout when in_time () ->
        if !break then (
          break := false;
          Client.interrupt client id);
        tick ();
        wait ()
    | Transport.Timeout ->
        Client.interrupt client id;
        (* Code that can't be interrupted never answers. Don't wait for it. *)
        (try Client.await ~deadline:(Unix.gettimeofday () +. 2.) client id on_response
         with Transport.Timeout -> ());
        status := Timed_out
  in
  wait ();
  { values = List.rev !values; status = !status }
