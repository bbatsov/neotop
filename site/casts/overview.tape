# The hero: the line editor, completion, the hint line and a value or two.

Wait /\$ $/
Type "neotop"
Enter
Wait /# $/
Sleep 0.8

# Enter before the ;; starts a new line.
Type "let rec fib n ="
Enter
Type "  if n < 2 then n"
Enter
Type "else fib (n - 1) + fib (n - 2);;"
Sleep 1.2
Enter
Wait /val fib/
Sleep 1.2

# TAB completes, with types, and the type of the function being applied
# shows under the input.
Type "List.ma"
Sleep 0.4
Tab
Sleep 1.2
Tab
Sleep 0.8
Type " fib"
Sleep 1.5
Type " [1; 2; 3; 4; 5; 6; 7; 8; 9; 10];;"
Sleep 0.6
Enter
Wait /int list/
Sleep 1.5

Type "type shape = Circle of float | Rect of float * float;;"
Enter
Wait /type shape/
Sleep 0.6
Type "let area = function"
Enter
Type "  | Circle r -> Float.pi *. r *. r"
Enter
Type "| Rect (w, h) -> w *. h;;"
Enter
Wait /val area/
Sleep 0.6
Type "List.map area [Circle 1.; Rect (2., 3.)];;"
Enter
Wait /float list/
Sleep 3
