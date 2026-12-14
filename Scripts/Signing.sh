# Shared by build.sh and distribute.sh. No private key material in the checkout.
sense_configure_signing() {
  local mode=$1 home="$HOME/Library/Application Support/com.carlzhangxuan.SenseControl/Signing"
  local cert="$home/local.cer" hash
  sense_pin=
  case "$mode" in
    development|local|github) ;;
    *) echo "Unexpected signing mode: $mode" >&2; return 1 ;;
  esac
  if [[ ! -e "$home" && ! -L "$home" ]]; then
    identity=-
    if [[ $mode == development ]]; then identity=${CODE_SIGN_IDENTITY:--}; fi
    if [[ $identity == - ]]; then echo "No local signing identity configured. Using ad hoc signing." >&2; fi
    sense_sign_args=(--sign "$identity")
    return 0
  fi
  if [[ ! -f "$cert" || ! -r "$cert" || -L "$cert" || -L "$home" ]] ||
     ! /usr/bin/openssl x509 -inform DER -in "$cert" -noout -checkend 0 >/dev/null; then
    echo "Missing, invalid or expired signing certificate: $cert" >&2
    return 1
  fi
  # codesign accepts the certificate's SHA-1 fingerprint as its identity selector.
  hash=$(/usr/bin/shasum -a 1 < "$cert" | /usr/bin/cut -d' ' -f1) || return 1
  [[ $hash =~ ^[a-f0-9]{40}$ ]] || return 1
  if [[ $mode == development && -n ${CODE_SIGN_IDENTITY:-} && ${CODE_SIGN_IDENTITY} != "$hash" ]]; then
    echo "CODE_SIGN_IDENTITY conflicts with the configured Sense Control identity." >&2
    return 1
  fi
  sense_pin=$hash
  identity=$hash
  sense_sign_args=(--sign "$identity" --keychain "$HOME/Library/Keychains/login.keychain-db")
  echo "Using the pinned Sense Control identity for $mode."
}

sense_check_signing() {
  local app=$1 requirement
  [[ -n $sense_pin ]] || return 0
  requirement="identifier \"com.carlzhangxuan.SenseControl\" and certificate leaf = H\"$sense_pin\""
  /usr/bin/codesign --verify --strict --deep -R="$requirement" "$app" || return 1
  # A cdhash-only designated requirement would change on every rebuild.
  if ! /usr/bin/codesign -d -r- "$app" 2>&1 | /usr/bin/grep -Fxi "designated => $requirement" >/dev/null; then
    echo "Unexpected designated requirement. Refusing a package with unstable signing identity." >&2
    return 1
  fi
}
