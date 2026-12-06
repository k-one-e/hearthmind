# Hearthmind

Your own private AI on your Mac: chat with a local language model and generate images, all in one native app. Everything runs on your Mac; only web searches go online.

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
- **Talk:** click the **Voice mode** button (the sound-wave icon next to the message box) and just speak. Hearthmind understands and answers in **English, German and Persian**, detecting the language automatically. The first time, macOS asks for microphone access. The microphone button next to it turns speech into text without starting a conversation.
- **Images:** click **+** → **Integrations** → turn on **Image**, then describe the picture.
- **Web search & research:** on by default in new chats (**+** → **Integrations** → **Web Search**). The model searches the web, opens and reads pages, searches again if needed, and answers with links to its sources. Ask things like "research the pros and cons of …" for a multi-step answer.
- **Coding agent:** click the **Machine** button next to **+** and choose **Hearthmind (~/Hearthmind)**. The model can then write files, run commands, install packages and run tests in your `~/Hearthmind` folder, for example "create a small Flask app with tests, run the tests and fix anything that fails". `qwen3-coder:30b` (pick it in the installer's menu) is the best model for this. To give the model a file, type **`@`** in the message box and pick it (start typing its name to search); recently changed files are listed first, and virtual environments and `node_modules` are skipped. Local models sometimes say they changed a file without doing it: ask them to "read the file back", or check it in the editor. Hearthmind's rules for the agent and a small fix to its file-editing tool (empty replacement entries are ignored instead of failing the whole edit) make this less likely.
- **Your own projects:** like *Open Folder* in VS Code, choose **Projects → Open Project Folder… (⌘O)** in the app's menu bar and pick a project folder, for example a Git repository. The agent may then change files there too. In a chat, select the machine, then pick the folder with the folder button next to it. **Projects** lists your folders, with *Open in Editor*, *Show in Finder* and *Remove from Hearthmind*.
- **Editor next to the chat:** the window shows **VS Code** on the left (file tree, editor, search, Git, terminal, extensions; it's [code-server](https://github.com/coder/code-server)) and the chat on the right, like Copilot Chat in VS Code. Drag the divider to resize it, and toggle it with **View → Show/Hide Editor (⌥⌘E)**. While the agent works on a project, its changes appear live in the editor. As in VS Code, **⌘W** closes editor tabs; **⇧⌘W** closes the window.
- **Approvals:** before a risky step, such as running a command, installing or deleting something, the chat pauses and shows **Allow** / **Deny**. Reading files and searching the web run without asking. Change it per chat under **+** → **Tool Permissions**: *Auto* (default), *Ask for approval* (every step) or *Full access* (never asks).
- **More models:** click the model name, type a name from [ollama.com/search](https://ollama.com/search) (e.g. `gemma3:12b`) and choose **Pull … from Ollama.com**. Image models work too: within 30 seconds Hearthmind hides them from the chat menu and offers them under the **Image** switch. If you delete the default text or image model, it switches to another installed one and remembers that for future installer runs.

Closing the window doesn't stop anything. The services start automatically at login and stay ready in the background, using almost no memory until you chat.

## What gets installed

| Part | What it does | Where |
|---|---|---|
| **Hearthmind.app** | Native window (Swift/WebKit) around the chat | `~/Applications/Hearthmind.app` |
| **Open WebUI** `0.13.5` | Chat interface, history, settings | `~/Library/Application Support/Hearthmind/tools` |
| **Ollama** `0.32.5` | Runs the models on the Mac's GPU | `~/Library/Application Support/Hearthmind/ollama` |
| **Voice service** | Speech recognition (Whisper large-v3-turbo on the Apple GPU) and spoken replies (Piper voices for English, German, Persian) | `~/Library/Application Support/Hearthmind/{tools/piper-tts,voices}` |
| **Open Terminal** `0.18.9` | The coding agent's terminal and file access, inside macOS's sandbox | `~/Library/Application Support/Hearthmind/tools/open-terminal`; projects in `~/Hearthmind` |
| **code-server** `4.135.0` | VS Code in the app, next to the chat | `~/Library/Application Support/Hearthmind/{code-server,editor}` |
| **uv** + Python 3.11 | Installs and runs Open WebUI | `~/Library/Application Support/Hearthmind/{bin,python}` |
| 6 launch agents | Start Ollama, Open WebUI, the voice service, the coding agent's terminal and the editor at login; a sixth keeps Open WebUI in step with models you add or remove (every 30 s) | `~/Library/LaunchAgents/io.github.k-one-e.hearthmind.*` |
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
| `HM_VOICE` | `on` | Spoken replies and the voice service; `off` falls back to Open WebUI's built-in Whisper (CPU) and the browser's voices |
| `HM_STT_MODEL` | `large-v3-turbo` (`small` under 16 GB) | Whisper model for speech recognition |
| `HM_SEARCH` | `auto` | Web search: Tavily if a key is saved, otherwise DuckDuckGo; `off` disables it |
| `HM_SEARCH_DEFAULT` | `on` | Web search switched on in new chats |
| `HM_CODING` | `on` | The coding agent (Machine button); `off` removes it |
| `HM_WORKSPACE` | `~/Hearthmind` | The only folder the coding agent may change |
| `HM_APPROVALS` | `auto` | Ask before risky tool calls (the model flags them); `off` never asks |
| `HM_EDITOR` | `on` | VS Code (code-server) next to the chat; `off` removes it |
| `HM_CONTEXT_LENGTH` | by memory (40960 at 32 GB+, 32768 at 16 GB+, else 16384) | Tokens the model sees at once. Long chats are summarized automatically at 60 % of it, and single tool results are cut to fit |
| `HM_WEBUI_PORT` | `8765` | Chat server port |
| `HM_OLLAMA_PORT` | `11435` | Ollama port (separate from a regular Ollama on 11434) |
| `HM_VOICE_PORT` | `11436` | Voice service port |
| `HM_TERMINAL_PORT` | `11437` | Coding agent terminal port |
| `HM_EDITOR_PORT` | `11438` | Editor port |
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
- **Voice mode doesn't hear you:** allow the microphone for Hearthmind in **System Settings → Privacy & Security → Microphone**. Speech problems are logged in `~/Library/Logs/Hearthmind/voice.log`.
- **"request exceeds the available context size":** the conversation got longer than the model can see at once. Hearthmind summarizes long chats automatically and cuts oversized tool results, so this should be rare; if it happens, start a new chat, or raise `HM_CONTEXT_LENGTH` (needs more memory; each model has its own maximum, e.g. 40960 for Qwen3, 262144 for Qwen3 Coder).
- **Downloads fail on a company network:** install with `HM_HTTPS_PROXY=http://proxy:port`.
- **A port is already in use:** install with `HM_WEBUI_PORT=…` or `HM_OLLAMA_PORT=…`.

## Notes

- **Why Ollama 0.32.5?** Ollama removed its experimental image generation in 0.32.6 and plans to bring it back on a new engine ([ollama/ollama#18863](https://github.com/ollama/ollama/issues/18863)). Hearthmind pins 0.32.5 and runs its own copy, so a regular Ollama install on the same Mac is unaffected. The pin will move once image generation returns upstream.
- **Web search** is the one feature that goes online: search queries go to Tavily (with your free API key from [app.tavily.com](https://app.tavily.com), 1,000 searches a month) or DuckDuckGo, and the model opens result pages from your Mac. The installer asks for the key once; DuckDuckGo needs none but is often rate-limited or blocked, especially on company networks. To add or change the key later, run the installer with `HM_TAVILY_API_KEY=tvly-…` in front of `bash`. The key is stored in `~/Library/Application Support/Hearthmind/data/.tavily_api_key`, readable only by you.
- **Voice service:** a small built-in server ([`runtime/voice_server.py`](runtime/voice_server.py)) that offers OpenAI-style speech endpoints to Open WebUI. Speech recognition runs faster-whisper on the Apple GPU (about 2 s per sentence on an M4 Pro, versus about 8 s on the CPU). Spoken replies use Piper and pick the voice from each sentence's language (Persian script, German, otherwise English). The Whisper model unloads after 30 minutes without use.
- **Coding agent safety:** the agent's terminal ([Open Terminal](https://github.com/open-webui/open-terminal)) runs inside macOS's sandbox ([`runtime/agent-sandbox.sb`](runtime/agent-sandbox.sb)). It can read the system and most of your files, but it can **only change files in `~/Hearthmind` and the project folders you opened** (plus cache and temp folders), and it can't read secrets such as `~/.ssh`, `~/.aws`, `~/.config`, keychains, browser profiles or Hearthmind's own data. Your whole home folder, `~/Library` and Hearthmind's own folder can't be opened as project folders, and the secret rules win even inside a project folder. The list is stored in `~/Library/Application Support/Hearthmind/project-folders`. It has internet access to install packages. Desktop control, browser automation and third-party agent programs are switched off. In *Auto* approval mode reading and searching files never asks, and for everything else the model itself decides which steps are risky (if it doesn't say, Hearthmind asks), so the sandbox is the actual safety boundary; use *Ask for approval* to check every step. It gets Hearthmind's Python 3.11 and `uv`; `git` and other developer tools need Apple's Command Line Tools (`xcode-select --install`).
- **Editor:** code-server is your own editor, like VS Code itself, so it isn't sandboxed. It only listens on `127.0.0.1`, needs a random password (stored privately; the app signs in for you), and has telemetry and update checks switched off. Extensions come from [Open VSX](https://open-vsx.org).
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
