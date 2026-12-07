#!/usr/bin/env bash
# Records the tapes here into ../static/casts, with this checkout's neotop,
# in a copy of the demo project:
#
#   site/casts/record-all.sh            every tape
#   site/casts/record-all.sh docs cli   just these
#
# It needs what building neotop needs on the PATH: dune, findlib and OCaml
# 5.4. The recordings get a home of their own, so neither your init file
# nor your history shows up in them.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
out="$repo/site/static/casts"

(cd "$repo" && dune build @install)

# Outside the repo, so a failed recording, which record.py leaves next to
# where the cast would go, doesn't end up on the site.
work=$(mktemp -d)
demo="$work/demo"
mkdir -p "$work/home" "$demo"
cp -R "$here/demo/." "$demo"
cd "$demo"

# What a recording's shell finds: neotop, and the compiler's tools, for the
# server and for --dune. opam's CAML_LD_LIBRARY_PATH comes along, for the
# packages with C stubs that #require loads.
path="$repo/_build/install/default/bin:$(dirname "$(command -v ocamlfind)"):$(dirname "$(command -v dune)"):/usr/bin:/bin"
in_demo() {
  env -i \
    PATH="$path" \
    CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-}" \
    HOME="$work/home" \
    XDG_CONFIG_HOME="$work/home/.config" \
    XDG_STATE_HOME="$work/home/.local/state" \
    INPUTRC=/dev/null \
    HISTFILE=/dev/null \
    LANG=en_US.UTF-8 \
    PS1='$ ' \
    BASH_SILENCE_DEPRECATION_WARNING=1 \
    "$@"
}

# The server the cli tape talks to, which stops with the script, however
# it ends.
server=
trap '[ -n "$server" ] && kill "$server" 2> /dev/null; wait' EXIT
in_demo neotop server --dune > "$work/server.log" 2>&1 &
server=$!
until [ -s .nrepl-port ]; do
  kill -0 "$server" 2> /dev/null || { cat "$work/server.log"; exit 1; }
  sleep 0.5
done

tapes=("$@")
if [ ${#tapes[@]} -eq 0 ]; then
  # The order the site shows them in.
  tapes=(overview complete docs control dune cli)
fi

for name in "${tapes[@]}"; do
  echo "Recording $name"
  # Every recording starts without a history.
  rm -f "$work/home/.local/state/neotop/history"
  in_demo python3 -I "$here/record.py" "$here/$name.tape" "$work/$name.cast"
  cp "$work/$name.cast" "$out/$name.cast"
done

# The README's screencast is the overview as a GIF, which GitHub shows, in
# the colors the site gives the recordings (main.css). It takes agg.
case " ${tapes[*]} " in
  *" overview "*)
    if command -v agg > /dev/null; then
      mkdir -p "$repo/doc/images"
      agg --theme 0b1016,d8dfe7,1e2934,ff8f8f,6be6a6,e9c47f,3cb2ff,f2a66b,84c9ff,d8dfe7,74828f,ffb3b3,96fd9a,f5d9a3,6cc6ff,f7bf8f,b3dcff,eef2f6 \
        --font-size 16 --last-frame-duration 4 \
        "$out/overview.cast" "$repo/doc/images/overview.gif" > /dev/null
    else
      echo "There's no agg on the PATH, so doc/images/overview.gif stays as it was" >&2
    fi
    ;;
esac
