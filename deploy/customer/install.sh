#!/usr/bin/env bash
# Offline installer for Mehrsunai NVR. Run as root from the extracted bundle
# (the self-extracting .run file does this for you).
set -euo pipefail

SRC="$(cd "$(dirname "$0")" && pwd)"
DEST=/opt/mehrsunai

die() { echo "ERROR: $*" >&2; exit 1; }
ask() { # ask <prompt> <default> -> echoes the answer
  local reply
  read -r -p "$1 [$2]: " reply </dev/tty || reply=""
  echo "${reply:-$2}"
}

[ "$(id -u)" -eq 0 ] || die "run as root (sudo)"

# 1. Docker
if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
  ls "$SRC"/debs/docker/*.deb >/dev/null 2>&1 \
    || die "Docker is missing and the bundle has no Docker packages"
  echo "Installing Docker from bundled packages"
  apt-get install -y --no-download "$SRC"/debs/docker/*.deb \
    || dpkg -i "$SRC"/debs/docker/*.deb
fi
systemctl enable --now docker
docker info >/dev/null 2>&1 || die "Docker daemon is not running"

# 2. GPU detection
variant=cpu
if command -v nvidia-smi >/dev/null && nvidia-smi -L >/dev/null 2>&1; then
  if ! docker info 2>/dev/null | grep -qi nvidia && ls "$SRC"/debs/nvidia/*.deb >/dev/null 2>&1; then
    echo "Installing NVIDIA container toolkit from bundled packages"
    apt-get install -y --no-download "$SRC"/debs/nvidia/*.deb || dpkg -i "$SRC"/debs/nvidia/*.deb
    nvidia-ctk runtime configure --runtime=docker
    systemctl restart docker
  fi
  if docker info 2>/dev/null | grep -qi nvidia && [ -f "$SRC/images/nvidia.tar.gz" ]; then
    variant=nvidia
  else
    echo "NVIDIA GPU found but the container runtime or GPU image is missing; using CPU"
  fi
else
  echo "No NVIDIA GPU detected (the NVIDIA driver must be installed first for GPU use)"
fi
echo "Variant: $variant"

# 3. Load images
[ -f "$SRC/images/$variant.tar.gz" ] || die "bundle has no $variant image"
loaded=$(gunzip -c "$SRC/images/$variant.tar.gz" | docker load | sed -n 's/^Loaded image: //p' | tail -1)
[ -n "$loaded" ] || die "could not load the Frigate image"
[ -f "$SRC/images/mosquitto.tar.gz" ] && gunzip -c "$SRC/images/mosquitto.tar.gz" | docker load >/dev/null

# 4. Install files (keep existing config, .env and recordings on upgrade)
mkdir -p "$DEST/config" "$DEST/mosquitto"
cp "$SRC"/docker-compose*.yml "$DEST"/
cp "$SRC"/mosquitto/mosquitto.conf "$DEST"/mosquitto/
install -m 0755 "$SRC/mehrsunai" /usr/local/bin/mehrsunai
cd "$DEST"

if [ ! -f .env ]; then
  media=$(ask "Folder for recordings (use a large disk)" "$DEST/storage")
  rtsp_url=$(ask "Camera RTSP URL (empty to add cameras later)" "")
  rtsp_pass=$(ask "Camera password" "")
  mkdir -p "$media"
  cp "$SRC/.env.example" .env
  sed -i "s|^MEDIA_PATH=.*|MEDIA_PATH=$media|; s|^FRIGATE_RTSP_PASSWORD=.*|FRIGATE_RTSP_PASSWORD=${rtsp_pass//|/\\|}|" .env
  if [ -n "$rtsp_url" ]; then
    cat >> config/config.yml <<CFG
mqtt:
  host: mqtt

cameras:
  camera1:
    ffmpeg:
      inputs:
        - path: $rtsp_url
          roles:
            - detect
            - record
CFG
  else
    cp "$SRC/config.yml.example" config/config.yml
  fi
fi

compose_file=docker-compose.yml
[ "$variant" = nvidia ] && compose_file=docker-compose.yml:docker-compose.nvidia.yml
tz=$(timedatectl show -p Timezone --value 2>/dev/null || echo UTC)
sed -i "s|^TZ=.*|TZ=$tz|" .env
sed -i "s|^MEHRSUNAI_IMAGE=.*|MEHRSUNAI_IMAGE=$loaded|; s|^COMPOSE_FILE=.*|COMPOSE_FILE=$compose_file|" .env

# 5. Start
docker compose up -d
echo "Waiting for the admin password"
for _ in $(seq 1 60); do
  pw=$(docker logs mehrsunai 2>&1 | grep -i "password" | tail -1 || true)
  [ -n "$pw" ] && break
  sleep 2
done

echo
echo "Mehrsunai NVR is running: https://$(hostname -I | awk '{print $1}'):8971"
echo "${pw:-Admin password: run 'mehrsunai password' in a minute}"
echo "Manage it with: mehrsunai status|logs|update|backup|password|uninstall"
