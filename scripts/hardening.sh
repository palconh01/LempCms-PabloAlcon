#!/usr/bin/env bash
# =====================================================================
# hardening.sh - Refuerzo de seguridad de WordPress y Nginx
# =====================================================================
set -euo pipefail

: "${WP_ADMIN_USER:?Falta WP_ADMIN_USER}"

WP_PATH=/var/www/wordpress
WP="wp --allow-root --path=${WP_PATH}"

echo "==> [1/7] Prohibir la edición de temas y plugins desde el panel"
$WP config set DISALLOW_FILE_EDIT true --raw

echo "==> [2/7] Ocultar la versión de Nginx"
cat > /etc/nginx/conf.d/10-hardening.conf <<'EOF'
server_tokens off;
EOF

echo "==> [3/7] Eliminar ficheros que dan información innecesaria"
rm -f "${WP_PATH}/readme.html" "${WP_PATH}/license.txt" "${WP_PATH}/wp-config-sample.php"

echo "==> [4/7] Ocultar la versión de WordPress y cerrar vías de enumeración (mu-plugin)"
mkdir -p "${WP_PATH}/wp-content/mu-plugins"
cat > "${WP_PATH}/wp-content/mu-plugins/hardening.php" <<'EOF'
<?php
/**
 * Plugin Name: Refuerzo de seguridad
 * Description: Oculta la versión de WordPress y reduce la información expuesta.
 */

// Quitar la etiqueta <meta name="generator"> y el generador de los feeds
remove_action( 'wp_head', 'wp_generator' );
add_filter( 'the_generator', '__return_empty_string' );

// Quitar ?ver=X.Y.Z de las URL de scripts y estilos
function lemp_quitar_version( $src ) {
    return $src ? remove_query_arg( 'ver', $src ) : $src;
}
add_filter( 'style_loader_src', 'lemp_quitar_version', 9999 );
add_filter( 'script_loader_src', 'lemp_quitar_version', 9999 );

// Desactivar XML-RPC
add_filter( 'xmlrpc_enabled', '__return_false' );

// Mensaje de error de login genérico (no revela si el usuario existe)
add_filter( 'login_errors', function () {
    return 'Credenciales incorrectas.';
} );

// Ocultar la lista de usuarios de la API REST a visitantes anónimos
add_filter( 'rest_endpoints', function ( $endpoints ) {
    if ( ! is_user_logged_in() ) {
        unset( $endpoints['/wp/v2/users'] );
        unset( $endpoints['/wp/v2/users/(?P<id>[\d]+)'] );
    }
    return $endpoints;
} );
EOF

echo "==> [5/7] No exponer el nombre de usuario del administrador"
# El feed RSS y los enlaces de autor usan el nombre visible y el "nicename",
# no el login. Los cambiamos para que no coincidan con el usuario de acceso.
$WP user update "${WP_ADMIN_USER}" --display_name="Administrador" --user_nicename="administrador-blog"

echo "==> [6/7] Limitar los intentos de inicio de sesión (plugin)"
$WP plugin is-installed limit-login-attempts-reloaded || $WP plugin install limit-login-attempts-reloaded
$WP plugin activate limit-login-attempts-reloaded

echo "==> [7/7] Reglas de Nginx de refuerzo"
cat > /etc/nginx/snippets/wp-hardening-rules.conf <<'EOF'
# Ficheros informativos: respuesta 404 aunque WordPress los vuelva a crear
location ~* ^/(readme\.html|license\.txt|wp-config-sample\.php)$ { return 404; }

# Ficheros readme/changelog de plugins y temas (revelan versiones)
location ~* ^/wp-content/(plugins|themes)/.*/(readme|changelog)\.(txt|md|html)$ { return 404; }

# XML-RPC cerrado
location = /xmlrpc.php { return 404; }

# Nunca ejecutar PHP desde la carpeta de subidas
location ~* ^/wp-content/uploads/.*\.php$ { deny all; }

# Ficheros ocultos (.git, .env, .htaccess...)
location ~ /\.(?!well-known) { deny all; }

# Enumeración de usuarios: /?author=N y archivos de autor /author/...
if ($query_string ~* "(^|&)author=[0-9]") { return 403; }
location ~ ^/author/ { return 403; }
EOF

nginx -t
systemctl reload nginx

echo "==> Reajustando propietario y permisos"
chown -R www-data:www-data "${WP_PATH}"
find "${WP_PATH}" -type d -exec chmod 755 {} \;
find "${WP_PATH}" -type f -exec chmod 644 {} \;
chmod 640 "${WP_PATH}/wp-config.php"

echo "==> Refuerzo aplicado"