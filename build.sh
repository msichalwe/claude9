#!/bin/bash
# ./build.sh         builds build/Claude9.app
# ./build.sh test    builds build/test/Claude9.app and C9BenchTarget.app, a small window to try things on, for the scripts in bench/.
#                    Only this build listens to the switches of the tests: in the app you use, any program could set them.
# Needs Apple's free command line tools, version 26.6 or newer (Swift 6.3), or an Xcode that is as new: xcode-select --install
set -euo pipefail
cd "$(dirname "$0")"
# Said now, in one sentence, and not after some minutes in a page of messages from the compiler.
no() { echo "$1" >&2; exit 1; }
[ "$(uname -m)" = arm64 ] || no "Claude9 needs a Mac with Apple silicon (M1 or newer)."
command -v swiftc > /dev/null && VERSION=$(swiftc --version 2> /dev/null | sed -n 's/.*Swift version \([0-9]*\)\.\([0-9]*\).*/\1 \2/p' | head -1) || VERSION=
[ -n "$VERSION" ] || no "Apple's command line tools are missing. Type: xcode-select --install   Then run this again."
read -r MAJOR MINOR <<< "$VERSION"
[ "$MAJOR" -gt 6 ] || { [ "$MAJOR" -eq 6 ] && [ "$MINOR" -ge 3 ]; } ||
  no "Apple's command line tools are too old: this needs Swift 6.3, and they bring $MAJOR.$MINOR. Update them in System Settings › General › Software Update, then run this again."
OUT=build; DEFINE=()
if [ "${1:-}" = test ]; then OUT=build/test; DEFINE=(-D C9TEST); fi
APP=$OUT/Claude9.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/modcache
cp Icon/Claude9.icns "$APP/Contents/Resources/"
echo "Building. This takes a few minutes: about five on a laptop that has other things to do."
swiftc -O -j "$(sysctl -n hw.ncpu)" -suppress-warnings -swift-version 5 -target arm64-apple-macos14.0 ${DEFINE[@]+"${DEFINE[@]}"} \
  -module-cache-path build/modcache -module-name Claude9 -o "$APP/Contents/MacOS/Claude9" Sources/*.swift
# macOS ties the permissions of an app to its signature. With a certificate they stay over a rebuild; without one ("-")
# every build is a new app to macOS, and it asks for all of them again. tools/signing-certificate.sh makes a certificate
# on this Mac, and the app you use is signed with it from then on. SIGN_ID="…" takes another one, SIGN_ID=- none.
CERTIFICATE="Claude9 Local Signing"
sign() {
  local id="${SIGN_ID:-}"
  if [ -z "$id" ]; then
    id=-
    if [ $OUT = build ] && security find-certificate -c "$CERTIFICATE" > /dev/null 2>&1; then
      id=$CERTIFICATE; echo "Signing with “$CERTIFICATE”. macOS may ask whether codesign may use the key."
    fi
  fi
  # With the hardened runtime no other program can slip code of its own into the app and use what macOS allows it.
  # Claude9.entitlements names what such an app may still ask you for: the microphone, the calendar and so on.
  codesign --force --options runtime --entitlements Claude9.entitlements --sign "$id" "$1" && return
  echo "Not signed. If macOS asked and the answer was no: run this again and allow it, or build with SIGN_ID=-"; return 1
}

if [ $OUT = build ]; then
  cp Info.plist "$APP/Contents/Info.plist"
  sign "$APP"
  echo "Built $APP"
  exit
fi
BENCH=$OUT/C9BenchTarget.app
mkdir -p "$BENCH/Contents/MacOS"
sed 's/local\.claude9\.app/local.claude9.test/' Info.plist > "$APP/Contents/Info.plist"
cp "$APP/Contents/MacOS/Claude9" "$BENCH/Contents/MacOS/C9BenchTarget"
sed -e 's/local\.claude9\.app/local.claude9.benchtarget/' \
    -e 's/<string>Claude9<\/string>/<string>C9BenchTarget<\/string>/g' \
    -e '/LSUIElement/d' Info.plist > "$BENCH/Contents/Info.plist"
sign "$APP"
sign "$BENCH"
echo "Built $APP and $BENCH"
