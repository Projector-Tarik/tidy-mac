#!/bin/bash
# Один раз на Маке, где собирается Tidy: создаёт постоянный самоподписанный сертификат «Tidy Signing»
# и кладёт его в связку ключей «вход». Все сборки, подписанные им, macOS считает одной и той же программой,
# поэтому выданные разрешения (Полный доступ к диску, Фото) не слетают после обновления.
# Резервная копия (p12 + пароль) — в ~/Claude/TidySigning. Её нельзя выкладывать в интернет.
set -euo pipefail
NAME="Tidy Signing"
if security find-certificate -c "$NAME" >/dev/null 2>&1; then
  echo "Сертификат «$NAME» уже есть."; security find-identity -v -p codesigning | grep "$NAME" || security find-identity -p codesigning | grep "$NAME" || true
  exit 0
fi
DIR="$HOME/Claude/TidySigning"
mkdir -p "$DIR"; chmod 700 "$DIR"
cd "$DIR"
cat > cert.cnf <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 7300 -config cert.cnf
PASS="$(openssl rand -hex 16)"
echo "$PASS" > p12-password.txt; chmod 600 p12-password.txt key.pem
# -legacy нужен для OpenSSL 3, иначе связка ключей macOS не прочитает p12
openssl pkcs12 -export -inkey key.pem -in cert.pem -name "$NAME" -out TidySigning.p12 -passout "pass:$PASS" -legacy 2>/dev/null \
  || openssl pkcs12 -export -inkey key.pem -in cert.pem -name "$NAME" -out TidySigning.p12 -passout "pass:$PASS"
security import TidySigning.p12 -k "$HOME/Library/Keychains/login.keychain-db" -P "$PASS" -T /usr/bin/codesign
rm -f key.pem
echo "Готово. Сертификат «$NAME» в связке ключей, резервная копия: $DIR/TidySigning.p12"
