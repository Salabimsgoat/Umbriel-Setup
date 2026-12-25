# Umbriel Setup — instalador automatizado para CachyOS

Versão atual: **1.1.0** (veja `CHANGELOG.md`).

Instalador do **Umbriel** (compositor Wayland) + **Noctalia Shell** +
**Noctalia Greeter** no CachyOS, otimizado para hardware antigo
(Intel Core i5-2450M, Intel HD Graphics 3000, 8 GB de RAM) com foco em
gaming, Minecraft (Prism Launcher) e GeForce NOW (Brave).

O fluxo é: um `bootstrap.sh` pequeno e revisável baixa o `prompt.md`
(verificado por SHA-256 embutido no próprio bootstrap), clona este
repositório, garante o [OpenCode](https://opencode.ai) pelo método oficial
e abre o OpenCode. Você autentica manualmente no seu provedor de IA
(`/connect`, `/models`) e carrega o prompt (`@prompt.md`), que instrui o
agente a levantar o hardware real, validar os scripts e executar o
`install.sh` adaptando-o à sua máquina.

## Baixar e revisar o bootstrap (recomendado)

No fish ou bash:

```fish
curl -fL https://raw.githubusercontent.com/Salabimsgoat/Umbriel-Setup/main/bootstrap.sh -o ~/Downloads/bootstrap.sh
less ~/Downloads/bootstrap.sh
sha256sum ~/Downloads/bootstrap.sh
bash ~/Downloads/bootstrap.sh
```

Revise o arquivo antes de executar. O bootstrap não usa `sudo`: ele baixa
o `prompt.md` para a sua pasta de downloads (via `xdg-user-dir`), verifica
a integridade, clona o repositório em `~/Downloads/umbriel-setup`, instala
o OpenCode como usuário se ele não existir (com confirmação) e abre o
OpenCode nessa pasta, informando o caminho exato do prompt.

## O que é instalado

Pacotes oficiais do CachyOS/Arch (sem AUR): `umbriel`, `noctalia`,
`noctalia-greeter`, `luciole` (gerenciador de arquivos), `brave-bin`,
`prismlauncher`, portal do Umbriel + GTK, PipeWire/WirePlumber, MPRIS
(`playerctl`), XWayland, `greetd`, fontes e dependências. Na HD Graphics
3000 entra o VA-API legado `libva-intel-driver` (i965); Vulkan **não** é
forçado e nenhuma proteção térmica é desativada.

## Atalhos

| Atalho | Ação |
| --- | --- |
| Super+E | Gerenciador de arquivos (Luciole) |
| Super+B | Brave |
| Super+F | Maximizar / restaurar janela |
| Super+Shift+F | Fullscreen |
| Super+Shift+E | Seletor de wallpapers do Noctalia |
| Super+S | Painel de mídia em reprodução |
| Super+Shift+S | Configurações do Noctalia |
| Super+botão esquerdo | Mover janela (nativo do Umbriel) |
| Super+botão direito | Redimensionar janela (nativo do Umbriel) |

Gerenciamento de janelas automático nativo do Umbriel (layout scrolling,
Super+Tab alterna scrolling/dwindle/master/stacking). Blur desligado,
animações leves e fullscreen opaco para a GPU antiga.

## Segurança e reversão

- Backup com manifesto de tudo que é substituído, em
  `~/.local/state/umbriel-setup/` (backups, manifesto e logs).
- A sessão desktop existente é preservada: `~/.config/niri/` não é tocado
  e a configuração compartilhada do Noctalia não é sobrescrita.
- O Noctalia Greeter é instalado e validado **antes** de qualquer troca:
  o gerenciador de login só muda com confirmação explícita
  (`bash install.sh --switch-login-manager`), valendo no próximo boot,
  com a sessão anterior continuando selecionável como fallback.
- Nada reinicia sem você confirmar.
- Reexecutar o instalador é seguro (idempotente, sem duplicar config).
- Desinstalar/restaurar: `bash uninstall.sh` (veja `--dry-run` e
  `--remove-packages`). Dados do Brave/Prism não são apagados.

Uso direto, sem OpenCode:

```bash
bash install.sh --check     # preflight somente leitura (hardware, disco, pacotes)
bash install.sh --dry-run   # plano, sem alterar nada
bash install.sh             # instalar (pede autorização para o sudo)
bash test.sh                # testes dos scripts
bash uninstall.sh --dry-run # o que seria restaurado/removido
```

## Testes realizados e o que depende do hardware físico

Testado na VM de desenvolvimento (Ubuntu, sem pacman): sintaxe e
ShellCheck dos scripts, parse de todos os TOML, atalhos e blur desligado,
bootstrap com download local + verificação SHA-256 (incl. aborto com hash
errado e recusa fora do CachyOS), implantação `--config-only` em HOME
temporário com backup/preservação da config existente, idempotência na
segunda execução, `--dry-run` sem criar arquivos, preparação do Greeter e
troca de login apenas com a flag (em prefixo de teste) e restauração pelo
`uninstall.sh`. Rode `bash test.sh` para repetir.

**Só o hardware físico prova** (não afirmamos sem esse teste): login na
sessão Umbriel pelo Noctalia Greeter, atalhos Super em sessão DRM,
mover/redimensionar com Super+mouse, desempenho na HD Graphics 3000,
Brave com GeForce NOW (VA-API i965), Prism Launcher/Minecraft,
compartilhamento de tela pelo portal, áudio/MPRIS com mídia real e
captura do mouse em jogo.

## Estrutura

```text
bootstrap.sh   baixa o prompt, clona o repo, garante o OpenCode e abre
install.sh     instalador idempotente com backups, logs e validação
prompt.md      instruções para o OpenCode adaptar e executar a instalação
test.sh        testes dos scripts em diretórios temporários
uninstall.sh   restaura backups e remove o que foi implantado
config/        configurações do Umbriel, Noctalia, Luciole, portal e Greeter
SHA256SUMS     hashes dos arquivos do repositório
VERSION        versão atual
CHANGELOG.md   histórico de versões
```

## Créditos e referências

- Umbriel e Noctalia: https://docs.noctalia.dev/umbriel/ e
  https://docs.noctalia.dev/noctalia/ipc/
- Pacotes e perfil de sessão do CachyOS:
  https://github.com/CachyOS/cachyos-umbriel-settings
- Noctalia Greeter: https://docs.noctalia.dev/greeter/installation/
- OpenCode: https://opencode.ai/docs

Licença MIT (veja `LICENSE`). Umbriel, Noctalia e demais projetos mantêm
suas próprias licenças.
