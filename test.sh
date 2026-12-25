#!/usr/bin/env bash
# Umbriel Setup — testes dos scripts (rodam em qualquer Linux, sem pacman)
# Validam sintaxe, TOML, atalhos, bootstrap com download local, implantação
# idempotente em HOME temporário e restauração do uninstall.
# NÃO provam a sessão gráfica: login, keybinds em DRM, HD 3000, Brave/GFN,
# Minecraft, portal e MPRIS só o hardware físico prova.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); printf 'ok   - %s\n' "$1"; }
bad()  { FAIL=$((FAIL + 1)); printf 'FAIL - %s\n' "$1"; }
check() { # check <nome> <comando...>
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi
}

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

echo "== Estrutura e sintaxe =="
for file in bootstrap.sh install.sh prompt.md test.sh uninstall.sh README.md VERSION CHANGELOG.md; do
  check "existe $file" test -f "$SCRIPT_DIR/$file"
done
check "existe config/" test -d "$SCRIPT_DIR/config"
for script in bootstrap.sh install.sh test.sh uninstall.sh; do
  check "bash -n $script" bash -n "$SCRIPT_DIR/$script"
done
if command -v shellcheck >/dev/null 2>&1; then
  check "shellcheck" shellcheck -S warning \
    "$SCRIPT_DIR/bootstrap.sh" "$SCRIPT_DIR/install.sh" \
    "$SCRIPT_DIR/test.sh" "$SCRIPT_DIR/uninstall.sh"
else
  echo "skip - shellcheck não instalado nesta máquina"
fi
if [ -f "$SCRIPT_DIR/SHA256SUMS" ]; then
  check "SHA256SUMS confere" bash -c "cd '$SCRIPT_DIR' && sha256sum -c SHA256SUMS"
fi

echo "== TOML e atalhos =="
if command -v python3 >/dev/null 2>&1; then
  check "todos os TOML de config/ fazem parse" python3 - "$SCRIPT_DIR/config" <<'PYEOF'
import pathlib, sys, tomllib
files = list(pathlib.Path(sys.argv[1]).rglob("*.toml"))
assert files, "nenhum TOML encontrado"
for path in files:
    tomllib.load(open(path, "rb"))
PYEOF
else
  echo "skip - python3 não instalado; TOML não validado"
fi
KEYBINDS="$SCRIPT_DIR/config/umbriel/config/keybinds.toml"
for expected in \
  '"Mod+E" = { action = "spawn luciole"' \
  '"Mod+B" = { action = "spawn brave"' \
  '"Mod+F" = { action = "window-toggle-maximize"' \
  '"Mod+Shift+F" = { action = "window-toggle-fullscreen"' \
  '"Mod+Shift+E" = { action = "spawn noctalia msg panel-toggle wallpaper"' \
  '"Mod+S" = { action = "spawn noctalia msg panel-toggle control-center media"' \
  '"Mod+Shift+S" = { action = "spawn noctalia msg settings-toggle"'; do
  check "atalho $expected" grep -qF "$expected" "$KEYBINDS"
done
check "sem bind de mouse (move/resize nativos preservados)" \
  bash -c "! grep -qE 'Mouse(Left|Right)' '$KEYBINDS'"
check "blur desligado" grep -q 'enabled = false' \
  "$SCRIPT_DIR/config/umbriel/config/appearance.toml"
check "layout scrolling nativo" grep -q 'mode = "scrolling"' \
  "$SCRIPT_DIR/config/umbriel/config/layout.toml"
check "XWayland ligado" grep -q 'xwayland = true' \
  "$SCRIPT_DIR/config/umbriel/config/general.toml"
check "bootstrap embute o SHA-256 do install.sh atual" bash -c \
  "grep -q \"INSTALL_SHA256=\\\"$(sha256sum "$SCRIPT_DIR/install.sh" | awk '{print $1}')\\\"\" '$SCRIPT_DIR/bootstrap.sh'"
check "prompt tem cabeçalho esperado" \
  grep -q '^# Umbriel Setup — Prompt para o OpenCode' "$SCRIPT_DIR/prompt.md"

# Fixture: cópia do repositório como repo git local para o bootstrap clonar.
FIXTURE="$TMP_ROOT/fixture-repo"
mkdir -p "$FIXTURE"
cp -a "$SCRIPT_DIR/bootstrap.sh" "$SCRIPT_DIR/install.sh" "$SCRIPT_DIR/prompt.md" \
      "$SCRIPT_DIR/test.sh" "$SCRIPT_DIR/uninstall.sh" "$SCRIPT_DIR/README.md" \
      "$SCRIPT_DIR/VERSION" "$SCRIPT_DIR/CHANGELOG.md" "$SCRIPT_DIR/config" "$FIXTURE/"
[ -f "$SCRIPT_DIR/SHA256SUMS" ] && cp -a "$SCRIPT_DIR/SHA256SUMS" "$FIXTURE/"
git -C "$FIXTURE" init -q
git -C "$FIXTURE" add -A
git -C "$FIXTURE" -c user.email=test@example.invalid -c user.name=Test \
  commit -qm "fixture" >/dev/null

FAKE_BIN="$TMP_ROOT/fake-bin"
mkdir -p "$FAKE_BIN"
cat > "$FAKE_BIN/opencode" <<'EOF'
#!/usr/bin/env bash
[ "${1:-}" = "--version" ] && echo "opencode-test 0.0.0"
exit 0
EOF
cat > "$FAKE_BIN/xdg-user-dir" <<'EOF'
#!/usr/bin/env bash
echo "$HOME/DownloadsCustom"
EOF
chmod +x "$FAKE_BIN/opencode" "$FAKE_BIN/xdg-user-dir"

CACHYOS_OS_RELEASE="$TMP_ROOT/os-release-cachyos"
printf 'ID=cachyos\nPRETTY_NAME="CachyOS (teste)"\n' > "$CACHYOS_OS_RELEASE"
UBUNTU_OS_RELEASE="$TMP_ROOT/os-release-ubuntu"
printf 'ID=ubuntu\nPRETTY_NAME="Ubuntu (teste)"\n' > "$UBUNTU_OS_RELEASE"

run_bootstrap() { # run_bootstrap <home> <os-release> [bootstrap]
  local home="$1" os_release="$2" bootstrap="${3:-$SCRIPT_DIR/bootstrap.sh}"
  mkdir -p "$home"
  HOME="$home" PATH="$FAKE_BIN:$PATH" \
  UMBRIEL_SETUP_OS_RELEASE="$os_release" \
  UMBRIEL_SETUP_RAW_BASE="file://$FIXTURE" \
  UMBRIEL_SETUP_REPO_URL="$FIXTURE" \
    bash "$bootstrap" --no-launch --yes
}

echo "== Bootstrap (download local, OpenCode falso no PATH) =="
BOOT_HOME="$TMP_ROOT/boot-home"
if run_bootstrap "$BOOT_HOME" "$CACHYOS_OS_RELEASE" >"$TMP_ROOT/bootstrap.log" 2>&1; then
  ok "bootstrap conclui no CachyOS simulado"
else
  bad "bootstrap conclui no CachyOS simulado"; sed 's/^/    /' "$TMP_ROOT/bootstrap.log"
fi
check "prompt baixado na pasta do xdg-user-dir" \
  test -f "$BOOT_HOME/DownloadsCustom/prompt.md"
check "repositório clonado ao lado do prompt" \
  test -f "$BOOT_HOME/DownloadsCustom/umbriel-setup/install.sh"
check "prompt baixado idêntico ao do repositório" \
  cmp -s "$BOOT_HOME/DownloadsCustom/prompt.md" "$SCRIPT_DIR/prompt.md"
check "bootstrap informa o caminho exato do prompt" \
  grep -qF "$BOOT_HOME/DownloadsCustom/prompt.md" "$TMP_ROOT/bootstrap.log"

if run_bootstrap "$TMP_ROOT/boot-home-ubuntu" "$UBUNTU_OS_RELEASE" >"$TMP_ROOT/bootstrap-ubuntu.log" 2>&1; then
  bad "bootstrap recusa sistema que não é CachyOS"
else
  ok "bootstrap recusa sistema que não é CachyOS"
fi

TAMPERED_BOOTSTRAP="$TMP_ROOT/bootstrap-tampered.sh"
sed 's/^PROMPT_SHA256=.*/PROMPT_SHA256="0000000000000000000000000000000000000000000000000000000000000000"/' \
  "$SCRIPT_DIR/bootstrap.sh" > "$TAMPERED_BOOTSTRAP"
if run_bootstrap "$TMP_ROOT/boot-home-tamper" "$CACHYOS_OS_RELEASE" "$TAMPERED_BOOTSTRAP" \
     >"$TMP_ROOT/bootstrap-tamper.log" 2>&1; then
  bad "bootstrap aborta com SHA-256 errado"
else
  ok "bootstrap aborta com SHA-256 errado"
fi
check "nada instalado após falha de integridade" \
  bash -c "test ! -e '$TMP_ROOT/boot-home-tamper/DownloadsCustom/prompt.md'"

echo "== Install config-only + idempotência + uninstall =="
INSTALL_HOME="$TMP_ROOT/install-home"
SYSTEM_ROOT="$TMP_ROOT/system-root"
mkdir -p "$INSTALL_HOME/.config/umbriel/config" \
         "$INSTALL_HOME/.config/noctalia" \
         "$SYSTEM_ROOT/usr/share/wayland-sessions" \
         "$SYSTEM_ROOT/usr/share/applications"
printf '# config antiga do usuário\n' > "$INSTALL_HOME/.config/umbriel/config/keybinds.toml"
printf '# noctalia da sessão atual (Niri) — preservar\n' > "$INSTALL_HOME/.config/noctalia/config.toml"
printf '[Default Applications]\ntext/html=firefox.desktop;\n' > "$INSTALL_HOME/.config/mimeapps.list"
printf '[Desktop Entry]\nName=Umbriel\n' > "$SYSTEM_ROOT/usr/share/wayland-sessions/umbriel.desktop"
printf '[Desktop Entry]\nName=Brave\n' > "$SYSTEM_ROOT/usr/share/applications/brave-browser.desktop"
printf '[Desktop Entry]\nName=Luciole\n' > "$SYSTEM_ROOT/usr/share/applications/dev.noctalia.luciole.desktop"

run_install() {
  HOME="$INSTALL_HOME" \
  XDG_CONFIG_HOME="$INSTALL_HOME/.config" \
  XDG_STATE_HOME="$INSTALL_HOME/.local/state" \
  UMBRIEL_SETUP_OS_RELEASE="$CACHYOS_OS_RELEASE" \
    bash "$SCRIPT_DIR/install.sh" --config-only --yes \
      --system-root "$SYSTEM_ROOT" "$@"
}

if run_install >"$TMP_ROOT/install1.log" 2>&1; then
  ok "install --config-only conclui"
else
  bad "install --config-only conclui"; sed 's/^/    /' "$TMP_ROOT/install1.log"
fi
check "keybinds implantados" grep -qF '"Mod+B"' "$INSTALL_HOME/.config/umbriel/config/keybinds.toml"
check "config do Noctalia existente preservada" \
  grep -q 'preservar' "$INSTALL_HOME/.config/noctalia/config.toml"
check "perfil Umbriel do Noctalia implantado" \
  test -f "$INSTALL_HOME/.config/noctalia/config/umbriel/desktop.toml"
check "greeter.toml preparado no system-root" \
  test -f "$SYSTEM_ROOT/var/lib/noctalia-greeter/greeter.toml"
check "login NÃO trocado sem confirmação" \
  bash -c "test ! -e '$SYSTEM_ROOT/etc/greetd/config.toml'"
check "Brave vira padrão MIME" \
  grep -q '^text/html=brave-browser.desktop;' "$INSTALL_HOME/.config/mimeapps.list"
check "Luciole vira padrão de pastas" \
  grep -q '^inode/directory=dev.noctalia.luciole.desktop;' "$INSTALL_HOME/.config/mimeapps.list"
MANIFEST="$INSTALL_HOME/.local/state/umbriel-setup/manifest.tsv"
check "manifesto criado" test -s "$MANIFEST"
check "backup da config antiga guardado" \
  bash -c "grep -rl 'config antiga do usuário' '$INSTALL_HOME/.local/state/umbriel-setup/backups' >/dev/null"

MANIFEST_LINES_1="$(wc -l < "$MANIFEST")"
BACKUP_FILES_1="$(find "$INSTALL_HOME/.local/state/umbriel-setup/backups" -type f | wc -l)"
KEYBINDS_SHA_1="$(sha256sum "$INSTALL_HOME/.config/umbriel/config/keybinds.toml" | awk '{print $1}')"
if run_install >"$TMP_ROOT/install2.log" 2>&1; then
  ok "segunda execução conclui (idempotente)"
else
  bad "segunda execução conclui (idempotente)"; sed 's/^/    /' "$TMP_ROOT/install2.log"
fi
check "manifesto não duplica na segunda execução" \
  test "$(wc -l < "$MANIFEST")" -eq "$MANIFEST_LINES_1"
check "nenhum backup novo na segunda execução" \
  test "$(find "$INSTALL_HOME/.local/state/umbriel-setup/backups" -type f | wc -l)" -eq "$BACKUP_FILES_1"
check "keybinds inalterados na segunda execução" \
  test "$(sha256sum "$INSTALL_HOME/.config/umbriel/config/keybinds.toml" | awk '{print $1}')" = "$KEYBINDS_SHA_1"

DRY_HOME="$TMP_ROOT/dry-home"; mkdir -p "$DRY_HOME"
if HOME="$DRY_HOME" XDG_CONFIG_HOME="$DRY_HOME/.config" XDG_STATE_HOME="$DRY_HOME/.local/state" \
   UMBRIEL_SETUP_OS_RELEASE="$CACHYOS_OS_RELEASE" \
   bash "$SCRIPT_DIR/install.sh" --dry-run >"$TMP_ROOT/dry.log" 2>&1; then
  ok "install --dry-run conclui"
else
  bad "install --dry-run conclui"; sed 's/^/    /' "$TMP_ROOT/dry.log"
fi
check "dry-run não cria arquivos" bash -c "test -z \"\$(find '$DRY_HOME' -type f)\""

if run_install --switch-login-manager >"$TMP_ROOT/install-switch.log" 2>&1; then
  ok "install --switch-login-manager (system-root) conclui"
else
  bad "install --switch-login-manager (system-root) conclui"; sed 's/^/    /' "$TMP_ROOT/install-switch.log"
fi
check "greetd config implantada só com a flag" \
  grep -q 'noctalia-greeter-session' "$SYSTEM_ROOT/etc/greetd/config.toml"

if HOME="$INSTALL_HOME" XDG_CONFIG_HOME="$INSTALL_HOME/.config" \
   XDG_STATE_HOME="$INSTALL_HOME/.local/state" \
   bash "$SCRIPT_DIR/uninstall.sh" --yes >"$TMP_ROOT/uninstall.log" 2>&1; then
  ok "uninstall conclui"
else
  bad "uninstall conclui"; sed 's/^/    /' "$TMP_ROOT/uninstall.log"
fi
check "config antiga restaurada pelo uninstall" \
  grep -q 'config antiga do usuário' "$INSTALL_HOME/.config/umbriel/config/keybinds.toml"
check "mimeapps restaurado pelo uninstall" \
  grep -q '^text/html=firefox.desktop;' "$INSTALL_HOME/.config/mimeapps.list"
check "perfil criado pelo instalador removido" \
  bash -c "test ! -e '$INSTALL_HOME/.config/noctalia/config/umbriel/desktop.toml'"
check "config do Noctalia do usuário continua lá" \
  grep -q 'preservar' "$INSTALL_HOME/.config/noctalia/config.toml"
check "greeter.toml criado pelo instalador removido" \
  bash -c "test ! -e '$SYSTEM_ROOT/var/lib/noctalia-greeter/greeter.toml'"

CHECK_HOME="$TMP_ROOT/check-home"; mkdir -p "$CHECK_HOME"
if HOME="$CHECK_HOME" XDG_CONFIG_HOME="$CHECK_HOME/.config" XDG_STATE_HOME="$CHECK_HOME/.local/state" \
   UMBRIEL_SETUP_OS_RELEASE="$CACHYOS_OS_RELEASE" \
   bash "$SCRIPT_DIR/install.sh" --check >"$TMP_ROOT/check.log" 2>&1; then
  ok "install --check conclui (preflight)"
else
  bad "install --check conclui (preflight)"; sed 's/^/    /' "$TMP_ROOT/check.log"
fi
check "--check não cria arquivos" bash -c "test -z \"\$(find '$CHECK_HOME' -type f)\""
check "--check informa o gerenciador de login atual" \
  grep -q "Gerenciador de login atual" "$TMP_ROOT/check.log"

echo ""
echo "Resultado: $PASS passaram, $FAIL falharam."
echo "Lembrete: sessão gráfica, Greeter no login, HD 3000, Brave/GFN, Minecraft,"
echo "portal de tela e MPRIS só são provados no hardware físico."
[ "$FAIL" -eq 0 ]
