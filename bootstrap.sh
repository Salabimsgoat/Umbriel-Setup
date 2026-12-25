#!/usr/bin/env bash
# Umbriel Setup — bootstrap para CachyOS
# Baixa o prompt.md (com verificação SHA-256 embutida neste arquivo),
# clona o repositório na mesma versão, garante o OpenCode pelo método
# oficial e abre o OpenCode para o usuário autenticar e carregar o prompt.
# Revise este arquivo antes de executar. Nada aqui usa sudo.
set -euo pipefail

REPO_URL="${UMBRIEL_SETUP_REPO_URL:-https://github.com/Salabimsgoat/Umbriel-Setup.git}"
RAW_BASE="${UMBRIEL_SETUP_RAW_BASE:-https://raw.githubusercontent.com/Salabimsgoat/Umbriel-Setup/main}"
OPENCODE_INSTALLER_URL="${UMBRIEL_SETUP_OPENCODE_INSTALLER_URL:-https://opencode.ai/v2/install}"
OS_RELEASE_FILE="${UMBRIEL_SETUP_OS_RELEASE:-/etc/os-release}"
# SHA-256 esperado do prompt.md desta versão. Se o repositório publicar um
# prompt novo, este bootstrap antigo aborta em vez de executar outra coisa:
# baixe o bootstrap.sh novo e revise-o.
PROMPT_SHA256="d125c1e00a58e324d15c07b8a3f7795fd92d8596c1ad0079025989dea1f4182f"
# Idem para o install.sh do clone: o que vai rodar é exatamente o que
# foi revisado nesta versão do bootstrap.
INSTALL_SHA256="c444243be3d1fa00476165a975e861e251b232073c2731e6030ee5edfc1b57e4"
VERSION="1.1.0"

ASSUME_YES=0
NO_LAUNCH=0
SKIP_OPENCODE=0
for arg in "$@"; do
  case "$arg" in
    --yes) ASSUME_YES=1 ;;
    --no-launch) NO_LAUNCH=1 ;;
    --skip-opencode) SKIP_OPENCODE=1 ;;
    -h|--help)
      cat <<'EOF'
Uso: bash bootstrap.sh [--yes] [--no-launch] [--skip-opencode]
  --yes            não pedir confirmação para instalar o OpenCode
  --no-launch      baixar e preparar tudo, sem abrir o OpenCode
  --skip-opencode  não verificar/instalar o OpenCode (só com --no-launch)
EOF
      exit 0 ;;
    *) echo "Opção desconhecida: $arg (use --help)" >&2; exit 2 ;;
  esac
done
if [ "$SKIP_OPENCODE" -eq 1 ] && [ "$NO_LAUNCH" -eq 0 ]; then
  echo "--skip-opencode exige --no-launch." >&2; exit 2
fi

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/umbriel-setup"
mkdir -p "$STATE_DIR"
LOG_FILE="$STATE_DIR/bootstrap-$(date +%Y%m%d-%H%M%S).log"
log() { printf '%s\n' "$*" | tee -a "$LOG_FILE"; }
# Etapas coloridas no terminal (sem cor no log nem com NO_COLOR).
step() {
  if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    printf '\033[1;35m[%s]\033[0m %s\n' "$1" "$2"
  else
    printf '[%s] %s\n' "$1" "$2"
  fi
  printf '[%s] %s\n' "$1" "$2" >> "$LOG_FILE"
}
fail() { log "ERRO: $*"; log "Log: $LOG_FILE"; exit 1; }

confirm() {
  [ "$ASSUME_YES" -eq 1 ] && return 0
  printf '%s [s/N] ' "$1"
  local answer=""
  read -r answer || true
  case "$answer" in s|S|sim|SIM|y|Y|yes) return 0 ;; *) return 1 ;; esac
}

download() { # download <url> <destino>
  if [[ "$1" == https://* ]]; then
    curl -fsSL --retry 3 --retry-delay 2 --retry-all-errors --proto '=https' --tlsv1.2 -o "$2" "$1"
  elif [[ "$1" == file://* && -n "${UMBRIEL_SETUP_RAW_BASE:-}" ]]; then
    # Somente para os testes locais (test.sh), via variável explícita.
    curl -fsSL -o "$2" "$1"
  else
    fail "URL de download não permitida: $1"
  fi
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}';
  else shasum -a 256 "$1" | awk '{print $1}'; fi
}

log "== Umbriel Setup v$VERSION — bootstrap =="
log "Log: $LOG_FILE"

step "1/5" "Detectando o sistema"
# 1. Detectar CachyOS
[ -r "$OS_RELEASE_FILE" ] || fail "não consegui ler $OS_RELEASE_FILE"
# shellcheck disable=SC1090
OS_ID="$(. "$OS_RELEASE_FILE" >/dev/null 2>&1; printf '%s' "${ID:-}")"
# shellcheck disable=SC1090
OS_NAME="$(. "$OS_RELEASE_FILE" >/dev/null 2>&1; printf '%s' "${PRETTY_NAME:-desconhecido}")"
if [ "$OS_ID" != "cachyos" ]; then
  fail "este instalador é para CachyOS; detectado: $OS_NAME (ID=$OS_ID). Nada foi alterado."
fi
log "Sistema detectado: $OS_NAME"

step "2/5" "Preparando a pasta de downloads"
# 2. Pasta de downloads do usuário (xdg-user-dir, com fallback)
DOWNLOAD_DIR=""
if command -v xdg-user-dir >/dev/null 2>&1; then
  DOWNLOAD_DIR="$(xdg-user-dir DOWNLOAD 2>/dev/null || true)"
fi
# xdg-user-dir devolve $HOME quando a pasta não está configurada.
if [ -z "$DOWNLOAD_DIR" ] || [ "$DOWNLOAD_DIR" = "$HOME" ]; then
  DOWNLOAD_DIR="$HOME/Downloads"
fi
mkdir -p "$DOWNLOAD_DIR" || fail "não consegui criar $DOWNLOAD_DIR"
FREE_MB="$(df -Pm "$DOWNLOAD_DIR" 2>/dev/null | awk 'NR==2 {print $4}')"
if [ -n "$FREE_MB" ] && [ "$FREE_MB" -lt 1024 ]; then
  log "AVISO: só ${FREE_MB} MB livres em $DOWNLOAD_DIR; OpenCode e pacotes podem não caber."
fi
log "Pasta de downloads: $DOWNLOAD_DIR"

command -v curl >/dev/null 2>&1 || fail "curl não encontrado; instale com: sudo pacman -S curl"
command -v git >/dev/null 2>&1 || fail "git não encontrado; instale com: sudo pacman -S git"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

step "3/5" "Baixando e verificando o prompt.md"
# 3. Baixar o prompt.md do próprio repositório e verificar a integridade
log "Baixando prompt.md de $RAW_BASE/prompt.md"
download "$RAW_BASE/prompt.md" "$TMP_DIR/prompt.md" \
  || fail "download do prompt.md falhou"
[ -s "$TMP_DIR/prompt.md" ] || fail "prompt.md baixado está vazio"
grep -q '^# Umbriel Setup — Prompt para o OpenCode' "$TMP_DIR/prompt.md" \
  || fail "prompt.md baixado não tem o cabeçalho esperado; abortando"
ACTUAL_SHA="$(sha256_of "$TMP_DIR/prompt.md")"
if [ "$ACTUAL_SHA" != "$PROMPT_SHA256" ]; then
  fail "SHA-256 do prompt.md não confere (esperado $PROMPT_SHA256, obtido $ACTUAL_SHA). Baixe o bootstrap.sh atual do repositório, revise e tente de novo. Nada foi executado."
fi
log "Integridade do prompt.md verificada (SHA-256 $ACTUAL_SHA)"

PROMPT_PATH="$DOWNLOAD_DIR/prompt.md"
if [ -f "$PROMPT_PATH" ] && ! cmp -s "$TMP_DIR/prompt.md" "$PROMPT_PATH"; then
  BACKUP_PATH="$PROMPT_PATH.bak-$(date +%Y%m%d-%H%M%S)"
  cp -a "$PROMPT_PATH" "$BACKUP_PATH"
  log "prompt.md anterior preservado em: $BACKUP_PATH"
fi
install -m 0644 "$TMP_DIR/prompt.md" "$PROMPT_PATH"
log "Prompt baixado em: $PROMPT_PATH"

step "4/5" "Clonando o repositório e verificando o install.sh"
# 4. Clonar/atualizar o repositório (install.sh + config/ na mesma versão)
REPO_DIR="$DOWNLOAD_DIR/umbriel-setup"
if [ -d "$REPO_DIR/.git" ]; then
  log "Atualizando repositório existente em $REPO_DIR"
  git -C "$REPO_DIR" pull --ff-only >>"$LOG_FILE" 2>&1 \
    || fail "git pull falhou em $REPO_DIR (veja o log); nada foi executado"
elif [ -e "$REPO_DIR" ]; then
  MOVED="$REPO_DIR.bak-$(date +%Y%m%d-%H%M%S)"
  mv "$REPO_DIR" "$MOVED"
  log "Pasta existente movida para: $MOVED"
  git clone --depth 1 "$REPO_URL" "$REPO_DIR" >>"$LOG_FILE" 2>&1 \
    || fail "git clone falhou (veja o log)"
else
  git clone --depth 1 "$REPO_URL" "$REPO_DIR" >>"$LOG_FILE" 2>&1 \
    || fail "git clone falhou (veja o log)"
fi
# O prompt do clone tem que ser exatamente o prompt verificado.
CLONE_SHA="$(sha256_of "$REPO_DIR/prompt.md")"
[ "$CLONE_SHA" = "$PROMPT_SHA256" ] \
  || fail "prompt.md do repositório clonado difere do verificado; abortando sem executar"
INSTALL_CLONE_SHA="$(sha256_of "$REPO_DIR/install.sh")"
[ "$INSTALL_CLONE_SHA" = "$INSTALL_SHA256" ] \
  || fail "install.sh do repositório clonado difere do esperado nesta versão; baixe o bootstrap.sh atual, revise e tente de novo. Nada foi executado."
log "Integridade do install.sh verificada (SHA-256 $INSTALL_CLONE_SHA)"
REPO_COMMIT="$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo desconhecido)"
log "Repositório pronto em: $REPO_DIR (commit $REPO_COMMIT)"

step "5/5" "Garantindo o OpenCode (método oficial, sem sudo)"
# 5. Garantir o OpenCode (método oficial, como usuário, sem sudo)
find_opencode() {
  if command -v opencode >/dev/null 2>&1; then command -v opencode; return 0; fi
  local candidate
  for candidate in "$HOME/.opencode/bin/opencode" "$HOME/.local/bin/opencode"; do
    [ -x "$candidate" ] && { printf '%s\n' "$candidate"; return 0; }
  done
  return 1
}

OPENCODE_BIN=""
if [ "$SKIP_OPENCODE" -eq 1 ]; then
  log "Verificação do OpenCode pulada (--skip-opencode)."
elif OPENCODE_BIN="$(find_opencode)"; then
  log "OpenCode encontrado: $OPENCODE_BIN ($("$OPENCODE_BIN" --version 2>/dev/null || echo 'versão desconhecida'))"
else
  log "OpenCode não encontrado."
  log "Método oficial: instalador de $OPENCODE_INSTALLER_URL (instala em ~/.opencode/bin, sem sudo)."
  confirm "Baixar e executar o instalador oficial do OpenCode?" \
    || fail "instalação do OpenCode recusada; prompt já está em $PROMPT_PATH"
  download "$OPENCODE_INSTALLER_URL" "$TMP_DIR/opencode-install.sh" \
    || fail "download do instalador do OpenCode falhou"
  log "Instalador baixado (SHA-256 $(sha256_of "$TMP_DIR/opencode-install.sh")). Executando como usuário..."
  bash "$TMP_DIR/opencode-install.sh" >>"$LOG_FILE" 2>&1 \
    || fail "instalador do OpenCode falhou (veja o log)"
  export PATH="$HOME/.opencode/bin:$HOME/.local/bin:$PATH"
  OPENCODE_BIN="$(find_opencode)" || fail "OpenCode instalado mas não encontrado no PATH"
  log "OpenCode instalado: $OPENCODE_BIN ($("$OPENCODE_BIN" --version 2>/dev/null || echo 'versão desconhecida'))"
fi

# 6. Orientar e abrir
log ""
log "== Pronto para o OpenCode =="
log "Prompt baixado (caminho exato): $PROMPT_PATH"
log "Repositório: $REPO_DIR"
log "Dentro do OpenCode:"
log "  1. Autentique no seu provedor de IA com /connect e escolha o modelo com /models."
log "     (autenticação manual: nenhuma chave passa por este script)"
log "  2. Carregue o prompt digitando:  @prompt.md execute a instalação seguindo este prompt"
log "     (é o mesmo arquivo verificado em $PROMPT_PATH)"

if [ "$NO_LAUNCH" -eq 1 ]; then
  [ -n "$OPENCODE_BIN" ] && log "Para abrir depois: $OPENCODE_BIN $REPO_DIR"
  log "Bootstrap concluído sem abrir o OpenCode (--no-launch)."
  exit 0
fi

log "Abrindo o OpenCode em $REPO_DIR ..."
cd "$REPO_DIR"
exec "$OPENCODE_BIN" "$REPO_DIR"
