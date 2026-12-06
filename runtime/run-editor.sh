#!/bin/bash
# launchd: io.github.k-one-e.hearthmind.editor
# The VS Code editor (code-server) shown next to the chat in Hearthmind.app.
# It's your own editor, like VS Code itself, so it isn't sandboxed; it only listens on 127.0.0.1
# and needs a password that the app enters for you.
# shellcheck source=runtime/env.sh
. "$(dirname "$0")/env.sh"
ED="$HM_HOME/editor"
mkdir -p "$ED/user/User" "$ED/extensions" "$HM_WORKSPACE"

# The password goes into a private config file rather than the environment, so the editor's
# terminals don't inherit it.
(umask 077; printf 'auth: password\npassword: %s\n' "$(cat "$HM_HOME/data/.editor_password")" > "$ED/config.yaml")

# First start: sensible defaults (you can change them in the editor's settings afterwards).
if [ ! -f "$ED/user/User/settings.json" ]; then
  cat > "$ED/user/User/settings.json" <<'EOF'
{
  "workbench.colorTheme": "Default Dark Modern",
  "workbench.startupEditor": "none",
  "telemetry.telemetryLevel": "off",
  "security.workspace.trust.enabled": false,
  "files.autoSave": "afterDelay",
  "terminal.integrated.defaultProfile.osx": "zsh",
  "chat.disableAIFeatures": true,
  "workbench.secondarySideBar.defaultVisibility": "hidden",
  "window.menuBarVisibility": "classic"
}
EOF
fi

# A normal login shell environment for the editor's terminal, plus Hearthmind's Python and uv.
SHELL="$(dscl . -read "$HOME" UserShell 2>/dev/null | awk '{print $2}')"; export SHELL="${SHELL:-/bin/zsh}"
PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
for d in "$HM_HOME"/python/cpython-*/bin; do [ -d "$d" ] && PATH="$PATH:$d"; done
export PATH="$PATH:$HM_HOME/terminal/bin"

exec nice -n 5 "$HM_HOME/code-server/bin/code-server" --config "$ED/config.yaml" \
  --bind-addr "127.0.0.1:$HM_EDITOR_PORT" \
  --user-data-dir "$ED/user" --extensions-dir "$ED/extensions" \
  --disable-telemetry --disable-update-check --disable-getting-started-override --disable-workspace-trust \
  "$HM_WORKSPACE"
