#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# ======================================
# Bash4LLM⁺ — Bash-first wrapper for the LLM
# File: extras/gui-py/main.py
# Component: Main Entrypoint Server Adapter for bash4llm⁺ WebApp GUI
# Copyright (C) 2026 Cristian Evangelisti
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# ======================================

import asyncio
from contextlib import asynccontextmanager
import hashlib
import html
import json
import math
import os
import secrets
import shutil
import signal
import socket
import stat
import subprocess
import sys
import threading
import time
from typing import Dict, Optional, Tuple, List, Any

import uvicorn
from fastapi import FastAPI, Request, Response, HTTPException, status, Depends, Header, UploadFile, File
from fastapi.exceptions import RequestValidationError
from fastapi.responses import HTMLResponse, JSONResponse, RedirectResponse, StreamingResponse
from fastapi.staticfiles import StaticFiles

from config import Config
from models import (
    Job, JobState, TerminationCause, ChatRequest, RenameThreadRequest,
    VaultUnlockRequest, VaultKeyRequest, SetDefaultModelRequest
)
from security import (
    MAX_ATTACHMENTS,
    MAX_REQUEST_BODY_BYTES,
    MAX_UPLOAD_BYTES,
    MODEL_NAME_REGEX,
    PROVIDER_NAME_REGEX,
    TEMPLATE_NAME_REGEX,
    THREAD_ID_REGEX,
    VAULT_PROVIDER_REGEX,
    acquire_single_instance_lock,
    apply_security_response_headers,
    atomic_write_text,
    is_path_no_symlinks,
    read_safe_bytes,
    resolve_verified_attachment_path,
    validate_runtime_tmpdir,
    validate_text_bytes,
    verify_loopback_host,
    verify_safe_regular_file,
    verify_security_headers,
)
from ipc import (
    execute_job_subprocess,
    cancel_job_process,
    read_thread_history_ndjson,
    get_session_snapshot_ipc,
    test_vault_unlock_ipc,
    save_vault_api_key_ipc,
    get_vault_keys_ipc,
)

SESSION_IDLE_SECONDS = 1800.0
MAX_CONCURRENT_JOBS = 10
MAX_THREADS_INDEX = 500
MAX_VAULT_UNLOCK_FAILURES = 5
VAULT_UNLOCK_WINDOW_SECONDS = 60.0
_vault_unlock_failures: List[float] = []

_STRIPPED_ENV_KEYS = frozenset({
    "BASH_ENV", "ENV", "CDPATH", "GLOBIGNORE", "PS4", "BASH_XTRACEFD",
    "BASH_LOADABLES_PATH", "BASH4LLM_AUTH_TOKEN", "BASH4LLM_VAULT_PASS",
    "BASH4LLM_DECRYPTED_VAULT_JSON", "RUN_TMPDIR", "_B4L_RT_CTX",
    "PYTHONSTARTUP",
})
_STRIPPED_ENV_PREFIXES = ("B4L_IPC_", "BASH_FUNC_")

# Termux / Android Environment Detection
IS_TERMUX = "TERMUX_VERSION" in os.environ or os.path.exists("/data/data/com.termux")

# Runtime Memory State
config = Config()
active_one_time_token: Optional[str] = secrets.token_hex(32)
active_csrf_token: str = secrets.token_hex(32)
sessions: Dict[str, float] = {}                    # session_id -> last_seen_timestamp
jobs_registry: Dict[str, Job] = {}
job_queues: Dict[str, asyncio.Queue] = {}
idempotency_store: Dict[Tuple[str, str], Job] = {}  # (session_id, key) -> Job

server_has_seen_first_client: bool = False
grace_started_at: Optional[float] = None


class _BodyTooLargeError(Exception):
    pass


def _safe_int(value: Any, default: Optional[int] = None) -> Optional[int]:
    if value is None:
        return default
    val_str = str(value).strip()
    if not val_str:
        return default
    try:
        fval = float(val_str)
        if not math.isfinite(fval):
            return default
        return int(fval)
    except (ValueError, TypeError, OverflowError):
        return default


def _safe_float(value: Any, default: Optional[float] = None) -> Optional[float]:
    if value is None:
        return default
    val_str = str(value).strip()
    if not val_str:
        return default
    try:
        fval = float(val_str)
        return fval if math.isfinite(fval) else default
    except (ValueError, TypeError, OverflowError):
        return default


def _safe_core_script_path() -> str:
    try:
        return config.core_script_path
    except PermissionError as exc:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail=str(exc))
    except FileNotFoundError as exc:
        raise HTTPException(status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail=str(exc))


def _validate_provider_arg(provider: Optional[str], allow_none: bool = False) -> Optional[str]:
    if provider is None:
        if allow_none:
            return None
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Provider is required")
    val = provider.strip()
    if not val or val == "list" or not PROVIDER_NAME_REGEX.match(val):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid provider identifier")
    return val


def _validate_model_arg(model: Optional[str]) -> Optional[str]:
    if model is None:
        return None
    val = model.strip()
    if not val:
        return None
    if not MODEL_NAME_REGEX.match(val):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid model identifier")
    return val


def _validate_template_arg(template: Optional[str]) -> Optional[str]:
    if template is None:
        return None
    val = template.strip()
    if not val:
        return None
    if not TEMPLATE_NAME_REGEX.match(val):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid template name")
    return val


def _read_safe_first_line(path: str) -> Optional[str]:
    if not verify_safe_regular_file(path, check_nlink=True):
        return None
    try:
        raw = read_safe_bytes(path, 4096, check_nlink=True)
        lines = raw.decode("utf-8", errors="replace").splitlines()
        return lines[0].strip() if lines else None
    except Exception:
        return None


def _inspect_vault_state() -> Tuple[bool, bool, bool]:
    """Returns (vault_exists, is_symlink_or_unsafe, is_partial)."""
    cfg_dir = config.BASH4LLM_CONFIG_DIR.rstrip(os.sep)
    if os.path.islink(cfg_dir):
        return False, True, False
    if os.path.exists(cfg_dir) and not is_path_no_symlinks(cfg_dir, allow_nonexistent=False):
        return False, True, False

    enc_f = os.path.join(cfg_dir, "keys.enc")
    rec_f = os.path.join(cfg_dir, "keys.rec")
    dat_f = os.path.join(cfg_dir, "keys.dat")

    for f in (enc_f, rec_f, dat_f):
        if os.path.islink(f):
            return False, True, False
        if os.path.lexists(f) and not verify_safe_regular_file(f, check_nlink=True):
            return False, True, False

    enc_e = os.path.isfile(enc_f)
    rec_e = os.path.isfile(rec_f)
    dat_e = os.path.isfile(dat_f)
    if enc_e and dat_e:
        return True, False, False
    if enc_e or rec_e or dat_e:
        return False, False, True
    return False, False, False


def _is_valid_session(session_id: Optional[str]) -> bool:
    if not session_id or session_id not in sessions:
        return False
    now = time.time()
    if (now - sessions[session_id]) > SESSION_IDLE_SECONDS:
        sessions.pop(session_id, None)
        return False
    return True


async def _read_limited_body(request: Request, max_bytes: int) -> bytes:
    cl = request.headers.get("content-length")
    if cl:
        if not cl.isdigit() or int(cl) > max_bytes:
            raise HTTPException(
                status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                detail="Request body exceeds maximum allowed size"
            )
    chunks: List[bytes] = []
    total = 0
    async for chunk in request.stream():
        total += len(chunk)
        if total > max_bytes:
            raise HTTPException(
                status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                detail="Request body exceeds maximum allowed size"
            )
        chunks.append(chunk)
    return b"".join(chunks)


async def _run_core_cmd(
    args: List[str],
    include_vault_ctx: bool = False,
    timeout: float = 15.0
) -> Tuple[int, bytes, bytes]:
    bash_bin = shutil.which("bash") or "bash"
    cmd = [bash_bin, _safe_core_script_path(), *args]
    popen_kwargs: Dict[str, Any] = {
        "stdout": asyncio.subprocess.PIPE,
        "stderr": asyncio.subprocess.PIPE,
        "env": get_canonical_env(include_vault_ctx=include_vault_ctx),
    }
    if os.name == "posix":
        popen_kwargs["start_new_session"] = True

    proc = await asyncio.create_subprocess_exec(*cmd, **popen_kwargs)
    try:
        stdout, stderr = await asyncio.wait_for(proc.communicate(), timeout=timeout)
        return (proc.returncode if proc.returncode is not None else 1), stdout, stderr
    except asyncio.TimeoutError:
        try:
            if os.name == "posix":
                os.killpg(proc.pid, signal.SIGKILL)
            else:
                proc.kill()
        except OSError:
            pass
        try:
            await asyncio.wait_for(proc.wait(), timeout=3.0)
        except Exception:
            pass
        return 124, b"", b"Core command timeout"


def _get_threads_index_path() -> Optional[str]:
    threads_dir = os.path.join(config.BASH4LLM_CONFIG_DIR, "ui_state", "threads")
    if not is_path_no_symlinks(threads_dir, allow_nonexistent=True):
        return None
    if not os.path.exists(threads_dir):
        os.makedirs(threads_dir, mode=0o700, exist_ok=True)
    if not is_path_no_symlinks(threads_dir, allow_nonexistent=False) or not os.path.isdir(threads_dir):
        return None
    index_file = os.path.join(threads_dir, "index.json")
    if os.path.islink(index_file) or (os.path.exists(index_file) and not os.path.isfile(index_file)):
        return None
    return index_file


def _read_persisted_threads() -> List[str]:
    index_file = _get_threads_index_path()
    threads_set = {"default"}
    if index_file and verify_safe_regular_file(index_file, check_nlink=True):
        try:
            raw = read_safe_bytes(index_file, MAX_REQUEST_BODY_BYTES, check_nlink=True)
            data = json.loads(raw.decode("utf-8", errors="strict"))
            if isinstance(data, dict):
                raw_threads = data.get("threads", [])
                if isinstance(raw_threads, list):
                    for t in raw_threads:
                        tid = t if isinstance(t, str) else (t.get("id") if isinstance(t, dict) else None)
                        if isinstance(tid, str) and THREAD_ID_REGEX.match(tid):
                            threads_set.add(tid)
        except Exception:
            pass
    return sorted(list(threads_set), key=lambda x: (x != "default", x))


def _canonical_thread_index_id(thread_id: str) -> str:
    if thread_id == "default":
        return "default"
    if len(thread_id) == 64 and all(c in "0123456789abcdefABCDEF" for c in thread_id):
        return thread_id.lower()
    return hashlib.sha256(thread_id.encode("utf-8")).hexdigest()


def _save_thread_to_index(thread_id: str) -> None:
    if not THREAD_ID_REGEX.match(thread_id):
        return
    canon_id = _canonical_thread_index_id(thread_id)
    index_file = _get_threads_index_path()
    if not index_file:
        return
    threads = _read_persisted_threads()
    if canon_id not in threads:
        if len(threads) >= MAX_THREADS_INDEX:
            return
        threads.append(canon_id)
        threads = sorted(list(set(threads)), key=lambda x: (x != "default", x))
    try:
        atomic_write_text(index_file, json.dumps({"threads": threads}, indent=2), mode=0o600)
    except Exception:
        pass


def _remove_thread_from_index(thread_id: str) -> None:
    index_file = _get_threads_index_path()
    if not index_file:
        return
    canon_id = _canonical_thread_index_id(thread_id)
    threads = [t for t in _read_persisted_threads() if t not in (thread_id, canon_id)]
    if "default" not in threads:
        threads.insert(0, "default")
    try:
        atomic_write_text(index_file, json.dumps({"threads": threads}, indent=2), mode=0o600)
    except Exception:
        pass


def get_canonical_env(include_vault_ctx: bool = False) -> Dict[str, str]:
    """
    Constructs a sanitized environment dictionary for bash4llm subprocess invocations.
    Propagates _B4L_RT_CTX strictly when include_vault_ctx=True (chat/refresh only).
    Omits RUN_TMPDIR so Core allocates an isolated per-invocation run.XXXXXX directory.
    """
    env = {
        k: v for k, v in os.environ.items()
        if k not in _STRIPPED_ENV_KEYS
        and not k.startswith(_STRIPPED_ENV_PREFIXES)
        and not k.endswith(("_SECRET", "_TOKEN", "_PASSWORD", "_PASS", "_PWD", "_CRED", "_CREDENTIAL"))
    }
    env["BASH4LLM_DIR"] = config.BASH4LLM_DIR
    env["BASH4LLM_TMPDIR"] = config.BASH4LLM_TMPDIR
    env["BASH4LLM_CONFIG_DIR"] = config.BASH4LLM_CONFIG_DIR
    env["BASH4LLM_HISTORY_DIR"] = config.BASH4LLM_HISTORY_DIR
    env["BASH4LLM_RUN_DIR"] = config.BASH4LLM_RUN_DIR
    env["BASH4LLM_EXTRAS_DIR"] = config.BASH4LLM_EXTRAS_DIR
    env["BASH4LLM_TEMPLATES_DIR"] = config.BASH4LLM_TEMPLATES_DIR

    if include_vault_ctx and config.vault_session_context:
        env["_B4L_RT_CTX"] = config.vault_session_context

    return env


def prune_expired_memory_records() -> None:
    """
    Prevents unbounded RAM growth by evicting completed jobs, stale SSE queues,
    and expired idempotency records while protecting active executing jobs.
    """
    now = time.time()
    MAX_RECORDS = 50
    TTL_SECONDS = 1800.0

    expired_job_ids = [
        jid for jid, j in jobs_registry.items()
        if j.completed_at and (now - j.completed_at) > TTL_SECONDS
    ]
    for jid in expired_job_ids:
        j = jobs_registry.pop(jid, None)
        if j is not None:
            j.prompt = ""
            j.prompt_response = ""
        job_queues.pop(jid, None)

    if len(jobs_registry) > MAX_RECORDS:
        inactive_jids = [
            jid for jid, j in jobs_registry.items()
            if j.state in (JobState.COMPLETED, JobState.FAILED, JobState.CANCELLED)
        ]
        sorted_inactive = sorted(
            inactive_jids,
            key=lambda k: jobs_registry[k].created_at
        )
        excess_count = len(jobs_registry) - MAX_RECORDS
        for jid in sorted_inactive[:excess_count]:
            j = jobs_registry.pop(jid, None)
            if j is not None:
                j.prompt = ""
                j.prompt_response = ""
            job_queues.pop(jid, None)

    orphan_queues = [jid for jid in job_queues if jid not in jobs_registry]
    for jid in orphan_queues:
        job_queues.pop(jid, None)

    expired_idem_keys = [
        k for k, j in idempotency_store.items()
        if j.job_id not in jobs_registry or (j.completed_at and (now - j.completed_at) > TTL_SECONDS)
    ]
    for k in expired_idem_keys:
        idempotency_store.pop(k, None)


async def graceful_shutdown_checker():
    """
    Monitors server lifecycle, triggers idle shutdown and prunes expired RAM objects.
    """
    global grace_started_at, server_has_seen_first_client
    CLIENT_ACTIVITY_WINDOW = 1800.0  # 30 minutes client activity window
    IDLE_GRACE_PERIOD = 1800.0       # 30 minutes idle grace period before shutdown

    while True:
        await asyncio.sleep(2.0)
        prune_expired_memory_records()

        if not server_has_seen_first_client:
            continue

        now = time.time()
        active_clients = sum(1 for last_seen in sessions.values() if (now - last_seen) <= CLIENT_ACTIVITY_WINDOW)
        active_jobs = sum(
            1 for job in jobs_registry.values()
            if job.state in {
                JobState.CREATED, JobState.STARTING, JobState.RUNNING,
                JobState.STREAMING, JobState.CANCEL_REQUESTED
            }
        )

        if active_clients == 0 and active_jobs == 0:
            if grace_started_at is None:
                grace_started_at = now
            elif (now - grace_started_at) >= IDLE_GRACE_PERIOD:
                print(f"Graceful shutdown conditions met ({int(IDLE_GRACE_PERIOD)}s idle). Stopping server...")
                os.kill(os.getpid(), signal.SIGINT)
                break
        else:
            grace_started_at = None


@asynccontextmanager
async def lifespan(app: FastAPI):
    asyncio.create_task(graceful_shutdown_checker())
    yield


app = FastAPI(
    title="bash4llm WebApp Adapter",
    docs_url=None,
    redoc_url=None,
    lifespan=lifespan
)

# Mount Static Files and Languages Directories (reject symlinks)
static_dir = os.path.join(config.script_dir, "static")
if os.path.isdir(static_dir) and not os.path.islink(static_dir):
    app.mount("/static", StaticFiles(directory=static_dir), name="static")

langs_dir = os.path.join(config.script_dir, "langs")
if os.path.isdir(langs_dir) and not os.path.islink(langs_dir):
    app.mount("/langs", StaticFiles(directory=langs_dir), name="langs")


def render_error_page(status_code: int, title: str, message: str) -> HTMLResponse:
    """
    Safely renders error.html with strict HTML escaping on dynamic fields.
    """
    safe_code = html.escape(f"HTTP {int(status_code)}", quote=True)
    safe_title = html.escape(str(title), quote=True)
    safe_message = html.escape(str(message), quote=True)

    error_html_path = os.path.join(static_dir, "error.html")
    if verify_safe_regular_file(error_html_path, check_nlink=True):
        try:
            with open(error_html_path, "r", encoding="utf-8") as f:
                template = f.read()
            content = (
                template
                .replace("{{ERROR_STATUS_CODE}}", safe_code)
                .replace("{{ERROR_TITLE}}", safe_title)
                .replace("{{ERROR_MESSAGE}}", safe_message)
            )
            return HTMLResponse(content=content, status_code=status_code)
        except Exception:
            pass
    return HTMLResponse(
        content=f"<h1>{safe_code} - {safe_title}</h1><p>{safe_message}</p>",
        status_code=status_code
    )


def _render_index_html() -> HTMLResponse:
    """
    Centralized helper to render index.html with HTTP 200 OK.
    """
    index_path = os.path.join(static_dir, "index.html")
    if verify_safe_regular_file(index_path, check_nlink=True):
        try:
            with open(index_path, "r", encoding="utf-8") as f:
                return HTMLResponse(content=f.read(), status_code=status.HTTP_200_OK)
        except Exception:
            pass
    return HTMLResponse(content="<h1>bash4llm WebApp</h1>", status_code=status.HTTP_200_OK)


def find_available_loopback_port(start_port: int = 19970, max_attempts: int = 100) -> int:
    for port in range(start_port, start_port + max_attempts):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            try:
                s.bind(("127.0.0.1", port))
                return port
            except OSError:
                continue
    raise RuntimeError("No free loopback port found in range.")


def get_current_session(request: Request) -> str:
    session_id = request.cookies.get("session_id")
    if not _is_valid_session(session_id):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Unauthorized session")
    sessions[session_id] = time.time()
    global server_has_seen_first_client
    server_has_seen_first_client = True
    return session_id


@app.middleware("http")
async def security_and_auth_middleware(request: Request, call_next):
    try:
        verify_loopback_host(request)
    except HTTPException as exc:
        accept_header = request.headers.get("accept", "").lower()
        if "text/html" in accept_header and not request.url.path.startswith("/api"):
            resp: Response = render_error_page(
                status_code=exc.status_code,
                title="Access Forbidden",
                message=str(exc.detail)
            )
        else:
            resp = JSONResponse(status_code=exc.status_code, content={"detail": exc.detail})
        apply_security_response_headers(resp)
        return resp

    path = request.url.path
    if request.method == "POST" and path == "/api/upload":
        cl = request.headers.get("content-length")
        if cl and (not cl.isdigit() or int(cl) > (MAX_UPLOAD_BYTES + 1048576)):
            resp = JSONResponse(
                status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                content={"detail": "Upload request exceeds maximum allowed size"}
            )
            apply_security_response_headers(resp)
            return resp
    elif request.method == "POST" and path == "/api/chat":
        cl = request.headers.get("content-length")
        if cl and (not cl.isdigit() or int(cl) > MAX_REQUEST_BODY_BYTES):
            resp = JSONResponse(
                status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                content={"detail": "Chat request exceeds maximum allowed size"}
            )
            apply_security_response_headers(resp)
            return resp

    if path in ("/", "/index.html"):
        session_id = request.cookies.get("session_id")
        if not _is_valid_session(session_id):
            resp = render_error_page(
                status_code=status.HTTP_401_UNAUTHORIZED,
                title="Session Missing or Expired",
                message="Your session is missing, expired, or access was denied by the backend security layer."
            )
            apply_security_response_headers(resp)
            return resp

    response = await call_next(request)
    apply_security_response_headers(response)
    return response


class _BoundedBodyMiddleware:
    def __init__(self, app_asgi: Any) -> None:
        self.app = app_asgi

    async def __call__(self, scope: Dict[str, Any], receive: Any, send: Any) -> None:
        if scope.get("type") != "http" or scope.get("method") != "POST":
            await self.app(scope, receive, send)
            return
        path = scope.get("path", "")
        if path == "/api/upload":
            limit = MAX_UPLOAD_BYTES + 1048576
        elif path == "/api/chat":
            limit = MAX_REQUEST_BODY_BYTES
        elif path.startswith("/api/vault/"):
            limit = 65536
        else:
            await self.app(scope, receive, send)
            return

        total = 0

        async def _limited_receive() -> Dict[str, Any]:
            nonlocal total
            msg = await receive()
            if msg.get("type") == "http.request":
                total += len(msg.get("body", b""))
                if total > limit:
                    raise _BodyTooLargeError()
            return msg

        try:
            await self.app(scope, _limited_receive, send)
        except _BodyTooLargeError:
            resp = JSONResponse(
                status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                content={"detail": "Request body exceeds maximum allowed size"}
            )
            apply_security_response_headers(resp)
            await resp(scope, receive, send)


app.add_middleware(_BoundedBodyMiddleware)


@app.exception_handler(_BodyTooLargeError)
async def body_too_large_handler(request: Request, exc: _BodyTooLargeError):
    resp = JSONResponse(
        status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
        content={"detail": "Request body exceeds maximum allowed size"}
    )
    apply_security_response_headers(resp)
    return resp


@app.exception_handler(RequestValidationError)
async def sanitized_validation_exception_handler(request: Request, exc: RequestValidationError):
    safe_errors = [
        {
            "loc": err.get("loc"),
            "msg": err.get("msg"),
            "type": err.get("type"),
        }
        for err in exc.errors()
    ]
    resp = JSONResponse(
        status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
        content={"detail": safe_errors}
    )
    apply_security_response_headers(resp)
    return resp


@app.exception_handler(HTTPException)
async def custom_http_exception_handler(request: Request, exc: HTTPException):
    accept_header = request.headers.get("accept", "").lower()
    is_html_request = "text/html" in accept_header and not request.url.path.startswith("/api")

    if not is_html_request:
        return JSONResponse(status_code=exc.status_code, content={"detail": exc.detail})

    status_code = exc.status_code
    title_map = {
        400: "Bad Request",
        401: "Authentication Required",
        403: "Access Forbidden",
        404: "Page Not Found",
        405: "Method Not Allowed",
        409: "Conflict",
        413: "Payload Too Large",
        422: "Unprocessable Entity",
        429: "Too Many Requests",
        500: "Internal Server Error"
    }
    title = title_map.get(status_code, f"HTTP Error {status_code}")
    return render_error_page(
        status_code=status_code,
        title=title,
        message=str(exc.detail) if exc.detail else "An HTTP error occurred."
    )


@app.get("/auth")
async def authenticate(one_time_token: str, request: Request):
    """
    Validates single-use authentication token and consumes it strictly on valid match
    (synchronous check-and-consume with zero await points).
    """
    global active_one_time_token
    token_to_verify = active_one_time_token

    if not token_to_verify or not one_time_token or not secrets.compare_digest(
        one_time_token.encode("utf-8"),
        token_to_verify.encode("utf-8")
    ):
        return render_error_page(
            status_code=status.HTTP_401_UNAUTHORIZED,
            title="Invalid or Spent Token",
            message="The one-time authentication token provided in the URL is invalid, already spent, or expired."
        )

    active_one_time_token = None
    new_session_id = secrets.token_hex(32)
    sessions[new_session_id] = time.time()

    global server_has_seen_first_client
    server_has_seen_first_client = True

    response = _render_index_html()
    response.set_cookie(
        key="session_id",
        value=new_session_id,
        httponly=True,
        samesite="strict",
        path="/"
    )
    return response


@app.get("/")
@app.get("/index.html")
async def root(session_id: str = Depends(get_current_session)):
    return _render_index_html()


@app.get("/api/status")
async def get_status(request: Request, session_id: str = Depends(get_current_session)):
    verify_security_headers(request, active_csrf_token, session_id)
    now = time.time()
    active_clients = sum(1 for last_seen in sessions.values() if (now - last_seen) <= 1800.0)
    active_jobs = sum(1 for job in jobs_registry.values() if job.state in (JobState.RUNNING, JobState.STREAMING))
    
    return {
        "server": "READY",
        "active_clients": active_clients,
        "active_jobs": active_jobs,
        "csrf_token": active_csrf_token,
        "vault_unlocked": config.vault_session_context is not None
    }


@app.post("/api/heartbeat")
async def heartbeat(request: Request, session_id: str = Depends(get_current_session)):
    verify_security_headers(request, active_csrf_token, session_id)
    sessions[session_id] = time.time()
    return {"status": "ok"}


@app.post("/api/shutdown")
async def shutdown_server(request: Request, session_id: str = Depends(get_current_session)):
    """
    Triggers clean graceful shutdown and clears in-memory Vault session context.
    """
    verify_security_headers(request, active_csrf_token, session_id)
    config.vault_session_context = None

    def _trigger_shutdown():
        time.sleep(0.5)
        os.kill(os.getpid(), signal.SIGINT)

    threading.Thread(target=_trigger_shutdown, daemon=True).start()
    return {"status": "shutting_down", "message": "Server shutdown initiated."}


@app.get("/api/models")
async def list_models(
    request: Request,
    provider: Optional[str] = None,
    session_id: str = Depends(get_current_session)
):
    verify_security_headers(request, active_csrf_token, session_id)

    active_provider = _validate_provider_arg(provider, allow_none=True)
    if not active_provider:
        provider_file = os.path.join(config.BASH4LLM_CONFIG_DIR, "provider")
        saved_prov = _read_safe_first_line(provider_file)
        if saved_prov and saved_prov != "list" and PROVIDER_NAME_REGEX.match(saved_prov):
            active_provider = saved_prov
    active_provider = active_provider or "groq"

    rc, stdout, _ = await _run_core_cmd(
        ["--provider", active_provider, "--list-models-raw"],
        include_vault_ctx=False,
        timeout=15.0
    )
    if rc == 17:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Security policy rejected model lookup")
    models = [line.strip() for line in stdout.decode("utf-8", errors="replace").splitlines() if line.strip()]

    prov_base = active_provider.split(":", 1)[-1]
    model_file = os.path.join(config.BASH4LLM_CONFIG_DIR, f"model.{prov_base}")
    default_model = _read_safe_first_line(model_file)

    return {
        "models": models,
        "provider": active_provider,
        "default_model": default_model
    }


@app.post("/api/models/default")
async def set_default_model(
    payload: SetDefaultModelRequest,
    request: Request,
    session_id: str = Depends(get_current_session)
):
    verify_security_headers(request, active_csrf_token, session_id)
    prov = _validate_provider_arg(payload.provider, allow_none=False)
    model = _validate_model_arg(payload.model)
    if not model:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid model identifier")

    rc, _, _ = await _run_core_cmd(
        ["--provider", prov, "--set-default", model],
        include_vault_ctx=False,
        timeout=15.0
    )
    if rc == 17:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Security policy rejected default model update")
    if rc != 0:
        raise HTTPException(status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail="Failed to set default model")
    return {"status": "default_model_set", "provider": prov, "model": model}


@app.post("/api/models/refresh")
async def refresh_models(
    request: Request,
    provider: Optional[str] = None,
    session_id: str = Depends(get_current_session)
):
    verify_security_headers(request, active_csrf_token, session_id)
    prov = _validate_provider_arg(provider, allow_none=True)
    args: List[str] = []
    if prov:
        args.extend(["--provider", prov])
    args.append("--refresh-models")

    rc, _, _ = await _run_core_cmd(args, include_vault_ctx=True, timeout=60.0)
    if rc == 17:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Security policy rejected model refresh")
    if rc == 10:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="API key missing or Vault locked")
    if rc != 0:
        raise HTTPException(status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail="Failed to refresh models")
    return {"status": "refreshed", "provider": prov or "default"}


@app.get("/api/providers")
async def list_providers(request: Request, session_id: str = Depends(get_current_session)):
    verify_security_headers(request, active_csrf_token, session_id)
    rc, stdout, _ = await _run_core_cmd(["--list-providers-raw"], include_vault_ctx=False, timeout=15.0)
    if rc == 17:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Security policy rejected provider listing")
    providers = [line.strip() for line in stdout.decode("utf-8", errors="replace").splitlines() if line.strip()]
    return {"providers": providers}


@app.get("/api/templates")
async def list_templates(request: Request, session_id: str = Depends(get_current_session)):
    verify_security_headers(request, active_csrf_token, session_id)
    templates_dir = config.BASH4LLM_TEMPLATES_DIR
    templates = []
    if is_path_no_symlinks(templates_dir, allow_nonexistent=False) and os.path.isdir(templates_dir):
        for fname in sorted(os.listdir(templates_dir)):
            if fname.endswith(".txt") and not fname.startswith(".") and TEMPLATE_NAME_REGEX.match(fname):
                if verify_safe_regular_file(os.path.join(templates_dir, fname), check_nlink=True):
                    templates.append(fname)
    return {"templates": templates}


@app.get("/api/vault/status")
async def get_vault_status(request: Request, session_id: str = Depends(get_current_session)):
    verify_security_headers(request, active_csrf_token, session_id)
    vault_exists, is_unsafe, is_partial = _inspect_vault_state()
    if is_unsafe:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Unsafe vault path detected")
    return {
        "vault_exists": vault_exists,
        "vault_corrupted": is_partial,
        "unlocked": config.vault_session_context is not None
    }


@app.get("/api/vault/keys")
async def list_vault_keys(request: Request, session_id: str = Depends(get_current_session)):
    verify_security_headers(request, active_csrf_token, session_id)
    if not config.vault_session_context:
        return {"keys": []}

    keys, rc = await get_vault_keys_ipc(
        extras_dir=config.BASH4LLM_EXTRAS_DIR,
        config_dir=config.BASH4LLM_CONFIG_DIR,
        tmp_dir=config.BASH4LLM_TMPDIR,
        master_password=config.vault_session_context,
        core_script_path=_safe_core_script_path(),
        bash4llm_dir=config.BASH4LLM_DIR
    )
    if rc == 17:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Vault security or integrity verification failed")
    if rc == 2:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Vault authentication or MAC check failed")
    if rc != 0:
        raise HTTPException(status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail="Failed to read vault keys")
    return {"keys": keys}


@app.post("/api/vault/unlock")
async def unlock_vault(
    payload: VaultUnlockRequest,
    request: Request,
    session_id: str = Depends(get_current_session)
):
    verify_security_headers(request, active_csrf_token, session_id)

    now = time.time()
    _vault_unlock_failures[:] = [t for t in _vault_unlock_failures if (now - t) <= VAULT_UNLOCK_WINDOW_SECONDS]
    if len(_vault_unlock_failures) >= MAX_VAULT_UNLOCK_FAILURES:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Too many failed unlock attempts. Wait 60 seconds and try again."
        )

    vault_exists, is_unsafe, is_partial = _inspect_vault_state()
    if is_unsafe:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Unsafe vault path detected")
    if is_partial:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Partial or corrupted vault files detected (keys.enc/keys.rec/keys.dat)"
        )

    master_pw = payload.master_password
    if any(c in master_pw for c in ("\n", "\r", "\x00")) or not master_pw.strip():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Master Password must not be whitespace-only or contain line breaks"
        )
    if not vault_exists and len(master_pw) < 11:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Master Password must be at least 11 characters long"
        )

    valid, rc, recovery_key = await test_vault_unlock_ipc(
        extras_dir=config.BASH4LLM_EXTRAS_DIR,
        config_dir=config.BASH4LLM_CONFIG_DIR,
        tmp_dir=config.BASH4LLM_TMPDIR,
        master_password=master_pw,
        core_script_path=_safe_core_script_path(),
        bash4llm_dir=config.BASH4LLM_DIR
    )
    if rc == 17:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Vault security or integrity verification failed")
    if rc == 3:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Master Password must be at least 11 characters long"
        )
    if rc == 1:
        raise HTTPException(status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail="Vault initialization or I/O error")
    if not valid or rc != 0:
        _vault_unlock_failures.append(now)
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid master password")

    _vault_unlock_failures.clear()
    config.vault_session_context = master_pw
    if recovery_key:
        return {"status": "unlocked", "initialized": True, "recovery_key": recovery_key}
    return {"status": "unlocked", "initialized": False}


@app.post("/api/vault/keys")
async def save_vault_key(
    payload: VaultKeyRequest,
    request: Request,
    session_id: str = Depends(get_current_session)
):
    verify_security_headers(request, active_csrf_token, session_id)
    if not config.vault_session_context:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Vault is locked. Unlock vault first.")

    prov = payload.provider.strip().lower()
    if not VAULT_PROVIDER_REGEX.match(prov):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid provider name (allowed: a-z, 0-9, _, -)"
        )
    api_key = payload.api_key.strip()
    if not api_key or any(c in api_key for c in ("\n", "\r", "\x00")):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="API key must be non-empty and must not contain line breaks"
        )

    success, rc = await save_vault_api_key_ipc(
        extras_dir=config.BASH4LLM_EXTRAS_DIR,
        config_dir=config.BASH4LLM_CONFIG_DIR,
        tmp_dir=config.BASH4LLM_TMPDIR,
        master_password=config.vault_session_context,
        provider=prov,
        api_key=api_key,
        core_script_path=_safe_core_script_path(),
        bash4llm_dir=config.BASH4LLM_DIR
    )
    if rc == 17:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Vault security or integrity verification failed")
    if rc == 2:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Vault authentication or MAC check failed")
    if not success or rc != 0:
        raise HTTPException(status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail="Failed to save key in vault")
    return {"status": "key_saved", "provider": prov}


@app.post("/api/upload")
async def upload_attachment(
    request: Request,
    file: UploadFile = File(...),
    session_id: str = Depends(get_current_session)
):
    verify_security_headers(request, active_csrf_token, session_id)

    raw_name = os.path.basename(file.filename or "attachment.txt")
    safe_filename = "".join(c for c in raw_name if c.isalnum() or c in "._-").lstrip(".")[:100]
    if not safe_filename or safe_filename in (".", ".."):
        safe_filename = "attachment.txt"

    upload_dir = os.path.join(config.BASH4LLM_TMPDIR, "gui_uploads")
    if not is_path_no_symlinks(upload_dir, allow_nonexistent=True):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Unsafe upload directory")
    if not os.path.exists(upload_dir):
        os.makedirs(upload_dir, mode=0o700, exist_ok=True)
    if not is_path_no_symlinks(upload_dir, allow_nonexistent=False) or not os.path.isdir(upload_dir):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Unsafe upload directory")
    if sys.platform != "win32":
        os.chmod(upload_dir, 0o700)

    chunks: List[bytes] = []
    total_size = 0
    while True:
        chunk = await file.read(65536)
        if not chunk:
            break
        total_size += len(chunk)
        if total_size > MAX_UPLOAD_BYTES:
            raise HTTPException(
                status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                detail=f"Attachment exceeds maximum allowed size ({MAX_UPLOAD_BYTES} bytes)"
            )
        chunks.append(chunk)

    content = b"".join(chunks)
    if total_size == 0:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Attachment is empty")
    if not validate_text_bytes(content):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Attachment rejected: binary, invalid UTF-8, or disallowed control/bidi bytes detected"
        )

    file_path = os.path.join(upload_dir, f"{secrets.token_hex(8)}_{safe_filename}")
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0)
    fd = -1
    try:
        fd = os.open(file_path, flags, 0o600)
        if sys.platform != "win32":
            os.fchmod(fd, 0o600)
        with os.fdopen(fd, "wb") as f:
            fd = -1
            f.write(content)
            f.flush()
    except OSError:
        if fd != -1:
            try:
                os.close(fd)
            except OSError:
                pass
        if not os.path.islink(file_path) and os.path.exists(file_path):
            try:
                os.remove(file_path)
            except OSError:
                pass
        raise HTTPException(status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail="Failed to store attachment")

    return {"filename": safe_filename, "file_path": file_path, "size": total_size}


@app.get("/api/threads")
async def list_threads(request: Request, session_id: str = Depends(get_current_session)):
    verify_security_headers(request, active_csrf_token, session_id)
    threads = _read_persisted_threads()
    return {"threads": threads}


@app.post("/api/threads")
async def create_thread(request: Request, session_id: str = Depends(get_current_session)):
    verify_security_headers(request, active_csrf_token, session_id)
    try:
        body_bytes = await _read_limited_body(request, 8192)
        body = json.loads(body_bytes.decode("utf-8"))
        thread_id = str(body.get("thread_id", "")).strip() if isinstance(body, dict) else ""
    except HTTPException:
        raise
    except Exception:
        thread_id = ""

    if not thread_id or not THREAD_ID_REGEX.match(thread_id):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid thread_id format")

    if len(_read_persisted_threads()) >= MAX_THREADS_INDEX:
        raise HTTPException(status_code=status.HTTP_429_TOO_MANY_REQUESTS, detail="Maximum thread limit reached")

    _save_thread_to_index(thread_id)
    return {"status": "created", "thread_id": thread_id}


@app.get("/api/threads/{thread_id}")
async def get_thread_history(thread_id: str, request: Request, session_id: str = Depends(get_current_session)):
    verify_security_headers(request, active_csrf_token, session_id)
    if not THREAD_ID_REGEX.match(thread_id):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid thread_id format")

    messages = read_thread_history_ndjson(config.BASH4LLM_HISTORY_DIR, thread_id)
    return {"thread_id": thread_id, "messages": messages}


@app.get("/api/threads/{thread_id}/snapshot")
async def get_thread_snapshot(thread_id: str, request: Request, session_id: str = Depends(get_current_session)):
    verify_security_headers(request, active_csrf_token, session_id)
    if not THREAD_ID_REGEX.match(thread_id):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid thread_id format")

    snapshot = await get_session_snapshot_ipc(
        extras_dir=config.BASH4LLM_EXTRAS_DIR,
        config_dir=config.BASH4LLM_CONFIG_DIR,
        history_dir=config.BASH4LLM_HISTORY_DIR,
        tmp_dir=config.BASH4LLM_TMPDIR,
        thread_id=thread_id,
        core_script_path=_safe_core_script_path(),
        bash4llm_dir=config.BASH4LLM_DIR
    )
    if isinstance(snapshot, dict) and snapshot.get("_sec_error"):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=str(snapshot.get("error", "Session Engine security check failed"))
        )
    return snapshot


@app.delete("/api/threads/{thread_id}")
async def delete_thread(thread_id: str, request: Request, session_id: str = Depends(get_current_session)):
    verify_security_headers(request, active_csrf_token, session_id)
    if not THREAD_ID_REGEX.match(thread_id):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid thread_id format")

    rc, _, stderr = await _run_core_cmd(
        ["--delete-thread", thread_id],
        include_vault_ctx=False,
        timeout=15.0
    )
    if rc == 17:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Security policy rejected thread deletion")
    if rc != 0:
        err_msg = stderr.decode("utf-8", errors="replace").strip() or "Failed to delete thread (locked or unavailable)"
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail=err_msg[:512])

    # Clean only legacy exact/SHA-256 residual files after Core succeeded (never symlink-following)
    sha256_hex = hashlib.sha256(thread_id.encode("utf-8")).hexdigest()
    sessions_dir = os.path.join(config.BASH4LLM_HISTORY_DIR, "sessions")
    if is_path_no_symlinks(sessions_dir, allow_nonexistent=False) and os.path.isdir(sessions_dir):
        try:
            for fname in os.listdir(sessions_dir):
                if fname == f"{thread_id}.ndjson" or fname == f"{sha256_hex}.ndjson" or fname.startswith(f"{sha256_hex}."):
                    fp = os.path.join(sessions_dir, fname)
                    if not os.path.islink(fp):
                        try:
                            if stat.S_ISREG(os.lstat(fp).st_mode):
                                os.remove(fp)
                        except OSError:
                            pass
        except OSError:
            pass

    _remove_thread_from_index(thread_id)
    return {"status": "deleted", "thread_id": thread_id}


@app.patch("/api/threads/{thread_id}")
async def rename_thread(thread_id: str, payload: RenameThreadRequest, request: Request, session_id: str = Depends(get_current_session)):
    verify_security_headers(request, active_csrf_token, session_id)
    if not THREAD_ID_REGEX.match(thread_id):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid thread_id format")
    if not validate_text_bytes(payload.title.encode("utf-8")) or any(c in payload.title for c in ("\n", "\r")):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid control character in title")

    rc, _, stderr = await _run_core_cmd(
        ["--rename-thread", thread_id, "--title", payload.title],
        include_vault_ctx=False,
        timeout=15.0
    )
    if rc == 17:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Security policy rejected thread rename")
    if rc != 0:
        err_msg = stderr.decode("utf-8", errors="replace").strip() or "Failed to rename thread"
        raise HTTPException(status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail=err_msg[:512])

    return {"status": "renamed", "thread_id": thread_id, "title": payload.title}


@app.post("/api/chat")
async def create_chat_job(
    request: Request,
    idempotency_key: Optional[str] = Header(None, alias="Idempotency-Key"),
    session_id: str = Depends(get_current_session)
):
    verify_security_headers(request, active_csrf_token, session_id)

    if idempotency_key is not None:
        if len(idempotency_key) > 256 or any(ord(c) < 32 or ord(c) == 127 for c in idempotency_key):
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid Idempotency-Key")

    active_count = sum(
        1 for j in jobs_registry.values()
        if j.state in (JobState.CREATED, JobState.STARTING, JobState.RUNNING, JobState.STREAMING, JobState.CANCEL_REQUESTED)
    )
    if active_count >= MAX_CONCURRENT_JOBS:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Too many concurrent jobs running"
        )

    content_type = request.headers.get("content-type", "").lower()
    if "application/x-www-form-urlencoded" in content_type or "multipart/form-data" in content_type:
        cl = request.headers.get("content-length")
        if cl and (not cl.isdigit() or int(cl) > MAX_REQUEST_BODY_BYTES):
            raise HTTPException(
                status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                detail="Request body exceeds maximum allowed size"
            )
        form_data = await request.form()
        raw_attachments = form_data.getlist("attachments") if hasattr(form_data, "getlist") else []
        try:
            payload = ChatRequest(
                thread_id=str(form_data.get("thread_id", "default") or "default"),
                prompt=str(form_data.get("prompt", "")),
                stream=str(form_data.get("stream", "true")).lower() in ("true", "1", "yes"),
                thread_window=_safe_int(form_data.get("thread_window"), 10) if form_data.get("thread_window") is not None else 10,
                provider=str(form_data.get("provider")) if form_data.get("provider") else None,
                model=str(form_data.get("model")) if form_data.get("model") else None,
                temperature=_safe_float(form_data.get("temperature")),
                max_tokens=_safe_int(form_data.get("max_tokens")),
                system_prompt=str(form_data.get("system_prompt")) if form_data.get("system_prompt") else None,
                target_bytes=_safe_int(form_data.get("target_bytes")),
                template=str(form_data.get("template")) if form_data.get("template") else None,
                attachments=[str(a) for a in raw_attachments if a],
                validate_sml=str(form_data.get("validate_sml", "false")).lower() in ("true", "1", "yes"),
                sanitize_output=str(form_data.get("sanitize_output", "true")).lower() in ("true", "1", "yes")
            )
        except Exception as e:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail=f"Invalid form payload: {str(e)}"
            )
    else:
        try:
            body_bytes = await _read_limited_body(request, MAX_REQUEST_BODY_BYTES)
            payload_dict = json.loads(body_bytes.decode("utf-8"))
            if not isinstance(payload_dict, dict):
                raise ValueError("JSON body must be an object")
            payload = ChatRequest(**payload_dict)
        except HTTPException:
            raise
        except Exception as e:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail=f"Invalid JSON payload: {str(e)}"
            )

    if not THREAD_ID_REGEX.match(payload.thread_id):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid thread_id format")
    validated_provider = _validate_provider_arg(payload.provider, allow_none=True)
    validated_model = _validate_model_arg(payload.model)
    validated_template = _validate_template_arg(payload.template)
    if payload.temperature is not None and not math.isfinite(payload.temperature):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid temperature value")

    verified_attachments: List[str] = []
    if payload.attachments:
        if len(payload.attachments) > MAX_ATTACHMENTS:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Too many attachments (max {MAX_ATTACHMENTS})"
            )
        upload_dir = os.path.join(config.BASH4LLM_TMPDIR, "gui_uploads")
        total_att_bytes = 0
        for att_path in payload.attachments:
            try:
                att_real = resolve_verified_attachment_path(att_path, upload_dir, MAX_UPLOAD_BYTES)
                total_att_bytes += os.lstat(att_real).st_size
            except PermissionError as exc:
                raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail=f"Attachment rejected: {exc}")
            except ValueError as exc:
                raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=f"Attachment rejected: {exc}")
            if total_att_bytes > MAX_UPLOAD_BYTES:
                raise HTTPException(
                    status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                    detail=f"Combined attachments exceed {MAX_UPLOAD_BYTES} bytes"
                )
            verified_attachments.append(att_real)

    core_path = _safe_core_script_path()
    _save_thread_to_index(payload.thread_id)

    payload_dict = payload.model_dump() if hasattr(payload, "model_dump") else payload.dict()
    payload_dict["provider"] = validated_provider
    payload_dict["model"] = validated_model
    payload_dict["template"] = validated_template
    payload_dict["attachments"] = verified_attachments
    payload_json = json.dumps(payload_dict, sort_keys=True)
    fingerprint = hashlib.sha256(payload_json.encode("utf-8")).hexdigest()

    if idempotency_key:
        idem_key = (session_id, idempotency_key)
        if idem_key in idempotency_store:
            existing_job = idempotency_store[idem_key]
            if existing_job.request_fingerprint == fingerprint:
                return JSONResponse(
                    status_code=status.HTTP_202_ACCEPTED,
                    content={"job_id": existing_job.job_id, "state": existing_job.state.value}
                )
            else:
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail="Idempotency key mismatch with different payload fingerprint"
                )

    job = Job(
        owner_session_id=session_id,
        idempotency_key=idempotency_key,
        request_fingerprint=fingerprint,
        thread_id=payload.thread_id,
        prompt=payload.prompt,
        thread_window=payload.thread_window,
        stream=payload.stream,
        provider=validated_provider,
        model=validated_model,
        temperature=payload.temperature,
        max_tokens=payload.max_tokens,
        system_prompt=payload.system_prompt,
        target_bytes=payload.target_bytes,
        template=validated_template,
        attachments=verified_attachments,
        validate_sml=payload.validate_sml,
        sanitize_output=payload.sanitize_output
    )

    jobs_registry[job.job_id] = job
    sse_queue: asyncio.Queue = asyncio.Queue()
    job_queues[job.job_id] = sse_queue

    if idempotency_key and len(idempotency_store) < 500:
        idempotency_store[(session_id, idempotency_key)] = job

    sanitized_env = get_canonical_env(include_vault_ctx=True)

    asyncio.create_task(
        execute_job_subprocess(
            job=job,
            core_script_path=core_path,
            sanitized_env=sanitized_env,
            runtime_dir=config.BASH4LLM_TMPDIR,
            sse_queue=sse_queue
        )
    )

    return JSONResponse(
        status_code=status.HTTP_202_ACCEPTED,
        content={"job_id": job.job_id, "state": job.state.value}
    )


def _job_belongs_to_session(job: Optional[Job], session_id: str) -> bool:
    if not job or not job.owner_session_id or not session_id:
        return False
    return secrets.compare_digest(job.owner_session_id.encode("utf-8"), session_id.encode("utf-8"))


@app.get("/api/jobs/{job_id}")
async def get_job_status(job_id: str, request: Request, session_id: str = Depends(get_current_session)):
    verify_security_headers(request, active_csrf_token, session_id)
    job = jobs_registry.get(job_id)
    if not _job_belongs_to_session(job, session_id):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Job not found")

    return {
        "job_id": job.job_id,
        "state": job.state.value,
        "thread_id": job.thread_id,
        "response_text": job.prompt_response if not job.stream else None,
        "core_error_code": job.core_error_code,
        "core_error_reason": job.core_error_reason
    }


@app.post("/api/jobs/{job_id}/cancel")
async def cancel_job(job_id: str, request: Request, session_id: str = Depends(get_current_session)):
    verify_security_headers(request, active_csrf_token, session_id)
    job = jobs_registry.get(job_id)
    if not _job_belongs_to_session(job, session_id):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Job not found")

    cancelled = await cancel_job_process(job)
    return {"status": "cancel_requested", "job_id": job_id, "success": cancelled}


@app.get("/api/stream/{job_id}")
async def stream_job_tokens(job_id: str, request: Request, session_id: str = Depends(get_current_session)):
    verify_security_headers(request, active_csrf_token, session_id)
    job = jobs_registry.get(job_id)
    if not _job_belongs_to_session(job, session_id):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Job not found")

    sse_queue = job_queues.get(job_id)
    if not sse_queue:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Stream queue unavailable")

    async def event_generator():
        try:
            while True:
                try:
                    event = await asyncio.wait_for(sse_queue.get(), timeout=15.0)
                    yield f"id: {event['id']}\nevent: {event['event']}\ndata: {event['data']}\n\n"
                    if event['event'] == 'done':
                        break
                except asyncio.TimeoutError:
                    if sse_queue.empty() and job.state in (JobState.COMPLETED, JobState.FAILED, JobState.CANCELLED):
                        done_payload = json.dumps({
                            "job_id": job.job_id,
                            "state": job.state.value,
                            "error_code": job.core_error_code,
                            "error_reason": job.core_error_reason
                        })
                        yield f"id: {job.sse_sequence + 1}\nevent: done\ndata: {done_payload}\n\n"
                        break
                    yield ": heartbeat\n\n"
        finally:
            job_queues.pop(job_id, None)

    return StreamingResponse(event_generator(), media_type="text/event-stream")


def _launch_browser_async(url: str, port: int) -> None:
    """
    Opportunistic browser launcher worker.
    Executes a deterministic readiness probe on the loopback socket before dispatching
    a non-blocking platform-specific launcher. Never blocks server execution or logs credentials.
    """
    # 1. Respect explicit configuration opt-out
    no_browser_env = os.environ.get("BASH4LLM_GUI_NO_BROWSER", "").strip().lower()
    if no_browser_env in ("1", "true", "yes"):
        return

    # 2. Opportunistic socket readiness probe with monotonic clock and clamped timeout (max 3.0s)
    deadline = time.monotonic() + 3.0
    is_ready = False
    while True:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            break
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=min(0.1, remaining)):
                is_ready = True
                break
        except OSError:
            time.sleep(0.05)

    if not is_ready:
        return

    # 3. Explicit deterministic platform dispatcher
    cmd: Optional[List[str]] = None

    is_android = os.environ.get("BASH4LLM_PLAT_ANDROID") == "1" or IS_TERMUX
    is_wsl = os.environ.get("BASH4LLM_PLAT_WSL") == "1"
    if not is_wsl and sys.platform.startswith("linux"):
        try:
            if os.path.exists("/proc/version"):
                with open("/proc/version", "r", encoding="utf-8") as f:
                    if "microsoft" in f.read().lower():
                        is_wsl = True
        except OSError:
            pass

    is_macos = os.environ.get("BASH4LLM_PLAT_MACOS") == "1" or sys.platform == "darwin"
    is_cygwin = os.environ.get("BASH4LLM_PLAT_CYGWIN") == "1" or sys.platform == "cygwin"
    is_bsd = os.environ.get("BASH4LLM_PLAT_BSD") == "1" or "bsd" in sys.platform
    is_linux = os.environ.get("BASH4LLM_PLAT_LINUX") == "1" or sys.platform.startswith("linux")

    if is_android:
        bin_path = shutil.which("termux-open-url")
        if bin_path:
            cmd = [bin_path, url]
    elif is_wsl:
        wslview = shutil.which("wslview")
        if wslview:
            cmd = [wslview, url]
        else:
            powershell = shutil.which("powershell.exe")
            if powershell:
                # Pass URL strictly as positional parameter $args[0] without script interpolation
                cmd = [powershell, "-NoProfile", "-NonInteractive", "-Command", "& { Start-Process $args[0] }", url]
    elif is_macos:
        open_bin = shutil.which("open") or shutil.which("/usr/bin/open")
        if open_bin:
            cmd = [open_bin, url]
    elif is_cygwin:
        cygstart = shutil.which("cygstart")
        if cygstart:
            cmd = [cygstart, url]
    elif is_linux or is_bsd:
        # Heuristic check for headless or SSH sessions lacking a local display server
        is_remote_headless = bool(
            (os.environ.get("SSH_CONNECTION") or os.environ.get("SSH_CLIENT")) and
            not (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY"))
        )
        if not is_remote_headless:
            xdg_open = shutil.which("xdg-open")
            if xdg_open:
                cmd = [xdg_open, url]

    if not cmd:
        return

    # 4. Detached process spawn with stream suppression and POSIX session isolation
    try:
        popen_kwargs: Dict[str, Any] = {
            "stdin": subprocess.DEVNULL,
            "stdout": subprocess.DEVNULL,
            "stderr": subprocess.DEVNULL,
            "close_fds": True,
        }
        if os.name == "posix":
            popen_kwargs["start_new_session"] = True

        subprocess.Popen(cmd, **popen_kwargs)
    except OSError:
        # Suppress launcher failure silently without leaking URL or token to output streams
        pass


if __name__ == "__main__":
    os.umask(0o077)
    runtime_tmp = validate_runtime_tmpdir(config.BASH4LLM_TMPDIR, config.BASH4LLM_DIR)

    lock_path = os.path.join(runtime_tmp, "gui_adapter.lock")
    if not acquire_single_instance_lock(lock_path):
        print("FATAL: Another instance of bash4llm GUI adapter is already running.", file=sys.stderr)
        sys.exit(15)

    port = find_available_loopback_port(start_port=19970)
    auth_url = f"http://127.0.0.1:{port}/auth?one_time_token={active_one_time_token}"

    print("=" * 40)
    print(" Bash4LLM WebApp GUI Adapter running at:")
    print(f" http://127.0.0.1:{port}/")
    print(" One-Time Auth URL (Copy to Browser):\n")
    print(f" {auth_url}\n")
    print("=" * 40)

    threading.Thread(target=_launch_browser_async, args=(auth_url, port), daemon=True).start()
    uvicorn.run(app, host="127.0.0.1", port=port, log_level="warning", access_log=False)
