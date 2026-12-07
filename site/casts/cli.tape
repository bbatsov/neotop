# A server that stays up, from the shell, for scripts and coding agents.

Wait /\$ $/
Type "neotop eval 'let double x = x * 2;; double 21'"
Enter
Wait /\$ $/
Sleep 1.2
Type "neotop type 'List.map Coffee.total'"
Enter
Wait /\$ $/
Sleep 1.2
Type "neotop doc Coffee.find"
Enter
Wait /\$ $/
Sleep 1.5
Type "neotop eval --format json 'Coffee.find 2'"
Enter
Wait /\$ $/
Sleep 2
Type "neotop complete Coffee.t"
Enter
Wait /\$ $/
Sleep 1.5
Type "neotop eval 'double \"21\"'"
Enter
Wait /\$ $/
Sleep 1.5
Type "echo $?"
Enter
Wait /\$ $/
Sleep 3
