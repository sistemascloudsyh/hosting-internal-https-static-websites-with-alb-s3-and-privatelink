# Certificado privado para portal.example.local

Para dominios internos `.local` no existe una CA pública que los firme, así que
la solución es crear tu propia CA privada, firmar el certificado con ella, e
importar esa CA como "de confianza" en los equipos que acceden al portal.

---

## Recomendación: importar la CA en el sistema operativo

Importar la CA a nivel de OS es mejor que hacerlo solo en el navegador porque:
- Funciona en Chrome, Firefox, Edge, curl, wget y cualquier herramienta CLI.
- Se hace una sola vez por equipo.
- Firefox en Linux usa el store del sistema si se configura correctamente (ver abajo).

---

## Paso 1: Generar la CA y el certificado

Requiere `openssl` instalado.

```bash
cd certs/
chmod +x generate-certs.sh
./generate-certs.sh portal.example.local
```

Esto genera en `certs/output/`:

| Archivo | Uso |
|---|---|
| `ca.crt` | CA raíz — importar en OS/browser de cada equipo cliente |
| `ca.key` | Clave privada de la CA — guardar seguro, nunca compartir |
| `server.crt` | Certificado del servidor — subir a ACM |
| `server.key` | Clave privada del servidor — subir a ACM |

---

## Paso 2: Importar el certificado en ACM

```bash
aws acm import-certificate \
  --certificate fileb://certs/output/server.crt \
  --private-key fileb://certs/output/server.key \
  --certificate-chain fileb://certs/output/ca.crt \
  --region us-east-1
```

Copia el ARN que devuelve el comando y úsalo en `params.json` como `AcmCertificateArn`.

---

## Paso 3: Confiar en la CA — Linux Ubuntu (recomendado)

Importar a nivel de sistema operativo. Funciona para todos los browsers y CLI.

```bash
cd certs/
chmod +x trust-ca.sh
sudo ./trust-ca.sh
```

O manualmente:

```bash
sudo cp certs/output/ca.crt /usr/local/share/ca-certificates/myorg-internal-ca.crt
sudo update-ca-certificates
```

Verifica:

```bash
curl -v https://portal.example.local
# Debe mostrar: SSL certificate verify ok
```

### Firefox en Linux (caso especial)

Firefox tiene su propio store de certificados. Tienes dos opciones:

**Opción A — Política de empresa (recomendada, una sola vez):**

```bash
# Instalar política para que Firefox use el store del sistema
sudo apt install -y firefox-esr   # si usas ESR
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

Reinicia Firefox. A partir de ahí usa el store del sistema automáticamente.

**Opción B — Importar manualmente en Firefox:**

1. Abre Firefox → `about:preferences#privacy`
2. Baja hasta "Certificados" → clic en "Ver certificados..."
3. Pestaña "Autoridades" → "Importar..."
4. Selecciona `certs/output/ca.crt`
5. Marca "Confiar en esta CA para identificar sitios web"
6. Aceptar y reiniciar Firefox

---

## Paso 4: Confiar en la CA — Windows

1. Abre el archivo `ca.crt` con doble clic
2. Clic en "Instalar certificado..."
3. Selecciona "Equipo local" → Siguiente
4. Selecciona "Colocar todos los certificados en el siguiente almacén"
5. Clic en "Examinar" → selecciona "Entidades de certificación raíz de confianza"
6. Siguiente → Finalizar → Sí (confirmación de seguridad)
7. Reinicia el navegador

O por PowerShell (como Administrador):

```powershell
Import-Certificate `
  -FilePath "C:\ruta\a\ca.crt" `
  -CertStoreLocation Cert:\LocalMachine\Root
```

---

## Paso 5: Actualizar /etc/hosts (o equivalente en Windows)

Mientras no tengas DNS privado configurado, agrega una entrada manual para
que `portal.example.local` resuelva al DNS del ALB o a una IP interna.

### Linux / macOS

```bash
sudo nano /etc/hosts
```

Agrega al final:

```
# Portal interno
10.10.X.X   portal.example.local
```

> Reemplaza `10.10.X.X` con la IP privada del ALB (visible en los Outputs del stack
> o en la consola EC2 → Load Balancers).

### Windows

Abre Notepad como Administrador y edita:

```
C:\Windows\System32\drivers\etc\hosts
```

Agrega al final:

```
# Portal interno
10.10.X.X   portal.example.local
```

Guarda el archivo. No necesitas reiniciar.

Verifica en Windows:

```powershell
Resolve-DnsName portal.example.local
# o
ping portal.example.local
```

---

## Verificación final

Desde cualquier equipo con la CA importada y el hosts actualizado:

```bash
# Linux/macOS
curl -v https://portal.example.local

# Windows PowerShell
Invoke-WebRequest https://portal.example.local
```

Debes ver el contenido del `index.html` sin advertencias de certificado.

---

## Notas de seguridad

- `ca.key` es la clave maestra de tu CA. Guárdala fuera del repositorio (no la subas a git).
- Agrega `certs/output/` a tu `.gitignore`.
- El certificado del servidor tiene validez de 825 días (~2 años), que es el máximo
  aceptado por browsers modernos. Renuévalo antes de que expire con el mismo script.

---

## Limpieza

### Script automático (Linux)

```bash
# Obtén el ARN del certificado en ACM si no lo tienes anotado
aws acm list-certificates --region us-east-1

# Ejecuta la limpieza
cd certs/
chmod +x cleanup-certs.sh
sudo ./cleanup-certs.sh arn:aws:acm:us-east-1:123456789012:certificate/xxxx us-east-1
```

El script hace tres cosas:
1. Elimina la CA del store del sistema y ejecuta `update-ca-certificates`
2. Elimina el certificado importado en ACM
3. Borra el directorio `certs/output/` con todos los archivos generados

### Limpieza manual en Windows

1. Abre `certmgr.msc` (Win + R → `certmgr.msc`)
2. Navega a "Entidades de certificación raíz de confianza" → "Certificados"
3. Busca "MyOrg Internal CA", clic derecho → Eliminar
4. Confirma la eliminación

O por PowerShell (como Administrador):

```powershell
Get-ChildItem Cert:\LocalMachine\Root | Where-Object { $_.Subject -like "*MyOrg Internal CA*" } | Remove-Item
```

### Limpieza en Firefox (si importaste manualmente)

1. `about:preferences#privacy` → "Ver certificados..."
2. Pestaña "Autoridades" → busca "MyOrg Internal CA"
3. Selecciona → "Eliminar o no confiar" → Aceptar

### Limpiar /etc/hosts

**Linux/macOS:**

```bash
sudo sed -i '/portal\.example\.local/d' /etc/hosts
```

**Windows (PowerShell como Administrador):**

```powershell
(Get-Content C:\Windows\System32\drivers\etc\hosts) |
  Where-Object { $_ -notmatch 'portal\.example\.local' } |
  Set-Content C:\Windows\System32\drivers\etc\hosts
```
