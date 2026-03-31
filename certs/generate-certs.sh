#!/bin/bash
# Genera una CA privada y un certificado TLS para portal.example.local
# Salida: directorio certs/output/
#
# Uso: ./generate-certs.sh [dominio]
# Ejemplo: ./generate-certs.sh portal.example.local

set -euo pipefail

DOMAIN="${1:-portal.example.local}"
OUT_DIR="$(dirname "$0")/output"
DAYS_CA=3650    # 10 años para la CA
DAYS_CERT=825   # ~2 años para el certificado (límite recomendado por browsers)

mkdir -p "$OUT_DIR"

echo ""
echo "==> Generando CA privada para: $DOMAIN"
echo "    Salida en: $OUT_DIR"
echo ""

# -------------------------------------------------------
# 1. Clave privada de la CA
# -------------------------------------------------------
openssl genrsa -out "$OUT_DIR/ca.key" 4096

# -------------------------------------------------------
# 2. Certificado raíz de la CA (autofirmado)
# -------------------------------------------------------
openssl req -new -x509 \
  -key "$OUT_DIR/ca.key" \
  -out "$OUT_DIR/ca.crt" \
  -days $DAYS_CA \
  -subj "/C=US/ST=Internal/L=Internal/O=MyOrg Internal CA/CN=MyOrg Internal CA"

echo "==> CA generada: ca.crt / ca.key"

# -------------------------------------------------------
# 3. Clave privada del servidor ALB
# -------------------------------------------------------
openssl genrsa -out "$OUT_DIR/server.key" 2048

# -------------------------------------------------------
# 4. CSR con SAN para el servidor ALB
# -------------------------------------------------------
cat > "$OUT_DIR/server.ext" <<EOF
[req]
req_extensions = v3_req
distinguished_name = req_distinguished_name
prompt = no

[req_distinguished_name]
C  = US
ST = Internal
L  = Internal
O  = MyOrg
CN = ${DOMAIN}

[v3_req]
subjectAltName = @alt_names
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth

[alt_names]
DNS.1 = ${DOMAIN}
DNS.2 = *.${DOMAIN}
EOF

openssl req -new \
  -key "$OUT_DIR/server.key" \
  -out "$OUT_DIR/server.csr" \
  -config "$OUT_DIR/server.ext"

# -------------------------------------------------------
# 5. Firmar el certificado del servidor ALB con la CA
# -------------------------------------------------------
cat > "$OUT_DIR/v3.ext" <<EOF
subjectAltName = @alt_names
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
basicConstraints = CA:FALSE

[alt_names]
DNS.1 = ${DOMAIN}
DNS.2 = *.${DOMAIN}
EOF

openssl x509 -req \
  -in "$OUT_DIR/server.csr" \
  -CA "$OUT_DIR/ca.crt" \
  -CAkey "$OUT_DIR/ca.key" \
  -CAcreateserial \
  -out "$OUT_DIR/server.crt" \
  -days $DAYS_CERT \
  -sha256 \
  -extfile "$OUT_DIR/v3.ext"

echo "==> Certificado ALB generado: server.crt / server.key"

# -------------------------------------------------------
# 6. Certificado servidor VPN
# -------------------------------------------------------
openssl genrsa -out "$OUT_DIR/vpn-server.key" 2048

cat > "$OUT_DIR/vpn-server.ext" <<EOF
[req]
req_extensions = v3_req
distinguished_name = req_distinguished_name
prompt = no

[req_distinguished_name]
C  = US
ST = Internal
L  = Internal
O  = MyOrg
CN = vpn.server

[v3_req]
subjectAltName = DNS:vpn.server
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
EOF

openssl req -new \
  -key "$OUT_DIR/vpn-server.key" \
  -out "$OUT_DIR/vpn-server.csr" \
  -config "$OUT_DIR/vpn-server.ext"

openssl x509 -req \
  -in "$OUT_DIR/vpn-server.csr" \
  -CA "$OUT_DIR/ca.crt" \
  -CAkey "$OUT_DIR/ca.key" \
  -CAcreateserial \
  -out "$OUT_DIR/vpn-server.crt" \
  -days $DAYS_CERT \
  -sha256 \
  -extfile <(echo "subjectAltName=DNS:vpn.server
keyUsage=digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
basicConstraints=CA:FALSE")

echo "==> Certificado servidor VPN generado: vpn-server.crt / vpn-server.key"

# -------------------------------------------------------
# 7. Certificado cliente VPN
# -------------------------------------------------------
openssl genrsa -out "$OUT_DIR/vpn-client.key" 2048

openssl req -new \
  -key "$OUT_DIR/vpn-client.key" \
  -out "$OUT_DIR/vpn-client.csr" \
  -subj "/C=US/ST=Internal/L=Internal/O=MyOrg/CN=vpn.client"

openssl x509 -req \
  -in "$OUT_DIR/vpn-client.csr" \
  -CA "$OUT_DIR/ca.crt" \
  -CAkey "$OUT_DIR/ca.key" \
  -CAcreateserial \
  -out "$OUT_DIR/vpn-client.crt" \
  -days $DAYS_CERT \
  -sha256 \
  -extfile <(echo "keyUsage=digitalSignature
extendedKeyUsage=clientAuth
basicConstraints=CA:FALSE")

echo "==> Certificado cliente VPN generado: vpn-client.crt / vpn-client.key"

# -------------------------------------------------------
# 8. Verificar cadenas
# -------------------------------------------------------
echo ""
echo "==> Verificando cadenas de confianza..."
openssl verify -CAfile "$OUT_DIR/ca.crt" "$OUT_DIR/server.crt"
openssl verify -CAfile "$OUT_DIR/ca.crt" "$OUT_DIR/vpn-server.crt"
openssl verify -CAfile "$OUT_DIR/ca.crt" "$OUT_DIR/vpn-client.crt"

echo ""
echo "==> Archivos generados en $OUT_DIR:"
echo "    ca.crt        <- importar como CA raíz de confianza en OS/browser"
echo "    ca.key        <- guardar seguro, NO subir a ningún lado"
echo "    server.crt    <- certificado del servidor ALB/ACM (subir a ACM)"
echo "    server.key    <- clave privada del servidor (subir a ACM)"
echo "    vpn-server.crt <- certificado servidor VPN (subir a ACM)"
echo "    vpn-server.key <- clave privada servidor VPN (subir a ACM)"
echo "    vpn-client.crt <- certificado cliente VPN (subir a ACM)"
echo "    vpn-client.key <- clave privada cliente VPN (para el perfil .ovpn)"
echo ""
echo "==> Para importar el certificado del servidor ALB en ACM:"
echo "    aws acm import-certificate \\"
echo "      --certificate fileb://$OUT_DIR/server.crt \\"
echo "      --private-key fileb://$OUT_DIR/server.key \\"
echo "      --certificate-chain fileb://$OUT_DIR/ca.crt \\"
echo "      --region us-east-1"
echo ""
echo "==> Para importar el certificado del servidor VPN en ACM:"
echo "    aws acm import-certificate \\"
echo "      --certificate fileb://$OUT_DIR/vpn-server.crt \\"
echo "      --private-key fileb://$OUT_DIR/vpn-server.key \\"
echo "      --certificate-chain fileb://$OUT_DIR/ca.crt \\"
echo "      --region us-east-1"
echo ""
echo "==> Para importar el certificado del cliente VPN en ACM:"
echo "    aws acm import-certificate \\"
echo "      --certificate fileb://$OUT_DIR/vpn-client.crt \\"
echo "      --private-key fileb://$OUT_DIR/vpn-client.key \\"
echo "      --certificate-chain fileb://$OUT_DIR/ca.crt \\"
echo "      --region us-east-1"
