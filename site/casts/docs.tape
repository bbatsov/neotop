# Docs without leaving the prompt.

Wait /\$ $/
Type "neotop"
Enter
Wait /# $/
Sleep 0.8

Type "#doc List.fold_left;;"
Enter
Wait /fold_left f init/
Sleep 2.5

Type "#doc Option;;"
Enter
Wait /^# $/
Sleep 2.5

# What you define at the prompt has docs too.
Type "(** [double x] is twice [x]. *)"
Enter
Type "let double x = x * 2;;"
Enter
Wait /val double/
Sleep 0.8
Type "#doc double;;"
Enter
Wait /twice/
Sleep 3
