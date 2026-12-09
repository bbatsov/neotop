# neotop plan (draft)

A modern toplevel for OCaml 5: the editing experience of
[neorepl](https://github.com/nrepl/neorepl), a command line that scripts and
coding agents can drive, and an nREPL server inside, so editors get more than
utop's Emacs protocol gives them. Underneath it's the standard OCaml
toplevel, and it should feel like one.

## What we're building

One toplevel process, and several ways to talk to it:

- `neotop`, the interactive REPL: a real line editor (multi-line phrases,
  highlighting, completion with types, eldoc, history), streamed output,
  Ctrl-C that interrupts.
- `neotop eval`, `neotop type`, `neotop doc` and friends: one-shot commands
  against a running toplevel, with `--format json`, named sessions, timeouts
  and output caps. This is the surface for agents. MCP comes after, as a thin
  layer over the same commands.
- `neotop server`: the toplevel without the REPL, for editors and agents to
  share. It speaks nREPL over TCP and writes `.nrepl-port`.

Non-goals for now:

- Static analysis. Jump to definition in project sources, find references,
  renaming: that's Merlin's and ocaml-lsp's job, and editors have them
  already. neotop answers from what the toplevel has loaded, which is the
  part LSP can't see.
- A native toplevel (`ocamlnat`). Bytecode is what `ocaml`, utop and
  `dune utop` all run.
- Windows, until the basics are right on Unix. The server should mostly
  work there; the line editor is the part that needs porting.
- A full-screen IDE. The REPL stays inline, like neorepl.

## Staying a toplevel

People move between `ocaml`, utop and `dune utop` without thinking, and
neotop has to fit in that line-up:

- Phrases end with `;;`, and Enter before that continues the phrase. No
  guessing at whether an expression looks finished.
- The prompt is `# `. Results print exactly as the toplevel prints them
  (`val x : int = 1`, `- : int = 3`), because the toplevel's own printer
  prints them. Errors and warnings are the compiler's, with the location
  underlined.
- Every directive works: `#use`, `#load`, `#directory`, `#show`,
  `#install_printer`, `#trace`, `#quit`, `#help`, and `#require` and
  `#list` through findlib, as in utop.
- The init file is the standard one (`.ocamlinit` in the project, then
  `$XDG_CONFIG_HOME/ocaml/init.ml`, then `~/.ocamlinit`), so an existing
  setup carries over. `-init` and `-noinit` mean what they mean for `ocaml`.
- The common `ocaml` flags (`-I`, `-open`, `-ppx`, `-w`, `-safe-string`,
  ...) pass through.
- In a dune project, `neotop --dune` loads the project's libraries the way
  `dune utop` does, through `dune ocaml top`. It's never done unasked:
  building can be slow and can fail, and `ocaml` doesn't do it.
- `#quit` ends the toplevel, a server several clients share included.
- neotop's own extras are directives too (`#doc`), not a second command
  language. utop's `#typeof` and `-require` are there.

What differs on purpose: Ctrl-C always gets you your prompt back, output
from a remote evaluation doesn't garble the line you're typing, and there's
no Lwt or React linked into your toplevel.

## Architecture

### Client and server, nREPL between them

The toplevel lives in a server process (`neotop-server`, bytecode,
compiler-libs). The REPL and the commands are a client (`neotop`, native
code) that talks nREPL to it. Plain `neotop` starts a private server, talks
to it and stops it on exit; `neotop -p PORT` attaches to one that's
running.

A private server doesn't listen anywhere. The client makes a socket pair
and starts the server with one end as its standard input
(`--client-on-stdin`); the server serves that one connection and exits
when it closes. There's no port that evaluates code for anyone on the
machine, and no banner to read off a pipe. The server's standard output
and error are the client's.

Why split, instead of one process like utop:

- The terminal belongs to the client alone. User code that prints, forks or
  dies can't leave the terminal in raw mode or draw over the line editor.
- The editor stays alive during an evaluation: Ctrl-C is an `interrupt`
  message, typed input goes to the program's stdin, output from other
  clients shows up above the prompt.
- Everything goes through the protocol, so the REPL can't grow features an
  editor or an agent can't have. That was neorepl's best decision ("the
  client is thin").
- The server's dependencies are what gets linked next to the user's code,
  and they're compiler-libs, unix, threads and findlib. utop puts Lwt,
  React, zed and lambda-term in every `dune utop`. The client can depend on
  what it likes.
- The client starts in milliseconds, which is what `neotop eval` from an
  agent needs. It doesn't link the compiler.
- Attaching to a toplevel on another machine, or inside a container, comes
  for free.

What it costs:

- The toplevel's stdin and stdout aren't a terminal. Code that checks
  `isatty` or draws with lambda-term or notty sees pipes. A pty for the
  server would fix it; not in the first version.
- A custom toplevel (project libraries linked in) is a custom server:
  `Neotop_server.Server.main ()` in a bytecode executable, which
  `NEOTOP_SERVER=./mytop.bc neotop` starts instead of the stock one. `dune ocaml top` covers the common case
  without one.
- Two executables to install and keep in step. They ship in one opam
  package, and `describe` carries the version.

The alternative we're not taking is utop's shape: line editor and toplevel
on one thread, with an optional socket. It's simpler to start and the
terminal is real, but remote evaluations and local editing fight over the
one thread, and every feature gets built twice, once for the terminal and
once for the wire.

### The server

- One evaluator thread owns `Toploop`. It's the main thread, and the only
  one with signals unblocked. A thread per connection reads requests and
  queues them for the evaluator; `interrupt` and `stdin` are handled on the
  connection's thread, since the evaluator is busy when they matter.
- Completion and lookups also go through the queue. `Env` isn't safe to
  read while a phrase is being type-checked on another thread, so a lookup
  sent during an evaluation waits for it. The client gives up on eldoc
  after a short timeout.
- File descriptors 1 and 2 are pipes for the life of the server. A pump
  thread per stream sends what arrives as `out` and `err` to the evaluation
  that's running. Before each `value` and before `done` the evaluator
  flushes the channels and drains the pipes itself, under the pump's lock,
  so output never lands after the value it came before. With no evaluation
  running, output goes to the server's real stderr.
- File descriptor 0 is a pipe too. The `stdin` op writes to it.
- Interrupt is a SIGUSR1 the server sends itself, after noting which job
  it's for: `Sys.Break` gets raised in the evaluator, the toplevel prints
  `Interrupted.`, and the eval ends with `interrupted`. A signal that
  arrives once its job is over finds another one running, or none, and is
  dropped. The handler only raises while the toplevel is parsing or
  running a phrase. Anywhere else, in the middle of writing a response
  say, it leaves a note that ends the evaluation before its next phrase.
  Tight loops that don't allocate can't be interrupted in bytecode either;
  the answer for those is killing the server.
- SIGINT is left to the terminal. In a server started by hand, Ctrl-C
  stops what's running, and the server when nothing is. A private server
  ignores it: it shares the client's terminal, so it gets every Ctrl-C the
  client gets, and the client says what it wants interrupted through the
  protocol like any other.

### The line editor

Written for neotop, on termios and ANSI escapes, behind one module. The
options were:

- lambda-term and zed, utop's stack. Mature, with vi mode. But it brings
  Lwt and React, it's in maintenance mode, its completion bar and boxes are
  utop's look, not neorepl's, and bending it to an inline menu, an eldoc
  line and output above the prompt means fighting it.
- linenoise. Single line at heart, no highlighting hook worth the name.
- notty. Good at full-screen drawing, no line editing, and slow to get
  releases.
- Our own. Under a thousand lines for: a multi-line buffer, Emacs keys (vi
  later), history with search, a completion menu, an eldoc line under the
  input, bracketed paste. We get exactly neorepl's look and no
  dependencies. The risk is terminal quirks, which is what JLine and
  lambda-term have years of.

What's there: `keys.ml` turns bytes into keys, `editor.ml` has the buffer,
the keys' meanings and the drawing, and `terminal.ml` is the only module
that touches the real terminal. The editor redraws its whole frame on every
key, in one write: the input, then the menu or the hint. That's simple and
fast enough, and diffing can come when a slow link shows the need. The
tests feed it keys and read what it drew off a small terminal emulator of
their own, as neorepl's do with pyte.

The hint under the input is the `sig` that `lookup` gives for the function
being applied, which the lexer finds by walking back over the tokens. It
asks once the typing pauses, since `lookup` waits behind a running
evaluation, and gives up after 300ms.

A small OCaml lexer in the client (not the compiler's) decides where a
phrase ends, classifies tokens for highlighting, matches delimiters and
finds the identifier at point. Same principle as neorepl: the client never
parses code, it only lexes it.

## The protocol

Standard nREPL ops, as [the spec](https://spec.nrepl.org) has them:
`describe`, `eval`, `stdin`, `interrupt`, `lookup`, `load-file`,
`completions`, `clone`, `close`, `ls-sessions`. Any nREPL client can
connect and get a working OCaml REPL.

- `eval` takes any number of phrases and the last `;;` is optional, as in
  a file given to `#use`. Each phrase gets a `value` with what the toplevel
  printed for it, short of the line break at its end, which every client
  adds itself. A failed phrase stops the rest, with the message as `err`,
  the exception's name (or `Error`) as `ex` and the status `eval-error`.
- Code that waits for standard input with nothing there to read gets a
  `need-input`, and an empty `stdin` is the end of input for it.
- `completions` knows values, constructors, labels, types, modules, module
  types, keywords, directives and, after `#require "`, findlib packages.
  Candidates carry a `type` (the kind) and, for values, their OCaml type.
- An `err` for an error the compiler places in the code comes with an
  `ocaml/location`: the `start` and `end` offsets in the code, and the
  `line` and `column` of the start. The REPL underlines that part of the
  phrase, as `ocaml` does on a terminal, when the phrase is still the last
  thing on the screen.
- `lookup` answers with the kind, the type or signature, the doc comment
  (read from the `.cmti` or `.cmt`), and the file and line.

Where the spec and the clients disagree, the clients win, as they do for
[proof](https://github.com/nrepl/proof): `describe` has its `ops` as a
dict, `lookup` counts columns from 1 and has the signature as
`arglists-str` too, and an unknown op comes back with its `op`.
`test/proof/neotop.toml` is the profile to run proof with. It fails one
check, on purpose: evaluations in two sessions don't run at the same time.

OCaml-specific ops, under an `ocaml/` prefix, the way cider-nrepl
namespaces its own:

- `completions` takes an `ocaml/directive` next to the `prefix`, for the
  string a directive takes: with `require` the candidates are findlib
  packages, and with `use`, `load`, `directory` and the like, files as the
  server sees them.
- `ocaml/type-of`: the type of an expression in the current environment,
  without evaluating it.
- `ocaml/eldoc`: what a function takes, parameter by parameter, and which
  one the next argument goes into, given the labels of the arguments that
  are there. The client still finds the function and its arguments from
  the tokens, since code that's half typed doesn't parse. `completions`
  takes an `ocaml/labels-of` for the labels of a function.
- `ocaml/show`: what `#show` prints, as data.
- `ocaml/packages`, `ocaml/require`: findlib packages, and loading one.
- `ocaml/env`: what the session has defined since it started.
- `ocaml/directives`: the directives there are, with their docs.

Structured results come later but the shape is planned: `eval` responses
carrying the phrase's outcome as data (name, type, printed value) and
errors with their location, kind and sub-messages, next to the printed
text. Editors can put squiggles under an error and agents don't have to
parse `Line 3, characters 4-9`.

What utop's Emacs mode has that we keep: completion and history. What it
lacks and this gives: streamed output, interrupt, stdin, docs and types,
several clients on one toplevel, and a documented protocol.

### Sessions

Sessions share one toplevel environment in the first version, and
`describe` says so. Giving each session its own `Toploop.toplevel_env`
looked like cheap isolation, but the bytecode toplevel keeps values by
name, not by stamp: with `x` an int in one session and a string in another,
the first session reads the string as an int. Real isolation needs a
process per session, which the client/server split makes possible later.

## Agents

- `neotop eval CODE | -f FILE | -`, with `--format json`, `--timeout`
  (which interrupts, then says so), `--max-output`.
- `neotop type EXPR`, `neotop doc NAME`, `neotop show NAME`,
  `neotop complete PREFIX`, `neotop load FILE`, `neotop require PKG`.
- `neotop server`, `neotop ports`, `neotop interrupt`.
- Exit codes as in neorepl: 0, 1 when the code failed or nothing was found,
  2 for a bad command line, 3 for no server, 124 for a timeout.
- A SKILL.md that teaches the loop: `dune build`, load what changed, try it,
  ask for types instead of guessing them.
- `neotop mcp` later, curated the same way neorepl's is.

The type-of op matters most here. An agent that can ask "what's the type
of this expression with my project loaded" stops guessing at signatures.

Prior art: [topup](https://ocaml.org/p/topup) (a persistent toplevel as an
MCP server) and ocaml-mcp-server (dune and Merlin tools, with expression
evaluation). Neither is something a person would also use as their REPL.

## Layout

```
dune-project
src/nrepl/     neotop.nrepl: bencode, the client side of a connection
src/server/    neotop.server: evaluator, output capture, ops, TCP server
src/client/    discovery, commands, later the lexer, editor and REPL
bin/           neotop (native) and neotop-server (bytecode)
test/          unit tests, and tests against a real server process
```

One opam package, `neotop`. OCaml 5.4 only for now, since that's what it's
been run on. compiler-libs moves between releases (see below), so 5.2 and
5.3 take conditional code and a CI job each.

## What we verified (OCaml 5.4.0, 2026-12-07)

- With SIGINT blocked in every other thread through `Thread.sigmask`, a
  SIGINT the process sends itself raises `Sys.Break` in the evaluating
  thread and nowhere else. `Toploop.execute_phrase` prints `Interrupted.`
  and the next phrase evaluates normally.
- `Typecore.type_expression` on a parsed expression in
  `!Toploop.toplevel_env` gives its type without running anything.
- `.cmi` files carry no doc comments (`val_attributes` is empty for
  `List.map`), but the `.cmti` does, as an `ocaml.doc` attribute on the
  signature item. Gotcha: `val_loc` says `list.mli`, while the file to read
  is `stdlib__List.cmti`, so the `.cmti` is found from the compilation
  unit's name, not from the location.
- Gotcha: the comment a file starts with is an `ocaml.text` attribute, not
  an `ocaml.doc` one, since it stands by itself. And `Stdlib.Option` is an
  alias whose own doc comment is only `@canonical Stdlib.Option`: the docs
  are at the top of `stdlib__Option.cmti`, which
  `Env.normalize_module_path` leads to.
- Gotcha: the environment doesn't keep the doc comment of a `let`. It's an
  attribute of the binding, and a value's `val_attributes` come from the
  pattern. So the evaluator keeps the bindings' attributes by name as
  phrases succeed, and `lookup` reads the comment from there.
- `dune ocaml top` (dune 3.23) builds the project's libraries in bytecode
  and prints the `#directory` and `#load` directives for them and what
  they depend on. Gotcha: that includes libraries the server links itself,
  like unix, and loading those again would give the toplevel a second copy
  of them, so their `#load` lines get dropped.
- Loading a rebuilt `.cma` over the old one works for a change that keeps
  the interface (OCaml 5.4). With another interface `#load` fails with
  "The files ... disagree over interface", until `Env.reset_cache ()` has
  made the toplevel forget the `.cmi` it read. That's all `#reload` does
  before it runs what `dune ocaml top` prints again. Gotcha: what the
  toplevel already made keeps the old code, and values of a type that
  changed keep their old shape under the new type, which isn't sound.
  Nothing checks for that.
- Gotcha: swapping `Toploop.toplevel_env` between evaluations isolates the
  typing environment but not the values. See Sessions.
- Gotcha: `Location` puts a blank line before every message after the
  first, until `Location.reset ()` says a new phrase has started, as the
  toplevel's loop does. Without it every value after the first error
  starts with a newline.
- Gotcha: `#quit` raises `Compenv.Exit_with_status` and leaves the exit to
  the toplevel's loop, so the evaluator has to exit on it.
- Gotcha: a signal's handler only runs once some thread gets back to OCaml
  code, and a thread waiting on a condition variable doesn't. The evaluator
  waits for work in a `read` on a pipe, which a signal does interrupt, so
  Ctrl-C and SIGTERM get through to an idle server.
- Gotcha: `Unix` has termios but no way to ask for the window's size, so
  the client has a C stub for the `TIOCGWINSZ` ioctl, its only one.
- Gotcha: a row that fills the terminal's width leaves the cursor on it
  until the next character comes. The editor breaks rows itself and puts
  the cursor on a row of its own after a full one, so its idea of where
  things are matches the terminal's. Checked through a pty against an
  emulator of our own, not yet by eye in the usual terminals.
- Gotcha: terminals send the line breaks of a paste as carriage returns,
  bracketed or not. Without bracketed paste every pasted line would be an
  Enter.
- Gotcha: the editor writes to the terminal's file descriptor, so what's
  still in `stdout`'s buffer shows up after the prompt unless it's flushed
  first. The banner did.
- Raw mode turns the terminal's signals off, so Ctrl-C at the prompt is a
  key. During an evaluation the terminal is back to normal: Ctrl-C is a
  SIGINT, which the client turns into an `interrupt`, and what's typed
  gets echoed and sent to the program a line at a time.
- Gotcha: a SIGINT handler that raises can fire in the middle of reading
  a response or writing one, and half a bencode message on either side
  ends the conversation. So the client's handler only sets a flag, which
  the loop waiting for responses looks at every 50ms, and the server's
  only raises inside the toplevel. The polling could become a `select` on
  the socket, standard input and a pipe the handler writes to.
- Gotcha: a connection's thread can close its socket while an evaluation
  for it is still running, and the next connection may get the same file
  descriptor, and with it the answers. A transport remembers that it was
  closed and stops writing.
- Nothing tells a process that one of its threads is waiting in a `read`
  of a pipe. But an input function holds the lock of its channel while it
  waits, and `input stdin buf 0 0` from another thread takes that lock and
  reads nothing. So one thread keeps doing that, and when it's been stuck
  for 50ms with nothing in the pipe, code is waiting for input. Gotcha:
  the reader can take the lock again for its next read before the thread
  that's stuck gets it, so "stuck" says nothing about a second wait. New
  input from the client is what starts one. `Unix.read Unix.stdin` goes
  past the channel and isn't seen.
- Closing the end of the pipe the server writes to is the end of input.
  The channel doesn't remember it: with a new pipe on file descriptor 0,
  the next evaluation reads again.
- Between 5.3 and 5.4 `constructor_description` and `label_description`
  moved from `Types` to `Data_types`, and 5.3 made `Parsetree.constant` a
  record (`pconst_desc`). Both are in the way of supporting older
  compilers.

## Milestones

0.1, the basics. There already:

- The server: the standard ops and `ocaml/type-of`, output capture,
  interrupt, stdin, the port file, the init file, findlib.
- `neotop eval`, `load`, `type`, `doc`, `complete`, `interrupt` and
  `server`, with `--format json` and `--timeout`.
- The REPL: the line editor on a terminal, plain lines elsewhere. Phrases
  of several lines, Emacs's keys, undo, highlighting with the matching
  delimiter, history kept in `$XDG_STATE_HOME/neotop/history` with C-r to
  search it, a completion menu with types, the type of the function being
  applied under the input, bracketed paste, and standard input for the
  program while it runs.
- The client's lexer, which says where a phrase ends, in plain mode too,
  checked against the compiler's over the standard library's sources.
- Indentation from the tokens: a stack of what's open (a let, a match, a
  bracket) says where a line starts. It doesn't parse, so it can't tell
  where an expression ends: a line after `let x = 1` starts further in,
  and moves back when a `let` gets typed on it. ocp-indent would do better
  and would be the client's first dependency.
- `skills/neotop/SKILL.md`, the workflow for coding agents, and CI on
  Linux and macOS.
- `--dune`, for the REPL and the server: the libraries of the dune project
  in the current directory, built and loaded, as `dune utop` does.
- `#reload` and `neotop reload`: the dune project's libraries again, after
  a change.
- vi keys, with `keys = vi` in the settings: insert and command mode, the
  common motions and operators.
- Settings in `~/.config/neotop/config`: a theme, and looks of one's own.
  The client reads it, and only for the line editor.
- `#doc`, and doc comments from `.cmti` files, from `.cmt` files for units
  without an interface, and from the phrase for what the toplevel defined.

Still to do:

- For the editor: C-x C-e; output from other clients above the prompt;
  counts for the vi keys.
- `neotop ports`, `--max-output`.
- The rest of the `ocaml/` ops.

0.2: structured errors and outcomes on the wire, named sessions for the
CLI, an Emacs client (`neocaml-neotop`, in neocaml),
attaching to a server on another host.

Later: MCP, a pty for the server, a process per session, an
inspector for values.

## Open questions

- Whether there should be a way for an editor to join the REPL you just
  started. A private server has no port, on purpose. `neotop server` and
  `neotop -p PORT` in two terminals do it today.
- Whether ocaml-nrepl and the nREPL mode in the utop fork carry on next to
  this. The server here supersedes both.
- Whether the client should clone a session. It sends none, which neotop's
  server is fine with, but other servers can't route a `stdin` or an
  `interrupt` without one, so `neotop -p` only works on a neotop server.
