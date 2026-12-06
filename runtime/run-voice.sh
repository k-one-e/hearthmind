#!/bin/bash
# launchd: io.github.k-one-e.hearthmind.voice
# shellcheck source=runtime/env.sh
. "$(dirname "$0")/env.sh"
export HM_VOICES_DIR="$HM_HOME/voices" HM_VOICE_PORT HM_STT_MODEL
export HM_WHISPER_DIR="$HM_HOME/data/cache/whisper/models" HF_HUB_OFFLINE=1
exec nice -n 5 "$HM_HOME/tools/piper-tts/bin/python" -W ignore::DeprecationWarning "$HM_HOME/bin/voice_server.py"
