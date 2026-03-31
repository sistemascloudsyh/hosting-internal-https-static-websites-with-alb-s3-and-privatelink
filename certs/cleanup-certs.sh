#!/bin/bash
# Limpieza completa: CA del sistema, los 3 certificados de ACM y archivos locales.
#
# Uso: sudo ./cleanup-certs.sh <stack-name> <region>
# Ejemplo: sudo ./cleanup-certs.sh internal-static-website us-east-1
#
# Los ARNs se leen automáticamente desde los parámetros del stack de CloudFormation.

set -euo pipefail

STACK_NAME="${1:-internal-static-website}"
REGION="${2:-us-east-1}"
CA_STORE="/usr/local/share/ca-certificates/myorg-internal-ca.crt"
OUT_DIR="$(dirname "$0")/output"

# -------------------------------------------------------
# 1. Eliminar CA del store del sistema (requiere root)
# -------------------------------------------------------
if [ -f "$CA_STORE" ]; then
  if [ "$EUID" -ne 0 ]; then
    echo "AVISO: Se necesita root para eliminar la CA del sistema."
    echo "       Ejecuta: sudo $0 $STACK_NAME $REGION"
    echo "       Continuando con el resto de la limpieza..."
  else
    echo "==> Eliminando CA del store del sistema..."
    rm -f "$CA_STORE"
    update-ca-certificates --fresh
    echo "    CA eliminada del sistema."
  fi
else
  echo "==> CA no encontrada en el store del sistema (ya eliminada o nunca importada)."
fi

# -------------------------------------------------------
# 2. Leer los ARNs de los 3 certificados desde el stack
# -------------------------------------------------------
echo ""
echo "==> Leyendo ARNs de certificados desde el stack '$STACK_NAME'..."

get_param() {
  aws cloudformation describe-stacks \
    --stack-name "$STACK_NAME" \
    --region "$REGION" \
    --query "Stacks[0].Parameters[?ParameterKey=='$1'].ParameterValue" \
    --output text 2>/dev/null || echo ""
}

ARN_ALB=$(get_param "AcmCertificateArn")
ARN_VPN_SERVER=$(get_param "ClientVpnServerCertArn")
ARN_VPN_CLIENT=$(get_param "ClientVpnClientCertArn")

delete_cert() {
  local label="$1"
  local arn="$2"
  if [ -n "$arn" ] && [ "$arn" != "None" ]; then
    echo "==> Eliminando certificado ACM [$label]: $arn"
    aws acm delete-certificate \
      --certificate-arn "$arn" \
      --region "$REGION" && echo "    Eliminado." || echo "    AVISO: no se pudo eliminar (puede estar en uso aún)."
  else
    echo "==> No se encontró ARN para [$label] — omitiendo."
  fi
}

# -------------------------------------------------------
# 3. Eliminar los 3 certificados de ACM
# -------------------------------------------------------
echo ""
delete_cert "servidor ALB"    "$ARN_ALB"
delete_cert "servidor VPN"    "$ARN_VPN_SERVER"
delete_cert "cliente VPN"     "$ARN_VPN_CLIENT"

# -------------------------------------------------------
# 4. Eliminar archivos locales generados
# -------------------------------------------------------
echo ""
if [ -d "$OUT_DIR" ]; then
  echo "==> Eliminando archivos locales en $OUT_DIR ..."
  rm -rf "$OUT_DIR"
  echo "    Archivos eliminados."
else
  echo "==> Directorio $OUT_DIR no encontrado (ya eliminado)."
fi

# -------------------------------------------------------
# 5. Recordatorio de pasos manuales por OS
# -------------------------------------------------------
echo ""
echo "==> Limpieza de certificados completada."
echo ""
echo "Pasos manuales pendientes en cada equipo cliente:"
echo ""
echo "  Linux — /etc/hosts:"
echo "    sudo sed -i '/portal\\.example\\.local/d' /etc/hosts"
echo ""
echo "  Windows — PowerShell (como Administrador):"
echo "    (Get-Content C:\\Windows\\System32\\drivers\\etc\\hosts) |"
echo "      Where-Object { \$_ -notmatch 'portal\\.example\\.local' } |"
echo "      Set-Content C:\\Windows\\System32\\drivers\\etc\\hosts"
echo "    Get-ChildItem Cert:\\LocalMachine\\Root |"
echo "      Where-Object { \$_.Subject -like '*MyOrg Internal CA*' } | Remove-Item"
echo ""
echo "  Firefox (si importaste la CA manualmente):"
echo "    about:preferences#privacy → Ver certificados → Autoridades → Eliminar MyOrg Internal CA"
