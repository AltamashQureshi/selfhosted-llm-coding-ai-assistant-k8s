#!/usr/bin/env python3
"""Kimi control helper.

  ctl.py sync    write /root/.kimi-code/config.toml from Ollama's installed models
  ctl.py serve   HTTP API on :8081  (GET /state, POST /model {"model": "name"})
"""
import json, os, re, sys, tempfile, urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

OLLAMA_URL    = os.environ.get("OLLAMA_URL", "http://ollama:11434").rstrip("/")
DEFAULT_MODEL = os.environ.get("DEFAULT_MODEL", "qwen2.5:1.5b")
CONFIG_PATH   = os.environ.get("KIMI_CONFIG", "/root/.kimi-code/config.toml")
STATE_FILE    = os.environ.get("STATE_FILE", "/workspace/.kimi-model")
CTX           = int(os.environ.get("MAX_CONTEXT_SIZE", "65536"))
NAME_RE       = re.compile(r"^[A-Za-z0-9._:/@-]+$")


def installed():
    """Model names installed in Ollama, or None if Ollama is unreachable."""
    try:
        with urllib.request.urlopen(OLLAMA_URL + "/api/tags", timeout=5) as r:
            return [m["name"] for m in json.load(r).get("models", [])]
    except Exception:
        return None


def selected():
    try:
        with open(STATE_FILE) as f:
            v = f.read().strip()
            if v:
                return v
    except OSError:
        pass
    return DEFAULT_MODEL


def save_selected(name):
    os.makedirs(os.path.dirname(STATE_FILE), exist_ok=True)
    with open(STATE_FILE, "w") as f:
        f.write(name + "\n")


def q(s):
    return json.dumps(s)  # valid TOML basic string


def sync():
    names = installed()
    sel = selected()
    models = list(names or [])
    if models and sel not in models:
        sel = models[0]          # selected model was deleted -> fall back
    if sel not in models:
        models.append(sel)       # Ollama down / nothing pulled yet

    out = [f"default_model = {q(sel)}", "",
           "[providers.ollama]", 'type = "openai"',
           f"base_url = {q(OLLAMA_URL + '/v1')}", 'api_key = "ollama"', ""]
    for m in models:
        out += [f"[models.{q(m)}]", 'provider = "ollama"', f"model = {q(m)}",
                f"max_context_size = {CTX}", 'capabilities = ["tool_use"]',
                f"display_name = {q(m + ' (Ollama)')}", ""]

    os.makedirs(os.path.dirname(CONFIG_PATH), exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(CONFIG_PATH))
    with os.fdopen(fd, "w") as f:
        f.write("\n".join(out))
    os.replace(tmp, CONFIG_PATH)
    return {"selected": sel, "installed": names or [], "ollama_reachable": names is not None}


class H(BaseHTTPRequestHandler):
    def _send(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path in ("/state", "/healthz"):
            self._send(200, sync())
        else:
            self._send(404, {"error": "not found"})

    def do_POST(self):
        if self.path != "/model":
            return self._send(404, {"error": "not found"})
        try:
            n = int(self.headers.get("Content-Length", 0))
            name = json.loads(self.rfile.read(n) or b"{}").get("model", "")
        except Exception:
            return self._send(400, {"error": "bad json"})
        if not NAME_RE.match(name or ""):
            return self._send(400, {"error": "invalid model name"})
        names = installed()
        if names is None:
            return self._send(503, {"error": "ollama unreachable"})
        if name not in names:
            return self._send(400, {"error": f"model '{name}' is not installed - pull it first"})
        save_selected(name)
        self._send(200, sync())

    def log_message(self, *a):
        pass


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "sync"
    if cmd == "sync":
        print(json.dumps(sync()))
    elif cmd == "serve":
        ThreadingHTTPServer(("0.0.0.0", 8081), H).serve_forever()
    else:
        sys.exit(__doc__)
