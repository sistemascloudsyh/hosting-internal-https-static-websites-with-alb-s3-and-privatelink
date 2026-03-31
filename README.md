# Internal HTTPS Static Website — ALB + S3 + PrivateLink + Client VPN

Solución para alojar un sitio web estático privado con HTTPS personalizado, accesible solo desde tu red interna via Client VPN.
Sin exposición a internet, sin EC2 como proxy, sin Route 53.

Basada en: [AWS Blog — Hosting Internal HTTPS Static Websites with ALB, S3, and PrivateLink](https://aws.amazon.com/es/blogs/networking-and-content-delivery/hosting-internal-https-static-websites-with-alb-s3-and-privatelink/)

---

## Arquitectura

![](img/diagram.png)
---

## Prerrequisitos

- `openssl` instalado en tu máquina local
- AWS CLI configurado con permisos suficientes
- Región destino definida (los ejemplos usan `us-east-1`)

---

## Estructura del repositorio

```
.
├── template.yaml            # CloudFormation — todos los recursos AWS
├── params.json              # Parámetros del stack (editar antes de desplegar)
├── register-targets.sh      # Registra las IPs del VPCE en el Target Group
├── upload-website.sh        # Sube el sitio web al bucket S3
├── website/
│   └── index.html           # Página de ejemplo
└── certs/
    ├── generate-certs.sh    # Genera CA + 3 certificados (ALB, VPN server, VPN client)
    ├── trust-ca.sh          # Importa la CA en el sistema Linux
    ├── generate-ovpn.sh     # Genera el perfil .ovpn para conectarse
    └── cleanup-certs.sh     # Limpieza completa de certificados
```

---

## Despliegue paso a paso

### Paso 1 — Generar los certificados

El stack necesita 3 certificados en ACM. Todos se generan con un solo comando:

```bash
chmod +x certs/generate-certs.sh
./certs/generate-certs.sh portal.example.local
```

Esto crea en `certs/output/`:

| Archivo | Para qué |
|---|---|
| `ca.crt` | CA raíz — importar en cada equipo cliente |
| `ca.key` | Clave privada de la CA — no compartir, no subir a git |
| `server.crt` / `server.key` | Certificado del ALB |
| `vpn-server.crt` / `vpn-server.key` | Certificado del servidor VPN |
| `vpn-client.crt` / `vpn-client.key` | Certificado del cliente VPN |

---

### Paso 2 — Importar los certificados en ACM

Ejecuta los tres comandos y anota cada ARN que devuelve:

```bash
# 1. Certificado servidor ALB → AcmCertificateArn
aws acm import-certificate \
  --certificate fileb://certs/output/server.crt \
  --private-key fileb://certs/output/server.key \
  --certificate-chain fileb://certs/output/ca.crt \
  --region us-east-1

# 2. Certificado servidor VPN → ClientVpnServerCertArn
aws acm import-certificate \
  --certificate fileb://certs/output/vpn-server.crt \
  --private-key fileb://certs/output/vpn-server.key \
  --certificate-chain fileb://certs/output/ca.crt \
  --region us-east-1

# 3. Certificado cliente VPN → ClientVpnClientCertArn
aws acm import-certificate \
  --certificate fileb://certs/output/vpn-client.crt \
  --private-key fileb://certs/output/vpn-client.key \
  --certificate-chain fileb://certs/output/ca.crt \
  --region us-east-1
```

---

### Paso 3 — Configurar params.json

Abre `params.json` y reemplaza los valores:

| Parámetro | Descripción | Default |
|---|---|---|
| `DomainName` | FQDN del sitio | — |
| `AcmCertificateArn` | ARN del cert servidor ALB (paso 2) | — |
| `ClientVpnServerCertArn` | ARN del cert servidor VPN (paso 2) | — |
| `ClientVpnClientCertArn` | ARN del cert cliente VPN (paso 2) | — |
| `AllowedCidr` | CIDR que accede al ALB | `10.0.0.0/8` |
| `VpcCidr` | CIDR del VPC | `10.10.0.0/16` |
| `SubnetVpce1Cidr` | Subnet VPCE AZ1 | `10.10.1.0/24` |
| `SubnetVpce2Cidr` | Subnet VPCE AZ2 | `10.10.2.0/24` |
| `SubnetAlb1Cidr` | Subnet ALB AZ1 | `10.10.3.0/24` |
| `SubnetAlb2Cidr` | Subnet ALB AZ2 | `10.10.4.0/24` |
| `SubnetVpnCidr` | Subnet Client VPN AZ1 | `10.10.5.0/24` |
| `SubnetVpn2Cidr` | Subnet Client VPN AZ2 | `10.10.6.0/24` |
| `ClientVpnCidr` | Pool IPs clientes VPN | `10.20.0.0/22` |

---

### Paso 4 — Desplegar el stack

```bash
aws cloudformation deploy \
  --template-file template.yaml \
  --stack-name aws-app-private \
  --parameter-overrides file://params.json \
  --capabilities CAPABILITY_NAMED_IAM \
  --region us-east-1
```

---

### Paso 5 — Registrar las IPs del VPC Endpoint en el Target Group

CloudFormation no puede resolver las IPs del VPCE en tiempo de despliegue, hay que registrarlas después:

```bash
chmod +x register-targets.sh
./register-targets.sh aws-app-private us-east-1
```

---

### Paso 6 — Subir el sitio web

```bash
chmod +x upload-website.sh
./upload-website.sh ./website portal.example.local
```

---

### Paso 7 — Generar el perfil .ovpn y conectarte

```bash
ENDPOINT_ID=$(aws cloudformation describe-stacks \
  --stack-name aws-app-private --region us-east-1 \
  --query "Stacks[0].Outputs[?OutputKey=='ClientVpnEndpointId'].OutputValue" \
  --output text)

chmod +x certs/generate-ovpn.sh
./certs/generate-ovpn.sh $ENDPOINT_ID us-east-1
# Genera: certs/output/client-vpn.ovpn
```

Conectarte:

```bash
# Linux
sudo openvpn --config certs/output/client-vpn.ovpn
```

O importa `client-vpn.ovpn` en el [cliente oficial de AWS VPN](https://aws.amazon.com/vpn/client-vpn-download/) (Windows/macOS/Linux).

> `SplitTunnel: true` — solo el tráfico al VPC va por la VPN, el resto usa tu conexión normal.

---

### Paso 8 — Confiar en la CA en cada equipo cliente

Esto evita la advertencia de certificado en el navegador. Se hace una sola vez por equipo.

**Chrome:**

1. Ve a `chrome://settings/certificates`
2. Clic en "Certificados locales" → "Personalizado"
3. Clic en "Certificados de confianza" → "Importar"
4. Selecciona `certs/output/ca.crt`
5. Reinicia Chrome

**Firefox en Linux** (tiene su propio store — elige una opción):

Opción A — política de empresa (recomendada):
```bash
sudo mkdir -p /etc/firefox/policies
sudo tee /etc/firefox/policies/policies.json > /dev/null <<'EOF'
{
  "policies": {
    "Certificates": {
      "ImportEnterpriseRoots": true
    }
  }
}
EOF
```
Reinicia Firefox.

Opción B — importar manualmente:
1. Firefox → `about:preferences#privacy` → "Ver certificados..." → pestaña "Autoridades"
2. "Importar..." → selecciona `certs/output/ca.crt`
3. Marca "Confiar en esta CA para identificar sitios web" → Aceptar

**Windows:**

```powershell
# PowerShell como Administrador
Import-Certificate `
  -FilePath "C:\ruta\a\certs\output\ca.crt" `
  -CertStoreLocation Cert:\LocalMachine\Root
```

O doble clic en `ca.crt` → "Instalar certificado" → "Equipo local" → "Entidades de certificación raíz de confianza".

---

### Paso 9 — Actualizar /etc/hosts

Con la VPN activa, obtén la IP del ALB:

```bash
# Obtén el DNS name del ALB
ALB_DNS=$(aws cloudformation describe-stacks \
  --stack-name aws-app-private --region us-east-1 \
  --query "Stacks[0].Outputs[?OutputKey=='AlbDnsName'].OutputValue" \
  --output text)

# Resuélvelo a IP (ejecutar con VPN activa o desde dentro del VPC)
dig +short $ALB_DNS
```

Agrega la entrada en cada equipo:

**Linux / macOS:**
```bash
# Reemplaza 10.10.3.45 con la IP obtenida arriba
echo "10.10.3.45   portal.example.local" | sudo tee -a /etc/hosts
```

**Windows** — PowerShell como Administrador:
```powershell
Add-Content C:\Windows\System32\drivers\etc\hosts "10.10.3.45   portal.example.local"
```

---

### Paso 10 — Verificar el Target Group y probar

En la consola AWS: EC2 → Target Groups → confirma targets en estado `healthy`.

Con la VPN activa:
```bash
curl -v https://portal.example.local
# Debe responder con el index.html sin errores de certificado
```

---

## Limpieza

Ejecuta en este orden exacto para no dejar recursos huérfanos.

**1. Vaciar el bucket S3:**
```bash
aws s3 rm s3://portal.example.local --recursive
```

**2. Eliminar el stack y esperar:**
```bash
aws cloudformation delete-stack \
  --stack-name aws-app-private \
  --region us-east-1

aws cloudformation wait stack-delete-complete \
  --stack-name aws-app-private \
  --region us-east-1
```

**3. Eliminar certificados ACM, CA del sistema y archivos locales:**
```bash
chmod +x certs/cleanup-certs.sh
sudo ./certs/cleanup-certs.sh aws-app-private us-east-1
```

El script elimina automáticamente los 3 certificados de ACM, la CA del store del sistema Linux y los archivos en `certs/output/`. Al terminar muestra los comandos exactos para limpiar `/etc/hosts` y la CA en Windows/Firefox.

---

## Recursos creados por el template

| Recurso | Tipo | Descripción |
|---|---|---|
| `Vpc` | `AWS::EC2::VPC` | VPC con DNS habilitado |
| `SubnetVpce1/2` | `AWS::EC2::Subnet` | Subnets para el VPC Endpoint (2 AZs) |
| `SubnetAlb1/2` | `AWS::EC2::Subnet` | Subnets para el ALB (2 AZs) |
| `SubnetVpn` / `SubnetVpn2` | `AWS::EC2::Subnet` | Subnets para el Client VPN (2 AZs — alta disponibilidad) |
| `S3Bucket` | `AWS::S3::Bucket` | Bucket privado, nombre = dominio |
| `S3BucketPolicy` | `AWS::S3::BucketPolicy` | Acceso solo desde el VPCE |
| `S3VpcEndpoint` | `AWS::EC2::VPCEndpoint` | Interface endpoint S3 |
| `SgVpcEndpoint` / `SgAlb` / `SgClientVpn` | `AWS::EC2::SecurityGroup` | SGs con mínimo privilegio |
| `InternalAlb` | `AWS::ElasticLoadBalancingV2::LoadBalancer` | ALB interno |
| `AlbTargetGroup` | `AWS::ElasticLoadBalancingV2::TargetGroup` | Target group tipo IP |
| `AlbListenerHttps` | `AWS::ElasticLoadBalancingV2::Listener` | HTTPS:443 con cert ACM |
| `AlbListenerRuleTrailingSlash` | `AWS::ElasticLoadBalancingV2::ListenerRule` | Redirect `*/` → `/index.html` |
| `ClientVpnEndpoint` | `AWS::EC2::ClientVpnEndpoint` | Client VPN mutual TLS, split tunnel |
| `ClientVpnNetworkAssoc` | `AWS::EC2::ClientVpnTargetNetworkAssociation` | Asociación endpoint → subnet |
| `ClientVpnAuthRule` | `AWS::EC2::ClientVpnAuthorizationRule` | Acceso al CIDR del VPC |

---

## Notas

- `ca.key` es la clave maestra de tu CA. Nunca la subas a git — está en `.gitignore`.
- Los certificados tienen validez de 825 días (~2 años). Renuévalos con el mismo `generate-certs.sh` antes de que expiren.
- `PrivateDnsEnabled: false` en el VPCE es intencional — permite que el SNI del ALB hacia S3 coincida con el nombre del bucket.
- Para múltiples sitios internos, reutiliza el mismo ALB y VPCE agregando listener rules por host header.
