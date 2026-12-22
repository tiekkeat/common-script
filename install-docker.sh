#!/usr/bin/env bash
set -Eeuo pipefail

# Install the current stable Docker Engine, Buildx, and Compose v2 from
# Docker's official APT repository on Ubuntu.

ADD_USER_TO_DOCKER_GROUP=false
RUN_HELLO_WORLD=true

usage() {
  cat <<'EOF'
Usage: ./install-docker.sh [OPTIONS]

Options:
  --add-user       Add the invoking user to the docker group. This permits
                   Docker without sudo, but grants root-equivalent access.
  --skip-test      Skip the docker run hello-world verification.
  -h, --help       Show this help.
EOF
}

while (($#)); do
  case "$1" in
    --add-user) ADD_USER_TO_DOCKER_GROUP=true ;;
    --skip-test) RUN_HELLO_WORLD=false ;;
    -h|--help) usage; exit 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

if [[ ! -r /etc/os-release ]]; then
  echo 'Cannot identify this operating system.' >&2
  exit 1
fi

# shellcheck disable=SC1091
. /etc/os-release
if [[ "${ID:-}" != ubuntu ]]; then
  printf 'This installer supports Ubuntu only (detected: %s).\n' "${ID:-unknown}" >&2
  exit 1
fi

case "${VERSION_CODENAME:-}" in
  jammy|noble|questing|resolute) ;;
  *)
    printf 'Ubuntu release %s is not explicitly recognized; checking Docker repository support.\n' \
      "${VERSION_CODENAME:-unknown}" >&2
    ;;
esac

if [[ $EUID -eq 0 ]]; then
  SUDO=()
  INVOKING_USER="${SUDO_USER:-}"
else
  command -v sudo >/dev/null || { echo 'sudo is required.' >&2; exit 1; }
  SUDO=(sudo)
  INVOKING_USER="${USER:-}"
fi

command -v curl >/dev/null || {
  "${SUDO[@]}" apt-get update
  "${SUDO[@]}" apt-get install -y ca-certificates curl
}

export DEBIAN_FRONTEND=noninteractive
"${SUDO[@]}" apt-get update
"${SUDO[@]}" apt-get install -y ca-certificates curl

# Docker documents these packages as conflicting with Docker CE. Remove only
# packages that are actually installed, leaving images and volumes untouched.
CONFLICTING_PACKAGES=(
  docker.io docker-compose docker-compose-v2 docker-doc podman-docker
  containerd runc
)
INSTALLED_CONFLICTS=()
for package in "${CONFLICTING_PACKAGES[@]}"; do
  if dpkg-query -W -f='${db:Status-Abbrev}' "$package" 2>/dev/null | grep -q '^ii'; then
    INSTALLED_CONFLICTS+=("$package")
  fi
done
if ((${#INSTALLED_CONFLICTS[@]})); then
  "${SUDO[@]}" apt-get remove -y "${INSTALLED_CONFLICTS[@]}"
fi

"${SUDO[@]}" install -m 0755 -d /etc/apt/keyrings
KEY_TMP="$(mktemp)"
trap 'rm -f "$KEY_TMP"' EXIT
curl --fail --silent --show-error --location \
  https://download.docker.com/linux/ubuntu/gpg -o "$KEY_TMP"
"${SUDO[@]}" install -m 0644 "$KEY_TMP" /etc/apt/keyrings/docker.asc

ARCH="$(dpkg --print-architecture)"
SOURCE_TMP="$(mktemp)"
trap 'rm -f "$KEY_TMP" "$SOURCE_TMP"' EXIT
cat >"$SOURCE_TMP" <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: ${UBUNTU_CODENAME:-$VERSION_CODENAME}
Components: stable
Architectures: $ARCH
Signed-By: /etc/apt/keyrings/docker.asc
EOF
"${SUDO[@]}" install -m 0644 "$SOURCE_TMP" /etc/apt/sources.list.d/docker.sources

"${SUDO[@]}" apt-get update
"${SUDO[@]}" apt-get install -y \
  docker-ce \
  docker-ce-cli \
  containerd.io \
  docker-buildx-plugin \
  docker-compose-plugin

"${SUDO[@]}" systemctl enable --now docker

if [[ "$ADD_USER_TO_DOCKER_GROUP" == true ]]; then
  if [[ -z "$INVOKING_USER" || "$INVOKING_USER" == root ]]; then
    echo 'Could not determine a non-root invoking user; skipping docker group membership.' >&2
  else
    "${SUDO[@]}" usermod -aG docker "$INVOKING_USER"
    printf 'Added %s to the docker group. Log out and back in before using Docker without sudo.\n' \
      "$INVOKING_USER"
  fi
fi

"${SUDO[@]}" docker version
"${SUDO[@]}" docker compose version
"${SUDO[@]}" docker buildx version
if [[ "$RUN_HELLO_WORLD" == true ]]; then
  "${SUDO[@]}" docker run --rm hello-world
fi

echo 'Docker Engine, Buildx, and Docker Compose were installed successfully.'
