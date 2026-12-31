#!/bin/bash
# Makes the key that signs the releases and gives it to this repository's
# GitHub secrets. Run it once, on your own computer.
#
#   scripts/new-key.sh [file]      default: ~/pi-web-android.p12
#
# Keep the file and its password in two safe places. Android takes an update
# only from the same key: without it, everyone has to install the app anew.
set -euo pipefail

file=${1:-$HOME/pi-web-android.p12}
repo=agegr/pi-web-android
openssl=/usr/bin/openssl
[ -x "$openssl" ] || openssl=openssl

[ ! -e "$file" ] || { echo "$file exists already: a second key could not update the app." >&2; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "Sign in to GitHub first: gh auth login" >&2; exit 1; }
if gh secret list --repo "$repo" | grep -q '^SIGNING_KEY'; then echo "$repo has a key already." >&2; exit 1; fi

read -rsp "New password for the key (8 characters or more): " SIGNING_PASSWORD; echo
read -rsp "Again: " again; echo
[ "$SIGNING_PASSWORD" = "$again" ] || { echo "They differ." >&2; exit 1; }
[ ${#SIGNING_PASSWORD} -ge 8 ] || { echo "Too short." >&2; exit 1; }
export SIGNING_PASSWORD

umask 077
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"$openssl" req -x509 -newkey rsa:4096 -sha256 -days 18250 -nodes -subj "/CN=Pi Web" -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
"$openssl" pkcs12 -export -name pi-web -inkey "$work/key.pem" -in "$work/cert.pem" -out "$work/key.p12" -passout env:SIGNING_PASSWORD
mv -n "$work/key.p12" "$file"

base64 < "$file" | gh secret set SIGNING_KEY --repo "$repo"
printf %s "$SIGNING_PASSWORD" | gh secret set SIGNING_PASSWORD --repo "$repo"

echo
echo "The key is $file. Back it up together with its password."
"$openssl" x509 -in "$work/cert.pem" -noout -fingerprint -sha256
