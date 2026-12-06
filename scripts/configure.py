"""Bring a running Open WebUI in line with Hearthmind's configuration.

Run by the installer after the chat server is up. Uses only the standard library
so it works with the Python that ships inside the Open WebUI tool environment.
Idempotent: it only changes what differs from the desired state.
"""

import json
import os
import sys
import urllib.error
import urllib.request

WEBUI = f"http://127.0.0.1:{os.environ['HM_WEBUI_PORT']}"
OLLAMA = f"http://127.0.0.1:{os.environ['HM_OLLAMA_PORT']}"
TEXT_MODEL = os.environ["HM_TEXT_MODEL"]
IMAGE_MODEL = os.environ.get("HM_IMAGE_MODEL", "none")

# Never route localhost calls through a system or corporate proxy.
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
token = ""


def call(method: str, url: str, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    try:
        with opener.open(req, timeout=300) as r:
            raw = r.read()
            return json.loads(raw) if raw else None
    except urllib.error.HTTPError as e:
        raise SystemExit(f"{method} {url} -> HTTP {e.code}: {e.read()[:300]!r}")


def log(msg: str) -> None:
    print(f"    {msg}")


# With WEBUI_AUTH=False, signing in with empty credentials returns the single local admin.
token = call("POST", f"{WEBUI}/api/v1/auths/signin", {"email": "", "password": ""})["token"]

# 1. Point Open WebUI at Hearthmind's Ollama.
cfg = call("GET", f"{WEBUI}/ollama/config")
if cfg.get("OLLAMA_BASE_URLS") != [OLLAMA] or not cfg.get("ENABLE_OLLAMA_API"):
    cfg.update(ENABLE_OLLAMA_API=True, OLLAMA_BASE_URLS=[OLLAMA])
    cfg["OLLAMA_API_CONFIGS"] = {"0": (cfg.get("OLLAMA_API_CONFIGS") or {}).get("0", {})}
    call("POST", f"{WEBUI}/ollama/config/update", cfg)
    log(f"Ollama connection -> {OLLAMA}")

# Which installed models are image models (they can't chat).
tags = call("GET", f"{OLLAMA}/api/tags")["models"]
installed = [m["name"] for m in tags]
image_models = [m["name"] for m in tags if "image" in (m.get("capabilities") or [])]

# 2. Image generation through Ollama's OpenAI-compatible endpoint.
img = call("GET", f"{WEBUI}/api/v1/images/config")
if IMAGE_MODEL == "none":
    if img.get("ENABLE_IMAGE_GENERATION"):
        img["ENABLE_IMAGE_GENERATION"] = False
        call("POST", f"{WEBUI}/api/v1/images/config/update", img)
        log("Image generation disabled")
else:
    conns = img.get("IMAGE_CONNECTIONS") or []
    conn = next(
        (c for c in conns
         if c.get("type") == "openai"
         and any(h in (c.get("url") or "") for h in ("127.0.0.1", "localhost"))),
        None,
    )
    if conn is None:
        conn = {"name": "Hearthmind (Ollama)", "type": "openai", "config": {}}
        conns.append(conn)
    conn["url"] = f"{OLLAMA}/v1"
    conn["key"] = conn.get("key") or "ollama"
    c = conn.setdefault("config", {})
    c["enable"] = True
    c.setdefault("capabilities", {})["image_generation"] = True
    c["model_ids"] = list(dict.fromkeys([IMAGE_MODEL, *image_models, *(c.get("model_ids") or [])]))
    c["model_ids"] = [m for m in c["model_ids"] if m in installed or m == IMAGE_MODEL]
    c.setdefault("size", "1024x1024")
    img["IMAGE_CONNECTIONS"] = conns
    img["ENABLE_IMAGE_GENERATION"] = True
    current_default = img.get("IMAGE_GENERATION_DEFAULT_MODEL") or ""
    if current_default.split(":", 1)[-1] not in installed:
        img["IMAGE_GENERATION_DEFAULT_MODEL"] = ""  # resolved below once the connection has an id
    img = call("POST", f"{WEBUI}/api/v1/images/config/update", img) or call("GET", f"{WEBUI}/api/v1/images/config")
    if not img.get("IMAGE_GENERATION_DEFAULT_MODEL"):
        conn_id = next(x["id"] for x in img["IMAGE_CONNECTIONS"] if x.get("url") == f"{OLLAMA}/v1")
        img["IMAGE_GENERATION_DEFAULT_MODEL"] = f"{conn_id}:{IMAGE_MODEL}"
        call("POST", f"{WEBUI}/api/v1/images/config/update", img)
    log(f"Image generation -> {IMAGE_MODEL}")

# 3. Hide image models from the chat model menu (choosing one there only errors).
for name in image_models:
    try:
        call("POST", f"{WEBUI}/api/v1/models/create", {
            "id": name, "base_model_id": None, "name": name, "params": {}, "is_active": False,
            "meta": {"hidden": True, "description": "Image model: use the Image switch in the + menu."},
        })
        log(f"Hidden from chat menu: {name}")
    except SystemExit as e:
        if "HTTP 401" not in str(e):  # 401 = an entry for this model already exists
            raise

# 4. Default chat model, unless the user already picked one that is still installed.
mcfg = call("GET", f"{WEBUI}/api/v1/configs/models")
defaults = [d for d in (mcfg.get("DEFAULT_MODELS") or "").split(",") if d]
if not any(d in installed and d not in image_models for d in defaults):
    mcfg["DEFAULT_MODELS"] = TEXT_MODEL
    call("POST", f"{WEBUI}/api/v1/configs/models", mcfg)
    log(f"Default chat model -> {TEXT_MODEL}")

# 5. Voice: local Whisper for speech recognition, Hearthmind's Piper service for spoken replies.
VOICE = os.environ.get("HM_VOICE", "on")
STT_MODEL = os.environ.get("HM_STT_MODEL", "large-v3-turbo")
VOICE_URL = f"http://127.0.0.1:{os.environ.get('HM_VOICE_PORT', '11436')}/v1"
audio = call("GET", f"{WEBUI}/api/v1/audio/config")
tts, stt = dict(audio["tts"]), dict(audio["stt"])
stt.update(WHISPER_MODEL=STT_MODEL)
if VOICE == "on":
    stt.update(ENGINE="openai", OPENAI_API_BASE_URL=VOICE_URL, OPENAI_API_KEY="hearthmind", MODEL=STT_MODEL)
    tts.update(ENGINE="openai", OPENAI_API_BASE_URL=VOICE_URL, OPENAI_API_KEY="hearthmind", MODEL="piper")
    if tts.get("VOICE") not in ("auto", "en", "de", "fa"):
        tts["VOICE"] = "auto"
else:
    stt.update(ENGINE="")  # Open WebUI's built-in Whisper on the CPU
    if tts.get("OPENAI_API_BASE_URL") == VOICE_URL:
        tts.update(ENGINE="")  # the browser's built-in voices
if (tts, stt) != (audio["tts"], audio["stt"]):
    # Changing the Whisper model makes Open WebUI load it, which can take a moment.
    call("POST", f"{WEBUI}/api/v1/audio/config/update", {"tts": tts, "stt": stt})
    where = "voice service" if VOICE == "on" else "built-in"
    log(f"Voice: speech recognition {STT_MODEL} ({where}), spoken replies {'Piper' if VOICE == 'on' else 'browser'}")

log("Open WebUI configured")
sys.exit(0)
