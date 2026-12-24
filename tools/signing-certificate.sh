#!/bin/bash
# tools/signing-certificate.sh: makes a certificate on this Mac that is only there to sign Claude9 with.
#
# macOS ties the permissions of an app (Accessibility, Screen Recording, Full Disk Access …) to its signature. Without a
# certificate every build looks like a new app, and all of them have to be given again. With one they stay.
# The certificate is made here and lies in your login keychain. It is good for nothing but signing programs, no other Mac
# trusts it, and its key cannot be exported.
#
# Afterwards ./build.sh finds it by itself. The first time macOS asks whether codesign may use the key:
#   Allow          asks again at the next build
#   Always Allow   never asks again; but then every program that you run could sign something in Claude9's name,
#                  and macOS would give it Claude9's permissions
# To get rid of it: Keychain Access, “login”, look for “Claude9 Local Signing”, delete it.
set -euo pipefail
umask 077
NAME="Claude9 Local Signing"
KEYCHAIN="${1:-$HOME/Library/Keychains/login.keychain-db}"

if security find-certificate -c "$NAME" "$KEYCHAIN" > /dev/null 2>&1; then echo "“$NAME” is there already."; exit 0; fi

# The key is never on the disk in the clear: this password exists only while the script runs.
P=$(/usr/bin/openssl rand -hex 24); export P
D=$(mktemp -d "${TMPDIR:-/tmp}/claude9-signing.XXXXXX"); trap 'rm -rf "$D"' EXIT
cat > "$D/request" <<END
[req]
distinguished_name = who
x509_extensions = what
prompt = no
[who]
CN = $NAME
[what]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
END
/usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -config "$D/request" -passout env:P -keyout "$D/key" -out "$D/certificate" 2> "$D/log" || { cat "$D/log"; exit 1; }
/usr/bin/openssl pkcs12 -export -name "$NAME" -passin env:P -passout env:P -inkey "$D/key" -in "$D/certificate" -out "$D/both"
security import "$D/both" -k "$KEYCHAIN" -f pkcs12 -P "$P" -x -T /usr/bin/codesign > /dev/null
echo "“$NAME” is in $(basename "$KEYCHAIN"), valid until $(/usr/bin/openssl x509 -noout -enddate -in "$D/certificate" | cut -d= -f2)."
