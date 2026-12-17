# LocalLLMBar

LocalLLMBar sits in the macOS menu bar and shows how much unified memory your local models are using. See system memory pressure, copy model names and endpoints, and unload or restart models from one menu.

Requires macOS 13 or later on Apple Silicon. Built with Swift 6 and AppKit, with no third-party dependencies.

## Supported engines

| Engine | Detection | Controls |
| --- | --- | --- |
| Ollama | Loaded models from the local API on port 11434. Server and runner processes appear as a fallback when the API is unavailable. | Unload individual models. Restart reloads the model and restarts a recognized Homebrew service or standalone server when available. Restarting the server interrupts other models on it. |
| MLX | MLX LM, MLX VLM, MLX Whisper, and MLX server commands. The app can query a detected server's local model endpoint when its command line omits the model. | Stop or restart server and worker processes. |
| llama.cpp | `llama-server`, `llama-cli`, and `llama-mtmd-cli`. | Stop or restart the process. |
| LM Studio | `llmster` and `lms daemon`. | Stop or restart the daemon process when its command is available. |

The menu bar shows the active count and RAM estimate. The dropdown shows total unified memory and system memory pressure. System usage adds active, wired, and compressor pages. Process figures use macOS physical footprints where available and fall back to RSS. Ollama reports `size_vram` (or `size` when VRAM usage is unavailable). The sum is an estimate because engines report memory differently and processes can share pages.

Choose **Refresh Now** (⌘R) or set a poll interval of 2, 5, 10, or 30 seconds. **Preferences** also controls menu-bar RAM text and launch at login.

## Build and install

Install the Xcode command-line tools and select a Swift 6 toolchain. Run these commands from the repository root.

```sh
swift test
./build.sh
```

The build produces an ad-hoc signed `build/LocalLLMBar.app` and `build/LocalLLMBar-macOS-arm64.zip`. To install, extract the archive, move **LocalLLMBar.app** into **Applications**, and open it. A downloaded ad-hoc signed copy may require approval in **System Settings → Privacy & Security**. Manage launch at login from the app or **System Settings → General → Login Items**.

## Permissions

LocalLLMBar runs as your account without administrator privileges. Another account's processes can appear in the menu with controls disabled. Restart requires access to the executable, arguments, and working directory. Relaunched processes run with their original environment and detached standard streams, so output no longer appears in the original terminal. Local API requests stay on IPv4 loopback.

## License

MIT. See [LICENSE](LICENSE).
