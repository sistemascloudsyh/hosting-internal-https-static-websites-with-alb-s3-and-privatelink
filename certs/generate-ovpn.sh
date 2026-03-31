#!/bin/bash
# Genera el archivo de perfil .ovpn para conectarse al Client VPN de AWS.
# Descarga la configuración base desde AWS y embebe los certificados de cliente.
#
# Uso: ./generate-ovpn.sh <client-vpn-endpoint-id> <region>
# Ejemplo: ./generate-ovpn.sh cvpn-endpoint-0abc1234 us-east-1

set -euo pipefail

ENDPOINT_ID="${1:-}"
REGION="${2:-us-east-1}"
OUT_DIR="$(dirname "$0")/output"
OVPN_FILE="$OUT_DIR/client-vpn.ovpn"

if [ -z "$ENDPOINT_ID" ]; then
  echo "ERROR: Debes proporcionar el ID del Client VPN Endpoint."
  echo "Uso: $0 <client-vpn-endpoint-id> <region>"
  echo ""
  echo "Puedes obtenerlo con:"
  echo "  aws cloudformation describe-stacks --stack-name internal-static-website \\"
  echo "    --region $REGION --query \"Stacks[0].Outputs[?OutputKey=='ClientVpnEndpointId'].OutputValue\" --output text"
  exit 1
fi

if [ ! -f "$OUT_DIR/vpn-client.crt" ] || [ ! -f "$OUT_DIR/vpn-client.key" ]; then
  echo "ERROR: No se encontraron los certificados de cliente."
  echo "Ejecuta primero: ./generate-certs.sh"
  exit 1
fi

echo "==> Descargando configuración base del endpoint $ENDPOINT_ID ..."
aws ec2 export-client-vpn-client-configuration \
  --client-vpn-endpoint-id "$ENDPOINT_ID" \
  --region "$REGION" \
  --output text > "$OUT_DIR/base.ovpn"

echo "==> Embebiendo certificados en el perfil .ovpn ..."

# Copiar config base y agregar cert + key del cliente al final
cp "$OUT_DIR/base.ovpn" "$OVPN_FILE"

{
  echo ""
  echo "<cert>"
  cat "$OUT_DIR/vpn-client.crt"
  echo "</cert>"
  echo ""
  echo "<key>"
  cat "$OUT_DIR/vpn-client.key"
  echo "</key>"
} >> "$OVPN_FILE"

echo "==> Perfil generado: $OVPN_FILE"
echo ""
echo "==> Para conectarte:"
echo "    Linux:   sudo openvpn --config $OVPN_FILE"
echo "    o importa el archivo en el cliente AWS VPN (https://aws.amazon.com/vpn/client-vpn-download/)"
