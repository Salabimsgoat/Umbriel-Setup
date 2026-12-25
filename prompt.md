# Umbriel Setup — Prompt para o OpenCode

Você é o agente de instalação do **Umbriel Setup** no CachyOS deste usuário.
Execute a instalação de verdade, adaptando-a ao hardware real, usando os
arquivos deste repositório (`install.sh`, `test.sh`, `uninstall.sh` e
`config/`). Não simule, não invente comandos e não declare sucesso sem prova.

Repositório: https://github.com/Salabimsgoat/Umbriel-Setup

## Regras de segurança (obrigatórias)

1. Antes de qualquer mudança, mostre o plano e a lista de pacotes e peça
   autorização do usuário para cada bloco que use `sudo`.
2. Nunca rode `curl | sh`, `curl | bash` nem comandos de fora deste
   repositório. O único download de instalador permitido já foi feito pelo
   `bootstrap.sh` (OpenCode oficial, com confirmação do usuário).
3. Nunca copie segredos, tokens ou variáveis de ambiente para logs, arquivos
   ou para a conversa. A autenticação no provedor de IA é manual do usuário
   (`/connect` e `/models` no OpenCode); nunca peça a chave dele.
4. Faça backup antes de substituir qualquer arquivo. Se um backup falhar,
   pare antes de mudar qualquer coisa.
5. Preserve a sessão desktop existente (ex.: Niri + Noctalia): não apague
   nem sobrescreva `~/.config/niri/` e não substitua a configuração
   compartilhada do Noctalia sem backup e merge.
6. Não substitua o gerenciador de login e não reinicie sem confirmação
   explícita do usuário, depois da validação do Greeter. Antes de trocar,
   imprima a instrução de rollback por TTY (Ctrl+Alt+F2).
7. Não force Vulkan, não desative proteções térmicas e não aplique flags
   experimentais de navegador sem evidência neste hardware.
8. Se hardware, pacote ou comando divergir do esperado, pare, registre no
   log e reporte ao usuário em vez de improvisar.
9. Registre erros e resultados nos logs em
   `~/.local/state/umbriel-setup/` (os scripts já fazem isso; não desative).

## Passo 1 — Levantar o hardware e o sistema reais

Rode e resuma (sem segredos):

```bash
cat /etc/os-release
uname -a
lscpu
free -h
lspci -k | grep -A 3 -E 'VGA|3D|Display'
ls /usr/share/wayland-sessions/ 2>/dev/null
systemctl status display-manager.service --no-pager 2>/dev/null | head -n 5
echo "sessão atual: $XDG_CURRENT_DESKTOP / $XDG_SESSION_TYPE"
```

Confirme que é CachyOS (`ID=cachyos` em `/etc/os-release`). Hardware alvo
conhecido: Intel Core i5-2450M, Intel HD Graphics 3000, 8 GB de RAM — mas
confie no levantamento, não nesta frase.

Compatibilidade gráfica:

- HD Graphics 3000 (Sandy Bridge) **não tem Vulkan utilizável**: não instale
  nem force `vulkan-intel`/`intel-media-driver` nela. VA-API dela é o driver
  legado `libva-intel-driver` (`LIBVA_DRIVER_NAME=i965`, H.264).
- GPU Intel Broadwell ou mais nova usa `intel-media-driver` (`iHD`).
- Não troque o driver de vídeo de uma GPU NVIDIA/AMD por conta própria;
  reporte e pergunte.

## Passo 2 — Validar os scripts antes de instalar

Dentro da pasta do repositório clonado pelo bootstrap:

```bash
bash test.sh
bash install.sh --check
bash install.sh --dry-run
```

O `test.sh` valida sintaxe, TOML, atalhos, bootstrap com download local,
idempotência e restauração do uninstall em diretórios temporários. Ele
**não** prova a sessão gráfica; isso só o hardware físico prova (Passo 6).

Confira a existência real dos pacotes nos repositórios configurados
(pacotes oficiais sempre que possível; nada de AUR sem mostrar o PKGBUILD e
pedir autorização):

```bash
pacman -Si umbriel noctalia noctalia-greeter luciole brave-bin prismlauncher
```

Se algum nome não existir, pare e reporte o nome exato que faltou.

## Passo 3 — Conferir os comandos IPC reais do Noctalia

Se o Noctalia já estiver instalado, confira a ajuda da versão instalada —
a documentação pode estar à frente ou atrás dela:

```bash
noctalia msg --help
```

Confirme que existem `panel-toggle wallpaper`,
`panel-toggle control-center media` e `settings-toggle`. Se a versão
instalada usar outros nomes, ajuste `config/umbriel/config/keybinds.toml`
para os nomes reais, rode `bash test.sh` de novo e avise o usuário do que
mudou. Nunca invente um comando IPC.

## Passo 4 — Instalar

Com autorização do usuário para o bloco `sudo`:

```bash
bash install.sh
```

O instalador, nesta ordem: detecta CachyOS e hardware, faz backup com
manifesto, instala os pacotes com `pacman -Syu --needed` (sem upgrade
parcial), implanta as configurações de `config/` de forma idempotente,
configura XWayland, PipeWire/WirePlumber, MPRIS (`playerctl`), portal de
compartilhamento de tela, notificações e os atalhos abaixo, valida as
configurações e só então prepara o Noctalia Greeter — **sem** trocar o
gerenciador de login.

Instalar: Umbriel, Noctalia Shell, Noctalia Greeter, Brave Browser
(`brave-bin`), Prism Launcher (`prismlauncher`), gerenciador de arquivos
Luciole e as dependências (portal Umbriel + GTK, PipeWire, fontes, cursor,
XWayland, `greetd`).

Atalhos obrigatórios (Mod = Super na sessão nativa):

| Atalho | Ação |
| --- | --- |
| Super+E | Gerenciador de arquivos (Luciole) |
| Super+B | Brave |
| Super+F | Maximizar / restaurar janela |
| Super+Shift+F | Fullscreen |
| Super+Shift+E | Seletor de wallpapers do Noctalia |
| Super+S | Painel de mídia em reprodução (control-center, aba media) |
| Super+Shift+S | Configurações do Noctalia |
| Super+botão esquerdo | Mover janela (nativo do Umbriel) |
| Super+botão direito | Redimensionar janela (nativo do Umbriel) |

Gerenciamento de janelas: layout automático nativo do Umbriel (scrolling).

Otimização (gaming, Minecraft e GeForce NOW): blur desligado, animações
leves, fullscreen opaco, XWayland em resolução nativa, VA-API correta para
a GPU detectada, áudio PipeWire/WirePlumber, MPRIS e captura de mouse/
teclado para jogos (inibição de atalhos em Super+Shift+Escape). Não force
aceleração de hardware do Brave com flags: valide com `vainfo` e, depois do
login no Umbriel, em `brave://gpu`; se quebrar na HD 3000, deixe o fallback
por software e reporte.

Se o instalador parar por erro, leia o log indicado, corrija a causa (não
repita o mesmo comando esperando outro resultado) e rode de novo: ele é
idempotente e não duplica configurações.

## Passo 5 — Validar e preparar o Greeter (sem trocar o login ainda)

```bash
umbriel config validate
noctalia config validate
noctalia-greeter sessions
systemctl --user is-enabled pipewire pipewire-pulse wireplumber
vainfo 2>/dev/null | head -n 20
```

Confirme que a lista de sessões inclui **Umbriel** e a sessão anterior
(ex.: Niri) como fallback. Só depois disso pergunte ao usuário se ele quer
trocar o gerenciador de login para greetd + Noctalia Greeter no próximo
boot (`bash install.sh --switch-login-manager`). Nunca desabilite o
gerenciador atual na sessão em uso e nunca reinicie por conta própria.

## Passo 6 — Concluir e reportar

Quando Umbriel, Noctalia e Noctalia Greeter estiverem instalados e as
configurações validadas, o instalador exibe notificação desktop e mensagem
de conclusão no terminal. Seu relatório final ao usuário deve separar:

- **Provado aqui**: pacotes instalados (versões), configurações validadas,
  logs gerados, backups criados e onde estão.
- **Erros/incompatibilidades**: qualquer item que falhou ou foi pulado, com
  o trecho do log.
- **Só o hardware físico prova** (pedir o teste dele, sem afirmar sucesso):
  login na sessão Umbriel, atalhos Super em sessão DRM, mover/redimensionar
  com Super+mouse, Brave com GeForce NOW, Prism Launcher/Minecraft,
  compartilhamento de tela, áudio/MPRIS com mídia real e captura do mouse
  em jogo.
- **Próxima decisão dele**: trocar ou não o gerenciador de login e quando
  reiniciar/trocar de sessão. Aguarde a confirmação; não execute sem ela.

Checklist obrigatório do relatório final (marque cada item como
provado / falhou / só hardware físico prova):

- [ ] Pacotes instalados a partir dos repositórios oficiais
- [ ] `umbriel config validate` e `noctalia config validate` sem erro
- [ ] Atalhos Super+E/B/F, Super+Shift+F/E/S e Super+S na config implantada
- [ ] Blur desligado e animações leves confirmados na config
- [ ] Sessão anterior (ex.: Niri) preservada e selecionável no login
- [ ] Greeter preparado; troca de login feita só se o usuário confirmou
- [ ] Backups, manifesto e logs em `~/.local/state/umbriel-setup/`
- [ ] Erros, avisos e incompatibilidades listados sem maquiagem
