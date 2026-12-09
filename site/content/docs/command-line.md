---
title: The command line
weight: 30
description: Evaluating code, loading files and looking things up from the shell, with JSON output and an exit status.
---

Most of what the REPL does is a `neotop` command too, for scripts, editors
and coding agents. The commands talk to a server that stays up, which
`neotop server` starts (see [Servers](../servers/)), so what one command
defines the next one sees:

```shell
neotop server &
neotop eval 'let double x = x * 2'
neotop eval 'double 21'
```

{{< cast "cli" >}}

They find the server through the `.nrepl-port` file in the current
directory or one of its parents. `-p PORT` names one directly.

## Evaluating code

```shell
neotop eval 'List.map (fun x -> x * 2) [1; 2; 3]'
neotop eval 'let double x = x * 2;; double 21'
```

`eval` takes any number of phrases, and the last `;;` is optional. What
the code prints shows up as it runs, and each phrase's value on a line of
its own, as the toplevel prints it. A phrase that fails stops the rest.

`neotop eval -` reads the code from standard input, which saves fighting
the shell over quotes:

```shell
neotop eval - <<'END'
let greet name = Printf.sprintf "Hello, %s!" name;;
greet "there"
END
```

Code that reads standard input gets the command's own:

```shell
$ echo Ada | neotop eval 'print_string ("Hello, " ^ read_line ())'
Hello, Ada
```

With `neotop eval -` the code came from there, so what it reads is the end
of input. `neotop load` hands its standard input over the same way.

`--timeout SECONDS` interrupts an evaluation that takes longer, and
`neotop interrupt` stops whatever's running, for when a command that
started an evaluation got killed.

## Loading files

```shell
neotop load src/parser.ml
```

evaluates the file's phrases in the toplevel, as `#use` would. Its
definitions are at the top level after that, not in a `Parser` module. The
command sends the file's contents, so the server doesn't have to see the
same file system.

For a file that belongs to a library of a dune project, there's

```shell
neotop reload
```

which builds the project and loads its libraries again, as
[`#reload`](../repl/#dune-projects) does at the prompt. When the build
fails it prints dune's errors and exits with 1.

## Looking things up

```shell
neotop type 'fun f -> List.map f [1; 2; 3]'
neotop doc List.fold_left
neotop complete List.fold
```

`type` gives the type of an expression without evaluating it, so it's safe
for code with effects, and a type error comes back as the compiler words
it. `doc` prints a name's signature, its doc comment and the file and line
it's defined on. `complete` lists what a prefix completes to, with each
candidate's kind and type.

## JSON

Every command takes `--format json`:

```shell
$ neotop eval --format json 'print_endline "hi"; 1 + 1'
{"status":"ok","values":["- : int = 2"],"out":"hi\n","err":""}
$ neotop type --format json List.map
{"type":"('a -> 'b) -> 'a list -> 'b list"}
```

For `eval` and `load`, `status` is `ok`, `error`, `interrupted` or
`timeout`, `values` has what the toplevel printed for each phrase, and
`out` and `err` what the code printed and what went wrong. `doc` answers
with `name`, `kind`, `sig`, `doc`, `file`, `line` and `column`, and
`complete` with a list of candidates, each with its `candidate`, `type`
and `sig`.

## Exit status

| Status | |
|---|---|
| 0 | It worked |
| 1 | The code failed or was interrupted, or a lookup found nothing |
| 2 | A mistake in the command line |
| 3 | There's no server to talk to |
| 124 | The evaluation timed out |
