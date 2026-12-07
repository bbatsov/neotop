# Completion: names with their types, packages and files.

Wait /\$ $/
Type "neotop"
Enter
Wait /# $/
Sleep 0.8

Type "String.con"
Sleep 0.3
Tab
Sleep 1.5
# Typing narrows the menu.
Type "c"
Sleep 1.2
Tab
Sleep 0.5
Type " \", \""
Sleep 1.5
Type " [\"a\"; \"b\"];;"
Enter
Wait /string =/
Sleep 1.2

# The packages findlib knows, in the string #require takes.
Type "#require \"st"
Sleep 0.3
Tab
Sleep 1.5
Type "r"
Sleep 1
Tab
Sleep 0.8
Type "\";;"
Enter
Wait /# $/
Sleep 0.8

# And files, for #use and its friends.
Type "#use \"sr"
Tab
Sleep 0.8
Tab
Sleep 2.5
Ctrl+C
Sleep 1
