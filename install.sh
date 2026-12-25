#!/usr/bin/env bash
# Umbriel Setup — instalador Umbriel + Noctalia + Noctalia Greeter (CachyOS)
# Idempotente, com backups + manifesto, logs e validação. Não troca o
# gerenciador de login nem reinicia sem confirmação explícita separada.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_SRC="$SCRIPT_DIR/config"
OS_RELEASE_FILE="${UMBRIEL_SETUP_OS_RELEASE:-/etc/os-release}"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/umbriel-setup"
MANIFEST="$STATE_DIR/manifest.tsv"

DRY_RUN=0
CHECK_ONLY=0
ASSUME_YES=0
CONFIG_ONLY=0
SWITCH_DM=0
ALLOW_NON_CACHYOS=0
SYSTEM_ROOT=""

usage() {
  cat <<'EOF'
Uso: bash install.sh [opções]
  --dry-run               mostrar o plano sem alterar nada
  --check                 só preflight: sistema, hardware, disco, sessão e pacotes (não altera nada)
  --yes                   confirmar pacotes/preparação (NÃO troca o login nem reinicia)
  --config-only           só implantar configurações do usuário (sem pacotes/sudo)
  --switch-login-manager  após validar, habilitar greetd+Noctalia Greeter no próximo boot
  --system-root DIR       prefixo para arquivos de sistema (testes)
  --allow-non-cachyos     permitir rodar fora do CachyOS (testes)
  -h, --help              esta ajuda
EOF
}
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --check) CHECK_ONLY=1; DRY_RUN=1 ;;
    --yes) ASSUME_YES=1 ;;
    --config-only|--skip-packages) CONFIG_ONLY=1 ;;
    --switch-login-manager) SWITCH_DM=1 ;;
    --system-root) SYSTEM_ROOT="${2:?--system-root exige um diretório}"; shift ;;
    --allow-non-cachyos) ALLOW_NON_CACHYOS=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Opção desconhecida: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
LOG_FILE="$STATE_DIR/install-$TIMESTAMP.log"
BACKUP_DIR="$STATE_DIR/backups/$TIMESTAMP"
WARNINGS=()
ERRORS=()

log() {
  if [ "$DRY_RUN" -eq 1 ]; then printf '%s\n' "$*";
  else printf '%s\n' "$*" | tee -a "$LOG_FILE"; fi
}
warn() { WARNINGS+=("$*"); log "AVISO: $*"; }
error() { ERRORS+=("$*"); log "ERRO: $*"; }
fail() { log "ERRO: $*"; [ "$DRY_RUN" -eq 0 ] && log "Log: $LOG_FILE"; exit 1; }

confirm() {
  [ "$ASSUME_YES" -eq 1 ] && return 0
  [ -t 0 ] || return 1
  printf '%s [s/N] ' "$1"
  local answer=""; read -r answer || true
  case "$answer" in s|S|sim|SIM|y|Y|yes) return 0 ;; *) return 1 ;; esac
}
ask_default_no() { # sempre pergunta, mesmo com --yes (login/reboot)
  [ -t 0 ] || return 1
  printf '%s [s/N] ' "$1"
  local answer=""; read -r answer || true
  case "$answer" in s|S|sim|SIM|y|Y|yes) return 0 ;; *) return 1 ;; esac
}

if [ "$DRY_RUN" -eq 0 ]; then
  mkdir -p "$STATE_DIR" || { echo "Não consegui criar $STATE_DIR" >&2; exit 1; }
  : > "$LOG_FILE"
fi
VERSION="$(cat "$SCRIPT_DIR/VERSION" 2>/dev/null || echo dev)"
log "== Umbriel Setup v$VERSION — instalação =="
[ "$DRY_RUN" -eq 1 ] && log "(dry-run: nada será alterado)"
log "Log: $LOG_FILE"
log "Sessão atual preservada: ${XDG_CURRENT_DESKTOP:-desconhecida} (${XDG_SESSION_TYPE:-?}) — ~/.config/niri não é tocado."

# --- Sistema e hardware -------------------------------------------------------
[ -r "$OS_RELEASE_FILE" ] || fail "não consegui ler $OS_RELEASE_FILE"
# shellcheck disable=SC1090
OS_ID="$(. "$OS_RELEASE_FILE" >/dev/null 2>&1; printf '%s' "${ID:-}")"
# shellcheck disable=SC1090
OS_NAME="$(. "$OS_RELEASE_FILE" >/dev/null 2>&1; printf '%s' "${PRETTY_NAME:-desconhecido}")"
if [ "$OS_ID" != "cachyos" ] && [ "$ALLOW_NON_CACHYOS" -eq 0 ]; then
  fail "este instalador é para CachyOS; detectado: $OS_NAME (ID=$OS_ID). Nada foi alterado."
fi
log "Sistema: $OS_NAME"

CPU_MODEL="$(grep -m1 'model name' /proc/cpuinfo 2>/dev/null | cut -d: -f2- | sed 's/^ *//' || echo desconhecida)"
RAM_GB="$(awk '/MemTotal/ {printf "%.0f", $2/1024/1024}' /proc/meminfo 2>/dev/null || echo '?')"
GPU_INFO=""
command -v lspci >/dev/null 2>&1 && GPU_INFO="$(lspci 2>/dev/null | grep -iE 'VGA|3D|Display' || true)"
log "CPU: $CPU_MODEL | RAM: ${RAM_GB} GB"
[ -n "$GPU_INFO" ] && log "GPU: $GPU_INFO" || warn "lspci indisponível; GPU não detectada automaticamente."

LEGACY_INTEL=0
VAAPI_PACKAGE=""
if printf '%s' "$GPU_INFO" | grep -qiE 'HD Graphics 3000|Sandy ?Bridge'; then
  LEGACY_INTEL=1
  VAAPI_PACKAGE="libva-intel-driver"
  log "GPU Intel legada (HD 3000/Sandy Bridge): VA-API i965, sem Vulkan forçado, blur desligado."
elif printf '%s' "$GPU_INFO" | grep -qi 'Intel'; then
  VAAPI_PACKAGE="intel-media-driver"
  log "GPU Intel moderna: VA-API iHD (intel-media-driver). Vulkan não será forçado."
elif printf '%s' "$GPU_INFO" | grep -qiE 'AMD|ATI|Radeon'; then
  log "GPU AMD: VA-API pela Mesa. Vulkan não será forçado."
elif printf '%s' "$GPU_INFO" | grep -qi 'NVIDIA'; then
  warn "GPU NVIDIA detectada: o driver atual não será alterado por este instalador."
fi

# --- Preflight ---------------------------------------------------------------
FREE_MB="$(df -Pm "$HOME" 2>/dev/null | awk 'NR==2 {print $4}')"
[ -n "$FREE_MB" ] && log "Espaço livre em $HOME: ${FREE_MB} MB"
if [ -n "$FREE_MB" ] && [ "$FREE_MB" -lt 3072 ] && [ "$CONFIG_ONLY" -eq 0 ]; then
  warn "menos de 3 GB livres: pacotes (Brave, Prism, Umbriel) podem não caber."
fi
CURRENT_DM="nenhum detectado"
if [ -L /etc/systemd/system/display-manager.service ]; then
  CURRENT_DM="$(basename "$(readlink /etc/systemd/system/display-manager.service)")"
fi
log "Gerenciador de login atual: $CURRENT_DM (só muda com confirmação explícita)"
[ -e /var/lib/pacman/db.lck ] && warn "/var/lib/pacman/db.lck existe: outro pacman pode estar rodando."
if [ "$CHECK_ONLY" -eq 1 ]; then
  if command -v pacman >/dev/null 2>&1; then
    log "Conferindo pacotes nos repositórios (somente leitura)..."
    for pkg in umbriel noctalia noctalia-greeter luciole brave-bin prismlauncher; do
      if pacman -Si "$pkg" >/dev/null 2>&1; then log "  ok: $pkg"; else warn "pacote não encontrado: $pkg"; fi
    done
  else
    warn "pacman não encontrado nesta máquina; pacotes não conferidos."
  fi
  log ""
  log "Preflight concluído: nada foi alterado. Para instalar: bash install.sh"
  exit 0
fi

# --- Pacotes ------------------------------------------------------------------
# Nomes conferidos nos repositórios oficiais do CachyOS/Arch:
# umbriel/noctalia/noctalia-greeter/luciole/xdg-desktop-portal-umbriel
# (CachyOS), brave-bin (CachyOS), prismlauncher (Arch extra/CachyOS).
PACKAGES=(
  umbriel noctalia noctalia-greeter luciole
  xdg-desktop-portal xdg-desktop-portal-umbriel xdg-desktop-portal-gtk
  greetd dbus polkit gnome-keyring upower brightnessctl
  pipewire pipewire-audio pipewire-alsa pipewire-pulse wireplumber
  playerctl libnotify wl-clipboard grim slurp
  kitty xdg-utils xdg-user-dirs xdg-terminal-exec
  mesa libva libva-utils xorg-xwayland pciutils python
  gtk3 adw-gtk-theme bibata-cursor-theme
  noto-fonts noto-fonts-emoji ttf-jetbrains-mono-nerd
  cachyos-wallpapers gamemode
)
[ -n "$VAAPI_PACKAGE" ] && PACKAGES+=("$VAAPI_PACKAGE")

pick_package() { # pick_package <preferido> <alternativa> -> imprime o existente
  if pacman -Si "$1" >/dev/null 2>&1; then printf '%s\n' "$1";
  elif [ -n "${2:-}" ] && pacman -Si "$2" >/dev/null 2>&1; then printf '%s\n' "$2";
  else return 1; fi
}

install_packages() {
  command -v pacman >/dev/null 2>&1 || fail "pacman não encontrado (isto é CachyOS?)"
  if [ -e /var/lib/pacman/db.lck ]; then
    fail "/var/lib/pacman/db.lck existe: outro pacman pode estar rodando. Não apago esse arquivo automaticamente; feche o outro gerenciador e tente de novo."
  fi
  local brave_pkg prism_pkg
  brave_pkg="$(pick_package brave-bin brave)" \
    || fail "pacote do Brave não encontrado nos repositórios (brave-bin/brave). Nada foi instalado."
  prism_pkg="$(pick_package prismlauncher prism-launcher)" \
    || fail "pacote do Prism Launcher não encontrado nos repositórios (prismlauncher). Nada foi instalado."
  PACKAGES+=("$brave_pkg" "$prism_pkg")

  log "Verificando existência e origem dos pacotes (só repositórios oficiais)..."
  local missing=() pkg repo
  for pkg in "${PACKAGES[@]}"; do
    if repo="$(pacman -Si "$pkg" 2>/dev/null | awk -F': ' '/^Repository/{print $2; exit}')"; then
      [ -n "$repo" ] || missing+=("$pkg")
    else
      missing+=("$pkg")
    fi
  done
  if [ "${#missing[@]}" -gt 0 ]; then
    fail "pacotes não encontrados nos repositórios configurados: ${missing[*]}. Nada foi instalado; confira os repositórios do CachyOS."
  fi
  log "Pacotes (${#PACKAGES[@]}): ${PACKAGES[*]}"
  log "Será executado: sudo pacman -Syu --needed <pacotes> (upgrade completo, sem upgrade parcial)."
  confirm "Autoriza instalar/atualizar esses pacotes com sudo?" \
    || fail "instalação de pacotes não autorizada; nada foi alterado."
  sudo -v || fail "sudo não autorizado."
  sudo pacman -Syu --needed "${PACKAGES[@]}" 2>&1 | tee -a "$LOG_FILE" \
    || fail "pacman falhou; veja o log. Configurações ainda não foram implantadas."
  log "Pacotes instalados."
}

if [ "$CONFIG_ONLY" -eq 1 ]; then
  log "Modo --config-only: pacotes e sudo pulados."
elif [ "$DRY_RUN" -eq 1 ]; then
  log "Pacotes que seriam instalados: ${PACKAGES[*]} + Brave (brave-bin) + Prism (prismlauncher)"
else
  install_packages
fi

# --- Renderização e implantação de configurações ------------------------------
RENDER_DIR="$(mktemp -d)"
trap 'rm -rf "$RENDER_DIR"' EXIT

WALLPAPER_PATH=""
for candidate in \
  "${SYSTEM_ROOT}/usr/share/wallpapers/cachyos-wallpapers/wave2.png" \
  "/usr/share/wallpapers/cachyos-wallpapers/wave2.png"; do
  [ -f "$candidate" ] && { WALLPAPER_PATH="/usr/share/wallpapers/cachyos-wallpapers/wave2.png"; break; }
done

render() { # render <origem> <destino-renderizado>
  cp "$1" "$2"
  if [ "$LEGACY_INTEL" -eq 1 ]; then
    sed -i 's|# __UMBRIEL_SETUP_LIBVA__|LIBVA_DRIVER_NAME = "i965"|' "$2"
  else
    sed -i '/__UMBRIEL_SETUP_LIBVA__/d' "$2"
  fi
  if [ -n "$WALLPAPER_PATH" ]; then
    sed -i "s|# __UMBRIEL_SETUP_WALLPAPER__|path = \"$WALLPAPER_PATH\"|" "$2"
  else
    sed -i '/__UMBRIEL_SETUP_WALLPAPER__/d' "$2"
  fi
  # Nome real do binário do Brave nesta máquina.
  if ! command -v brave >/dev/null 2>&1 && command -v brave-browser >/dev/null 2>&1; then
    sed -i 's|spawn brave"|spawn brave-browser"|' "$2"
  fi
}

declare -A MANIFEST_BACKUP=() MANIFEST_EXISTED=()
if [ -f "$MANIFEST" ]; then
  while IFS=$'\t' read -r m_dest m_backup _m_sha m_existed; do
    [ -n "$m_dest" ] || continue
    MANIFEST_BACKUP["$m_dest"]="$m_backup"
    MANIFEST_EXISTED["$m_dest"]="$m_existed"
  done < "$MANIFEST"
fi
declare -A NEW_MANIFEST=()

sha256_of() { sha256sum "$1" | awk '{print $1}'; }

deploy_file() { # deploy_file <origem-no-repo> <destino> [sudo]
  local src="$1" dest="$2" use_sudo="${3:-0}"
  local rendered
  rendered="$RENDER_DIR/$(printf '%s' "$dest" | tr '/' '_')"
  render "$src" "$rendered"
  local new_sha; new_sha="$(sha256_of "$rendered")"

  if [ "$DRY_RUN" -eq 1 ]; then
    log "  [dry-run] $dest"
    return 0
  fi

  local existed=0 backup="-"
  if [ -n "${MANIFEST_EXISTED[$dest]:-}" ]; then
    existed="${MANIFEST_EXISTED[$dest]}"
    backup="${MANIFEST_BACKUP[$dest]:--}"
  elif [ -e "$dest" ] || [ -L "$dest" ]; then
    existed=1
  fi

  if [ -f "$dest" ] && cmp -s "$rendered" "$dest"; then
    log "  já atualizado: $dest"
    NEW_MANIFEST["$dest"]="$dest"$'\t'"$backup"$'\t'"$new_sha"$'\t'"$existed"
    return 0
  fi

  if [ -e "$dest" ] || [ -L "$dest" ]; then
    # Backup (cópia) antes de substituir; se falhar, aborta tudo.
    local rel="${dest#/}"
    local backup_path="$BACKUP_DIR/$rel"
    mkdir -p "$(dirname "$backup_path")" || fail "backup falhou (mkdir) para $dest; abortando antes de substituir."
    if [ "$use_sudo" -eq 1 ] && [ -z "$SYSTEM_ROOT" ]; then
      sudo cp -a "$dest" "$backup_path" || fail "backup falhou para $dest; abortando."
      sudo chown "$(id -u):$(id -g)" "$backup_path" 2>/dev/null || true
    else
      cp -a "$dest" "$backup_path" || fail "backup falhou para $dest; abortando."
    fi
    # Mantém o backup mais antigo no manifesto (o estado original).
    [ "$backup" = "-" ] && backup="$backup_path"
    log "  backup: $dest -> $backup_path"
  fi

  if [ "$use_sudo" -eq 1 ] && [ -z "$SYSTEM_ROOT" ]; then
    sudo mkdir -p "$(dirname "$dest")" || fail "não consegui criar $(dirname "$dest")"
    sudo install -m 0644 "$rendered" "$dest" || fail "não consegui instalar $dest"
  else
    mkdir -p "$(dirname "$dest")" || fail "não consegui criar $(dirname "$dest")"
    install -m 0644 "$rendered" "$dest" || fail "não consegui instalar $dest"
  fi
  log "  instalado: $dest"
  NEW_MANIFEST["$dest"]="$dest"$'\t'"$backup"$'\t'"$new_sha"$'\t'"$existed"
}

log "Implantando configurações em $CONFIG_HOME ..."
deploy_file "$CONFIG_SRC/umbriel/config.toml" "$CONFIG_HOME/umbriel/config.toml"
for module in layout inputs general keybinds appearance animations workspaces overview; do
  deploy_file "$CONFIG_SRC/umbriel/config/$module.toml" "$CONFIG_HOME/umbriel/config/$module.toml"
done
deploy_file "$CONFIG_SRC/xdg-desktop-portal/umbriel-portals.conf" \
  "$CONFIG_HOME/xdg-desktop-portal/umbriel-portals.conf"

# Noctalia: perfil Umbriel sempre; config principal só se não existir
# (a existente pode ser a da sessão Niri — preservar e avisar).
deploy_file "$CONFIG_SRC/noctalia/config/umbriel/desktop.toml" \
  "$CONFIG_HOME/noctalia/config/umbriel/desktop.toml"
if [ ! -e "$CONFIG_HOME/noctalia/config.toml" ]; then
  deploy_file "$CONFIG_SRC/noctalia/config.toml" "$CONFIG_HOME/noctalia/config.toml"
elif grep -qE 'CACHYOS_NOCTALIA_PROFILE|umbriel/desktop' "$CONFIG_HOME/noctalia/config.toml" 2>/dev/null; then
  log "  Noctalia: config existente já seleciona o perfil Umbriel; mantida."
else
  warn "Noctalia: ~/.config/noctalia/config.toml existente foi preservada (pode ser da sessão atual). Para o perfil Umbriel valer, ela precisa incluir config/umbriel/desktop.toml — peça ao OpenCode para fazer o merge com backup."
fi

# Luciole: só se ainda não houver configuração do usuário.
if [ ! -e "$CONFIG_HOME/luciole/config.toml" ]; then
  deploy_file "$CONFIG_SRC/luciole/config.toml" "$CONFIG_HOME/luciole/config.toml"
else
  log "  Luciole: configuração existente mantida."
fi

# Terminal padrão da sessão Umbriel.
if [ "$DRY_RUN" -eq 0 ]; then
  printf 'kitty.desktop\n' > "$RENDER_DIR/umbriel-xdg-terminals.list"
  deploy_file "$RENDER_DIR/umbriel-xdg-terminals.list" "$CONFIG_HOME/umbriel-xdg-terminals.list"
fi

# Aplicativos padrão (Brave + Luciole) via mimeapps.list, com backup.
set_mime_defaults() {
  local mime_file="$CONFIG_HOME/mimeapps.list"
  local apps_dir="${SYSTEM_ROOT}/usr/share/applications"
  [ -d "$apps_dir" ] || apps_dir="/usr/share/applications"
  local brave_desktop="" luciole_desktop=""
  local candidate
  for candidate in brave-browser.desktop brave.desktop; do
    [ -f "$apps_dir/$candidate" ] && { brave_desktop="$candidate"; break; }
  done
  [ -f "$apps_dir/dev.noctalia.luciole.desktop" ] && luciole_desktop="dev.noctalia.luciole.desktop"
  if [ -z "$brave_desktop" ] && [ -z "$luciole_desktop" ]; then
    warn "arquivos .desktop do Brave/Luciole não encontrados; padrões MIME não alterados."
    return 0
  fi
  [ "$DRY_RUN" -eq 1 ] && { log "  [dry-run] padrões MIME em $mime_file"; return 0; }
  command -v python3 >/dev/null 2>&1 || { warn "python3 ausente; padrões MIME não alterados."; return 0; }

  # Registra os valores anteriores uma única vez (para o uninstall).
  if [ ! -f "$STATE_DIR/mime-previous.tsv" ]; then
    : > "$STATE_DIR/mime-previous.tsv"
    if [ -f "$mime_file" ]; then
      grep -E '^(inode/directory|text/html|x-scheme-handler/(http|https))=' "$mime_file" \
        >> "$STATE_DIR/mime-previous.tsv" || true
    fi
  fi
  local rendered_mime="$RENDER_DIR/mimeapps.list"
  [ -f "$mime_file" ] && cp "$mime_file" "$rendered_mime" || : > "$rendered_mime"
  BRAVE_DESKTOP="$brave_desktop" LUCIOLE_DESKTOP="$luciole_desktop" \
  python3 - "$rendered_mime" <<'PYEOF'
import os, sys
path = sys.argv[1]
updates = {}
if os.environ.get("LUCIOLE_DESKTOP"):
    updates["inode/directory"] = os.environ["LUCIOLE_DESKTOP"]
if os.environ.get("BRAVE_DESKTOP"):
    for key in ("text/html", "x-scheme-handler/http", "x-scheme-handler/https"):
        updates[key] = os.environ["BRAVE_DESKTOP"]
lines = open(path).read().splitlines() if os.path.exists(path) else []
out, section, seen = [], None, set()
for line in lines:
    stripped = line.strip()
    if stripped.startswith("[") and stripped.endswith("]"):
        if section == "Default Applications":
            for key, value in updates.items():
                if key not in seen:
                    out.append(f"{key}={value};"); seen.add(key)
        section = stripped[1:-1]
        out.append(line); continue
    if section == "Default Applications" and "=" in line:
        key = line.split("=", 1)[0].strip()
        if key in updates:
            if key not in seen:
                out.append(f"{key}={updates[key]};"); seen.add(key)
            continue
    out.append(line)
if section != "Default Applications":
    out.append("[Default Applications]")
    section = "Default Applications"
for key, value in updates.items():
    if key not in seen:
        out.append(f"{key}={value};")
open(path, "w").write("\n".join(out) + "\n")
PYEOF
  deploy_file "$rendered_mime" "$mime_file"
}
set_mime_defaults

# --- Serviços de usuário (áudio/MPRIS/portal) ---------------------------------
if [ "$CONFIG_ONLY" -eq 0 ] && [ "$DRY_RUN" -eq 0 ] && command -v systemctl >/dev/null 2>&1; then
  log "Habilitando PipeWire/WirePlumber (serviços de usuário)..."
  if systemctl --user enable pipewire.service pipewire-pulse.service wireplumber.service >>"$LOG_FILE" 2>&1; then
    log "  PipeWire/WirePlumber habilitados."
  else
    warn "não consegui habilitar PipeWire/WirePlumber via systemctl --user (veja o log)."
  fi
fi

# --- Validação ------------------------------------------------------------------
log "Validando configurações e comandos reais..."
validate_toml() {
  command -v python3 >/dev/null 2>&1 || { warn "python3 ausente; TOML não validado por parser."; return 0; }
  local file
  for file in "$@"; do
    [ -f "$file" ] || continue
    if ! python3 -c 'import sys, tomllib; tomllib.load(open(sys.argv[1], "rb"))' "$file" 2>>"$LOG_FILE"; then
      error "TOML inválido: $file"
    fi
  done
}
if [ "$DRY_RUN" -eq 0 ]; then
  validate_toml \
    "$CONFIG_HOME/umbriel/config.toml" \
    "$CONFIG_HOME/umbriel/config/"*.toml \
    "$CONFIG_HOME/noctalia/config/umbriel/desktop.toml" \
    "$CONFIG_SRC/greeter/greetd-config.toml" \
    "$CONFIG_SRC/greeter/greeter.toml"

  KEYBINDS_FILE="$CONFIG_HOME/umbriel/config/keybinds.toml"
  for expected in \
    '"Mod+E" = { action = "spawn luciole"' \
    '"Mod+Shift+E" = { action = "spawn noctalia msg panel-toggle wallpaper"' \
    '"Mod+F" = { action = "window-toggle-maximize"' \
    '"Mod+Shift+F" = { action = "window-toggle-fullscreen"' \
    '"Mod+S" = { action = "spawn noctalia msg panel-toggle control-center media"' \
    '"Mod+Shift+S" = { action = "spawn noctalia msg settings-toggle"'; do
    grep -qF "$expected" "$KEYBINDS_FILE" || error "atalho ausente em keybinds.toml: $expected"
  done
  grep -qE '"Mod\+B" = \{ action = "spawn brave' "$KEYBINDS_FILE" \
    || error "atalho Super+B (Brave) ausente em keybinds.toml"
  grep -q 'enabled = false' "$CONFIG_HOME/umbriel/config/appearance.toml" \
    || error "blur não está desligado em appearance.toml"

  if command -v umbriel >/dev/null 2>&1; then
    if timeout 20 umbriel config validate >>"$LOG_FILE" 2>&1; then
      log "  umbriel config validate: OK"
    else
      error "umbriel config validate falhou (veja o log)."
    fi
  else
    warn "binário umbriel não encontrado; validação do compositor fica para a máquina física."
  fi
  if command -v noctalia >/dev/null 2>&1; then
    if timeout 20 noctalia config validate >>"$LOG_FILE" 2>&1; then
      log "  noctalia config validate: OK"
    else
      error "noctalia config validate falhou (veja o log)."
    fi
    if timeout 20 noctalia msg --help >"$RENDER_DIR/noctalia-help.txt" 2>&1; then
      grep -q 'panel-toggle' "$RENDER_DIR/noctalia-help.txt" \
        || warn "noctalia msg --help não lista panel-toggle; confira os IPC desta versão."
      grep -q 'settings-toggle' "$RENDER_DIR/noctalia-help.txt" \
        || warn "noctalia msg --help não lista settings-toggle; confira os IPC desta versão."
    fi
  else
    warn "binário noctalia não encontrado; IPC não conferido nesta máquina."
  fi
  if command -v luciole >/dev/null 2>&1 && [ -f "$CONFIG_HOME/luciole/config.toml" ]; then
    timeout 20 luciole config validate "$CONFIG_HOME/luciole/config.toml" >>"$LOG_FILE" 2>&1 \
      && log "  luciole config validate: OK" \
      || warn "luciole config validate falhou (veja o log)."
  fi
  command -v playerctl >/dev/null 2>&1 \
    || warn "playerctl (MPRIS) não encontrado."
  if [ "$LEGACY_INTEL" -eq 1 ] && command -v vainfo >/dev/null 2>&1; then
    LIBVA_DRIVER_NAME=i965 timeout 20 vainfo >"$RENDER_DIR/vainfo.txt" 2>&1 \
      && log "  vainfo (i965): OK — $(grep -m1 'Driver version' "$RENDER_DIR/vainfo.txt" || true)" \
      || warn "vainfo com i965 falhou fora da sessão gráfica; confirme dentro do Umbriel."
  fi
fi

# --- Greeter: preparar sem trocar o login --------------------------------------
GREETER_TOML_DEST="${SYSTEM_ROOT}/var/lib/noctalia-greeter/greeter.toml"
GREETD_CONFIG_DEST="${SYSTEM_ROOT}/etc/greetd/config.toml"
SESSIONS_DIR="${SYSTEM_ROOT}/usr/share/wayland-sessions"
[ -d "$SESSIONS_DIR" ] || SESSIONS_DIR="/usr/share/wayland-sessions"

greeter_ready() {
  local ok=1
  [ -f "$SESSIONS_DIR/umbriel.desktop" ] || { warn "sessão Umbriel não encontrada em $SESSIONS_DIR/umbriel.desktop"; ok=0; }
  if [ -z "$SYSTEM_ROOT" ] && ! command -v noctalia-greeter-session >/dev/null 2>&1; then
    warn "noctalia-greeter-session não encontrado no PATH"; ok=0
  fi
  if command -v noctalia-greeter >/dev/null 2>&1; then
    if timeout 20 noctalia-greeter sessions >"$RENDER_DIR/greeter-sessions.txt" 2>&1; then
      grep -qi 'umbriel' "$RENDER_DIR/greeter-sessions.txt" \
        || { warn "noctalia-greeter sessions não lista Umbriel"; ok=0; }
      log "  sessões do Greeter: $(tr '\n' ' ' < "$RENDER_DIR/greeter-sessions.txt")"
    else
      warn "noctalia-greeter sessions falhou (veja o log)"; ok=0
    fi
  fi
  [ "$ok" -eq 1 ]
}

prepare_greeter() {
  # Instala só o greeter.toml (sessão padrão Umbriel). Não habilita greetd.
  if [ -n "$SYSTEM_ROOT" ]; then
    deploy_file "$CONFIG_SRC/greeter/greeter.toml" "$GREETER_TOML_DEST"
    return 0
  fi
  [ "$CONFIG_ONLY" -eq 1 ] && { log "Greeter: preparação de sistema pulada (--config-only)."; return 0; }
  confirm "Preparar o Noctalia Greeter (gravar $GREETER_TOML_DEST com sudo, sem trocar o login)?" \
    || { warn "preparação do Greeter recusada; login atual intacto."; return 0; }
  sudo -v || fail "sudo não autorizado para preparar o Greeter."
  if command -v systemd-tmpfiles >/dev/null 2>&1; then
    # shellcheck disable=SC2024
    sudo systemd-tmpfiles --create noctalia-greeter.conf >>"$LOG_FILE" 2>&1 || true
  fi
  if id greeter >/dev/null 2>&1; then
    # shellcheck disable=SC2024
    sudo usermod -d /var/lib/noctalia-greeter -s /usr/bin/nologin greeter >>"$LOG_FILE" 2>&1 || true
  else
    warn "usuário 'greeter' não existe; o pacote noctalia-greeter deveria criá-lo."
  fi
  deploy_file "$CONFIG_SRC/greeter/greeter.toml" "$GREETER_TOML_DEST" 1
  if id greeter >/dev/null 2>&1; then
    sudo chown greeter:greeter "$GREETER_TOML_DEST" 2>/dev/null || true
    sudo chmod 0750 /var/lib/noctalia-greeter 2>/dev/null || true
  fi
  log "Greeter preparado (login atual NÃO foi trocado)."
}

switch_login_manager() {
  log "Trocando o gerenciador de login para greetd + Noctalia Greeter (vale no próximo boot)..."
  log "Rollback se algo der errado: Ctrl+Alt+F2, login no TTY e rode:"
  log "  sudo systemctl disable greetd.service && sudo systemctl enable <gerenciador-anterior>"
  if [ -n "$SYSTEM_ROOT" ]; then
    deploy_file "$CONFIG_SRC/greeter/greetd-config.toml" "$GREETD_CONFIG_DEST"
    log "  [system-root] greetd habilitado apenas no prefixo de teste."
    return 0
  fi
  sudo -v || fail "sudo não autorizado para trocar o gerenciador de login."
  # Registra o gerenciador anterior uma única vez (rollback/uninstall).
  if [ ! -f "$STATE_DIR/previous-display-manager.txt" ]; then
    local previous=""
    previous="$(readlink /etc/systemd/system/display-manager.service 2>/dev/null || true)"
    printf '%s\n' "${previous:-nenhum}" > "$STATE_DIR/previous-display-manager.txt"
    log "  gerenciador anterior registrado: ${previous:-nenhum}"
  fi
  deploy_file "$CONFIG_SRC/greeter/greetd-config.toml" "$GREETD_CONFIG_DEST" 1
  # enable --force só troca o symlink display-manager.service para o próximo
  # boot; o gerenciador da sessão atual NÃO é parado.
  # shellcheck disable=SC2024
  sudo systemctl enable --force greetd.service >>"$LOG_FILE" 2>&1 \
    || fail "systemctl enable greetd falhou; login atual não foi parado. Veja o log."
  log "greetd habilitado para o próximo boot. A sessão atual continua intacta."
}

GREETER_OK=0
if [ "$DRY_RUN" -eq 0 ] && greeter_ready; then GREETER_OK=1; fi
if [ "$DRY_RUN" -eq 1 ]; then
  log "Greeter seria preparado sem trocar o login (troca só com confirmação)."
elif [ "${#ERRORS[@]}" -eq 0 ]; then
  prepare_greeter
else
  warn "Greeter não preparado porque houve erros de validação."
fi

# --- Manifesto ------------------------------------------------------------------
if [ "$DRY_RUN" -eq 0 ] && [ "${#NEW_MANIFEST[@]}" -gt 0 ]; then
  # Preserva entradas antigas de arquivos não tocados nesta execução.
  for dest in "${!MANIFEST_EXISTED[@]}"; do
    if [ -z "${NEW_MANIFEST[$dest]:-}" ] && [ -f "$MANIFEST" ]; then
      local_line="$(grep -F "$dest"$'\t' "$MANIFEST" | head -n1 || true)"
      [ -n "$local_line" ] && NEW_MANIFEST["$dest"]="$local_line"
    fi
  done
  : > "$MANIFEST.tmp"
  for dest in "${!NEW_MANIFEST[@]}"; do
    printf '%s\n' "${NEW_MANIFEST[$dest]}" >> "$MANIFEST.tmp"
  done
  sort -o "$MANIFEST.tmp" "$MANIFEST.tmp"
  mv "$MANIFEST.tmp" "$MANIFEST"
  log "Manifesto: $MANIFEST"
  [ -d "$BACKUP_DIR" ] && log "Backups desta execução: $BACKUP_DIR"
fi

# --- Conclusão --------------------------------------------------------------------
if [ "${#ERRORS[@]}" -gt 0 ]; then
  log ""
  log "== Instalação terminou COM ERROS =="
  for e in "${ERRORS[@]}"; do log "  - $e"; done
  log "Log completo: $LOG_FILE"
  exit 1
fi

if [ "$DRY_RUN" -eq 1 ]; then
  log ""
  log "Dry-run concluído: nenhum arquivo foi alterado."
  exit 0
fi

log ""
log "== Umbriel + Noctalia instalados e configurações validadas =="
log "Atalhos: Super+E arquivos | Super+B Brave | Super+F maximizar | Super+Shift+F fullscreen"
log "         Super+Shift+E wallpapers | Super+S mídia | Super+Shift+S configurações do Noctalia"
log "         Super+botão esquerdo move | Super+botão direito redimensiona"
if [ "${#WARNINGS[@]}" -gt 0 ]; then
  log "Avisos/incompatibilidades:"
  for w in "${WARNINGS[@]}"; do log "  - $w"; done
fi
log "Log: $LOG_FILE"
log "Ainda depende do hardware físico: login na sessão Umbriel, atalhos em sessão DRM,"
log "Brave/GeForce NOW, Prism/Minecraft, compartilhamento de tela, áudio/MPRIS e captura do mouse."

if command -v notify-send >/dev/null 2>&1; then
  notify-send "Umbriel Setup" "Umbriel, Noctalia e Greeter instalados e validados. Veja o terminal para os próximos passos." \
    >/dev/null 2>&1 || true
fi

# Troca de login e reboot: só com confirmação explícita, nunca pelo --yes.
if [ "$SWITCH_DM" -eq 0 ] && [ "$CONFIG_ONLY" -eq 0 ] && [ "$GREETER_OK" -eq 1 ]; then
  if ask_default_no "Trocar o gerenciador de login para greetd + Noctalia Greeter no próximo boot?"; then
    SWITCH_DM=1
  else
    log "Gerenciador de login mantido. Para trocar depois: bash install.sh --switch-login-manager"
  fi
fi
if [ "$SWITCH_DM" -eq 1 ]; then
  if [ "$GREETER_OK" -eq 1 ] || [ -n "$SYSTEM_ROOT" ]; then
    switch_login_manager
    # Atualiza o manifesto com o arquivo de sistema recém-implantado.
    if [ "${#NEW_MANIFEST[@]}" -gt 0 ]; then
      : > "$MANIFEST.tmp"
      for dest in "${!NEW_MANIFEST[@]}"; do printf '%s\n' "${NEW_MANIFEST[$dest]}" >> "$MANIFEST.tmp"; done
      sort -o "$MANIFEST.tmp" "$MANIFEST.tmp" && mv "$MANIFEST.tmp" "$MANIFEST"
    fi
  else
    fail "Greeter não validado; gerenciador de login NÃO foi trocado."
  fi
fi

if [ "$CONFIG_ONLY" -eq 0 ] && ask_default_no "Reiniciar agora para testar a sessão Umbriel?"; then
  log "Reiniciando a pedido do usuário..."
  sudo systemctl reboot
else
  log "Sem reiniciar. Saia da sessão e escolha Umbriel no login, ou reinicie quando quiser."
fi
