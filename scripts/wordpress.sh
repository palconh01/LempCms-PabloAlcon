#!/usr/bin/env bash
# =====================================================================
# wordpress.sh - Instala y configura WordPress con WP-CLI
# =====================================================================
set -euo pipefail

WP_PATH=/var/www/wordpress
WP="wp --allow-root --path=${WP_PATH}"   # WP-CLI se ejecuta como root en el aprovisionamiento

# Variables obligatorias
: "${SITE_URL:?}" "${SITE_TITLE:?}" "${DB_NAME:?}" "${DB_USER:?}" "${DB_PASS:?}"
: "${WP_ADMIN_USER:?}" "${WP_ADMIN_PASS:?}" "${WP_ADMIN_EMAIL:?}"
: "${WP_EDITOR_USER:?}" "${WP_EDITOR_PASS:?}" "${WP_EDITOR_EMAIL:?}"
: "${WP_AUTHOR_USER:?}" "${WP_AUTHOR_PASS:?}" "${WP_AUTHOR_EMAIL:?}"
: "${WP_CONTRIB_USER:?}" "${WP_CONTRIB_PASS:?}" "${WP_CONTRIB_EMAIL:?}"

# El administrador no puede llamarse "admin"
if [ "${WP_ADMIN_USER}" = "admin" ]; then
  echo "ERROR: el usuario administrador no puede llamarse admin" >&2
  exit 1
fi

echo "==> [1/8] Instalando WP-CLI"
if [ ! -x /usr/local/bin/wp ]; then
  curl -fsSL -o /usr/local/bin/wp \
    https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar
  chmod +x /usr/local/bin/wp
fi
# Sin tuberías: así pipefail no puede provocar un falso error
wp --version --allow-root

echo "==> [2/8] Descargando WordPress en español"
mkdir -p "${WP_PATH}"
if [ ! -f "${WP_PATH}/wp-load.php" ]; then
  if ! $WP core download --locale=es_ES; then
    echo "==> WP-CLI no ha podido resolver es_ES; uso el paquete oficial de es.wordpress.org"
    curl -fsSL -o /tmp/wordpress-es.tar.gz https://es.wordpress.org/latest-es_ES.tar.gz
    tar -xzf /tmp/wordpress-es.tar.gz -C "${WP_PATH}" --strip-components=1
    rm -f /tmp/wordpress-es.tar.gz
  fi
fi

echo "==> [3/8] Creando wp-config.php"
if [ ! -f "${WP_PATH}/wp-config.php" ]; then
  $WP config create --dbname="${DB_NAME}" --dbuser="${DB_USER}" \
    --dbpass="${DB_PASS}" --dbhost=localhost --dbcharset=utf8mb4
fi
# Panel de administración siempre por HTTPS
$WP config set FORCE_SSL_ADMIN true --raw

echo "==> [4/8] Instalando WordPress (sin asistente del navegador)"
if ! $WP core is-installed; then
  # La URL ya es la HTTPS final, así evitamos contenido mixto
  $WP core install --url="${SITE_URL}" --title="${SITE_TITLE}" \
    --admin_user="${WP_ADMIN_USER}" --admin_password="${WP_ADMIN_PASS}" \
    --admin_email="${WP_ADMIN_EMAIL}" --skip-email
fi
$WP language core install es_ES --activate || $WP site switch-language es_ES
$WP option update timezone_string "Europe/Madrid"
$WP option update blogdescription "${SITE_DESCRIPTION:-Sitio WordPress}"
$WP option update date_format "d/m/Y"
$WP option update time_format "H:i"
$WP option update start_of_week 1

echo "==> [5/8] Enlaces permanentes con el nombre de la entrada"
$WP rewrite structure '/%postname%/'
$WP rewrite flush

echo "==> [6/8] Tema y plugins"
# Tema distinto del que trae por defecto (solo se instala si falta)
$WP theme is-installed astra || $WP theme install astra
$WP theme activate astra

# Plugins: classic-editor (se descarga) y akismet (ya viene con WordPress).
# Se evita Contact Form 7 porque su última versión exige PHP 8.3 y Debian 12 trae 8.2.
$WP plugin is-installed classic-editor || $WP plugin install classic-editor
$WP plugin activate classic-editor akismet
$WP plugin delete hello 2>/dev/null || true # Eliminamos el plugin de ejemplo

echo "==> [7/8] Usuarios adicionales (editor, autor y colaborador)"
crear_usuario() {   # uso: crear_usuario login email rol contraseña
  if ! $WP user get "$1" >/dev/null 2>&1; then
    $WP user create "$1" "$2" --role="$3" --user_pass="$4"
  fi
}
crear_usuario "${WP_EDITOR_USER}"  "${WP_EDITOR_EMAIL}"  editor      "${WP_EDITOR_PASS}"
crear_usuario "${WP_AUTHOR_USER}"  "${WP_AUTHOR_EMAIL}"  author      "${WP_AUTHOR_PASS}"
crear_usuario "${WP_CONTRIB_USER}" "${WP_CONTRIB_EMAIL}" contributor "${WP_CONTRIB_PASS}"

echo "==> [8/8] Contenido inicial: una página y dos entradas"
if ! $WP option get contenido_inicial >/dev/null 2>&1; then
  # Quitamos el contenido de ejemplo de WordPress
  $WP post delete 1 2 --force 2>/dev/null || true
  ADMIN_ID=$($WP user get "${WP_ADMIN_USER}" --field=ID)

  $WP post create --post_type=page --post_status=publish --post_author="${ADMIN_ID}" \
    --post_title="Sobre mí" \
    --post_content="Esta página la ha creado el script de aprovisionamiento con WP-CLI."

  $WP post create --post_status=publish --post_author="${ADMIN_ID}" \
    --post_title="Mi primera entrada" \
    --post_content="Bienvenido a mi sitio WordPress desplegado con Vagrant."

  $WP post create --post_status=publish --post_author="${ADMIN_ID}" \
    --post_title="Segunda entrada: LEMP y HTTPS" \
    --post_content="Nginx, PHP-FPM y MariaDB sirven este sitio por HTTPS con HTTP/2."

  $WP option add contenido_inicial 1   # Marca para no duplicar contenido si se reaprovisiona
fi

echo "==> Ajustando propietario y permisos"
chown -R www-data:www-data "${WP_PATH}"
find "${WP_PATH}" -type d -exec chmod 755 {} \;
find "${WP_PATH}" -type f -exec chmod 644 {} \;
chmod 640 "${WP_PATH}/wp-config.php"

echo "==> WordPress instalado en ${SITE_URL}"