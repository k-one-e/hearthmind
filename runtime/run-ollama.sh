#!/bin/bash
# launchd: io.github.k-one-e.hearthmind.ollama
# shellcheck source=runtime/env.sh
. "$(dirname "$0")/env.sh"
export OLLAMA_HOST="127.0.0.1:$HM_OLLAMA_PORT"
export OLLAMA_MODELS="$HM_OLLAMA_MODELS"
# Context window for every model (capped by what each model supports).
[ -n "${HM_CONTEXT_LENGTH:-}" ] && export OLLAMA_CONTEXT_LENGTH="$HM_CONTEXT_LENGTH"
exec "$HM_HOME/ollama/ollama" serve
