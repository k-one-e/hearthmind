#!/bin/bash
# launchd: io.github.k-one-e.hearthmind.sync (every 30 s)
# Keeps Open WebUI in step with models added or removed in the app (see configure.py --sync).
# shellcheck source=runtime/env.sh
. "$(dirname "$0")/env.sh"
export HM_HOME HM_WEBUI_PORT HM_OLLAMA_PORT HM_TEXT_MODEL HM_IMAGE_MODEL
exec nice -n 10 "$HM_HOME/tools/open-webui/bin/python" "$HM_HOME/bin/configure.py" --sync
