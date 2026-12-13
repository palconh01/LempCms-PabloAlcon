#!/usr/bin/env bash
# =====================================================================
# lemp.sh - Instala y configura la pila LEMP
#   Nginx + PHP-FPM + MariaDB, preparada para WordPress
# =====================================================================
set -euo pipefail                      # Parar ante cualquier error
export DEBIAN_FRONTEND=noninteractive  # Evita preguntas durante la instalación

# Comprobamos que llegan las variables necesarias
: "${DB_NAME:?Falta DB_NAME}" "${DB_USER:?Falta DB_USER}" "${DB_PASS:?Falta DB_PASS}"

echo "==> [1/6] Actualizando índices de paquetes"
apt-get update -y

echo "==> [2/6] Instalando Nginx, PHP-FPM y MariaDB"
apt-get install -y nginx mariadb-server \
  php-fpm php-cli php-mysql php-curl php-gd php-intl php-mbstring \
  php-soap php-xml php-zip php-imagick php-bcmath \
  curl unzip ca-certificates openssl

# Versión de PHP instalada (en Debian 12 es 8.2)
PHP_VER=$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')

echo "==> [3/6] Configurando PHP (subida de ficheros de 64 MB)"
cat > "/etc/php/${PHP_VER}/fpm/conf.d/99-wordpress.ini" <<'EOF'
; Ajustes para WordPress
upload_max_filesize = 64M
post_max_size = 64M
memory_limit = 256M
max_execution_time = 300
; No revelar la versión de PHP en las cabeceras
expose_php = Off
EOF

echo "==> [4/6] Configurando MariaDB (solo accesible en local)"
cat > /etc/mysql/mariadb.conf.d/99-local.cnf <<'EOF'
[mysqld]
bind-address = 127.0.0.1
EOF
systemctl enable --now mariadb
systemctl restart mariadb

# Base de datos y usuario con permisos solo sobre esa base de datos.
# Limpieza equivalente a mariadb-secure-installation.
mariadb <<SQL
DROP DATABASE IF EXISTS test;
DELETE FROM mysql.global_priv WHERE User='';
CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost';
FLUSH PRIVILEGES;
SQL

echo "==> [5/6] Configurando Nginx (subida de 64 MB y sitio inicial)"
cat > /etc/nginx/conf.d/00-uploads.conf <<'EOF'
client_max_body_size 64M;
EOF

mkdir -p /var/www/wordpress
rm -f /etc/nginx/sites-enabled/default

# Heredoc entrecomillado ('EOF'): Bash no expande $uri ni $args.
# El marcador __PHP_VER__ se sustituye después con sed.
cat > /etc/nginx/sites-available/wordpress <<'EOF'
server {
    listen 80 default_server;
    server_name localhost;
    root /var/www/wordpress;
    index index.php;

    location / {
        try_files $uri $uri/ /index.php?$args;
    }
    location ~ \.php$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:/run/php/php__PHP_VER__-fpm.sock;
    }
}
EOF
sed -i "s/__PHP_VER__/${PHP_VER}/" /etc/nginx/sites-available/wordpress
ln -sf /etc/nginx/sites-available/wordpress /etc/nginx/sites-enabled/wordpress

echo "==> [6/6] Activando y reiniciando servicios"
nginx -t
systemctl enable --now nginx "php${PHP_VER}-fpm" mariadb
systemctl restart "php${PHP_VER}-fpm" nginx

echo "==> LEMP listo (PHP ${PHP_VER})"