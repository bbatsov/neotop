# Changelog

## main (unreleased)

- The toplevel behind an nREPL server, `neotop-server`: `eval`, `load-file`,
  `interrupt`, `stdin`, `completions`, `lookup`, the session ops and
  `ocaml/type-of`.
- The `neotop` command: `eval`, `load`, `type`, `doc`, `complete`,
  `interrupt` and `server`, with `--format json` and `--timeout`.
- The REPL, with a line editor on a terminal: phrases of several lines,
  highlighting, history, completion with types and the type of the
  function being applied under the input.
- `--dune` loads the libraries of the dune project in the current
  directory.
- `#doc` prints the signature and the doc comment of a name.
- TAB in the string a directive takes completes to findlib packages for
  `#require`, and to files for `#use`, `#load`, `#directory` and the like.
- The REPL indents new lines by what the code before them opens, moves a
  line back when a word like `in`, `end` or `|` starts it, and M-q indents
  the whole phrase again.
- An error's `err` response carries an `ocaml/location`, and the REPL
  underlines the part of the phrase the error is in.
- The REPL draws the input again when the window changes size, and only
  writes the rows that changed on a key.
- A line after one that was indented by hand starts under it.
- The line under the input shows what the function being applied takes,
  with the parameter for the argument at the cursor in bold, through a new
  `ocaml/eldoc` op.
- TAB after a `~` or a `?` completes the labels of the function being
  applied.
- The common `ocaml` flags: `-open`, `-ppx`, `-w`, `-warn-error`,
  `-rectypes`, `-principal`, `-strict-sequence`, `-strict-formats`,
  `-short-paths`, `-nolabels`, `-no-app-funct` and `-unsafe`.
- utop's `-require` and `#typeof`.
- `#reload` and `neotop reload` build the dune project and load its
  libraries again, in the toplevel that's running.
- A settings file, `~/.config/neotop/config`, with color themes
  (`tokyo-night`, `zenburn`, `solarized-dark`, `solarized-light`) and a
  look of your own for any kind of text.
- vi keys, with `keys = vi` in the settings.
- The server asks for input with `need-input` when code waits for it, and
  an empty `stdin` is the end of input. `neotop eval`, `neotop load` and the
  REPL without a terminal answer with their own standard input.
- What other nREPL clients need: `describe` has its `ops` as a dict, a
  `value` comes without a line break at its end, an error has an `ex`,
  `lookup` counts columns from 1 and has the signature as `arglists-str`
  too, and `interrupt` says `interrupt-id-mismatch`.
- A profile for [proof](https://github.com/nrepl/proof), nREPL's
  compatibility suite, in `test/proof`.
