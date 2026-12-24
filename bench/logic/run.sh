#!/bin/bash
# run.sh <name>: builds the small test program bench/logic/<name>/main.swift together with the app's own sources and runs it.
# SRC=<folder> takes other sources. Nothing on the screen, no Claude, no network; all names and sentences in it are invented. `run.sh all` runs them side by side.
cd "$(dirname "$0")"; H=$PWD; T=${TMPDIR:-/tmp}/claude9-logic
if [ "${1:-all}" = all ]; then
  for d in */main.swift; do n=${d%/main.swift}; (o=$("$H/run.sh" $n 2>&1); c=$?; echo "== $n: $([ $c = 0 ] && echo passed || echo "NOT PASSED")"; echo "$o" | tail -${LINES_EACH:-6}; exit $c) & w="$w $!"; done
  bad=0; for p in $w; do wait $p || bad=1; done; exit $bad
fi
n=$1; shift; mkdir -p "$T/$n/src" "$T/mc"
for f in "$T/$n"/src/*.swift; do [ -f "$f" ] && [ ! -f "${SRC:-../../Sources}/$(basename "$f")" ] && rm -f "$f"; done          # (what is no longer part of the app)
for f in ${SRC:-../../Sources}/*.swift; do b=$(basename $f); [ $b = main.swift ] || cmp -s $f "$T/$n/src/$b" || cp $f "$T/$n/src/$b"; done
cp $n/main.swift "$T/$n/src/main.swift"
swiftc -D C9TEST -disable-sandbox -Onone -swift-version 5 -target arm64-apple-macos14.0 -module-cache-path "$T/mc" -o "$T/$n/t" "$T/$n"/src/*.swift > "$T/$n/log" 2>&1 || { grep error: "$T/$n/log" | sort -u | head -20; echo "not built"; exit 1; }
cd $n && CLAUDE9_TEST=1 "$T/$n/t" "$@"
