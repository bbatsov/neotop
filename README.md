# neotop

[![CI](https://github.com/bbatsov/neotop/actions/workflows/ci.yml/badge.svg)](https://github.com/bbatsov/neotop/actions/workflows/ci.yml)

A modern toplevel for OCaml 5. It's the standard toplevel under the hood, with
a line editor that knows OCaml, a command line that works just as well for
scripts and coding agents as it does for people, and an
[nREPL](https://nrepl.org) server inside for editors to talk to.

![The neotop REPL: a definition of several lines, completion, the type of the function being applied and values](doc/images/overview.gif)

neotop was inspired by my work on [nREPL](https://nrepl.org),
[CIDER](https://cider.mx) and [neorepl](https://github.com/nrepl/neorepl)
in the Clojure community. I love OCaml, and I wanted to do something fun
(and hopefully useful) for the OCaml hackers out there as well.

It's young: there's no release yet, and it only works with OCaml 5.4 on
Linux and macOS. The basics are there though: the REPL, the server and the
command line. [PLAN.md](PLAN.md) has the details on where this is going.

## Installation

There's no release in the opam repository yet, so opam installs it from
git:

```shell
opam pin add neotop https://github.com/bbatsov/neotop.git
```

The [installation docs](https://bbatsov.github.io/neotop/docs/installation/)
cover building it from a checkout.

## Usage

Run `neotop`. It's `ocaml` as you know it, phrases ending with `;;` and
all, with an editor to type them in:

```
$ neotop
neotop 0.1.0-dev, OCaml 5.4.0
Enter #help;; for help.

# List.map (fun x -> x * 2) [1; 2; 3];;
- : int list = [2; 4; 6]
```

Enter sends a phrase once it has its `;;` and starts a new line before
that. TAB completes, with the candidates' types next to them, the type of
the function you're applying shows up under the input, Ctrl-C interrupts
an evaluation and Ctrl-D exits. `#doc List.map;;` prints a name's
signature and its doc comment. In a dune project, `neotop --dune` builds
the project's libraries and loads them, as `dune utop` does.

`neotop server` starts a toplevel that stays up, and most of what the REPL
does is a `neotop` command too, for scripts, editors and coding agents.
`neotop --help` lists them:

```shell
neotop eval 'let double x = x * 2;; double 21'
neotop type 'fun f -> List.map f [1; 2; 3]'
neotop doc List.map
neotop load src/foo.ml
```

## Documentation

The docs live on [neotop's site](https://bbatsov.github.io/neotop/), next
to recordings of it in action:

- [The REPL](https://bbatsov.github.io/neotop/docs/repl/): the keys,
  completion, docs, what Ctrl-C does, dune projects and the history
- [The command line](https://bbatsov.github.io/neotop/docs/command-line/):
  evaluating code, loading files and looking things up, with JSON output
  and an exit status
- [Servers](https://bbatsov.github.io/neotop/docs/servers/): a toplevel
  that stays up, a REPL on it, and the nREPL ops it answers to
- [Coding agents](https://bbatsov.github.io/neotop/docs/agents/): the
  skill, and how to set it up
- [Coming from ocaml and
  utop](https://bbatsov.github.io/neotop/docs/toplevels/): what's the same,
  what's different and what isn't there yet

## Coding agents

Agents can drive the commands like anyone else: a server keeps the
toplevel's state between calls, every command takes `--format json`, and
`--timeout` keeps a loop from hanging them.
[`skills/neotop/SKILL.md`](skills/neotop/SKILL.md) is a skill that teaches
them the workflow.

## Development

```shell
dune build
dune test
```

The tests start a real server and talk to it. [AGENTS.md](AGENTS.md) covers
where things are in the source and the rules the code keeps to. It's
useful for people as well.

The site is in `site`, built with [Hugo](https://gohugo.io), and
`site/casts/record-all.sh` records the screencasts from the tapes next to
it.

## License

Copyright © 2026 Bozhidar Batsov and contributors.

Distributed under the MIT License. See [LICENSE](LICENSE).
