"""
AI Chatbot demo: web front-end + gateway to a local LLM (Ollama).

Runs as the "web" container. In Kubernetes it sits in the same Pod as the
"model" container (Ollama with the LLM baked in) and talks to it on localhost.

Endpoints
  GET  /              chat UI
  GET  /api/whoami    which pod / model version served this request (no LLM call, instant)
  POST /api/chat      streams the model's answer as NDJSON
  GET  /healthz       200 only once the model is loaded (used as the readiness probe)

Python standard library only, so the image stays small and builds offline.
"""
import json
import os
import socket
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

OLLAMA_URL = os.environ.get("OLLAMA_URL", "http://localhost:11434").rstrip("/")
MODEL_NAME = os.environ.get("MODEL_NAME", "demo-model")          # name of the model inside the image
MODEL_LABEL = os.environ.get("MODEL_LABEL", "unknown model")      # what we show on screen
APP_VERSION = os.environ.get("APP_VERSION", "v1")
POD_NAME = os.environ.get("POD_NAME") or socket.gethostname()
NODE_NAME = os.environ.get("NODE_NAME", "")
PORT = int(os.environ.get("PORT", "8080"))
MAX_TOKENS = int(os.environ.get("MAX_TOKENS", "200"))
SYSTEM_PROMPT = os.environ.get(
    "SYSTEM_PROMPT",
    "You are a friendly assistant helping students in a Docker and Kubernetes class. "
    "Keep answers short: 2 to 4 sentences, plain language.",
)
HERE = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(HERE, "index.html"), "rb") as f:
    INDEX_HTML = f.read()

model_ready = threading.Event()


def log(msg):
    print(f"[{time.strftime('%H:%M:%S')}] [{POD_NAME}] {msg}", flush=True)


def warm_up():
    """Load the model into memory before we report ready, so the first chat isn't slow."""
    body = json.dumps({"model": MODEL_NAME, "prompt": "", "keep_alive": -1}).encode()
    attempt = 0
    while not model_ready.is_set():
        attempt += 1
        try:
            req = urllib.request.Request(
                f"{OLLAMA_URL}/api/generate", data=body, headers={"Content-Type": "application/json"}
            )
            with urllib.request.urlopen(req, timeout=600) as r:
                r.read()
            model_ready.set()
            log(f"model '{MODEL_NAME}' ({MODEL_LABEL}) loaded, pod is READY")
        except Exception as e:  # Ollama still starting, or model loading
            if attempt == 1 or attempt % 10 == 0:
                log(f"waiting for model server ({e.__class__.__name__}) ...")
            time.sleep(2)


def identity():
    return {
        "pod": POD_NAME,
        "node": NODE_NAME,
        "model": MODEL_LABEL,
        "version": APP_VERSION,
        "ready": model_ready.is_set(),
    }


class Handler(BaseHTTPRequestHandler):
    # HTTP/1.0 + Connection: close => every browser request opens a new connection,
    # so the Kubernetes Service can spread requests across pods (easy to see in class).
    protocol_version = "HTTP/1.0"
    server_version = "ai-chatbot-demo"

    def log_message(self, fmt, *args):
        if self.path.startswith("/api/chat"):
            log(f"{self.command} {self.path} -> {args[1] if len(args) > 1 else ''}")

    def _headers(self, status, ctype, extra=None):
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        self.send_header("X-Served-By", POD_NAME)
        self.send_header("X-App-Version", APP_VERSION)
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()

    def _json(self, status, obj):
        data = json.dumps(obj).encode()
        self._headers(status, "application/json", {"Content-Length": str(len(data))})
        self.wfile.write(data)

    def do_GET(self):
        path = self.path.split("?")[0]
        if path in ("/", "/index.html"):
            self._headers(200, "text/html; charset=utf-8", {"Content-Length": str(len(INDEX_HTML))})
            self.wfile.write(INDEX_HTML)
        elif path == "/api/whoami":
            self._json(200, identity())
        elif path == "/healthz":
            self._json(200 if model_ready.is_set() else 503, identity())
        else:
            self._json(404, {"error": "not found"})

    def do_POST(self):
        if self.path.split("?")[0] != "/api/chat":
            return self._json(404, {"error": "not found"})
        try:
            length = int(self.headers.get("Content-Length", "0"))
            payload = json.loads(self.rfile.read(length) or b"{}")
            history = [
                {"role": m["role"], "content": str(m["content"])[:2000]}
                for m in payload.get("messages", [])
                if m.get("role") in ("user", "assistant")
            ][-6:]
        except Exception:
            return self._json(400, {"error": "bad request"})
        if not history:
            return self._json(400, {"error": "no message"})

        body = json.dumps(
            {
                "model": MODEL_NAME,
                "messages": [{"role": "system", "content": SYSTEM_PROMPT}] + history,
                "stream": True,
                "keep_alive": -1,
                "options": {"num_predict": MAX_TOKENS},
            }
        ).encode()
        req = urllib.request.Request(
            f"{OLLAMA_URL}/api/chat", data=body, headers={"Content-Type": "application/json"}
        )
        started = time.time()
        try:
            upstream = urllib.request.urlopen(req, timeout=300)
        except Exception as e:
            log(f"model server error: {e}")
            return self._json(503, {"error": f"model server unavailable: {e}", **identity()})

        # Stream: first line = who is answering, then tokens, then a summary line.
        self._headers(200, "application/x-ndjson")
        tokens = 0
        try:
            self.wfile.write((json.dumps({"meta": identity()}) + "\n").encode())
            self.wfile.flush()
            with upstream:
                for raw in upstream:
                    if not raw.strip():
                        continue
                    chunk = json.loads(raw)
                    if chunk.get("error"):
                        self.wfile.write((json.dumps({"error": chunk["error"]}) + "\n").encode())
                        break
                    text = chunk.get("message", {}).get("content", "")
                    if text:
                        tokens += 1
                        self.wfile.write((json.dumps({"t": text}) + "\n").encode())
                        self.wfile.flush()
                    if chunk.get("done"):
                        break
            secs = time.time() - started
            self.wfile.write(
                (json.dumps({"done": True, "tokens": tokens, "seconds": round(secs, 1)}) + "\n").encode()
            )
            log(f"answered {tokens} tokens in {secs:.1f}s")
        except (BrokenPipeError, ConnectionResetError):
            log("browser disconnected mid-answer")


if __name__ == "__main__":
    threading.Thread(target=warm_up, daemon=True).start()
    log(f"starting on :{PORT}  model={MODEL_LABEL}  version={APP_VERSION}  ollama={OLLAMA_URL}")
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
