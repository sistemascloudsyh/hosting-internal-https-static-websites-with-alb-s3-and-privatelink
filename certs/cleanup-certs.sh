#!/bin/bash
# Limpieza completa del certificado privado:
#   1. Elimina la CA del store del sistema (Linux)
#   2. Elimina el certificado de ACM
#   3. Borra los archivos generados localmente
#
# Uso: sudo ./cleanup-certs.sh [acm-certificate-arn] [region]
# Ejemplo: sudo ./cleanup-certs.sh arn:aws:acm:us-east-1:123456789012:certificate/xxxx us-east-1

set -euo pipefail

ACM_ARN="${1:-}"
REGION="${2:-us-east-1}"
CA_STORE="/usr/local/share/ca-certificates/myorg-internal-ca.crt"
OUT_DIR="$(dirname "$0")/output"

# -------------------------------------------------------
# 1. Eliminar CA del store del sistema (requiere root)
# -------------------------------------------------------
if [ -f "$CA_STORE" ]; then
  if [ "$EUID" -ne 0 ]; then
    echo "AVISO: Se necesita root para eliminar la CA del sistema."
    echo "       Ejecuta: sudo $0 $ACM_ARN $REGION"
  else
    echo "==> Eliminando CA del store del sistema..."
    rm -f "$CA_STORE"
    update-ca-certificates --fresh
    echo "    CA eliminada del sistema."
  fi
else
  echo "==> CA no encontrada en el store del sistema (ya fue eliminada o nunca se importó)."
fi

# -------------------------------------------------------
# 2. Eliminar certificado de ACM
# -------------------------------------------------------
if [ -n "$ACM_ARN" ]; then
  echo "==> Eliminando certificado de ACM: $ACM_ARN"
  aws acm delete-certificate \
    --certificate-arn "$ACM_ARN" \
    --region "$REGION"
  echo "    Certificado eliminado de ACM."
else
  echo ""
  echo "AVISO: No se proporcionó ARN de ACM."
  echo "       Para eliminar manualmente:"
  echo "       aws acm delete-certificate --certificate-arn <ARN> --region $REGION"
  echo ""
  echo "       O busca el ARN con:"
  echo "       aws acm list-certificates --region $REGION"
fi

# -------------------------------------------------------
# 3. Eliminar archivos locales generados
# -------------------------------------------------------
if [ -d "$OUT_DIR" ]; then
  echo "==> Eliminando archivos locales en $OUT_DIR ..."
  rm -rf "$OUT_DIR"
  echo "    Archivos eliminados."
else
  echo "==> Directorio $OUT_DIR no encontrado (ya fue eliminado)."
fi

echo ""
echo "==> Limpieza completada."
echo ""
echo "Pasos manuales pendientes según tu entorno:"
echo "  - Windows: eliminar la CA desde certmgr.msc (ver README-certs.md)"
echo "  - Firefox: eliminar la CA desde about:preferences#privacy → Ver certificados"
echo "  - /etc/hosts o C:\\Windows\\System32\\drivers\\etc\\hosts: eliminar la línea de portal.example.local"
