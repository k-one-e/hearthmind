#!/bin/bash
# shellcheck disable=SC2034  # variables are used by the scripts that source this file
# Shared by the runtime scripts: locations + user configuration.
HM_HOME="$HOME/Library/Application Support/Hearthmind"
HM_LOGS="$HOME/Library/Logs/Hearthmind"
AGENT_PREFIX="io.github.k-one-e.hearthmind"
HM_WEBUI_PORT=8765
HM_OLLAMA_PORT=11435
HM_VOICE_PORT=11436
HM_VOICE="on"
HM_STT_MODEL="large-v3-turbo"
HM_CODING="on"
HM_TERMINAL_PORT=11437
HM_WORKSPACE="$HOME/Hearthmind"
HM_EDITOR="on"
HM_EDITOR_PORT=11438
HM_OLLAMA_MODELS="$HOME/.ollama/models"
HM_HTTPS_PROXY=""
# shellcheck source=/dev/null
[ -f "$HM_HOME/config.env" ] && . "$HM_HOME/config.env"

export NO_PROXY="localhost,127.0.0.1" no_proxy="localhost,127.0.0.1"
if [ -n "$HM_HTTPS_PROXY" ]; then
  export HTTPS_PROXY="$HM_HTTPS_PROXY" HTTP_PROXY="$HM_HTTPS_PROXY"
fi
