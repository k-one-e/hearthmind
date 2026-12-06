#!/bin/bash
# Hearthmind setup. Called by install.sh with the source directory as $1.
# Every step is idempotent, so re-running updates an existing install in place.
set -euo pipefail

SRC="$1"; shift || true

# Pinned versions. Ollama 0.32.5 is the last release with image generation (see README).
OLLAMA_VERSION="0.32.5"
OLLAMA_SHA256="5789dd037a86adb328c72c11fc45e6c558452d07e5b50814a8bdb7b0fbdbcd81"
OPENWEBUI_VERSION="0.13.5"
PYTHON_VERSION="3.11"
PIPER_VERSION="1.9.0"
LAMEENC_VERSION="1.9.0"
FASTER_WHISPER_VERSION="1.2.1"
CTRANSLATE2_VERSION="4.9.2"   # has the Apple GPU (Metal) backend
OPEN_TERMINAL_VERSION="0.18.9"
CODE_SERVER_VERSION="4.135.0"   # VS Code 1.135, tested in the app (1.136+ also has microsoft/vscode#334168)
CODE_SERVER_SHA256="30e8c2fcf3cb7d125c06401ed7f24ff0609634b7ee01f259a52c7d462b90bd4e"
# Piper voices (path under huggingface.co/rhasspy/piper-voices), one per language the voice service speaks.
PIPER_VOICES="en/en_US/lessac/medium/en_US-lessac-medium de/de_DE/thorsten/medium/de_DE-thorsten-medium fa/fa_IR/gyro/medium/fa_IR-gyro-medium"
REPO="k-one-e/hearthmind"

HM_HOME="$HOME/Library/Application Support/Hearthmind"
HM_LOGS="$HOME/Library/Logs/Hearthmind"
HM_APP="$HOME/Applications/Hearthmind.app"
AGENT_PREFIX="io.github.k-one-e.hearthmind"
AGENTS_DIR="$HOME/Library/LaunchAgents"
UID_NUM="$(id -u)"

say()  { printf '\n\033[1;35m==>\033[0m \033[1m%s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
warn() { printf '\033[1;33mWarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mError:\033[0m %s\n' "$*" >&2; exit 1; }
on_error() {
  printf '\033[1;31mError:\033[0m setup stopped unexpectedly (line %s, exit %s). Re-running the installer is safe.\n' "$1" "$2" >&2
}
trap 'on_error "$LINENO" "$?"' ERR

# --- 1. Preflight ------------------------------------------------------------
say "Checking this Mac"
[ "$(uname -s)" = Darwin ] || die "Hearthmind only runs on macOS."
[ "$(uname -m)" = arm64 ] || die "Hearthmind needs an Apple Silicon Mac (M1 or newer)."
macos_major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$macos_major" -ge 14 ] || die "Hearthmind needs macOS 14 (Sonoma) or newer."
ram_gb=$(( $(sysctl -n hw.memsize) / 1073741824 ))
info "macOS $(sw_vers -productVersion), $(sysctl -n machdep.cpu.brand_string), ${ram_gb} GB memory"

# --- 2. Configuration --------------------------------------------------------
# Defaults scale with memory; HM_* environment variables override; config.env persists choices.
if   [ "$ram_gb" -ge 32 ]; then def_text="qwen3:30b"; def_image="x/flux2-klein:9b"
elif [ "$ram_gb" -ge 24 ]; then def_text="qwen3:14b"; def_image="x/flux2-klein"
elif [ "$ram_gb" -ge 16 ]; then def_text="qwen3:8b";  def_image="x/flux2-klein"
else                            def_text="qwen3:4b";  def_image="none"
fi

mkdir -p "$HM_HOME/bin" "$HM_HOME/data" "$HM_LOGS" "$AGENTS_DIR"
CONFIG="$HM_HOME/config.env"
cfg_get() { [ -f "$CONFIG" ] && sed -n "s/^$1=\"\{0,1\}\([^\"]*\)\"\{0,1\}$/\1/p" "$CONFIG" | tail -1; }
pick() { # pick VAR default -> env override, else saved value, else default
  local env_val saved; env_val="$(printenv "$1" || true)"; saved="$(cfg_get "$1" || true)"
  if [ -n "$env_val" ]; then echo "$env_val"; elif [ -n "$saved" ]; then echo "$saved"; else echo "$2"; fi
}
HM_TEXT_MODEL="$(pick HM_TEXT_MODEL "$def_text")"
HM_IMAGE_MODEL="$(pick HM_IMAGE_MODEL "$def_image")"
HM_WEBUI_PORT="$(pick HM_WEBUI_PORT 8765)"
HM_OLLAMA_PORT="$(pick HM_OLLAMA_PORT 11435)"
HM_OLLAMA_MODELS="$(pick HM_OLLAMA_MODELS "$HOME/.ollama/models")"
HM_HTTPS_PROXY="$(pick HM_HTTPS_PROXY "${HTTPS_PROXY:-${https_proxy:-}}")"
HM_VOICE="$(pick HM_VOICE on)"
HM_VOICE_PORT="$(pick HM_VOICE_PORT 11436)"
if [ "$ram_gb" -ge 16 ]; then def_stt="large-v3-turbo"; else def_stt="small"; fi
HM_STT_MODEL="$(pick HM_STT_MODEL "$def_stt")"
HM_CODING="$(pick HM_CODING on)"
HM_TERMINAL_PORT="$(pick HM_TERMINAL_PORT 11437)"
HM_WORKSPACE="$(pick HM_WORKSPACE "$HOME/Hearthmind")"
HM_APPROVALS="$(pick HM_APPROVALS auto)"
HM_EDITOR="$(pick HM_EDITOR on)"
HM_EDITOR_PORT="$(pick HM_EDITOR_PORT 11438)"
# How much text the model sees at once (tokens). Larger needs more memory; chats are compacted near the limit.
if   [ "$ram_gb" -ge 32 ]; then def_ctx=40960
elif [ "$ram_gb" -ge 16 ]; then def_ctx=32768
else                            def_ctx=16384
fi
HM_CONTEXT_LENGTH="$(pick HM_CONTEXT_LENGTH "$def_ctx")"

# Interactive model menu. Reads from /dev/tty so it also works with `curl ... | bash`.
# Skipped when there is no terminal, with HM_NONINTERACTIVE=1, or when HM_*_MODEL is set.
CATALOG="$SRC/scripts/models.txt"
can_ask() { [ -z "${HM_NONINTERACTIVE:-}" ] && { : </dev/tty; } 2>/dev/null; }
model_size() { awk -F'|' -v n="$1" '$2 == n {print $3}' "$CATALOG"; }

choose_model() { # kind current title -> sets CHOSEN
  local kind="$1" current="$2" title="$3" names=() sizes=() descs=() k name size mem desc i ans tag
  while IFS='|' read -r k name size mem desc; do
    case "$k" in "$kind") ;; *) continue ;; esac
    [ "$mem" -le "$ram_gb" ] || continue
    names+=("$name"); sizes+=("$size"); descs+=("$desc")
  done < "$CATALOG"
  {
    printf '\n  \033[1m%s\033[0m  (models that fit %s GB of memory)\n' "$title" "$ram_gb"
    for i in "${!names[@]}"; do
      tag=""; [ "${names[$i]}" = "$current" ] && tag="  \033[1;32m<- Enter\033[0m"
      if [ "${names[$i]}" = none ]; then size="";
      else size="${sizes[$i]} GB"; fi
      printf '   %2d) %-34s %7s  %s%b\n' "$((i + 1))" "${names[$i]}" "$size" "${descs[$i]}" "$tag"
    done
    printf '    c) Another model from ollama.com/search\n'
    case " ${names[*]} " in *" $current "*) ;; *) printf '    Enter keeps: %s\n' "$current" ;; esac
  } >/dev/tty
  while true; do
    printf '  Choice [Enter = %s]: ' "$current" >/dev/tty
    IFS= read -r ans </dev/tty || ans=""
    if [ -z "$ans" ]; then CHOSEN="$current"; return; fi
    if [[ "$ans" =~ ^[0-9]+$ ]] && [ "$ans" -ge 1 ] && [ "$ans" -le "${#names[@]}" ]; then
      CHOSEN="${names[$((ans - 1))]}"; return
    fi
    if [ "$ans" = c ] || [ "$ans" = C ]; then
      printf '  Model name (e.g. gemma3:4b): ' >/dev/tty
      IFS= read -r ans </dev/tty || ans=""
      if [[ "$ans" =~ ^[A-Za-z0-9._/:-]+$ ]]; then CHOSEN="$ans"; return; fi
    fi
    printf '  Please enter a number from the list, c, or just Enter.\n' >/dev/tty
  done
}

if can_ask; then
  say "Choose your models"
  info "You can add more models later from the model menu in the app."
  if [ -z "$(printenv HM_TEXT_MODEL || true)" ]; then
    choose_model text "$HM_TEXT_MODEL" "Text model (for chatting)"; HM_TEXT_MODEL="$CHOSEN"
  fi
  if [ -z "$(printenv HM_IMAGE_MODEL || true)" ]; then
    choose_model image "$HM_IMAGE_MODEL" "Image model (for generating pictures)"; HM_IMAGE_MODEL="$CHOSEN"
  fi
fi

# Web search: Tavily with an API key (reliable, built for AI research), otherwise DuckDuckGo
# (no key, but search engines often block it). The key lives in its own private file.
HM_SEARCH="$(pick HM_SEARCH auto)"
HM_SEARCH_DEFAULT="$(pick HM_SEARCH_DEFAULT on)"
TAVILY_KEY_FILE="$HM_HOME/data/.tavily_api_key"
tavily_ok() { # key -> 0 if Tavily accepts it
  [ "$(curl -s -m 20 -o /dev/null -w '%{http_code}' https://api.tavily.com/search \
       -H "Authorization: Bearer $1" -H 'Content-Type: application/json' \
       -d '{"query":"test","max_results":1}')" = 200 ]
}
save_tavily_key() { (umask 077; printf '%s' "$1" > "$TAVILY_KEY_FILE"); }
if [ "$HM_SEARCH" != off ]; then
  env_key="$(printenv HM_TAVILY_API_KEY || true)"
  if [ -n "$env_key" ]; then
    tavily_ok "$env_key" || warn "Tavily didn't accept HM_TAVILY_API_KEY; saving it anyway."
    save_tavily_key "$env_key"
  elif [ ! -s "$TAVILY_KEY_FILE" ] && can_ask; then
    say "Web search"
    info "With a free Tavily API key the model can search the web and research questions reliably."
    info "Get one at https://app.tavily.com (free: 1,000 searches a month), or press Enter to use DuckDuckGo."
    while true; do
      printf '  Tavily API key [Enter = skip]: ' >/dev/tty
      IFS= read -rs key </dev/tty || key=""; printf '\n' >/dev/tty
      key="$(printf '%s' "$key" | tr -d '[:space:]')"
      [ -z "$key" ] && { info "Using DuckDuckGo. Add a key later with: HM_TAVILY_API_KEY=… and the install command."; break; }
      if tavily_ok "$key"; then save_tavily_key "$key"; info "Key accepted."; break; fi
      printf '  Tavily did not accept that key. Try again, or press Enter to skip.\n' >/dev/tty
    done
  fi
fi
if [ "$HM_SEARCH" = off ]; then HM_SEARCH_ENGINE="off"
elif [ -s "$TAVILY_KEY_FILE" ]; then HM_SEARCH_ENGINE="tavily"
else HM_SEARCH_ENGINE="duckduckgo"
fi

# Make sure the models that still need downloading fit on the disk.
manifest_path() { # ollama model name -> manifest file
  local n="$1" tag="latest" ns="library" repo
  case "$n" in *:*) tag="${n##*:}"; n="${n%:*}" ;; esac
  case "$n" in */*) ns="${n%%/*}"; repo="${n#*/}" ;; *) repo="$n" ;; esac
  echo "$HM_OLLAMA_MODELS/manifests/registry.ollama.ai/$ns/$repo/$tag"
}
need_gb=0
for m in "$HM_TEXT_MODEL" "$HM_IMAGE_MODEL"; do
  [ "$m" = none ] && continue
  [ -f "$(manifest_path "$m")" ] && continue
  s="$(model_size "$m")"; s="${s:-0}"; need_gb=$(( need_gb + ${s%.*} + 1 ))
done
WHISPER_DIR="$HM_HOME/data/cache/whisper/models"
VOICES_DIR="$HM_HOME/voices"
compgen -G "$WHISPER_DIR/models--*$HM_STT_MODEL*" >/dev/null || need_gb=$(( need_gb + 2 ))
[ "$HM_VOICE" = on ] && [ ! -d "$VOICES_DIR" ] && need_gb=$(( need_gb + 1 ))
free_gb="$(df -g "$HOME" | awk 'NR==2 {print $4}')"
if [ $(( need_gb + 5 )) -gt "$free_gb" ]; then
  die "The chosen models need about ${need_gb} GB, but only ${free_gb} GB is free. Free up space or pick smaller models."
fi

cat > "$CONFIG" <<EOF
# Hearthmind configuration. Edit, then re-run the installer to apply.
# HM_IMAGE_MODEL="none" disables image generation.
# HM_VOICE="off" disables spoken replies; HM_STT_MODEL is the Whisper model for speech recognition.
# HM_SEARCH="off" disables web search; HM_SEARCH_DEFAULT="off" leaves it switched off in new chats.
# HM_CODING="off" removes the coding agent; HM_WORKSPACE is the only folder it may change.
# HM_APPROVALS="auto" asks before risky tool calls (switchable per chat in the + menu); "off" never asks.
# HM_EDITOR="off" removes the VS Code editor shown next to the chat.
# HM_CONTEXT_LENGTH is how many tokens the model sees at once; long chats are summarized near that limit.
# HM_HTTPS_PROXY is only needed if your network requires a proxy for downloads.
HM_TEXT_MODEL="$HM_TEXT_MODEL"
HM_IMAGE_MODEL="$HM_IMAGE_MODEL"
HM_VOICE="$HM_VOICE"
HM_STT_MODEL="$HM_STT_MODEL"
HM_SEARCH="$HM_SEARCH"
HM_SEARCH_DEFAULT="$HM_SEARCH_DEFAULT"
HM_CODING="$HM_CODING"
HM_WORKSPACE="$HM_WORKSPACE"
HM_APPROVALS="$HM_APPROVALS"
HM_EDITOR="$HM_EDITOR"
HM_CONTEXT_LENGTH="$HM_CONTEXT_LENGTH"
HM_WEBUI_PORT="$HM_WEBUI_PORT"
HM_OLLAMA_PORT="$HM_OLLAMA_PORT"
HM_VOICE_PORT="$HM_VOICE_PORT"
HM_TERMINAL_PORT="$HM_TERMINAL_PORT"
HM_EDITOR_PORT="$HM_EDITOR_PORT"
HM_OLLAMA_MODELS="$HM_OLLAMA_MODELS"
HM_HTTPS_PROXY="$HM_HTTPS_PROXY"
EOF
info "Text model:  $HM_TEXT_MODEL"
info "Image model: $HM_IMAGE_MODEL"
info "Voice:       speech recognition $HM_STT_MODEL, spoken replies $HM_VOICE (English / German / Persian)"
info "Web search:  $HM_SEARCH_ENGINE$([ "$HM_SEARCH_ENGINE" != off ] && [ "$HM_SEARCH_DEFAULT" = on ] && echo ", on in new chats")"
info "Coding:      $([ "$HM_CODING" = on ] && echo "agent works in $HM_WORKSPACE (sandboxed)" || echo off)"
info "Approvals:   $([ "$HM_APPROVALS" = auto ] && echo "asks before risky actions" || echo "never asks")"
info "Editor:      $([ "$HM_EDITOR" = on ] && echo "VS Code (code-server) next to the chat" || echo off)"
info "Chat:        http://127.0.0.1:$HM_WEBUI_PORT   (Ollama on port $HM_OLLAMA_PORT)"

if [ -n "$HM_HTTPS_PROXY" ]; then export HTTPS_PROXY="$HM_HTTPS_PROXY" HTTP_PROXY="$HM_HTTPS_PROXY"; fi
export NO_PROXY="localhost,127.0.0.1" no_proxy="localhost,127.0.0.1"

our_pids() {
  for a in ollama webui voice terminal editor; do
    { launchctl print "gui/$UID_NUM/$AGENT_PREFIX.$a" 2>/dev/null || true; } | awk '$1 == "pid" {print $3}'
  done
}
mine="$(our_pids)"
is_ours() { # pid -> 0 if it or one of its parents is a Hearthmind service (code-server listens from a child)
  local p="$1"
  while [ -n "$p" ] && [ "$p" -gt 1 ]; do
    grep -qx "$p" <<<"$mine" && return 0
    p="$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')"
  done
  return 1
}
ports=("$HM_WEBUI_PORT" "$HM_OLLAMA_PORT"); [ "$HM_VOICE" = on ] && ports+=("$HM_VOICE_PORT")
[ "$HM_CODING" = on ] && ports+=("$HM_TERMINAL_PORT")
[ "$HM_EDITOR" = on ] && ports+=("$HM_EDITOR_PORT")
for p in "${ports[@]}"; do
  pid="$(lsof -tnP -iTCP:"$p" -sTCP:LISTEN 2>/dev/null | head -1 || true)"
  if [ -n "$pid" ] && ! is_ours "$pid"; then
    die "Port $p is already used by '$(ps -o comm= -p "$pid")'. Re-run with the matching HM_*_PORT setting (see config.env) set to a free port."
  fi
done

# --- 3. uv (Python tooling), kept inside Hearthmind's own folder -------------
export UV_TOOL_DIR="$HM_HOME/tools" UV_TOOL_BIN_DIR="$HM_HOME/bin" \
       UV_PYTHON_INSTALL_DIR="$HM_HOME/python" UV_PYTHON_PREFERENCE=only-managed
UV="$HM_HOME/bin/uv"
if [ ! -x "$UV" ]; then
  say "Installing uv"
  curl -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR="$HM_HOME/bin" UV_NO_MODIFY_PATH=1 sh >/dev/null 2>&1 \
    || die "Could not install uv."
fi
info "$("$UV" --version)"

# --- 4. Open WebUI ------------------------------------------------------------
WEBUI_PY="$HM_HOME/tools/open-webui/bin/python"
current_webui="$("$WEBUI_PY" -c 'import importlib.metadata as m; print(m.version("open-webui"))' 2>/dev/null || true)"
if [ "$current_webui" != "$OPENWEBUI_VERSION" ]; then
  say "Installing Open WebUI $OPENWEBUI_VERSION (a few minutes the first time)"
  nice -n 10 "$UV" tool install --force --python "$PYTHON_VERSION" "open-webui==$OPENWEBUI_VERSION" 2>&1 \
    | grep -v -e 'is not on your PATH' -e '^ [+-] ' | tail -3
else
  info "Open WebUI $OPENWEBUI_VERSION already installed"
fi

# --- 5. Ollama ----------------------------------------------------------------
OLLAMA="$HM_HOME/ollama/ollama"
# `ollama --version` adds warning lines when no server answers, so extract just the number.
current_ollama="$("$OLLAMA" --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | tail -1 || true)"
if [ "$current_ollama" != "$OLLAMA_VERSION" ]; then
  say "Installing Ollama $OLLAMA_VERSION"
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/hm-ollama.XXXXXX")"
  curl -fL --progress-bar -o "$tmp/ollama-darwin.tgz" \
    "https://github.com/ollama/ollama/releases/download/v$OLLAMA_VERSION/ollama-darwin.tgz"
  echo "$OLLAMA_SHA256  $tmp/ollama-darwin.tgz" | shasum -a 256 -c - >/dev/null || die "Ollama download failed its checksum."
  mkdir -p "$tmp/ollama"; tar -xzf "$tmp/ollama-darwin.tgz" -C "$tmp/ollama"
  launchctl bootout "gui/$UID_NUM/$AGENT_PREFIX.ollama" 2>/dev/null || true
  rm -rf "$HM_HOME/ollama"; mv "$tmp/ollama" "$HM_HOME/ollama"; rm -rf "$tmp"
else
  info "Ollama $OLLAMA_VERSION already installed"
fi

# --- 5b. Voice: Whisper (speech recognition) and Piper (spoken replies) --------------
say "Setting up voice conversations"
# Pre-download the Whisper model where Open WebUI looks for it; it runs offline afterwards.
info "Speech recognition model: $HM_STT_MODEL"
mkdir -p "$WHISPER_DIR"
HF_HUB_DISABLE_PROGRESS_BARS=1 "$WEBUI_PY" -c '
import sys
from faster_whisper.utils import download_model
download_model(sys.argv[1], cache_dir=sys.argv[2])
' "$HM_STT_MODEL" "$WHISPER_DIR" >/dev/null 2>&1 || die "Could not download the Whisper model $HM_STT_MODEL."

if [ "$HM_VOICE" = on ]; then
  PIPER_PY="$HM_HOME/tools/piper-tts/bin/python"
  want="$PIPER_VERSION $FASTER_WHISPER_VERSION $CTRANSLATE2_VERSION"
  have="$("$PIPER_PY" -c 'import importlib.metadata as m; print(*(m.version(p) for p in ("piper-tts", "faster-whisper", "ctranslate2")))' 2>/dev/null || true)"
  if [ "$have" != "$want" ]; then
    info "Installing the voice service (Piper $PIPER_VERSION, faster-whisper $FASTER_WHISPER_VERSION)"
    nice -n 10 "$UV" tool install --force --python "$PYTHON_VERSION" "piper-tts==$PIPER_VERSION" \
      --with "lameenc==$LAMEENC_VERSION" --with "faster-whisper==$FASTER_WHISPER_VERSION" --with "ctranslate2==$CTRANSLATE2_VERSION" 2>&1 \
      | grep -v -e 'is not on your PATH' -e '^ [+-] ' | tail -1
  fi
  mkdir -p "$VOICES_DIR"
  for v in $PIPER_VOICES; do
    name="${v##*/}"
    for ext in onnx onnx.json; do
      [ -s "$VOICES_DIR/$name.$ext" ] && continue
      info "Voice: $name.$ext"
      curl -fsSL -o "$VOICES_DIR/$name.$ext.part" "https://huggingface.co/rhasspy/piper-voices/resolve/main/$v.$ext" \
        || die "Could not download voice $name"
      mv "$VOICES_DIR/$name.$ext.part" "$VOICES_DIR/$name.$ext"
    done
  done
fi

# --- 5c. Coding agent: Open Terminal (terminal + files) inside macOS's sandbox ------------
if [ "$HM_CODING" = on ]; then
  say "Setting up the coding agent"
  OT="$HM_HOME/tools/open-terminal/bin/python"
  current_ot="$("$OT" -c 'import importlib.metadata as m; print(m.version("open-terminal"))' 2>/dev/null || true)"
  if [ "$current_ot" != "$OPEN_TERMINAL_VERSION" ]; then
    info "Installing Open Terminal $OPEN_TERMINAL_VERSION"
    nice -n 10 "$UV" tool install --force --python "$PYTHON_VERSION" "open-terminal==$OPEN_TERMINAL_VERSION" 2>&1 \
      | grep -v -e 'is not on your PATH' -e '^ [+-] ' | tail -1
  fi
  # Local models often pad replace_file_content with empty {target:"", replacement:""} entries; an
  # empty target "matches" everywhere, so Open Terminal rejected the whole edit. Skip such no-op entries.
  "$OT" - <<'PY' || warn "Could not patch Open Terminal's file editing (edits still work, just stricter)."
import pathlib, open_terminal
p = pathlib.Path(open_terminal.__file__).with_name("main.py")
s = p.read_text()
old = "    for chunk in request.replacements:\n"
new = old + "        if not chunk.target or chunk.target == chunk.replacement:\n            continue  # hearthmind: skip empty/no-op entries\n"
if "hearthmind: skip empty" not in s:
    if s.count(old) != 1:
        raise SystemExit(1)
    p.write_text(s.replace(old, new))
PY
  mkdir -p "$HM_WORKSPACE"
  info "Workspace: $HM_WORKSPACE (the only folder the agent can change)"
fi

# --- 5d. Editor: VS Code in the browser (code-server), shown next to the chat ------------------
if [ "$HM_EDITOR" = on ]; then
  current_cs="$(cat "$HM_HOME/code-server/.hearthmind-version" 2>/dev/null || true)"
  if [ "$current_cs" != "$CODE_SERVER_VERSION" ]; then
    say "Installing the editor (VS Code / code-server $CODE_SERVER_VERSION)"
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/hm-cs.XXXXXX")"
    curl -fL --progress-bar -o "$tmp/cs.tgz" \
      "https://github.com/coder/code-server/releases/download/v$CODE_SERVER_VERSION/code-server-$CODE_SERVER_VERSION-macos-arm64.tar.gz"
    echo "$CODE_SERVER_SHA256  $tmp/cs.tgz" | shasum -a 256 -c - >/dev/null || die "The editor download failed its checksum."
    mkdir -p "$tmp/cs"; tar -xzf "$tmp/cs.tgz" -C "$tmp/cs" --strip-components 1
    echo "$CODE_SERVER_VERSION" > "$tmp/cs/.hearthmind-version"
    launchctl bootout "gui/$UID_NUM/$AGENT_PREFIX.editor" 2>/dev/null || true
    rm -rf "$HM_HOME/code-server"; mv "$tmp/cs" "$HM_HOME/code-server"; rm -rf "$tmp"
  fi
fi

# --- 6. Runtime scripts -----------------------------------------------------------
say "Installing background services"
for f in env.sh run-ollama.sh run-webui.sh run-voice.sh run-sync.sh run-terminal.sh run-editor.sh start-services.sh; do
  install -m 755 "$SRC/runtime/$f" "$HM_HOME/bin/$f"
done
install -m 644 "$SRC/runtime/voice_server.py" "$HM_HOME/bin/voice_server.py"
install -m 644 "$SRC/runtime/agent-sandbox.sb" "$HM_HOME/bin/agent-sandbox.sb"
install -m 644 "$SRC/scripts/configure.py" "$HM_HOME/bin/configure.py"
[ -f "$HM_HOME/data/.webui_secret_key" ] || (umask 077; openssl rand -hex 32 > "$HM_HOME/data/.webui_secret_key")
[ -f "$HM_HOME/data/.terminal_api_key" ] || (umask 077; openssl rand -hex 32 > "$HM_HOME/data/.terminal_api_key")
[ -f "$HM_HOME/data/.editor_password" ] || (umask 077; openssl rand -hex 24 > "$HM_HOME/data/.editor_password")

write_agent() { # label script logfile
  cat > "$AGENTS_DIR/$1.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$1</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$HM_HOME/bin/$2</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ThrottleInterval</key><integer>20</integer>
  <key>AssociatedBundleIdentifiers</key><string>io.github.k-one-e.hearthmind</string>
  <key>StandardOutPath</key><string>$HM_LOGS/$3</string>
  <key>StandardErrorPath</key><string>$HM_LOGS/$3</string>
</dict>
</plist>
EOF
}
write_interval_agent() { # label script logfile seconds
  cat > "$AGENTS_DIR/$1.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$1</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$HM_HOME/bin/$2</string></array>
  <key>StartInterval</key><integer>$4</integer>
  <key>ProcessType</key><string>Background</string>
  <key>AssociatedBundleIdentifiers</key><string>io.github.k-one-e.hearthmind</string>
  <key>StandardOutPath</key><string>$HM_LOGS/$3</string>
  <key>StandardErrorPath</key><string>$HM_LOGS/$3</string>
</dict>
</plist>
EOF
}
reload_agent() {
  launchctl bootout "gui/$UID_NUM/$1" 2>/dev/null || true
  for _ in 1 2 3 4 5; do launchctl print "gui/$UID_NUM/$1" >/dev/null 2>&1 || break; sleep 1; done
  launchctl bootstrap "gui/$UID_NUM" "$AGENTS_DIR/$1.plist"
}
write_agent "$AGENT_PREFIX.ollama" run-ollama.sh ollama.log
write_agent "$AGENT_PREFIX.webui"  run-webui.sh  webui.log

if [ "$HM_VOICE" = on ]; then
  write_agent "$AGENT_PREFIX.voice" run-voice.sh voice.log
  reload_agent "$AGENT_PREFIX.voice"
else
  launchctl bootout "gui/$UID_NUM/$AGENT_PREFIX.voice" 2>/dev/null || true
  rm -f "$AGENTS_DIR/$AGENT_PREFIX.voice.plist"
fi

if [ "$HM_CODING" = on ]; then
  write_agent "$AGENT_PREFIX.terminal" run-terminal.sh terminal.log
  reload_agent "$AGENT_PREFIX.terminal"
else
  launchctl bootout "gui/$UID_NUM/$AGENT_PREFIX.terminal" 2>/dev/null || true
  rm -f "$AGENTS_DIR/$AGENT_PREFIX.terminal.plist"
fi

if [ "$HM_EDITOR" = on ]; then
  write_agent "$AGENT_PREFIX.editor" run-editor.sh editor.log
  reload_agent "$AGENT_PREFIX.editor"
else
  launchctl bootout "gui/$UID_NUM/$AGENT_PREFIX.editor" 2>/dev/null || true
  rm -f "$AGENTS_DIR/$AGENT_PREFIX.editor.plist"
fi

reload_agent "$AGENT_PREFIX.ollama"
for _ in $(seq 1 60); do curl -s --noproxy '*' -m 2 "http://127.0.0.1:$HM_OLLAMA_PORT/api/version" >/dev/null && break; sleep 1; done
curl -s --noproxy '*' -m 2 "http://127.0.0.1:$HM_OLLAMA_PORT/api/version" >/dev/null \
  || die "Ollama did not start. See $HM_LOGS/ollama.log"
info "Ollama is running"

# Seed the embedding model Open WebUI needs from an existing cache, if there is one.
hf_model="models--sentence-transformers--all-MiniLM-L6-v2"
if [ ! -d "$HM_HOME/cache/huggingface/hub/$hf_model" ] && [ -d "$HOME/.cache/huggingface/hub/$hf_model" ]; then
  mkdir -p "$HM_HOME/cache/huggingface/hub"
  cp -R "$HOME/.cache/huggingface/hub/$hf_model" "$HM_HOME/cache/huggingface/hub/"
fi
reload_agent "$AGENT_PREFIX.webui"

# --- 7. Models (downloads in parallel with Open WebUI's first start) --------------
say "Downloading models (this is the long part: several GB)"
for m in "$HM_TEXT_MODEL" "$HM_IMAGE_MODEL"; do
  [ "$m" = none ] && continue
  info "$m"
  OLLAMA_HOST="127.0.0.1:$HM_OLLAMA_PORT" "$OLLAMA" pull "$m" || die "Could not download model $m"
done

# --- 8. Wait for Open WebUI, then configure it ------------------------------------
say "Starting the chat server (the very first start can take several minutes)"
start=$(date +%s); next=30
until [ "$(curl -s --noproxy '*' -m 2 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$HM_WEBUI_PORT/health")" = 200 ]; do
  elapsed=$(( $(date +%s) - start ))
  [ "$elapsed" -gt 1800 ] && die "Open WebUI did not start within 30 minutes. See $HM_LOGS/webui.log"
  if [ "$elapsed" -ge "$next" ]; then info "still starting (${elapsed}s)…"; next=$(( next + 30 )); fi
  sleep 2
done
info "Chat server is running"

if [ "$HM_VOICE" = on ]; then
  for _ in $(seq 1 60); do curl -s --noproxy '*' -m 2 "http://127.0.0.1:$HM_VOICE_PORT/health" >/dev/null && break; sleep 1; done
  curl -s --noproxy '*' -m 2 "http://127.0.0.1:$HM_VOICE_PORT/health" >/dev/null \
    || die "The voice service did not start. See $HM_LOGS/voice.log"
  info "Voice service is running"
fi

if [ "$HM_CODING" = on ]; then
  for _ in $(seq 1 60); do curl -s --noproxy '*' -m 2 -o /dev/null "http://127.0.0.1:$HM_TERMINAL_PORT/openapi.json" && break; sleep 1; done
  curl -s --noproxy '*' -m 2 -o /dev/null "http://127.0.0.1:$HM_TERMINAL_PORT/openapi.json" \
    || die "The coding agent's terminal did not start. See $HM_LOGS/terminal.log"
  info "Coding agent terminal is running"
fi

if [ "$HM_EDITOR" = on ]; then
  for _ in $(seq 1 60); do curl -s --noproxy '*' -m 2 -o /dev/null "http://127.0.0.1:$HM_EDITOR_PORT/healthz" && break; sleep 1; done
  curl -s --noproxy '*' -m 2 -o /dev/null "http://127.0.0.1:$HM_EDITOR_PORT/healthz" \
    || die "The editor did not start. See $HM_LOGS/editor.log"
  info "Editor is running"
fi

say "Configuring Open WebUI"
export HM_HOME
HM_WEBUI_PORT="$HM_WEBUI_PORT" HM_OLLAMA_PORT="$HM_OLLAMA_PORT" HM_TEXT_MODEL="$HM_TEXT_MODEL" \
HM_IMAGE_MODEL="$HM_IMAGE_MODEL" HM_VOICE="$HM_VOICE" HM_VOICE_PORT="$HM_VOICE_PORT" HM_STT_MODEL="$HM_STT_MODEL" \
HM_SEARCH_ENGINE="$HM_SEARCH_ENGINE" HM_SEARCH_DEFAULT="$HM_SEARCH_DEFAULT" HM_TAVILY_KEY_FILE="$TAVILY_KEY_FILE" \
HM_CODING="$HM_CODING" HM_TERMINAL_PORT="$HM_TERMINAL_PORT" HM_WORKSPACE="$HM_WORKSPACE" HM_APPROVALS="$HM_APPROVALS" \
HM_CONTEXT_LENGTH="$HM_CONTEXT_LENGTH" \
  "$WEBUI_PY" "$HM_HOME/bin/configure.py"

# From now on, react to models added or removed in the app.
write_interval_agent "$AGENT_PREFIX.sync" run-sync.sh sync.log 30
reload_agent "$AGENT_PREFIX.sync"

# --- 9. The Hearthmind app ----------------------------------------------------------
say "Installing Hearthmind.app"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/hm-app.XXXXXX")"
got_app=""
ref="${HEARTHMIND_REF:-}"
if [ -z "${HM_BUILD_APP:-}" ] && [[ "$ref" == v* ]]; then
  base="https://github.com/$REPO/releases/download/$ref"
  if curl -fsSL -o "$tmp/Hearthmind.zip" "$base/Hearthmind-macos-arm64.zip" \
     && curl -fsSL -o "$tmp/Hearthmind.zip.sha256" "$base/Hearthmind-macos-arm64.zip.sha256"; then
    (cd "$tmp" && echo "$(awk '{print $1}' Hearthmind.zip.sha256)  Hearthmind.zip" | shasum -a 256 -c - >/dev/null) \
      || die "Hearthmind.app download failed its checksum."
    ditto -xk "$tmp/Hearthmind.zip" "$tmp/unzipped"
    got_app="$tmp/unzipped/Hearthmind.app"
    info "Downloaded prebuilt app ($ref)"
  fi
fi
if [ -z "$got_app" ]; then
  xcrun --find swiftc >/dev/null 2>&1 || die "No prebuilt app for '${ref:-local checkout}' and no Swift compiler. Install a release: HEARTHMIND_REF=<tag>."
  info "Building from source"
  HM_APP_OUT="$tmp/Hearthmind.app" /bin/bash "$SRC/app/build.sh" >/dev/null
  got_app="$tmp/Hearthmind.app"
fi
osascript -e 'tell application "Hearthmind" to quit' >/dev/null 2>&1 || true
mkdir -p "$HOME/Applications"; rm -rf "$HM_APP"; ditto "$got_app" "$HM_APP"; rm -rf "$tmp"
xattr -dr com.apple.quarantine "$HM_APP" 2>/dev/null || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HM_APP" || true
info "Installed $HM_APP"

say "Done! Hearthmind is ready."
info "Open it any time from ~/Applications/Hearthmind.app (or Spotlight: \"Hearthmind\")."
info "Settings: $CONFIG    Logs: $HM_LOGS"
[ -n "${HM_NO_OPEN:-}" ] || open "$HM_APP"
