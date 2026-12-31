#!/usr/bin/env bash
set -euo pipefail

# ─────────────────────────────────────────────────────────────────────────────
# Hyprland setup — mirrors macsetup.sh pattern (idempotent, state-file based)
# Supports: Omarchy Lua overrides + pure Hyprland
# ─────────────────────────────────────────────────────────────────────────────

STATE_FILE="$HOME/.cache/setuphyprland.state"
DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

FORCE_RELOAD=false
case "${1:-}" in
  --no-cache)
    echo "==> --no-cache: clearing state, re-running all steps"
    rm -f "$STATE_FILE"
    ;;
  --reload)
    echo "==> --reload: forcing config + shell rc copy, then reload"
    FORCE_RELOAD=true
    sed -i '/^copy_config$/d;/^copy_shellrc$/d;/^reload_config$/d' "$STATE_FILE" 2>/dev/null || true
    ;;
esac

mkdir -p "$(dirname "$STATE_FILE")"
touch "$STATE_FILE"

log()      { echo ""; echo "==> $1"; }
mark_done() { echo "$1" >> "$STATE_FILE"; }
is_done()  { grep -qx "$1" "$STATE_FILE" 2>/dev/null; }

run_step() {
  local name="$1"; shift
  if is_done "$name"; then
    echo "✔ Skipping $name"
  else
    log "$name"
    "$@"
    mark_done "$name"
  fi
}

# ─────────────────────────────────────────────────────────────────────────────
# Detect omarchy
# ─────────────────────────────────────────────────────────────────────────────
IS_OMARCHY=false
if command -v omarchy >/dev/null 2>&1 || [[ -d "${OMARCHY_PATH:-/usr/share/omarchy}" || -d "$HOME/.local/share/omarchy" ]]; then
  IS_OMARCHY=true
  log "Omarchy detected — will use omarchy-compatible config overrides"
else
  log "Pure Hyprland mode — will install full standalone config"
fi

# ─────────────────────────────────────────────────────────────────────────────
# Sudo keepalive (same as macsetup.sh)
# ─────────────────────────────────────────────────────────────────────────────
log "Requesting sudo access"
sudo -v
(
  while true; do
    sudo -n true
    sleep 60
  done
) &
SUDO_KEEPALIVE_PID=$!
trap 'kill $SUDO_KEEPALIVE_PID 2>/dev/null || true' EXIT

# ─────────────────────────────────────────────────────────────────────────────
# Config files (copy first so they're in place regardless of install failures)
# ─────────────────────────────────────────────────────────────────────────────
run_step "copy_config" bash -c "
mkdir -p \"\$HOME/.config\"

if [[ '$IS_OMARCHY' == 'true' ]]; then
  mkdir -p \"\$HOME/.config/hypr/scripts\" \"\$HOME/.config/omarchy\"
  cp '$DOTFILES_DIR/.config/hypr-omarchy/'*.lua \"\$HOME/.config/hypr/\"
  cp '$DOTFILES_DIR/.config/hypr-omarchy/hyprsunset.conf' \"\$HOME/.config/hypr/\"
  cp '$DOTFILES_DIR/.config/hypr-omarchy/scripts/'*.sh \"\$HOME/.config/hypr/scripts/\"
  grep -q 'require(\"hypr.windows\")' \"\$HOME/.config/hypr/hyprland.lua\" || echo 'require(\"hypr.windows\")' >> \"\$HOME/.config/hypr/hyprland.lua\"
  cp '$DOTFILES_DIR/.config/omarchy/shell.toml' \"\$HOME/.config/omarchy/\"
  chmod +x \"\$HOME/.config/hypr/scripts\"/*.sh
  echo '  → Copied Omarchy Lua overrides (Omarchy owns hyprland.lua)'
else
  rm -rf \"\$HOME/.config/hypr\"
  cp -r '$DOTFILES_DIR/.config/hypr-pure' \"\$HOME/.config/hypr\"
  chmod +x \"\$HOME/.config/hypr/scripts\"/*.sh
  echo '  → Copied standalone hypr config'
fi

cp -r '$DOTFILES_DIR/.config/ghostty' \"\$HOME/.config/\"
cp -r '$DOTFILES_DIR/.config/nvim'    \"\$HOME/.config/\"
cp -r '$DOTFILES_DIR/.config/mako'    \"\$HOME/.config/\"
if [[ '$IS_OMARCHY' == 'true' ]]; then
  # Start from a clean directory so Omarchy's old tmux config (and any
  # leftover tmux.conf.local) cannot keep stale keybindings around.
  rm -rf \"\$HOME/.config/tmux\"
fi
mkdir -p \"\$HOME/.config/tmux\"
cp -r '$DOTFILES_DIR/.config/tmux/.' \"\$HOME/.config/tmux/\"
cp    '$DOTFILES_DIR/.config/starship.toml' \"\$HOME/.config/\"

if [[ '$IS_OMARCHY' == 'false' ]]; then
  cp -r '$DOTFILES_DIR/.config/waybar' \"\$HOME/.config/\"
fi

if [[ '$IS_OMARCHY' == 'true' ]] && ! command -v rofi >/dev/null 2>&1; then
  echo '  → rofi not installed; run without --reload to install rofi-wayland'
fi
"

# ─────────────────────────────────────────────────────────────────────────────
# Cleanup bloat apps (before syu so fewer packages to upgrade)
# ─────────────────────────────────────────────────────────────────────────────
run_step "cleanup_bloat" bash -c '
echo "  Removing bloat packages (if installed)..."

BLOAT_PKGS=(
  basecamp
  chatgpt-desktop
  chatgpt-desktop-bin
  caprine
  teams
  zoom
  spotify
  1password
  1password-cli
  obsidian
  discord
)

for pkg in "${BLOAT_PKGS[@]}"; do
  if yay -Q "$pkg" >/dev/null 2>&1; then
    echo "  → Removing $pkg"
    yay -Rns --noconfirm "$pkg" 2>/dev/null || true
  fi
done

echo "  Removing bloat desktop entries..."
BLOAT_ENTRIES=(
  "basecamp"
  "chatgpt"
  "ChatGPT"
  "caprine"
  "spotify"
  "1password"
  "obsidian"
  "discord"
  "teams"
  "zoom"
  "whatsapp"
  "youtube"
  "gmail"
  "apple-music"
)

for entry in "${BLOAT_ENTRIES[@]}"; do
  find "$HOME/.local/share/applications" \
       /usr/share/applications \
       /usr/local/share/applications \
       -iname "*${entry}*" -delete 2>/dev/null || true
done

# Remove omarchy-created webapp entries (keep only zen/ghostty)
if [[ -d "$HOME/.local/share/omarchy" ]]; then
  echo "  Cleaning omarchy webapp entries..."
  find "$HOME/.local/share/applications" \
    -name "*.desktop" \
    -exec grep -l -i -E "basecamp|chatgpt|grok\.com|caprine|spotify|1password|obsidian|discord|zoom|whatsapp|youtube|gmail|music\.apple" {} \; \
    | xargs rm -f 2>/dev/null || true
fi

# Update desktop database
update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true
echo "  → Bloat cleanup done"
'

# ─────────────────────────────────────────────────────────────────────────────
# Sync package database (-Sy) so installs resolve correctly
# ─────────────────────────────────────────────────────────────────────────────
run_step "sync_db" sudo pacman -Sy --noconfirm

# ─────────────────────────────────────────────────────────────────────────────
# Bootstrap yay (AUR helper)
# ─────────────────────────────────────────────────────────────────────────────
run_step "bootstrap_yay" bash -c '
command -v yay >/dev/null 2>&1 && exit 0
sudo pacman -S --needed --noconfirm base-devel git
cd /tmp
rm -rf yay
git clone https://aur.archlinux.org/yay.git
cd yay
makepkg -si --noconfirm
'

# ─────────────────────────────────────────────────────────────────────────────
# Rust (for cargo-based tools)
# ─────────────────────────────────────────────────────────────────────────────
run_step "install_rust" bash -c '
command -v rustc >/dev/null 2>&1 && exit 0
command -v rustup >/dev/null 2>&1 && exit 0
curl --proto "=https" --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path
'
# shellcheck source=/dev/null
[[ -f "$HOME/.cargo/env" ]] && source "$HOME/.cargo/env"

# ─────────────────────────────────────────────────────────────────────────────
# Shell tooling
# ─────────────────────────────────────────────────────────────────────────────
run_step "install_starship" bash -c '
command -v starship >/dev/null 2>&1 && exit 0
curl -fsSL https://starship.rs/install.sh | sh -s -- --yes
'

run_step "install_zoxide" bash -c '
command -v zoxide >/dev/null 2>&1 && exit 0
curl -fsSL https://raw.githubusercontent.com/ajeetdsouza/zoxide/main/install.sh | sh
'

# ─────────────────────────────────────────────────────────────────────────────
# Base Hyprland packages
# ─────────────────────────────────────────────────────────────────────────────
if [[ "$IS_OMARCHY" == "false" ]]; then
  run_step "install_hyprland" yay -S --needed --noconfirm \
    hyprland hyprpaper hyprlock hypridle \
    xdg-desktop-portal-hyprland \
    waybar mako swaybg \
    wifui bluetui wiremix \
    wl-clipboard cliphist \
    xdg-utils xdg-user-dirs \
    xdg-desktop-portal xdg-desktop-portal-gtk \
    polkit polkit-gnome \
    grim slurp \
    brightnessctl playerctl \
    networkmanager bluez bluez-utils acpid \
    pipewire pipewire-alsa pipewire-pulse wireplumber \
    walker-bin \
    rofi-wayland \
    swayosd-git
else
  # Omarchy already has Hyprland; just ensure clipboard, screenshot, and
  # launcher tools used by the personal keybindings.
  run_step "install_hypr_extras" yay -S --needed --noconfirm \
    wl-clipboard cliphist grim slurp xdg-utils rofi-wayland
  echo "Setting up airdrop"
  yay -S omdrop-owl --needed --noconfirm
  omarchy plugin add https://github.com/netmojo-systems/omdrop-plugin.git
  echo "Airdrop set up successfully"
fi

# ─────────────────────────────────────────────────────────────────────────────
# Terminal + browser (AUR)
# ─────────────────────────────────────────────────────────────────────────────
run_step "install_ghostty" yay -S --needed --noconfirm ghostty
run_step "install_zen"     yay -S --needed --noconfirm zen-browser-bin

# ─────────────────────────────────────────────────────────────────────────────
# hy3 — i3-style manual tiling plugin for Hyprland
# ─────────────────────────────────────────────────────────────────────────────
run_step "install_hy3" bash -c '
hyprpm update
hyprpm add https://github.com/outfoxxed/hy3
hyprpm enable hy3
echo "  → hy3 installed and enabled"
'

# ─────────────────────────────────────────────────────────────────────────────
# Dev tools
# ─────────────────────────────────────────────────────────────────────────────
run_step "install_dev_tools" yay -S --needed --noconfirm \
  neovim tmux ripgrep fd wget curl unzip \
  git github-cli jq \
  go python python-pip \
  lua \
  nodejs npm \
  lazygit mkcert \
  podman buildah skopeo \
  kubectl helm aws-cli \
  openssh rsync

run_step "install_bun" bash -c '
command -v bun >/dev/null 2>&1 && exit 0
curl -fsSL https://bun.sh/install | bash
'

run_step "install_opencode" bash -c '
command -v opencode >/dev/null 2>&1 && exit 0
curl -fsSL https://opencode.ai/install | bash
'

# ─────────────────────────────────────────────────────────────────────────────
# Fonts
# ─────────────────────────────────────────────────────────────────────────────
if [[ "$IS_OMARCHY" == "true" ]]; then
  # Omarchy supplies ttf-jetbrains-mono-nerd-basic; the full Arch Nerd Font
  # package installs overlapping files, so leave Omarchy's package in place.
  run_step "install_fonts" yay -S --needed --noconfirm \
    noto-fonts noto-fonts-emoji noto-fonts-cjk \
    otf-font-awesome
else
  run_step "install_fonts" yay -S --needed --noconfirm \
    ttf-jetbrains-mono \
    ttf-jetbrains-mono-nerd \
    noto-fonts noto-fonts-emoji noto-fonts-cjk \
    otf-font-awesome
fi


# ─────────────────────────────────────────────────────────────────────────────
# Dotfiles
# ─────────────────────────────────────────────────────────────────────────────
run_step "copy_shellrc" bash -c "
if [[ '$IS_OMARCHY' == 'true' ]]; then
  # Keep Omarchy's env bootstrap, history settings, mise/fzf integration and
  # aliases, then layer the dotfiles .bashrc on top of it.
  mkdir -p \"\$HOME/.config/dotfiles\"
  cp '$DOTFILES_DIR/.bashrc' \"\$HOME/.config/dotfiles/bashrc\"
  cat > \"\$HOME/.bashrc\" << 'EOF'
# Omarchy environment (OMARCHY_PATH + PATH), needed even for non-interactive shells
[[ -r /usr/share/omarchy/default/bash/env-bootstrap ]] && source /usr/share/omarchy/default/bash/env-bootstrap

# If not running interactively, don't do anything else (leave this above the rc source)
[[ \$- != *i* ]] && return

# All the default Omarchy aliases and functions
source \"\$OMARCHY_PATH/default/bash/rc\"

# Dotfiles additions (exports, aliases, functions)
[[ -r \"\$HOME/.config/dotfiles/bashrc\" ]] && source \"\$HOME/.config/dotfiles/bashrc\"
EOF
  echo '  → Installed .bashrc (Omarchy defaults + dotfiles additions)'
else
  cp '$DOTFILES_DIR/.bashrc' ~/.bashrc
  echo '  → Copied .bashrc'
fi
"

# ─────────────────────────────────────────────────────────────────────────────
# Wallpaper
# ─────────────────────────────────────────────────────────────────────────────
run_step "set_wallpaper" bash -c "
cp '$DOTFILES_DIR/wallpaper.png' ~/wallpaper.png
echo '  → Wallpaper copied to ~/wallpaper.png'

if [[ '$IS_OMARCHY' == 'true' ]]; then
  omarchy theme bg set \"\$HOME/wallpaper.png\"
  echo '  → Set wallpaper through Omarchy'
else
  timeout 3 hyprctl hyprpaper preload \"\$HOME/wallpaper.png\" &>/dev/null || true
  timeout 3 hyprctl hyprpaper wallpaper \",\$HOME/wallpaper.png\" &>/dev/null || true
  echo '  → Wallpaper will apply on next login via hyprpaper.conf'
fi
"

# ─────────────────────────────────────────────────────────────────────────────
# Default browser — Zen
# ─────────────────────────────────────────────────────────────────────────────
run_step "set_default_browser" bash -c '
# Try the desktop file name variants zen-browser ships with
for desktop in zen-browser.desktop zen.desktop io.github.zen_browser.zen.desktop; do
  if xdg-settings set default-web-browser "$desktop" 2>/dev/null; then
    xdg-mime default "$desktop" x-scheme-handler/http
    xdg-mime default "$desktop" x-scheme-handler/https
    echo "  → Default browser set to $desktop"
    break
  fi
done
'

# ─────────────────────────────────────────────────────────────────────────────
# Default terminal — Ghostty
# ─────────────────────────────────────────────────────────────────────────────
run_step "set_default_terminal" bash -c '
mkdir -p "$HOME/.config/environment.d"
cat > "$HOME/.config/environment.d/terminal.conf" << EOF
TERMINAL=ghostty
EOF
echo "  → TERMINAL=ghostty written to ~/.config/environment.d/terminal.conf"

# Also set xdg terminal (for file managers, etc.)
xdg-mime default com.mitchellh.ghostty.desktop x-scheme-handler/terminal 2>/dev/null || true
'


# ─────────────────────────────────────────────────────────────────────────────
# Pure Hyprland only: autologin + auto-start Hyprland
# ─────────────────────────────────────────────────────────────────────────────
if [[ "$IS_OMARCHY" == "false" ]]; then
  USER_NAME="$(whoami)"

  run_step "tty_autologin" sudo bash -c "
mkdir -p /etc/systemd/system/getty@tty1.service.d
cat > /etc/systemd/system/getty@tty1.service.d/override.conf << EOF
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin $USER_NAME --noclear %I \$TERM
EOF
"

  run_step "bash_profile" bash -c "
cat > '$HOME/.bash_profile' << 'EOF'
if [[ -z \"\$WAYLAND_DISPLAY\" && \"\$XDG_VTNR\" == \"1\" ]]; then
  exec Hyprland
fi
EOF
"
fi

# ─────────────────────────────────────────────────────────────────────────────
# Apple T2 Touch Bar (tiny-dfr)
# ─────────────────────────────────────────────────────────────────────────────
run_step "touchbar" bash -c '
yay -S --needed --noconfirm tiny-dfr
sudo systemctl enable --now tiny-dfr
echo "  → Touch Bar daemon enabled"
'

# ─────────────────────────────────────────────────────────────────────────────
# System services
# ─────────────────────────────────────────────────────────────────────────────
run_step "enable_services" bash -c '
SERVICES=(NetworkManager bluetooth acpid)
for svc in "${SERVICES[@]}"; do
  if systemctl list-unit-files "${svc}.service" >/dev/null 2>&1; then
    sudo systemctl enable --now "$svc" 2>/dev/null || true
  fi
done
'

# ─────────────────────────────────────────────────────────────────────────────
# Lid handling (macOS clamshell style — pure only, omarchy handles its own)
# ─────────────────────────────────────────────────────────────────────────────
if [[ "$IS_OMARCHY" == "false" ]]; then
  run_step "lid_ignore" sudo bash -c "
mkdir -p /etc/systemd/logind.conf.d
cat > /etc/systemd/logind.conf.d/lid.conf << 'EOF'
[Login]
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
EOF
"
  run_step "restart_logind" sudo systemctl restart systemd-logind
fi

# ─────────────────────────────────────────────────────────────────────────────
# Reload Hyprland config (if running)
# ─────────────────────────────────────────────────────────────────────────────
run_step "reload_config" bash -c '
if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
  hyprctl reload
  echo "  → Reloaded via hyprctl"
else
  echo "  → Hyprland not running — config will apply on next login"
fi

if tmux info >/dev/null 2>&1; then
  tmux source-file "$HOME/.config/tmux/tmux.conf" 2>/dev/null || true
  echo "  → Reloaded tmux config"
fi
'

# ─────────────────────────────────────────────────────────────────────────────
# Done
# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "✔ Hyprland setup complete."
echo ""
if [[ "$IS_OMARCHY" == "true" ]]; then
  echo "→ Omarchy mode: user config overrides applied to ~/.config/hypr/"
  echo "→ Keybindings: Super+C (copy), Super+V (paste)"
  echo "→ Tiling:      Super+Z (horizontal split), Super+X (vertical split)"
  echo "→ hjkl focus + hjkl window move"
  echo "→ ChatGPT/Grok binding removed"
  echo "→ Browser: zen  |  Terminal: ghostty"
else
  echo "→ Pure Hyprland: full config in ~/.config/hypr/"
  echo "→ Reboot or log out and back in to start Hyprland"
fi
echo ""
echo "Re-run the script at any time — completed steps are skipped automatically."
