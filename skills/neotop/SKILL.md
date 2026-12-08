---
name: neotop
description: Work with a running OCaml toplevel through the neotop command line client. Use it to evaluate OCaml code, load edited files, check the type of an expression without running it, and look up signatures and doc comments, in a dune project or outside one.
---

# neotop

`neotop` talks to an OCaml toplevel that stays up between calls, so what one
command defines the next one sees. It finds the toplevel through the
`.nrepl-port` file in the current directory or a parent, so run it from
inside the project. Every command takes `--format json` when you'd rather
parse the output than read it.

## Getting a server

When there's no `.nrepl-port` around, the commands say there's no server
and exit with 3. Ask the user before starting one, since they may have one
in another directory. If they say go ahead, start it in the background. It
keeps running until it's stopped:

```shell
neotop server           # a bare toplevel
neotop server --dune    # with the dune project's libraries built and loaded
```

It prints its `nrepl://` URL once it's up and writes the port file the
other commands find. After changing a library of the project, run
`neotop reload`: it builds the project and loads the libraries again. It
prints dune's errors and exits with 1 when the build fails. Values made
before a type changed don't fit the new type, so make those again.

## Evaluating

```shell
neotop eval 'List.map (fun x -> x * 2) [1; 2; 3]'
neotop eval 'let double x = x * 2;; double 21'
```

Phrases end with `;;`, and the last one may go without. What the code
prints shows up as it runs, and each phrase's value on a line of its own,
as the toplevel prints it: `- : int = 42`. Pass code with quotes in it on
standard input, instead of fighting the shell:

```shell
neotop eval - <<'END'
let greet name = Printf.sprintf "Hello, %s!" name;;
greet "there"
END
```

`--timeout 30` interrupts an evaluation that runs longer than 30 seconds,
worth passing when you're not sure the code ends. `neotop interrupt` stops
an evaluation left running by a call that got killed.

Findlib packages load with `#require`, as in any toplevel:

```shell
neotop eval '#require "str";; Str.split (Str.regexp ",") "a,b"'
```

## After editing a file

```shell
neotop load src/parser.ml
```

evaluates the file's phrases in the toplevel, as `#use` would. Its
definitions are at the top level after that, not in a `Parser` module. For
a file that's part of a dune library, use `neotop reload` instead.

## Looking things up

```shell
neotop type 'fun f -> List.map f [1; 2; 3]'
neotop doc List.fold_left
neotop complete List.fold
```

`type` gives the type of an expression without evaluating it, so it's safe
for code with effects, and a type error comes back the way the compiler
words it. `doc` prints a name's signature, its doc comment and where it's
defined, for values, constructors, types, modules and module types.
`complete` lists what a prefix completes to, with types.

## Exit status

0 is success, 1 means the code failed, was interrupted or a lookup found
nothing, 2 is a mistake in the command line, 3 means there's no server to
talk to and 124 a timeout.

## What not to do

Don't run `neotop` without a command: that's the interactive REPL, which
needs a person at a terminal. Don't `#quit` or call `exit` in a server the
user shares: it ends the server for everyone.
