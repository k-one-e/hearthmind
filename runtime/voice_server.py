"""Hearthmind voice service: OpenAI-compatible speech endpoints for Open WebUI.

Endpoints (127.0.0.1 only):
  POST /v1/audio/speech          {"input": "...", "voice": "auto"|"en"|"de"|"fa"|<voice id>} -> audio/mpeg (Piper)
  POST /v1/audio/transcriptions  multipart file (+ optional language) -> {"text": "..."} (Whisper)
  GET  /v1/audio/voices   GET /v1/audio/models   GET /v1/models   GET /health

With voice "auto" (the default) each request is spoken in the language it's written in:
Persian script -> Persian voice, German -> German voice, everything else -> English.
Open WebUI sends one sentence at a time, so mixed-language replies switch voices naturally.

Speech recognition runs faster-whisper on the Apple GPU (Metal), falling back to the CPU.
The model loads on first use and is unloaded after HM_STT_IDLE_SECONDS without requests.
"""

import io
import json
import os
import re
import sys
import threading
import time
from email.parser import BytesParser
from email.policy import HTTP
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import lameenc
from piper_tts import PiperVoice
from piper_tts.config import SynthesisConfig

VOICES_DIR = Path(os.environ["HM_VOICES_DIR"])
PORT = int(os.environ.get("HM_VOICE_PORT", "11436"))
WHISPER_DIR = os.environ.get("HM_WHISPER_DIR", "")
STT_MODEL = os.environ.get("HM_STT_MODEL", "large-v3-turbo")
STT_IDLE_SECONDS = int(os.environ.get("HM_STT_IDLE_SECONDS", "1800"))

# language -> Piper voice id (files: <id>.onnx + <id>.onnx.json in VOICES_DIR)
LANG_VOICES = {
    "en": "en_US-lessac-medium",
    "de": "de_DE-thorsten-medium",
    "fa": "fa_IR-gyro-medium",
}
LANG_NAMES = {"en": "English", "de": "German", "fa": "Persian"}

DE_WORDS = set(
    "der die das und ist nicht ich du er sie es wir ihr ein eine einen dem den des zu mit auf für "
    "von im in ist sind war habe hat haben wird werden auch noch nur schon wie was wenn aber oder "
    "dass sich mir mich dir dich kann können gibt hier bitte danke ja nein sehr gut heute".split()
)
EN_WORDS = set(
    "the and is are was were be to of in it you he she we they a an that this for with on as at "
    "not have has had do does did will would can could what when if but or so my your there here "
    "please thanks yes no very good today".split()
)

voices: dict[str, PiperVoice] = {}
locks: dict[str, threading.Lock] = {}


def detect_language(text: str) -> str:
    letters = [c for c in text if c.isalpha()]
    if letters:
        arabic_script = sum(1 for c in letters if "\u0600" <= c <= "\u06ff" or "\ufb50" <= c <= "\ufeff")
        if arabic_script / len(letters) > 0.3:
            return "fa"
    words = re.findall(r"[a-zäöüß]+", text.lower())
    de = sum(w in DE_WORDS for w in words) + sum(1 for w in words if re.search(r"[äöüß]", w))
    en = sum(w in EN_WORDS for w in words)
    return "de" if de > en else "en"


MARKDOWN = [
    (re.compile(r"```.*?```", re.S), " "),          # code blocks aren't worth reading aloud
    (re.compile(r"!\[[^\]]*\]\([^)]*\)"), " "),      # images
    (re.compile(r"\[([^\]]+)\]\([^)]*\)"), r"\1"),   # links -> their text
    (re.compile(r"[*_`#>|~]+"), " "),
    (re.compile(r"\s+"), " "),
]


def clean(text: str) -> str:
    for pattern, repl in MARKDOWN:
        text = pattern.sub(repl, text)
    return text.strip()


def pick_voice(requested: str, text: str) -> str:
    requested = (requested or "auto").strip()
    if requested in voices:
        return requested
    vid = LANG_VOICES.get(requested) or LANG_VOICES[detect_language(text)]
    return vid if vid in voices else next(iter(voices))


def synthesize_mp3(text: str, voice_id: str, speed: float) -> bytes:
    voice = voices[voice_id]
    cfg = SynthesisConfig(length_scale=1.0 / max(0.5, min(2.0, speed)))
    with locks[voice_id]:
        chunks = list(voice.synthesize(text, syn_config=cfg))
    pcm = b"".join(c.audio_int16_bytes for c in chunks)
    rate = chunks[0].sample_rate if chunks else voice.config.sample_rate
    enc = lameenc.Encoder()
    enc.set_bit_rate(64)
    enc.set_in_sample_rate(rate)
    enc.set_channels(1)
    enc.set_quality(2)
    return enc.encode(pcm) + enc.flush()


class Whisper:
    """faster-whisper model that loads on demand and unloads when idle."""

    def __init__(self):
        self.model = None
        self.device = None
        self.last_used = 0.0
        self.lock = threading.Lock()
        threading.Thread(target=self._reaper, daemon=True).start()

    def _load(self):
        from faster_whisper import WhisperModel  # imported lazily: only needed for speech recognition

        kwargs = dict(download_root=WHISPER_DIR or None, local_files_only=bool(WHISPER_DIR))
        try:
            self.model = WhisperModel(STT_MODEL, device="mps", compute_type="float16", **kwargs)
            self.device = "Apple GPU"
        except Exception as e:  # Metal backend unavailable -> CPU
            print(f"Whisper on Apple GPU failed ({e}); using CPU", file=sys.stderr, flush=True)
            self.model = WhisperModel(STT_MODEL, device="cpu", compute_type="int8",
                                      cpu_threads=max(4, (os.cpu_count() or 8) // 2), **kwargs)
            self.device = "CPU"
        print(f"Whisper {STT_MODEL} loaded on {self.device}", flush=True)
        # Warm-up: the first transcription compiles GPU kernels and takes much longer than later ones.
        import numpy as np

        list(self.model.transcribe(np.zeros(16000, dtype=np.float32), language="en")[0])
        print("Whisper warmed up", flush=True)

    def preload(self):
        with self.lock:
            if self.model is None:
                self._load()
            self.last_used = time.time()

    def transcribe(self, audio: bytes, language: str | None) -> str:
        with self.lock:
            if self.model is None:
                self._load()
            self.last_used = time.time()
            segments, _ = self.model.transcribe(io.BytesIO(audio), language=language or None, beam_size=5)
            text = " ".join(s.text.strip() for s in segments).strip()
            self.last_used = time.time()
            return text

    def _reaper(self):
        while True:
            time.sleep(30)
            with self.lock:
                if self.model is not None and time.time() - self.last_used > STT_IDLE_SECONDS:
                    self.model = None
                    print("Whisper unloaded after idle time", flush=True)


whisper = Whisper()


def parse_multipart(content_type: str, body: bytes) -> dict:
    """Minimal multipart/form-data parser -> {name: bytes}."""
    msg = BytesParser(policy=HTTP).parsebytes(b"Content-Type: " + content_type.encode() + b"\r\n\r\n" + body)
    fields = {}
    for part in msg.iter_parts():
        name = part.get_param("name", header="content-disposition")
        if name:
            fields[name] = part.get_payload(decode=True) or b""
    return fields


class Handler(BaseHTTPRequestHandler):
    server_version = "HearthmindVoice/1.0"

    def log_message(self, fmt, *args):  # quieter than the default per-request stderr log
        if os.environ.get("HM_VOICE_DEBUG"):
            super().log_message(fmt, *args)

    def send_json(self, obj, status=200):
        body = json.dumps(obj).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = self.path.split("?")[0].rstrip("/")
        if path in ("/health", ""):
            return self.send_json({"status": "ok", "voices": sorted(voices)})
        if path == "/v1/audio/voices":
            items = [{"id": "auto", "name": "Automatic (English / German / Persian)"}]
            items += [{"id": lang, "name": f"{LANG_NAMES[lang]} ({LANG_VOICES[lang]})"} for lang in LANG_VOICES]
            return self.send_json({"voices": items})
        if path == "/v1/audio/models":
            return self.send_json({"models": [{"id": "piper"}]})
        if path == "/v1/models":
            return self.send_json({"object": "list", "data": [{"id": "piper", "object": "model"}]})
        self.send_json({"error": "not found"}, 404)

    def do_POST(self):
        path = self.path.split("?")[0].rstrip("/")
        if path == "/v1/audio/transcriptions":
            return self.handle_transcription()
        if path != "/v1/audio/speech":
            return self.send_json({"error": "not found"}, 404)
        try:
            req = json.loads(self.read_body() or b"{}")
            text = clean(str(req.get("input") or ""))
            if not text:
                return self.send_json({"error": "empty input"}, 400)
            voice_id = pick_voice(str(req.get("voice") or "auto"), text)
            audio = synthesize_mp3(text, voice_id, float(req.get("speed") or 1.0))
        except Exception as e:  # report instead of dropping the connection
            return self.send_json({"error": str(e)}, 500)
        self.send_response(200)
        self.send_header("Content-Type", "audio/mpeg")
        self.send_header("Content-Length", str(len(audio)))
        self.send_header("X-Hearthmind-Voice", voice_id)
        self.end_headers()
        self.wfile.write(audio)

    def read_body(self) -> bytes:
        # Open WebUI streams uploads with chunked transfer encoding (no Content-Length).
        if "chunked" in (self.headers.get("Transfer-Encoding") or "").lower():
            data = bytearray()
            while True:
                size = int(self.rfile.readline().split(b";")[0].strip() or b"0", 16)
                if size == 0:
                    self.rfile.readline()  # trailing CRLF after the last chunk
                    return bytes(data)
                data += self.rfile.read(size)
                self.rfile.readline()  # CRLF after each chunk
        return self.rfile.read(int(self.headers.get("Content-Length") or 0))

    def handle_transcription(self):
        try:
            fields = parse_multipart(self.headers.get("Content-Type", ""), self.read_body())
            audio = fields.get("file")
            if not audio:
                return self.send_json({"error": "no audio file"}, 400)
            language = (fields.get("language") or b"").decode().strip() or None
            text = whisper.transcribe(audio, language)
        except Exception as e:
            return self.send_json({"error": str(e)}, 500)
        self.send_json({"text": text})


def main():
    for lang, vid in LANG_VOICES.items():
        model = VOICES_DIR / f"{vid}.onnx"
        if not model.is_file():
            print(f"missing voice {model}", file=sys.stderr)
            continue
        voices[vid] = PiperVoice.load(model)
        locks[vid] = threading.Lock()
    if not voices:
        sys.exit("no voices installed")
    print(f"Hearthmind voice service on 127.0.0.1:{PORT} with {', '.join(sorted(voices))}", flush=True)
    if WHISPER_DIR:
        threading.Thread(target=whisper.preload, daemon=True).start()
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()


if __name__ == "__main__":
    main()
