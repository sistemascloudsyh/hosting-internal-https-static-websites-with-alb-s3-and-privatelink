# Internal HTTPS Static Website — ALB + S3 + PrivateLink

Solución para alojar un sitio web estático privado con HTTPS personalizado, sin exponer nada a internet.  
Basada en: [AWS Blog — Hosting Internal HTTPS Static Websites with ALB, S3, and PrivateLink](https://aws.amazon.com/es/blogs/networking-and-content-delivery/hosting-internal-https-static-websites-with-alb-s3-and-privatelink/)

---

## Arquitectura

```
Usuarios internos / On-premises
        │  (Direct Connect / Site-to-Site VPN / Client VPN)
        ▼
  [Route 53 PHZ]  portal.example.com → ALB DNS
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
                    [S3 Bucket]  portal.example.com
                    (acceso solo desde VPCE)
```

---

## Prerrequisitos

Antes de desplegar, asegúrate de tener:

1. **Certificado ACM** importado o emitido en la región destino, para el dominio `portal.example.com`.
2. **Conectividad privada** al VPC: Direct Connect, Site-to-Site VPN o Client VPN (para enrutar tráfico hacia las subnets del ALB).
3. **Hosted Zone privada** en Route 53 para tu dominio.
4. **AWS CLI** configurado con permisos suficientes (`AdministratorAccess` o política equivalente).

> El VPC, subnets, route tables, security groups y bucket S3 son creados automáticamente por el template.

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
| `DomainName` | FQDN del sitio (ej: `portal.example.com`) |
| `AcmCertificateArn` | ARN del certificado ACM |
| `AllowedCidr` | CIDR de la red interna que accede al ALB |
| `HostedZoneId` | ID de la Hosted Zone privada de Route 53 |
| `VpcCidr` | CIDR del VPC (default: `10.10.0.0/16`) |
| `SubnetVpce1Cidr` | Subnet VPCE AZ1 (default: `10.10.1.0/24`) |
| `SubnetVpce2Cidr` | Subnet VPCE AZ2 (default: `10.10.2.0/24`) |
| `SubnetAlb1Cidr` | Subnet ALB AZ1 (default: `10.10.3.0/24`) |
| `SubnetAlb2Cidr` | Subnet ALB AZ2 (default: `10.10.4.0/24`) |

### 2. Desplegar el stack

```bash
aws cloudformation deploy \
  --template-file template.yaml \
  --stack-name internal-static-website \
  --parameter-overrides file://params.json \
  --capabilities CAPABILITY_NAMED_IAM \
  --region us-east-1
```

### 3. Registrar las IPs del VPC Endpoint en el Target Group

El VPC Endpoint Interface crea ENIs con IPs privadas. Estas IPs deben registrarse manualmente en el Target Group del ALB porque CloudFormation no puede resolverlas en tiempo de despliegue.

```bash
chmod +x register-targets.sh
./register-targets.sh internal-static-website us-east-1
```

> El script obtiene automáticamente las IPs del VPCE y las registra en el Target Group.

### 4. Subir el sitio web al bucket S3

```bash
chmod +x upload-website.sh
./upload-website.sh ./website portal.example.com
```

Reemplaza `portal.example.com` con tu dominio real.

### 5. Verificar el Target Group

En la consola de AWS, navega a **EC2 → Target Groups** y confirma que los targets aparecen como `healthy`.

> Los health checks usan HTTP:80 con códigos de éxito `200,307,405` porque S3 REST API devuelve 405 para requests sin host header válido.

### 6. Probar el acceso

Desde un recurso con acceso privado al VPC (EC2, instancia on-premises, etc.):

```bash
curl -v https://portal.example.com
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
| `Route53AliasRecord` | `AWS::Route53::RecordSet` | Alias A record privado → ALB |

---

## Limpieza

Para eliminar todos los recursos:

```bash
# 1. Vaciar el bucket S3 primero (CloudFormation no puede eliminar buckets con contenido)
aws s3 rm s3://portal.example.com --recursive

# 2. Eliminar el stack
aws cloudformation delete-stack \
  --stack-name internal-static-website \
  --region us-east-1
```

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
