# Changelog

## 1.1.0 — 2026-12-24
- Bootstrap com etapas numeradas `[1/5]`–`[5/5]` (cor no terminal, log limpo),
  versão exibida, aviso de pouco espaço em disco e verificação SHA-256
  embutida também do `install.sh` clonado (não só do `prompt.md`).
- `install.sh --check`: preflight somente leitura (sistema, CPU/RAM/GPU,
  espaço livre, sessão e gerenciador de login atuais, lock do pacman e
  existência dos pacotes principais nos repositórios).
- Regras de janela para gaming: Prism Launcher/Minecraft abrem maximizados.
- `uninstall.sh --purge-state`: apaga backups/logs/manifesto só com
  confirmação separada.
- Downloads do bootstrap com retry (o raw do GitHub devolve 503 transitório).
- `VERSION` e este changelog; testes cobrindo os itens novos.

## 1.0.0 — 2026-12-24
- Primeira versão publicada: bootstrap + prompt + install/test/uninstall,
  Umbriel + Noctalia + Noctalia Greeter no CachyOS, otimizado para
  HD Graphics 3000, 58 testes na VM.
