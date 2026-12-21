#!/bin/sh
# One-time, safe to run again: make the "Freefall Local Signing" identity on
# this Mac (its own keychain, see local-identity.sh) so every later build is
# signed with the same certificate and macOS keeps Screen Recording,
# Accessibility and Microphone across rebuilds. Prints the certificate hash and
# the designated requirement a build will carry. Nothing leaves this Mac.
set -eu
cd "$(dirname "$0")"
KC="$HOME/Library/Keychains/freefall-signing.keychain-db"
keychains() { security list-keychains -d user | sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//'; }
set_keychains() {
  set --
  while IFS= read -r kc; do [ -n "$kc" ] && set -- "$@" "$kc"; done
  security list-keychains -d user -s "$@"
}
# Creating a keychain adds it to the search list; keep the list as it was.
# bundle.sh adds the signing keychain only while it runs.
OLD_KCS="$(keychains)"
trap 'printf "%s\n" "$OLD_KCS" | set_keychains' EXIT
ID="$(./local-identity.sh)"
echo "Freefall Local Signing is ready: $ID"
echo "Keychain: $KC"
echo "Build as usual (make app); builds now use it. Undo: make forget-signing."
