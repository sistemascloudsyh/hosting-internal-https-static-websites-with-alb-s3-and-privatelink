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
# 3. Clave privada del servidor
# -------------------------------------------------------
openssl genrsa -out "$OUT_DIR/server.key" 2048

# -------------------------------------------------------
# 4. CSR con SAN (Subject Alternative Names)
#    Los browsers modernos requieren SAN — CN solo ya no es suficiente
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
# 5. Firmar el certificado del servidor con la CA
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

echo "==> Certificado del servidor generado: server.crt / server.key"

# -------------------------------------------------------
# 6. Verificar la cadena
# -------------------------------------------------------
echo ""
echo "==> Verificando cadena de confianza..."
openssl verify -CAfile "$OUT_DIR/ca.crt" "$OUT_DIR/server.crt"

echo ""
echo "==> Detalles del certificado:"
openssl x509 -in "$OUT_DIR/server.crt" -noout -text \
  | grep -E "(Subject:|DNS:|Not Before|Not After)"

echo ""
echo "==> Archivos generados en $OUT_DIR:"
echo "    ca.crt      <- importar como CA raíz de confianza en OS/browser"
echo "    ca.key      <- guardar seguro, NO subir a ningún lado"
echo "    server.crt  <- certificado del servidor (subir a ACM)"
echo "    server.key  <- clave privada del servidor (subir a ACM)"
echo ""
echo "==> Para importar en ACM:"
echo "    aws acm import-certificate \\"
echo "      --certificate fileb://$OUT_DIR/server.crt \\"
echo "      --private-key fileb://$OUT_DIR/server.key \\"
echo "      --certificate-chain fileb://$OUT_DIR/ca.crt \\"
echo "      --region us-east-1"
