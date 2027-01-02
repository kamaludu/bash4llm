#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# ======================================
# Bash4LLM⁺ — Bash-first wrapper for the LLM
# File: extras/gui-py/ipc.py
# Component: Async Subprocess Execution, Deadlock Prevention & SSE Reader for bash4llm⁺
# Copyright (C) 2026 Cristian Evangelisti
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# ======================================

import asyncio
import codecs
import gzip
import hashlib
import json
import os
import re
import shutil
import signal
import stat
import sys
import tempfile
import time
from typing import Dict, Any, List, Optional, Tuple

from models import Job, JobState, TerminationCause
from security import (
    MAX_ATTACHMENTS,
    MAX_REQUEST_BODY_BYTES,
    MAX_RESPONSE_BYTES,
    MAX_UPLOAD_BYTES,
    MODEL_NAME_REGEX,
    PROVIDER_NAME_REGEX,
    TEMPLATE_NAME_REGEX,
    THREAD_ID_REGEX,
    VAULT_PROVIDER_REGEX,
    is_path_no_symlinks,
    read_safe_bytes,
    resolve_verified_attachment_path,
    validate_text_bytes,
    verify_safe_regular_file,
)

_SAFE_IPC_ENV_KEYS = (
    "PATH", "HOME", "TMPDIR", "USER", "LOGNAME", "SHELL", "TERM", "NO_COLOR", "TZ",
    "LANG", "LC_ALL", "LC_CTYPE", "LC_MESSAGES", "LC_NUMERIC", "LC_TIME",
    "PREFIX", "ANDROID_DATA", "ANDROID_ROOT", "TERMUX_VERSION",
    "SSL_CERT_FILE", "SSL_CERT_DIR", "CURL_CA_BUNDLE", "REQUESTS_CA_BUNDLE",
)


def _build_ipc_bash_env(
    bash4llm_dir: str,
    tmp_dir: str,
    config_dir: str,
    history_dir: str,
    extras_dir: str,
    vault_enabled: bool
) -> Dict[str, str]:
    """Minimal allowlisted environment for Core-verified Bash IPC calls (zero ambient secrets)."""
    env: Dict[str, str] = {}
    for k in _SAFE_IPC_ENV_KEYS:
        if k in os.environ:
            env[k] = os.environ[k]
    env["BASH4LLM_DIR"] = bash4llm_dir
    env["BASH4LLM_TMPDIR"] = tmp_dir
    env["BASH4LLM_CONFIG_DIR"] = config_dir
    env["BASH4LLM_HISTORY_DIR"] = history_dir
    env["BASH4LLM_EXTRAS_DIR"] = extras_dir
    env["BASH4LLM_VAULT_ENABLED"] = "1" if vault_enabled else "0"
    env["BASH4LLM_SOURCE_ONLY"] = "1"
    env["DRY_RUN"] = "0"
    env["DEBUG"] = "0"
    return env


async def _run_bash_ipc(
    bash_code: str,
    args: List[str],
    env: Dict[str, str],
    stdin_bytes: bytes = b"",
    timeout: float = 30.0
) -> Tuple[int, bytes, bytes]:
    bash_bin = shutil.which("bash") or "bash"
    popen_kwargs: Dict[str, Any] = {
        "stdin": asyncio.subprocess.PIPE,
        "stdout": asyncio.subprocess.PIPE,
        "stderr": asyncio.subprocess.PIPE,
        "env": env,
    }
    if os.name == "posix":
        popen_kwargs["start_new_session"] = True

    proc = await asyncio.create_subprocess_exec(bash_bin, "-c", bash_code, "--", *args, **popen_kwargs)
    try:
        stdout, stderr = await asyncio.wait_for(proc.communicate(input=stdin_bytes), timeout=timeout)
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
        return 124, b"", b"IPC timeout"


def _fail_job_sync(job: Job, sse_queue: asyncio.Queue, code: int, reason: str) -> None:
    job.state = JobState.FAILED
    job.termination_cause = TerminationCause.CORE_EXIT
    job.core_error_code = code
    job.core_error_reason = reason[:1024]
    job.completed_at = time.time()


def _matches_thread_segment(fname: str, sha256_hex: str, thread_id: str, allow_gz: bool = False) -> bool:
    ext_pat = r"\.ndjson(?:\.gz)?" if allow_gz else r"\.ndjson"
    if fname == f"{sha256_hex}.ndjson":
        return True
    if fname.startswith(f"{sha256_hex}.") and (
        fname.endswith(".ndjson") or (allow_gz and fname.endswith(".ndjson.gz"))
    ):
        return True
    if fname == f"{thread_id}.ndjson":
        return True
    if re.fullmatch(rf"{re.escape(thread_id)}\.[0-9]+{ext_pat}", fname):
        return True
    return False


def append_assistant_history_ndjson(
    history_dir: str,
    thread_id: str,
    content: str,
    model: Optional[str] = None
) -> None:
    """
    Fallback writer for history/threads/<sha256>.ndjson only (never creates history/sessions/).
    Enforces symlink checks, O_NOFOLLOW, fstat, 0600 permissions, and bounded tail deduplication.
    """
    if not THREAD_ID_REGEX.match(thread_id) or not content or not content.strip():
        return

    sha256_hex = hashlib.sha256(thread_id.encode("utf-8")).hexdigest()
    threads_dir = os.path.join(history_dir, "threads")
    if not is_path_no_symlinks(threads_dir, allow_nonexistent=True):
        return
    if not os.path.exists(threads_dir):
        os.makedirs(threads_dir, mode=0o700, exist_ok=True)
    if not is_path_no_symlinks(threads_dir, allow_nonexistent=False) or not os.path.isdir(threads_dir):
        return

    target_file = os.path.join(threads_dir, f"{sha256_hex}.ndjson")
    if not is_path_no_symlinks(target_file, allow_nonexistent=True):
        return
    if os.path.islink(target_file) or (os.path.exists(target_file) and not os.path.isfile(target_file)):
        return

    nofollow = getattr(os, "O_NOFOLLOW", 0)
    content_cmp = content.rstrip("\r\n")
    already_appended = False

    if os.path.exists(target_file):
        try:
            rfd = os.open(target_file, os.O_RDONLY | nofollow)
            try:
                st = os.fstat(rfd)
                if not stat.S_ISREG(st.st_mode):
                    return
                if sys.platform != "win32" and (
                    st.st_uid != os.geteuid() or (st.st_mode & 0o022) != 0 or st.st_nlink != 1
                ):
                    return
                if st.st_size > 0:
                    tail_cap = min(max(65536, len(content.encode("utf-8")) + 8192), MAX_RESPONSE_BYTES)
                    if st.st_size > tail_cap:
                        os.lseek(rfd, st.st_size - tail_cap, os.SEEK_SET)
                    bufs: List[bytes] = []
                    remaining = tail_cap
                    while remaining > 0:
                        chunk = os.read(rfd, min(65536, remaining))
                        if not chunk:
                            break
                        bufs.append(chunk)
                        remaining -= len(chunk)
                    tail_lines = [ln.strip() for ln in b"".join(bufs).decode("utf-8", errors="replace").splitlines() if ln.strip()]
                    if tail_lines:
                        last_obj = json.loads(tail_lines[-1])
                        if (
                            isinstance(last_obj, dict)
                            and last_obj.get("role") == "assistant"
                            and isinstance(last_obj.get("content"), str)
                            and last_obj["content"].rstrip("\r\n") == content_cmp
                        ):
                            already_appended = True
            finally:
                os.close(rfd)
        except Exception:
            return

    if already_appended:
        return

    ts = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    content_hash = hashlib.sha256(f"assistant|{content}".encode("utf-8")).hexdigest()
    record = {
        "ts": ts,
        "role": "assistant",
        "content": content,
        "hash": content_hash,
        "schema_version": "1",
        "meta": {
            "source": "provider",
            "model": model or "unknown",
            "id": ""
        }
    }
    line_bytes = (json.dumps(record, separators=(",", ":")) + "\n").encode("utf-8")

    try:
        wfd = os.open(target_file, os.O_WRONLY | os.O_CREAT | os.O_APPEND | nofollow, 0o600)
        try:
            st = os.fstat(wfd)
            if not stat.S_ISREG(st.st_mode):
                return
            if sys.platform != "win32":
                if st.st_uid != os.geteuid() or st.st_nlink != 1:
                    return
                os.fchmod(wfd, 0o600)
            view = memoryview(line_bytes)
            written = 0
            while written < len(line_bytes):
                n = os.write(wfd, view[written:])
                if n <= 0:
                    break
                written += n
        finally:
            os.close(wfd)
    except Exception:
        pass


async def execute_job_subprocess(
    job: Job,
    core_script_path: str,
    sanitized_env: Dict[str, str],
    runtime_dir: str,
    sse_queue: asyncio.Queue
) -> None:
    """
    Asynchronously invokes bash4llm core without shell=True.
    Validates all CLI parameters and confines attachments to gui_uploads/.
    Combines attachments + prompt into a single 0600 temp file so Core never drops the prompt.
    """
    combined_input_file: Optional[str] = None
    process = None
    stderr_lines: List[str] = []

    try:
        if not THREAD_ID_REGEX.match(job.thread_id or ""):
            _fail_job_sync(job, sse_queue, 17, "Invalid thread_id rejected")
            return
        safe_thread_id = job.thread_id

        if job.provider is not None:
            if not PROVIDER_NAME_REGEX.match(job.provider) or job.provider == "list":
                _fail_job_sync(job, sse_queue, 17, "Invalid provider identifier rejected")
                return
        if job.model is not None and job.model.lower() != "default":
            if not MODEL_NAME_REGEX.match(job.model):
                _fail_job_sync(job, sse_queue, 17, "Invalid model identifier rejected")
                return
        if job.template is not None:
            if not TEMPLATE_NAME_REGEX.match(job.template):
                _fail_job_sync(job, sse_queue, 17, "Invalid template name rejected")
                return
        if not is_path_no_symlinks(core_script_path, allow_nonexistent=False) or not os.path.isfile(core_script_path):
            _fail_job_sync(job, sse_queue, 17, "Core script path failed security check")
            return

        bash_bin = shutil.which("bash") or "bash"
        cmd = [
            bash_bin,
            core_script_path,
            "--thread", safe_thread_id,
            "--thread-window", str(job.thread_window),
            "--json-diagnostics"
        ]

        if job.stream:
            cmd.append("--stream")
        if job.provider:
            cmd.extend(["--provider", job.provider])
        if job.model and job.model.lower() != "default":
            cmd.extend(["--model", job.model])
        if job.system_prompt:
            cmd.extend(["--system", job.system_prompt])
        if job.temperature is not None:
            temp_str = f"{job.temperature:.6f}".rstrip("0").rstrip(".") or "0"
            cmd.extend(["--temperature", temp_str])
        if job.max_tokens is not None:
            cmd.extend(["--max", str(job.max_tokens)])
        if job.template:
            cmd.extend(["--template", job.template])
        if job.validate_sml:
            cmd.append("--validate-sml")
        if job.sanitize_output:
            cmd.append("--sanitize")

        stdin_payload = (job.prompt or "").encode("utf-8")
        if stdin_payload and not validate_text_bytes(stdin_payload):
            _fail_job_sync(job, sse_queue, 17, "Prompt rejected: invalid UTF-8 or forbidden control/bidi bytes")
            return
        if job.system_prompt and not validate_text_bytes(job.system_prompt.encode("utf-8")):
            _fail_job_sync(job, sse_queue, 17, "System prompt rejected: invalid UTF-8 or forbidden control/bidi bytes")
            return

        if job.attachments:
            if len(job.attachments) > MAX_ATTACHMENTS:
                _fail_job_sync(job, sse_queue, 15, f"Too many attachments (max {MAX_ATTACHMENTS})")
                return
            upload_dir = os.path.join(runtime_dir, "gui_uploads")
            parts: List[str] = []
            total_att_bytes = 0
            for att_path in job.attachments:
                try:
                    att_real = resolve_verified_attachment_path(att_path, upload_dir, MAX_UPLOAD_BYTES)
                    raw = read_safe_bytes(att_real, MAX_UPLOAD_BYTES, check_nlink=True)
                except PermissionError as exc:
                    _fail_job_sync(job, sse_queue, 17, f"Attachment rejected: {exc}")
                    return
                except ValueError as exc:
                    _fail_job_sync(job, sse_queue, 15, f"Attachment rejected: {exc}")
                    return
                if not validate_text_bytes(raw):
                    _fail_job_sync(job, sse_queue, 17, "Attachment rejected: binary, invalid UTF-8, or forbidden control/bidi bytes")
                    return
                total_att_bytes += len(raw)
                if total_att_bytes > MAX_UPLOAD_BYTES:
                    _fail_job_sync(job, sse_queue, 15, f"Combined attachments exceed {MAX_UPLOAD_BYTES} bytes")
                    return
                display_name = os.path.basename(att_real)[17:]
                parts.append(f"--- FILE: {display_name} ---\n\n{raw.decode('utf-8', errors='strict')}")

            if job.prompt:
                if not validate_text_bytes(stdin_payload):
                    _fail_job_sync(job, sse_queue, 17, "Prompt rejected: invalid UTF-8 or forbidden control/bidi bytes")
                    return
                parts.append(job.prompt)

            combined_bytes = "\n\n".join(parts).encode("utf-8")
            if len(combined_bytes) > MAX_UPLOAD_BYTES:
                _fail_job_sync(job, sse_queue, 15, f"Combined input exceeds {MAX_UPLOAD_BYTES} bytes")
                return

            fd, combined_input_file = tempfile.mkstemp(prefix=".gui_combined_", dir=runtime_dir)
            try:
                if sys.platform != "win32":
                    os.fchmod(fd, 0o600)
                with os.fdopen(fd, "wb") as f:
                    fd = -1
                    f.write(combined_bytes)
                    f.flush()
            finally:
                if fd != -1:
                    try:
                        os.close(fd)
                    except OSError:
                        pass

            cmd.extend(["-f", combined_input_file])
            stdin_payload = b""

        env = dict(sanitized_env)
        env.pop("RUN_TMPDIR", None)
        env["BASH4LLM_SESSION_ENGINE"] = "on"
        if job.target_bytes is not None:
            env["BASH4LLM_SESSION_TARGET_BYTES"] = str(job.target_bytes)
        env["SANITIZE_OUTPUT"] = "1" if job.sanitize_output else "0"

        job.state = JobState.STARTING
        job.started_at = time.time()

        popen_kwargs: Dict[str, Any] = {
            "stdin": asyncio.subprocess.PIPE,
            "stdout": asyncio.subprocess.PIPE,
            "stderr": asyncio.subprocess.PIPE,
            "env": env,
            "cwd": runtime_dir,
        }
        if os.name == "posix":
            popen_kwargs["start_new_session"] = True

        process = await asyncio.create_subprocess_exec(*cmd, **popen_kwargs)
        job.process_pid = process.pid
        if os.name == "posix":
            job.process_group_id = process.pid
        job.state = JobState.RUNNING

        async def stdin_writer():
            try:
                if process and process.stdin:
                    if stdin_payload:
                        process.stdin.write(stdin_payload)
                        await process.stdin.drain()
                    process.stdin.close()
                    try:
                        await process.stdin.wait_closed()
                    except Exception:
                        pass
            except (BrokenPipeError, ConnectionResetError, OSError):
                pass

        out_chunks: List[str] = []

        async def stdout_reader():
            if not process or not process.stdout:
                return
            decoder = codecs.getincrementaldecoder("utf-8")(errors="replace")
            total_out_bytes = 0
            truncated = False
            while chunk := await process.stdout.read(1024):
                total_out_bytes += len(chunk)
                if total_out_bytes > MAX_RESPONSE_BYTES:
                    if not truncated:
                        truncated = True
                        job.core_error_code = 15
                        job.core_error_reason = f"Output exceeded {MAX_RESPONSE_BYTES} bytes limit"
                        try:
                            if os.name == "posix" and job.process_group_id:
                                os.killpg(job.process_group_id, signal.SIGTERM)
                            else:
                                process.terminate()
                        except OSError:
                            pass
                    continue
                segment = decoder.decode(chunk, final=False)
                if segment:
                    out_chunks.append(segment)
                    job.sse_sequence += 1
                    await sse_queue.put({
                        "id": job.sse_sequence,
                        "event": "token",
                        "data": json.dumps({"delta": segment})
                    })
            if not truncated:
                tail = decoder.decode(b"", final=True)
                if tail:
                    out_chunks.append(tail)
                    job.sse_sequence += 1
                    await sse_queue.put({
                        "id": job.sse_sequence,
                        "event": "token",
                        "data": json.dumps({"delta": tail})
                    })

        async def stderr_reader():
            if not process or not process.stderr:
                return
            async for line in process.stderr:
                line_str = line.decode("utf-8", errors="replace").strip()
                if not line_str:
                    continue
                if len(stderr_lines) >= 200:
                    stderr_lines.pop(0)
                stderr_lines.append(line_str[:1024])
                if "{" in line_str and "}" in line_str:
                    try:
                        start_idx = line_str.find("{")
                        end_idx = line_str.rfind("}") + 1
                        diag = json.loads(line_str[start_idx:end_idx])
                        if isinstance(diag, dict) and diag.get("bash4llm_status") == "ERROR":
                            code_val = diag.get("code")
                            if isinstance(code_val, int):
                                job.core_error_code = code_val
                            msg = diag.get("message")
                            reason = diag.get("reason")
                            chosen = msg if msg else reason
                            if chosen is not None:
                                job.core_error_reason = str(chosen)[:1024]
                    except Exception:
                        pass

        await asyncio.gather(stdin_writer(), stdout_reader(), stderr_reader(), process.wait())
        job.prompt_response = "".join(out_chunks)

        job.exit_code = process.returncode

        if job.termination_requested or job.state == JobState.CANCEL_REQUESTED:
            job.state = JobState.CANCELLED
            if job.termination_cause is None:
                job.termination_cause = TerminationCause.SIGTERM
        elif process.returncode == 0 and job.core_error_code is None:
            job.state = JobState.COMPLETED
            job.termination_cause = TerminationCause.NATURAL
            if job.prompt_response and job.prompt_response.strip():
                history_dir = env.get("BASH4LLM_HISTORY_DIR")
                if history_dir:
                    append_assistant_history_ndjson(
                        history_dir=history_dir,
                        thread_id=safe_thread_id,
                        content=job.prompt_response,
                        model=job.model
                    )
        else:
            job.state = JobState.FAILED
            job.termination_cause = TerminationCause.CORE_EXIT
            if job.core_error_code == 10:
                job.core_error_reason = "Vault is locked or API key missing. Please unlock the Vault or save an API key."
            elif job.core_error_code == 17 and not job.core_error_reason:
                job.core_error_reason = "Request rejected by security policy (code 17)."
            elif not job.core_error_reason and stderr_lines:
                error_candidates = [ln for ln in stderr_lines if "ERROR:" in ln or "FATAL:" in ln]
                job.core_error_reason = (error_candidates[-1] if error_candidates else stderr_lines[-1])[:1024]

    except Exception as exc:
        job.state = JobState.FAILED
        job.termination_cause = TerminationCause.UNKNOWN
        job.core_error_reason = str(exc)[:1024]
    finally:
        if process and process.returncode is None:
            try:
                if os.name == "posix" and job.process_group_id:
                    os.killpg(job.process_group_id, signal.SIGTERM)
                else:
                    process.terminate()
                await asyncio.wait_for(process.wait(), timeout=3.0)
            except Exception:
                try:
                    if os.name == "posix" and job.process_group_id:
                        os.killpg(job.process_group_id, signal.SIGKILL)
                    else:
                        process.kill()
                except Exception:
                    pass
        if combined_input_file and not os.path.islink(combined_input_file):
            try:
                os.remove(combined_input_file)
            except OSError:
                pass

        job.completed_at = time.time()
        await sse_queue.put({
            "id": job.sse_sequence + 1,
            "event": "done",
            "data": json.dumps({
                "job_id": job.job_id,
                "state": job.state.value,
                "error_code": job.core_error_code,
                "error_reason": job.core_error_reason
            })
        })


async def cancel_job_process(job: Job) -> bool:
    if not job.process_pid or job.state in (JobState.COMPLETED, JobState.FAILED, JobState.CANCELLED):
        return False

    job.state = JobState.CANCEL_REQUESTED
    job.termination_requested = True
    job.cancel_requested_at = time.time()

    try:
        if sys.platform == "win32":
            proc = await asyncio.create_subprocess_exec(
                "taskkill", "/F", "/T", "/PID", str(job.process_pid),
                stdout=asyncio.subprocess.DEVNULL,
                stderr=asyncio.subprocess.DEVNULL
            )
            await proc.wait()
            job.termination_cause = TerminationCause.SIGKILL
        else:
            def _send(sig: int) -> None:
                if job.process_group_id:
                    try:
                        os.killpg(job.process_group_id, sig)
                        return
                    except ProcessLookupError:
                        raise
                    except OSError:
                        pass
                os.kill(job.process_pid, sig)

            _send(signal.SIGTERM)
            job.termination_cause = TerminationCause.SIGTERM

            for _ in range(50):
                await asyncio.sleep(0.1)
                if job.state == JobState.CANCELLED:
                    return True

            try:
                _send(signal.SIGKILL)
                job.termination_cause = TerminationCause.SIGKILL
            except ProcessLookupError:
                pass
        return True
    except ProcessLookupError:
        job.state = JobState.CANCELLED
        return True
    except Exception as exc:
        job.core_error_reason = f"Cancellation failed: {exc}"[:1024]
        return False


def read_thread_history_ndjson(history_dir: str, thread_id: str) -> List[Dict[str, Any]]:
    """
    Reads thread history from history/threads (and legacy history/sessions read-only).
    Enforces symlink checks, O_NOFOLLOW, exact segment matching, and total byte cap.
    """
    if not THREAD_ID_REGEX.match(thread_id):
        return []

    sha256_hex = hashlib.sha256(thread_id.encode("utf-8")).hexdigest()
    candidate_dirs = [
        os.path.join(history_dir, "threads"),
        os.path.join(history_dir, "sessions"),
    ]

    files_to_read: List[str] = []
    for d in candidate_dirs:
        if not is_path_no_symlinks(d, allow_nonexistent=False) or not os.path.isdir(d):
            continue
        try:
            entries = sorted(os.listdir(d))
        except OSError:
            continue
        base_matches = []
        seg_matches: List[Tuple[int, str]] = []
        for fname in entries:
            if not _matches_thread_segment(fname, sha256_hex, thread_id, allow_gz=True):
                continue
            full_p = os.path.join(d, fname)
            if not verify_safe_regular_file(full_p, check_nlink=True):
                continue
            if fname in (f"{sha256_hex}.ndjson", f"{thread_id}.ndjson"):
                base_matches.append(full_p)
            else:
                stem = fname[len(sha256_hex) + 1 :] if fname.startswith(f"{sha256_hex}.") else fname[len(thread_id) + 1 :]
                idx_s = stem[:-10] if stem.endswith(".ndjson.gz") else stem[:-7]
                seg_idx = int(idx_s) if idx_s.isdigit() else 0
                seg_matches.append((seg_idx, full_p))
        seg_matches.sort(key=lambda item: item[0])
        files_to_read.extend([p for _, p in seg_matches] + base_matches)
        if files_to_read:
            break

    if not files_to_read:
        return []

    messages: List[Dict[str, Any]] = []
    total_read = 0
    for file_path in files_to_read:
        remaining = MAX_RESPONSE_BYTES - total_read
        if remaining <= 0:
            break
        try:
            if file_path.endswith(".gz"):
                if not is_path_no_symlinks(file_path, allow_nonexistent=False):
                    continue
                rfd = os.open(file_path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
                try:
                    st = os.fstat(rfd)
                    if not stat.S_ISREG(st.st_mode):
                        continue
                    if sys.platform != "win32" and (
                        st.st_uid != os.geteuid() or (st.st_mode & 0o022) != 0 or (st.st_mode & 0o7000) != 0 or st.st_nlink != 1
                    ):
                        continue
                    with os.fdopen(rfd, "rb") as raw_fh:
                        rfd = -1
                        with gzip.GzipFile(fileobj=raw_fh, mode="rb") as gz_fh:
                            raw = gz_fh.read(remaining + 1)
                            if len(raw) > remaining:
                                raw = raw[:remaining]
                finally:
                    if rfd != -1:
                        os.close(rfd)
            else:
                raw = read_safe_bytes(file_path, remaining, check_nlink=True)
        except Exception:
            continue
        total_read += len(raw)
        for line_str in raw.decode("utf-8", errors="replace").splitlines():
            line_str = line_str.strip()
            if not line_str:
                continue
            try:
                msg_obj = json.loads(line_str)
                if isinstance(msg_obj, dict):
                    role = msg_obj.get("role")
                    content = msg_obj.get("content")
                    if role is not None and content is not None:
                        messages.append({"role": role, "content": content})
                    else:
                        messages.append(msg_obj)
            except Exception:
                continue

    return messages


async def get_session_snapshot_ipc(
    extras_dir: str,
    config_dir: str,
    history_dir: str,
    tmp_dir: str,
    thread_id: str,
    core_script_path: Optional[str] = None,
    bash4llm_dir: Optional[str] = None
) -> Dict[str, Any]:
    """
    Executes session_engine_snapshot after Core verify_module_integrity (Ed25519 + SHA-256)
    on a staged copy, or falls back to safe local scan if session-engine.sh is absent.
    Fails closed (_sec_error=True) on rc == 17.
    """
    if not THREAD_ID_REGEX.match(thread_id):
        return {"error": "Invalid thread_id format"}

    sha256_hex = hashlib.sha256(thread_id.encode("utf-8")).hexdigest()
    b4l_dir = bash4llm_dir or os.path.dirname(os.path.abspath(config_dir))
    session_engine_script = os.path.join(extras_dir, "session", "session-engine.sh")

    if os.path.lexists(session_engine_script):
        if not core_script_path or not is_path_no_symlinks(core_script_path, allow_nonexistent=False):
            return {"error": "Core script unavailable for Session Engine integrity check", "_sec_error": True}
        if not is_path_no_symlinks(session_engine_script, allow_nonexistent=False) or not os.path.isfile(session_engine_script):
            return {"error": "Session Engine path failed security check", "_sec_error": True}

        bash_code = """
set -euo pipefail
umask 077
core_script="$1"
extras_dir="$2"
sid="$3"
out_file="$4"
[ -n "$core_script" ] && [ ! -L "$core_script" ] && [ -f "$core_script" ] && [ -r "$core_script" ] || exit 17
BASH4LLM_SOURCE_ONLY=1
BASH4LLM_VAULT_ENABLED=0
# shellcheck source=/dev/null
. "$core_script" >/dev/null || exit $?
se_src="${extras_dir%/}/session/session-engine.sh"
[ -L "$se_src" ] && exit 17
[ -f "$se_src" ] && [ -r "$se_src" ] || exit 1
validate_path_security "$se_src" || exit 17
se_staged="$(_tmpf file "$BASH4LLM_TMPDIR" "staged.se" 2>/dev/null)" || exit 15
trap '[ -n "${se_staged:-}" ] && [ ! -L "$se_staged" ] && rm -f -- "$se_staged" 2>/dev/null || true' EXIT
_safe_copy_regular_file "$se_src" "$se_staged" || exit 17
verify_module_integrity "$se_staged" "vendor" "session/session-engine.sh" || exit 17
bash -n "$se_staged" >/dev/null 2>&1 || exit 17
# shellcheck source=/dev/null
. "$se_staged" >/dev/null || exit 17
rm -f -- "$se_staged" 2>/dev/null || true
se_staged=""
session_engine_snapshot "$sid" "$out_file"
"""
        env = _build_ipc_bash_env(b4l_dir, tmp_dir, config_dir, history_dir, extras_dir, vault_enabled=False)
        for test_sid in (sha256_hex, thread_id):
            snap_dir = tempfile.mkdtemp(prefix="snap_", dir=tmp_dir)
            try:
                if sys.platform != "win32":
                    os.chmod(snap_dir, 0o700)
                out_file = os.path.join(snap_dir, "snapshot.json")
                rc, _, _ = await _run_bash_ipc(
                    bash_code,
                    [core_script_path, extras_dir, test_sid, out_file],
                    env,
                    timeout=20.0
                )
                if rc == 17:
                    return {"error": "Session Engine integrity verification failed", "_sec_error": True}
                if rc == 0 and verify_safe_regular_file(out_file, check_nlink=True):
                    raw = read_safe_bytes(out_file, MAX_REQUEST_BODY_BYTES, check_nlink=True)
                    if raw:
                        data = json.loads(raw.decode("utf-8", errors="strict"))
                        if isinstance(data, dict) and data.get("stats", {}).get("message_count", 0) > 0:
                            return data
            except Exception:
                pass
            finally:
                shutil.rmtree(snap_dir, ignore_errors=True)

    messages = read_thread_history_ndjson(history_dir, thread_id)
    total_size_bytes = 0
    segment_count = 0
    scanned_files = set()
    for d in (os.path.join(history_dir, "threads"), os.path.join(history_dir, "sessions")):
        if not is_path_no_symlinks(d, allow_nonexistent=False) or not os.path.isdir(d):
            continue
        try:
            entries = os.listdir(d)
        except OSError:
            continue
        for fname in entries:
            if not _matches_thread_segment(fname, sha256_hex, thread_id, allow_gz=True):
                continue
            fpath = os.path.join(d, fname)
            if fpath not in scanned_files and verify_safe_regular_file(fpath, check_nlink=True):
                scanned_files.add(fpath)
                segment_count += 1
                try:
                    total_size_bytes += os.lstat(fpath).st_size
                except OSError:
                    pass

    return {
        "session_id": thread_id,
        "stats": {
            "message_count": len(messages),
            "segments": max(segment_count, 1 if messages else 0),
            "total_size_bytes": total_size_bytes
        },
        "last_messages": messages[-50:] if messages else [],
        "summaries": []
    }


async def test_vault_unlock_ipc(
    extras_dir: str,
    config_dir: str,
    tmp_dir: str,
    master_password: str,
    core_script_path: Optional[str] = None,
    bash4llm_dir: Optional[str] = None
) -> Tuple[bool, int, Optional[str]]:
    """
    Validates master password or bootstraps B4LV2 vault triad (keys.enc, keys.rec, keys.dat)
    via Core-verified openssl-helper.sh. Passes master_password strictly on stdin (NUL-delimited).
    Returns: (success, rc, one_time_recovery_key_if_initialized)
      rc: 0=ok, 1=operational/partial-vault error, 2=bad password/MAC, 3=password too short, 17=security violation
    """
    if not master_password or any(c in master_password for c in ("\n", "\r", "\x00")) or not master_password.strip():
        return False, 2, None
    if not core_script_path or not is_path_no_symlinks(core_script_path, allow_nonexistent=False):
        return False, 17, None

    b4l_dir = bash4llm_dir or os.path.dirname(os.path.abspath(config_dir))
    history_dir = os.path.join(b4l_dir, "history")

    bash_code = """
set -euo pipefail
umask 077
core_script="$1"
cfg_dir="$2"
[ -n "$core_script" ] && [ ! -L "$core_script" ] && [ -f "$core_script" ] && [ -r "$core_script" ] || exit 17
IFS= read -r -d '' master_pass || true
case "$master_pass" in *$'\\n'*|*$'\r'*) exit 1 ;; esac
[[ "$master_pass" =~ [^[:space:]] ]] || exit 2
BASH4LLM_SOURCE_ONLY=1
BASH4LLM_VAULT_ENABLED=1
# shellcheck source=/dev/null
. "$core_script" >/dev/null || exit $?
[ "${BASH4LLM_OPENSSL_ACTIVE:-0}" -eq 1 ] || exit 1
[ "${_BASH4LLM_VAULT_PBKDF2:-0}" -eq 1 ] || exit 17
_v_cfg="${cfg_dir%/}"
vault_file="${_v_cfg}/keys.enc"
rec_file="${_v_cfg}/keys.rec"
dat_file="${_v_cfg}/keys.dat"
jq_bin="$(type -P jq 2>/dev/null || true)"
[ -n "$jq_bin" ] || exit 1
if [ -L "$_v_cfg" ] || [ -L "$vault_file" ] || [ -L "$rec_file" ] || [ -L "$dat_file" ]; then
  exit 17
fi
if [ ! -e "$vault_file" ] && [ ! -e "$rec_file" ] && [ ! -e "$dat_file" ]; then
  [ "${#master_pass}" -ge 11 ] || exit 3
  ossl_bin="$(_resolve_openssl_bin "any" 2>/dev/null || true)"
  [ -n "$ossl_bin" ] && [ -x "$ossl_bin" ] && [ ! -d "$ossl_bin" ] || exit 1
  recovery_key="$(LC_ALL=C "$ossl_bin" rand -hex 16 2>/dev/null || true)"
  recovery_key="${recovery_key,,}"
  [[ "$recovery_key" =~ ^[0-9a-f]{32}$ ]] || exit 1
  vault_key="$(LC_ALL=C "$ossl_bin" rand -hex 32 2>/dev/null || true)"
  vault_key="${vault_key,,}"
  [[ "$vault_key" =~ ^[0-9a-f]{64}$ ]] || exit 1
  safe_mkdir "$_v_cfg" 700 || exit $?
  _vault_encrypt_to_file "$vault_key" "$vault_file" "$master_pass" "enc" || exit 1
  if ! _vault_encrypt_to_file "$vault_key" "$rec_file" "$recovery_key" "rec"; then
    [ ! -L "$vault_file" ] && rm -f -- "$vault_file" 2>/dev/null || true
    exit 1
  fi
  if ! _vault_encrypt_to_file '{}' "$dat_file" "$vault_key" "dat"; then
    [ ! -L "$vault_file" ] && rm -f -- "$vault_file" 2>/dev/null || true
    [ ! -L "$rec_file" ] && rm -f -- "$rec_file" 2>/dev/null || true
    exit 1
  fi
  master_pass=""
  vault_key=""
  printf 'INIT\\t%s\\n' "$recovery_key"
  exit 0
fi
if [ ! -f "$vault_file" ] || [ ! -f "$dat_file" ]; then
  exit 1
fi
validate_path_security "$vault_file" || exit 17
validate_path_security "$dat_file" || exit 17
v_rc=0
vault_key="$(_vault_decrypt_file "$vault_file" "$master_pass" "enc")" || v_rc=$?
master_pass=""
[ "$v_rc" -eq 17 ] && exit 17
[ "$v_rc" -eq 0 ] && [[ "$vault_key" =~ ^[0-9a-f]{64}$ ]] || exit 2
d_rc=0
payload="$(_vault_decrypt_file "$dat_file" "$vault_key" "dat")" || d_rc=$?
vault_key=""
[ "$d_rc" -eq 17 ] && exit 17
[ "$d_rc" -eq 0 ] && [ -n "$payload" ] && printf '%s' "$payload" | "$jq_bin" -e 'type == "object"' >/dev/null 2>&1 || exit 2
printf 'OK\\n'
exit 0
"""
    env = _build_ipc_bash_env(b4l_dir, tmp_dir, config_dir, history_dir, extras_dir, vault_enabled=True)
    try:
        rc, stdout, _ = await _run_bash_ipc(
            bash_code,
            [core_script_path, config_dir],
            env,
            stdin_bytes=master_password.encode("utf-8") + b"\x00",
            timeout=30.0
        )
        if rc == 0:
            out_str = stdout.decode("utf-8", errors="replace").strip()
            if out_str.startswith("INIT\t"):
                rec = out_str[5:]
                if re.fullmatch(r"[0-9a-f]{32}", rec):
                    return True, 0, rec
                return False, 1, None
            if out_str == "OK":
                return True, 0, None
            return False, 1, None
        return False, rc, None
    except Exception:
        return False, 1, None


async def get_vault_keys_ipc(
    extras_dir: str,
    config_dir: str,
    tmp_dir: str,
    master_password: str,
    core_script_path: Optional[str] = None,
    bash4llm_dir: Optional[str] = None
) -> Tuple[List[str], int]:
    """
    Extracts configured provider names from B4LV2 keys.dat using Core-verified openssl-helper.sh.
    Passes master_password strictly on stdin (NUL-delimited).
    """
    if not master_password or any(c in master_password for c in ("\n", "\r", "\x00")) or not master_password.strip():
        return [], 2
    if not core_script_path or not is_path_no_symlinks(core_script_path, allow_nonexistent=False):
        return [], 17

    b4l_dir = bash4llm_dir or os.path.dirname(os.path.abspath(config_dir))
    history_dir = os.path.join(b4l_dir, "history")

    bash_code = """
set -euo pipefail
umask 077
core_script="$1"
cfg_dir="$2"
[ -n "$core_script" ] && [ ! -L "$core_script" ] && [ -f "$core_script" ] && [ -r "$core_script" ] || exit 17
IFS= read -r -d '' master_pass || true
case "$master_pass" in *$'\\n'*|*$'\r'*) exit 1 ;; esac
[[ "$master_pass" =~ [^[:space:]] ]] || exit 2
BASH4LLM_SOURCE_ONLY=1
BASH4LLM_VAULT_ENABLED=1
# shellcheck source=/dev/null
. "$core_script" >/dev/null || exit $?
[ "${BASH4LLM_OPENSSL_ACTIVE:-0}" -eq 1 ] || exit 1
[ "${_BASH4LLM_VAULT_PBKDF2:-0}" -eq 1 ] || exit 17
_v_cfg="${cfg_dir%/}"
vault_file="${_v_cfg}/keys.enc"
dat_file="${_v_cfg}/keys.dat"
jq_bin="$(type -P jq 2>/dev/null || true)"
[ -n "$jq_bin" ] || exit 1
if [ -L "$_v_cfg" ] || [ -L "$vault_file" ] || [ -L "$dat_file" ]; then
  exit 17
fi
[ -f "$vault_file" ] && [ -f "$dat_file" ] || exit 0
validate_path_security "$vault_file" || exit 17
validate_path_security "$dat_file" || exit 17
v_rc=0
vault_key="$(_vault_decrypt_file "$vault_file" "$master_pass" "enc")" || v_rc=$?
master_pass=""
[ "$v_rc" -eq 17 ] && exit 17
[ "$v_rc" -eq 0 ] && [[ "$vault_key" =~ ^[0-9a-f]{64}$ ]] || exit 2
d_rc=0
payload="$(_vault_decrypt_file "$dat_file" "$vault_key" "dat")" || d_rc=$?
vault_key=""
[ "$d_rc" -eq 17 ] && exit 17
[ "$d_rc" -eq 0 ] && [ -n "$payload" ] && printf '%s' "$payload" | "$jq_bin" -e 'type == "object"' >/dev/null 2>&1 || exit 2
printf '%s' "$payload" | "$jq_bin" -r 'keys[]'
"""
    env = _build_ipc_bash_env(b4l_dir, tmp_dir, config_dir, history_dir, extras_dir, vault_enabled=True)
    try:
        rc, stdout, _ = await _run_bash_ipc(
            bash_code,
            [core_script_path, config_dir],
            env,
            stdin_bytes=master_password.encode("utf-8") + b"\x00",
            timeout=30.0
        )
        if rc == 0:
            keys = [k.strip() for k in stdout.decode("utf-8", errors="replace").splitlines() if k.strip()]
            return keys, 0
        return [], rc
    except Exception:
        return [], 1


async def save_vault_api_key_ipc(
    extras_dir: str,
    config_dir: str,
    tmp_dir: str,
    master_password: str,
    provider: str,
    api_key: str,
    core_script_path: Optional[str] = None,
    bash4llm_dir: Optional[str] = None
) -> Tuple[bool, int]:
    """
    Saves an API key into an already-initialized B4LV2 keys.dat fail-closed.
    Passes master_password and api_key strictly on stdin (NUL-delimited); writes api_key via
    0600 _tmpf + jq --rawfile (zero secrets in env or argv).
    """
    prov = (provider or "").strip().lower()
    if not VAULT_PROVIDER_REGEX.match(prov):
        return False, 1
    if not master_password or any(c in master_password for c in ("\n", "\r", "\x00")) or not master_password.strip():
        return False, 2
    if not api_key or any(c in api_key for c in ("\n", "\r", "\x00")) or not api_key.strip():
        return False, 1
    if not core_script_path or not is_path_no_symlinks(core_script_path, allow_nonexistent=False):
        return False, 17

    b4l_dir = bash4llm_dir or os.path.dirname(os.path.abspath(config_dir))
    history_dir = os.path.join(b4l_dir, "history")

    bash_code = """
set -euo pipefail
umask 077
core_script="$1"
cfg_dir="$2"
prov="$3"
[ -n "$core_script" ] && [ ! -L "$core_script" ] && [ -f "$core_script" ] && [ -r "$core_script" ] || exit 17
[[ "$prov" =~ ^[a-z0-9_][a-z0-9_-]*$ ]] || exit 1
IFS= read -r -d '' master_pass || true
IFS= read -r -d '' api_key || true
case "$master_pass" in *$'\\n'*|*$'\r'*) exit 1 ;; esac
case "$api_key" in *$'\\n'*|*$'\r'*) exit 1 ;; esac
[[ "$master_pass" =~ [^[:space:]] ]] || exit 2
[[ "$api_key" =~ [^[:space:]] ]] || exit 1
BASH4LLM_SOURCE_ONLY=1
BASH4LLM_VAULT_ENABLED=1
# shellcheck source=/dev/null
. "$core_script" >/dev/null || exit $?
[ "${BASH4LLM_OPENSSL_ACTIVE:-0}" -eq 1 ] || exit 1
[ "${_BASH4LLM_VAULT_PBKDF2:-0}" -eq 1 ] || exit 17
_v_cfg="${cfg_dir%/}"
vault_file="${_v_cfg}/keys.enc"
dat_file="${_v_cfg}/keys.dat"
jq_bin="$(type -P jq 2>/dev/null || true)"
[ -n "$jq_bin" ] || exit 1
if [ -L "$_v_cfg" ] || [ -L "$vault_file" ] || [ -L "$dat_file" ]; then
  exit 17
fi
[ -f "$vault_file" ] && [ -f "$dat_file" ] || exit 1
validate_path_security "$vault_file" || exit 17
validate_path_security "$dat_file" || exit 17
v_rc=0
vault_key="$(_vault_decrypt_file "$vault_file" "$master_pass" "enc")" || v_rc=$?
master_pass=""
[ "$v_rc" -eq 17 ] && exit 17
[ "$v_rc" -eq 0 ] && [[ "$vault_key" =~ ^[0-9a-f]{64}$ ]] || exit 2
d_rc=0
current_payload="$(_vault_decrypt_file "$dat_file" "$vault_key" "dat")" || d_rc=$?
[ "$d_rc" -eq 17 ] && exit 17
[ "$d_rc" -eq 0 ] && [ -n "$current_payload" ] && printf '%s' "$current_payload" | "$jq_bin" -e 'type == "object"' >/dev/null 2>&1 || exit 2
tmp_k="$(_tmpf file "$BASH4LLM_TMPDIR" "vault.k" 2>/dev/null)" || exit 15
trap '[ -n "${tmp_k:-}" ] && [ ! -L "$tmp_k" ] && rm -f -- "$tmp_k" 2>/dev/null || true' EXIT
printf '%s' "$api_key" > "$tmp_k"
api_key=""
updated_payload="$(printf '%s' "$current_payload" | "$jq_bin" -c --arg p "$prov" --rawfile k "$tmp_k" '.[$p] = $k' 2>/dev/null || true)"
rm -f -- "$tmp_k" 2>/dev/null || true
tmp_k=""
[ -n "$updated_payload" ] && printf '%s' "$updated_payload" | "$jq_bin" -e 'type == "object"' >/dev/null 2>&1 || exit 1
_vault_encrypt_to_file "$updated_payload" "$dat_file" "$vault_key" "dat" || exit 1
vault_key=""
current_payload=""
updated_payload=""
exit 0
"""
    env = _build_ipc_bash_env(b4l_dir, tmp_dir, config_dir, history_dir, extras_dir, vault_enabled=True)
    stdin_data = master_password.encode("utf-8") + b"\x00" + api_key.encode("utf-8") + b"\x00"
    try:
        rc, _, _ = await _run_bash_ipc(
            bash_code,
            [core_script_path, config_dir, prov],
            env,
            stdin_bytes=stdin_data,
            timeout=30.0
        )
        return (rc == 0), rc
    except Exception:
        return False, 1
