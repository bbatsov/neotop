---
title: Coming from ocaml and utop
weight: 60
description: What's the same as in the toplevels you know, what's different, and what isn't there yet.
---

People move between `ocaml`, utop and `dune utop` without thinking about
it, and neotop is meant to fit in that line-up. Under the hood it's
`compiler-libs.toplevel`, the library the other two are built on: the same
parser, type checker and printer.

## What's the same

- Phrases end with `;;`, and Enter before that continues the phrase.
- The prompt is `# `.
- Values, errors and warnings print exactly as `ocaml` prints them, since
  the toplevel's own printer prints them.
- The directives are all there: `#use`, `#load`, `#directory`, `#show`,
  `#install_printer`, `#trace`, `#quit`, `#help` and the rest, with
  `#require` and `#list` through findlib, as in utop.
- The init file is the standard one: `.ocamlinit` in the current
  directory, then `$XDG_CONFIG_HOME/ocaml/init.ml`, then `~/.ocamlinit`.
  `-init` and `-noinit` mean what they mean for `ocaml`.
- `neotop --dune` is to `neotop` what `dune utop` is to `utop`.

## What's different

- The toplevel runs in a process of its own, with the REPL as its client.
  You won't notice until you want a second client: `neotop server` shares
  one toplevel between a REPL, the shell and an editor.
- Ctrl-C always gets you your prompt back, and the session survives it.
- `#doc` prints doc comments.
- The REPL only needs what ships with OCaml, and the server only the
  compiler's libraries and findlib. utop links lambda-term, zed, lwt and
  react next to your code. neotop's server links nothing of the kind, so
  no library of its own can clash with a version your project uses.
- There's a command line: `neotop eval`, `type`, `doc`, `complete` and
  `load`.

## What isn't there yet

- Most of `ocaml`'s flags. `-I`, `-init` and `-noinit` work, and `-open`,
  `-ppx`, `-w` and the others don't yet.
- utop's `#typeof`, and its `UTop` module for settings and key bindings.
  An init file that uses those needs them taken out.
- vi keys, settings and color themes.
- Windows.
- OCaml versions other than 5.4.
