#!/bin/bash
# Importa la CA privada como trusted en Ubuntu/Debian Linux.
# Uso: sudo ./trust-ca.sh
#
# Para Windows, ver README.md sección "Confiar en la CA en Windows"

set -euo pipefail

CA_FILE="$(dirname "$0")/output/ca.crt"

if [ ! -f "$CA_FILE" ]; then
  echo "ERROR: No se encontró $CA_FILE"
  echo "Ejecuta primero: ./generate-certs.sh"
  exit 1
fi

if [ "$EUID" -ne 0 ]; then
  echo "ERROR: Este script requiere permisos de root."
  echo "Uso: sudo $0"
  exit 1
fi

echo "==> Copiando CA al store del sistema..."
cp "$CA_FILE" /usr/local/share/ca-certificates/myorg-internal-ca.crt

echo "==> Actualizando ca-certificates..."
update-ca-certificates

echo ""
echo "==> CA importada exitosamente en el sistema."
echo "    Reinicia el navegador para que tome efecto."
echo ""
echo "==> Para verificar:"
echo "    curl https://portal.example.local"
