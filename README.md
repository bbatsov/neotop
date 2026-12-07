# neotop

A modern toplevel for OCaml 5. It's the standard toplevel underneath, with
an [nREPL](https://nrepl.org) server around it, a command line that scripts
and coding agents can drive, and a proper line editor in the spirit of
[neorepl](https://github.com/nrepl/neorepl).

It's at the very beginning. [PLAN.md](PLAN.md) has the design and what's
done so far.

## Trying it

It needs OCaml 5.4, dune and findlib.

```shell
dune build @install
export PATH="$PWD/_build/install/default/bin:$PATH"
```

`neotop` is the REPL. It's `ocaml` as you know it, phrases ending with
`;;` and all, with an editor to type them in:

```
$ neotop
neotop 0.1.0-dev, OCaml 5.4.0
Enter #help;; for help.

# List.map (fun x -> x * 2) [1; 2; 3];;
- : int list = [2; 4; 6]
```

Enter sends a phrase once it has its `;;` and starts a new line before
that. TAB completes, with the candidates and their types in a menu
(packages in `#require "..."` and files in `#use "..."` too), and the
type of the function you're applying shows up under the input. The keys
are Emacs's, as in readline: C-a, C-e, M-b, M-f, C-k, C-y, C-_ to undo, C-r
to search the history, C-j for a new line anywhere. Ctrl-C drops what
you've typed, or interrupts the evaluation that's running, and Ctrl-D
exits. `NO_COLOR` turns the colors off.

`#doc List.map;;` prints a name's signature and its doc comment. In a dune
project, `neotop --dune` builds the project's libraries and loads them, as
`dune utop` does.

With its input or output somewhere other than a terminal, the REPL reads
plain lines and prints plain text.

`neotop server` starts a toplevel that stays up and writes `.nrepl-port`.
Any nREPL client can connect to it, and so do neotop's commands:

```shell
neotop eval 'let double x = x * 2;; double 21'
neotop type 'fun f -> List.map f [1; 2; 3]'
neotop doc List.map
neotop complete List.ma
neotop load src/foo.ml
neotop eval --timeout 5 --format json 'expensive ()'
```

`neotop --help` has the rest.

## Coding agents

Agents drive the commands like anyone else: a server keeps the toplevel's
state between calls, `--format json` gives them something to parse, and
`--timeout` keeps a loop from hanging them.
[`skills/neotop/SKILL.md`](skills/neotop/SKILL.md) is a skill that teaches
them the workflow.

## Development

```shell
dune build
dune test
```

The tests start a real server and talk to it. [AGENTS.md](AGENTS.md) says
where things are.

## License

Copyright © 2026 Bozhidar Batsov and contributors.

Distributed under the MIT License. See [LICENSE](LICENSE).
