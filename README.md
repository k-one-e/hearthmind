# Hearthmind

Your own private AI on your Mac: chat with a local language model and generate images, all in one native app. Nothing leaves your machine.

<p align="center"><img src="app/icon-1024.png" width="160" alt="Hearthmind icon"></p>

## Install

Open **Terminal** and paste:

```bash
curl -fsSL https://raw.githubusercontent.com/k-one-e/hearthmind/main/install.sh | bash
```

That's it. The installer asks which **text model** and **image model** you want, then sets up everything, starts it, and opens **Hearthmind**. Downloading the models takes a while the first time (about 5–35 GB, depending on your choice). Re-running it later is quick and keeps your chats.

**Requirements:** Apple Silicon Mac (M1 or newer), macOS 14+, 16 GB+ memory recommended, and enough free disk space for the models.

## Using it

- Open **Hearthmind** from `~/Applications`, Spotlight, or the Dock.
- **Chat:** just type.
- **Images:** click **+** → **Integrations** → turn on **Image**, then describe the picture.
- **More models:** click the model name, type a name from [ollama.com/search](https://ollama.com/search) (e.g. `gemma3:12b`) and choose **Pull … from Ollama.com**.

Closing the window doesn't stop anything. The services start automatically at login and stay ready in the background, using almost no memory until you chat.

## What gets installed

| Part | What it does | Where |
|---|---|---|
| **Hearthmind.app** | Native window (Swift/WebKit) around the chat | `~/Applications/Hearthmind.app` |
| **Open WebUI** `0.13.5` | Chat interface, history, settings | `~/Library/Application Support/Hearthmind/tools` |
| **Ollama** `0.32.5` | Runs the models on the Mac's GPU | `~/Library/Application Support/Hearthmind/ollama` |
| **uv** + Python 3.11 | Installs and runs Open WebUI | `~/Library/Application Support/Hearthmind/{bin,python}` |
| 2 launch agents | Start Ollama and Open WebUI at login | `~/Library/LaunchAgents/io.github.k-one-e.hearthmind.*` |
| Models | Text + image models | `~/.ollama/models` (shared with other Ollama installs) |

Everything is installed for your user only: no `sudo`, no Homebrew, no changes to your shell. Both servers listen on `127.0.0.1` only, so nothing is reachable from your network.

### Choosing models

The installer shows a menu with the models that fit your Mac's memory, their download sizes, and a recommendation (press Enter to accept it):

```
  Text model (for chatting)  (models that fit 48 GB of memory)
    1) qwen3:4b                            2.5 GB  Qwen3 4B: small and quick
    ...
    4) qwen3:30b                            19 GB  Qwen3 30B: best quality, fast (mixture of experts)  <- Enter
    ...
    c) Another model from ollama.com/search
```

Each later run asks again, with your current choice as the default. Switching models doesn't delete the old ones; remove them in the app under **Admin Panel → Settings → Models**. The installer checks that there's enough free disk space first. The menu entries live in [`scripts/models.txt`](scripts/models.txt).

| Memory | Recommended text model | Recommended image model |
|---|---|---|
| 32 GB+ | `qwen3:30b` | `x/flux2-klein:9b` |
| 24 GB | `qwen3:14b` | `x/flux2-klein` (4B) |
| 16 GB | `qwen3:8b` | `x/flux2-klein` (4B) |
| < 16 GB | `qwen3:4b` | none |

**Unattended installs** (no questions): set the models directly, or use `HM_NONINTERACTIVE=1` to accept the recommendations.

```bash
curl -fsSL https://raw.githubusercontent.com/k-one-e/hearthmind/main/install.sh \
  | HM_TEXT_MODEL=gemma3:27b HM_IMAGE_MODEL=x/z-image-turbo bash
```

## Configuration

Settings live in `~/Library/Application Support/Hearthmind/config.env`. Edit the file, then re-run the installer to apply.

| Variable | Default | Meaning |
|---|---|---|
| `HM_TEXT_MODEL` | by memory | Default chat model |
| `HM_IMAGE_MODEL` | by memory | Image model, or `none` |
| `HM_WEBUI_PORT` | `8765` | Chat server port |
| `HM_OLLAMA_PORT` | `11435` | Ollama port (separate from a regular Ollama on 11434) |
| `HM_OLLAMA_MODELS` | `~/.ollama/models` | Where models are stored |
| `HM_HTTPS_PROXY` | empty | Proxy for downloads, if your network needs one |

Other installer switches: `HM_NONINTERACTIVE=1` skips the model menu, `HEARTHMIND_REF=<tag or branch>` installs a specific version, `HM_BUILD_APP=1` builds the app from source (needs Xcode), and `HM_NO_OPEN=1` doesn't open the app at the end.

## Update / uninstall

Update by running the install command again.

Uninstall (keeps your chats and models):

```bash
curl -fsSL https://raw.githubusercontent.com/k-one-e/hearthmind/main/uninstall.sh | bash
```

Add `-s -- --all` after `bash` to delete your chats and settings too. Models are kept because other Ollama installs may use them; the uninstaller prints the command to delete them.

## Troubleshooting

- **The app says the chat server couldn't start:** look at `~/Library/Logs/Hearthmind/webui.log` and `ollama.log`, then press ⌘R in the app.
- **Downloads fail on a company network:** install with `HM_HTTPS_PROXY=http://proxy:port`.
- **A port is already in use:** install with `HM_WEBUI_PORT=…` or `HM_OLLAMA_PORT=…`.

## Notes

- **Why Ollama 0.32.5?** Ollama removed its experimental image generation in 0.32.6 and plans to bring it back on a new engine ([ollama/ollama#18863](https://github.com/ollama/ollama/issues/18863)). Hearthmind pins 0.32.5 and runs its own copy, so a regular Ollama install on the same Mac is unaffected. The pin will move once image generation returns upstream.
- **No login:** the chat has a single local user and no password. Anyone using your macOS account can open it.
- **Model licenses:** each model has its own license. For example, `x/flux2-klein:9b` is non-commercial; the 4B version and `x/z-image-turbo` are Apache 2.0.

## Development

```bash
git clone git@github.com:k-one-e/hearthmind.git && cd hearthmind
./install.sh              # installs this checkout (builds the app locally if no release matches)
./app/build.sh            # rebuild just the app into ~/Applications
```

Releases: pushing a `v*` tag builds `Hearthmind-macos-arm64.zip` in GitHub Actions and attaches it to the release, so the installer can use it without Xcode on the user's Mac.

## License

MIT for this project. Open WebUI, Ollama and the models are separate projects under their own licenses.
