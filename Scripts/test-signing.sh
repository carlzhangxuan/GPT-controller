#!/bin/bash
# Exercise identity selection without creating or trusting any Keychain items.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/Signing.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp
unset CODE_SIGN_IDENTITY
for mode in development local github; do
  sense_configure_signing "$mode"
  [[ $identity == - && -z $sense_pin ]]
done
CODE_SIGN_IDENTITY=Explicit
sense_configure_signing development
[[ $identity == Explicit ]]
config="$HOME/Library/Application Support/com.carlzhangxuan.SenseControl/Signing"
mkdir -p "$config"
if sense_configure_signing local 2>/dev/null; then exit 1; fi
echo bad > "$config/local.cer"
if sense_configure_signing github 2>/dev/null; then exit 1; fi
# Throwaway fixture in a temporary directory. No real signing identity or Keychain.
openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=Fixture -days 1 \
  -keyout /dev/null -outform DER -out "$config/local.cer" 2>/dev/null
if sense_configure_signing development 2>/dev/null; then exit 1; fi
unset CODE_SIGN_IDENTITY
expected=$(shasum -a 1 < "$config/local.cer" | cut -d' ' -f1)
for mode in development local github; do
  sense_configure_signing "$mode"
  [[ $identity == "$expected" && $sense_pin == "$expected" && ${sense_sign_args[2]} == --keychain ]]
done
if sense_check_signing /usr/bin/true 2>/dev/null; then exit 1; fi
echo "Signing checks passed."
