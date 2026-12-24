#!/bin/bash
# Builds the test program from the app's sources, and runs it against the stand-in for Claude Code (claude, beside this file):
# no plan is used, and no network. Everything it writes goes to tmp here: the home folder is a made-up one.
# SETS="first second third crash after broken password"   FLAGS="-sanitize=thread"
cd "$(dirname "$0")"; T=$PWD; S=${SRC:-$T/../../Sources}
rm -rf tmp; mkdir -p tmp/src
cp "$S"/*.swift tmp/src/; rm tmp/src/main.swift
# In a sandbox macOS does not say whether the screen is locked, which counts as locked. This copy takes "no answer" as unlocked.
grep -q 'else { return true }      // no login session' tmp/src/Safety.swift || { echo "Safety.swift has changed"; exit 1; }
sed -i '' 's|else { return true }      // no login session.*|else { return false }|' tmp/src/Safety.swift
swiftc -D C9TEST -disable-sandbox $FLAGS -O -swift-version 5 -target arm64-apple-macos14.0 -module-cache-path "$T/tmp/mc" -o tmp/jobtest tmp/src/*.swift main.swift || exit 1
swiftc -disable-sandbox -module-cache-path "$T/tmp/mc" -o tmp/gui gui.swift || exit 1
export CLAUDE9_TEST=1 CLAUDE9_CLAUDE=$T/claude CFFIXED_USER_HOME=$T/tmp/home C9_STUB=$T/tmp/stub C9_DIR=$T/tmp
for s in ${SETS:-first second third crash after broken password}; do
  [ $s = after ] || rm -rf tmp/home tmp/stub tmp/project tmp/theirs tmp/person tmp/hold
  mkdir -p tmp/home
  if [ $s = broken ]; then W="tmp/home/Library/Application Support/Claude9/Workspace"; mkdir -p "$W"; printf '{"next":7,"jobs":[{' > "$W/jobs.json"; fi
  ./tmp/jobtest $s; echo "exit $?"
done
rm -rf tmp
