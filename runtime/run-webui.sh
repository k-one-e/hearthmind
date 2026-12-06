#!/bin/bash
# launchd: io.github.k-one-e.hearthmind.webui
# shellcheck source=runtime/env.sh
. "$(dirname "$0")/env.sh"
cd "$HM_HOME/data" || exit 1

export DATA_DIR="$HM_HOME/data"
WEBUI_SECRET_KEY="$(cat "$HM_HOME/data/.webui_secret_key")"
export WEBUI_SECRET_KEY
export WEBUI_AUTH=False                 # single local user; the server only listens on 127.0.0.1
export ENABLE_VERSION_UPDATE_CHECK=False
export HF_HOME="$HM_HOME/cache/huggingface"
# After the embedding model has been downloaded once, skip Hugging Face network checks at startup.
if [ -d "$HF_HOME/hub/models--sentence-transformers--all-MiniLM-L6-v2/snapshots" ]; then
  export HF_HUB_OFFLINE=1
fi

export OLLAMA_BASE_URL="http://127.0.0.1:$HM_OLLAMA_PORT"
export ENABLE_OPENAI_API=False
export DEFAULT_MODELS="$HM_TEXT_MODEL"

# Images go through Ollama's OpenAI-compatible /v1/images/generations endpoint.
# These only seed a fresh install; scripts/configure.py keeps them in sync afterwards.
if [ "${HM_IMAGE_MODEL:-none}" != none ]; then
  export ENABLE_IMAGE_GENERATION=True
  export IMAGE_GENERATION_ENGINE=openai
  export IMAGES_OPENAI_API_BASE_URL="http://127.0.0.1:$HM_OLLAMA_PORT/v1"
  export IMAGES_OPENAI_API_KEY=ollama
  export IMAGE_GENERATION_MODEL="$HM_IMAGE_MODEL"
  export IMAGE_SIZE=1024x1024
  export ENABLE_IMAGE_PROMPT_GENERATION=False
fi

# Voice: Hearthmind's voice service does speech recognition (Whisper on the Apple GPU) and
# spoken replies (Piper). Without it, Open WebUI's built-in Whisper (CPU) is used.
# Recordings are passed on unconverted (Whisper decodes them itself), so ffmpeg isn't needed.
export BYPASS_PYDUB_PREPROCESSING=True
export AUDIO_STT_ENGINE=""
export WHISPER_MODEL="$HM_STT_MODEL"
export WHISPER_MODEL_AUTO_UPDATE=False
if [ "$HM_VOICE" = on ]; then
  export AUDIO_STT_ENGINE=openai
  export AUDIO_STT_OPENAI_API_BASE_URL="http://127.0.0.1:$HM_VOICE_PORT/v1"
  export AUDIO_STT_OPENAI_API_KEY=hearthmind
  export AUDIO_STT_MODEL="$HM_STT_MODEL"
  export AUDIO_TTS_ENGINE=openai
  export AUDIO_TTS_OPENAI_API_BASE_URL="http://127.0.0.1:$HM_VOICE_PORT/v1"
  export AUDIO_TTS_OPENAI_API_KEY=hearthmind
  export AUDIO_TTS_MODEL=piper
  export AUDIO_TTS_VOICE=auto
fi

exec nice -n 5 "$HM_HOME/bin/open-webui" serve --host 127.0.0.1 --port "$HM_WEBUI_PORT"
