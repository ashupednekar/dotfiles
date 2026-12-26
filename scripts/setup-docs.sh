#!/usr/bin/env bash
# Local HTTPS docs sites via a Docker nginx container.
# OS-agnostic: installs missing tools via brew/yay/apt/dnf.
#
# Usage: setup-docs.sh [--rebuild]
#   --rebuild  force rebuild of the GPUI website
set -euo pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UPSTREAM="${UPSTREAM:-$HOME/upstream}"
STATE_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/local-docs"
CONTAINER="local-docs"
IMAGE="nginx:alpine"

REBUILD=0
case "${1:-}" in
  --rebuild) REBUILD=1 ;;
  "") ;;
  *) echo "usage: $0 [--rebuild]" >&2; exit 2 ;;
esac

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
  die "run this as your normal user, not root (it uses sudo only for /etc/hosts and package installs)"
fi

install_if_absent() {
  local cmd="$1"
  local brew_pkg="${2:-$cmd}" yay_pkg="${3:-$cmd}" apt_pkg="${4:-$cmd}" dnf_pkg="${5:-$cmd}"
  command -v "$cmd" >/dev/null 2>&1 && return 0

  log "Installing $cmd"
  if command -v brew >/dev/null 2>&1; then
    brew install "$brew_pkg"
  elif command -v yay >/dev/null 2>&1; then
    yay -S --needed --noconfirm "$yay_pkg"
  elif command -v apt-get >/dev/null 2>&1; then
    sudo apt-get update
    sudo apt-get install -y "$apt_pkg"
  elif command -v dnf >/dev/null 2>&1; then
    sudo dnf install -y "$dnf_pkg"
  elif command -v pacman >/dev/null 2>&1; then
    sudo pacman -S --needed --noconfirm "$yay_pkg"
  else
    die "missing $cmd and no supported package manager (brew/yay/apt/dnf)"
  fi
  command -v "$cmd" >/dev/null 2>&1 || die "failed to install $cmd"
}

ensure_bun() {
  command -v bun >/dev/null 2>&1 && return 0
  log "Installing bun"
  if command -v brew >/dev/null 2>&1; then
    brew install oven-sh/bun/bun
  elif command -v yay >/dev/null 2>&1; then
    yay -S --needed --noconfirm bun
  elif command -v pacman >/dev/null 2>&1; then
    sudo pacman -S --needed --noconfirm bun
  else
    curl -fsSL https://bun.sh/install | bash
    export PATH="$HOME/.bun/bin:$PATH"
  fi
  command -v bun >/dev/null 2>&1 || die "failed to install bun"
}

install_if_absent git
install_if_absent curl
install_if_absent docker docker docker docker.io docker
install_if_absent node node nodejs nodejs nodejs
install_if_absent pnpm
install_if_absent mkcert
ensure_bun

docker info >/dev/null 2>&1 || die "docker daemon is not running (start Docker/OrbStack first)"

# Hostnames served by the container.
HOSTS=(
  localdocs
  docs.gpui
  docs.gpuikit
  docs.k8s
  docs.go
  docs.rsbook
  docs.helm
  docs.rust
  docs.nvim
  docs.hyprland
  docs.arch
  docs.docker
  docs.gitea
  docs.nats
  docs.prometheus
  docs.grafana
  docs.loki
  docs.tempo
  docs.otel
  docs.certmanager
  docs.redis
  docs.postgres
  docs.minio
  docs.vault
  docs.argo
  docs.k3s
  docs.zot
  docs.cloudflare
)

# ---------------------------------------------------------------------------
# 1. Checkouts under ~/upstream (migrate existing ~/gpui, leave a symlink)
# ---------------------------------------------------------------------------
log "Preparing checkouts in $UPSTREAM"
mkdir -p "$UPSTREAM"

migrate_repo() {
  local name="$1" url="$2"
  local dest="$UPSTREAM/$name" src="$HOME/$name"
  if [[ -d "$src" && ! -L "$src" && ! -e "$dest" ]]; then
    echo "moving $src -> $dest"
    mv "$src" "$dest"
    ln -s "$dest" "$src"
  fi
  if [[ ! -e "$dest" ]]; then
    echo "cloning $url -> $dest"
    git clone --depth 1 "$url" "$dest"
  fi
}

migrate_repo gpui https://github.com/zed-industries/gpui
migrate_repo gpui-kit https://github.com/longbridge/gpui-kit
migrate_repo gpui-kit-showcases https://github.com/longbridge/gpui-kit-showcases

GPUI_DIR="$UPSTREAM/gpui"
GPUI_KIT_DIR="$UPSTREAM/gpui-kit"
SHOWCASES_DIR="$UPSTREAM/gpui-kit-showcases"

# ---------------------------------------------------------------------------
# 2. Build local docs content
# ---------------------------------------------------------------------------
if [[ "$REBUILD" == 1 || ! -f "$GPUI_DIR/website/dist/.docs-build-ok" ]]; then
  log "Building GPUI website"
  rm -rf "$GPUI_DIR/website/.astro"
  (cd "$GPUI_DIR/website" && pnpm install --frozen-lockfile && pnpm build)
  touch "$GPUI_DIR/website/dist/.docs-build-ok"
else
  echo "GPUI website already built (use --rebuild to refresh)"
fi

if [[ "$REBUILD" == 1 || ! -f "$GPUI_KIT_DIR/website/dist/.docs-build-ok" ]]; then
  log "Building gpui-kit website"
  rm -rf "$GPUI_KIT_DIR/website/.astro"
  (cd "$SHOWCASES_DIR" && bun install --frozen-lockfile)
  (cd "$GPUI_KIT_DIR/website" && SHOWCASES_DIR="$SHOWCASES_DIR" bun install && SHOWCASES_DIR="$SHOWCASES_DIR" bun run build)
  touch "$GPUI_KIT_DIR/website/dist/.docs-build-ok"
else
  echo "gpui-kit website already built (use --rebuild to refresh)"
fi

# ---------------------------------------------------------------------------
# 3. Certificates via mkcert
# ---------------------------------------------------------------------------
log "Generating TLS certificate for local docs"
mkdir -p "$STATE_DIR/certs"
mkcert -install
mkcert \
  -cert-file "$STATE_DIR/certs/docs.crt" \
  -key-file "$STATE_DIR/certs/docs.key" \
  "${HOSTS[@]}" >/dev/null
chmod 644 "$STATE_DIR/certs/docs.crt" "$STATE_DIR/certs/docs.key"

# ---------------------------------------------------------------------------
# 4. /etc/hosts entries (managed block)
# ---------------------------------------------------------------------------
log "Updating /etc/hosts"
HOSTS_BLOCK="# >>> local-docs >>>"$'\n'
for h in "${HOSTS[@]}"; do
  HOSTS_BLOCK+="127.0.0.1 $h"$'\n'
done
HOSTS_BLOCK+="# <<< local-docs <<<"

TMP_HOSTS="$(mktemp)"
awk 'BEGIN{skip=0} /^# >>> local-docs >>>$/{skip=1; next} /^# <<< local-docs <<<$/{skip=0; next} !skip{print}' /etc/hosts > "$TMP_HOSTS"
printf '\n%s\n' "$HOSTS_BLOCK" >> "$TMP_HOSTS"
sudo tee /etc/hosts >/dev/null < "$TMP_HOSTS"
rm -f "$TMP_HOSTS"

# ---------------------------------------------------------------------------
# 5. nginx config
# ---------------------------------------------------------------------------
log "Writing nginx config"
cat > "$STATE_DIR/nginx.conf" <<'EOF'
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl default_server;
    listen [::]:443 ssl default_server;
    http2 on;
    ssl_certificate     /certs/docs.crt;
    ssl_certificate_key /certs/docs.key;
    server_name localdocs _;
    root /srv/landing;
    index index.html;
    location / { try_files $uri $uri/ =404; }
}

server {
    listen 443 ssl;
    listen [::]:443 ssl;
    http2 on;
    ssl_certificate     /certs/docs.crt;
    ssl_certificate_key /certs/docs.key;
    server_name docs.gpui;
    root /srv/gpui;
    location = / { return 302 /docs/; }
    location / { try_files $uri $uri/ =404; }
}

server {
    listen 443 ssl;
    listen [::]:443 ssl;
    http2 on;
    ssl_certificate     /certs/docs.crt;
    ssl_certificate_key /certs/docs.key;
    server_name docs.gpuikit;
    root /srv/gpui-kit;
    location = / { return 302 /docs/getting-started; }
    location / { try_files $uri $uri.html $uri/index.html =404; }
}

EOF

redirect_site() {
  local host="$1" target="$2"
  cat >> "$STATE_DIR/nginx.conf" <<EOF

server {
    listen 443 ssl;
    listen [::]:443 ssl;
    http2 on;
    ssl_certificate     /certs/docs.crt;
    ssl_certificate_key /certs/docs.key;
    server_name $host;
    return 302 $target;
}
EOF
}

redirect_site docs.k8s         https://kubernetes.io/docs/
redirect_site docs.go          https://go.dev/doc/
redirect_site docs.rsbook      https://doc.rust-lang.org/book/
redirect_site docs.helm        https://helm.sh/docs/
redirect_site docs.rust        https://doc.rust-lang.org/std/
redirect_site docs.nvim        https://neovim.io/doc/user/
redirect_site docs.hyprland    https://wiki.hyprland.org/
redirect_site docs.arch        https://wiki.archlinux.org/
redirect_site docs.docker      https://docs.docker.com/
redirect_site docs.gitea       https://docs.gitea.com/
redirect_site docs.nats        https://docs.nats.io/
redirect_site docs.prometheus  https://prometheus.io/docs/
redirect_site docs.grafana     https://grafana.com/docs/
redirect_site docs.loki        https://grafana.com/docs/loki/latest/
redirect_site docs.tempo       https://grafana.com/docs/tempo/latest/
redirect_site docs.otel        https://opentelemetry.io/docs/
redirect_site docs.certmanager https://cert-manager.io/docs/
redirect_site docs.redis       https://redis.io/docs/latest/
redirect_site docs.postgres    https://www.postgresql.org/docs/
redirect_site docs.minio       https://min.io/docs/minio/linux/index.html
redirect_site docs.vault       https://developer.hashicorp.com/vault/docs
redirect_site docs.argo        https://argo-cd.readthedocs.io/en/stable/
redirect_site docs.k3s         https://docs.k3s.io/
redirect_site docs.zot         https://zotregistry.dev/
redirect_site docs.cloudflare  https://developers.cloudflare.com/

# ---------------------------------------------------------------------------
# 6. Run the nginx container
# ---------------------------------------------------------------------------
log "Starting $CONTAINER container"
docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
docker run -d \
  --name "$CONTAINER" \
  --restart unless-stopped \
  --privileged \
  -p 80:80 \
  -p 443:443 \
  -v "$DOTFILES_DIR/docs/index.html:/srv/landing/index.html:ro" \
  -v "$GPUI_DIR/website/dist:/srv/gpui:ro" \
  -v "$GPUI_KIT_DIR/website/dist:/srv/gpui-kit:ro" \
  -v "$STATE_DIR/nginx.conf:/etc/nginx/conf.d/default.conf:ro" \
  -v "$STATE_DIR/certs:/certs:ro" \
  "$IMAGE" >/dev/null

log "Waiting for HTTPS to come up"
for _ in $(seq 1 30); do
  if curl -sk --resolve localdocs:443:127.0.0.1 https://localdocs/ >/dev/null 2>&1; then
    break
  fi
  sleep 0.5
done

log "Ready"
printf '  https://localdocs/      landing page with search\n'
printf '  https://docs.gpui/      local GPUI docs
'
printf '  https://docs.gpuikit/   local gpui-kit docs
'
printf '  plus redirects: docs.k8s docs.go docs.rsbook docs.helm docs.rust
'
printf '        docs.nvim docs.hyprland docs.arch docs.docker docs.gitea docs.nats
'
printf '        docs.prometheus docs.grafana docs.loki docs.tempo docs.otel
'
printf '        docs.certmanager docs.redis docs.postgres docs.minio docs.vault
'
printf '        docs.argo docs.k3s docs.zot docs.cloudflare
'
