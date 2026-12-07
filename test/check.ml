let failures = ref 0

let check name ok =
  if not ok then (
    incr failures;
    Printf.printf "FAILED: %s\n%!" name)

let check_string name ~expected actual =
  if expected <> actual then (
    incr failures;
    Printf.printf "FAILED: %s\n  expected %S\n  got      %S\n%!" name expected actual)

let contains ~sub s =
  let n = String.length sub in
  let rec go i = i + n <= String.length s && (String.sub s i n = sub || go (i + 1)) in
  go 0

let finish () =
  if !failures > 0 then (
    Printf.printf "%d failed\n" !failures;
    exit 1)
