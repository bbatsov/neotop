---
title: Installation
weight: 10
description: Installing neotop with opam, or building it from a checkout.
---

neotop needs OCaml 5.4, dune and findlib, on Linux or macOS. There's no
release in the opam repository yet, so [opam](https://opam.ocaml.org)
installs it from git:

```shell
opam pin add neotop https://github.com/bbatsov/neotop.git
```

That gives you two programs. `neotop` is the one you run. `neotop-server`
is the toplevel, which `neotop` starts when it needs one. It's a bytecode
program linked against the compiler's own libraries, so it belongs to the
opam switch it was built in: a switch with another compiler needs its own
neotop.

## From a checkout

```shell
git clone https://github.com/bbatsov/neotop.git
cd neotop
dune build @install
export PATH="$PWD/_build/install/default/bin:$PATH"
```

`dune test` runs the tests, which start a real server and talk to it.

## Another toplevel

`neotop` looks for `neotop-server` next to itself, and then on the `PATH`.
`NEOTOP_SERVER` names another one to start instead, like a toplevel of your
own with libraries linked in:

```shell
NEOTOP_SERVER=./mytop.bc neotop
```
