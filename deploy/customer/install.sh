#!/usr/bin/env bash
# Load a Mehrsunai NVR image tarball and prepare this directory for first start.
set -euo pipefail

if [ $# -ne 1 ] || [ ! -f "$1" ]; then
  echo "usage: $0 <image-tarball.tar.gz>" >&2
  exit 1
fi

command -v docker >/dev/null || { echo "docker is not installed" >&2; exit 1; }
docker compose version >/dev/null 2>&1 || { echo "docker compose plugin missing" >&2; exit 1; }

cd "$(dirname "$0")"
loaded=$(gunzip -c "$1" | docker load | sed -n 's/^Loaded image: //p' | tail -1)
echo "Loaded $loaded"

[ -f .env ] || cp .env.example .env
sed -i "s|^MEHRSUNAI_IMAGE=.*|MEHRSUNAI_IMAGE=${loaded}|" .env

mkdir -p config storage
[ -f config/config.yml ] || cp config.yml.example config/config.yml

echo
echo "Next: edit .env (RTSP password, MEDIA_PATH) and config/config.yml (cameras)."
echo "Then run: docker compose up -d"
