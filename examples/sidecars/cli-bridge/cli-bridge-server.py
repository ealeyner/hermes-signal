#!/usr/bin/env python3
"""Generic hardened CLI-over-HTTP bridge for hermes-signal sidecar containers.

Runs inside an isolated sidecar container on hs-net (unreachable from the
internet, never shares credentials with hs-hermes). Executes ONE pinned binary
(CLI_BIN) with shell=False and optional subcommand allow/deny policies so a
prompt-injected agent can invoke the CLI normally via hs-cli-shim without ever
being able to read tokens or invoke credential-export subcommands.

Environment variables:
  CLI_BIN               Absolute path to the wrapped CLI binary (required)
  CLI_PORT              HTTP listen port (default: 8080)
  CLI_DENY_SUBCOMMANDS  Comma-separated first-arg subcommands to block (e.g. "auth,logout")
  CLI_ALLOW_SUBCOMMANDS Optional comma-separated allowlist of first-arg subcommands
  CLI_TIMEOUT_SECS      Max seconds per invocation (default: 120)
  CLI_MAX_OUTPUT_BYTES  Max bytes captured for stdout/stderr each (default: 4194304)
"""
import base64
import json
import os
import subprocess
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CLI_BIN = os.environ.get("CLI_BIN", "").strip()
PORT = int(os.environ.get("CLI_PORT", "8080"))
TIMEOUT = max(1, int(os.environ.get("CLI_TIMEOUT_SECS", "120")))
MAX_OUT = max(4096, int(os.environ.get("CLI_MAX_OUTPUT_BYTES", str(4 * 1024 * 1024))))
DENY = {s.strip().lower() for s in os.environ.get("CLI_DENY_SUBCOMMANDS", "").split(",") if s.strip()}
ALLOW = {s.strip().lower() for s in os.environ.get("CLI_ALLOW_SUBCOMMANDS", "").split(",") if s.strip()}


def _leading_positionals(argv: list[str], limit: int = 2) -> list[str]:
    """Return the first `limit` non-flag tokens (handles both `--flag sub` and `--flag val sub`)."""
    out: list[str] = []
    for tok in argv:
        if tok == "--" or tok.startswith("-"):
            continue
        out.append(tok.lower())
        if len(out) >= limit:
            break
    return out


def _check_policy(argv: list[str]) -> str | None:
    pos = _leading_positionals(argv, limit=2)
    sub = pos[0] if pos else ""
    for blocked in DENY:
        if blocked in pos:
            return f"subcommand '{blocked}' is disabled over the agent bridge (run it from the sandbox admin shell via `hermes-signal sidecar exec`)"
    if ALLOW and sub and sub not in ALLOW:
        return f"subcommand '{sub}' is not in CLI_ALLOW_SUBCOMMANDS"
    return None


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt: str, *args) -> None:
        # Log method/status only — never log argv/arguments that may hold user data.
        sys.stderr.write(f"cli-bridge: {self.command} {self.path} -> {args[1] if len(args) > 1 else ''}\n")

    def _send_json(self, code: int, obj: dict) -> None:
        raw = json.dumps(obj).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self) -> None:
        if self.path == "/healthz":
            self._send_json(200, {"ok": True, "bin": os.path.basename(CLI_BIN)})
            return
        self._send_json(404, {"error": "not found"})

    def do_POST(self) -> None:
        if self.path != "/exec":
            self._send_json(404, {"error": "not found"})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if length < 0 or length > 16 * 1024 * 1024:
                self._send_json(413, {"error": "request too large"})
                return
            req = json.loads(self.rfile.read(length).decode("utf-8"))
            argv = req.get("argv")
            if not isinstance(argv, list) or not all(isinstance(a, str) for a in argv):
                self._send_json(400, {"error": "argv must be a list of strings"})
                return
            stdin_b64 = req.get("stdin_b64") or ""
            stdin_bytes = base64.b64decode(stdin_b64) if stdin_b64 else b""
        except Exception as exc:
            self._send_json(400, {"error": f"bad request: {exc}"})
            return

        denied = _check_policy(argv)
        if denied:
            self._send_json(403, {"error": denied})
            return

        try:
            proc = subprocess.run(
                [CLI_BIN, *argv],
                input=stdin_bytes,
                capture_output=True,
                timeout=TIMEOUT,
                shell=False,
            )
            stdout = proc.stdout[:MAX_OUT]
            stderr = proc.stderr[:MAX_OUT]
            if len(proc.stdout) > MAX_OUT:
                stderr += f"\n[cli-bridge: stdout truncated at {MAX_OUT} bytes]\n".encode()
            self._send_json(200, {
                "exit_code": proc.returncode,
                "stdout_b64": base64.b64encode(stdout).decode("ascii"),
                "stderr_b64": base64.b64encode(stderr).decode("ascii"),
            })
        except subprocess.TimeoutExpired:
            self._send_json(504, {"error": f"command timed out after {TIMEOUT}s"})
        except Exception as exc:
            self._send_json(500, {"error": str(exc)})


def main() -> None:
    if not CLI_BIN or not os.access(CLI_BIN, os.X_OK):
        sys.stderr.write(f"cli-bridge: CLI_BIN is missing or not executable: {CLI_BIN!r}\n")
        raise SystemExit(1)
    srv = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    sys.stderr.write(f"cli-bridge: serving {CLI_BIN} on :{PORT}\n")
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
