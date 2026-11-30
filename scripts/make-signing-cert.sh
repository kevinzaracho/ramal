#!/bin/bash
# Crea, una sola vez, un certificado de firma propio en el llavero de inicio de sesión.
#
# Con la firma «ad hoc» cada build es una app nueva para macOS y vuelve a pedir permiso
# para leer el Escritorio. Firmando siempre con el mismo certificado, macOS la reconoce
# y el permiso queda. El certificado no sirve para nada más: solo esta Mac lo conoce.
#
# Para borrarlo: Acceso a Llaveros → Inicio de sesión → Mis certificados → «SimpleGit (firma local)».
set -euo pipefail

NAME="SimpleGit (firma local)"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    echo "✓ Ya existe el certificado «$NAME»"
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

# El openssl del sistema (LibreSSL) arma un .p12 que `security import` sabe leer.
OPENSSL=/usr/bin/openssl
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 -sha256 \
    -config "$TMP/cert.cnf" -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null

# Contraseña de un solo uso para el .p12 temporal (se borra al terminar).
P12_PASS="$(uuidgen)"
"$OPENSSL" pkcs12 -export -name "$NAME" -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -out "$TMP/cert.p12" -passout "pass:$P12_PASS"

# -T: codesign puede usar la clave sin preguntar cada vez.
security import "$TMP/cert.p12" -k "$KEYCHAIN" -f pkcs12 -P "$P12_PASS" -T /usr/bin/codesign >/dev/null
echo "✓ Certificado «$NAME» creado en el llavero de inicio de sesión"
