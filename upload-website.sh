#!/bin/bash
# Sube el contenido del sitio web estático al bucket S3.
# Uso: ./upload-website.sh <ruta-local> <bucket-name>
#
# Ejemplo: ./upload-website.sh ./website portal.example.local

set -euo pipefail

LOCAL_PATH="${1:-./website}"
BUCKET_NAME="${2}"

if [ -z "$BUCKET_NAME" ]; then
  echo "ERROR: Debes especificar el nombre del bucket."
  echo "Uso: $0 <ruta-local> <bucket-name>"
  exit 1
fi

echo "==> Subiendo archivos desde '$LOCAL_PATH' al bucket 's3://$BUCKET_NAME'..."
aws s3 sync "$LOCAL_PATH" "s3://$BUCKET_NAME" \
  --delete \
  --cache-control "max-age=3600"

echo "==> Sitio web subido exitosamente."
