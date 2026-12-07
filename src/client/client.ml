open Neotop_nrepl

type t = { transport : Transport.t; mutable last_id : int }
type response = (string * Bencode.t) list

exception Closed

let connect ?host port = { transport = Transport.connect ?host port; last_id = 0 }
let of_fd fd = { transport = Transport.of_fd fd; last_id = 0 }
let close t = Transport.close t.transport

let statuses (response : response) =
  match Bencode.dict_get "status" response with
  | Some (Bencode.List l) ->
      List.filter_map (function Bencode.Str s -> Some s | _ -> None) l
  | _ -> []

let has_status status response = List.mem status (statuses response)
let str = Bencode.dict_get_str

let send t op fields =
  t.last_id <- t.last_id + 1;
  let id = string_of_int t.last_id in
  Transport.send t.transport
    (Bencode.Dict (("op", Bencode.Str op) :: ("id", Bencode.Str id) :: fields));
  id

let rec await ?deadline t id on_response =
  match Transport.recv ?deadline t.transport with
  | None -> raise Closed
  | Some (Bencode.Dict response) when str "id" response = Some id ->
      on_response response;
      if not (has_status "done" response) then await ?deadline t id on_response
  | Some _ -> await ?deadline t id on_response

(* The last response of a request that answers with one. *)
let ask ?deadline t op fields =
  let last = ref [] in
  await ?deadline t (send t op fields) (fun r -> last := r);
  !last

let interrupt t id = ignore (send t "interrupt" [ ("interrupt-id", Bencode.Str id) ])
