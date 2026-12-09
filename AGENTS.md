# Working on neotop

[PLAN.md](PLAN.md) has the design, the milestones and, under "What we
verified", what the compiler's libraries actually do, with a gotcha for
every surprise. Read the part that covers a feature before changing it, and
add what you find, with the OCaml version you checked on.

## Where things are

- `src/nrepl`: bencode and the transport, shared by both sides. No compiler
  libraries here.
- `src/server`: the toplevel behind nREPL, bytecode only. `server.ml` has
  the ops, the queue and the threads, `evaluator.ml` is the only module
  that runs phrases, `capture.ml` owns file descriptors 0 to 2,
  `complete.ml` and `lookup.ml` read the toplevel's environment.
- `src/client`: the `neotop` command. `cli.ml` has the commands and their
  help, `repl.ml` the REPL, `evaluation.ml` follows an eval's responses,
  `launch.ml` starts servers. It doesn't link the compiler and shouldn't.
  - `editor.ml` is the line editor: the buffer, what the keys do and the
    drawing. `keys.ml` decodes what the terminal sends, `terminal.ml` is
    the only module that touches the real terminal, `history.ml` keeps the
    history and `theme.ml` has the styles.
  - `indent.ml` says where a line should start, from the tokens before
    it. `test/test_editor.ml` has samples that have to come back as they
    are after their indentation is taken away.
  - `lexer.ml` tells where a phrase ends and classifies tokens, for the
    editor and for plain mode. It doesn't parse, on purpose.
- `bin`: the two executables, a line each.
- `test/test_neotop.ml`: bencode, and every op against a real server.
  `test/test_editor.ml`: the lexer, the keys, the history, and the editor
  drawing on a terminal emulator of the tests' own.

- `skills/neotop/SKILL.md`: how an agent uses neotop. A command or an
  option that changes gets changed there too.
- `site`: the site, built with Hugo, with the docs in `site/content/docs`.
  The README stays short and points there, so a feature gets documented
  on the site. `site/casts` has a tape for each recording, and
  `site/casts/record-all.sh` records them into `site/static/casts` and
  makes the README's GIF in `doc/images`. Record again after changing what
  a tape shows.

## Rules the code keeps to

- Everything that touches `Toploop`, `Env` or the typer runs on the main
  thread, through the queue in `server.ml`. Only `interrupt`, `stdin` and
  the session ops answer from a connection's thread.
- `Sys.Break` only ever gets raised inside the toplevel, in
  `Evaluator.interruptibly`. The client never raises it while it talks to
  a server: its Ctrl-C is a flag.
- The server's dependencies get linked next to the user's code. They are
  compiler-libs, findlib, unix and threads, and that list doesn't grow.
- The client only knows what the protocol tells it. A feature the REPL
  needs is an op first.
- What the toplevel prints is passed on as it is. Values, errors and
  warnings should read exactly as they do in `ocaml`.
- Without a terminal there's no line editor and no escape sequences, only
  plain text or JSON.
- Every behaviour change gets a test.

## Running things

```shell
dune build
dune test
NEOTOP_SERVER=path/to/server neotop    # the REPL on another server binary
```

[proof](https://github.com/nrepl/proof) checks the server against what
nREPL's clients expect, with `neotop-server` on the `PATH`:

```shell
proof run test/proof/neotop.toml
```

Run it after changing what an op answers.

The editor's tests cover what it draws, not the real terminal. For that,
drive `neotop` through a pty: Ctrl-C at the prompt, Ctrl-C during an
evaluation, `read_line ();;`, `#quit;;`.
