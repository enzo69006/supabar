#!/bin/sh
# Install the supa command on Debian or Ubuntu.
# Nothing changes unless --yes is passed.
# This does not create an instance and does not modify
# /opt/supabase/instances or an existing /opt/supabase/src.
set -eu

REPO="https://github.com/supabase/supabase.git"
COMMIT="98246072d25f51d0f61ce7e229fab00fab4fb0c0"
SUPA_URL="https://raw.githubusercontent.com/enzo69006/supabar/main/server/supa"

say() {
    printf '%s\n' "$*"
}

die() {
    printf '%s\n' "$*" >&2
    exit 1
}

usage() {
    cat <<'EOF'
Installs the supa command for self-hosted Supabase on Debian or Ubuntu.

  sudo ./install.sh --yes

Without --yes, nothing is changed.
The installer does not create an instance.
If /opt/supabase/instances or /opt/supabase/src already exist, they are left as they are.
EOF
}

if [ "${1:-}" != "--yes" ]; then
    if [ "$#" -eq 0 ]; then
        usage
        exit 0
    fi
    die "Usage: install.sh [--yes]"
fi

if [ "$#" -ne 1 ]; then
    die "Usage: install.sh [--yes]"
fi

if [ "$(id -u)" -ne 0 ]; then
    die "Run as root."
fi

if [ ! -r /etc/os-release ]; then
    die "Cannot read /etc/os-release."
fi

# shellcheck disable=SC1091
. /etc/os-release

case "${ID:-}" in
    debian|ubuntu) ;;
    *) die "This installer supports Debian and Ubuntu." ;;
esac

if [ -z "${VERSION_CODENAME:-}" ]; then
    die "Missing VERSION_CODENAME in /etc/os-release."
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y ca-certificates curl git python3 openssl

if ! docker compose version >/dev/null 2>&1; then
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL "https://download.docker.com/linux/${ID}/gpg" -o /etc/apt/keyrings/docker.asc
    chmod a+r /etc/apt/keyrings/docker.asc
    arch=$(dpkg --print-architecture)
    printf 'deb [arch=%s signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/%s %s stable\n' \
        "$arch" "$ID" "$VERSION_CODENAME" > /etc/apt/sources.list.d/docker.list
    apt-get update
    apt-get install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin
    systemctl enable --now docker
fi

if [ -e /opt/supabase/instances ]; then
    say "Leaving /opt/supabase/instances unchanged."
fi

if [ -e /opt/supabase/src ]; then
    say "Leaving /opt/supabase/src unchanged."
else
    mkdir -p /opt/supabase
    tmp=$(mktemp -d)
    cleanup() {
        rm -rf "$tmp"
    }
    trap cleanup EXIT
    git -C "$tmp" init -q
    git -C "$tmp" remote add origin "$REPO"
    git -C "$tmp" sparse-checkout set docker
    git -C "$tmp" fetch --filter=blob:none --depth 1 origin "$COMMIT"
    git -C "$tmp" checkout --detach FETCH_HEAD
    if [ ! -f "$tmp/docker/docker-compose.yml" ] || [ ! -f "$tmp/docker/utils/generate-keys.sh" ]; then
        die "The Supabase docker template is incomplete."
    fi
    trap - EXIT
    mv "$tmp" /opt/supabase/src
    say "Installed the Supabase docker template in /opt/supabase/src."
fi

script_dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
if [ -f "$script_dir/supa" ]; then
    src="$script_dir/supa"
else
    src=$(mktemp)
    curl -fsSL "$SUPA_URL" -o "$src"
fi

if ! head -n 1 "$src" | grep -q 'python3'; then
    die "Refusing to install an unexpected supa script."
fi

install -m 0755 "$src" /usr/local/bin/supa
say "Installed /usr/local/bin/supa."
say "No instance was created. Next: supa list"
