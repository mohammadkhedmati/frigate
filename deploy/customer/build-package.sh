#!/usr/bin/env bash
# Build the offline self-extracting installer on the dev machine.
#
#   ./build-package.sh <version> <cpu-image|-> [nvidia-image]
#   Pass - as the cpu image to ship an NVIDIA-only package.
#
# Optional offline packages: put Docker .deb files in debs/docker/ and the
# NVIDIA container toolkit .deb files in debs/nvidia/ before running.
set -euo pipefail

[ $# -ge 2 ] || { echo "usage: $0 <version> <cpu-image> [nvidia-image]" >&2; exit 1; }
version=$1; cpu_image=$2; nvidia_image=${3:-}
here="$(cd "$(dirname "$0")" && pwd)"
stage=$(mktemp -d); trap 'rm -rf "$stage"' EXIT
out="$here/dist/mehrsunai-nvr-$version-linux.run"
winzip="$here/dist/mehrsunai-nvr-$version-windows.zip"

mkdir -p "$stage/images" "$stage/mosquitto" "$here/dist"
cp "$here"/docker-compose*.yml "$here/.env.example" "$here/config.yml.example" \
   "$here/install.sh" "$here/mehrsunai" "$stage"/
cp "$here/mosquitto/mosquitto.conf" "$stage/mosquitto/"
[ -d "$here/debs" ] && cp -r "$here/debs" "$stage/debs"

[ "$cpu_image" = "-" ] || docker save "$cpu_image" | gzip > "$stage/images/cpu.tar.gz"
[ -n "$nvidia_image" ] && docker save "$nvidia_image" | gzip > "$stage/images/nvidia.tar.gz"
docker save eclipse-mosquitto:2 | gzip > "$stage/images/mosquitto.tar.gz"

(cd "$stage" && find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)

{
  cat <<'HDR'
#!/usr/bin/env bash
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
echo "Extracting"
sed '1,/^__PAYLOAD__$/d' "$0" | tar -xzf - -C "$tmp"
(cd "$tmp" && sha256sum -c --quiet SHA256SUMS) || { echo "Package is corrupted" >&2; exit 1; }
bash "$tmp/install.sh"
exit 0
__PAYLOAD__
HDR
  tar -czf - -C "$stage" .
} > "$out"
chmod +x "$out"
(cd "$here/dist" && sha256sum "$(basename "$out")" > "$(basename "$out").sha256")
# Windows bundle: same images, Docker Desktop (WSL2) runs the Linux containers
win="$(mktemp -d)"; trap 'rm -rf "$stage" "$win"' EXIT
mkdir -p "$win/mehrsunai-nvr-$version/mosquitto"
w="$win/mehrsunai-nvr-$version"
cp "$here"/docker-compose.yml "$here"/docker-compose.nvidia.windows.yml "$here/.env.example" \
   "$here/config.yml.example" "$here"/install.bat "$here"/install.ps1 \
   "$here"/mehrsunai.ps1 "$here"/mehrsunai.cmd "$w"/
cp "$here/mosquitto/mosquitto.conf" "$w/mosquitto/"
cp -r "$stage/images" "$w/images"
(cd "$win" && zip -qr "$winzip" "mehrsunai-nvr-$version")
(cd "$here/dist" && sha256sum "$(basename "$winzip")" > "$(basename "$winzip").sha256")
echo "Built $winzip ($(du -h "$winzip" | cut -f1))"
echo "Built $out ($(du -h "$out" | cut -f1))"
