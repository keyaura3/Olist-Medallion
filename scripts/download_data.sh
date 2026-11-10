#!/usr/bin/env bash
# Downloads the Olist Brazilian E-Commerce dataset into data/source.
# Requires the Kaggle CLI (pip install kaggle) and ~/.kaggle/kaggle.json.
# Manual alternative: download the zip from
#   https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce
# and unzip the 9 CSVs into data/source/.
set -euo pipefail

DEST="${1:-data/source}"
mkdir -p "$DEST"

if ! command -v kaggle >/dev/null 2>&1; then
  echo "kaggle CLI not found. Install with: pip install kaggle" >&2
  echo "Or download manually (see comment at top of this script)." >&2
  exit 1
fi

kaggle datasets download -d olistbr/brazilian-ecommerce -p "$DEST" --unzip
echo "Files in $DEST:"
ls -1 "$DEST"
