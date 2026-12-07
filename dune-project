(lang dune 3.8)

(name neotop)

(generate_opam_files true)

(source
 (github bbatsov/neotop))

(license MIT)

(authors "Bozhidar Batsov <bozhidar@batsov.dev>")

(maintainers "Bozhidar Batsov <bozhidar@batsov.dev>")

(package
 (name neotop)
 (synopsis "A modern toplevel for OCaml")
 (description
  "A toplevel for OCaml 5 with a proper line editor, a command line for scripts and coding agents, and an nREPL server for editors.")
 (depends
  (ocaml
   (>= 5.4))
  (dune
   (>= 3.8))
  ocamlfind))
