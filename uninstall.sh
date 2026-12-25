#!/usr/bin/env bash
# Umbriel Setup — desinstalador
# Restaura os backups registrados no manifesto e remove só o que este
# instalador implantou. Não apaga dados do Brave/Prism, não remove a
# sessão anterior (ex.: Niri) e só remove pacotes com opt-in explícito.
set -euo pipefail

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/umbriel-setup"
MANIFEST="$STATE_DIR/manifest.tsv"
DRY_RUN=0
ASSUME_YES=0
REMOVE_PACKAGES=0
PURGE_STATE=0

usage() {
  cat <<'EOF'
Uso: bash uninstall.sh [opções]
  --dry-run          mostrar o que seria restaurado/removido, sem alterar
  --yes              confirmar a restauração (não confirma remoção de pacotes)
  --remove-packages  também remover os pacotes principais (pergunta separada)
  --purge-state      ao final, apagar backups/logs/manifesto arquivado (pergunta separada)
  -h, --help         esta ajuda
EOF
}
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --yes) ASSUME_YES=1 ;;
    --remove-packages) REMOVE_PACKAGES=1 ;;
    --purge-state) PURGE_STATE=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Opção desconhecida: $arg" >&2; usage >&2; exit 2 ;;
  esac
done

TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
LOG_FILE="$STATE_DIR/uninstall-$TIMESTAMP.log"
log() {
  if [ "$DRY_RUN" -eq 1 ]; then printf '%s\n' "$*";
  else mkdir -p "$STATE_DIR"; printf '%s\n' "$*" | tee -a "$LOG_FILE"; fi
}
confirm() {
  [ "$ASSUME_YES" -eq 1 ] && return 0
  [ -t 0 ] || return 1
  printf '%s [s/N] ' "$1"
  local answer=""; read -r answer || true
  case "$answer" in s|S|sim|SIM|y|Y|yes) return 0 ;; *) return 1 ;; esac
}
ask_default_no() {
  [ -t 0 ] || return 1
  printf '%s [s/N] ' "$1"
  local answer=""; read -r answer || true
  case "$answer" in s|S|sim|SIM|y|Y|yes) return 0 ;; *) return 1 ;; esac
}
sha256_of() { sha256sum "$1" | awk '{print $1}'; }
needs_sudo() { case "$1" in /etc/*|/var/*|/usr/*) return 0 ;; *) return 1 ;; esac; }

log "== Umbriel Setup — desinstalação =="
[ "$DRY_RUN" -eq 1 ] && log "(dry-run: nada será alterado)"

if [ ! -f "$MANIFEST" ]; then
  log "Manifesto não encontrado em $MANIFEST — nada registrado para restaurar."
  log "Se você instalou manualmente, remova ~/.config/umbriel e revise ~/.config/noctalia."
  exit 0
fi

log "Arquivos registrados no manifesto:"
while IFS=$'\t' read -r dest backup sha existed; do
  [ -n "$dest" ] || continue
  if [ "$existed" = "1" ] && [ "$backup" != "-" ]; then
    log "  restaurar: $dest (backup: $backup)"
  elif [ "$existed" = "1" ]; then
    log "  manter (existia e não há backup): $dest"
  else
    log "  remover (criado pelo instalador): $dest"
  fi
done < "$MANIFEST"

if [ "$DRY_RUN" -eq 0 ]; then
  confirm "Restaurar backups e remover os arquivos implantados?" \
    || { log "Desinstalação cancelada; nada foi alterado."; exit 0; }
fi

# 1. Gerenciador de login primeiro: restaurar o anterior antes de mexer
#    em qualquer arquivo do Greeter (ordem segura contra lockout).
PREVIOUS_DM_FILE="$STATE_DIR/previous-display-manager.txt"
if [ -f "$PREVIOUS_DM_FILE" ]; then
  PREVIOUS_DM="$(cat "$PREVIOUS_DM_FILE")"
  if [ "$DRY_RUN" -eq 1 ]; then
    log "[dry-run] restauraria o gerenciador de login anterior: $PREVIOUS_DM"
  elif [ "$PREVIOUS_DM" != "nenhum" ] && [ -n "$PREVIOUS_DM" ]; then
    PREVIOUS_UNIT="$(basename "$PREVIOUS_DM")"
    log "Restaurando gerenciador de login anterior: $PREVIOUS_UNIT"
    # shellcheck disable=SC2024
    sudo systemctl disable greetd.service >>"$LOG_FILE" 2>&1 || true
    # shellcheck disable=SC2024
    sudo systemctl enable --force "$PREVIOUS_UNIT" >>"$LOG_FILE" 2>&1 \
      || log "AVISO: não consegui reabilitar $PREVIOUS_UNIT; faça manualmente por TTY (Ctrl+Alt+F2)."
  else
    log "Nenhum gerenciador anterior registrado; desabilitando greetd."
    # shellcheck disable=SC2024
    sudo systemctl disable greetd.service >>"$LOG_FILE" 2>&1 || true
  fi
fi

# 2. Restaurar/remover arquivos do manifesto.
RESTORED=0; REMOVED=0; KEPT=0
while IFS=$'\t' read -r dest backup sha existed; do
  [ -n "$dest" ] || continue
  # Se o usuário editou o arquivo depois da instalação, não sobrescrever
  # em silêncio: avisar e manter (o backup continua guardado).
  if [ -f "$dest" ] && [ "$(sha256_of "$dest")" != "$sha" ]; then
    log "  mantido (editado depois da instalação): $dest"
    [ "$backup" != "-" ] && log "    backup original continua em: $backup"
    KEPT=$((KEPT + 1))
    continue
  fi
  if [ "$DRY_RUN" -eq 1 ]; then
    continue
  fi
  if [ "$existed" = "1" ] && [ "$backup" != "-" ] && [ -e "$backup" ]; then
    if needs_sudo "$dest"; then
      sudo mkdir -p "$(dirname "$dest")"
      sudo cp -a "$backup" "$dest"
    else
      mkdir -p "$(dirname "$dest")"
      cp -a "$backup" "$dest"
    fi
    log "  restaurado: $dest"
    RESTORED=$((RESTORED + 1))
  elif [ "$existed" = "1" ]; then
    log "  mantido (existia antes, sem backup): $dest"
    KEPT=$((KEPT + 1))
  else
    if needs_sudo "$dest"; then sudo rm -f "$dest"; else rm -f "$dest"; fi
    log "  removido: $dest"
    REMOVED=$((REMOVED + 1))
  fi
done < "$MANIFEST"

if [ "$DRY_RUN" -eq 1 ]; then
  log "Dry-run concluído: nada foi alterado."
  exit 0
fi
log "Resumo: $RESTORED restaurados, $REMOVED removidos, $KEPT mantidos."
log "Dados do Brave/Prism Launcher e a sessão anterior não foram tocados."
log "Backups e logs continuam em $STATE_DIR (apague manualmente se quiser)."

# 3. Pacotes: só com opt-in e confirmação separada. Remove apenas os
#    pacotes principais deste setup, sem -Rns em dependências compartilhadas
#    (PipeWire, portais etc. podem ser usados por outra sessão).
if [ "$REMOVE_PACKAGES" -eq 1 ]; then
  PACKAGES=(umbriel noctalia-greeter xdg-desktop-portal-umbriel luciole brave-bin prismlauncher)
  log "Pacotes que seriam removidos: ${PACKAGES[*]}"
  log "(Noctalia, PipeWire e portais compartilhados NÃO são removidos.)"
  if ask_default_no "Remover esses pacotes com sudo pacman -R?"; then
    sudo pacman -R "${PACKAGES[@]}" 2>&1 | tee -a "$LOG_FILE" \
      || log "AVISO: pacman -R falhou (dependências?); veja o log."
  else
    log "Pacotes mantidos."
  fi
fi

# Arquiva o manifesto para uma segunda execução não repetir o trabalho.
mv "$MANIFEST" "$MANIFEST.uninstalled-$TIMESTAMP"
log "Manifesto arquivado. Log: $LOG_FILE"
if [ "$PURGE_STATE" -eq 1 ]; then
  if ask_default_no "Apagar backups, logs e manifesto em $STATE_DIR? (sem volta)"; then
    rm -rf "$STATE_DIR"
    printf 'Estado apagado: %s\n' "$STATE_DIR"
  else
    log "Estado mantido em $STATE_DIR."
  fi
fi
log "Desinstalação concluída. Reinicie ou troque de sessão quando quiser."
