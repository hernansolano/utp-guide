#!/usr/bin/env bash
# Cambia el entorno activo (grafo + balizas) copiando uno de assets/data/entornos/.
# Version Mac/Linux del helper (en Windows usa tools/entorno.ps1).
# Uso (desde donde sea):
#   bash tools/entorno.sh demo                  # piso de demostracion (ficticio)
#   bash tools/entorno.sh                       # lista los entornos
set -e
cd "$(dirname "$0")/.."
ent="assets/data/entornos"
nombre="$1"
if [ -z "$nombre" ] || [ ! -d "$ent/$nombre" ]; then
  echo "Entornos disponibles:"
  ls -1 "$ent"
  echo ""
  exit 1
fi
cp "$ent/$nombre/grafo.json" assets/data/grafo.json
cp "$ent/$nombre/beacon_config.json" assets/data/beacon_config.json
echo "Entorno activo: $nombre"
echo "Reinicia la app (detener y 'flutter run') para que cargue el nuevo mapa."
