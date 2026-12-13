#!/usr/bin/env bash
# =====================================================================
# https.sh - HTTPS en Nginx con certificado autofirmado, HTTP/2 y
#            redirección de HTTP a HTTPS respetando los puertos mapeados
# =====================================================================
set -euo pipefail

: "${SITE_URL:?Falta SITE_URL}"
PHP_VER=$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')
SSL_DIR=/etc/nginx/ssl

echo "==> [1/3] Generando certificado autofirmado (CN=localhost + SAN)"
mkdir -p "${SSL_DIR}"
if [ ! -f "${SSL_DIR}/localhost.crt" ]; then
  openssl req -x509 -nodes -newkey rsa:2048 -sha256 -days 365 \
    -keyout "${SSL_DIR}/localhost.key" \
    -out    "${SSL_DIR}/localhost.crt" \
    -subj "/C=ES/O=Practica LEMP/CN=localhost" \
    -addext "subjectAltName=DNS:localhost,DNS:lemppablo.local,IP:127.0.0.1" \
    -addext "basicConstraints=CA:FALSE"
  chmod 600 "${SSL_DIR}/localhost.key"
fi

echo "==> [2/3] Configurando el sitio de Nginx"
# Heredoc entrecomillado: Bash no toca las variables de Nginx.
# Los marcadores __X__ se sustituyen después con sed.
cat > /etc/nginx/sites-available/wordpress <<'EOF'
# --- HTTP (puerto 80 de la máquina = 8080 del anfitrión) ---
# Redirige a la URL HTTPS pública, que usa el puerto 8443 del anfitrión.
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name localhost;
    return 301 __SITE_URL__$request_uri;
}

# --- HTTPS con HTTP/2 (puerto 443 de la máquina = 8443 del anfitrión) ---
server {
    listen 443 ssl http2 default_server;
    listen [::]:443 ssl http2 default_server;
    server_name localhost;

    root /var/www/wordpress;
    index index.php;

    ssl_certificate     __SSL_DIR__/localhost.crt;
    ssl_certificate_key __SSL_DIR__/localhost.key;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_session_cache shared:SSL:10m;
    ssl_session_timeout 1d;

    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;

    # Reglas de refuerzo (las crea hardening.sh; si no existen, no pasa nada)
    include /etc/nginx/snippets/wp-hardening-*.conf;

    location / {
        try_files $uri $uri/ /index.php?$args;
    }

    location ~ \.php$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:/run/php/php__PHP_VER__-fpm.sock;
    }
}
EOF
sed -i -e "s|__SITE_URL__|${SITE_URL}|" \
       -e "s|__SSL_DIR__|${SSL_DIR}|g" \
       -e "s|__PHP_VER__|${PHP_VER}|" /etc/nginx/sites-available/wordpress

echo "==> [3/3] Validando y recargando Nginx"
nginx -t
systemctl reload nginx

echo "==> Comprobaciones rápidas"
echo -n "HTTP  -> "; curl -sI http://localhost | grep -iE '^(HTTP|Location)' | tr '\r\n' ' ' || true; echo
echo -n "HTTPS -> "; curl -skI --http2 https://localhost | grep -i '^HTTP' || true