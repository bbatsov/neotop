---
title: The REPL
weight: 20
description: The keys, completion, docs, what Ctrl-C does, dune projects, the history and the settings.
---

`neotop` starts a toplevel of its own and a REPL on it. Phrases end with
`;;`, the way they do in `ocaml`: Enter sends a phrase once it has its
terminator and starts a new line before that, so a definition can take as
many lines as it needs and you edit it as one piece of text. Code gets
highlighted as you type, along with the delimiter that pairs with the one
at the cursor. Ctrl-D on an empty prompt exits, and so does `#quit;;`.

{{< cast "overview" >}}

The toplevel is private to the REPL. It doesn't listen on a port, and it
ends when the REPL does. To share one with an editor or with the commands,
see [Servers](../servers/).

## Keys

The keys are Emacs's, as in readline and in most shells.

| Key | |
|---|---|
| Enter | Send the phrase when it ends with `;;`, and start a new line otherwise |
| C-j, M-Enter | Start a new line anywhere, even after a `;;` |
| TAB | Complete, or indent at the start of a line |
| Shift-TAB | Take a step of indentation back, at the start of a line |
| M-q | Indent the whole phrase again |
| C-a, Home / C-e, End | To the start or the end of the line |
| C-b, C-f, the arrows | Back and forward a character |
| M-b, M-f | Back and forward a word |
| M-< / M-> | To the start or the end of the input |
| C-p, C-n, Up, Down | Up and down a line, and through the history from the first and last lines |
| C-d, Delete | Delete the character at the cursor |
| C-k / C-u | Kill to the end or to the start of the line |
| C-w, M-Backspace / M-d | Kill the word before or after the cursor |
| C-y | Yank what was killed last |
| C-_ | Undo |
| C-r | Search the history |
| C-l | Clear the screen |
| C-c | Drop what's typed, or interrupt the evaluation that's running |
| C-d | Exit, on an empty prompt |

What you paste goes in as it is, line breaks included, and nothing gets
sent until you press Enter.

### vi keys

With `keys = vi` in [the settings](#settings) the keys are vi's. You start
in insert mode, where the keys above still work, and Escape takes you to
command mode. The cursor is a bar while you insert and a block for
commands.

| Key | |
|---|---|
| h, l, the arrows | Back and forward a character |
| j, k | Down and up a line, and through the history from the last and first lines |
| w, b, e | To the next word, the start of this one and its end |
| 0, ^, $ | To the start of the line, its first character and its end |
| gg, G | To the start and the end of the input |
| i, a, I, A | Insert here, after the cursor, at the start of the line and at its end |
| o, O | Open a line under or above this one, indented |
| x, X | Delete the character at the cursor, or the one before |
| d, c, y and a motion | Delete, change or copy up to where the motion goes |
| dd, cc, yy | The same for the whole line |
| D, C | Delete or change the rest of the line |
| s, S | Change the character, or the line |
| r | Replace the character with the next one you type |
| p, P | Put what was deleted or copied after or before the cursor |
| u | Undo |
| / | Search the history |

Enter, TAB in insert mode, C-c, C-d and C-l do what they do with the
Emacs keys. There are no counts, no registers and no visual mode.

## Indentation

A new line starts where the code before it says it should: further in
after a `=`, a `->`, a `then` or an open bracket, and under the `match`
for its arms. When you type a word that closes something, like `in`,
`end`, `else`, `with` or a `|`, its line moves back to where that belongs,
and the same goes for a `let` or a `type` that starts the next definition.

```
# let rec fib n =
    if n < 2 then
      n
    else
      fib (n - 1) + fib (n - 2);;
```

It goes by the tokens and doesn't parse the code, so it gets the common
shapes right and some others wrong. TAB at the start of a line indents it
a step further and Shift-TAB a step back, when you know better, and the
lines after one you moved follow it, which is how the rest of a long
application gets under its first argument. M-q
indents the whole phrase again, which helps after pasting code or moving
it around. The lines of a string or a comment are never touched.

## Completion

TAB completes the name at the cursor: values, constructors, record fields,
types, modules, module types and keywords, and directives after a `#`. The
candidates come from the toplevel's environment as it is right now, so
what you defined a moment ago and what `#require` just loaded are in
there.

{{< cast "complete" >}}

With more than one candidate you get a menu, with each one's type or kind
next to it. TAB and Shift-TAB, or the arrows, move through it, Enter takes
the one that's selected, Escape or C-g puts back what you'd typed, and
typing more narrows the menu.

In the string a directive takes, TAB completes what goes there: the
packages findlib knows for `#require`, several to a string with commas
between them, and files for `#use`, `#mod_use`, `#load`, `#directory` and
`#cd`.

After a `~` or a `?`, TAB completes the labels of the function you're
applying, with the type each one takes.

When you're typing the arguments of a function, what it takes shows up
under the input after a short pause, with the parameter the argument at
the cursor goes into in bold. It knows which arguments you've given by
their labels, so it keeps up when you give them in another order:

```
# ListLabels.fold_left ~init:0 ~f:(fun acc x -> acc + x) 
ListLabels.fold_left : ~f:('acc -> 'a -> 'acc) -> ~init:'acc -> 'a list -> 'acc
```

Here `'a list` is the one in bold.

## Docs

`#doc` prints a name's signature and its doc comment:

```
# #doc List.fold_left;;
val fold_left : ('acc -> 'a -> 'acc) -> 'acc -> 'a list -> 'acc

[fold_left f init [b1; ...; bn]] is
   [f (... (f (f init b1) b2) ...) bn].
```

{{< cast "docs" >}}

It works for values, constructors, types, modules and module types. Doc
comments aren't in the `.cmi` files the compiler reads, so neotop takes
them from the `.cmti` and `.cmt` files installed next to them, which opam
and dune both produce. What you define at the prompt with a `(** ... *)`
comment has docs as well.

`#show` and the standard toplevel's other directives are all there.
`#help;;` lists them.

## Errors

Errors and warnings are the compiler's own, word for word. When an error
is somewhere in what you typed, that part of the phrase gets underlined
where it is on the screen as well, which helps in a phrase of several
lines:

```
# let greet name =
    "Hello, " ^ name + 1;;
Line 2, characters 14-22:
2 |   "Hello, " ^ name + 1;;
                  ^^^^^^^^
Error: This expression has type int but an expression was expected of type
         string
```

## While code runs

Ctrl-C interrupts the evaluation and gets you your prompt back. The
toplevel stays as it was, so nothing you defined is lost.

{{< cast "control" >}}

What you type while code runs goes to the code's standard input, so
`read_line ()` reads the line you type next. What the code prints shows up
as it's printed, not when the phrase is done.

## Dune projects

In a dune project, `neotop --dune` builds the project's libraries and
loads them before the first prompt, the way `dune utop` does. It asks dune
what to load, through `dune ocaml top`, so the libraries' dependencies
come along.

{{< cast "dune" >}}

It never happens by itself: a build can be slow and can fail, and `ocaml`
doesn't do it either.

After you change a library, `#reload;;` builds the project and loads its
libraries again, in the toplevel you have:

```
# Coffee.price Coffee.Espresso;;
- : float = 2.5
# #reload;;
# Coffee.price Coffee.Espresso;;
- : float = 2.75
```

If the build fails you get dune's errors, and what was loaded stays as it
was. `#reload` also works in a toplevel that wasn't started with `--dune`.

Keep in mind that it's the libraries that are new, and not what you made
from them. A function you defined at the prompt keeps calling the code it
was compiled against, and a value of a type you've changed since is no
longer a value of that type, whatever the toplevel says. Define those
again, or start a fresh `neotop --dune` when a type changed in a big way.

## History

The history is kept between sessions in `$XDG_STATE_HOME/neotop/history`,
which is `~/.local/state/neotop/history` unless you've set it. A phrase of
several lines is one entry. Up and Down go through it, and C-r searches
it: type a part of what you're after, press C-r again for an older match,
Escape or C-g to give up, and any other key to keep what it found.

## Options

`neotop` takes the common options of `ocaml`, and they mean what they
mean there: `-I DIR`, `-open MODULE`, `-ppx COMMAND`, `-w LIST`,
`-warn-error LIST`, `-rectypes`, `-principal`, `-strict-sequence`,
`-strict-formats`, `-short-paths`, `-nolabels`, `-no-app-funct` and
`-unsafe`. `-require PACKAGE` loads a findlib package before the first
prompt, as it does for utop. `-init FILE` loads that file in place of the
default init file and `-noinit` loads none. The default is the standard
toplevel's: `.ocamlinit` in the current directory, then
`$XDG_CONFIG_HOME/ocaml/init.ml`, then `~/.ocamlinit`.

## Settings

The settings live in `$XDG_CONFIG_HOME/neotop/config`, which is
`~/.config/neotop/config` unless you've set it. There's a setting per
line, and a line that starts with `#` is a comment:

```
theme = tokyo-night
keys = vi
color.comment = #6b7089 italic
```

A line neotop can't make sense of gets reported when the REPL starts, and
the other lines still count.

`keys` is `emacs`, which is the default, or `vi`. See [vi keys](#vi-keys).

### Themes

`theme` is one of:

| Theme | |
|---|---|
| `default` | The terminal's own 16 colors, so it follows the terminal's palette and works on any background |
| `tokyo-night` | [Tokyo Night](https://github.com/tokyo-night/tokyo-night-vscode-theme) |
| `zenburn` | [Zenburn](https://kippura.org/zenburnpage/) |
| `solarized-dark`, `solarized-light` | [Solarized](https://ethanschoonover.com/solarized/) |

The themes other than `default` use their own colors, which a terminal
that says it has 24-bit color (`COLORTERM=truecolor`) gets as they are,
and any other as the nearest of the 256 colors. A theme only colors the
text. The background is your terminal's, so pick the one that matches it.

### Colors of your own

`color.NAME` changes how one kind of text looks, over the theme. The value
is a color and any of `bold`, `faint`, `italic`, `underline` and
`reverse`. With a color alone the text keeps what the theme gives it
besides, as the prompt stays bold. A color is `#rrggbb`, or one of the terminal's by name:
`black`, `red`, `green`, `yellow`, `blue`, `magenta`, `cyan`, `white`, or
one of those with `bright-` before it.

| Name | |
|---|---|
| `keyword`, `string`, `comment`, `number` | What they say. Characters count as strings |
| `constructor` | Constructors and module names |
| `variable` | Labels and type variables |
| `directive` | `#use` and the like |
| `prompt` | The `#` |
| `error` | The part of a phrase an error is in |
| `hint` | The line under the input, and the types in the completion menu |
| `active` | The parameter being filled in, in that line |
| `selected` | The completion that's selected |
| `matching` | The bracket that matches the one at the cursor |

`NO_COLOR` in the environment turns the colors off, whatever the settings
say.

## Without a terminal

With its input or its output somewhere other than a terminal, the REPL
reads plain lines and prints plain text, with no escape sequences, so it
works in a pipe:

```shell
echo 'List.length [1; 2; 3];;' | neotop
```

For scripts, [the commands](../command-line/) are usually a better fit.
