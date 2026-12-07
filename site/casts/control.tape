# Ctrl-C, standard input, errors and the history.

Wait /\$ $/
Type "neotop"
Enter
Wait /# $/
Sleep 0.8

Type "let rec forever () = forever () in forever ();;"
Enter
Sleep 2
Ctrl+C
Wait /Interrupted/
Sleep 1.5

# What you type while code runs goes to its standard input.
Type "let name = read_line ();;"
Enter
Sleep 1
Type "Xavier"
Sleep 0.5
Enter
Wait /val name/
Sleep 1.5

Type "\"Hello, \" ^ name + 1;;"
Enter
Wait /Error/
Sleep 2.5

# C-r searches the history.
Ctrl+R
Sleep 0.5
Type "read"
Sleep 2
Ctrl+G
Sleep 1
