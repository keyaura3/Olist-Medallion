#!/usr/bin/env bash
# Generates an RSA key pair for the OLIST_SVC service user.
# Private key stays local in ./keys (gitignored). Paste the public key body
# into snowflake/01_service_user.sql.
set -euo pipefail

KEY_DIR="${1:-keys}"
mkdir -p "$KEY_DIR"
chmod 700 "$KEY_DIR"

if [[ -f "$KEY_DIR/rsa_key.p8" ]]; then
  echo "Key already exists at $KEY_DIR/rsa_key.p8 (delete it to regenerate)." >&2
else
  # Unencrypted PKCS#8 for simplicity in a demo; use -v2 aes256 + a passphrase
  # (SNOWFLAKE_PRIVATE_KEY_PASSPHRASE) for anything real.
  openssl genrsa 2048 2>/dev/null | openssl pkcs8 -topk8 -inform PEM -out "$KEY_DIR/rsa_key.p8" -nocrypt
  openssl rsa -in "$KEY_DIR/rsa_key.p8" -pubout -out "$KEY_DIR/rsa_key.pub" 2>/dev/null
  chmod 600 "$KEY_DIR/rsa_key.p8"
fi

echo
echo "Public key body (paste into 01_service_user.sql):"
echo "------------------------------------------------------------"
grep -v -- "-----" "$KEY_DIR/rsa_key.pub" | tr -d '\n'
echo
echo "------------------------------------------------------------"
echo "Set in .env:  SNOWFLAKE_PRIVATE_KEY_PATH=$(cd "$KEY_DIR" && pwd)/rsa_key.p8"
