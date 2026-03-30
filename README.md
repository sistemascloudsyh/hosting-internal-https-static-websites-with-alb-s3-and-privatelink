# Internal HTTPS Static Website — ALB + S3 + PrivateLink

Solución para alojar un sitio web estático privado con HTTPS personalizado, sin exponer nada a internet.  
Basada en: [AWS Blog — Hosting Internal HTTPS Static Websites with ALB, S3, and PrivateLink](https://aws.amazon.com/es/blogs/networking-and-content-delivery/hosting-internal-https-static-websites-with-alb-s3-and-privatelink/)

---

## Arquitectura

```
Usuarios internos / On-premises
        │  (Direct Connect / Site-to-Site VPN / Client VPN)
        ▼
  [Route 53 PHZ]  portal.example.local → ALB DNS
        │
        ▼
┌─────────────────────────── VPC (10.10.0.0/16) ───────────────────────────┐
│                                                                            │
│   Subnets ALB (AZ1: 10.10.3.0/24 / AZ2: 10.10.4.0/24)                   │
│   ┌──────────────────────────────────────────────────┐                    │
│   │  [Internal ALB]  HTTPS:443 + certificado ACM     │                    │
│   └──────────────────────────┬───────────────────────┘                    │
│                               │                                            │
│   Subnets VPCE (AZ1: 10.10.1.0/24 / AZ2: 10.10.2.0/24)                  │
│   ┌──────────────────────────────────────────────────┐                    │
│   │  [VPC Endpoint S3 Interface]  IPs privadas ENIs  │                    │
│   └──────────────────────────┬───────────────────────┘                    │
└──────────────────────────────┼────────────────────────────────────────────┘
                               │ (AWS backbone)
                               ▼
                    [S3 Bucket]  portal.example.local
                    (acceso solo desde VPCE)
```

---

## Prerrequisitos

Antes de desplegar, asegúrate de tener:

1. **Certificado ACM** importado — generado con `certs/generate-certs.sh` (ver `certs/README-certs.md`).
2. **Conectividad privada** al VPC: Direct Connect, Site-to-Site VPN o Client VPN.
3. **AWS CLI** configurado con permisos suficientes.

> El VPC, subnets, route tables, security groups y bucket S3 son creados automáticamente por el template.
> No se usa Route 53 — la resolución DNS se maneja via `/etc/hosts` (ver Paso 5).

---

## Estructura del repositorio

```
.
├── template.yaml          # CloudFormation — todos los recursos AWS
├── params.json            # Parámetros del stack (editar antes de desplegar)
├── register-targets.sh    # Registra las IPs del VPCE en el Target Group
├── upload-website.sh      # Sube el sitio web al bucket S3
└── website/
    └── index.html         # Página de ejemplo
```

---

## Pasos de despliegue

### 1. Editar parámetros

Abre `params.json` y reemplaza los valores con los tuyos:

| Parámetro | Descripción |
|---|---|
| `DomainName` | FQDN del sitio (ej: `portal.example.local`) |
| `AcmCertificateArn` | ARN del certificado ACM del servidor ALB |
| `AllowedCidr` | CIDR de la red interna que accede al ALB |
| `VpcCidr` | CIDR del VPC (default: `10.10.0.0/16`) |
| `SubnetVpce1Cidr` | Subnet VPCE AZ1 (default: `10.10.1.0/24`) |
| `SubnetVpce2Cidr` | Subnet VPCE AZ2 (default: `10.10.2.0/24`) |
| `SubnetAlb1Cidr` | Subnet ALB AZ1 (default: `10.10.3.0/24`) |
| `SubnetAlb2Cidr` | Subnet ALB AZ2 (default: `10.10.4.0/24`) |
| `SubnetVpnCidr` | Subnet Client VPN (default: `10.10.5.0/24`) |
| `ClientVpnCidr` | Pool de IPs para clientes VPN (default: `10.20.0.0/22`) |
| `ClientVpnServerCertArn` | ARN del certificado ACM del servidor VPN |
| `ClientVpnClientCertArn` | ARN del certificado ACM del cliente VPN |

### 2. Generar e importar los certificados en ACM

El stack necesita **tres certificados** distintos en ACM:

```bash
cd certs/
chmod +x generate-certs.sh
./generate-certs.sh portal.example.local
```

Luego importa cada uno y anota los ARNs:

```bash
# Certificado servidor ALB → AcmCertificateArn
aws acm import-certificate \
  --certificate fileb://certs/output/server.crt \
  --private-key fileb://certs/output/server.key \
  --certificate-chain fileb://certs/output/ca.crt \
  --region us-east-1

# Certificado servidor VPN → ClientVpnServerCertArn
aws acm import-certificate \
  --certificate fileb://certs/output/vpn-server.crt \
  --private-key fileb://certs/output/vpn-server.key \
  --certificate-chain fileb://certs/output/ca.crt \
  --region us-east-1

# Certificado cliente VPN → ClientVpnClientCertArn
aws acm import-certificate \
  --certificate fileb://certs/output/vpn-client.crt \
  --private-key fileb://certs/output/vpn-client.key \
  --certificate-chain fileb://certs/output/ca.crt \
  --region us-east-1
```

Actualiza `params.json` con los tres ARNs obtenidos.

### 3. Desplegar el stack

```bash
aws cloudformation deploy \
  --template-file template.yaml \
  --stack-name internal-static-website \
  --parameter-overrides file://params.json \
  --capabilities CAPABILITY_NAMED_IAM \
  --region us-east-1
```

### 4. Registrar las IPs del VPC Endpoint en el Target Group

El VPC Endpoint Interface crea ENIs con IPs privadas. Estas IPs deben registrarse manualmente en el Target Group del ALB porque CloudFormation no puede resolverlas en tiempo de despliegue.

```bash
chmod +x register-targets.sh
./register-targets.sh internal-static-website us-east-1
```

> El script obtiene automáticamente las IPs del VPCE y las registra en el Target Group.

### 5. Subir el sitio web al bucket S3

```bash
chmod +x upload-website.sh
./upload-website.sh ./website portal.example.local
```

Reemplaza `portal.example.local` con tu dominio real.

### 6. Generar el perfil .ovpn y conectarte

```bash
ENDPOINT_ID=$(aws cloudformation describe-stacks \
  --stack-name internal-static-website --region us-east-1 \
  --query "Stacks[0].Outputs[?OutputKey=='ClientVpnEndpointId'].OutputValue" \
  --output text)

chmod +x certs/generate-ovpn.sh
./certs/generate-ovpn.sh $ENDPOINT_ID us-east-1
```

Esto genera `certs/output/client-vpn.ovpn` con los certificados embebidos.

Conectarte desde Linux:

```bash
sudo openvpn --config certs/output/client-vpn.ovpn
```

O importa el `.ovpn` en el [cliente oficial de AWS VPN](https://aws.amazon.com/vpn/client-vpn-download/).

### 7. Configurar /etc/hosts para resolver el dominio

Una vez conectado a la VPN, obtén la IP del ALB resolviéndola desde dentro del VPC (o desde tu máquina ya conectada):

```bash
dig +short <alb-dns-name>
# Ejemplo de salida: 10.10.3.45
```

Agrega la entrada en cada equipo cliente:

**Linux / macOS:**

```bash
sudo nano /etc/hosts
# Agrega:
10.10.3.45   portal.example.local
```

**Windows** — edita como Administrador:
```
C:\Windows\System32\drivers\etc\hosts
# Agrega:
10.10.3.45   portal.example.local
```

> Con `SplitTunnel: true` solo el tráfico al VPC va por la VPN, el resto sigue por tu conexión normal.

### 8. Verificar el Target Group

En la consola de AWS, navega a **EC2 → Target Groups** y confirma que los targets aparecen como `healthy`.

> Los health checks usan HTTP:80 con códigos de éxito `200,307,405` porque S3 REST API devuelve 405 para requests sin host header válido.

### 9. Probar el acceso

Con la VPN activa:

```bash
curl -v https://portal.example.local
```

---

## Recursos creados por el template

| Recurso | Tipo | Descripción |
|---|---|---|
| `Vpc` | `AWS::EC2::VPC` | VPC con DNS habilitado |
| `SubnetVpce1/2` | `AWS::EC2::Subnet` | 2 subnets privadas para el VPC Endpoint (AZ1 y AZ2) |
| `SubnetAlb1/2` | `AWS::EC2::Subnet` | 2 subnets privadas para el ALB (AZ1 y AZ2) |
| `RouteTableVpce/Alb` | `AWS::EC2::RouteTable` | Route tables privadas (sin IGW) |
| `S3Bucket` | `AWS::S3::Bucket` | Bucket con nombre = dominio, acceso público bloqueado |
| `S3BucketPolicy` | `AWS::S3::BucketPolicy` | Permite acceso solo desde el VPCE |
| `S3VpcEndpoint` | `AWS::EC2::VPCEndpoint` | Interface endpoint para S3 en subnets VPCE |
| `SgVpcEndpoint` | `AWS::EC2::SecurityGroup` | SG del VPCE — permite tráfico desde el ALB |
| `SgAlb` | `AWS::EC2::SecurityGroup` | SG del ALB — permite HTTPS desde la red interna |
| `InternalAlb` | `AWS::ElasticLoadBalancingV2::LoadBalancer` | ALB interno en subnets ALB |
| `AlbTargetGroup` | `AWS::ElasticLoadBalancingV2::TargetGroup` | Target group tipo IP apuntando al VPCE |
| `AlbListenerHttps` | `AWS::ElasticLoadBalancingV2::Listener` | Listener HTTPS:443 con certificado ACM |
| `AlbListenerRuleTrailingSlash` | `AWS::ElasticLoadBalancingV2::ListenerRule` | Redirect `*/` → `/index.html` |
| `SubnetVpn` | `AWS::EC2::Subnet` | Subnet privada para el Client VPN endpoint |
| `SgClientVpn` | `AWS::EC2::SecurityGroup` | SG del Client VPN |
| `ClientVpnEndpoint` | `AWS::EC2::ClientVpnEndpoint` | Client VPN con mutual TLS, split tunnel |
| `ClientVpnNetworkAssoc` | `AWS::EC2::ClientVpnTargetNetworkAssociation` | Asociación del endpoint a la subnet VPN |
| `ClientVpnAuthRule` | `AWS::EC2::ClientVpnAuthorizationRule` | Autoriza acceso al CIDR del VPC |

---

## Limpieza

Ejecuta los pasos en este orden para no dejar recursos huérfanos.

### 1. Vaciar el bucket S3

CloudFormation no puede eliminar un bucket con contenido:

```bash
aws s3 rm s3://portal.example.local --recursive
```

### 2. Eliminar el stack de CloudFormation

```bash
aws cloudformation delete-stack \
  --stack-name internal-static-website \
  --region us-east-1
```

Espera a que el stack termine de eliminarse antes del siguiente paso (los certificados no se pueden borrar mientras el Client VPN los esté usando):

```bash
aws cloudformation wait stack-delete-complete \
  --stack-name internal-static-website \
  --region us-east-1
```

### 3. Eliminar certificados y limpiar el sistema

```bash
chmod +x certs/cleanup-certs.sh
sudo ./certs/cleanup-certs.sh internal-static-website us-east-1
```

El script hace todo automáticamente:
- Elimina la CA del store del sistema Linux (`update-ca-certificates`)
- Lee los ARNs de los 3 certificados directamente desde los parámetros del stack
- Elimina los 3 certificados de ACM (ALB, servidor VPN, cliente VPN)
- Borra el directorio `certs/output/` con todos los archivos generados
- Muestra los comandos exactos para limpiar `/etc/hosts` y la CA en Windows/Firefox

---

## Consideraciones de seguridad

- El bucket S3 tiene **acceso público completamente bloqueado**. Solo el VPC Endpoint puede acceder.
- El ALB solo acepta tráfico HTTPS desde el CIDR interno definido en `AllowedCidr`.
- El VPC Endpoint solo acepta tráfico desde el security group del ALB.
- No se expone ningún recurso a internet.
- El certificado TLS es gestionado por ACM — sin gestión manual de certificados.

---

## Notas adicionales

- **DNS privado del VPCE deshabilitado** (`PrivateDnsEnabled: false`): el ALB resuelve S3 usando el endpoint DNS regional estándar, lo que permite que el SNI del host header coincida con el bucket name.
- **Trailing slash redirect**: la regla de listener redirige `*/` a `/#{path}index.html` para evitar que S3 devuelva listados XML.
- Si necesitas autenticación, puedes integrar **AWS Verified Access** o los mecanismos de autenticación nativos del ALB (OIDC, Cognito).
- Para múltiples sitios, puedes reutilizar el mismo ALB y VPCE agregando listener rules adicionales por host header.
