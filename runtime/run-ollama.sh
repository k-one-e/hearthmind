#!/bin/bash
# launchd: io.github.k-one-e.hearthmind.ollama
# shellcheck source=runtime/env.sh
. "$(dirname "$0")/env.sh"
export OLLAMA_HOST="127.0.0.1:$HM_OLLAMA_PORT"
export OLLAMA_MODELS="$HM_OLLAMA_MODELS"
exec "$HM_HOME/ollama/ollama" serve
