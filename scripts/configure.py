"""Bring a running Open WebUI in line with Hearthmind's configuration.

  configure.py          full run (installer): connections, models, image generation, voice
  configure.py --sync   model run (every 30 s from a launch agent): reacts when models are
                        added or removed in the app, e.g. hides new image models from the
                        chat menu and replaces deleted default models. Does nothing unless
                        the installed models changed since the last run.

Uses only the standard library so it runs with the Python inside the Open WebUI tool
environment. Idempotent: it only changes what differs from the desired state.
"""

import json
import os
import sys
import urllib.error
import urllib.request
from pathlib import Path

SYNC = "--sync" in sys.argv
WEBUI = f"http://127.0.0.1:{os.environ['HM_WEBUI_PORT']}"
OLLAMA = f"http://127.0.0.1:{os.environ['HM_OLLAMA_PORT']}"
STATE = Path(os.environ.get("HM_HOME", ".")) / "data" / ".hearthmind-models"

# Never route localhost calls through a system or corporate proxy.
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
token = ""


def full_name(model: str) -> str:
    """Ollama reports 'x/flux2-klein' as 'x/flux2-klein:latest'; compare in that form."""
    return model if ":" in model.rsplit("/", 1)[-1] else f"{model}:latest"


TEXT_MODEL = full_name(os.environ["HM_TEXT_MODEL"])
IMAGE_MODEL = os.environ.get("HM_IMAGE_MODEL", "none")
IMAGE_MODEL = IMAGE_MODEL if IMAGE_MODEL == "none" else full_name(IMAGE_MODEL)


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
    print(f"    {msg}", flush=True)


def remember(key: str, value: str) -> None:
    """Record a model choice in config.env so a later installer run doesn't undo it."""
    path = STATE.parent.parent / "config.env"
    if not path.is_file():
        return
    lines = path.read_text().splitlines()
    new = f'{key}="{value.removesuffix(":latest")}"'
    lines = [new if line.startswith(f"{key}=") else line for line in lines]
    path.write_text("\n".join(lines) + "\n")


def installed_models():
    tags = call("GET", f"{OLLAMA}/api/tags")["models"]
    images = sorted(m["name"] for m in tags if "image" in (m.get("capabilities") or []))
    chats = sorted(m["name"] for m in tags if m["name"] not in images)
    return chats, images


def sync_image_generation(images):
    img = call("GET", f"{WEBUI}/api/v1/images/config")
    if IMAGE_MODEL == "none" or not images:
        if img.get("ENABLE_IMAGE_GENERATION"):
            img["ENABLE_IMAGE_GENERATION"] = False
            call("POST", f"{WEBUI}/api/v1/images/config/update", img)
            log("Image generation off (no image model installed)" if images == [] else "Image generation off")
        return
    conns = img.get("IMAGE_CONNECTIONS") or []
    conn = next(
        (c for c in conns
         if c.get("type") == "openai" and any(h in (c.get("url") or "") for h in ("127.0.0.1", "localhost"))),
        None,
    )
    if conn is None:
        conn = {"name": "Hearthmind (Ollama)", "type": "openai", "config": {}}
        conns.append(conn)
    before = json.dumps(img, sort_keys=True)
    conn["url"] = f"{OLLAMA}/v1"
    conn["key"] = conn.get("key") or "ollama"
    c = conn.setdefault("config", {})
    c["enable"] = True
    c.setdefault("capabilities", {})["image_generation"] = True
    c["model_ids"] = list(images)
    c.setdefault("size", "1024x1024")
    img["IMAGE_CONNECTIONS"] = conns
    img["ENABLE_IMAGE_GENERATION"] = True

    # Keep the user's choice if it's still installed; otherwise prefer the configured model.
    current = (img.get("IMAGE_GENERATION_DEFAULT_MODEL") or "").split(":", 1)[-1]
    current = full_name(current) if current else ""
    wanted = current if (current in images and (SYNC or current == IMAGE_MODEL)) else (
        IMAGE_MODEL if IMAGE_MODEL in images else images[0])
    if json.dumps(img, sort_keys=True) == before and current == wanted:
        return
    img = call("POST", f"{WEBUI}/api/v1/images/config/update", img) or call("GET", f"{WEBUI}/api/v1/images/config")
    conn_id = next(x["id"] for x in img["IMAGE_CONNECTIONS"] if x.get("url") == f"{OLLAMA}/v1")
    img["IMAGE_GENERATION_DEFAULT_MODEL"] = f"{conn_id}:{wanted}"
    call("POST", f"{WEBUI}/api/v1/images/config/update", img)
    remember("HM_IMAGE_MODEL", wanted)
    log(f"Image generation -> {wanted}")


def hide_image_models(images):
    """Choosing an image model in the chat menu only produces an error, so hide them there."""
    for name in images:
        try:
            call("POST", f"{WEBUI}/api/v1/models/create", {
                "id": name, "base_model_id": None, "name": name, "params": {}, "is_active": False,
                "meta": {"hidden": True, "description": "Image model: use the Image switch in the + menu."},
            })
            log(f"Hidden from chat menu: {name}")
        except SystemExit as e:
            if "HTTP 401" not in str(e):  # 401 = an entry for this model already exists
                raise


def sync_default_chat_model(chats):
    mcfg = call("GET", f"{WEBUI}/api/v1/configs/models")
    defaults = [d for d in (mcfg.get("DEFAULT_MODELS") or "").split(",") if d]
    if any(full_name(d) in chats for d in defaults) or not chats:
        return
    mcfg["DEFAULT_MODELS"] = TEXT_MODEL if TEXT_MODEL in chats else chats[0]
    call("POST", f"{WEBUI}/api/v1/configs/models", mcfg)
    remember("HM_TEXT_MODEL", mcfg["DEFAULT_MODELS"])
    log(f"Default chat model -> {mcfg['DEFAULT_MODELS']}")


def configure_ollama_connection():
    cfg = call("GET", f"{WEBUI}/ollama/config")
    if cfg.get("OLLAMA_BASE_URLS") != [OLLAMA] or not cfg.get("ENABLE_OLLAMA_API"):
        cfg.update(ENABLE_OLLAMA_API=True, OLLAMA_BASE_URLS=[OLLAMA])
        cfg["OLLAMA_API_CONFIGS"] = {"0": (cfg.get("OLLAMA_API_CONFIGS") or {}).get("0", {})}
        call("POST", f"{WEBUI}/ollama/config/update", cfg)
        log(f"Ollama connection -> {OLLAMA}")


def configure_voice():
    """Speech recognition and spoken replies via Hearthmind's voice service (or built-ins)."""
    voice = os.environ.get("HM_VOICE", "on")
    stt_model = os.environ.get("HM_STT_MODEL", "large-v3-turbo")
    voice_url = f"http://127.0.0.1:{os.environ.get('HM_VOICE_PORT', '11436')}/v1"
    audio = call("GET", f"{WEBUI}/api/v1/audio/config")
    tts, stt = dict(audio["tts"]), dict(audio["stt"])
    stt.update(WHISPER_MODEL=stt_model)
    if voice == "on":
        stt.update(ENGINE="openai", OPENAI_API_BASE_URL=voice_url, OPENAI_API_KEY="hearthmind", MODEL=stt_model)
        tts.update(ENGINE="openai", OPENAI_API_BASE_URL=voice_url, OPENAI_API_KEY="hearthmind", MODEL="piper")
        if tts.get("VOICE") not in ("auto", "en", "de", "fa"):
            tts["VOICE"] = "auto"
    else:
        stt.update(ENGINE="")  # Open WebUI's built-in Whisper on the CPU
        if tts.get("OPENAI_API_BASE_URL") == voice_url:
            tts.update(ENGINE="")  # the browser's built-in voices
    if (tts, stt) != (audio["tts"], audio["stt"]):
        # Changing the Whisper model makes Open WebUI load it, which can take a moment.
        call("POST", f"{WEBUI}/api/v1/audio/config/update", {"tts": tts, "stt": stt})
        where = "voice service" if voice == "on" else "built-in"
        log(f"Voice: speech recognition {stt_model} ({where}), spoken replies {'Piper' if voice == 'on' else 'browser'}")


def configure_web_search():
    """Web search for the model's search_web / fetch_url tools (Tavily with a key, else DuckDuckGo)."""
    engine = os.environ.get("HM_SEARCH_ENGINE", "duckduckgo")
    on_by_default = os.environ.get("HM_SEARCH_DEFAULT", "on") == "on" and engine != "off"
    web = {"ENABLE_WEB_SEARCH": engine != "off"}
    if engine != "off":
        web.update(WEB_SEARCH_ENGINE=engine, WEB_SEARCH_RESULT_COUNT=5, WEB_SEARCH_TRUST_ENV=True)
        if engine == "tavily":
            web["TAVILY_API_KEY"] = Path(os.environ["HM_TAVILY_KEY_FILE"]).read_text().strip()
    call("POST", f"{WEBUI}/api/v1/retrieval/config/update", {"web": web})

    # Switch web search on in new chats for every model (users can still turn it off per chat).
    mcfg = call("GET", f"{WEBUI}/api/v1/configs/models")
    meta = dict(mcfg.get("DEFAULT_MODEL_METADATA") or {})
    features = [f for f in (meta.get("defaultFeatureIds") or []) if f != "web_search"]
    if on_by_default:
        features.append("web_search")
    if features != (meta.get("defaultFeatureIds") or []):
        meta["defaultFeatureIds"] = features
        mcfg["DEFAULT_MODEL_METADATA"] = meta
        call("POST", f"{WEBUI}/api/v1/configs/models", mcfg)
    log(f"Web search: {engine}" + (", on in new chats" if on_by_default else ""))


def configure_coding_agent():
    """Register (or remove) the sandboxed Open Terminal as a machine the model can work on."""
    coding = os.environ.get("HM_CODING", "on") == "on"
    url = f"http://127.0.0.1:{os.environ.get('HM_TERMINAL_PORT', '11437')}"
    workspace = os.environ.get("HM_WORKSPACE", "~/Hearthmind").replace(os.path.expanduser("~"), "~")
    conns = (call("GET", f"{WEBUI}/api/v1/configs/machines") or {}).get("MACHINE_CONNECTIONS") or []
    others = [c for c in conns if c.get("id") != "hearthmind"]
    wanted = others
    if coding:
        key = (STATE.parent / ".terminal_api_key").read_text().strip()
        wanted = others + [{
            "id": "hearthmind", "name": f"Hearthmind ({workspace})", "enabled": True,
            "url": url, "path": "/openapi.json", "key": key, "auth_type": "bearer", "config": {},
        }]
    if json.dumps(wanted, sort_keys=True) != json.dumps(conns, sort_keys=True):
        call("POST", f"{WEBUI}/api/v1/configs/machines", {"MACHINE_CONNECTIONS": wanted})
    log(f"Coding agent: {'works in ' + workspace if coding else 'off'}")


def configure_tool_approvals():
    """Ask before risky tool calls: in 'auto' mode the model flags calls that change things."""
    mode = os.environ.get("HM_APPROVALS", "auto")
    cfg = call("GET", f"{WEBUI}/api/v1/chats/config")
    want = dict(cfg)
    want.update(
        ENABLE_TOOL_PERMISSIONS=mode == "auto",
        ENABLE_TOOL_PERMISSIONS_AUTO=mode == "auto",
        TOOL_PERMISSIONS_AUTO_ENGINE="",   # the chat model labels its own calls; no external reviewer
        ENABLE_TOOL_CALL_LABELS=True,      # readable descriptions of what each tool call does
    )
    if want != cfg:
        call("POST", f"{WEBUI}/api/v1/chats/config", want)
    log(f"Tool approvals: {'ask before risky actions' if mode == 'auto' else 'off'}")


COMPACTION_PROMPT = """### Task:
Summarize the conversation history that will be compacted out of the active chat context.

### Instructions:
- Preserve key decisions, user preferences, and constraints.
- Preserve the current task state, unresolved questions, and next steps.
- Be factual and specific. Do not invent details.
- Keep two lists strictly apart:
  1. "Done (verified by tool results)": only actions whose tool result in the messages shows success,
     with full file paths and commands. If no tool result confirms it, it does not belong here.
  2. "Only discussed or claimed, not verified": plans, code shown in chat, and anything the assistant
     said it did without a matching successful tool call.
- Note that the assistant can only change files by calling tools, and must verify the current state
  on disk (list_files / read_file) instead of trusting this summary.
- Keep the summary concise, but complete enough for the assistant to continue without the removed messages.

### Previous Summary:
{{PREVIOUS_SUMMARY}}

### Messages Being Compacted:
{{COMPACTED_MESSAGES}}

### Recent Messages Kept In Context:
{{RECENT_MESSAGES}}"""


def configure_context():
    """Keep long chats within the model's context window (see HM_CONTEXT_LENGTH)."""
    ctx = int(os.environ.get("HM_CONTEXT_LENGTH") or 32768)
    # Compacting replaces real tool calls with a summary, which can lead models to "remember" work
    # they never did, so compact late (75 %) and keep half of the conversation verbatim.
    threshold = int(ctx * 0.75)
    cfg = call("GET", f"{WEBUI}/api/v1/chats/config")
    want = dict(cfg)
    want.update(
        ENABLE_CONTEXT_COMPACTION=True,
        CONTEXT_COMPACTION_TOKEN_THRESHOLD=threshold,
        CONTEXT_COMPACTION_TOKEN_CAP=threshold,
        CONTEXT_COMPACTION_RETENTION_PERCENTAGE=50,
        CONTEXT_COMPACTION_PROMPT_TEMPLATE=COMPACTION_PROMPT,
    )
    if want != cfg:
        call("POST", f"{WEBUI}/api/v1/chats/config", want)

    # One huge tool result (a big file, a long log, a web page) is cut, with a note for the model;
    # web pages etc. are saved in full on the machine so the agent can read more if needed.
    max_chars = 12000 if ctx >= 32768 else 6000  # roughly 3,000 / 1,500 tokens
    admin = call("GET", f"{WEBUI}/api/v1/auths/admin/config")
    if admin.get("TOOL_OUTPUT_MAX_CHARS") != max_chars:
        admin["TOOL_OUTPUT_MAX_CHARS"] = max_chars
        call("POST", f"{WEBUI}/api/v1/auths/admin/config", admin)
    log(f"Context: {ctx} tokens, long chats summarized from {threshold}, tool results up to {max_chars} characters")


def main():
    global token
    try:
        chats, images = installed_models()
    except (OSError, SystemExit):
        if SYNC:
            return  # Ollama not up (yet); the next run will catch up
        raise
    signature = json.dumps([chats, images])
    if SYNC and STATE.is_file() and STATE.read_text() == signature:
        return
    try:
        # With WEBUI_AUTH=False, signing in with empty credentials returns the single local admin.
        token = call("POST", f"{WEBUI}/api/v1/auths/signin", {"email": "", "password": ""})["token"]
    except (OSError, SystemExit):
        if SYNC:
            return  # chat server not up (yet)
        raise

    if not SYNC:
        configure_ollama_connection()
    sync_image_generation(images)
    hide_image_models(images)
    sync_default_chat_model(chats)
    if not SYNC:
        configure_voice()
        configure_web_search()
        configure_coding_agent()
        configure_tool_approvals()
        configure_context()
        log("Open WebUI configured")
    STATE.parent.mkdir(parents=True, exist_ok=True)
    STATE.write_text(signature)


if __name__ == "__main__":
    main()
