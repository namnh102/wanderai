#!/usr/bin/env python3
"""Unified Auto-Recovering HTTPS Supervisor for GoMate Candidate Stack.

Starts and continuously supervises ALL layers together in one process tree:
1. WSL2 PostgreSQL (:5433) + Redis (:6379) readiness check
2. FastAPI AI Service (:8035 by default, startup embedding prewarm, pinned model)
3. NestJS Backend (:3045 by default, wired to AI Service with signed internal HMAC assertion)
4. Cloudflare HTTPS Quick Tunnel (or configured static tunnel) -> NestJS Backend

Security rule: NEVER logs API keys, JWT secrets, internal HMAC secrets, or passwords.
"""
from __future__ import annotations

import hashlib
import json
import os
import pathlib
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

REPO_ROOT = pathlib.Path(__file__).resolve().parents[1]
CLOUDFLARED_EXE = pathlib.Path(
    os.environ.get(
        "CLOUDFLARED_EXE",
        os.path.join(os.environ.get("TEMP", r"C:\Users\nam\AppData\Local\Temp"), "cloudflared_official.exe"),
    )
)
NODE_EXE = os.environ.get("NODE_EXE", r"D:\node.exe")
PYTHON_EXE = os.environ.get("PYTHON_EXE", sys.executable)

AI_PORT = int(os.environ.get("GOMATE_AI_PORT", "8035"))
BE_PORT = int(os.environ.get("GOMATE_BE_PORT", "3045"))
REUSE_EXISTING_AI = os.environ.get("GOMATE_REUSE_EXISTING_AI", "1").strip() not in ("0", "false", "no")

OUT_DIR = pathlib.Path(
    os.environ.get("GOMATE_RUNTIME_OUT_DIR", r"D:\Do_an\BAN_GIAO_HIEN_VAT_2026-12-02\wandy_fix_runtime")
)
OUT_DIR.mkdir(parents=True, exist_ok=True)
ACTIVE_URL_FILE = OUT_DIR / "ACTIVE_HTTPS_URL.txt"
SUPERVISOR_LOG = OUT_DIR / "supervisor_redacted.log"

URL_RE = re.compile(r"https://[a-z0-9-]+\.trycloudflare\.com")


def log_line(msg: str) -> None:
    ts = time.strftime("%Y-%m-%dT%H:%M:%S%z")
    line = f"[{ts}] {msg}"
    print(line, flush=True)
    with open(SUPERVISOR_LOG, "a", encoding="utf-8") as f:
        f.write(line + "\n")


def read_gemini_key() -> str:
    env_key = (os.environ.get("GEMINI_API_KEY") or "").strip()
    if env_key and "dummy" not in env_key.lower():
        return env_key
    for candidate in [
        REPO_ROOT / "apps" / "ai-service" / ".env",
        pathlib.Path(r"D:\Do_an\wanderai\apps\ai-service\.env"),
    ]:
        if candidate.exists():
            for ln in candidate.read_text(encoding="utf-8", errors="ignore").splitlines():
                if ln.strip().startswith("GEMINI_API_KEY="):
                    val = ln.split("=", 1)[1].strip().strip('"').strip("'")
                    if val and "dummy" not in val.lower():
                        return val
    raise RuntimeError("GEMINI_API_KEY missing; configure in apps/ai-service/.env or environment.")


def http_ok(url: str, timeout_s: float = 4.0) -> tuple[bool, dict | None]:
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "GoMateSupervisor/1.0"})
        with urllib.request.urlopen(req, timeout=timeout_s) as resp:
            if resp.status == 200:
                try:
                    return True, json.loads(resp.read().decode("utf-8"))
                except Exception:
                    return True, None
    except Exception:
        pass
    return False, None


def ensure_wsl_db_and_redis() -> None:
    if sys.platform == "win32":
        subprocess.run(
            [
                "wsl",
                "-d",
                "Ubuntu",
                "-u",
                "root",
                "--",
                "bash",
                "-lc",
                "service postgresql start >/dev/null 2>&1 || true; service redis-server start >/dev/null 2>&1 || true",
            ],
            capture_output=True,
            timeout=20,
        )


def start_ai_service(git_sha: str, gemini_key: str, pg_dsn: str, internal_secret: str) -> subprocess.Popen:
    ai_env = os.environ.copy()
    chat_model = os.environ.get("CHAT_MODEL", "gemini-3.1-flash-lite-preview")
    planner_model = os.environ.get("PLANNER_MODEL", "gemini-3.1-flash-lite-preview")
    ai_env.update(
        {
            "DATABASE_URL": pg_dsn,
            "AI_INTERNAL_AUTH_SECRET": internal_secret,
            "GEMINI_API_KEY": gemini_key,
            "LLM_PROVIDER": "gemini",
            "CHAT_MODEL": chat_model,
            "PLANNER_MODEL": planner_model,
            "AI_PREWARM_RAG_ON_STARTUP": "true",
            "AI_GIT_COMMIT": git_sha,
            "PYTHONIOENCODING": "utf-8",
            "HF_HUB_OFFLINE": "1",
            "TRANSFORMERS_OFFLINE": "1",
        }
    )
    ai_log = open(OUT_DIR / f"fastapi_{AI_PORT}.log", "a", encoding="utf-8")
    log_line(f"Starting FastAPI AI Service on 127.0.0.1:{AI_PORT} (model={chat_model}, commit={git_sha})")
    return subprocess.Popen(
        [PYTHON_EXE, "-m", "uvicorn", "app.main:app", "--host", "127.0.0.1", "--port", str(AI_PORT)],
        cwd=str(REPO_ROOT / "apps" / "ai-service"),
        env=ai_env,
        stdout=ai_log,
        stderr=subprocess.STDOUT,
    )


def resolve_node_path() -> str:
    candidates = [
        REPO_ROOT / "apps" / "backend" / "node_modules" / ".pnpm" / "node_modules",
        REPO_ROOT / "node_modules" / ".pnpm" / "node_modules",
        pathlib.Path(r"D:\Do_an\wanderai_staging_0212\apps\backend\node_modules\.pnpm\node_modules"),
        pathlib.Path(r"D:\Do_an\wanderai\apps\backend\node_modules\.pnpm\node_modules"),
    ]
    existing = [str(p) for p in candidates if p.exists()]
    for base in [
        REPO_ROOT / "apps" / "backend" / "node_modules",
        pathlib.Path(r"D:\Do_an\wanderai_staging_0212\apps\backend\node_modules"),
        pathlib.Path(r"D:\Do_an\wanderai\apps\backend\node_modules"),
    ]:
        if base.exists():
            existing.append(str(base))
    return os.pathsep.join(existing)


def start_backend(git_sha: str, pg_dsn: str, internal_secret: str, jwt_secret: str, jwt_refresh: str) -> subprocess.Popen:
    be_env = os.environ.copy()
    be_env.update(
        {
            "NODE_ENV": "development",
            "HOST": "127.0.0.1",
            "PORT": str(BE_PORT),
            "DATABASE_URL": f"{pg_dsn}?schema=public",
            "DIRECT_URL": f"{pg_dsn}?schema=public",
            "REDIS_HOST": "127.0.0.1",
            "REDIS_PORT": "6379",
            "JWT_SECRET": jwt_secret,
            "JWT_EXPIRES_IN": "1h",
            "JWT_REFRESH_SECRET": jwt_refresh,
            "JWT_REFRESH_EXPIRES_IN": "7d",
            "AI_SERVICE_URL": f"http://127.0.0.1:{AI_PORT}",
            "AI_INTERNAL_AUTH_SECRET": internal_secret,
            "BACKEND_GIT_COMMIT": git_sha,
            "AI_GIT_COMMIT": git_sha,
            "NODE_PATH": resolve_node_path(),
        }
    )
    be_log = open(OUT_DIR / f"nestjs_{BE_PORT}.log", "a", encoding="utf-8")
    entry_js = REPO_ROOT / "apps" / "backend" / "dist" / "src" / "main.js"
    log_line(f"Starting NestJS Backend on 127.0.0.1:{BE_PORT} -> AI 127.0.0.1:{AI_PORT} (commit={git_sha})")
    return subprocess.Popen(
        [NODE_EXE, str(entry_js)],
        cwd=str(REPO_ROOT / "apps" / "backend"),
        env=be_env,
        stdout=be_log,
        stderr=subprocess.STDOUT,
    )


def start_cloudflared() -> tuple[subprocess.Popen, str]:
    cf_log_path = OUT_DIR / f"cloudflared_{BE_PORT}.log"
    if cf_log_path.exists():
        cf_log_path.unlink()
    cf_out = open(cf_log_path, "w", encoding="utf-8")
    proc = subprocess.Popen(
        [
            str(CLOUDFLARED_EXE),
            "tunnel",
            "--url",
            f"http://127.0.0.1:{BE_PORT}",
            "--no-autoupdate",
        ],
        stdout=cf_out,
        stderr=subprocess.STDOUT,
    )
    t0 = time.time()
    https_url = ""
    while time.time() - t0 < 35:
        txt = cf_log_path.read_text(encoding="utf-8", errors="ignore")
        m = URL_RE.search(txt)
        if m:
            https_url = m.group(0)
            break
        if proc.poll() is not None:
            break
        time.sleep(0.5)
    if not https_url:
        raise RuntimeError("Cloudflare quick tunnel failed to emit HTTPS URL within 35s.")
    ACTIVE_URL_FILE.write_text(https_url + "\n", encoding="utf-8")
    log_line(f"Cloudflare HTTPS tunnel active: {https_url} -> 127.0.0.1:{BE_PORT}")
    return proc, https_url


def main() -> None:
    ensure_wsl_db_and_redis()
    git_sha = (
        subprocess.check_output(["git", "rev-parse", "--short", "HEAD"], cwd=str(REPO_ROOT), text=True).strip()
    )
    gemini_key = read_gemini_key()
    pg_dsn = os.environ.get(
        "GOMATE_PG_DSN",
        "postgresql://postgres:postgres@127.0.0.1:5433/wanderai_ci_staging_customer",
    )
    internal_secret = os.environ.get(
        "AI_INTERNAL_AUTH_SECRET",
        "StagingPrep_InternalHmacSecret#20261202_Min32!",
    )
    jwt_secret = os.environ.get(
        "JWT_SECRET",
        "StagingPrep_JwtAccessSecret#20261202_Min32Chars!",
    )
    jwt_refresh = os.environ.get(
        "JWT_REFRESH_SECRET",
        "StagingPrep_JwtRefreshSecret#20261202_Min32Chars!",
    )

    ai_proc: subprocess.Popen | None = None
    ai_ok, _ = http_ok(f"http://127.0.0.1:{AI_PORT}/health")
    if ai_ok and REUSE_EXISTING_AI:
        log_line(f"Reusing healthy FastAPI AI Service on 127.0.0.1:{AI_PORT}")
    else:
        ai_proc = start_ai_service(git_sha, gemini_key, pg_dsn, internal_secret)
        t0 = time.time()
        while time.time() - t0 < 95:
            ok, _ = http_ok(f"http://127.0.0.1:{AI_PORT}/health")
            if ok:
                break
            time.sleep(0.8)
        else:
            raise RuntimeError(f"FastAPI :{AI_PORT} did not become healthy within 95s.")

    be_proc = start_backend(git_sha, pg_dsn, internal_secret, jwt_secret, jwt_refresh)
    t0 = time.time()
    while time.time() - t0 < 40:
        ok, payload = http_ok(f"http://127.0.0.1:{BE_PORT}/health")
        if ok:
            log_line(f"Backend :{BE_PORT}/health OK | aiService={json.dumps((payload or {}).get('data', {}).get('aiService'))}")
            break
        time.sleep(0.6)
    else:
        raise RuntimeError(f"NestJS :{BE_PORT} did not become healthy within 40s.")

    cf_proc, https_url = start_cloudflared()
    log_line(f"[UNIFIED STACK READY] url={https_url} be=:{BE_PORT} ai=:{AI_PORT} sha={git_sha}")

    # Continuous self-healing monitor loop
    ai_fail_streak = 0
    while True:
        time.sleep(4.0)
        ai_dead = ai_proc is not None and ai_proc.poll() is not None
        ai_ok, _ = (False, None) if ai_dead else http_ok(f"http://127.0.0.1:{AI_PORT}/health", timeout_s=12.0)
        if ai_ok:
            ai_fail_streak = 0
        else:
            ai_fail_streak += 1
        if ai_dead or ai_fail_streak >= 2:
            ai_fail_streak = 0
            git_sha = subprocess.check_output(
                ["git", "rev-parse", "--short", "HEAD"], cwd=str(REPO_ROOT), text=True
            ).strip()
            log_line(f"[SELF-HEAL] FastAPI :{AI_PORT} unreachable -> restarting automatically...")
            ensure_wsl_db_and_redis()
            if ai_proc and ai_proc.poll() is None:
                ai_proc.terminate()
            ai_proc = start_ai_service(git_sha, gemini_key, pg_dsn, internal_secret)
            for _ in range(90):
                if http_ok(f"http://127.0.0.1:{AI_PORT}/health")[0]:
                    log_line(f"[SELF-HEAL] FastAPI :{AI_PORT} recovered.")
                    break
                time.sleep(1.0)

        be_ok, _ = http_ok(f"http://127.0.0.1:{BE_PORT}/health")
        if not be_ok or (be_proc.poll() is not None):
            log_line(f"[SELF-HEAL] NestJS :{BE_PORT} unreachable -> restarting automatically...")
            ensure_wsl_db_and_redis()
            if be_proc.poll() is None:
                be_proc.terminate()
            be_proc = start_backend(git_sha, pg_dsn, internal_secret, jwt_secret, jwt_refresh)
            for _ in range(40):
                if http_ok(f"http://127.0.0.1:{BE_PORT}/health")[0]:
                    log_line(f"[SELF-HEAL] NestJS :{BE_PORT} recovered.")
                    break
                time.sleep(0.8)

        if cf_proc.poll() is not None:
            log_line("[SELF-HEAL] Cloudflared exited -> restarting tunnel...")
            cf_proc, https_url = start_cloudflared()


if __name__ == "__main__":
    main()
