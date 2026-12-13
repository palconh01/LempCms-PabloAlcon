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

# Si sigue sin existir, paramos con un error visible
if [ -z "${WPSCAN_BIN}" ]; then
  echo "ERROR: no se encuentra WPScan tras instalarlo" >&2
  exit 1
fi
echo "==> Usando WPScan en ${WPSCAN_BIN}"

mkdir -p "${DIR_INFORMES}"
INFORME="${DIR_INFORMES}/wpscan_${FASE}.txt"

TOKEN=()
if [ -n "${WPSCAN_API_TOKEN:-}" ]; then
  TOKEN=(--api-token "${WPSCAN_API_TOKEN}")
fi

echo "==> Ejecutando WPScan (${FASE})"
# --ignore-main-redirect : la web redirige a :8443, que no existe DENTRO de la máquina
# --disable-tls-checks   : el certificado es autofirmado
# --enumerate            : plugins vulnerables, temas vulnerables, usuarios,
#                          copias de wp-config y volcados de base de datos
# "|| true": WPScan devuelve código distinto de 0 si encuentra problemas
"${WPSCAN_BIN}" --url https://localhost/ --disable-tls-checks --ignore-main-redirect \
  --enumerate vp,vt,u,cb,dbe --plugins-detection mixed \
  --no-banner --format cli-no-color "${TOKEN[@]}" \
  -o "${INFORME}" || true

# Comprobamos que el informe existe y no está vacío
if [ ! -s "${INFORME}" ]; then
  echo "ERROR: WPScan no ha generado informe (${INFORME})" >&2
  exit 1
fi

chown -R vagrant:vagrant "${DIR_INFORMES}"
echo "==> Informe guardado en ${INFORME}"