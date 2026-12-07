# A dune project's libraries, built and loaded.

Wait /\$ $/
Type "neotop --dune"
Enter
Wait /# $/
Sleep 0.8

Type "Coffee.orders;;"
Enter
Wait /Coffee\.order list/
Sleep 2

Type "Coffee."
Tab
Sleep 2
Type "re"
Sleep 0.8
Tab
Sleep 0.6
Type " (List.hd Coffee.orders);;"
Sleep 1
Enter
Wait /string =/
Sleep 1.5

Type "#doc Coffee.total;;"
Enter
Wait /cost together/
Sleep 1.5

Type "List.map Coffee.total Coffee.orders;;"
Enter
Wait /float list/
Sleep 3
