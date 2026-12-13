# Despliegue automatizado de WordPress con pila LEMP, HTTPS y auditoría con WPScan

**Autor:** Pablo
**Módulo:** IAW
**Fecha:** 13/12/2026

---

## Índice

1. Introducción
2. Estructura del proyecto
3. Variables de entorno (`.env` y `.env.example`)
4. El `Vagrantfile`
5. Script `provision/lemp.sh`
6. Script `provision/wordpress.sh`
7. Script `provision/https.sh`
8. Script `provision/audit.sh`
9. Script `provision/hardening.sh`
10. Puesta en marcha y comprobaciones
11. Informe de auditoría con WPScan
12. Problemas encontrados y cómo se resolvieron
13. Conclusiones
14. Bibliografía y uso de herramientas de IA

---

## 1. Introducción

### 1.1 Objetivo

En este proyecto se despliega el CMS WordPress en una única máquina virtual con una pila LEMP (Nginx, PHP-FPM y MariaDB). Todo el despliegue se realiza de forma automática con `vagrant up`, sin ninguna intervención manual. Además, el sitio se sirve por HTTPS, se refuerza su seguridad y se audita con la herramienta WPScan antes y después del refuerzo.

### 1.2 Infraestructura

| Elemento | Valor |
| --- | --- |
| Sistema operativo de la máquina | Debian 12 «bookworm» (box `debian/bookworm64`) |
| Virtualización | VirtualBox, gestionada con Vagrant |
| Nombre de la máquina | `lempPablo` |
| Recursos | 2 GB de memoria RAM y 2 CPU |
| Puerto 8080 del anfitrión | → puerto 80 de la máquina (HTTP) |
| Puerto 8443 del anfitrión | → puerto 443 de la máquina (HTTPS) |
| Acceso | Solo desde el propio equipo (`127.0.0.1`) |

### 1.3 Servicios desplegados

| Servicio | Versión | Función |
| --- | --- | --- |
| Nginx | 1.22 | Servidor web y terminación HTTPS |
| PHP-FPM | 8.2 | Ejecución de PHP |
| MariaDB | 10.11 | Base de datos, accesible solo en local |
| WP-CLI | 3.0 | Instalación y configuración de WordPress por línea de comandos |
| WPScan | 3.8 | Auditoría de seguridad |

### 1.4 Flujo de aprovisionamiento

Vagrant ejecuta seis aprovisionadores, siempre en este orden:

| Orden | Aprovisionador | Script | Qué hace |
| --- | --- | --- | --- |
| 1 | `lemp` | `provision/lemp.sh` | Instala y configura Nginx, PHP-FPM y MariaDB |
| 2 | `wordpress` | `provision/wordpress.sh` | Instala y configura WordPress con WP-CLI |
| 3 | `https` | `provision/https.sh` | Certificado autofirmado, HTTPS, HTTP/2 y redirección |
| 4 | `audit-antes` | `provision/audit.sh antes` | Primer escaneo con WPScan, sin reforzar |
| 5 | `hardening` | `provision/hardening.sh` | Refuerzo de seguridad |
| 6 | `audit-despues` | `provision/audit.sh despues` | Segundo escaneo con WPScan, ya reforzado |

---

## 2. Estructura del proyecto

```
wordpress-lemp/
├── Vagrantfile
├── .env                 
├── .env.example         
├── .gitignore
├── .gitattributes
├── README.md            
├── audit/               
│   ├── wpscan_antes.txt
│   └── wpscan_despues.txt
├── capturas/
└── provision/
    ├── lemp.sh
    ├── wordpress.sh
    ├── https.sh
    ├── audit.sh
    └── hardening.sh
```

## 3. Variables de entorno (`.env` y `.env.example`)

Todas las variables (usuarios, contraseñas, nombre del sitio, etc.) están en un fichero `.env`. En el repositorio solo se sube `.env.example`, con valores de ejemplo y nunca contraseñas reales. El fichero `.env` está excluido con `.gitignore`.

El `Vagrantfile` usa `.env` si existe y, si no, usa `.env.example`. Así, quien clone el repositorio puede ejecutar `vagrant up` sin crear ningún fichero.

Contenido de `.env.example`:

```bash
# ---------- Sitio ----------
SITE_URL=https://localhost:8443
SITE_TITLE=Blog de Pablo
SITE_DESCRIPTION=Sitio WordPress desplegado con Vagrant

# ---------- Base de datos ----------
DB_NAME=wordpress
DB_USER=wpuser
DB_PASS=Cambia_Esta_Clave_01

# ---------- Administrador (no puede llamarse admin) ----------
WP_ADMIN_USER=Pablo_admin
WP_ADMIN_PASS=Cambia_Admin_Clave_02
WP_ADMIN_EMAIL=admin@example.com

# ---------- Usuarios adicionales ----------
WP_EDITOR_USER=editor1
WP_EDITOR_PASS=Cambia_Editor_Clave_03
WP_EDITOR_EMAIL=editor1@example.com

WP_AUTHOR_USER=autor1
WP_AUTHOR_PASS=Cambia_Autor_Clave_04
WP_AUTHOR_EMAIL=autor1@example.com

WP_CONTRIB_USER=colaborador1
WP_CONTRIB_PASS=Cambia_Colab_Clave_05
WP_CONTRIB_EMAIL=colaborador1@example.com

# ---------- WPScan  ----------

WPSCAN_API_TOKEN=
```

Notas sobre las variables:

- Las contraseñas deben evitar comillas, `$` y `\`, porque se insertan en comandos SQL y de shell.
- `WPSCAN_API_TOKEN` va vacío en `.env.example`. El token real solo está en el `.env` local.
- Las variables llegan a los scripts mediante la opción `env:` de cada aprovisionador de Vagrant.

> 
> 
> 
> ![image.png](imagenes/image.png)
> 

---

## 4. El `Vagrantfile`

```ruby
# -*- mode: ruby -*-
# =====================================================================
# Vagrantfile - WordPress sobre LEMP en Debian 12
# Todo el despliegue se realiza con "vagrant up", sin pasos manuales.
# =====================================================================

# ---- Lectura de variables desde .env (o .env.example si no existe) ----
def cargar_env(ruta)
  vars = {}
  File.readlines(ruta, chomp: true).each do |linea|
    linea = linea.strip
    next if linea.empty? || linea.start_with?("#")
    clave, valor = linea.split("=", 2)
    # Quitamos comillas envolventes, si las hubiera
    vars[clave.strip] = valor.to_s.strip.gsub(/\A["']|["']\z/, "")
  end
  vars
end

fichero_env = File.exist?(File.join(__dir__, ".env")) ? ".env" : ".env.example"
puts "==> Usando variables de#{fichero_env}"
VARS = cargar_env(File.join(__dir__, fichero_env))

Vagrant.configure("2") do |config|
  # Imagen base: Debian 12 "bookworm"
  config.vm.box = "debian/bookworm64"
  config.vm.box_check_update = false
  config.vm.boot_timeout = 600

  # Nombre de la máquina en Vagrant y hostname dentro del sistema
  config.vm.define "lempPablo"
  config.vm.hostname = "lempPablo"

  # Puertos mapeados: 8080 -> 80 (HTTP) y 8443 -> 443 (HTTPS)
  # auto_correct: false hace que falle si el puerto está ocupado
  # en lugar de cambiarlo en silencio por otro.
  config.vm.network "forwarded_port", guest: 80,  host: 8080,
                    host_ip: "127.0.0.1", auto_correct: false
  config.vm.network "forwarded_port", guest: 443, host: 8443,
                    host_ip: "127.0.0.1", auto_correct: false

  # Desactivamos la carpeta sincronizada: no la necesitamos y así
  # funciona en cualquier sistema (sin depender de rsync).
  config.vm.synced_folder ".", "/vagrant", disabled: true

  # Recursos de la máquina virtual en VirtualBox
  config.vm.provider "virtualbox" do |vb|
    vb.name   = "lempPablo"
    vb.memory = 2048
    vb.cpus   = 2
  end

  # ---- Aprovisionamiento (se ejecuta en este orden) ----
  config.vm.provision "lemp",       type: "shell", path: "provision/lemp.sh",      env: VARS
  config.vm.provision "wordpress",  type: "shell", path: "provision/wordpress.sh", env: VARS
  config.vm.provision "https",      type: "shell", path: "provision/https.sh",     env: VARS
  config.vm.provision "audit-antes",   type: "shell", path: "provision/audit.sh",
                      args: ["antes"],   env: VARS
  config.vm.provision "hardening",  type: "shell", path: "provision/hardening.sh", env: VARS
  config.vm.provision "audit-despues", type: "shell", path: "provision/audit.sh",
                      args: ["despues"], env: VARS
end
```

### Explicación

| Elemento | Para qué sirve |
| --- | --- |
| `cargar_env` | Lee el fichero de variables y devuelve un diccionario con sus valores |
| `fichero_env` | Elige `.env` si existe y, si no, `.env.example` |
| `config.vm.box` | Imagen base Debian 12 |
| `config.vm.define`, `hostname` y `vb.name` | La máquina se llama `lempPablo` en Vagrant, en el sistema y en VirtualBox |
| `forwarded_port` | Mapea los puertos 8080 y 8443 del anfitrión a los puertos 80 y 443 de la máquina |
| `host_ip: "127.0.0.1"` | El sitio solo es accesible desde el propio equipo |
| `auto_correct: false` | Si el puerto está ocupado, falla en lugar de elegir otro sin avisar |
| `synced_folder ... disabled` | Evita depender de la carpeta compartida (y de rsync en Windows) |
| `env: VARS` | Pasa las variables del `.env` a cada script |

> 
> 
> 
> ![image.png](imagenes/image%201.png)
> 

---

## 5. Script `provision/lemp.sh`

Instala y configura Nginx, PHP-FPM y MariaDB.

```bash
#!/usr/bin/env bash
# =====================================================================
# lemp.sh - Instala y configura la pila LEMP
#   Nginx + PHP-FPM + MariaDB, preparada para WordPress
# =====================================================================
set -euo pipefail                      # Parar ante cualquier error
export DEBIAN_FRONTEND=noninteractive  # Evita preguntas durante la instalación

# Espera hasta 5 minutos si otro proceso (unattended-upgrades) tiene bloqueado apt
echo 'DPkg::Lock::Timeout "300";' > /etc/apt/apt.conf.d/99-lock-timeout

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
CREATE DATABASE IF NOT EXISTS\`${DB_NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON\`${DB_NAME}\`.* TO '${DB_USER}'@'localhost';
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

echo "==> LEMP listo (PHP${PHP_VER})"
```

### Explicación paso a paso

| Paso | Qué hace y por qué |
| --- | --- |
| Cabecera `set -euo pipefail` | `-e` detiene el script ante el primer error, `-u` falla si se usa una variable sin definir y `pipefail` detecta errores dentro de tuberías |
| `DEBIAN_FRONTEND=noninteractive` | Evita que `apt` haga preguntas, imprescindible en un script automático |
| `DPkg::Lock::Timeout "300"` | Hace que `apt-get` espere hasta cinco minutos si las actualizaciones automáticas de Debian tienen bloqueado `apt`, en lugar de fallar |
| `: "${DB_NAME:?...}"` | Aborta con un mensaje claro si falta alguna variable obligatoria |
| `apt-get install` | Instala Nginx, MariaDB, PHP-FPM y las extensiones que necesita WordPress (`mysql`, `curl`, `gd`, `intl`, `mbstring`, `xml`, `zip`, `imagick`…) |
| `PHP_VER=$(php -r ...)` | Obtiene la versión de PHP para no fijar rutas a mano (`/etc/php/8.2/...`) |
| `99-wordpress.ini` | Sube el límite de subida a 64 MB (`upload_max_filesize` y `post_max_size`) y desactiva `expose_php` para no revelar la versión de PHP |
| `99-local.cnf` | `bind-address = 127.0.0.1` hace que MariaDB solo escuche en local |
| Bloque SQL | Crea la base de datos `wordpress` y un usuario con permisos únicamente sobre ella. También elimina la base de datos `test` y los usuarios anónimos |
| `00-uploads.conf` | `client_max_body_size 64M` sube el límite de subida de Nginx. Si faltase, Nginx devolvería el error 413 |
| Sitio de Nginx | Define el sitio inicial. Está en un heredoc entrecomillado para que Bash no intente expandir `$uri` ni `$args`; el marcador `__PHP_VER__` se sustituye después con `sed` |
| `nginx -t` | Valida la configuración antes de reiniciar |
| `systemctl enable --now` | Activa los servicios ahora y en cada arranque |

Estado de Nginx, PHP-FPM y MariaDB

![Estado de Nginx, PHP-FPM y MariaDB](imagenes/705ab21b-15bb-4dae-8c94-090552528e52.png)

Estado de Nginx, PHP-FPM y MariaDB

*Estado de los tres servicios de la pila LEMP: activos y en ejecución.*

Puertos en escucha

![Puertos en escucha](imagenes/ec962b14-ffd4-47fe-86ca-ae59dace3388.png)

Puertos en escucha

*Resultado de `sudo ss -tlnp`: MariaDB solo escucha en `127.0.0.1:3306`.*

---

## 6. Script `provision/wordpress.sh`

Instala WordPress con WP-CLI, sin pasar por el asistente del navegador.

```bash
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
  if !$WP core download --locale=es_ES; then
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
if !$WP core is-installed; then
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
  if !$WP user get "$1" >/dev/null 2>&1; then
    $WP user create "$1" "$2" --role="$3" --user_pass="$4"
  fi
}
crear_usuario "${WP_EDITOR_USER}"  "${WP_EDITOR_EMAIL}"  editor      "${WP_EDITOR_PASS}"
crear_usuario "${WP_AUTHOR_USER}"  "${WP_AUTHOR_EMAIL}"  author      "${WP_AUTHOR_PASS}"
crear_usuario "${WP_CONTRIB_USER}" "${WP_CONTRIB_EMAIL}" contributor "${WP_CONTRIB_PASS}"

echo "==> [8/8] Contenido inicial: una página y dos entradas"
if !$WP option get contenido_inicial >/dev/null 2>&1; then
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

echo "==> WordPress instalado en${SITE_URL}"
```

### Explicación paso a paso

| Paso | Qué hace y por qué |
| --- | --- |
| Comprobación de `admin` | Cumple el requisito de que el administrador no se llame `admin`. Si alguien lo pone en el `.env`, el script se detiene |
| Instalación de WP-CLI | Descarga el fichero `.phar` oficial y lo deja en `/usr/local/bin/wp` |
| `wp core download --locale=es_ES` | Descarga WordPress en español. Si WP-CLI no consigue resolver el idioma, se usa como alternativa el paquete oficial de `es.wordpress.org` |
| `wp config create` | Genera `wp-config.php` con los datos de la base de datos y las claves de seguridad (salts) aleatorias |
| `wp config set FORCE_SSL_ADMIN true --raw` | Obliga a usar HTTPS en el panel de administración. `--raw` escribe `true` sin comillas |
| `wp core install` | Instala WordPress sin el asistente del navegador. La URL ya es la HTTPS definitiva (`https://localhost:8443`), lo que evita el contenido mixto |
| `wp language core install es_ES --activate` | Deja el sitio en español |
| `wp option update timezone_string` | Zona horaria `Europe/Madrid` |
| `wp rewrite structure '/%postname%/'` | Enlaces permanentes con el nombre de la entrada |
| `wp theme install astra --activate` | Instala y activa un tema distinto del que trae WordPress por defecto |
| `wp plugin install` y `activate` | Instala y activa `classic-editor` y `akismet` (dos plugins activos, más los que añade el refuerzo) |
| `crear_usuario` | Función que crea un usuario solo si no existe, de modo que el script se puede repetir sin errores |
| `wp post create` | Crea una página y dos entradas desde el script |
| `chown` y `chmod` | Propietario `www-data`; carpetas con permisos 755, ficheros con 644 y `wp-config.php` con 640 |

Aprovisionador wordpress

![Aprovisionador wordpress](imagenes/c337353c-e8b5-4176-85f8-a10deffcdc2b.png)

Aprovisionador wordpress

*Salida del aprovisionador `wordpress`, terminando con «WordPress instalado en [https://localhost:8443](https://localhost:8443/)». Corresponde a una segunda ejecución: los scripts comprueban lo que ya existe antes de crearlo, por lo que se pueden repetir sin duplicar nada.*

Usuarios de WordPress

![Usuarios de WordPress](imagenes/dd2f9df0-514f-460e-94b4-d7103047682b.png)

Usuarios de WordPress

*Resultado de `wp user list`: administrador distinto de `admin`, editor, autor y colaborador.*

Plugins y temas

![Plugins y temas](imagenes/c5adebf1-8261-4f92-9ed3-b956d22323aa.png)

Plugins y temas

*Resultado de `wp plugin list` y `wp theme list`: plugins activos y tema Astra.*

Zona horaria y enlaces permanentes

![Zona horaria y enlaces permanentes](imagenes/01f31c02-a91d-46d2-a190-90263f34e05a.png)

Zona horaria y enlaces permanentes

*Zona horaria `Europe/Madrid` y enlaces permanentes con el nombre de la entrada.*

Permisos de wp-config.php

![Permisos de wp-config.php](imagenes/13801db7-c350-4440-84cf-0867973e07e3.png)

Permisos de wp-config.php

`*wp-config.php` con permisos 640 y propietario `www-data`.*

---

## 7. Script `provision/https.sh`

Genera el certificado autofirmado y configura Nginx con HTTPS, HTTP/2 y la redirección desde HTTP.

```bash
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
```

### Explicación paso a paso

| Elemento | Qué hace y por qué |
| --- | --- |
| `openssl req -x509 -nodes -newkey rsa:2048` | Crea un certificado autofirmado y su clave privada sin contraseña |
| `-subj "/CN=localhost"` | Nombre común del certificado |
| `subjectAltName=DNS:localhost,...,IP:127.0.0.1` | Nombres alternativos (SAN). Los navegadores actuales validan el SAN y no solo el CN, por lo que el certificado es válido para `localhost` |
| `chmod 600` en la clave | Solo el propietario puede leer la clave privada |
| Primer bloque `server` (puerto 80) | Redirige con un código 301 a `https://localhost:8443/...` |
| `return 301 ${SITE_URL}$request_uri` | La redirección usa la URL pública con el puerto 8443. Si redirigiese a `https://localhost/` (puerto 443), el navegador del anfitrión no encontraría el sitio porque el puerto 443 de la máquina se publica como 8443 |
| `listen 443 ssl http2` | Activa HTTPS y HTTP/2. Debian 12 trae Nginx 1.22, donde la directiva `http2 on;` todavía no existe, por lo que se activa en `listen` |
| `ssl_protocols TLSv1.2 TLSv1.3` | Desactiva los protocolos antiguos e inseguros |
| Cabeceras `add_header` | Añaden protecciones básicas: `nosniff`, `X-Frame-Options` y `Referrer-Policy` |
| `include .../wp-hardening-*.conf` | Punto de enganche para las reglas de refuerzo. Si no hay ficheros que coincidan, Nginx no da error |
| `sed -i ...` | Sustituye los marcadores por los valores reales (URL, ruta del certificado y versión de PHP) |
| `nginx -t` y `reload` | Valida la configuración y la aplica sin cortar el servicio |

Para que WordPress funcione bien con HTTPS, además de esta configuración, `wordpress.sh` instala el sitio directamente con la URL `https://localhost:8443` y activa `FORCE_SSL_ADMIN`. Así los enlaces, las imágenes y el panel de administración usan HTTPS y no hay contenido mixto.

Redirección de HTTP a HTTPS

![Redirección de HTTP a HTTPS](imagenes/2713e695-9c90-4422-b003-953afb2752b7.png)

Redirección de HTTP a HTTPS

*Resultado de `curl.exe -I http://localhost:8080`: código 301 y cabecera `Location: https://localhost:8443/`.*

El `curl.exe` de Windows no incluye soporte para HTTP/2, por lo que esta comprobación se ejecuta con el `curl` de la máquina virtual:

```powershell
vagrant ssh -c "curl -skI --http2 https://localhost/wp-login.php"
```

Respuesta HTTP/2

![Respuesta HTTP/2](imagenes/d2bbbe2a-b505-447e-a3f1-305dc05fa808.png)

Respuesta HTTP/2

*La primera línea es `HTTP/2 200`: Nginx sirve el sitio por HTTP/2. También se ven las cabeceras de seguridad y `server: nginx` sin versión.*

Navegador tras la redirección

![Navegador tras la redirección](imagenes/8451da69-5214-4e11-97b4-af6edb38b1e6.png)

Navegador tras la redirección

*Navegador en `https://localhost:8443` tras la redirección desde `http://localhost:8080`. Aparece el aviso «No es seguro» porque el certificado es autofirmado.*

Nombres alternativos del certificado

![Nombres alternativos del certificado](imagenes/f1c4b291-661c-4c0f-ab68-197b42edbef6.png)

Nombres alternativos del certificado

*Detalle del certificado: nombres alternativos (SAN) `localhost`, `lemppablo.local` y la IP `127.0.0.1`.*

Protocolo h2 en el navegador

![Protocolo h2 en el navegador](imagenes/ae25322e-09bd-407f-8e24-e3992bd72e28.png)

Protocolo h2 en el navegador

*Herramientas de desarrollo (pestaña Red): el documento principal se sirve con el protocolo `h2` (HTTP/2).*

Nginx en los puertos 80 y 443

![Nginx en los puertos 80 y 443](imagenes/011965ae-5a4c-45da-bb85-e48b4a30a85f.png)

Nginx en los puertos 80 y 443

*Resultado de `sudo ss -tlnp`: Nginx escucha en los puertos 80 y 443 y MariaDB solo en local.*

---

## 8. Script `provision/audit.sh`

Instala WPScan y ejecuta un escaneo contra el WordPress de la propia máquina. Se ejecuta dos veces: una antes del refuerzo (`antes`) y otra después (`despues`).

```bash
#!/usr/bin/env bash
# =====================================================================
# audit.sh - Ejecuta WPScan y guarda el resultado
# Uso: audit.sh antes | despues
# =====================================================================
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

FASE="${1:?Uso: audit.sh antes|despues}"
DIR_INFORMES=/home/vagrant/audit

# Localiza el ejecutable de WPScan (PATH o carpetas habituales de gemas)
buscar_wpscan() {
  command -v wpscan 2>/dev/null && return 0
  ls /usr/local/bin/wpscan /var/lib/gems/*/bin/wpscan 2>/dev/null | head -n 1
}

WPSCAN_BIN="$(buscar_wpscan || true)"

if [ -z "${WPSCAN_BIN}" ]; then
  echo "==> Instalando WPScan (puede tardar varios minutos)"
  apt-get update -y
  apt-get install -y ruby ruby-dev build-essential libcurl4-openssl-dev \
    libxml2 libxml2-dev libxslt1-dev zlib1g-dev
  gem install wpscan --no-document
  WPSCAN_BIN="$(buscar_wpscan || true)"
fi

if [ -z "${WPSCAN_BIN}" ]; then
  echo "ERROR: no se encuentra WPScan tras instalarlo" >&2
  exit 1
fi
echo "==> Usando WPScan en${WPSCAN_BIN}"

mkdir -p "${DIR_INFORMES}"
INFORME="${DIR_INFORMES}/wpscan_${FASE}.txt"

TOKEN=()
if [ -n "${WPSCAN_API_TOKEN:-}" ]; then
  TOKEN=(--api-token "${WPSCAN_API_TOKEN}")
fi

echo "==> Ejecutando WPScan (${FASE})"
# --ignore-main-redirect : la web redirige a :8443, que no existe DENTRO de la máquina
# --disable-tls-checks   : el certificado es autofirmado
# "|| true": WPScan devuelve código distinto de 0 si encuentra problemas
"${WPSCAN_BIN}" --url https://localhost/ --disable-tls-checks --ignore-main-redirect \
  --enumerate vp,vt,u,cb,dbe --plugins-detection mixed \
  --no-banner --format cli-no-color "${TOKEN[@]}" \
  -o "${INFORME}" || true

# Aviso (no error) si el escaneo no se ha podido completar
if [ ! -s "${INFORME}" ] || grep -q "Scan Aborted" "${INFORME}"; then
  echo "AVISO: WPScan no ha completado el escaneo. Revisa${INFORME}"
  echo "       (suele faltar WPSCAN_API_TOKEN en el fichero .env)"
fi

chown -R vagrant:vagrant "${DIR_INFORMES}" 2>/dev/null || true
echo "==> Informe guardado en${INFORME}"
```

### Explicación paso a paso

| Elemento | Qué hace y por qué |
| --- | --- |
| `buscar_wpscan` | Localiza el ejecutable de WPScan en el `PATH` o en las carpetas habituales de las gemas de Ruby |
| Instalación | WPScan es una gema de Ruby. Se instalan Ruby y las librerías necesarias para compilar sus dependencias |
| Argumento `antes` o `despues` | Decide el nombre del informe (`wpscan_antes.txt` o `wpscan_despues.txt`) |
| `--ignore-main-redirect` | La web redirige a `https://localhost:8443`, un puerto que no existe dentro de la máquina. Con esta opción, WPScan analiza la URL indicada sin seguir la redirección |
| `--disable-tls-checks` | El certificado es autofirmado y WPScan lo rechazaría |
| `--enumerate vp,vt,u,cb,dbe` | Busca plugins vulnerables, temas vulnerables, usuarios, copias de `wp-config` y volcados de base de datos |
| `--api-token` | Si hay token en el `.env`, WPScan consulta su base de vulnerabilidades |
| `|| true` | WPScan devuelve un código distinto de 0 cuando encuentra problemas, y eso no debe detener el aprovisionamiento |
| Aviso final | Si el escaneo no se completa, avisa sin romper el `vagrant up`, de modo que el despliegue sigue siendo funcional aunque no haya token |

Los informes se guardan en `/home/vagrant/audit/` dentro de la máquina. Para llevarlos al repositorio se usan estos comandos desde la carpeta del proyecto:

```powershell
vagrant ssh -c "cat /home/vagrant/audit/wpscan_antes.txt" | Out-File -Encoding utf8 audit\wpscan_antes.txt
vagrant ssh -c "cat /home/vagrant/audit/wpscan_despues.txt" | Out-File -Encoding utf8 audit\wpscan_despues.txt
```

Salida de vagrant up

![Salida de vagrant up](imagenes/96aefd18-bbd3-4c20-8f73-4e27acb108bd.png)

Salida de vagrant up

*Final de `vagrant up`: se ven los aprovisionadores `audit-antes`, `hardening` y `audit-despues` terminando, con el informe guardado en cada fase.*

Informes de WPScan en la carpeta audit

![Informes de WPScan en la carpeta audit](imagenes/1ff064d3-0114-476b-9299-bd9606de13c1.png)

Informes de WPScan en la carpeta audit

*Carpeta `audit/` del proyecto con los dos informes: `wpscan_antes.txt` y `wpscan_despues.txt`.*

---

## 9. Script `provision/hardening.sh`

Aplica las medidas de refuerzo de seguridad.

```bash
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
```

### Medidas aplicadas y requisito que cubren

| Medida | Requisito del enunciado |
| --- | --- |
| `DISALLOW_FILE_EDIT` en `wp-config.php` | Prohibir la edición de temas y plugins desde el panel |
| `server_tokens off` en Nginx y `expose_php = Off` en PHP | Ocultar la versión de Nginx |
| mu-plugin `hardening.php`: sin `generator`, sin `?ver=` y con los ficheros `readme` bloqueados | Ocultar la versión de WordPress |
| Borrado de `readme.html`, `license.txt` y `wp-config-sample.php`, más respuesta 404 en Nginx | Eliminar los ficheros que dan información innecesaria |
| Plugin *Limit Login Attempts Reloaded* | Limitar los intentos de inicio de sesión |

### Otras medidas adicionales

| Medida | Para qué sirve |
| --- | --- |
| Desactivar XML-RPC (mu-plugin y Nginx) | Evita ataques de fuerza bruta y de amplificación por `xmlrpc.php` |
| Mensaje de error de login genérico | No revela si un usuario existe |
| REST API de usuarios cerrada a visitantes anónimos | Evita listar los usuarios del sitio |
| Bloqueo de `/?author=N` y de `/author/` | Evita descubrir el nombre de usuario por los archivos de autor |
| Cambio del nombre visible y del «nicename» del administrador | El feed RSS y los enlaces de autor ya no muestran el login real |
| Bloqueo de PHP en `wp-content/uploads` | Impide ejecutar código subido por error o de forma maliciosa |
| Bloqueo de ficheros ocultos | Protege ficheros como `.git` o `.env` si llegasen a estar en la ruta web |

Aprovisionador hardening

![Aprovisionador hardening](imagenes/ef266f6d-d8c1-4300-9348-8c47154b152e.png)

Aprovisionador hardening

*Salida del aprovisionador `hardening` (`vagrant provision --provision-with hardening`), terminando con «Refuerzo aplicado».*

---

## 10. Puesta en marcha y comprobaciones

### 10.1 Arranque

Desde la carpeta del proyecto:

```powershell
vagrant up
```

Tarda entre 10 y 20 minutos la primera vez, porque descarga la imagen base, instala paquetes, WordPress y WPScan.

> 
> 
> 
> ![image.png](imagenes/image%202.png)
> 

Final de vagrant up

![Final de vagrant up](imagenes/96aefd18-bbd3-4c20-8f73-4e27acb108bd.png)

Final de vagrant up

*Final de `vagrant up` sin errores.*

### 10.2 Estado de la máquina y nombre del equipo

```powershell
vagrant status
vagrant ssh
hostname
```

> 
> 
> 
> ![image.png](imagenes/image%203.png)
> 

> 
> 
> 
> ![image.png](imagenes/image%204.png)
> 

### 10.3 Servicios y puertos

```bash
systemctl status nginx --no-pager
systemctl status php8.2-fpm --no-pager
systemctl status mariadb --no-pager
sudo ss -tlnp
```

En la salida de `ss` se comprueba que Nginx escucha en los puertos 80 y 443, y que MariaDB solo escucha en `127.0.0.1:3306`.

Servicios activos

![Servicios activos](imagenes/705ab21b-15bb-4dae-8c94-090552528e52.png)

Servicios activos

*Los tres servicios activos y en ejecución.*

Puertos en escucha

![Puertos en escucha](imagenes/011965ae-5a4c-45da-bb85-e48b4a30a85f.png)

Puertos en escucha

*Nginx en los puertos 80 y 443; MariaDB solo en `127.0.0.1:3306`.*

### 10.4 Acceso web desde el anfitrión

```powershell
curl.exe -I http://localhost:8080
vagrant ssh -c "curl -skI --http2 https://localhost/wp-login.php"
```

La comprobación de HTTP/2 se hace con el `curl` de la máquina, porque el `curl.exe` de Windows no soporta esa opción.

En el navegador:

1. `http://localhost:8080` redirige automáticamente a `https://localhost:8443`.
2. El navegador avisa de que el certificado no es de confianza, porque es autofirmado.
3. WordPress se muestra con el título «Blog de Pablo».

Portada de WordPress

![Portada de WordPress](imagenes/8451da69-5214-4e11-97b4-af6edb38b1e6.png)

Portada de WordPress

*Portada de WordPress en `https://localhost:8443` con el título personalizado «Blog de Pablo» y las dos entradas.*

> 
> 
> 
> ![image.png](imagenes/image%205.png)
> 
> ![image.png](imagenes/image%206.png)
> 
> ![image.png](imagenes/image%207.png)
> 

### 10.5 Comprobaciones de WordPress con WP-CLI

```bash
cd /var/www/wordpress
sudo wp --allow-root user list
sudo wp --allow-root plugin list
sudo wp --allow-root theme list
sudo wp --allow-root option get permalink_structure
sudo wp --allow-root option get timezone_string
```

Usuarios

![Usuarios](imagenes/dd2f9df0-514f-460e-94b4-d7103047682b.png)

Usuarios

*Usuarios de WordPress: administrador distinto de `admin`, editor, autor y colaborador.*

Plugins y temas

![Plugins y temas](imagenes/c5adebf1-8261-4f92-9ed3-b956d22323aa.png)

Plugins y temas

*Plugins y tema activos.*

### 10.6 Comprobaciones de seguridad

```bash
curl -sk -o /dev/null -w "%{http_code}\n" https://localhost/readme.html
curl -skI https://localhost | grep -i '^server'
curl -sk https://localhost | grep -ci 'generator'
curl -sk https://localhost | grep -o 'http://[^"]*' | grep -v w3.org
```

Resultados esperados: `404`, una cabecera `server: nginx` sin versión, `0` coincidencias de «generator» y ninguna URL `http://` (sin contenido mixto).

> 
> 
> 
> ![image.png](imagenes/image%208.png)
> 

### 10.7 Panel de administración

1. Entrar como administrador en `https://localhost:8443/wp-admin`. En el menú **Apariencia** ya no aparece el «Editor de archivos del tema» y en **Plugins** ya no aparece el «Editor de archivos de plugins».
2. Abrir `https://localhost:8443/readme.html`, que devuelve un error 404.
3. Entrar con el usuario colaborador en una ventana privada. Solo puede enviar entradas a revisión, no publicarlas.
4. En **Medios → Añadir nuevo**, subir una imagen de más de 2 MB. Funciona gracias al límite de 64 MB configurado en PHP y Nginx.

> 
> 
> 
> ![image.png](imagenes/image%209.png)
> 

> 
> 
> 
> ![image.png](imagenes/image%2010.png)
> 

> 
> 
> 
> ![image.png](imagenes/image%2011.png)
> 

> 
> 
> 
> ![image.png](imagenes/image%2012.png)
> 
> ![image.png](imagenes/image%2013.png)
> 

---

## 11. Informe de auditoría con WPScan

### 11.1 Metodología

Se ejecutó WPScan 3.8 contra el propio sitio, dentro de la máquina, dos veces:

1. **Antes del refuerzo**, justo después de instalar WordPress y configurar HTTPS (informe `audit/wpscan_antes.txt`).
2. **Después del refuerzo**, una vez aplicado `hardening.sh` (informe `audit/wpscan_despues.txt`).

Comando utilizado en ambos casos (el token procede del fichero `.env`):

```bash
wpscan --url https://localhost/ --disable-tls-checks --ignore-main-redirect \
  --enumerate vp,vt,u,cb,dbe --plugins-detection mixed --api-token <token>
```

Los informes completos están en la carpeta `audit/` del repositorio.

> 
> 
> 
> ![image.png](imagenes/image%2014.png)
> 

> 
> 
> 
> ![image.png](imagenes/image%2015.png)
> 

### 11.2 Tabla de hallazgos

> **PENDIENTE (borrar esta nota al terminar):** revisa esta tabla con tus dos informes reales. Deja solo los hallazgos que aparecen en `wpscan_antes.txt` y completa la columna «Resultado después» con lo que muestre `wpscan_despues.txt`. Si algún dato no coincide, corrígelo.
> 

| Hallazgo | Riesgo | Medida aplicada | Resultado después |
| --- | --- | --- | --- |
| Versión de WordPress visible (etiqueta `generator`, feeds y parámetros `?ver=`) | Medio: permite buscar vulnerabilidades de esa versión concreta | mu-plugin que elimina el generador y los `?ver=` | [completar con el informe «después»] |
| `readme.html` y `license.txt` accesibles | Bajo/medio: revelan la versión de WordPress | Ficheros borrados y respuesta 404 en Nginx | 404 al acceder a `/readme.html` |
| Versión de Nginx en la cabecera `Server` | Bajo: revela software y versión | `server_tokens off` | La cabecera solo muestra `nginx` |
| Ficheros `readme.txt` de plugins y temas accesibles | Bajo: revelan versiones | Regla de Nginx que devuelve 404 | [completar con el informe «después»] |
| XML-RPC activo (`xmlrpc.php`) | Medio: facilita fuerza bruta y amplificación de ataques | Desactivado en el mu-plugin y bloqueado en Nginx | [completar con el informe «después»] |
| Usuario administrador enumerable (por autor y por el feed RSS) | Medio: facilita ataques de fuerza bruta al conocer el login | Bloqueo de `?author=N` y `/author/`, REST cerrada y cambio del nombre visible y el «nicename» | [completar con el informe «después»] |
| Edición de ficheros desde el panel | Alto: un administrador comprometido podría inyectar código | `DISALLOW_FILE_EDIT` | Los editores de archivos desaparecen del panel |
| Sin límite de intentos de inicio de sesión | Alto: permite ataques de fuerza bruta | Plugin Limit Login Attempts Reloaded | Bloqueo temporal tras varios intentos fallidos |

---

## 12. Problemas encontrados y cómo se resolvieron

### 12.1 Error `uri: unbound variable` al escribir la configuración de Nginx

- **Síntoma:** el script `lemp.sh` se detenía en el paso 5 con el mensaje `line 63: uri: unbound variable`.
- **Causa:** la configuración de Nginx se escribía con un bloque `heredoc` sin comillas. Bash intentaba expandir `$uri` como si fuera una variable suya y, como el script usa `set -u`, abortaba.
- **Solución:** se usa un `heredoc` entrecomillado (`<<'EOF'`), con el que Bash no expande nada, y un marcador `__PHP_VER__` que se sustituye después con `sed`. El mismo cambio se aplicó en `https.sh`.

### 12.2 Fallo de `wp --info | head` con `pipefail`

- **Síntoma:** `wordpress.sh` terminaba con error justo después de instalar WP-CLI, y WordPress no se descargaba.
- **Causa:** `head -n 5` cierra la tubería antes de que WP-CLI termine de escribir. WP-CLI recibe un error de tubería rota y sale con un código distinto de 0, y `pipefail` lo trata como un fallo del script.
- **Solución:** se sustituyó por `wp --version --allow-root`, que no usa tuberías.

### 12.3 «The requested locale (es_ES) was not found»

- **Síntoma:** `wp core download --locale=es_ES` fallaba y el script se detenía.
- **Causa:** WP-CLI no consiguió resolver el idioma consultando la API de traducciones de WordPress.org.
- **Solución:** si el comando falla, el script descarga el paquete oficial en español desde `es.wordpress.org` y lo descomprime. Además, `wp config create` ya no depende del idioma y el idioma se activa con `wp language core install` con una alternativa (`wp site switch-language`).

### 12.4 Contact Form 7 exige PHP 8.3

- **Síntoma:** al instalar plugins aparecía «This plugin does not work with your version of PHP. Minimum PHP required is 8.3» y el script se detenía.
- **Causa:** la última versión de Contact Form 7 requiere PHP 8.3 y Debian 12 incluye PHP 8.2.
- **Solución:** se sustituyó por Akismet, que ya viene incluido con WordPress y solo hay que activarlo.

### 12.5 «wpscan: command not found»

- **Síntoma:** el informe de auditoría no se generaba y el script mostraba el error pero decía que el informe estaba guardado.
- **Causa:** WPScan no se encontraba en el `PATH` y el `|| true` ocultaba el fallo.
- **Solución:** `audit.sh` busca el ejecutable en las rutas habituales de las gemas, falla de forma visible si no existe y avisa si el informe sale vacío o con «Scan Aborted».

### 12.6 WPScan abortaba con error 401

- **Síntoma:** el informe solo contenía «Scan Aborted: HTTP Error: [https://wpscan.com/api/v3/status](https://wpscan.com/api/v3/status) … (status: 401)».
- **Causa:** WPScan necesita un token de API de wpscan.com para completar el escaneo.
- **Solución:** se obtuvo un token gratuito (25 consultas al día) y se guardó únicamente en el fichero `.env`, que no se sube al repositorio. En `.env.example` la variable queda vacía y `audit.sh` solo avisa si falta el token, para que `vagrant up` no falle.

### 12.7 WPScan fallaba al ejecutarlo a mano con «Permission denied» en la caché

- **Síntoma:** al lanzar WPScan manualmente como usuario `vagrant`, terminaba con `Permission denied @ rb_sysopen - /tmp/wpscan/cache/...`.
- **Causa:** la carpeta de caché la había creado `root` durante el aprovisionamiento.
- **Solución:** ejecutar las pruebas manuales con `sudo`. Dentro de `vagrant up` no ocurre porque todo se ejecuta como `root`.

### 12.8 El usuario administrador seguía apareciendo en el escaneo

- **Síntoma:** tras el primer refuerzo, WPScan todavía identificaba al administrador, a través del patrón de autor y del generador del feed RSS.
- **Causa:** el bloqueo de `?author=N` y de la API REST no cubría los archivos de autor ni el nombre mostrado en el feed.
- **Solución:** se bloquea `/author/` en Nginx y `hardening.sh` cambia el nombre visible y el «nicename» del administrador, de modo que ya no coinciden con el login.

### 12.9 Fallo temporal de DNS al inicio

- **Síntoma:** durante la primera ejecución aparecían avisos `Temporary failure resolving 'deb.debian.org'`.
- **Causa:** fallo puntual de resolución de nombres de la máquina virtual en ese momento.
- **Solución:** se comprobó con `ping deb.debian.org` que la resolución funcionaba y se repitió el aprovisionamiento con `vagrant provision`.

### 12.10 Bloqueo de `apt` por las actualizaciones automáticas

- **Síntoma:** `lemp.sh` fallaba con `Could not get lock /var/lib/dpkg/lock-frontend ... held by process (unattended-upgr)`.
- **Causa:** Debian ejecuta `unattended-upgrades` poco después de arrancar y mantiene bloqueado `apt` mientras trabaja.
- **Solución:** se añadió `DPkg::Lock::Timeout "300"` en la configuración de `apt`, de modo que `apt-get` espere hasta cinco minutos a que se libere el bloqueo en lugar de fallar.

### 12.11 `curl.exe` de Windows sin soporte para HTTP/2

- **Síntoma:** `curl.exe -skI --http2 https://localhost:8443` devolvía `the installed libcurl version does not support this`.
- **Causa:** el `curl.exe` incluido en Windows se compiló sin soporte para HTTP/2.
- **Solución:** la comprobación se ejecuta con el `curl` de la máquina virtual mediante `vagrant ssh -c`, y además se verifica en el navegador, donde la pestaña Red muestra el protocolo `h2`.

---

## 13. Conclusiones

El proyecto permite desplegar con un solo comando un WordPress completo en una pila LEMP, servido por HTTPS con HTTP/2, y con las medidas de seguridad aplicadas y auditadas. Todo el proceso es repetible: el aprovisionamiento es idempotente en los pasos principales, las variables se separan del código y los errores se detectan pronto gracias a `set -euo pipefail`.

El proceso ha mostrado la utilidad de auditar antes y después. Algunas medidas que parecían suficientes, como bloquear `?author=N`, dejaban vías abiertas (feed RSS y archivos de autor), y solo el escaneo con WPScan permitió detectarlas.

---

## 14. Bibliografía y uso de herramientas de IA

### 14.1 Documentación consultada

- Nginx. *Nginx Documentation*. [https://nginx.org/en/docs/](https://nginx.org/en/docs/)
- WPScan. *WPScan CLI Scanner* . [https://github.com/wpscanteam/wpscan](https://github.com/wpscanteam/wpscan)
- WPScan. *API de vulnerabilidades y tokens*. [https://wpscan.com/](https://wpscan.com/)

### 14.2 Uso de herramientas de IA

| Herramienta | Para qué se usó | Fecha |
| --- | --- | --- |
| Claude  | Ayuda para diagnosticar y corregir los errores descritos en el apartado 12, y revisión de las medidas de refuerzo | 10/12/2026 |

Todos los scripts se probaron y ejecutaron en la máquina virtual, y las comprobaciones y capturas de este documento corresponden a esa ejecución.