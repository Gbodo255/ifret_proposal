#!/usr/bin/env bash
# Génère ios/Flutter/Keys.xcconfig (ignoré par git) depuis le .env à la racine du projet.
# À lancer avant chaque compilation iOS quand la clé change : ./tool/env_to_xcconfig.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
env_file="$root/.env"
out="$root/ios/Flutter/Keys.xcconfig"

key=""
if [ -f "$env_file" ]; then
  # Dernière ligne GOOGLE_MAPS_API_KEY=… ; guillemets et commentaire de fin retirés.
  key="$(grep -E '^[[:space:]]*(export[[:space:]]+)?GOOGLE_MAPS_API_KEY[[:space:]]*=' "$env_file" | tail -n 1 \
    | sed -E 's/^[^=]*=[[:space:]]*//; s/[[:space:]]+#.*$//; s/[[:space:]]*$//; s/^"(.*)"$/\1/; s/^'"'"'(.*)'"'"'$/\1/')" || true
fi
[ -n "$key" ] || echo "Attention : GOOGLE_MAPS_API_KEY absente de $env_file, la carte Google ne s'affichera pas." >&2

# Dans un .xcconfig, « // » ouvre un commentaire : une clé Google n'en contient pas.
printf '// Généré par tool/env_to_xcconfig.sh depuis .env : ne pas modifier, ne pas versionner.\nGOOGLE_MAPS_API_KEY=%s\n' "$key" > "$out"
echo "Écrit : $out"
