#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# ======================================
# Bash4LLM⁺ — Bash-first wrapper for the LLM
# File: extras/gui-py/security.py
# Component: Security & Process Isolation Subsystem for bash4llm⁺ GUI
# Copyright (C) 2026 Cristian Evangelisti
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# ======================================

import os
import re
import stat
import sys
import secrets
import tempfile
from typing import Optional, Set
from fastapi import Request, Response, HTTPException, status

# Conditional import for POSIX systems (prevents crash on Windows)
if sys.platform != "win32":
    import fcntl

_lock_file_fd: Optional[int] = None

# Canonical Limits & Whitelist Regexes (uses \Z to reject trailing newlines)
MAX_UPLOAD_BYTES = 10 * 1024 * 1024          # Aligned with Core BASH4LLM_MAX_INPUT_BYTES
MAX_ATTACHMENTS = 10
MAX_REQUEST_BODY_BYTES = 2 * 1024 * 1024
MAX_RESPONSE_BYTES = 20 * 1024 * 1024        # Aligned with Core BASH4LLM_MAX_STREAM_RAW_BYTES

THREAD_ID_REGEX = re.compile(r"^(?!\.{1,2}\Z)(?!-)[A-Za-z0-9._-]{1,128}\Z")
PROVIDER_NAME_REGEX = re.compile(r"^(?:(builtin|vendor|local):)?(?!-)[A-Za-z0-9_-]{1,64}\Z")
VAULT_PROVIDER_REGEX = re.compile(r"^(?!-)[a-z0-9_-]{1,64}\Z")
MODEL_NAME_REGEX = re.compile(r"^(?!-)[A-Za-z0-9._/:+@=-]{1,128}\Z")
TEMPLATE_NAME_REGEX = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}\Z")
ATTACHMENT_NAME_REGEX = re.compile(r"^[0-9a-f]{16}_[A-Za-z0-9._-]{1,100}\Z")

# Exact mirror of Core validate_file_input() forbidden C0/C1/DEL/Bidi codepoints
_FORBIDDEN_TEXT_CHAR_RE = re.compile(
    r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]"
)

_CSP_POLICY = (
    "default-src 'none'; "
    "script-src 'self'; "
    "style-src 'self'; "
    "img-src 'self' data:; "
    "connect-src 'self'; "
    "font-src 'self'; "
    "form-action 'self'; "
    "frame-ancestors 'none'; "
    "base-uri 'none'; "
    "object-src 'none'"
)


def is_path_no_symlinks(path: str, allow_nonexistent: bool = False) -> bool:
    """Segment-by-segment lstat symlink check aligned with Core _verify_path_no_symlinks."""
    if not path or not isinstance(path, str):
        return False
    if any(ord(c) < 32 or ord(c) == 127 for c in path):
        return False
    if sys.platform == "cygwin" and path.startswith("//") and not path.startswith("///"):
        return False

    had_trailing_slash = path != "/" and path.endswith("/")
    p = path if os.path.isabs(path) else os.path.join(os.getcwd(), path)
    while "//" in p:
        p = p.replace("//", "/")
    if p != "/":
        p = p.rstrip("/")
    if not p:
        p = "/"

    cur = "/"
    missing_seen = False
    non_dir_seen = False

    for seg in p.lstrip("/").split("/"):
        if not seg or seg == ".":
            continue
        if non_dir_seen:
            return False
        if seg == "..":
            if missing_seen:
                return False
            if cur != "/":
                cur = os.path.dirname(cur) or "/"
            continue

        cur = "/" + seg if cur == "/" else cur + "/" + seg
        try:
            st = os.lstat(cur)
        except FileNotFoundError:
            if allow_nonexistent:
                missing_seen = True
                continue
            return False
        except OSError:
            return False

        if missing_seen:
            return False
        if stat.S_ISLNK(st.st_mode):
            if sys.platform == "darwin" and cur == "/var":
                try:
                    tgt = os.readlink(cur)
                    tst = os.lstat("/private/var")
                    if (
                        tgt in ("private/var", "/private/var")
                        and st.st_uid == 0
                        and stat.S_ISDIR(tst.st_mode)
                        and tst.st_uid == 0
                    ):
                        continue
                except OSError:
                    return False
            return False
        if not stat.S_ISDIR(st.st_mode):
            non_dir_seen = True

    if had_trailing_slash and non_dir_seen:
        return False
    return True


def verify_safe_regular_file(path: str, check_nlink: bool = True) -> bool:
    """Validates non-symlink path, regular file, owner UID, no group/world write or setuid/setgid, nlink == 1."""
    if not is_path_no_symlinks(path, allow_nonexistent=False):
        return False
    try:
        st = os.lstat(path)
    except OSError:
        return False
    if not stat.S_ISREG(st.st_mode):
        return False
    if sys.platform != "win32":
        if st.st_uid != os.geteuid():
            return False
        if (st.st_mode & 0o022) != 0 or (st.st_mode & 0o7000) != 0:
            return False
        if check_nlink and st.st_nlink != 1:
            return False
    return True


def read_safe_bytes(path: str, max_bytes: int, check_nlink: bool = True) -> bytes:
    """Reads a verified regular file via O_NOFOLLOW + fstat without TOCTOU."""
    if not is_path_no_symlinks(path, allow_nonexistent=False):
        raise PermissionError(f"Unsafe path rejected: {path}")
    flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0)
    fd = os.open(path, flags)
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            raise PermissionError("Target is not a regular file")
        if sys.platform != "win32":
            if st.st_uid != os.geteuid():
                raise PermissionError("File owner mismatch")
            if (st.st_mode & 0o022) != 0 or (st.st_mode & 0o7000) != 0:
                raise PermissionError("Unsafe file permissions")
            if check_nlink and st.st_nlink != 1:
                raise PermissionError("Hard-linked file rejected")
        if st.st_size > max_bytes:
            raise ValueError(f"File exceeds max allowed size ({max_bytes} bytes)")
        chunks = []
        total = 0
        while True:
            buf = os.read(fd, 65536)
            if not buf:
                break
            total += len(buf)
            if total > max_bytes:
                raise ValueError(f"File exceeds max allowed size ({max_bytes} bytes)")
            chunks.append(buf)
        return b"".join(chunks)
    finally:
        os.close(fd)


def atomic_write_text(dest_path: str, content: str, mode: int = 0o600) -> None:
    """Atomically writes UTF-8 text to dest_path with strict mode and symlink checks."""
    if not is_path_no_symlinks(dest_path, allow_nonexistent=True):
        raise PermissionError(f"Unsafe destination path: {dest_path}")
    dest_dir = os.path.dirname(os.path.abspath(dest_path))
    if not os.path.isdir(dest_dir) or not is_path_no_symlinks(dest_dir, allow_nonexistent=False):
        raise PermissionError(f"Unsafe destination directory: {dest_dir}")
    if os.path.islink(dest_path) or (os.path.exists(dest_path) and not os.path.isfile(dest_path)):
        raise PermissionError(f"Destination is symlink or non-regular file: {dest_path}")
    if os.path.exists(dest_path) and not verify_safe_regular_file(dest_path, check_nlink=True):
        raise PermissionError(f"Existing destination failed security check: {dest_path}")

    fd, tmp_path = tempfile.mkstemp(prefix=".b4l-gui-", dir=dest_dir)
    try:
        if sys.platform != "win32":
            os.fchmod(fd, mode)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            fd = -1
            f.write(content)
            f.flush()
            os.fsync(f.fileno())
        if os.path.islink(dest_path) or (os.path.exists(dest_path) and not os.path.isfile(dest_path)):
            raise PermissionError(f"Destination changed before commit: {dest_path}")
        os.replace(tmp_path, dest_path)
        tmp_path = ""
    finally:
        if fd != -1:
            try:
                os.close(fd)
            except OSError:
                pass
        if tmp_path and not os.path.islink(tmp_path):
            try:
                os.remove(tmp_path)
            except OSError:
                pass


def validate_text_bytes(data: bytes) -> bool:
    """Locale-independent UTF-8 text check aligned with Core validate_file_input()."""
    if not data:
        return False
    try:
        text = data.decode("utf-8", errors="strict")
    except UnicodeDecodeError:
        return False
    if _FORBIDDEN_TEXT_CHAR_RE.search(text):
        return False
    return True


def resolve_verified_attachment_path(
    att_path: str,
    upload_dir: str,
    max_bytes: int = MAX_UPLOAD_BYTES
) -> str:
    """Strictly confines attachment paths to direct regular files inside gui_uploads/."""
    if not att_path or not isinstance(att_path, str):
        raise ValueError("Invalid attachment path")
    if any(ord(c) < 32 or ord(c) == 127 for c in att_path):
        raise PermissionError("Control character in attachment path")
    if not is_path_no_symlinks(upload_dir, allow_nonexistent=False) or not os.path.isdir(upload_dir):
        raise PermissionError("Upload directory unavailable or unsafe")
    if not is_path_no_symlinks(att_path, allow_nonexistent=False):
        raise PermissionError("Attachment path traverses symlink or does not exist")

    upload_real = os.path.realpath(upload_dir)
    att_real = os.path.realpath(att_path)
    if os.path.dirname(att_real) != upload_real:
        raise PermissionError("Attachment path escapes gui_uploads directory")

    base = os.path.basename(att_real)
    if not ATTACHMENT_NAME_REGEX.match(base):
        raise PermissionError("Attachment filename format rejected")
    if not verify_safe_regular_file(att_real, check_nlink=True):
        raise PermissionError("Attachment failed regular-file security validation")

    st = os.lstat(att_real)
    if st.st_size <= 0 or st.st_size > max_bytes:
        raise ValueError(f"Attachment size invalid ({st.st_size} bytes)")
    return att_real


def validate_runtime_tmpdir(tmpdir: str, bash4llm_dir: Optional[str] = None) -> str:
    """
    Validates that the isolated temporary directory complies with T3 Hardened security.
    Rejects symlinks, system shared tmp roots, directories outside bash4llm_dir,
    and enforces 0700 permissions owned by current EUID.
    """
    if not tmpdir or not is_path_no_symlinks(tmpdir, allow_nonexistent=True):
        raise RuntimeError(f"SECURITY VIOLATION: Temp directory invalid or traverses symlink: {tmpdir}")

    real_tmp = os.path.realpath(tmpdir)
    real_tmp_lower = real_tmp.lower()

    forbidden_list = [
        "/",
        "/tmp",
        "/var/tmp",
        "/dev/shm",
        "/private/tmp",
        "/private/var/tmp",
        "/data/local/tmp",
        "c:\\windows\\temp",
    ]
    prefix_env = os.environ.get("PREFIX", "").rstrip("/")
    if prefix_env:
        forbidden_list.append(f"{prefix_env}/tmp".lower())

    for p in forbidden_list:
        if p == "/":
            if real_tmp_lower == "/":
                raise RuntimeError(f"SECURITY VIOLATION: Refusing filesystem root as temp directory: {real_tmp}")
        elif real_tmp_lower == p or real_tmp_lower.startswith(p + os.sep):
            raise RuntimeError(f"SECURITY VIOLATION: Refusing to use system shared temp directory: {real_tmp}")

    if bash4llm_dir:
        if not is_path_no_symlinks(bash4llm_dir, allow_nonexistent=True):
            raise RuntimeError(f"SECURITY VIOLATION: BASH4LLM_DIR traverses symlink: {bash4llm_dir}")
        real_base = os.path.realpath(bash4llm_dir)
        if not real_tmp.startswith(real_base.rstrip(os.sep) + os.sep):
            raise RuntimeError(f"SECURITY VIOLATION: Temp directory escapes BASH4LLM_DIR: {real_tmp}")

    if not os.path.exists(real_tmp):
        os.makedirs(real_tmp, mode=0o700, exist_ok=True)

    st = os.lstat(real_tmp)
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
        raise RuntimeError(f"SECURITY VIOLATION: Temp path is a symlink or not a directory: {real_tmp}")

    if sys.platform != "win32":
        if st.st_uid != os.geteuid():
            raise RuntimeError(f"SECURITY VIOLATION: Temp directory owner mismatch: {real_tmp}")
        if (st.st_mode & 0o077) != 0:
            os.chmod(real_tmp, 0o700)
            st2 = os.lstat(real_tmp)
            if (st2.st_mode & 0o077) != 0:
                raise RuntimeError(f"SECURITY VIOLATION: Failed to secure temp directory permissions: {real_tmp}")
    else:
        if not os.access(real_tmp, os.W_OK):
            raise RuntimeError(f"SECURITY VIOLATION: Temp directory not writable: {real_tmp}")

    return real_tmp


def acquire_single_instance_lock(lock_file_path: str) -> bool:
    """
    Acquires an exclusive single-instance advisory lock at OS kernel level.
    Enforces O_NOFOLLOW, regular-file checks, owner match, and fd cleanup on error.
    """
    global _lock_file_fd
    if not is_path_no_symlinks(lock_file_path, allow_nonexistent=True):
        return False

    fd = -1
    try:
        flags = os.O_CREAT | os.O_RDWR | getattr(os, "O_NOFOLLOW", 0)
        fd = os.open(lock_file_path, flags, 0o600)
        if sys.platform != "win32":
            st = os.fstat(fd)
            if (
                not stat.S_ISREG(st.st_mode)
                or st.st_uid != os.geteuid()
                or (st.st_mode & 0o022) != 0
                or st.st_nlink != 1
            ):
                os.close(fd)
                return False
            os.fchmod(fd, 0o600)
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        else:
            import msvcrt
            os.write(fd, b"L")
            os.lseek(fd, 0, os.SEEK_SET)
            msvcrt.locking(fd, msvcrt.LK_NBLCK, 1)
        _lock_file_fd = fd
        return True
    except (IOError, OSError):
        if fd != -1:
            try:
                os.close(fd)
            except OSError:
                pass
        _lock_file_fd = None
        return False


def verify_loopback_host(request: Request) -> None:
    """Strictly validates a single well-formed loopback Host header."""
    host_headers = request.headers.getlist("host")
    if len(host_headers) != 1:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Invalid or duplicate Host header"
        )
    raw_host = host_headers[0]
    if not raw_host or any(ord(c) <= 32 or ord(c) == 127 or c in "@/\\?#" for c in raw_host):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Malformed Host header"
        )
    try:
        port = request.url.port
    except ValueError:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Malformed Host port"
        )
    if port is not None and not (1 <= port <= 65535):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Invalid Host port"
        )
    host_name = (request.url.hostname or "").lower()
    allowed_hostnames: Set[str] = {"127.0.0.1", "localhost", "::1"}
    if host_name not in allowed_hostnames:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Host header mismatch: strictly loopback interfaces allowed"
        )


def verify_sec_fetch_site(request: Request) -> None:
    """Rejects cross-site browser requests when Sec-Fetch-Site header is present."""
    sfs = (request.headers.get("sec-fetch-site") or "").strip().lower()
    if sfs and sfs not in ("same-origin", "none"):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Cross-site request blocked by Fetch Metadata policy"
        )


def apply_security_response_headers(response: Response) -> None:
    """Attaches strict CSP and defensive browser security headers to HTTP responses."""
    response.headers["Content-Security-Policy"] = _CSP_POLICY
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["X-Frame-Options"] = "DENY"
    response.headers["Referrer-Policy"] = "no-referrer"
    response.headers["Cross-Origin-Resource-Policy"] = "same-origin"
    response.headers["Cross-Origin-Opener-Policy"] = "same-origin"
    response.headers["Permissions-Policy"] = "camera=(), microphone=(), geolocation=(), payment=(), usb=()"
    response.headers["Cache-Control"] = "no-store"
    response.headers["Pragma"] = "no-cache"


def verify_security_headers(request: Request, active_csrf_token: str, session_id: Optional[str]) -> None:
    """
    Enforces loopback Host, Fetch Metadata, Origin, and Anti-CSRF validation.
    Encodes CSRF values to UTF-8 bytes so non-ASCII headers return 403 instead of 500.
    """
    verify_loopback_host(request)
    verify_sec_fetch_site(request)

    if request.method in ("POST", "PUT", "PATCH", "DELETE"):
        origin = request.headers.get("origin")
        if origin:
            port = request.url.port
            port_str = f":{port}" if port else ""
            valid_origins = {
                f"http://127.0.0.1{port_str}",
                f"http://localhost{port_str}",
                f"http://[::1]{port_str}"
            }
            if origin not in valid_origins:
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail="Origin header mismatch"
                )

        csrf_header = request.headers.get("X-CSRF-Token")
        if not csrf_header or not active_csrf_token or not secrets.compare_digest(
            csrf_header.encode("utf-8"),
            active_csrf_token.encode("utf-8")
        ):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Invalid or missing CSRF Token"
            )
            
