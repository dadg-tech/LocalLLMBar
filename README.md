# LocalLLMBar

[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black?style=flat-square&logo=apple)](https://github.com/dadg-tech/LocalLLMBar)
[![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-Unified%20Memory-black?style=flat-square&logo=apple)](https://github.com/dadg-tech/LocalLLMBar)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white)](https://github.com/dadg-tech/LocalLLMBar)
[![License: MIT](https://img.shields.io/badge/License-MIT-green?style=flat-square)](./LICENSE)
[![Discussions](https://img.shields.io/badge/GitHub-Discussions-9cff48?style=flat-square&logo=github&logoColor=black)](https://github.com/dadg-tech/LocalLLMBar/discussions)
[![Support via Tribute](https://img.shields.io/badge/Support-Tribute-22b8ff?style=flat-square&logo=telegram&logoColor=white)](https://web.tribute.tg/d/WNc)

> **Free, native & open-source — please grab it and use it!** Built for daily Apple Silicon work with zero telemetry or subscriptions. Ideas or bugs? Drop into [Discussions](https://github.com/dadg-tech/LocalLLMBar/discussions).

**See which local MLX, Ollama, llama.cpp & LM Studio models are sitting in Apple Silicon Unified Memory — and unload or restart them in one click.**

[Русская версия ↓](#русская-версия)

## Why

A forgotten 32B MLX model or an idle Ollama session can silently hold 20+ GB of Unified Memory until macOS hits memory pressure. Hunting PIDs in Activity Monitor or `ps` just to free it breaks your flow.

**LocalLLMBar** lives in your macOS menu bar, shows exactly what is loaded and how much memory each model holds, and lets you free it without touching a terminal.

- **Live Unified Memory telemetry** — system RAM, memory pressure (`Normal` / `Warning` / `Critical`), and per-model physical footprint (`proc_pid_rusage`)
- **Multi-engine detection** — Ollama (`/api/ps`), MLX (`mlx_lm`, `mlx_vlm`, `mlx-whisper`), `llama-server`, and LM Studio
- **One-click unload & restart** — unload Ollama via API or safely stop/restart local servers preserving CLI args, cwd, and environment
- **Native Swift 6, zero bloat** — pure AppKit menu bar app (`LSUIElement`), no Electron, Launch at Login built in

## Install

On Apple Silicon with macOS 13 or later, install with Homebrew.

```sh
brew install --cask dadg-tech/tap/localllmbar
```

You can also download the ZIP from [GitHub Release v0.1.0](https://github.com/dadg-tech/LocalLLMBar/releases/tag/v0.1.0), unzip it, and move LocalLLMBar.app to Applications.

### Build from source

```sh
git clone https://github.com/dadg-tech/LocalLLMBar.git && cd LocalLLMBar
swift test && ./build.sh
unzip -o "build/LocalLLMBar-macOS-$(uname -m).zip" -d build/ && cp -R build/LocalLLMBar.app /Applications/
open /Applications/LocalLLMBar.app
```

## Usage

1. Click the **memorychip icon** in the macOS menu bar.
2. See **Unified Memory** usage, pressure, and every loaded model with its memory footprint.
3. Open a model's submenu to **Unload** / **Restart** it, or **Copy Model Name** / **Copy Endpoint URL**.
4. Enable **Preferences → Launch at Login** so LocalLLMBar keeps running automatically.

*Note: the build is ad-hoc signed, so a downloaded copy may need approval in **System Settings → Privacy & Security**. Restarting an Ollama server interrupts other models on it; use **Refresh Now** (⌘R) or set a 2–30 s poll interval in **Preferences**.*

---

## Русская версия

**LocalLLMBar** живёт в строке меню macOS, показывает, какие локальные модели (MLX, Ollama, llama.cpp, LM Studio) занимают память Apple Silicon, и позволяет выгрузить или перезапустить их в один клик.

### Зачем

Забытая 32B-модель MLX или простаивающая сессия Ollama могут молча держать 20+ ГБ Unified Memory, пока macOS не начнёт задыхаться от нехватки памяти. Искать PID в Activity Monitor или `ps` — лишний разрыв потока.

- **Живая телеметрия Unified Memory** — занятая память, давление (`Normal` / `Warning` / `Critical`) и физический footprint каждой модели (`proc_pid_rusage`)
- **Определение всех движков** — Ollama (`/api/ps`), MLX (`mlx_lm`, `mlx_vlm`, `mlx-whisper`), `llama-server` и LM Studio
- **Выгрузка и перезапуск в один клик** — Ollama выгружается через API, локальные серверы безопасно останавливаются и перезапускаются с сохранением аргументов, cwd и окружения
- **Нативный Swift 6 без лишнего** — чистое AppKit-приложение в строке меню (`LSUIElement`), без Electron, с автозапуском при входе

### Установка

На Mac с Apple Silicon и macOS 13 или новее установите приложение через Homebrew.

```sh
brew install --cask dadg-tech/tap/localllmbar
```

Можно также скачать ZIP из [релиза v0.1.0](https://github.com/dadg-tech/LocalLLMBar/releases/tag/v0.1.0), распаковать архив и перенести LocalLLMBar.app в «Программы».

#### Сборка из исходников

```sh
git clone https://github.com/dadg-tech/LocalLLMBar.git && cd LocalLLMBar
swift test && ./build.sh
unzip -o "build/LocalLLMBar-macOS-$(uname -m).zip" -d build/ && cp -R build/LocalLLMBar.app /Applications/
open /Applications/LocalLLMBar.app
```

### Использование

1. Нажми **значок памяти** в строке меню macOS.
2. Посмотри занятую **Unified Memory**, давление и список загруженных моделей.
3. В подменю модели выбери **Unload** / **Restart** или **Copy Endpoint URL**.
4. Включи **Preferences → Launch at Login**, чтобы приложение запускалось автоматически.

*Примечание: сборка подписана ad-hoc, поэтому скачанная копия может потребовать подтверждения в **Системные настройки → Конфиденциальность и безопасность**. Перезапуск сервера Ollama прерывает и остальные модели на нём; обновить вручную можно через **Refresh Now** (⌘R), интервал опроса — 2–30 с в **Preferences**.*

License: MIT. See [LICENSE](LICENSE).

---

## More from DADG Labs

- [MicPin (SteadyMic)](https://github.com/TaWerKa111/MicPin) — Keep your preferred mic selected when AirPods connect
- [handy-ru-mlx](https://github.com/dadg-tech/handy-ru-mlx) — Local Russian dictation on Apple Silicon
- [local-kb](https://github.com/dadg-tech/local-kb) — Local knowledge base for coding agents
- [sync-harnesses](https://github.com/dadg-tech/sync-harnesses) — Sync coding-agent rules and MCP configs
- [Check-in MCP](https://github.com/dadg-tech/checkin-mcp) — Read-only MCP access to your Check-in garage
- [Корзина](https://github.com/dadg-tech/vkusvill-codex-marketplace) — Grocery lists and shopping comparisons in Codex

[All DADG Labs projects](https://dadg-tech.github.io)

## Support

**LocalLLMBar** is free and open-source — use it freely, share it with friends on Apple Silicon, and star the repo if it helps.

If it saved your RAM and a few minutes every day, you can buy me a coffee via **[Tribute](https://web.tribute.tg/d/WNc)** ([open in Telegram](https://t.me/tribute/app?startapp=dWNc)) ☕
