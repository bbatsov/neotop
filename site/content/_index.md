---
tagline: A modern toplevel for OCaml
intro: >-
  neotop is the standard OCaml toplevel with the tools around it brought up
  to date: a line editor that knows OCaml, with completion, types and docs
  at the prompt, a command line that scripts and coding agents use as
  easily as people do, and an nREPL server inside for editors to talk to.
  It's inspired by [nREPL](https://nrepl.org), [CIDER](https://cider.mx)
  and [neorepl](https://nrepl.github.io/neorepl/) from the Clojure
  community.
installLabel: >-
  Install it with [opam](https://opam.ocaml.org), on OCaml 5.4
install: opam pin add neotop https://github.com/bbatsov/neotop.git
hero:
  cast: overview
  poster: end
  caption: >-
    Code gets highlighted as you type it. Enter starts a new line until the
    phrase has its `;;`, TAB completes with the types next to the
    candidates, the type of the function you're applying shows up under the
    input, and values print the way the toplevel has always printed them.

steps:
  - >-
    Get OCaml 5.4 with [opam](https://opam.ocaml.org), then install neotop
    with the command at the top of this page.
  - >-
    Run `neotop`. It's `ocaml` as you know it, phrases ending with `;;` and
    all, with an editor to type them in. In a dune project, `neotop --dune`
    loads the project's libraries first.
  - >-
    Want an editor, a script or a coding agent on the same toplevel?
    `neotop server` starts one that stays up, `neotop eval` and friends
    talk to it, and `neotop -p PORT` opens a REPL on it.
stepsNote: >-
  In the REPL `#help;;` lists the directives. In the shell `neotop --help`
  lists the commands.
outro: Keep hacking!
---
