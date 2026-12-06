#!/bin/bash
# launchd: io.github.k-one-e.hearthmind.terminal
# The coding agent's terminal (Open Terminal), confined by macOS's sandbox: it can read the system
# and most of your files, but only write inside the workspace (~/Hearthmind by default), the project
# folders you opened in the app, and cache/temp folders; it can't read secrets (see agent-sandbox.sb).
# shellcheck source=runtime/env.sh
. "$(dirname "$0")/env.sh"
mkdir -p "$HM_WORKSPACE" "$HM_HOME/terminal"
cd "$HM_WORKSPACE" || exit 1

# Only terminal and files: no desktop control, browser or third-party agent programs.
export OPEN_TERMINAL_API_KEY
OPEN_TERMINAL_API_KEY="$(cat "$HM_HOME/data/.terminal_api_key")"
export OPEN_TERMINAL_ENABLE_DESKTOP=false OPEN_TERMINAL_ENABLE_BROWSER=false \
       OPEN_TERMINAL_ENABLE_AGENTS=false OPEN_TERMINAL_ENABLE_NOTEBOOKS=false \
       OPEN_TERMINAL_FILE_BROWSER_ROOT=home OPEN_TERMINAL_LOG_DIR="$HM_HOME/terminal/logs" \
       OPEN_TERMINAL_EXECUTE_TIMEOUT=600
unset HTTPS_PROXY HTTP_PROXY  # set below only if Hearthmind is configured with a proxy
if [ -n "$HM_HTTPS_PROXY" ]; then export HTTPS_PROXY="$HM_HTTPS_PROXY" HTTP_PROXY="$HM_HTTPS_PROXY"; fi

# Hearthmind's own Python and uv come first, so `python3` works even without Xcode's tools.
for d in "$HM_HOME"/python/cpython-*/bin; do [ -d "$d" ] && PATH="$d:$PATH"; done
mkdir -p "$HM_HOME/terminal/bin"
ln -sf "$HM_HOME/bin/uv" "$HM_HOME/terminal/bin/uv"; ln -sf "$HM_HOME/bin/uvx" "$HM_HOME/terminal/bin/uvx"
export PATH="$HM_HOME/terminal/bin:$PATH:/opt/homebrew/bin:/usr/local/bin"
# uv's Python installs and tools go to a place the sandbox allows; projects use .venv in the workspace.
export UV_PYTHON_INSTALL_DIR="$HM_HOME/terminal/python" UV_TOOL_DIR="$HM_HOME/terminal/uv-tools" \
       UV_TOOL_BIN_DIR="$HM_HOME/terminal/bin" PIP_REQUIRE_VIRTUALENV=true

# Project folders opened in the app (Projects > Open Project Folder…) become writable too.
# Only real folders inside your home qualify; home itself, ~/Library and Hearthmind's own folder never do.
project_rules=""
while IFS= read -r dir || [ -n "$dir" ]; do
  dir="${dir%/}"
  case "$dir" in ""|*'"'*|*\\*) continue ;; esac
  case "$dir" in "$HOME"/*) ;; *) continue ;; esac
  case "$dir" in "$HOME/Library"|"$HOME/Library/"*|"$HM_HOME"|"$HM_HOME/"*) continue ;; esac
  [ -d "$dir" ] || continue
  project_rules="$project_rules  (subpath \"$dir\")\n"
done < <(cat "$HM_HOME/project-folders" 2>/dev/null)
profile="$HM_HOME/terminal/sandbox.sb"
awk -v rules="$project_rules" '/;; @PROJECT_FOLDERS@/ { printf "%s", rules; next } { print }' \
  "$HM_HOME/bin/agent-sandbox.sb" > "$profile"

exec /usr/bin/sandbox-exec \
  -D HOME="$HOME" -D WORKSPACE="$HM_WORKSPACE" -D STATE="$HM_HOME/terminal" \
  -f "$profile" \
  "$HM_HOME/bin/open-terminal" run --isolated --host 127.0.0.1 --port "$HM_TERMINAL_PORT" --cwd "$HM_WORKSPACE"
