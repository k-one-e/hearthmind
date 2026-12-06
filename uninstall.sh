#!/bin/bash
# Removes Hearthmind.
#
#   curl -fsSL https://raw.githubusercontent.com/k-one-e/hearthmind/main/uninstall.sh | bash
#   ... | bash -s -- --all     also deletes your chats and settings
#
# Downloaded models are never deleted automatically, because other Ollama installs may share them.
set -euo pipefail

HM_HOME="$HOME/Library/Application Support/Hearthmind"
AGENT_PREFIX="io.github.k-one-e.hearthmind"
ALL=""
[ "${1:-}" = "--all" ] && ALL=1

say() { printf '\033[1;35m==>\033[0m %s\n' "$*"; }

models_dir="$HOME/.ollama/models"
if [ -f "$HM_HOME/config.env" ]; then
  saved="$(sed -n 's/^HM_OLLAMA_MODELS="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$HM_HOME/config.env" | tail -1)"
  [ -n "$saved" ] && models_dir="$saved"
fi

say "Stopping Hearthmind"
osascript -e 'tell application "Hearthmind" to quit' >/dev/null 2>&1 || true
for a in sync webui voice terminal editor ollama; do
  launchctl bootout "gui/$(id -u)/$AGENT_PREFIX.$a" 2>/dev/null || true
  rm -f "$HOME/Library/LaunchAgents/$AGENT_PREFIX.$a.plist"
done

say "Removing the app and its tools"
rm -rf "$HOME/Applications/Hearthmind.app" "$HOME/Library/Logs/Hearthmind"
# The app's own WebKit storage, caches and window state.
BUNDLE_ID="io.github.k-one-e.hearthmind"
rm -rf "$HOME/Library/Caches/$BUNDLE_ID" "$HOME/Library/WebKit/$BUNDLE_ID" \
       "$HOME/Library/HTTPStorages/$BUNDLE_ID"* "$HOME/Library/Saved Application State/$BUNDLE_ID.savedState"
defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
rm -f "$HOME/Library/Preferences/$BUNDLE_ID.plist"
if [ -n "$ALL" ]; then
  rm -rf "$HM_HOME"
  say "Removed everything, including chats and settings"
else
  find "$HM_HOME" -mindepth 1 -maxdepth 1 ! -name data ! -name config.env ! -name project-folders -exec rm -rf {} + 2>/dev/null || true
  say "Kept your chats and settings in: $HM_HOME"
  echo "    (re-installing picks them up again; delete them with: rm -rf \"$HM_HOME\")"
fi

echo
echo "Models were kept in $models_dir ($(du -sh "$models_dir" 2>/dev/null | cut -f1 || echo '?'))."
echo "To delete them too:  rm -rf \"$models_dir\""
if [ -d "$HOME/Hearthmind" ]; then echo "Your coding projects in ~/Hearthmind were kept."; fi
