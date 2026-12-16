---
title: Servers
weight: 40
description: A toplevel that stays up, a REPL on it, and the nREPL ops it answers to.
---

`neotop` by itself starts a toplevel that's private to the REPL. `neotop
server` starts one that stays up, for the commands, a REPL or two, an
editor and a coding agent to share:

```shell
$ neotop server
nREPL server started on port 54455 on host 127.0.0.1 - nrepl://127.0.0.1:54455
```

It listens on `127.0.0.1` only, on a port the system picks unless
`-p PORT` names one, and writes the port to `.nrepl-port` in the current
directory, where nREPL clients look for it. The file goes away when the
server stops. Ctrl-C stops the evaluation that's running, and stops the
server when nothing is.

The server takes [the REPL's options](../repl/#options): `--dune` loads
the dune project's libraries, `-require` a findlib package, and `ocaml`'s
own mean what they mean for `ocaml`.

Everyone on a server shares one toplevel, so a definition one client makes
the others see. That includes `#quit;;`, which ends the server for
everyone, as it ends any toplevel.

A server evaluates whatever it's sent, and it trusts anyone who can reach
its port, so anyone with a shell on the machine can run code as you. That's
why the REPL's own toplevel has no port at all.

## A REPL on a server

`neotop -p PORT` opens a REPL on a server that's running, with the port
from the server's banner or from `.nrepl-port`:

```shell
neotop -p "$(cat .nrepl-port)"
```

Ending that REPL leaves the server up.

## The protocol

The server speaks [nREPL](https://nrepl.org): bencode over a socket, a
request with an `op` and an `id`, and responses that carry the `id` back
until one has `done` in its `status`. It has the standard ops, as [the
spec](https://spec.nrepl.org) describes them, so a client written for
another language gets a working OCaml REPL:

| Op | |
|---|---|
| `describe` | The ops, as a dict with a key for each, and the versions of neotop and OCaml |
| `eval` | Evaluates the phrases in `code`. Each phrase gets a `value` with what the toplevel printed for it, without the line break at its end. Output comes as `out` and `err` as it's printed, and a phrase that fails stops the rest with the status `eval-error`. Its `err` comes with an `ex`: the name of the exception, or `Error` for code the compiler turned down. Code that waits for standard input with nothing to read gets a `need-input` status. An error the compiler places in the code comes with an `ocaml/location`: the `start` and `end` offsets in `code`, and the `line` and `column` of its start |
| `load-file` | The same, for the contents of a file in `file`, with `file-path` as the name errors use |
| `interrupt` | Stops the evaluation that's running, or the one `interrupt-id` names. The status is `session-idle` when nothing runs, and `interrupt-id-mismatch` when something else does |
| `stdin` | Gives the running code input. An empty `stdin` is the end of input |
| `completions` | What `prefix` completes to: each candidate with its `type` (the kind) and, when it has one, its OCaml type as `sig`. With `ocaml/directive`, the prefix is part of the string that directive takes, and with `ocaml/labels-of`, a label of the function it names |
| `lookup` | For `sym`: its `kind`, its signature as `sig` (and as `arglists-str`, where clients made for other servers look), its `doc`, and the `file`, `line` and `column` it's defined on, both counting from 1 |
| `clone`, `close`, `ls-sessions` | Sessions, which share one toplevel environment for now. `describe` says so |
| `ocaml/eldoc` | What the function `sym` takes: `params`, each with its `type` and, when it has them, its `label` and `optional`, and the `return` type. With `given`, the labels of the arguments that are there already (an empty string for one without), and `label` for the one being typed, `active` is the index of the parameter the next argument goes into |
| `ocaml/type-of` | The type of the expression in `code`, without evaluating it |

Ops of neotop's own go under an `ocaml/` prefix, the way cider-nrepl
namespaces its own. More of them are planned, and
[PLAN.md](https://github.com/bbatsov/neotop/blob/main/PLAN.md) has the
list.

## Other clients

Any nREPL client can connect to a server, and the ones that don't assume
Clojure give you a working OCaml REPL:

- [neat](https://github.com/nrepl/neat) for Emacs: the REPL, evaluating
  from a source buffer, the prompt for standard input and interrupting.
  It needs two settings for OCaml. Its REPL decides where the input ends
  with a syntax table, Emacs Lisp's by default, which takes everything
  after a `;` for a comment. And completion, docs and jumping to a
  definition take the symbol at point, which is `map` and not `List.map`
  unless you tell it otherwise:

  ```elisp
  (setq neat-repl-input-syntax-table neocaml-base-mode-syntax-table)
  (setq neat-symbol-bounds-function #'neat-qualified-symbol-bounds)
  ```

- [mezcaml](https://github.com/nrepl/mezcaml), in a terminal: `-e`,
  `--load` and its REPL, with completion, the `stdin>` prompt and Ctrl-C.
  Its REPL reads up to the closing `;;`, as `ocaml` does.
- [neocaml](https://github.com/bbatsov/neocaml) for Emacs has an
  integration of its own, `neocaml-neotop`, which knows the `ocaml/` ops.

CIDER, Calva and the other Clojure clients can connect, but they send
Clojure code as they start, so they're no use here.

[proof](https://github.com/nrepl/proof), nREPL's compatibility suite,
checks a server against what those clients expect of one. It comes with a
profile for neotop, which is in the
[compatibility matrix](https://nrepl.github.io/proof/) too:

```shell
$ proof run neotop
```

The check it fails is the one that wants two sessions to evaluate at the
same time. There's one toplevel, so one evaluation runs at a time and the
others wait for it.
