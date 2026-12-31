#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# =============================================================================
# Bash4LLM+ -- Bash-first wrapper for the LLM
# File: extras/auth/oauth_sts.py
# Component: Optional Multi-Provider OAuth 2.0 / STS Helper (Python >= 3.10 stdlib)
# Copyright (C) 2026 Cristian Evangelisti
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# =============================================================================
# Spec: B4L-SPEC-AUTH-P1 v1.1 (+ Phase 1b auth-cli.sh & UX/bugfix updates)
# Invariants:
#   - Zero third-party / pip dependencies (closed stdlib allowlist only).
#   - Zero dynamic execution (no eval/exec/compile/pickle).
#   - Zero refresh_token persistence (ephemeral-only mode).
#   - Zero BASH4LLM_REQUIRE_VAULT bypass via environment variables.
#   - Strict dir_fd + O_NOFOLLOW + fstat file operations (no /tmp usage).
#   - Quiet HTTP loopback server (zero request-line / code / state logging).
#   - Strictly separated RFC 8693 (token-exchange) and RFC 7523 (jwt-bearer).
#   - auth-defaults.json stores ONLY allowlisted public metadata (never secrets).
# Invoke via "./bash4llm --auth" (recommended) or "python3 -I -B oauth_sts.py".

from __future__ import annotations

import argparse
import base64
from dataclasses import dataclass
from datetime import datetime, timezone
import errno
import hashlib
import hmac
import http.client
import http.server
import ipaddress
import json
import os
import re
import resource
import secrets
import shutil
import signal
import socket
import ssl
import stat
import subprocess
import sys
import threading
import time
from typing import Any, Dict, List, Literal, Optional, Sequence, Tuple
import urllib.error
import urllib.parse
import urllib.request

# Ensure bytecode generation is suppressed even if caller forgets -B.
sys.dont_write_bytecode = True

HELPER_NAME = "oauth_sts.py"
HELPER_VERSION = "1.1.0"

# Canonical Bash4LLM Core exit codes
EXIT_OK = 0
EXIT_USAGE = 2
EXIT_NO_KEY = 10
EXIT_NETWORK = 12
EXIT_PARSE = 13
EXIT_TMP = 15
EXIT_API = 16
EXIT_SEC = 17
EXIT_SIGINT = 130
EXIT_SIGTERM = 143

# Bounds and protocol constants
MAX_TOKEN_FILE_BYTES = 65536
MAX_CONFIG_FILE_BYTES = 65536
MAX_DEFAULTS_FILE_BYTES = 16384
MAX_RESPONSE_BYTES = 262144
MAX_IPC_FRAME_BYTES = 65536
MAX_CODE_LEN = 4096
MAX_LIMIT_USD_LEN = 32
MAX_REQUEST_LINE_LEN = 4096
MIN_EPHEMERAL_EXPIRES_IN = 60
EXPIRY_SKEW_MARGIN_SEC = 30
MAX_DEVICE_EXPIRES_IN = 3600
MAX_DEVICE_INTERVAL_SEC = 60
DEFAULT_DEVICE_INTERVAL_SEC = 5
STALE_TMP_AGE_SEC = 3600
LOOPBACK_CONN_TIMEOUT_SEC = 5.0
IPC_MAGIC = "B4LA1"
DEFAULTS_FILENAME = "auth-defaults.json"
DEFAULTS_SCHEMA_VERSION = 1
ALLOWED_HOSTS_FILENAME = "auth-allowed-hosts"

GRANT_PKCE_HEADLESS = "pkce_s256_headless"
GRANT_PKCE_LOOPBACK = "pkce_s256_loopback"
GRANT_DEVICE_RFC8628 = "device_rfc8628"
GRANT_EXCHANGE_RFC8693 = "token_exchange_rfc8693"
GRANT_JWT_BEARER_RFC7523 = "jwt_bearer_rfc7523"

VALID_AUTH_MODES = frozenset(
    {
        GRANT_PKCE_HEADLESS,
        GRANT_PKCE_LOOPBACK,
        GRANT_DEVICE_RFC8628,
        GRANT_EXCHANGE_RFC8693,
        GRANT_JWT_BEARER_RFC7523,
    }
)

CRED_STATIC_API_KEY = "static_api_key"
CRED_EPHEMERAL_TOKEN = "ephemeral_access_token"

RFC8693_GRANT_TYPE = "urn:ietf:params:oauth:grant-type:token-exchange"
RFC8693_DEFAULT_SUBJECT_TYPE = "urn:ietf:params:oauth:token-type:jwt"
RFC7523_GRANT_TYPE = "urn:ietf:params:oauth:grant-type:jwt-bearer"
RFC8628_GRANT_TYPE = "urn:ietf:params:oauth:grant-type:device_code"

OPENROUTER_EXPIRATIONS = frozenset(
    {"1-hour", "1-day", "7-days", "30-days", "90-days", "180-days"}
)
ALLOWED_DEFAULT_FIELDS = frozenset({"client_id", "scope", "redirect_uri"})
_CGNAT_NET = ipaddress.IPv4Network("100.64.0.0/10")

# Regex allowlists
RE_PROFILE = re.compile(r"^[a-z0-9-]+$")
RE_CLIENT_ID = re.compile(r"^[A-Za-z0-9._~:/@+-]{1,256}$")
RE_SCOPE_TOKEN = re.compile(r"^[A-Za-z0-9._:/-]+$")
RE_VERIFIER = re.compile(r"^[A-Za-z0-9._~-]{43,128}$")
RE_OAUTH_ERROR = re.compile(r"^[a-z0-9_.-]{1,64}$")
RE_DECIMAL_POS = re.compile(r"^(?:0\.[0-9]*[1-9][0-9]*|[1-9][0-9]*(?:\.[0-9]+)?)$")
RE_HOSTNAME = re.compile(r"^[A-Za-z0-9.-]{1,253}$")
RE_B64URL = re.compile(r"^[A-Za-z0-9_-]+$")
# Intentional: b4l-cred-*.tmp (user handover files) MUST NOT match RE_STALE_TMP.
RE_STALE_TMP = re.compile(r"^b4l-auth-([1-9][0-9]*)-([0-9a-f]{16})\.tmp$")
RE_ISO_UTC = re.compile(r"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")
RE_CNTRL = re.compile(r"[\x00-\x1f\x7f]")

# Canonical runtime notice messages (English only inside code)
MSG_EPHEMERAL_NOTICE = (
    'NOTICE: Ephemeral access token obtained for profile "{profile}" '
    "(expires ~{expires_at}). It is NOT stored in the encrypted Vault (B4LV2). "
    "Residual limits: passing it via env exposes /proc/<pid>/environ to same-UID/root, "
    "Bash4LLM Core writes the Authorization header to a mode-0600 temp file during curl, "
    "Python strings cannot be reliably zeroed, SIGKILL skips cleanup, and "
    "flash/F2FS/COW/swap storage cannot guarantee physical erasure."
)
MSG_STATIC_OR_NOTICE = (
    "NOTICE: OpenRouter PKCE issued a PERSISTENT API key (NOT an ephemeral OAuth token). "
    'Store it in B4LV2 with "./bash4llm --vault" (recommended: set spend limit and '
    "expiration at consent) and delete any temporary output file immediately. "
    "This credential never qualifies as ephemeral under BASH4LLM_REQUIRE_VAULT=1."
)
MSG_OR_HEADLESS_NO_STATE = (
    'WARN: OpenRouter headless PKCE does not return "state" (nor on user denial). '
    'CSRF binding via "state" is unavailable in headless mode; only PKCE S256 and '
    "manual code entry apply."
)
MSG_REFRESH_DISCARDED = (
    "NOTICE: The authorization server returned a refresh_token. In ephemeral-only mode "
    "it has been discarded and NOT persisted; re-authenticate when the access token expires."
)
MSG_REQUIRE_VAULT_BLOCKED = (
    "ERROR: BASH4LLM_REQUIRE_VAULT=1 blocks ephemeral tokens outside the Vault. "
    "No environment-variable bypass is supported."
)
MSG_VAULT_PRECEDENCE_RISK = (
    'WARN: If B4LV2 contains a key for "{provider}", Bash4LLM Core prioritizes the '
    "Vault entry over environment variables even when BASH4LLM_REQUIRE_VAULT=0."
)
MSG_REVOCATION_NON_DISCRIM = (
    "NOTICE: Revocation returned HTTP 200. Hugging Face returns HTTP 200 even if the "
    "token was invalid, already revoked, or belonged to another app."
)
MSG_CUSTOM_ENDPOINT = (
    'NOTICE: Sending request to custom HTTPS endpoint host="{host}" path="{path}" '
    "(--allow-custom-endpoint enabled)."
)
MSG_TRUST_MODEL = (
    "INFO: Extras verification checks internal bundle integrity (SHA-256 + Ed25519) "
    "against official-ed25519.pub. No public key is pinned in Bash4LLM Core; verify "
    "the public key SHA-256 fingerprint out-of-band against the official release."
)

# Signal state (set in main)
_STOP_SIGNAL = 0


class AuthError(Exception):
    """Structured fail-closed error mapped directly to Core exit codes."""

    def __init__(self, code: int, reason: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.reason = reason
        self.message = message


class _RedirectBlockedError(Exception):
    """Raised by _NoRedirectHandler to prevent forwarding sensitive bodies/headers."""


class _NoRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):  # type: ignore[override]
        raise _RedirectBlockedError(f"HTTP redirect {code} blocked")


@dataclass(frozen=True)
class ProviderProfile:
    profile_id: str
    provider_name: str
    grant_mode: str
    allowed_flows: Tuple[str, ...]
    credential_class: Literal["static_api_key", "ephemeral_access_token"]
    allow_refresh_token: Literal[False]
    authorization_endpoint: Optional[str]
    token_endpoint: Optional[str]
    device_endpoint: Optional[str]
    revocation_endpoint: Optional[str]
    require_client_id: bool
    default_scope: Optional[str]
    supports_state_callback: bool
    supports_state_headless: bool
    abort_on_stateless_error: bool
    response_secret_field: Literal["key", "access_token"]
    require_expires_in: bool
    max_accepted_ttl_sec: Optional[int]
    revocation_non_discriminating_200: bool
    env_var_hint: str
    short_summary: str
    notes_en: str
    allow_custom_token_url: bool = False


PROFILES: Dict[str, ProviderProfile] = {
    "openrouter-pkce": ProviderProfile(
        profile_id="openrouter-pkce",
        provider_name="openrouter",
        grant_mode=GRANT_PKCE_HEADLESS,
        allowed_flows=("headless", "loopback"),
        credential_class=CRED_STATIC_API_KEY,
        allow_refresh_token=False,
        authorization_endpoint="https://openrouter.ai/auth",
        token_endpoint="https://openrouter.ai/api/v1/auth/keys",
        device_endpoint=None,
        revocation_endpoint=None,
        require_client_id=False,
        default_scope=None,
        supports_state_callback=True,
        supports_state_headless=False,
        abort_on_stateless_error=True,
        response_secret_field="key",
        require_expires_in=False,
        max_accepted_ttl_sec=None,
        revocation_non_discriminating_200=False,
        env_var_hint="OPENROUTER_API_KEY",
        short_summary="OpenRouter PKCE -> PERSISTENT API key (store in B4LV2 Vault)",
        notes_en=(
            "PKCE S256 without client registration. Returns a PERSISTENT sk-or-v1-... "
            "API key (not ephemeral). Store it in B4LV2 via ./bash4llm --vault. "
            "Prefer --flow loopback when a local browser is available (enables state CSRF check)."
        ),
        allow_custom_token_url=False,
    ),
    "huggingface-pkce": ProviderProfile(
        profile_id="huggingface-pkce",
        provider_name="huggingface",
        grant_mode=GRANT_PKCE_LOOPBACK,
        allowed_flows=("loopback",),
        credential_class=CRED_EPHEMERAL_TOKEN,
        allow_refresh_token=False,
        authorization_endpoint="https://huggingface.co/oauth/authorize",
        token_endpoint="https://huggingface.co/oauth/token",
        device_endpoint=None,
        revocation_endpoint="https://huggingface.co/oauth/revoke",
        require_client_id=True,
        default_scope="inference-api",
        supports_state_callback=True,
        supports_state_headless=False,
        abort_on_stateless_error=False,
        response_secret_field="access_token",
        require_expires_in=True,
        max_accepted_ttl_sec=86400,
        revocation_non_discriminating_200=True,
        env_var_hint="HUGGINGFACE_API_KEY",
        short_summary="Hugging Face loopback PKCE (BYO client_id, ephemeral token)",
        notes_en=(
            "BYO public OAuth client_id required. Uses loopback PKCE S256 and scope "
            "inference-api. Ephemeral-only: refresh_token is discarded. Uses RFC 7009 "
            "/oauth/revoke (never /api/credentials/revoke)."
        ),
        allow_custom_token_url=False,
    ),
    "huggingface-device": ProviderProfile(
        profile_id="huggingface-device",
        provider_name="huggingface",
        grant_mode=GRANT_DEVICE_RFC8628,
        allowed_flows=("device",),
        credential_class=CRED_EPHEMERAL_TOKEN,
        allow_refresh_token=False,
        authorization_endpoint=None,
        token_endpoint="https://huggingface.co/oauth/token",
        device_endpoint="https://huggingface.co/oauth/device",
        revocation_endpoint="https://huggingface.co/oauth/revoke",
        require_client_id=True,
        default_scope="inference-api",
        supports_state_callback=False,
        supports_state_headless=False,
        abort_on_stateless_error=False,
        response_secret_field="access_token",
        require_expires_in=True,
        max_accepted_ttl_sec=86400,
        revocation_non_discriminating_200=True,
        env_var_hint="HUGGINGFACE_API_KEY",
        short_summary="Hugging Face Device Flow (recommended for Termux/SSH, BYO client_id)",
        notes_en=(
            "Recommended flow for Termux/SSH. BYO public OAuth client_id required. "
            "RFC 8628 device authorization with scope inference-api. Ephemeral-only: "
            "refresh_token is discarded."
        ),
        allow_custom_token_url=False,
    ),
    "openrouter-wif": ProviderProfile(
        profile_id="openrouter-wif",
        provider_name="openrouter",
        grant_mode=GRANT_EXCHANGE_RFC8693,
        allowed_flows=(),
        credential_class=CRED_EPHEMERAL_TOKEN,
        allow_refresh_token=False,
        authorization_endpoint=None,
        token_endpoint="https://openrouter.ai/api/v1/oauth/token",
        device_endpoint=None,
        revocation_endpoint=None,
        require_client_id=False,
        default_scope=None,
        supports_state_callback=False,
        supports_state_headless=False,
        abort_on_stateless_error=False,
        response_secret_field="access_token",
        require_expires_in=True,
        max_accepted_ttl_sec=900,
        revocation_non_discriminating_200=False,
        env_var_hint="OPENROUTER_API_KEY",
        short_summary="OpenRouter WIF RFC 8693 exchange (Business/Enterprise, max 15m)",
        notes_en=(
            "RFC 8693 token exchange (Business/Enterprise plans). Exchanges an external "
            "subject_token for a short-lived ES256 access token (max 15 min)."
        ),
        allow_custom_token_url=False,
    ),
    "huggingface-tp": ProviderProfile(
        profile_id="huggingface-tp",
        provider_name="huggingface",
        grant_mode=GRANT_EXCHANGE_RFC8693,
        allowed_flows=(),
        credential_class=CRED_EPHEMERAL_TOKEN,
        allow_refresh_token=False,
        authorization_endpoint=None,
        token_endpoint="https://huggingface.co/oauth/token",
        device_endpoint=None,
        revocation_endpoint="https://huggingface.co/oauth/revoke",
        require_client_id=False,
        default_scope=None,
        supports_state_callback=False,
        supports_state_headless=False,
        abort_on_stateless_error=False,
        response_secret_field="access_token",
        require_expires_in=True,
        max_accepted_ttl_sec=86400,
        revocation_non_discriminating_200=True,
        env_var_hint="HUGGINGFACE_API_KEY",
        short_summary="Hugging Face Trusted Publishers RFC 8693 (CI OIDC id_token)",
        notes_en=(
            "RFC 8693 token exchange for Hugging Face Trusted Publishers (CI OIDC "
            "id_token -> short-lived HF token, typically 1h, no refresh_token)."
        ),
        allow_custom_token_url=False,
    ),
    "generic-rfc8693": ProviderProfile(
        profile_id="generic-rfc8693",
        provider_name="custom",
        grant_mode=GRANT_EXCHANGE_RFC8693,
        allowed_flows=(),
        credential_class=CRED_EPHEMERAL_TOKEN,
        allow_refresh_token=False,
        authorization_endpoint=None,
        token_endpoint=None,
        device_endpoint=None,
        revocation_endpoint=None,
        require_client_id=False,
        default_scope=None,
        supports_state_callback=False,
        supports_state_headless=False,
        abort_on_stateless_error=False,
        response_secret_field="access_token",
        require_expires_in=True,
        max_accepted_ttl_sec=86400,
        revocation_non_discriminating_200=False,
        env_var_hint="",
        short_summary="Generic RFC 8693 token-exchange (requires --token-url)",
        notes_en=(
            "Generic RFC 8693 token-exchange (subject_token + subject_token_type). "
            "Requires --token-url and --allow-custom-endpoint (or host allowlist). "
            "Examples: OpenAI WIF https://auth.openai.com/oauth/token, "
            "Google Cloud STS https://sts.googleapis.com/v1/token."
        ),
        allow_custom_token_url=True,
    ),
    "generic-rfc7523": ProviderProfile(
        profile_id="generic-rfc7523",
        provider_name="custom",
        grant_mode=GRANT_JWT_BEARER_RFC7523,
        allowed_flows=(),
        credential_class=CRED_EPHEMERAL_TOKEN,
        allow_refresh_token=False,
        authorization_endpoint=None,
        token_endpoint=None,
        device_endpoint=None,
        revocation_endpoint=None,
        require_client_id=False,
        default_scope=None,
        supports_state_callback=False,
        supports_state_headless=False,
        abort_on_stateless_error=False,
        response_secret_field="access_token",
        require_expires_in=True,
        max_accepted_ttl_sec=86400,
        revocation_non_discriminating_200=False,
        env_var_hint="",
        short_summary="Generic RFC 7523 jwt-bearer grant (requires --token-url)",
        notes_en=(
            "Generic RFC 7523 jwt-bearer authorization grant (assertion only; distinct "
            "from RFC 8693). Requires --token-url and --allow-custom-endpoint (or host "
            "allowlist). Does not implement private_key_jwt client authentication."
        ),
        allow_custom_token_url=True,
    ),
}


def _utc_now_str(ts: Optional[float] = None) -> str:
    dt = datetime.fromtimestamp(time.time() if ts is None else ts, tz=timezone.utc)
    return dt.strftime("%Y-%m-%dT%H:%M:%SZ")


def _is_valid_iso_utc(value: str) -> bool:
    if not RE_ISO_UTC.match(value):
        return False
    try:
        datetime.strptime(value, "%Y-%m-%dT%H:%M:%SZ")
    except ValueError:
        return False
    return True


def _is_truthy(value: str) -> bool:
    return value in ("1", "true", "TRUE", "True", "yes", "YES", "Yes")


def _sanitize_diag_text(text: str, limit: int = 512) -> str:
    cleaned = RE_CNTRL.sub(" ", text)
    return cleaned[:limit]


def _posix_shell_quote(value: str) -> str:
    return "'" + value.replace("'", "'\\''") + "'"


class Diagnostics:
    """Writes strictly non-secret human or JSON diagnostics to stderr."""

    def __init__(self, json_mode: bool, quiet: bool, ack_ephemeral: bool) -> None:
        self.json_mode = json_mode
        self.quiet = quiet
        self.ack_ephemeral = ack_ephemeral

    def emit(
        self,
        status: str,
        code: int,
        reason: str,
        message: str,
        *,
        profile: Optional[str] = None,
        auth_mode: Optional[str] = None,
        credential_class: Optional[str] = None,
        expires_at: Optional[str] = None,
        mandatory: bool = False,
    ) -> None:
        if status == "INFO" and self.quiet and not mandatory:
            return
        if status == "NOTICE" and self.quiet and not mandatory and self.ack_ephemeral:
            return
        safe_msg = _sanitize_diag_text(message, limit=1024)
        safe_reason = _sanitize_diag_text(reason, limit=64)
        if self.json_mode:
            obj: Dict[str, Any] = {
                "bash4llm_status": status,
                "code": int(code),
                "reason": safe_reason,
                "message": safe_msg,
                "timestamp": _utc_now_str(),
            }
            if profile:
                obj["profile"] = profile
            if auth_mode:
                obj["auth_mode"] = auth_mode
            if credential_class:
                obj["credential_class"] = credential_class
            if expires_at:
                obj["expires_at"] = expires_at
            sys.stderr.write(json.dumps(obj, separators=(",", ":")) + "\n")
        else:
            sys.stderr.write(f"{HELPER_NAME}: {status}: {safe_reason}: {safe_msg}\n")
        sys.stderr.flush()


# -----------------------------------------------------------------------------
# Signal handling & runtime hardening
# -----------------------------------------------------------------------------

def _install_signal_handlers() -> None:
    def _handler(signum: int, _frame: Any) -> None:
        global _STOP_SIGNAL
        _STOP_SIGNAL = EXIT_SIGINT if signum == signal.SIGINT else EXIT_SIGTERM

    if threading.current_thread() is threading.main_thread():
        for sig in (signal.SIGINT, signal.SIGTERM):
            try:
                signal.signal(sig, _handler)
            except (OSError, ValueError):
                pass


def _check_interrupted() -> None:
    if _STOP_SIGNAL == EXIT_SIGINT:
        raise AuthError(EXIT_SIGINT, "INTERRUPTED", "Operation interrupted by SIGINT.")
    if _STOP_SIGNAL == EXIT_SIGTERM:
        raise AuthError(EXIT_SIGTERM, "TERMINATED", "Operation terminated by SIGTERM.")


def _interruptible_sleep(seconds: float) -> None:
    end = time.monotonic() + max(0.0, seconds)
    while True:
        _check_interrupted()
        remaining = end - time.monotonic()
        if remaining <= 0:
            return
        time.sleep(min(0.25, remaining))


def _harden_runtime(diag: Diagnostics) -> None:
    if sys.version_info < (3, 10):
        raise AuthError(
            EXIT_TMP,
            "PYTHON_VERSION_UNSUPPORTED",
            f"Python >= 3.10 is required (detected: {sys.version.split()[0]}).",
        )
    replace_supported = (
        os.replace in os.supports_dir_fd
        or hasattr(sys, "getandroidapilevel")
        or "ANDROID_ROOT" in os.environ
        or "TERMUX_VERSION" in os.environ
    )
    if (
        os.open not in os.supports_dir_fd
        or os.unlink not in os.supports_dir_fd
        or not replace_supported
        or not hasattr(os, "O_NOFOLLOW")
        or not hasattr(os, "O_DIRECTORY")
    ):
        raise AuthError(
            EXIT_TMP,
            "DIR_FD_UNSUPPORTED",
            "Platform Python lacks required dir_fd / O_NOFOLLOW / O_DIRECTORY support.",
        )
    os.environ.pop("BASH4LLM_AUTH_TOKEN", None)
    try:
        os.umask(0o077)
    except OSError:
        pass
    try:
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    except (AttributeError, OSError, ValueError):
        diag.emit(
            "WARN",
            0,
            "RLIMIT_CORE_UNAVAILABLE",
            "Unable to disable core dumps via RLIMIT_CORE on this platform.",
        )


def _detect_env_hints() -> Tuple[bool, bool]:
    is_termux = (
        _is_truthy(os.environ.get("B4L_IS_TERMUX", "0"))
        or bool(os.environ.get("TERMUX_VERSION"))
        or os.path.isdir("/data/data/com.termux")
    )
    is_ssh = (
        _is_truthy(os.environ.get("B4L_IS_SSH", "0"))
        or bool(os.environ.get("SSH_TTY"))
        or bool(os.environ.get("SSH_CONNECTION"))
    )
    return is_termux, is_ssh


# -----------------------------------------------------------------------------
# Filesystem hardening: dir_fd + O_NOFOLLOW + fstat (no intermediate symlinks)
# -----------------------------------------------------------------------------

def _is_forbidden_tmp_root(path: str) -> bool:
    p = path.rstrip("/")
    if not p:
        return True
    forbidden_exact = {
        "/",
        "/tmp",
        "/var/tmp",
        "/dev/shm",
        "/private/tmp",
        "/private/var/tmp",
        "/data/local/tmp",
    }
    prefix = os.environ.get("PREFIX", "").rstrip("/")
    if prefix:
        forbidden_exact.add(f"{prefix}/tmp")
    for root in forbidden_exact:
        if root == "/" and p == "/":
            return True
        if root != "/" and (p == root or p.startswith(root + "/")):
            return True
    return False


def _validate_raw_abs_path(raw: str, label: str, *, reject_trailing_slash: bool = False) -> List[str]:
    if not raw or RE_CNTRL.search(raw):
        raise AuthError(EXIT_SEC, "CONTROL_CHAR_DETECTED", f"Invalid control character in {label}.")
    if sys.platform == "cygwin" and raw.startswith("//") and not raw.startswith("///"):
        raise AuthError(EXIT_SEC, "DISALLOWED_URL", f"UNC paths are rejected on Cygwin: {label}.")
    if not os.path.isabs(raw):
        raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", f"{label} must be an absolute path.")
    if reject_trailing_slash and raw.endswith("/"):
        raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", f"{label} must not end with '/'.")
    collapsed = re.sub(r"/+", "/", raw)
    parts = [seg for seg in collapsed.split("/") if seg]
    for seg in parts:
        if seg == ".":
            continue
        if seg == "..":
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", f"Parent traversal '..' rejected in {label}.")
    return [seg for seg in parts if seg != "."]


def _is_verified_darwin_var_symlink(path: str = "/var") -> bool:
    if sys.platform != "darwin" or path != "/var":
        return False
    try:
        lst = os.lstat(path)
        if not stat.S_ISLNK(lst.st_mode) or lst.st_uid != 0:
            return False
        if os.readlink(path) not in ("private/var", "/private/var"):
            return False
        p_st = os.lstat("/private/var")
        return stat.S_ISDIR(p_st.st_mode) and not stat.S_ISLNK(p_st.st_mode) and p_st.st_uid == 0
    except OSError:
        return False


def _normalize_darwin_var_segments(segments: List[str]) -> List[str]:
    if sys.platform == "darwin" and segments and segments[0] == "var":
        if _is_verified_darwin_var_symlink("/var"):
            return ["private", "var", *segments[1:]]
    return segments


def _open_dir_chain_secure(
    abs_dir: str,
    *,
    label: str,
    enforce_owner_and_mode: bool = True,
) -> Tuple[int, os.stat_result, str]:
    """
    Opens abs_dir segment by segment using dir_fd + O_DIRECTORY + O_NOFOLLOW.
    On restricted platforms (e.g., Android/Termux SELinux or +x-only system
    ancestors like '/', '/data', '/data/data'), uses lstat() only across the
    unreadable system prefix, anchors dir_fd at the first openable directory,
    and then traverses strictly with dir_fd + O_NOFOLLOW + fstat.
    Allows macOS UID-0 /var -> private/var system symlink exception only.
    Returns (dir_fd, fstat_result, normalized_path). Caller must close dir_fd.
    """
    segments = _validate_raw_abs_path(abs_dir, label)
    if not segments:
        raise AuthError(EXIT_SEC, "TMPDIR_FORBIDDEN", f"Filesystem root is not permitted for {label}.")

    nofollow = os.O_NOFOLLOW
    odir = os.O_DIRECTORY
    cur_fd = -1
    cur_path = "/"
    euid = os.geteuid()

    def _lstat_system_dir(path: str) -> None:
        try:
            lst = os.lstat(path)
        except OSError as exc:
            if exc.errno == errno.ENOENT:
                raise AuthError(EXIT_TMP, "DIR_NOT_FOUND", f"Directory does not exist for {label}.") from None
            if exc.errno == errno.EACCES and path == "/":
                return
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", f"Cannot stat ancestor directory in {label}.") from None
        if stat.S_ISLNK(lst.st_mode):
            if _is_verified_darwin_var_symlink(path):
                return
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", f"Symlink detected in ancestor of {label}.")
        if not stat.S_ISDIR(lst.st_mode):
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", f"Non-directory detected in ancestor of {label}.")

    try:
        try:
            cur_fd = os.open("/", os.O_RDONLY | odir | nofollow)
        except OSError as exc:
            if exc.errno == errno.EACCES:
                _lstat_system_dir("/")
                cur_fd = -1
            else:
                raise AuthError(
                    EXIT_SEC,
                    "UNSAFE_FILE_TYPE",
                    f"Failed to open root directory for {label} (errno={exc.errno}).",
                ) from None

        for idx, seg in enumerate(segments):
            is_last = idx == len(segments) - 1
            cand_path = f"/{seg}" if cur_path == "/" else f"{cur_path}/{seg}"

            if cur_fd == -1:
                try:
                    cur_fd = os.open(cand_path, os.O_RDONLY | odir | nofollow)
                    cur_path = cand_path
                    continue
                except OSError as exc:
                    if exc.errno == errno.ELOOP and not is_last and _is_verified_darwin_var_symlink(cand_path):
                        cur_path = "/private/var"
                        continue
                    if exc.errno == errno.EACCES and not is_last:
                        _lstat_system_dir(cand_path)
                        cur_path = "/private/var" if (sys.platform == "darwin" and cand_path == "/var") else cand_path
                        continue
                    if exc.errno in (errno.ELOOP, errno.ENOTDIR, errno.EACCES):
                        raise AuthError(
                            EXIT_SEC,
                            "UNSAFE_FILE_TYPE",
                            f"Symlink, non-directory, or inaccessible component in {label}.",
                        ) from None
                    if exc.errno == errno.ENOENT:
                        raise AuthError(
                            EXIT_TMP,
                            "DIR_NOT_FOUND",
                            f"Directory does not exist for {label}.",
                        ) from None
                    raise AuthError(
                        EXIT_SEC,
                        "UNSAFE_FILE_TYPE",
                        f"Failed to verify directory component in {label} (errno={exc.errno}).",
                    ) from None

            next_fd = -1
            try:
                next_fd = os.open(seg, os.O_RDONLY | odir | nofollow, dir_fd=cur_fd)
                next_path = cand_path
            except OSError as exc:
                if (
                    exc.errno == errno.ELOOP
                    and sys.platform == "darwin"
                    and cur_path == "/"
                    and seg == "var"
                ):
                    if not _is_verified_darwin_var_symlink("/var"):
                        raise AuthError(
                            EXIT_SEC,
                            "UNSAFE_FILE_TYPE",
                            f"Disallowed /var symlink detected while traversing {label}.",
                        ) from None
                    try:
                        priv_fd = os.open("private", os.O_RDONLY | odir | nofollow, dir_fd=cur_fd)
                    except OSError:
                        raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", f"Cannot open /private for {label}.") from None
                    try:
                        priv_st = os.fstat(priv_fd)
                        if priv_st.st_uid != 0 or not stat.S_ISDIR(priv_st.st_mode):
                            raise AuthError(
                                EXIT_SEC,
                                "UNSAFE_FILE_TYPE",
                                f"Invalid /private directory while traversing {label}.",
                            )
                        try:
                            next_fd = os.open("var", os.O_RDONLY | odir | nofollow, dir_fd=priv_fd)
                        except OSError:
                            raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", f"Cannot open /private/var for {label}.") from None
                        pvar_st = os.fstat(next_fd)
                        if pvar_st.st_uid != 0 or not stat.S_ISDIR(pvar_st.st_mode):
                            os.close(next_fd)
                            next_fd = -1
                            raise AuthError(
                                EXIT_SEC,
                                "UNSAFE_FILE_TYPE",
                                f"Invalid /private/var directory while traversing {label}.",
                            )
                        next_path = "/private/var"
                    finally:
                        os.close(priv_fd)
                elif exc.errno in (errno.ELOOP, errno.ENOTDIR, errno.EACCES):
                    raise AuthError(
                        EXIT_SEC,
                        "UNSAFE_FILE_TYPE",
                        f"Symlink, non-directory, or inaccessible component in {label}.",
                    ) from None
                elif exc.errno == errno.ENOENT:
                    raise AuthError(
                        EXIT_TMP,
                        "DIR_NOT_FOUND",
                        f"Directory does not exist for {label}.",
                    ) from None
                else:
                    raise AuthError(
                        EXIT_SEC,
                        "UNSAFE_FILE_TYPE",
                        f"Failed to verify directory component in {label} (errno={exc.errno}).",
                    ) from None

            os.close(cur_fd)
            cur_fd = next_fd
            cur_path = next_path

        if cur_fd == -1:
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", f"Cannot open target directory {label}.")
        st = os.fstat(cur_fd)
        if not stat.S_ISDIR(st.st_mode):
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", f"{label} is not a directory.")
        if enforce_owner_and_mode:
            if st.st_uid != euid:
                raise AuthError(
                    EXIT_SEC,
                    "UNSAFE_FILE_PERMS",
                    f"{label} owner UID ({st.st_uid}) does not match EUID ({euid}).",
                )
            if (st.st_mode & 0o022) != 0:
                raise AuthError(
                    EXIT_SEC,
                    "UNSAFE_FILE_PERMS",
                    f"{label} is group/world-writable (mode={stat.S_IMODE(st.st_mode):04o}).",
                )
        result_fd = cur_fd
        cur_fd = -1
        return result_fd, st, cur_path
    finally:
        if cur_fd != -1:
            try:
                os.close(cur_fd)
            except OSError:
                pass


def _resolve_b4l_base_dir(cli_b4l_dir: Optional[str] = None) -> str:
    return cli_b4l_dir or os.environ.get("BASH4LLM_DIR") or ""


def _resolve_config_dir(cli_b4l_dir: Optional[str] = None) -> str:
    if cli_b4l_dir:
        return os.path.join(cli_b4l_dir.rstrip("/"), "config")
    cfg_dir = os.environ.get("BASH4LLM_CONFIG_DIR") or ""
    if cfg_dir:
        return cfg_dir
    b4l_dir = os.environ.get("BASH4LLM_DIR") or ""
    if b4l_dir:
        return os.path.join(b4l_dir.rstrip("/"), "config")
    return ""


def _resolve_validated_tmpdir(
    *,
    cli_tmpdir: Optional[str] = None,
    cli_b4l_dir: Optional[str] = None,
) -> Tuple[int, os.stat_result, str]:
    """
    Selects and securely opens the private tmpdir in deterministic order:
      --tmpdir -> RUN_TMPDIR -> BASH4LLM_TMPDIR -> <BASH4LLM_DIR|--bash4llm-dir>/tmp
    Never uses shared /tmp and never creates directories implicitly.
    """
    b4l_dir = _resolve_b4l_base_dir(cli_b4l_dir)
    if cli_tmpdir:
        raw = cli_tmpdir
    elif cli_b4l_dir:
        raw = os.path.join(cli_b4l_dir.rstrip("/"), "tmp")
    else:
        raw = os.environ.get("RUN_TMPDIR") or os.environ.get("BASH4LLM_TMPDIR") or ""
        if not raw and b4l_dir:
            raw = os.path.join(b4l_dir.rstrip("/"), "tmp")

    if not raw:
        raise AuthError(
            EXIT_TMP,
            "TMPDIR_UNAVAILABLE",
            'RUN_TMPDIR or BASH4LLM_TMPDIR is not set (shared /tmp is forbidden). '
            'Run via "./bash4llm --auth ...", pass --bash4llm-dir <path>, or export '
            'BASH4LLM_TMPDIR="$HOME/bash4llm.d/tmp".',
        )
    try:
        dfd, st, norm = _open_dir_chain_secure(
            raw, label="RUN_TMPDIR/BASH4LLM_TMPDIR", enforce_owner_and_mode=True
        )
    except AuthError as exc:
        if exc.reason == "DIR_NOT_FOUND":
            raise AuthError(
                EXIT_TMP,
                "TMPDIR_UNAVAILABLE",
                f'Private tmpdir does not exist: "{raw}". '
                'Run "./bash4llm --auth ..." or pass --tmpdir/--bash4llm-dir.',
            ) from None
        raise

    try:
        if _is_forbidden_tmp_root(norm):
            raise AuthError(
                EXIT_SEC,
                "TMPDIR_FORBIDDEN",
                f"Temporary directory resides in a forbidden location: {norm}",
            )
        if b4l_dir:
            b_fd = -1
            try:
                b_fd, _, b_norm = _open_dir_chain_secure(
                    b4l_dir, label="BASH4LLM_DIR", enforce_owner_and_mode=True
                )
                if _is_forbidden_tmp_root(b_norm) or not norm.startswith(b_norm.rstrip("/") + "/"):
                    raise AuthError(
                        EXIT_SEC,
                        "TMPDIR_FORBIDDEN",
                        "RUN_TMPDIR/BASH4LLM_TMPDIR must reside inside BASH4LLM_DIR.",
                    )
            finally:
                if b_fd != -1:
                    os.close(b_fd)
    except Exception:
        os.close(dfd)
        raise
    return dfd, st, norm


def _read_fd_bounded(fd: int, max_bytes: int, label: str) -> bytes:
    chunks: List[bytes] = []
    total = 0
    while True:
        chunk = os.read(fd, min(8192, max_bytes + 1 - total))
        if not chunk:
            break
        chunks.append(chunk)
        total += len(chunk)
        if total > max_bytes:
            raise AuthError(EXIT_PARSE, "INVALID_ARG", f"{label} exceeds {max_bytes} bytes.")
    return b"".join(chunks)


def _is_pid_dead(pid: int) -> bool:
    try:
        os.kill(pid, 0)
        return False
    except ProcessLookupError:
        return True
    except PermissionError:
        # Cross-UID EPERM means process exists (conservative: do not remove).
        return False
    except OSError:
        return False


def _cleanup_stale_tmp_files(tmp_fd: int) -> None:
    """Best-effort selective cleanup of orphaned b4l-auth-*.tmp files post-SIGKILL."""
    euid = os.geteuid()
    now = time.time()
    try:
        entries = os.listdir(tmp_fd)
    except OSError:
        return
    flags = os.O_RDONLY | os.O_NOFOLLOW
    if hasattr(os, "O_NONBLOCK"):
        flags |= os.O_NONBLOCK
    for name in entries:
        m = RE_STALE_TMP.match(name)
        if not m:
            continue
        pid = int(m.group(1))
        fd = -1
        try:
            fd = os.open(name, flags, dir_fd=tmp_fd)
            st = os.fstat(fd)
            if not stat.S_ISREG(st.st_mode):
                continue
            if st.st_uid != euid or st.st_nlink != 1:
                continue
            age = now - st.st_mtime
            if age > STALE_TMP_AGE_SEC or _is_pid_dead(pid):
                os.close(fd)
                fd = -1
                os.unlink(name, dir_fd=tmp_fd)
        except OSError:
            continue
        finally:
            if fd != -1:
                try:
                    os.close(fd)
                except OSError:
                    pass


def _read_secure_secret_file(raw_path: str, label: str, max_bytes: int = MAX_TOKEN_FILE_BYTES) -> str:
    if not raw_path or RE_CNTRL.search(raw_path):
        raise AuthError(EXIT_SEC, "CONTROL_CHAR_DETECTED", f"Invalid {label} path.")
    if not os.path.isabs(raw_path):
        try:
            raw_path = os.path.join(os.getcwd(), raw_path)
        except OSError as exc:
            raise AuthError(EXIT_TMP, "DIR_NOT_FOUND", f"Cannot determine cwd for {label} (errno={exc.errno}).") from None
    segments = _validate_raw_abs_path(raw_path, label, reject_trailing_slash=True)
    if not segments:
        raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", f"Invalid {label} path.")
    parent_path = "/" + "/".join(segments[:-1]) if len(segments) > 1 else "/"
    leaf = segments[-1]
    if parent_path == "/":
        raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", f"{label} cannot reside directly in '/'.")

    pfd, _, _ = _open_dir_chain_secure(parent_path, label=f"{label} parent", enforce_owner_and_mode=True)
    fd = -1
    try:
        flags = os.O_RDONLY | os.O_NOFOLLOW
        if hasattr(os, "O_NONBLOCK"):
            flags |= os.O_NONBLOCK
        try:
            fd = os.open(leaf, flags, dir_fd=pfd)
        except OSError as exc:
            if exc.errno == errno.ELOOP:
                raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", f"{label} must not be a symlink.") from None
            if exc.errno == errno.ENOENT:
                raise AuthError(EXIT_TMP, "FILE_NOT_FOUND", f"{label} does not exist.") from None
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", f"Cannot open {label} safely (errno={exc.errno}).") from None

        st = os.fstat(fd)
        euid = os.geteuid()
        if not stat.S_ISREG(st.st_mode):
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", f"{label} must be a regular file.")
        if st.st_uid != euid:
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", f"{label} owner mismatch.")
        if st.st_nlink != 1:
            raise AuthError(EXIT_SEC, "UNSAFE_HARDLINK", f"{label} must not be hard-linked (nlink={st.st_nlink}).")
        if (st.st_mode & 0o022) != 0:
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", f"{label} must not be group/world-writable.")
        if st.st_size == 0 or st.st_size > max_bytes:
            raise AuthError(EXIT_PARSE, "INVALID_ARG", f"{label} is empty or exceeds {max_bytes} bytes.")

        raw = _read_fd_bounded(fd, max_bytes, label)
    finally:
        if fd != -1:
            os.close(fd)
        os.close(pfd)

    try:
        text = raw.decode("utf-8", errors="strict")
    except UnicodeDecodeError:
        raise AuthError(EXIT_SEC, "CONTROL_CHAR_DETECTED", f"{label} is not valid UTF-8.") from None

    if text.endswith("\r\n"):
        text = text[:-2]
    elif text.endswith("\n"):
        text = text[:-1]
    if not text or RE_CNTRL.search(text):
        raise AuthError(EXIT_SEC, "CONTROL_CHAR_DETECTED", f"{label} is empty or contains control characters.")
    return text


def _resolve_out_file_relative(raw_out_path: str, tmp_norm: str) -> Tuple[List[str], List[str], str]:
    """Validates --out-file containment inside tmp_norm (normalizing verified macOS /var)."""
    if not raw_out_path or RE_CNTRL.search(raw_out_path):
        raise AuthError(EXIT_SEC, "CONTROL_CHAR_DETECTED", "Invalid --out-file path.")
    if not os.path.isabs(raw_out_path):
        raise AuthError(EXIT_SEC, "PATH_OUTSIDE_TMPDIR", "--out-file must be an absolute path inside BASH4LLM_TMPDIR.")
    segments = _normalize_darwin_var_segments(
        _validate_raw_abs_path(raw_out_path, "--out-file", reject_trailing_slash=True)
    )
    tmp_segments = _normalize_darwin_var_segments(
        _validate_raw_abs_path(tmp_norm, "RUN_TMPDIR")
    )
    if len(segments) <= len(tmp_segments) or segments[: len(tmp_segments)] != tmp_segments:
        raise AuthError(
            EXIT_SEC,
            "PATH_OUTSIDE_TMPDIR",
            f"--out-file must reside strictly inside {tmp_norm}.",
        )
    rel_segments = segments[len(tmp_segments) :]
    return segments, rel_segments[:-1], rel_segments[-1]


def _precheck_out_file(raw_out_path: str, tmp_fd: int, tmp_norm: str) -> str:
    """
    Pre-flight check before starting browser/TTY/network flows so users never
    burn an authorization code or issue a persistent API key for an invalid target.
    Atomic O_CREAT|O_EXCL|O_NOFOLLOW is still enforced in _write_secret_out_file().
    """
    segments, dir_segs, leaf = _resolve_out_file_relative(raw_out_path, tmp_norm)
    cur_fd = os.dup(tmp_fd)
    try:
        euid = os.geteuid()
        for seg in dir_segs:
            try:
                next_fd = os.open(seg, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=cur_fd)
            except OSError as exc:
                if exc.errno == errno.ENOENT:
                    raise AuthError(EXIT_TMP, "DIR_NOT_FOUND", "--out-file parent directory does not exist.") from None
                raise AuthError(
                    EXIT_SEC if exc.errno in (errno.ELOOP, errno.ENOTDIR, errno.EACCES) else EXIT_TMP,
                    "UNSAFE_FILE_TYPE" if exc.errno in (errno.ELOOP, errno.ENOTDIR, errno.EACCES) else "TMPDIR_UNAVAILABLE",
                    f"Cannot traverse --out-file parent directory (errno={exc.errno}).",
                ) from None
            st_d = os.fstat(next_fd)
            if not stat.S_ISDIR(st_d.st_mode) or st_d.st_uid != euid or (st_d.st_mode & 0o022) != 0:
                os.close(next_fd)
                raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", "--out-file parent directory failed security check.")
            os.close(cur_fd)
            cur_fd = next_fd

        try:
            existing = os.lstat(leaf, dir_fd=cur_fd)
        except FileNotFoundError:
            return "/" + "/".join(segments)
        except OSError as exc:
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", f"Cannot inspect --out-file target (errno={exc.errno}).") from None

        if stat.S_ISLNK(existing.st_mode):
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", "--out-file target must not be a symlink.")
        raise AuthError(EXIT_TMP, "OUT_FILE_EXISTS", "--out-file already exists (refusing to overwrite).")
    finally:
        os.close(cur_fd)


def _write_secret_out_file(raw_out_path: str, secret: str, tmp_fd: int, tmp_norm: str) -> str:
    """
    Writes secret exclusively inside the already-opened tmp_fd hierarchy using
    dir_fd + O_DIRECTORY + O_NOFOLLOW + O_CREAT | O_EXCL | O_NOFOLLOW (mode 0600).
    Refuses overwriting existing files or escaping tmp_norm.
    """
    segments, dir_segs, leaf = _resolve_out_file_relative(raw_out_path, tmp_norm)
    cur_fd = os.dup(tmp_fd)
    fd = -1
    created = False
    try:
        euid = os.geteuid()
        for seg in dir_segs:
            try:
                next_fd = os.open(seg, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=cur_fd)
            except OSError as exc:
                raise AuthError(
                    EXIT_SEC if exc.errno == errno.ELOOP else EXIT_TMP,
                    "UNSAFE_FILE_TYPE" if exc.errno == errno.ELOOP else "DIR_NOT_FOUND",
                    f"Cannot traverse --out-file parent directory (errno={exc.errno}).",
                ) from None
            st_d = os.fstat(next_fd)
            if not stat.S_ISDIR(st_d.st_mode) or st_d.st_uid != euid or (st_d.st_mode & 0o022) != 0:
                os.close(next_fd)
                raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", "--out-file parent directory failed security check.")
            os.close(cur_fd)
            cur_fd = next_fd

        try:
            fd = os.open(
                leaf,
                os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                0o600,
                dir_fd=cur_fd,
            )
            created = True
        except FileExistsError:
            raise AuthError(EXIT_TMP, "OUT_FILE_EXISTS", "--out-file already exists (refusing to overwrite).") from None
        except OSError as exc:
            raise AuthError(
                EXIT_SEC if exc.errno == errno.ELOOP else EXIT_TMP,
                "UNSAFE_FILE_TYPE" if exc.errno == errno.ELOOP else "TMPDIR_UNAVAILABLE",
                f"Failed to create --out-file safely (errno={exc.errno}).",
            ) from None

        st_f = os.fstat(fd)
        if not stat.S_ISREG(st_f.st_mode) or st_f.st_uid != euid or st_f.st_nlink != 1:
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", "Created --out-file failed fstat validation.")
        os.fchmod(fd, 0o600)

        payload = secret.encode("utf-8")
        view = memoryview(payload)
        written = 0
        while written < len(payload):
            _check_interrupted()
            n = os.write(fd, view[written:])
            if n <= 0:
                raise AuthError(EXIT_TMP, "TMPDIR_UNAVAILABLE", "Short write to --out-file.")
            written += n
        os.fsync(fd)
        return "/" + "/".join(segments)
    except Exception:
        if created:
            try:
                os.unlink(leaf, dir_fd=cur_fd)
            except OSError:
                pass
        raise
    finally:
        if fd != -1:
            os.close(fd)
        os.close(cur_fd)


def _is_valid_hostname(host: str) -> bool:
    if not host or len(host) > 253 or host.startswith("-") or host.endswith("-") or ".." in host:
        return False
    if host.startswith(".") or host.endswith("."):
        return False
    if not RE_HOSTNAME.match(host):
        return False
    for label in host.split("."):
        if not label or len(label) > 63 or label.startswith("-") or label.endswith("-"):
            return False
    return True


def _load_allowed_custom_hosts(cli_b4l_dir: Optional[str] = None) -> set[str]:
    cfg_dir = _resolve_config_dir(cli_b4l_dir)
    if not cfg_dir:
        return set()
    allow_file = os.path.join(cfg_dir, ALLOWED_HOSTS_FILENAME)
    if not os.path.isabs(allow_file):
        raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", "auth-allowed-hosts path must be absolute.")
    segs = _validate_raw_abs_path(allow_file, ALLOWED_HOSTS_FILENAME, reject_trailing_slash=True)
    if len(segs) < 2:
        raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", "auth-allowed-hosts cannot reside directly in '/'.")
    parent = "/" + "/".join(segs[:-1])
    try:
        pfd, _, _ = _open_dir_chain_secure(parent, label="config dir", enforce_owner_and_mode=True)
    except AuthError as exc:
        if exc.reason == "DIR_NOT_FOUND":
            return set()
        raise

    fd = -1
    try:
        flags = os.O_RDONLY | os.O_NOFOLLOW
        if hasattr(os, "O_NONBLOCK"):
            flags |= os.O_NONBLOCK
        try:
            fd = os.open(segs[-1], flags, dir_fd=pfd)
        except OSError as exc:
            if exc.errno == errno.ENOENT:
                return set()
            if exc.errno == errno.ELOOP:
                raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", "auth-allowed-hosts must not be a symlink.") from None
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", f"Cannot open auth-allowed-hosts safely (errno={exc.errno}).") from None

        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", "auth-allowed-hosts must be a regular file.")
        if st.st_uid != os.geteuid():
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", "auth-allowed-hosts owner UID mismatch.")
        if st.st_nlink != 1:
            raise AuthError(EXIT_SEC, "UNSAFE_HARDLINK", "auth-allowed-hosts must not be hard-linked.")
        if (st.st_mode & 0o022) != 0:
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", "auth-allowed-hosts must not be group/world-writable.")
        if st.st_size > MAX_CONFIG_FILE_BYTES:
            raise AuthError(EXIT_PARSE, "INVALID_ARG", "auth-allowed-hosts exceeds 65536 bytes.")
        raw_bytes = _read_fd_bounded(fd, MAX_CONFIG_FILE_BYTES, ALLOWED_HOSTS_FILENAME)
    finally:
        if fd != -1:
            os.close(fd)
        os.close(pfd)

    try:
        raw = raw_bytes.decode("utf-8", errors="strict")
    except UnicodeDecodeError:
        raise AuthError(EXIT_SEC, "CONTROL_CHAR_DETECTED", "auth-allowed-hosts is not valid UTF-8.") from None

    hosts: set[str] = set()
    for line in raw.splitlines():
        if RE_CNTRL.search(line):
            raise AuthError(EXIT_SEC, "CONTROL_CHAR_DETECTED", "Control character detected in auth-allowed-hosts.")
        item = line.strip().lower()
        if not item or item.startswith("#"):
            continue
        if not _is_valid_hostname(item):
            raise AuthError(EXIT_PARSE, "INVALID_ARG", f"Invalid hostname in auth-allowed-hosts: {item}")
        hosts.add(item)
    return hosts


def _detect_vault_state(cli_b4l_dir: Optional[str] = None) -> int:
    """Returns 0=absent, 1=present, 2=unsafe symlink (never reads or decrypts keys)."""
    env_state = os.environ.get("B4L_VAULT_STATE")
    if env_state in ("0", "1", "2") and not cli_b4l_dir:
        return int(env_state)
    cfg_dir = _resolve_config_dir(cli_b4l_dir)
    if not cfg_dir:
        return 0
    for name in ("keys.enc", "keys.dat"):
        p = os.path.join(cfg_dir, name)
        try:
            st = os.lstat(p)
        except OSError:
            continue
        if stat.S_ISLNK(st.st_mode):
            return 2
        if stat.S_ISREG(st.st_mode):
            return 1
    return 0


# -----------------------------------------------------------------------------
# Public-only defaults store: auth-defaults.json (ZERO secrets allowed)
# -----------------------------------------------------------------------------

def _json_no_duplicate_keys(pairs: List[Tuple[str, Any]]) -> Dict[str, Any]:
    obj: Dict[str, Any] = {}
    for k, v in pairs:
        if k in obj:
            raise AuthError(EXIT_PARSE, "INVALID_OAUTH_RESPONSE", "Duplicate JSON key detected.")
        obj[k] = v
    return obj


def _validate_defaults_doc(doc: Any) -> Dict[str, Dict[str, str]]:
    if not isinstance(doc, dict):
        raise AuthError(EXIT_SEC, "INVALID_ARG", "auth-defaults.json must be a JSON object.")
    extra_top = set(doc.keys()) - {"schema_version", "profiles"}
    if extra_top:
        raise AuthError(EXIT_SEC, "INVALID_ARG", "Unexpected top-level key in auth-defaults.json.")
    ver = doc.get("schema_version")
    if isinstance(ver, bool) or ver != DEFAULTS_SCHEMA_VERSION:
        raise AuthError(EXIT_PARSE, "INVALID_ARG", "Unsupported schema_version in auth-defaults.json.")
    raw_profiles = doc.get("profiles")
    if not isinstance(raw_profiles, dict):
        raise AuthError(EXIT_PARSE, "INVALID_ARG", "auth-defaults.json 'profiles' must be an object.")

    cleaned: Dict[str, Dict[str, str]] = {}
    for pid, entry in raw_profiles.items():
        if not isinstance(pid, str) or pid not in PROFILES:
            raise AuthError(EXIT_SEC, "INVALID_PROFILE", f"Unknown profile in auth-defaults.json: {pid}")
        if not isinstance(entry, dict):
            raise AuthError(EXIT_PARSE, "INVALID_ARG", f"Invalid defaults entry for profile: {pid}")
        extra_keys = set(entry.keys()) - ALLOWED_DEFAULT_FIELDS
        if extra_keys:
            raise AuthError(
                EXIT_SEC,
                "INVALID_ARG",
                f"Disallowed field(s) in auth-defaults.json for '{pid}' (public metadata only).",
            )
        profile = PROFILES[pid]
        norm_entry: Dict[str, str] = {}
        if "client_id" in entry:
            cid = entry["client_id"]
            if not isinstance(cid, str) or not RE_CLIENT_ID.match(cid):
                raise AuthError(EXIT_PARSE, "INVALID_ARG", f"Invalid default client_id for '{pid}'.")
            norm_entry["client_id"] = cid
        if "scope" in entry:
            sc = entry["scope"]
            if not isinstance(sc, str) or not sc:
                raise AuthError(EXIT_PARSE, "INVALID_ARG", f"Invalid default scope for '{pid}'.")
            valid_sc = _validate_scope(profile, sc)
            if valid_sc:
                norm_entry["scope"] = valid_sc
        if "redirect_uri" in entry:
            ruri = entry["redirect_uri"]
            if not isinstance(ruri, str) or "loopback" not in profile.allowed_flows:
                raise AuthError(EXIT_PARSE, "INVALID_ARG", f"Default redirect_uri not permitted for '{pid}'.")
            _parse_loopback_redirect_uri(ruri, profile)
            norm_entry["redirect_uri"] = ruri
        if norm_entry:
            cleaned[pid] = norm_entry
    return cleaned


def _open_defaults_parent_dir(cli_b4l_dir: Optional[str]) -> Tuple[int, str]:
    cfg_dir = _resolve_config_dir(cli_b4l_dir)
    if not cfg_dir:
        raise AuthError(
            EXIT_TMP,
            "DIR_NOT_FOUND",
            "BASH4LLM_CONFIG_DIR / BASH4LLM_DIR is not set; cannot locate auth-defaults.json.",
        )
    if not os.path.isabs(cfg_dir):
        raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", "Config directory must be an absolute path.")
    pfd, _, norm_cfg = _open_dir_chain_secure(cfg_dir, label="config dir", enforce_owner_and_mode=True)
    if _is_forbidden_tmp_root(norm_cfg):
        os.close(pfd)
        raise AuthError(EXIT_SEC, "TMPDIR_FORBIDDEN", "Config directory resides in a forbidden location.")
    return pfd, norm_cfg


def _load_defaults_profiles(cli_b4l_dir: Optional[str]) -> Dict[str, Dict[str, str]]:
    cfg_dir = _resolve_config_dir(cli_b4l_dir)
    if not cfg_dir:
        return {}
    try:
        pfd, _ = _open_defaults_parent_dir(cli_b4l_dir)
    except AuthError as exc:
        if exc.reason == "DIR_NOT_FOUND":
            return {}
        raise

    fd = -1
    try:
        flags = os.O_RDONLY | os.O_NOFOLLOW
        if hasattr(os, "O_NONBLOCK"):
            flags |= os.O_NONBLOCK
        try:
            fd = os.open(DEFAULTS_FILENAME, flags, dir_fd=pfd)
        except OSError as exc:
            if exc.errno == errno.ENOENT:
                return {}
            if exc.errno == errno.ELOOP:
                raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", "auth-defaults.json must not be a symlink.") from None
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", f"Cannot open auth-defaults.json (errno={exc.errno}).") from None

        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", "auth-defaults.json must be a regular file.")
        if st.st_uid != os.geteuid():
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", "auth-defaults.json owner UID mismatch.")
        if st.st_nlink != 1:
            raise AuthError(EXIT_SEC, "UNSAFE_HARDLINK", "auth-defaults.json must not be hard-linked.")
        if (st.st_mode & 0o022) != 0:
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", "auth-defaults.json must not be group/world-writable.")
        if st.st_size == 0 or st.st_size > MAX_DEFAULTS_FILE_BYTES:
            raise AuthError(EXIT_PARSE, "INVALID_ARG", "auth-defaults.json is empty or exceeds size limit.")
        raw = _read_fd_bounded(fd, MAX_DEFAULTS_FILE_BYTES, DEFAULTS_FILENAME)
    finally:
        if fd != -1:
            os.close(fd)
        os.close(pfd)

    try:
        parsed = json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=_json_no_duplicate_keys)
    except (UnicodeDecodeError, json.JSONDecodeError, AuthError):
        raise AuthError(EXIT_PARSE, "MALFORMED_JSON", "auth-defaults.json contains invalid JSON or duplicate keys.") from None
    return _validate_defaults_doc(parsed)


def _save_defaults_profiles(profiles_map: Dict[str, Dict[str, str]], cli_b4l_dir: Optional[str]) -> str:
    doc = {"schema_version": DEFAULTS_SCHEMA_VERSION, "profiles": profiles_map}
    validated = _validate_defaults_doc(doc)
    payload = (json.dumps({"schema_version": DEFAULTS_SCHEMA_VERSION, "profiles": validated}, indent=2, sort_keys=True) + "\n").encode("utf-8")
    if len(payload) > MAX_DEFAULTS_FILE_BYTES:
        raise AuthError(EXIT_PARSE, "INVALID_ARG", "auth-defaults.json exceeds size limit.")

    pfd, norm_cfg = _open_defaults_parent_dir(cli_b4l_dir)
    tmp_name = f".b4l-defaults-{os.getpid()}-{secrets.token_hex(8)}.tmp"
    tfd = -1
    created = False
    try:
        try:
            existing = os.lstat(DEFAULTS_FILENAME, dir_fd=pfd)
        except FileNotFoundError:
            existing = None
        if existing is not None:
            if stat.S_ISLNK(existing.st_mode) or not stat.S_ISREG(existing.st_mode):
                raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", "Existing auth-defaults.json is not a regular file.")
            if existing.st_uid != os.geteuid():
                raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", "Existing auth-defaults.json owner UID mismatch.")
            if existing.st_nlink != 1:
                raise AuthError(EXIT_SEC, "UNSAFE_HARDLINK", "Existing auth-defaults.json must not be hard-linked.")

        tfd = os.open(tmp_name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=pfd)
        created = True
        st_t = os.fstat(tfd)
        if not stat.S_ISREG(st_t.st_mode) or st_t.st_uid != os.geteuid() or st_t.st_nlink != 1:
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", "Temp auth-defaults file failed fstat validation.")
        os.fchmod(tfd, 0o600)
        view = memoryview(payload)
        written = 0
        while written < len(payload):
            n = os.write(tfd, view[written:])
            if n <= 0:
                raise AuthError(EXIT_TMP, "TMPDIR_UNAVAILABLE", "Short write to auth-defaults.json.")
            written += n
        os.fsync(tfd)
        os.close(tfd)
        tfd = -1
        if os.replace in os.supports_dir_fd:
            os.replace(tmp_name, DEFAULTS_FILENAME, src_dir_fd=pfd, dst_dir_fd=pfd)
        else:
            os.replace(os.path.join(norm_cfg, tmp_name), os.path.join(norm_cfg, DEFAULTS_FILENAME))
        created = False
        return os.path.join(norm_cfg, DEFAULTS_FILENAME)
    finally:
        if tfd != -1:
            os.close(tfd)
        if created:
            try:
                os.unlink(tmp_name, dir_fd=pfd)
            except OSError:
                pass
        os.close(pfd)


def _clear_defaults_profiles(profile_id: Optional[str], cli_b4l_dir: Optional[str]) -> str:
    if profile_id is not None:
        _get_profile(profile_id)
        current = _load_defaults_profiles(cli_b4l_dir)
        if profile_id not in current:
            return "absent"
        del current[profile_id]
        if current:
            _save_defaults_profiles(current, cli_b4l_dir)
            return "updated"
    try:
        pfd, _ = _open_defaults_parent_dir(cli_b4l_dir)
    except AuthError as exc:
        if exc.reason == "DIR_NOT_FOUND":
            return "absent"
        raise
    try:
        try:
            st = os.lstat(DEFAULTS_FILENAME, dir_fd=pfd)
        except FileNotFoundError:
            return "absent"
        if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_TYPE", "auth-defaults.json is not a regular file.")
        if st.st_uid != os.geteuid():
            raise AuthError(EXIT_SEC, "UNSAFE_FILE_PERMS", "auth-defaults.json owner UID mismatch.")
        os.unlink(DEFAULTS_FILENAME, dir_fd=pfd)
        return "deleted"
    finally:
        os.close(pfd)


def _update_profile_defaults(
    profile: ProviderProfile,
    *,
    client_id: Optional[str],
    scope: Optional[str],
    redirect_uri: Optional[str],
    cli_b4l_dir: Optional[str],
    diag: Diagnostics,
) -> None:
    entry: Dict[str, str] = {}
    if client_id:
        entry["client_id"] = client_id
    if scope:
        entry["scope"] = scope
    if redirect_uri and "loopback" in profile.allowed_flows:
        entry["redirect_uri"] = redirect_uri
    if not entry:
        diag.emit("INFO", 0, "DEFAULTS_UNCHANGED", f'No public defaults to save for profile "{profile.profile_id}".')
        return
    current = _load_defaults_profiles(cli_b4l_dir)
    merged = dict(current.get(profile.profile_id, {}))
    merged.update(entry)
    current[profile.profile_id] = merged
    saved_path = _save_defaults_profiles(current, cli_b4l_dir)
    diag.emit(
        "INFO",
        0,
        "DEFAULTS_SAVED",
        f'Saved non-secret public defaults for "{profile.profile_id}" to {saved_path} (mode 0600).',
        profile=profile.profile_id,
        mandatory=True,
    )


# -----------------------------------------------------------------------------
# URL validation & hardened HTTP client
# -----------------------------------------------------------------------------

def _validate_url(
    url: str,
    *,
    allow_insecure_loopback: bool = False,
    label: str = "URL",
) -> urllib.parse.SplitResult:
    if not url or RE_CNTRL.search(url) or any(ch.isspace() for ch in url) or "\\" in url:
        raise AuthError(EXIT_SEC, "DISALLOWED_URL", f"Invalid characters in {label}.")
    parts = urllib.parse.urlsplit(url)
    scheme = parts.scheme.lower()
    if not parts.netloc or "@" in parts.netloc or "%" in parts.netloc:
        raise AuthError(EXIT_SEC, "DISALLOWED_URL", f"Invalid authority in {label}.")
    try:
        port = parts.port
    except ValueError:
        raise AuthError(EXIT_SEC, "DISALLOWED_URL", f"Invalid port in {label}.") from None
    if port is not None and not (1 <= port <= 65535):
        raise AuthError(EXIT_SEC, "DISALLOWED_URL", f"Port out of range in {label}.")

    host = (parts.hostname or "").lower()
    try:
        ipaddress.ip_address(host)
    except ValueError:
        if not _is_valid_hostname(host):
            raise AuthError(EXIT_SEC, "DISALLOWED_URL", f"Invalid hostname in {label}.") from None

    if scheme == "https":
        return parts
    if scheme == "http" and allow_insecure_loopback and host in ("127.0.0.1", "::1"):
        return parts
    raise AuthError(EXIT_SEC, "NON_HTTPS_ENDPOINT", f"{label} must use https://.")


def _check_non_private_ip(ip_str: str) -> None:
    addr = ipaddress.ip_address(ip_str)
    if isinstance(addr, ipaddress.IPv6Address):
        if addr.ipv4_mapped is not None:
            _check_non_private_ip(str(addr.ipv4_mapped))
            return
        if addr.sixtofour is not None:
            _check_non_private_ip(str(addr.sixtofour))
            return
        if addr.teredo is not None:
            _check_non_private_ip(str(addr.teredo[1]))
            return

    # Explicit RFC 6598 CGNAT check + is_global handles Python 3.10..3.14 differences.
    is_cgnat = isinstance(addr, ipaddress.IPv4Address) and addr in _CGNAT_NET
    if (
        is_cgnat
        or not addr.is_global
        or addr.is_loopback
        or addr.is_private
        or addr.is_link_local
        or addr.is_multicast
        or addr.is_unspecified
        or addr.is_reserved
    ):
        raise AuthError(
            EXIT_SEC,
            "PRIVATE_ENDPOINT_BLOCKED",
            f"Custom endpoint resolved to disallowed non-public IP address ({addr}).",
        )


def _validate_custom_token_url(
    url: str,
    *,
    allow_custom_endpoint: bool,
    allow_insecure_loopback_test: bool,
    cli_b4l_dir: Optional[str],
    diag: Diagnostics,
) -> urllib.parse.SplitResult:
    """
    Validates custom HTTPS endpoint URL against allowlist and non-public IP checks.
    Residual limit: stdlib urllib performs its own DNS lookup after getaddrinfo(),
    so DNS rebinding cannot be fully eliminated without a custom socket connector.
    """
    parts = _validate_url(url, allow_insecure_loopback=allow_insecure_loopback_test, label="--token-url")
    host = (parts.hostname or "").lower()
    allowed_hosts = _load_allowed_custom_hosts(cli_b4l_dir)
    if not allow_custom_endpoint and host not in allowed_hosts:
        raise AuthError(
            EXIT_SEC,
            "CUSTOM_ENDPOINT_NOT_ALLOWED",
            "Generic profiles require --allow-custom-endpoint or host listed in auth-allowed-hosts.",
        )
    # Bypass non-public IP check ONLY for literal 127.0.0.1 / ::1 in offline loopback tests.
    is_literal_loopback = host in ("127.0.0.1", "::1")
    if not (allow_insecure_loopback_test and is_literal_loopback):
        try:
            _check_non_private_ip(host)
        except ValueError:
            port = parts.port or 443
            try:
                infos = socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)
            except socket.gaierror:
                raise AuthError(EXIT_NETWORK, "NETWORK_ERROR", f"Unable to resolve custom endpoint host: {host}") from None
            if not infos:
                raise AuthError(EXIT_NETWORK, "NETWORK_ERROR", f"No address resolved for custom endpoint host: {host}")
            for info in infos:
                sockaddr = info[4]
                if sockaddr:
                    _check_non_private_ip(sockaddr[0])
    diag.emit(
        "NOTICE",
        0,
        "CUSTOM_ENDPOINT_CONFIRM",
        MSG_CUSTOM_ENDPOINT.format(host=host, path=parts.path or "/"),
        mandatory=True,
    )
    return parts


def _read_bounded_body(stream: Any, limit: int) -> bytes:
    chunks: List[bytes] = []
    total = 0
    while True:
        _check_interrupted()
        chunk = stream.read(min(8192, limit + 1 - total))
        if not chunk:
            break
        chunks.append(chunk)
        total += len(chunk)
        if total > limit:
            raise AuthError(EXIT_PARSE, "RESPONSE_TOO_LARGE", f"HTTP response exceeded {limit} bytes.")
    return b"".join(chunks)


def _extract_safe_oauth_error(raw: bytes) -> Optional[str]:
    """Extracts only allowlisted RFC 6749 error codes; never echoes raw error bodies."""
    try:
        data = json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=_json_no_duplicate_keys)
    except (UnicodeDecodeError, json.JSONDecodeError, AuthError):
        return None
    if not isinstance(data, dict):
        return None
    err = data.get("error")
    if isinstance(err, str) and RE_OAUTH_ERROR.match(err):
        return err
    return None


def _http_post(
    url: str,
    body_bytes: bytes,
    content_type: str,
    timeout: float,
    *,
    allow_insecure_loopback: bool = False,
    expect_json: bool = True,
) -> Tuple[int, Optional[Dict[str, Any]], Optional[str]]:
    """
    Executes an HTTPS POST without following redirects.
    Returns (http_status, parsed_json_dict_or_none, safe_oauth_error_code_or_none).
    """
    parts = _validate_url(url, allow_insecure_loopback=allow_insecure_loopback, label="token/auth URL")
    _check_interrupted()

    req = urllib.request.Request(url, data=body_bytes, method="POST")
    req.add_header("Content-Type", content_type)
    req.add_header("Accept", "application/json")
    req.add_header("User-Agent", f"Bash4LLM-OAuthSTS/{HELPER_VERSION}")

    handlers: List[Any] = [_NoRedirectHandler()]
    if parts.scheme.lower() == "https":
        ctx = ssl.create_default_context()
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        handlers.append(urllib.request.HTTPSHandler(context=ctx))
    elif parts.hostname in ("127.0.0.1", "::1"):
        handlers.append(urllib.request.ProxyHandler({}))

    opener = urllib.request.build_opener(*handlers)
    try:
        with opener.open(req, timeout=timeout) as resp:
            status = int(resp.getcode() or 0)
            ctype = (resp.headers.get("Content-Type") or "").split(";")[0].strip().lower()
            raw = _read_bounded_body(resp, MAX_RESPONSE_BYTES)
    except _RedirectBlockedError:
        raise AuthError(EXIT_SEC, "REDIRECT_BLOCKED", "Authorization endpoint attempted an HTTP redirect (blocked).") from None
    except urllib.error.HTTPError as exc:
        status = int(exc.code or 0)
        raw_err = b""
        try:
            raw_err = _read_bounded_body(exc, 65536)
        except AuthError:
            pass
        finally:
            try:
                exc.close()
            except Exception:
                pass
        if status in (301, 302, 303, 307, 308):
            raise AuthError(EXIT_SEC, "REDIRECT_BLOCKED", f"HTTP redirect {status} blocked.") from None
        err_code = _extract_safe_oauth_error(raw_err)
        return status, None, err_code
    except ssl.SSLError:
        raise AuthError(EXIT_NETWORK, "TLS_ERROR", "TLS handshake or certificate verification failed.") from None
    except (socket.timeout, TimeoutError):
        raise AuthError(EXIT_NETWORK, "HTTP_TIMEOUT", "HTTP request timed out.") from None
    except urllib.error.URLError as exc:
        if isinstance(exc.reason, ssl.SSLError):
            raise AuthError(EXIT_NETWORK, "TLS_ERROR", "TLS handshake or certificate verification failed.") from None
        if isinstance(exc.reason, (socket.timeout, TimeoutError)):
            raise AuthError(EXIT_NETWORK, "HTTP_TIMEOUT", "HTTP request timed out.") from None
        raise AuthError(EXIT_NETWORK, "NETWORK_ERROR", "Network connection to authorization endpoint failed.") from None
    except (http.client.HTTPException, OSError):
        raise AuthError(EXIT_NETWORK, "NETWORK_ERROR", "HTTP transport error.") from None

    if not raw:
        return status, {}, None
    if not expect_json and ctype != "application/json":
        err_code = _extract_safe_oauth_error(raw) if raw.lstrip().startswith(b"{") else None
        return status, None, err_code
    if ctype and ctype != "application/json":
        raise AuthError(EXIT_PARSE, "INVALID_OAUTH_RESPONSE", f"Unexpected Content-Type from server: {ctype}.")
    try:
        parsed = json.loads(raw.decode("utf-8", errors="strict"), object_pairs_hook=_json_no_duplicate_keys)
    except (UnicodeDecodeError, json.JSONDecodeError):
        raise AuthError(EXIT_PARSE, "MALFORMED_JSON", "Malformed JSON in authorization server response.") from None
    if not isinstance(parsed, dict):
        raise AuthError(EXIT_PARSE, "INVALID_OAUTH_RESPONSE", "Authorization server response must be a JSON object.")
    err_field = parsed.get("error")
    err_code = err_field if isinstance(err_field, str) and RE_OAUTH_ERROR.match(err_field) else None
    return status, parsed, err_code


def _map_oauth_error(err_code: Optional[str], status: int) -> AuthError:
    mapping = {
        "access_denied": (EXIT_API, "ACCESS_DENIED", "Authorization denied by user or policy."),
        "expired_token": (EXIT_API, "EXPIRED_TOKEN", "Device or authorization code expired."),
        "invalid_grant": (EXIT_API, "INVALID_GRANT", "Authorization grant rejected as invalid or expired."),
        "invalid_client": (EXIT_API, "INVALID_CLIENT", "Client identifier rejected by authorization server."),
        "invalid_scope": (EXIT_API, "INVALID_SCOPE", "Requested scope rejected by authorization server."),
    }
    if err_code in mapping:
        c, r, m = mapping[err_code]
        return AuthError(c, r, m)
    if err_code:
        return AuthError(EXIT_API, "OAUTH_ERROR", f"Authorization server returned error: {err_code}.")
    return AuthError(EXIT_API, "HTTP_STATUS_ERROR", f"Unexpected HTTP status {status} from authorization server.")


# -----------------------------------------------------------------------------
# PKCE S256 & Quiet Loopback Callback Server (RFC 7636 / RFC 8252)
# -----------------------------------------------------------------------------

def _generate_pkce_s256() -> Tuple[str, str]:
    verifier = secrets.token_urlsafe(48)
    if not RE_VERIFIER.match(verifier):
        raise AuthError(EXIT_TMP, "INVALID_ARG", "Generated PKCE verifier failed format check.")
    digest = hashlib.sha256(verifier.encode("ascii")).digest()
    challenge = base64.urlsafe_b64encode(digest).rstrip(b"=").decode("ascii")
    return verifier, challenge


def _detect_browser_launchers() -> List[str]:
    is_termux, _ = _detect_env_hints()
    if sys.platform == "darwin":
        candidates = ["open"]
    elif is_termux:
        candidates = ["termux-open-url", "xdg-open"]
    else:
        candidates = ["xdg-open"]
    return [c for c in candidates if shutil.which(c)]


def _try_open_browser(url: str, diag: Diagnostics) -> None:
    try:
        _validate_url(url, allow_insecure_loopback=False, label="browser URL")
    except AuthError:
        return
    for name in _detect_browser_launchers():
        bin_path = shutil.which(name)
        if not bin_path:
            continue
        try:
            subprocess.run(
                [bin_path, url],
                shell=False,
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=10,
                check=False,
            )
            return
        except (OSError, subprocess.SubprocessError):
            continue
    diag.emit("INFO", 0, "BROWSER_UNAVAILABLE", "No browser launcher succeeded; open the URL manually.")


class _QuietLoopbackHTTPServer(http.server.HTTPServer):
    allow_reuse_address = False

    def __init__(
        self,
        server_address: Tuple[str, int],
        handler_class: type[http.server.BaseHTTPRequestHandler],
        *,
        expected_host: str,
        expected_path: str,
        expected_state: str,
        abort_on_stateless_error: bool,
        shared_lock: Optional[threading.Lock] = None,
        done_event: Optional[threading.Event] = None,
        result_holder: Optional[Dict[str, Optional[str]]] = None,
    ) -> None:
        self.expected_host = expected_host
        self.expected_path = expected_path
        self.expected_state = expected_state
        self.abort_on_stateless_error = abort_on_stateless_error
        self.shared_lock = shared_lock if shared_lock is not None else threading.Lock()
        self.done_event = done_event if done_event is not None else threading.Event()
        self.result_holder = result_holder if result_holder is not None else {}
        super().__init__(server_address, handler_class)

    def handle_error(self, request: Any, client_address: Any) -> None:
        # Never dump tracebacks or request lines to stderr.
        return


class _QuietLoopbackHTTPServerV6(_QuietLoopbackHTTPServer):
    address_family = socket.AF_INET6

    def server_bind(self) -> None:
        if hasattr(socket, "IPV6_V6ONLY"):
            self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
        super().server_bind()


class _QuietCallbackHandler(http.server.BaseHTTPRequestHandler):
    server_version = "b4l"
    sys_version = ""

    def setup(self) -> None:
        super().setup()
        try:
            self.connection.settimeout(LOOPBACK_CONN_TIMEOUT_SEC)
        except OSError:
            pass

    def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
        return

    def log_request(self, code: Any = "-", size: Any = "-") -> None:
        return

    def log_error(self, format: str, *args: Any) -> None:  # noqa: A002
        return

    def _send_minimal(self, status: int, body: bytes) -> None:
        try:
            self.send_response(status)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Pragma", "no-cache")
            self.send_header("Content-Security-Policy", "default-src 'none'")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Referrer-Policy", "no-referrer")
            self.end_headers()
            self.wfile.write(body)
        except OSError:
            pass

    def _state_matches(self, got_state: str, expected_state: str) -> bool:
        return hmac.compare_digest(got_state.encode("utf-8"), expected_state.encode("utf-8"))

    def do_GET(self) -> None:  # noqa: N802
        srv: _QuietLoopbackHTTPServer = self.server  # type: ignore[assignment]
        if len(self.path) > MAX_REQUEST_LINE_LEN:
            self._send_minimal(400, b"Bad request.\n")
            return

        hosts = self.headers.get_all("Host") or []
        if len(hosts) != 1 or hosts[0].strip().lower() != srv.expected_host.lower():
            self._send_minimal(400, b"Invalid host.\n")
            return

        parsed = urllib.parse.urlsplit(self.path)
        if parsed.path != srv.expected_path:
            self._send_minimal(404, b"Not found.\n")
            return

        qs = urllib.parse.parse_qs(parsed.query, keep_blank_values=True, strict_parsing=False)
        for key in ("code", "state", "error"):
            if key in qs and len(qs[key]) != 1:
                self._send_minimal(400, b"Duplicate parameter.\n")
                return

        got_state = qs["state"][0] if "state" in qs else None
        if "error" in qs:
            raw_err = qs["error"][0].strip().lower()
            safe_err = raw_err if RE_OAUTH_ERROR.match(raw_err) else "access_denied"
            if got_state is not None:
                if not self._state_matches(got_state, srv.expected_state):
                    self._send_minimal(400, b"State mismatch.\n")
                    return
                with srv.shared_lock:
                    if not srv.done_event.is_set():
                        srv.result_holder["error"] = safe_err
                        srv.done_event.set()
                self._send_minimal(200, b"Authorization declined. You may close this tab.\n")
                return
            if srv.abort_on_stateless_error:
                with srv.shared_lock:
                    if not srv.done_event.is_set():
                        srv.result_holder["error"] = safe_err
                        srv.done_event.set()
                self._send_minimal(200, b"Authorization declined. You may close this tab.\n")
                return
            self._send_minimal(400, b"Missing state.\n")
            return

        if "code" not in qs or got_state is None:
            self._send_minimal(400, b"Missing required parameters.\n")
            return
        if not self._state_matches(got_state, srv.expected_state):
            self._send_minimal(400, b"State mismatch.\n")
            return
        code = qs["code"][0]
        if not code or len(code) > MAX_CODE_LEN or RE_CNTRL.search(code):
            self._send_minimal(400, b"Invalid authorization code.\n")
            return

        with srv.shared_lock:
            if not srv.done_event.is_set():
                srv.result_holder["code"] = code
                srv.done_event.set()
        self._send_minimal(200, b"Authorization response received. You may close this tab.\n")

    def do_POST(self) -> None:  # noqa: N802
        self._send_minimal(405, b"Method not allowed.\n")

    def do_PUT(self) -> None:  # noqa: N802
        self._send_minimal(405, b"Method not allowed.\n")

    def do_DELETE(self) -> None:  # noqa: N802
        self._send_minimal(405, b"Method not allowed.\n")

    def do_HEAD(self) -> None:  # noqa: N802
        self._send_minimal(405, b"Method not allowed.\n")

    def do_OPTIONS(self) -> None:  # noqa: N802
        self._send_minimal(405, b"Method not allowed.\n")

    def send_error(self, code: int, message: Optional[str] = None, explain: Optional[str] = None) -> None:
        self._send_minimal(code, b"Error.\n")


def _parse_loopback_redirect_uri(redirect_uri: Optional[str], profile: ProviderProfile) -> Tuple[str, int, str]:
    if not redirect_uri:
        return "127.0.0.1", 0, "/callback"
    if RE_CNTRL.search(redirect_uri) or any(ch.isspace() for ch in redirect_uri):
        raise AuthError(EXIT_SEC, "DISALLOWED_URL", "Invalid characters in --redirect-uri.")
    parts = urllib.parse.urlsplit(redirect_uri)
    if parts.scheme.lower() != "http" or "@" in parts.netloc or "%" in parts.netloc:
        raise AuthError(EXIT_SEC, "DISALLOWED_URL", "--redirect-uri must be an http:// loopback URI.")
    if parts.query or parts.fragment:
        raise AuthError(EXIT_SEC, "DISALLOWED_URL", "--redirect-uri must not contain a query string or fragment.")
    host = (parts.hostname or "").lower()
    allowed = {"127.0.0.1"}
    if profile.profile_id == "huggingface-pkce":
        allowed.add("localhost")
    if host not in allowed:
        raise AuthError(EXIT_SEC, "DISALLOWED_URL", f"Disallowed host in --redirect-uri: {host}.")
    try:
        port = parts.port
    except ValueError:
        raise AuthError(EXIT_SEC, "DISALLOWED_URL", "Invalid port in --redirect-uri.") from None
    if port is None or not (1024 <= port <= 65535):
        raise AuthError(EXIT_TMP, "INVALID_ARG", "--redirect-uri must include an explicit unprivileged port (1024..65535).")
    path = parts.path or "/callback"
    if not path.startswith("/") or ".." in path.split("/"):
        raise AuthError(EXIT_SEC, "DISALLOWED_URL", "Invalid path in --redirect-uri.")
    return host, port, path


def _read_headless_code_from_tty() -> str:
    if not sys.stdin.isatty():
        raise AuthError(
            EXIT_TMP,
            "TTY_REQUIRED_FOR_HEADLESS",
            "Headless PKCE code entry requires an interactive TTY.",
        )
    try:
        sys.stderr.write("Paste authorization code and press Enter: ")
        sys.stderr.flush()
        raw = sys.stdin.readline(MAX_CODE_LEN + 16)
    except OSError:
        raise AuthError(EXIT_TMP, "TTY_REQUIRED_FOR_HEADLESS", "Failed to read authorization code from TTY.") from None
    _check_interrupted()
    # Trim accidental leading/trailing ASCII spaces/tabs from mobile copy-paste.
    code = raw.rstrip("\r\n").strip(" \t")
    if not code or len(code) > MAX_CODE_LEN or RE_CNTRL.search(code):
        raise AuthError(EXIT_PARSE, "INVALID_ARG", "Invalid or empty authorization code.")
    return code


# -----------------------------------------------------------------------------
# Token validation & IPC frame B4LA1
# -----------------------------------------------------------------------------

def _validate_secret_value(value: Any, min_len: int, field_name: str) -> str:
    if not isinstance(value, str) or len(value) < min_len or RE_CNTRL.search(value):
        raise AuthError(
            EXIT_SEC if (isinstance(value, str) and RE_CNTRL.search(value)) else EXIT_PARSE,
            "CONTROL_CHAR_DETECTED" if (isinstance(value, str) and RE_CNTRL.search(value)) else "INVALID_OAUTH_RESPONSE",
            f"Invalid or unsafe {field_name} in authorization server response.",
        )
    return value


def _extract_credential(
    profile: ProviderProfile,
    data: Dict[str, Any],
    diag: Diagnostics,
) -> Tuple[str, str]:
    """Returns (secret, expires_at_utc_or_empty). Discards any refresh_token."""
    if data.get("refresh_token") is not None:
        diag.emit(
            "NOTICE",
            0,
            "REFRESH_TOKEN_DISCARDED",
            MSG_REFRESH_DISCARDED,
            profile=profile.profile_id,
            credential_class=profile.credential_class,
            mandatory=True,
        )

    if profile.credential_class == CRED_STATIC_API_KEY:
        key = _validate_secret_value(data.get(profile.response_secret_field), 16, profile.response_secret_field)
        return key, ""

    token_type = data.get("token_type")
    if not isinstance(token_type, str) or token_type.lower() != "bearer":
        raise AuthError(
            EXIT_PARSE,
            "INVALID_TOKEN_TYPE",
            "Expected token_type=Bearer from authorization server.",
        )

    access_token = _validate_secret_value(data.get("access_token"), 12, "access_token")
    expires_in = data.get("expires_in")
    if not isinstance(expires_in, int) or isinstance(expires_in, bool) or expires_in < MIN_EPHEMERAL_EXPIRES_IN:
        raise AuthError(
            EXIT_PARSE,
            "INVALID_EXPIRES_IN",
            f"Ephemeral token requires integer expires_in >= {MIN_EPHEMERAL_EXPIRES_IN}.",
        )
    effective_ttl = expires_in
    if profile.max_accepted_ttl_sec is not None and expires_in > profile.max_accepted_ttl_sec:
        diag.emit(
            "WARN",
            0,
            "TTL_EXCEEDS_EXPECTED",
            f"Server returned expires_in={expires_in}s (> expected {profile.max_accepted_ttl_sec}s); "
            f"capping local expiry metadata to {profile.max_accepted_ttl_sec}s.",
            profile=profile.profile_id,
            credential_class=profile.credential_class,
        )
        effective_ttl = profile.max_accepted_ttl_sec
    expires_at = _utc_now_str(int(time.time()) + max(0, effective_ttl - EXPIRY_SKEW_MARGIN_SEC))
    return access_token, expires_at


def _validate_b4la1_fields(
    profile_id: str,
    cred_class: str,
    auth_mode: str,
    expires_at: str,
    secret: str,
) -> None:
    if not RE_PROFILE.match(profile_id):
        raise AuthError(EXIT_PARSE, "INVALID_OAUTH_RESPONSE", "Invalid profile in B4LA1 frame.")
    if cred_class not in (CRED_STATIC_API_KEY, CRED_EPHEMERAL_TOKEN):
        raise AuthError(EXIT_PARSE, "INVALID_OAUTH_RESPONSE", "Invalid credential_class in B4LA1 frame.")
    if auth_mode not in VALID_AUTH_MODES:
        raise AuthError(EXIT_PARSE, "INVALID_OAUTH_RESPONSE", "Invalid auth_mode in B4LA1 frame.")
    if cred_class == CRED_EPHEMERAL_TOKEN:
        if not _is_valid_iso_utc(expires_at):
            raise AuthError(EXIT_PARSE, "INVALID_EXPIRES_IN", "Ephemeral B4LA1 frame requires valid ISO-8601 UTC expires_at.")
    elif expires_at and not _is_valid_iso_utc(expires_at):
        raise AuthError(EXIT_PARSE, "INVALID_EXPIRES_IN", "Malformed expires_at in B4LA1 frame.")
    if not secret or RE_CNTRL.search(secret):
        raise AuthError(EXIT_SEC, "CONTROL_CHAR_DETECTED", "Empty or unsafe secret in B4LA1 frame.")


def format_b4la1_frame(
    profile_id: str,
    credential_class: str,
    auth_mode: str,
    expires_at: str,
    secret: str,
) -> bytes:
    _validate_b4la1_fields(profile_id, credential_class, auth_mode, expires_at, secret)
    fields = (IPC_MAGIC, profile_id, credential_class, auth_mode, expires_at, secret)
    for f in fields:
        if "\x00" in f or "\n" in f or "\r" in f or RE_CNTRL.search(f):
            raise AuthError(EXIT_SEC, "CONTROL_CHAR_DETECTED", "Control character rejected in B4LA1 frame.")
    raw = ("\x00".join(fields) + "\x00").encode("utf-8")
    if len(raw) > MAX_IPC_FRAME_BYTES:
        raise AuthError(EXIT_PARSE, "RESPONSE_TOO_LARGE", "B4LA1 frame exceeds 65536 bytes.")
    return raw


def parse_b4la1_frame(raw: bytes) -> Tuple[str, str, str, str, str]:
    """
    Strict B4LA1 parser (used by offline tests and future Phase 1b integration).
    Returns (profile_id, credential_class, auth_mode, expires_at, secret).
    """
    if not raw or len(raw) > MAX_IPC_FRAME_BYTES:
        raise AuthError(EXIT_PARSE, "INVALID_OAUTH_RESPONSE", "B4LA1 frame empty or oversized.")
    if not raw.endswith(b"\x00"):
        raise AuthError(EXIT_PARSE, "INVALID_OAUTH_RESPONSE", "B4LA1 frame missing trailing NUL.")
    parts = raw[:-1].split(b"\x00")
    if len(parts) != 6:
        raise AuthError(EXIT_PARSE, "INVALID_OAUTH_RESPONSE", "B4LA1 frame must contain exactly 6 fields.")
    try:
        vals = [p.decode("utf-8", errors="strict") for p in parts]
    except UnicodeDecodeError:
        raise AuthError(EXIT_PARSE, "INVALID_OAUTH_RESPONSE", "B4LA1 frame contains invalid UTF-8.") from None
    magic, profile_id, cred_class, auth_mode, expires_at, secret = vals
    if magic != IPC_MAGIC:
        raise AuthError(EXIT_PARSE, "INVALID_OAUTH_RESPONSE", "Invalid B4LA1 frame magic.")
    _validate_b4la1_fields(profile_id, cred_class, auth_mode, expires_at, secret)
    return profile_id, cred_class, auth_mode, expires_at, secret


# -----------------------------------------------------------------------------
# Optional client-side JWT aud sanity check (RFC 7523 / RFC 10070)
# -----------------------------------------------------------------------------

def _check_jwt_audience_sanity(assertion: str, expected_aud: str, strict_aud: bool) -> None:
    """
    Client-side sanity check only (signature/iss/sub/exp/iat remain the AS's responsibility).
    If assertion is a 3-segment JWT with a JSON payload, checks aud against expected_aud.
    """
    segments = assertion.split(".")
    if len(segments) != 3:
        if strict_aud:
            raise AuthError(EXIT_SEC, "AUDIENCE_MISMATCH", "--strict-aud requires a 3-segment JWT assertion.")
        return
    b64 = segments[1]
    if not b64 or not RE_B64URL.match(b64):
        if strict_aud:
            raise AuthError(EXIT_SEC, "AUDIENCE_MISMATCH", "JWT payload is not valid base64url.")
        return
    pad = "=" * ((4 - len(b64) % 4) % 4)
    try:
        raw_payload = base64.urlsafe_b64decode((b64 + pad).encode("ascii"))
        payload = json.loads(raw_payload.decode("utf-8", errors="strict"), object_pairs_hook=_json_no_duplicate_keys)
    except (ValueError, UnicodeDecodeError, json.JSONDecodeError, AuthError):
        if strict_aud:
            raise AuthError(EXIT_SEC, "AUDIENCE_MISMATCH", "Unable to inspect JWT payload under --strict-aud.") from None
        return
    if not isinstance(payload, dict):
        if strict_aud:
            raise AuthError(EXIT_SEC, "AUDIENCE_MISMATCH", "JWT payload is not a JSON object.")
        return
    aud = payload.get("aud")
    if aud is None:
        if strict_aud:
            raise AuthError(EXIT_SEC, "AUDIENCE_MISMATCH", "JWT assertion lacks 'aud' claim under --strict-aud.")
        return
    if isinstance(aud, str):
        if aud != expected_aud:
            raise AuthError(EXIT_SEC, "AUDIENCE_MISMATCH", "JWT 'aud' does not match --audience.")
        return
    if isinstance(aud, list) and all(isinstance(x, str) for x in aud):
        if strict_aud:
            if len(aud) != 1 or aud[0] != expected_aud:
                raise AuthError(
                    EXIT_SEC,
                    "AUDIENCE_MISMATCH",
                    "Multi-element or mismatched JWT 'aud' rejected under --strict-aud.",
                )
        elif expected_aud not in aud:
            raise AuthError(EXIT_SEC, "AUDIENCE_MISMATCH", "Expected --audience not present in JWT 'aud' list.")
        return
    raise AuthError(EXIT_SEC, "AUDIENCE_MISMATCH", "JWT 'aud' claim has unexpected type.")


# -----------------------------------------------------------------------------
# Protocol runners & pre-flight validators
# -----------------------------------------------------------------------------

def _enforce_require_vault_policy(profile: ProviderProfile) -> None:
    if _is_truthy(os.environ.get("BASH4LLM_REQUIRE_VAULT", "0")):
        if profile.credential_class == CRED_EPHEMERAL_TOKEN:
            raise AuthError(EXIT_SEC, "REQUIRE_VAULT_BLOCKED", MSG_REQUIRE_VAULT_BLOCKED)


def _validate_client_id(profile: ProviderProfile, client_id: Optional[str]) -> Optional[str]:
    if profile.require_client_id and not client_id:
        hint = (
            " Create a public OAuth app on Hugging Face (Settings -> Connected Applications) "
            "with scope 'inference-api', then pass --client-id <ID> (or run 'wizard')."
            if profile.provider_name == "huggingface"
            else ""
        )
        raise AuthError(
            EXIT_TMP,
            "MISSING_CLIENT_ID",
            f'Profile "{profile.profile_id}" requires a BYO --client-id.{hint}',
        )
    if client_id is not None:
        if not RE_CLIENT_ID.match(client_id):
            raise AuthError(EXIT_TMP, "INVALID_ARG", "Invalid characters in --client-id.")
    return client_id


def _validate_scope(profile: ProviderProfile, scope: Optional[str]) -> Optional[str]:
    chosen = scope if scope is not None else profile.default_scope
    if chosen is None or chosen == "":
        return None
    tokens = chosen.split(" ")
    if any(not t or not RE_SCOPE_TOKEN.match(t) for t in tokens):
        raise AuthError(EXIT_TMP, "INVALID_ARG", "Invalid --scope value.")
    return " ".join(tokens)


def _validate_limit_usd(value: Optional[str]) -> Optional[str]:
    if value is None:
        return None
    if len(value) > MAX_LIMIT_USD_LEN or not RE_DECIMAL_POS.match(value):
        raise AuthError(EXIT_TMP, "INVALID_ARG", "--limit-usd must be a positive decimal number (max 32 chars).")
    return value


def _validate_audience(value: Optional[str]) -> Optional[str]:
    if value is None:
        return None
    if not value or any(c.isspace() for c in value) or "," in value or RE_CNTRL.search(value):
        raise AuthError(EXIT_TMP, "INVALID_ARG", "Invalid --audience value.")
    return value


def _resolve_emit_target(
    profile: ProviderProfile,
    args: argparse.Namespace,
    tmp_fd: int,
    tmp_norm: str,
) -> Tuple[str, Optional[str]]:
    """Pre-validates emit mode and output path before any browser/network operation."""
    emit_mode = args.emit_mode
    out_auto = bool(getattr(args, "out_auto", False))
    out_file = getattr(args, "out_file", None)

    if out_auto and out_file:
        raise AuthError(EXIT_TMP, "INVALID_ARG", "--out-auto and --out-file are mutually exclusive.")
    if out_auto:
        if emit_mode is not None and emit_mode != "out-file":
            raise AuthError(EXIT_TMP, "INVALID_ARG", "--out-auto can only be used with --emit-mode out-file.")
        emit_mode = "out-file"
        out_file = os.path.join(tmp_norm, f"b4l-cred-{profile.profile_id}-{secrets.token_hex(8)}.tmp")

    if emit_mode is None:
        emit_mode = "tty-summary"

    if emit_mode in ("stdout-raw", "stdout-nul") and sys.stdout.isatty():
        raise AuthError(
            EXIT_TMP,
            "STDOUT_TTY_REFUSED",
            f"Refusing --emit-mode {emit_mode} on an interactive TTY.",
        )

    if emit_mode == "out-file":
        if not out_file:
            raise AuthError(EXIT_TMP, "INVALID_ARG", "--emit-mode out-file requires --out-file <path> or --out-auto.")
        checked_path = _precheck_out_file(out_file, tmp_fd, tmp_norm)
        return emit_mode, checked_path

    if out_file:
        raise AuthError(EXIT_TMP, "INVALID_ARG", "--out-file requires --emit-mode out-file.")
    return emit_mode, None


def _confirm_tty_summary_if_needed(
    profile: ProviderProfile,
    args: argparse.Namespace,
    emit_mode: str,
) -> bool:
    """
    Warns interactive TTY users before launching browser/network auth when
    --emit-mode was omitted (default tty-summary discards the credential).
    Returns True to proceed, False if the user chose to abort safely.
    """
    if (
        emit_mode == "tty-summary"
        and args.emit_mode is None
        and sys.stdin.isatty()
        and sys.stderr.isatty()
    ):
        sys.stderr.write(
            f'\nWARN: No --emit-mode specified for "{profile.profile_id}". '
            "Default tty-summary mode DOES NOT output or save the credential.\n"
            "  Tip: rerun with --out-auto to save it to a mode-0600 temp file.\n"
            "Continue in summary-only mode? [y/N]: "
        )
        sys.stderr.flush()
        try:
            ans = sys.stdin.readline(32)
        except OSError:
            return False
        _check_interrupted()
        if ans.strip().lower() not in ("y", "yes"):
            return False
    return True


def _warn_vault_precedence_preflight(
    profile: ProviderProfile,
    diag: Diagnostics,
    cli_b4l_dir: Optional[str],
) -> None:
    if profile.credential_class != CRED_EPHEMERAL_TOKEN or not profile.provider_name or profile.provider_name == "custom":
        return
    vstate = _detect_vault_state(cli_b4l_dir)
    if vstate == 2:
        diag.emit(
            "WARN",
            0,
            "VAULT_PRECEDENCE_RISK",
            "A symlink was detected on a Vault file path (keys.enc/keys.dat). "
            "Bash4LLM Core will fail-closed (rc=17) until resolved.",
            profile=profile.profile_id,
            credential_class=profile.credential_class,
        )
    elif vstate == 1:
        diag.emit(
            "WARN",
            0,
            "VAULT_PRECEDENCE_RISK",
            MSG_VAULT_PRECEDENCE_RISK.format(provider=profile.provider_name),
            profile=profile.profile_id,
            credential_class=profile.credential_class,
        )


def _serve_loopback_callback(
    host: str,
    port: int,
    path: str,
    state: str,
    *,
    abort_on_stateless_error: bool,
    auth_ep: str,
    build_query: Any,
    profile_id: str,
    max_wait: int,
    open_browser: bool,
    diag: Diagnostics,
) -> Tuple[str, Optional[str]]:
    shared_lock = threading.Lock()
    done_event = threading.Event()
    result_holder: Dict[str, Optional[str]] = {}

    srv4 = _QuietLoopbackHTTPServer(
        ("127.0.0.1", port),
        _QuietCallbackHandler,
        expected_host="placeholder",
        expected_path=path,
        expected_state=state,
        abort_on_stateless_error=abort_on_stateless_error,
        shared_lock=shared_lock,
        done_event=done_event,
        result_holder=result_holder,
    )
    srv6: Optional[_QuietLoopbackHTTPServerV6] = None
    threads: List[threading.Thread] = []
    try:
        actual_port = srv4.server_address[1]
        expected_host = f"{host}:{actual_port}"
        srv4.expected_host = expected_host
        if host == "localhost":
            try:
                srv6 = _QuietLoopbackHTTPServerV6(
                    ("::1", actual_port),
                    _QuietCallbackHandler,
                    expected_host=expected_host,
                    expected_path=path,
                    expected_state=state,
                    abort_on_stateless_error=abort_on_stateless_error,
                    shared_lock=shared_lock,
                    done_event=done_event,
                    result_holder=result_holder,
                )
            except OSError:
                srv6 = None
                diag.emit(
                    "INFO",
                    0,
                    "LOOPBACK_IPV4_ONLY",
                    "Could not bind IPv6 ::1 for 'localhost'; listening on 127.0.0.1 only. "
                    "If the browser stalls, retry with http://127.0.0.1:<port>/callback.",
                    profile=profile_id,
                )

        redirect_uri_sent = f"http://{host}:{actual_port}{path}"
        auth_url = f"{auth_ep}?{urllib.parse.urlencode(build_query(redirect_uri_sent))}"
        sys.stderr.write(f"\nOpen this URL to authorize ({profile_id}):\n  {auth_url}\n")
        sys.stderr.write(f"Listening on {redirect_uri_sent} (timeout {max_wait}s)...\n\n")
        sys.stderr.flush()
        if open_browser:
            _try_open_browser(auth_url, diag)

        deadline = time.monotonic() + float(max_wait)
        if srv6 is None:
            while not done_event.is_set() and time.monotonic() < deadline:
                _check_interrupted()
                srv4.timeout = max(0.05, min(0.5, deadline - time.monotonic()))
                srv4.handle_request()
        else:
            def _serve_one(server: _QuietLoopbackHTTPServer) -> None:
                while not done_event.is_set() and time.monotonic() < deadline:
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        break
                    server.timeout = max(0.05, min(0.25, remaining))
                    try:
                        server.handle_request()
                    except OSError:
                        break

            for srv in (srv4, srv6):
                t = threading.Thread(target=_serve_one, args=(srv,), daemon=True)
                t.start()
                threads.append(t)

            while not done_event.is_set() and time.monotonic() < deadline:
                _check_interrupted()
                time.sleep(min(0.1, max(0.02, deadline - time.monotonic())))

        _check_interrupted()
        if not done_event.is_set():
            raise AuthError(EXIT_API, "POLL_TIMEOUT", "Timed out waiting for OAuth loopback callback.")
        if result_holder.get("error") is not None:
            raise _map_oauth_error(result_holder.get("error"), 400)
        return redirect_uri_sent, result_holder.get("code")
    finally:
        done_event.set()
        for t in threads:
            t.join(timeout=1.0)
        srv4.server_close()
        if srv6 is not None:
            srv6.server_close()


def _prepare_pkce_params(
    profile: ProviderProfile,
    args: argparse.Namespace,
    defaults: Dict[str, str],
) -> Tuple[str, Optional[str], Optional[str], Optional[str]]:
    flow = args.flow or ("headless" if "headless" in profile.allowed_flows else "loopback")
    if flow not in profile.allowed_flows:
        raise AuthError(EXIT_TMP, "UNSUPPORTED_FLOW", f'Flow "{flow}" is not supported for "{profile.profile_id}".')

    client_id_raw = args.client_id if args.client_id is not None else defaults.get("client_id")
    scope_raw = args.scope if args.scope is not None else defaults.get("scope")
    redirect_raw = args.redirect_uri if args.redirect_uri is not None else defaults.get("redirect_uri")

    client_id = _validate_client_id(profile, client_id_raw)
    scope = _validate_scope(profile, scope_raw)

    if profile.profile_id == "openrouter-pkce":
        _validate_limit_usd(args.limit_usd)
        if args.expiration is not None and args.expiration not in OPENROUTER_EXPIRATIONS:
            raise AuthError(EXIT_TMP, "INVALID_ARG", "Unsupported --expiration value for openrouter-pkce.")
    elif args.limit_usd is not None or args.expiration is not None:
        raise AuthError(EXIT_TMP, "INVALID_ARG", "--limit-usd/--expiration apply only to openrouter-pkce.")

    if flow == "loopback":
        _parse_loopback_redirect_uri(redirect_raw, profile)
    elif args.redirect_uri is not None:
        raise AuthError(EXIT_TMP, "INVALID_ARG", "--redirect-uri applies only to loopback flow.")

    _validate_url(profile.authorization_endpoint or "", label="authorization_endpoint")
    _validate_url(profile.token_endpoint or "", label="token_endpoint")
    return flow, client_id, scope, redirect_raw


def _run_pkce_login(
    profile: ProviderProfile,
    args: argparse.Namespace,
    flow: str,
    client_id: Optional[str],
    scope: Optional[str],
    redirect_uri: Optional[str],
    diag: Diagnostics,
) -> Tuple[str, str, str]:
    verifier, challenge = _generate_pkce_s256()
    auth_ep = profile.authorization_endpoint or ""
    token_ep = profile.token_endpoint or ""

    code = ""
    redirect_uri_sent = ""
    if flow == "headless":
        if profile.profile_id == "openrouter-pkce":
            diag.emit(
                "WARN",
                0,
                "OPENROUTER_HEADLESS_NO_STATE",
                MSG_OR_HEADLESS_NO_STATE,
                profile=profile.profile_id,
                mandatory=True,
            )
        q: Dict[str, str] = {
            "code_challenge": challenge,
            "code_challenge_method": "S256",
        }
        if args.limit_usd is not None:
            q["limit"] = args.limit_usd
        if args.expiration is not None:
            q["expiration"] = args.expiration
        auth_url = f"{auth_ep}?{urllib.parse.urlencode(q)}"
        sys.stderr.write(f"\nOpen this URL to authorize ({profile.profile_id}):\n  {auth_url}\n\n")
        sys.stderr.flush()
        if args.open_browser:
            _try_open_browser(auth_url, diag)
        code = _read_headless_code_from_tty()
        actual_mode = GRANT_PKCE_HEADLESS
    else:
        host, port, path = _parse_loopback_redirect_uri(redirect_uri, profile)
        state = secrets.token_urlsafe(32)

        def _build_query(cb_url: str) -> Dict[str, str]:
            if profile.profile_id == "openrouter-pkce":
                qp: Dict[str, str] = {
                    "callback_url": cb_url,
                    "code_challenge": challenge,
                    "code_challenge_method": "S256",
                    "state": state,
                }
                if args.limit_usd is not None:
                    qp["limit"] = args.limit_usd
                if args.expiration is not None:
                    qp["expiration"] = args.expiration
                return qp
            qp = {
                "response_type": "code",
                "client_id": client_id or "",
                "redirect_uri": cb_url,
                "code_challenge": challenge,
                "code_challenge_method": "S256",
                "state": state,
            }
            if scope:
                qp["scope"] = scope
            return qp

        redirect_uri_sent, got_code = _serve_loopback_callback(
            host,
            port,
            path,
            state,
            abort_on_stateless_error=profile.abort_on_stateless_error,
            auth_ep=auth_ep,
            build_query=_build_query,
            profile_id=profile.profile_id,
            max_wait=int(args.max_wait),
            open_browser=bool(args.open_browser),
            diag=diag,
        )
        code = got_code or ""
        actual_mode = GRANT_PKCE_LOOPBACK

    if profile.profile_id == "openrouter-pkce":
        body = json.dumps(
            {
                "code": code,
                "code_verifier": verifier,
                "code_challenge_method": "S256",
            }
        ).encode("utf-8")
        ctype = "application/json"
    else:
        body = urllib.parse.urlencode(
            {
                "grant_type": "authorization_code",
                "client_id": client_id or "",
                "code": code,
                "redirect_uri": redirect_uri_sent,
                "code_verifier": verifier,
            }
        ).encode("utf-8")
        ctype = "application/x-www-form-urlencoded"

    status, parsed, err_code = _http_post(token_ep, body, ctype, float(args.timeout))
    if status < 200 or status >= 300 or parsed is None or err_code:
        raise _map_oauth_error(err_code, status)
    secret, expires_at = _extract_credential(profile, parsed, diag)
    return actual_mode, secret, expires_at


def _prepare_device_params(
    profile: ProviderProfile,
    args: argparse.Namespace,
    defaults: Dict[str, str],
) -> Tuple[Optional[str], Optional[str]]:
    if args.flow is not None and args.flow not in profile.allowed_flows:
        raise AuthError(EXIT_TMP, "UNSUPPORTED_FLOW", f'Flow "{args.flow}" is not supported for "{profile.profile_id}".')
    if args.limit_usd is not None or args.expiration is not None:
        raise AuthError(EXIT_TMP, "INVALID_ARG", "--limit-usd/--expiration apply only to openrouter-pkce.")
    if args.redirect_uri is not None:
        raise AuthError(EXIT_TMP, "INVALID_ARG", "--redirect-uri does not apply to device flow.")
    client_id_raw = args.client_id if args.client_id is not None else defaults.get("client_id")
    scope_raw = args.scope if args.scope is not None else defaults.get("scope")
    client_id = _validate_client_id(profile, client_id_raw)
    scope = _validate_scope(profile, scope_raw)
    _validate_url(profile.device_endpoint or "", label="device_endpoint")
    _validate_url(profile.token_endpoint or "", label="token_endpoint")
    return client_id, scope


def _run_device_login(
    profile: ProviderProfile,
    args: argparse.Namespace,
    client_id: Optional[str],
    scope: Optional[str],
    diag: Diagnostics,
) -> Tuple[str, str, str]:
    dev_ep = profile.device_endpoint or ""
    tok_ep = profile.token_endpoint or ""

    form: Dict[str, str] = {"client_id": client_id or ""}
    if scope:
        form["scope"] = scope
    status, parsed, err_code = _http_post(
        dev_ep,
        urllib.parse.urlencode(form).encode("utf-8"),
        "application/x-www-form-urlencoded",
        float(args.timeout),
    )
    if status < 200 or status >= 300 or parsed is None or err_code:
        raise _map_oauth_error(err_code, status)

    device_code = _validate_secret_value(parsed.get("device_code"), 4, "device_code")
    user_code = _validate_secret_value(parsed.get("user_code"), 1, "user_code")
    ver_uri = parsed.get("verification_uri")
    if not isinstance(ver_uri, str):
        raise AuthError(EXIT_PARSE, "INVALID_OAUTH_RESPONSE", "Missing verification_uri in device response.")
    ver_parts = _validate_url(ver_uri, label="verification_uri")
    ver_uri_complete = parsed.get("verification_uri_complete")
    if ver_uri_complete is not None:
        if not isinstance(ver_uri_complete, str):
            raise AuthError(EXIT_PARSE, "INVALID_OAUTH_RESPONSE", "Invalid verification_uri_complete.")
        vc_parts = _validate_url(ver_uri_complete, label="verification_uri_complete")
        if (vc_parts.hostname or "").lower() != (ver_parts.hostname or "").lower():
            raise AuthError(EXIT_SEC, "DISALLOWED_URL", "verification_uri_complete host mismatch.")

    expires_in = parsed.get("expires_in")
    if not isinstance(expires_in, int) or isinstance(expires_in, bool) or not (1 <= expires_in <= MAX_DEVICE_EXPIRES_IN):
        raise AuthError(EXIT_PARSE, "INVALID_EXPIRES_IN", "Invalid expires_in in device response.")
    interval = parsed.get("interval", DEFAULT_DEVICE_INTERVAL_SEC)
    if not isinstance(interval, int) or isinstance(interval, bool) or not (1 <= interval <= MAX_DEVICE_INTERVAL_SEC):
        interval = DEFAULT_DEVICE_INTERVAL_SEC

    sys.stderr.write(f"\nTo authorize ({profile.profile_id}):\n")
    sys.stderr.write(f"  1) Open: {ver_uri}\n")
    sys.stderr.write(f"  2) Enter code: {user_code}\n\n")
    sys.stderr.flush()
    if args.open_browser:
        _try_open_browser(ver_uri_complete if isinstance(ver_uri_complete, str) else ver_uri, diag)

    deadline = time.monotonic() + float(min(expires_in, args.max_wait))
    poll_body = urllib.parse.urlencode(
        {
            "grant_type": RFC8628_GRANT_TYPE,
            "device_code": device_code,
            "client_id": client_id or "",
        }
    ).encode("utf-8")

    while True:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise AuthError(EXIT_API, "POLL_TIMEOUT", "Device authorization timed out.")
        _interruptible_sleep(min(float(interval), remaining))
        status, tok_data, tok_err = _http_post(
            tok_ep,
            poll_body,
            "application/x-www-form-urlencoded",
            float(args.timeout),
        )
        if 200 <= status < 300 and tok_data is not None and not tok_err:
            secret, expires_at = _extract_credential(profile, tok_data, diag)
            return GRANT_DEVICE_RFC8628, secret, expires_at
        if tok_err == "authorization_pending":
            continue
        if tok_err == "slow_down":
            interval = min(interval + 5, MAX_DEVICE_INTERVAL_SEC)
            continue
        raise _map_oauth_error(tok_err, status)


def _prepare_exchange_params(
    profile: ProviderProfile,
    args: argparse.Namespace,
    defaults: Dict[str, str],
    *,
    allow_insecure_loopback: bool,
) -> Tuple[Optional[str], Optional[str], Optional[str], Optional[str]]:
    client_id_raw = args.client_id if args.client_id is not None else defaults.get("client_id")
    scope_raw = args.scope if args.scope is not None else defaults.get("scope")
    client_id = _validate_client_id(profile, client_id_raw)
    scope = _validate_scope(profile, scope_raw)
    audience = _validate_audience(args.audience)

    if profile.grant_mode == GRANT_EXCHANGE_RFC8693:
        if args.strict_aud:
            raise AuthError(EXIT_TMP, "INVALID_ARG", "--strict-aud applies only to RFC 7523 profiles.")
        subject_type = args.subject_token_type or RFC8693_DEFAULT_SUBJECT_TYPE
        if not subject_type or RE_CNTRL.search(subject_type) or any(c.isspace() for c in subject_type):
            raise AuthError(EXIT_TMP, "INVALID_ARG", "Invalid --subject-token-type.")
        if args.resource:
            _validate_url(args.resource, allow_insecure_loopback=allow_insecure_loopback, label="--resource")
        return client_id, scope, audience, subject_type

    if args.subject_token_type is not None:
        raise AuthError(EXIT_TMP, "INVALID_ARG", "--subject-token-type is invalid for RFC 7523 jwt-bearer.")
    if args.resource is not None:
        raise AuthError(EXIT_TMP, "INVALID_ARG", "--resource is invalid for RFC 7523 jwt-bearer.")
    if args.strict_aud and not audience:
        raise AuthError(EXIT_TMP, "INVALID_ARG", "--strict-aud requires --audience.")
    return client_id, scope, audience, None


def _exchange_rfc8693(
    profile: ProviderProfile,
    token_url: str,
    subject_token: str,
    *,
    subject_type: str,
    client_id: Optional[str],
    scope: Optional[str],
    audience: Optional[str],
    resource_url: Optional[str],
    timeout: int,
    diag: Diagnostics,
    allow_insecure_loopback: bool,
) -> Tuple[str, str, str]:
    form: Dict[str, str] = {
        "grant_type": RFC8693_GRANT_TYPE,
        "subject_token": subject_token,
        "subject_token_type": subject_type,
    }
    if client_id:
        form["client_id"] = client_id
    if audience:
        form["audience"] = audience
    if resource_url:
        form["resource"] = resource_url
    if scope:
        form["scope"] = scope

    status, parsed, err_code = _http_post(
        token_url,
        urllib.parse.urlencode(form).encode("utf-8"),
        "application/x-www-form-urlencoded",
        float(timeout),
        allow_insecure_loopback=allow_insecure_loopback,
    )
    if status < 200 or status >= 300 or parsed is None or err_code:
        raise _map_oauth_error(err_code, status)
    secret, expires_at = _extract_credential(profile, parsed, diag)
    return GRANT_EXCHANGE_RFC8693, secret, expires_at


def _exchange_rfc7523(
    profile: ProviderProfile,
    token_url: str,
    assertion: str,
    *,
    client_id: Optional[str],
    scope: Optional[str],
    audience: Optional[str],
    strict_aud: bool,
    timeout: int,
    diag: Diagnostics,
    allow_insecure_loopback: bool,
) -> Tuple[str, str, str]:
    if audience:
        _check_jwt_audience_sanity(assertion, audience, strict_aud=strict_aud)

    form: Dict[str, str] = {
        "grant_type": RFC7523_GRANT_TYPE,
        "assertion": assertion,
    }
    if client_id:
        form["client_id"] = client_id
    if scope:
        form["scope"] = scope

    status, parsed, err_code = _http_post(
        token_url,
        urllib.parse.urlencode(form).encode("utf-8"),
        "application/x-www-form-urlencoded",
        float(timeout),
        allow_insecure_loopback=allow_insecure_loopback,
    )
    if status < 200 or status >= 300 or parsed is None or err_code:
        raise _map_oauth_error(err_code, status)
    secret, expires_at = _extract_credential(profile, parsed, diag)
    return GRANT_JWT_BEARER_RFC7523, secret, expires_at


# -----------------------------------------------------------------------------
# Emission helpers & next-step guidance
# -----------------------------------------------------------------------------

def _emit_credential_notices(
    profile: ProviderProfile,
    actual_mode: str,
    expires_at: str,
    diag: Diagnostics,
) -> None:
    if profile.credential_class == CRED_STATIC_API_KEY:
        diag.emit(
            "NOTICE",
            0,
            "STATIC_API_KEY_NOTICE",
            MSG_STATIC_OR_NOTICE,
            profile=profile.profile_id,
            auth_mode=actual_mode,
            credential_class=profile.credential_class,
            mandatory=True,
        )
    else:
        diag.emit(
            "NOTICE",
            0,
            "EPHEMERAL_TOKEN_NOTICE",
            MSG_EPHEMERAL_NOTICE.format(profile=profile.profile_id, expires_at=expires_at),
            profile=profile.profile_id,
            auth_mode=actual_mode,
            credential_class=profile.credential_class,
            expires_at=expires_at,
        )


def _emit_next_steps_for_file(profile: ProviderProfile, written_path: str, diag: Diagnostics) -> None:
    if diag.json_mode:
        return
    qpath = _posix_shell_quote(written_path)
    sys.stderr.write("\nNext steps (no secrets printed):\n")
    if profile.credential_class == CRED_STATIC_API_KEY:
        sys.stderr.write(
            f"  1) Save the key into B4LV2 Vault (provider '{profile.provider_name}'):\n"
            f"       ./bash4llm --vault\n"
            f"     Read it locally from: {written_path}\n"
            f"  2) Delete the temporary file immediately after storing it:\n"
            f"       rm -f -- {qpath}\n\n"
        )
    else:
        env_hint = profile.env_var_hint or "<PROVIDER>_API_KEY"
        prov_arg = profile.provider_name if profile.provider_name != "custom" else "<provider>"
        sys.stderr.write(
            f"  1) Run a single command consuming and deleting the file immediately:\n"
            f"       ( {env_hint}=\"$(cat -- {qpath})\" && rm -f -- {qpath} && ./bash4llm --provider {prov_arg} \"Hello\" )\n"
            f"     Or remove it explicitly if unused:\n"
            f"       rm -f -- {qpath}\n\n"
        )
    sys.stderr.flush()


def _deliver_secret(
    profile: ProviderProfile,
    actual_mode: str,
    secret: str,
    expires_at: str,
    emit_mode: str,
    target_out_path: Optional[str],
    tmp_fd: int,
    tmp_norm: str,
    diag: Diagnostics,
) -> None:
    if emit_mode == "tty-summary":
        diag.emit(
            "INFO",
            0,
            "CREDENTIAL_NOT_EMITTED",
            "Credential obtained successfully but not printed in tty-summary mode. "
            "Use --out-auto, --emit-mode out-file --out-file <path>, or pipe with stdout-raw/stdout-nul.",
            profile=profile.profile_id,
            auth_mode=actual_mode,
            credential_class=profile.credential_class,
            expires_at=expires_at or None,
            mandatory=True,
        )
        return
    if emit_mode == "out-file":
        if not target_out_path:
            raise AuthError(EXIT_TMP, "INVALID_ARG", "--emit-mode out-file requires --out-file <path> or --out-auto.")
        written_path = _write_secret_out_file(target_out_path, secret, tmp_fd, tmp_norm)
        diag.emit(
            "INFO",
            0,
            "CREDENTIAL_WRITTEN",
            f"Credential written with mode 0600 to {written_path}. Remove it immediately after use.",
            profile=profile.profile_id,
            auth_mode=actual_mode,
            credential_class=profile.credential_class,
            expires_at=expires_at or None,
            mandatory=True,
        )
        _emit_next_steps_for_file(profile, written_path, diag)
        return
    if emit_mode == "stdout-raw":
        if sys.stdout.isatty():
            raise AuthError(
                EXIT_TMP,
                "STDOUT_TTY_REFUSED",
                "Refusing --emit-mode stdout-raw on an interactive TTY.",
            )
        sys.stdout.buffer.write(secret.encode("utf-8"))
        sys.stdout.buffer.flush()
        return
    if emit_mode == "stdout-nul":
        if sys.stdout.isatty():
            raise AuthError(
                EXIT_TMP,
                "STDOUT_TTY_REFUSED",
                "Refusing --emit-mode stdout-nul on an interactive TTY.",
            )
        frame = format_b4la1_frame(profile.profile_id, profile.credential_class, actual_mode, expires_at, secret)
        sys.stdout.buffer.write(frame)
        sys.stdout.buffer.flush()
        return
    raise AuthError(EXIT_TMP, "INVALID_ARG", f"Unsupported --emit-mode: {emit_mode}")


# -----------------------------------------------------------------------------
# Commands: list-profiles, describe, self-check, defaults, wizard
# -----------------------------------------------------------------------------

def _get_profile(profile_id: str) -> ProviderProfile:
    if not profile_id or not RE_PROFILE.match(profile_id) or profile_id not in PROFILES:
        raise AuthError(EXIT_TMP, "INVALID_PROFILE", f"Unknown profile: {profile_id}")
    return PROFILES[profile_id]


def _cmd_list_profiles(args: argparse.Namespace) -> int:
    if args.json:
        items = [
            {
                "profile_id": p.profile_id,
                "provider_name": p.provider_name,
                "grant_mode": p.grant_mode,
                "allowed_flows": list(p.allowed_flows),
                "credential_class": p.credential_class,
                "require_client_id": p.require_client_id,
                "summary": p.short_summary,
            }
            for p in PROFILES.values()
        ]
        sys.stdout.write(json.dumps(items, indent=2) + "\n")
    elif args.verbose:
        for p in PROFILES.values():
            flows = ",".join(p.allowed_flows) if p.allowed_flows else "exchange"
            sys.stdout.write(
                f"{p.profile_id}\n"
                f"  class: {p.credential_class} | flows: {flows} | client_id: {'BYO required' if p.require_client_id else 'optional/none'}\n"
                f"  {p.short_summary}\n"
            )
    else:
        for p in PROFILES.values():
            sys.stdout.write(f"{p.profile_id}\t{p.credential_class}\t{p.grant_mode}\n")
    return EXIT_OK


def _cmd_describe(args: argparse.Namespace) -> int:
    p = _get_profile(args.profile)
    data = {
        "profile_id": p.profile_id,
        "provider_name": p.provider_name,
        "grant_mode": p.grant_mode,
        "allowed_flows": list(p.allowed_flows),
        "credential_class": p.credential_class,
        "allow_refresh_token": p.allow_refresh_token,
        "authorization_endpoint": p.authorization_endpoint,
        "token_endpoint": p.token_endpoint,
        "device_endpoint": p.device_endpoint,
        "revocation_endpoint": p.revocation_endpoint,
        "require_client_id": p.require_client_id,
        "default_scope": p.default_scope,
        "supports_state_callback": p.supports_state_callback,
        "supports_state_headless": p.supports_state_headless,
        "revocation_non_discriminating_200": p.revocation_non_discriminating_200,
        "env_var_hint": p.env_var_hint,
        "summary": p.short_summary,
        "notes_en": p.notes_en,
    }
    if args.json:
        sys.stdout.write(json.dumps(data, indent=2) + "\n")
    else:
        for k, v in data.items():
            sys.stdout.write(f"{k}: {v}\n")
    return EXIT_OK


def _cmd_self_check(args: argparse.Namespace, diag: Diagnostics) -> int:
    # Strictly non-destructive: does NOT unlink files in tmpdir.
    tmp_ok = False
    tmp_path = ""
    tmp_error = ""
    try:
        tfd, _, tmp_path = _resolve_validated_tmpdir(
            cli_tmpdir=args.tmpdir,
            cli_b4l_dir=args.bash4llm_dir,
        )
        os.close(tfd)
        tmp_ok = True
    except AuthError as exc:
        tmp_error = f"{exc.reason}: {exc.message}"

    hosts_status = "absent"
    try:
        allowed_hosts = _load_allowed_custom_hosts(args.bash4llm_dir)
        hosts_status = f"ok ({len(allowed_hosts)} hosts)" if allowed_hosts else "absent_or_empty"
    except AuthError as exc:
        hosts_status = f"invalid ({exc.reason})"

    defaults_status = "absent"
    try:
        saved_defaults = _load_defaults_profiles(args.bash4llm_dir)
        defaults_status = f"ok ({len(saved_defaults)} profiles)" if saved_defaults else "absent_or_empty"
    except AuthError as exc:
        defaults_status = f"invalid ({exc.reason})"

    vstate = _detect_vault_state(args.bash4llm_dir)
    vlabel = {0: "absent", 1: "present", 2: "unsafe_symlink"}.get(vstate, "unknown")
    is_termux, is_ssh = _detect_env_hints()
    paths = ssl.get_default_verify_paths()
    result = {
        "helper": HELPER_NAME,
        "version": HELPER_VERSION,
        "python_version": sys.version.split()[0],
        "has_dir_fd": (
            os.open in os.supports_dir_fd
            and os.unlink in os.supports_dir_fd
            and (
                os.replace in os.supports_dir_fd
                or hasattr(sys, "getandroidapilevel")
                or "ANDROID_ROOT" in os.environ
                or "TERMUX_VERSION" in os.environ
            )
        ),
        "has_o_nofollow": hasattr(os, "O_NOFOLLOW"),
        "has_o_directory": hasattr(os, "O_DIRECTORY"),
        "tmpdir_valid": tmp_ok,
        "tmpdir_set": bool(tmp_path),
        "ssl_cafile": paths.cafile,
        "require_vault": _is_truthy(os.environ.get("BASH4LLM_REQUIRE_VAULT", "0")),
        "vault_files_state": vlabel,
        "allowed_hosts_status": hosts_status,
        "defaults_file_status": defaults_status,
        "browser_launchers": _detect_browser_launchers(),
        "env_is_termux": is_termux,
        "env_is_ssh": is_ssh,
        "trust_model_pinned": False,
    }
    if not tmp_ok and tmp_error:
        result["tmpdir_hint"] = tmp_error

    diag.emit("INFO", 0, "TRUST_MODEL_NOTICE", MSG_TRUST_MODEL, mandatory=True)
    if args.json:
        sys.stdout.write(json.dumps(result, indent=2) + "\n")
    else:
        for k, v in result.items():
            sys.stdout.write(f"{k}: {v}\n")
        if not tmp_ok:
            sys.stderr.write(
                f"{HELPER_NAME}: WARN: TMPDIR_HINT: Set BASH4LLM_TMPDIR=\"$HOME/bash4llm.d/tmp\", "
                'pass --tmpdir/--bash4llm-dir, or run via "./bash4llm --auth self-check".\n'
            )
    return EXIT_OK if tmp_ok else EXIT_TMP


def _cmd_defaults(args: argparse.Namespace, diag: Diagnostics) -> int:
    if args.defaults_action == "show":
        data = _load_defaults_profiles(args.bash4llm_dir)
        if args.json:
            sys.stdout.write(
                json.dumps({"schema_version": DEFAULTS_SCHEMA_VERSION, "profiles": data}, indent=2, sort_keys=True) + "\n"
            )
        elif not data:
            sys.stdout.write("No saved public auth defaults.\n")
        else:
            for pid, entry in sorted(data.items()):
                sys.stdout.write(f"[{pid}]\n")
                for k, v in sorted(entry.items()):
                    sys.stdout.write(f"  {k}: {v}\n")
        return EXIT_OK

    if args.defaults_action == "clear":
        outcome = _clear_defaults_profiles(args.profile, args.bash4llm_dir)
        diag.emit("INFO", 0, "OK", f"Public auth defaults status: {outcome}.", mandatory=True)
        return EXIT_OK

    raise AuthError(EXIT_USAGE, "INVALID_USAGE", f"Unknown defaults action: {args.defaults_action}")


def _prompt_line(prompt: str, default: str = "") -> str:
    suffix = f" [{default}]" if default else ""
    sys.stderr.write(f"{prompt}{suffix}: ")
    sys.stderr.flush()
    try:
        raw = sys.stdin.readline(1024)
    except OSError:
        raise AuthError(EXIT_TMP, "TTY_REQUIRED_FOR_HEADLESS", "Failed to read input from TTY.") from None
    _check_interrupted()
    if raw == "":
        raise AuthError(EXIT_SIGINT, "INTERRUPTED", "Input stream closed (EOF).")
    val = raw.rstrip("\r\n").strip()
    return val if val else default


def _prompt_yes_no(prompt: str, *, default_yes: bool = False) -> bool:
    hint = "Y/n" if default_yes else "y/N"
    ans = _prompt_line(f"{prompt} [{hint}]", "").lower()
    if not ans:
        return default_yes
    return ans in ("y", "yes")


def _cmd_wizard(args: argparse.Namespace, diag: Diagnostics, tmp_fd: int, tmp_norm: str) -> int:
    if not sys.stdin.isatty():
        raise AuthError(EXIT_TMP, "TTY_REQUIRED_FOR_HEADLESS", "The 'wizard' command requires an interactive TTY.")

    is_termux, is_ssh = _detect_env_hints()
    require_vault = _is_truthy(os.environ.get("BASH4LLM_REQUIRE_VAULT", "0"))
    saved_all = _load_defaults_profiles(args.bash4llm_dir)

    sys.stderr.write("\n=== Bash4LLM+ OAuth 2.0 / STS Guided Wizard ===\n")
    sys.stderr.write("Note: Default Core auth remains API Key (B4LV2 Vault via './bash4llm --vault').\n")
    if is_termux or is_ssh:
        sys.stderr.write("Environment hint: Termux/SSH detected -> 'huggingface-device' or headless flow recommended.\n")
    if require_vault:
        sys.stderr.write("Policy hint: BASH4LLM_REQUIRE_VAULT=1 is active (only 'openrouter-pkce' static key handover is allowed).\n")
    sys.stderr.write("\nSelect a profile:\n")

    ordered = list(PROFILES.values())
    for idx, p in enumerate(ordered, start=1):
        badge = "[PERSISTENT API KEY -> Vault]" if p.credential_class == CRED_STATIC_API_KEY else "[EPHEMERAL -> non-Vault]"
        blocked = " (BLOCKED by REQUIRE_VAULT=1)" if (require_vault and p.credential_class == CRED_EPHEMERAL_TOKEN) else ""
        sys.stderr.write(f"  {idx}) {p.profile_id} {badge}{blocked}\n     {p.short_summary}\n")
    sys.stderr.write("  q) Cancel\n")

    choice = _prompt_line("> ", "")
    if choice.lower() in ("", "q", "quit", "exit"):
        diag.emit("INFO", 0, "OK", "Wizard cancelled by user.", mandatory=True)
        return EXIT_OK
    if not choice.isdigit() or not (1 <= int(choice) <= len(ordered)):
        raise AuthError(EXIT_TMP, "INVALID_ARG", "Invalid profile selection.")

    profile = ordered[int(choice) - 1]
    _enforce_require_vault_policy(profile)
    _warn_vault_precedence_preflight(profile, diag, args.bash4llm_dir)
    defaults = saved_all.get(profile.profile_id, {})

    # Build a synthetic Namespace reusing the exact same pre-flight and execution paths.
    ns = argparse.Namespace(
        profile=profile.profile_id,
        flow=None,
        client_id=None,
        scope=None,
        redirect_uri=None,
        timeout=30,
        max_wait=300,
        open_browser=False,
        limit_usd=None,
        expiration=None,
        subject_token_file=None,
        subject_token_type=None,
        audience=None,
        strict_aud=False,
        resource=None,
        token_url=None,
        allow_custom_endpoint=False,
        allow_insecure_loopback_test=False,
        emit_mode="out-file",
        out_file=None,
        out_auto=True,
        save_defaults=False,
        tmpdir=args.tmpdir,
        bash4llm_dir=args.bash4llm_dir,
    )

    if profile.allowed_flows:
        if len(profile.allowed_flows) > 1:
            rec_flow = "headless" if (is_termux or is_ssh) else "loopback"
            sys.stderr.write(
                f"\nFlow options for {profile.profile_id}: {', '.join(profile.allowed_flows)}\n"
                "  (loopback enables CSRF 'state' binding when a local browser is reachable)\n"
            )
            chosen_flow = _prompt_line("Flow", rec_flow).lower()
            ns.flow = chosen_flow
        else:
            ns.flow = profile.allowed_flows[0]

        if profile.profile_id == "openrouter-pkce":
            lim = _prompt_line("Optional spend limit USD (empty to skip, e.g. 5.00)", "")
            if lim:
                ns.limit_usd = lim
            exp = _prompt_line(
                f"Optional expiration ({', '.join(sorted(OPENROUTER_EXPIRATIONS))}; empty to skip)",
                "30-days",
            )
            if exp and exp.lower() != "none":
                ns.expiration = exp

        if profile.require_client_id:
            sys.stderr.write(
                "\nPublic OAuth client_id required (BYO).\n"
                "  On Hugging Face: Settings -> Connected Applications -> create a public app with scope 'inference-api'.\n"
            )
            ns.client_id = _prompt_line("client_id", defaults.get("client_id", ""))
            ns.scope = _prompt_line("scope", defaults.get("scope", profile.default_scope or ""))
            if ns.flow == "loopback":
                ruri = _prompt_line(
                    "Optional redirect_uri (empty for auto http://127.0.0.1:<port>/callback)",
                    defaults.get("redirect_uri", ""),
                )
                if ruri:
                    ns.redirect_uri = ruri
            if ns.client_id and not defaults.get("client_id") == ns.client_id:
                ns.save_defaults = _prompt_yes_no(
                    "Save public client_id/scope (NO secrets) to auth-defaults.json for future runs?",
                    default_yes=False,
                )

        if _detect_browser_launchers():
            ns.open_browser = _prompt_yes_no("Try opening the authorization URL in a browser automatically?", default_yes=False)

        emit_mode, target_out = _resolve_emit_target(profile, ns, tmp_fd, tmp_norm)
        if profile.grant_mode == GRANT_DEVICE_RFC8628:
            client_id, scope = _prepare_device_params(profile, ns, defaults)
            actual_mode, secret, expires_at = _run_device_login(profile, ns, client_id, scope, diag)
            saved_redirect = None
        else:
            flow, client_id, scope, redirect_uri = _prepare_pkce_params(profile, ns, defaults)
            actual_mode, secret, expires_at = _run_pkce_login(
                profile, ns, flow, client_id, scope, redirect_uri, diag
            )
            saved_redirect = redirect_uri if flow == "loopback" else None

        _emit_credential_notices(profile, actual_mode, expires_at, diag)
        _deliver_secret(profile, actual_mode, secret, expires_at, emit_mode, target_out, tmp_fd, tmp_norm, diag)
        if ns.save_defaults:
            _update_profile_defaults(
                profile,
                client_id=client_id,
                scope=scope,
                redirect_uri=saved_redirect,
                cli_b4l_dir=args.bash4llm_dir,
                diag=diag,
            )
        return EXIT_OK

    # Exchange profiles (RFC 8693 / RFC 7523)
    if profile.allow_custom_token_url:
        sys.stderr.write("\nCustom HTTPS token endpoint required.\n")
        ns.token_url = _prompt_line("HTTPS token URL", "")
        ns.allow_custom_endpoint = _prompt_yes_no(
            "Confirm sending token exchange POST to this custom endpoint?",
            default_yes=False,
        )
        token_url = ns.token_url
        _validate_custom_token_url(
            token_url,
            allow_custom_endpoint=ns.allow_custom_endpoint,
            allow_insecure_loopback_test=False,
            cli_b4l_dir=args.bash4llm_dir,
            diag=diag,
        )
    else:
        token_url = profile.token_endpoint or ""

    ns.subject_token_file = _prompt_line("Path to subject_token/assertion file (mode 0600)", "")
    if profile.grant_mode == GRANT_EXCHANGE_RFC8693:
        st_type = _prompt_line("subject_token_type", RFC8693_DEFAULT_SUBJECT_TYPE)
        ns.subject_token_type = st_type
        res = _prompt_line("Optional resource URL (empty to skip)", "")
        if res:
            ns.resource = res
    aud = _prompt_line("Optional audience (empty to skip)", "")
    if aud:
        ns.audience = aud
        if profile.grant_mode == GRANT_JWT_BEARER_RFC7523:
            ns.strict_aud = _prompt_yes_no("Enable --strict-aud (reject multi-element aud)?", default_yes=False)
    cid = _prompt_line("Optional client_id (empty to skip)", defaults.get("client_id", ""))
    if cid:
        ns.client_id = cid
    sc = _prompt_line("Optional scope (empty to skip)", defaults.get("scope", ""))
    if sc:
        ns.scope = sc

    client_id, scope, audience, subject_type = _prepare_exchange_params(
        profile, ns, defaults, allow_insecure_loopback=False
    )
    emit_mode, target_out = _resolve_emit_target(profile, ns, tmp_fd, tmp_norm)
    src_token = _read_secure_secret_file(ns.subject_token_file, "--subject-token-file")
    if profile.grant_mode == GRANT_EXCHANGE_RFC8693:
        actual_mode, secret, expires_at = _exchange_rfc8693(
            profile,
            token_url,
            src_token,
            subject_type=subject_type or RFC8693_DEFAULT_SUBJECT_TYPE,
            client_id=client_id,
            scope=scope,
            audience=audience,
            resource_url=ns.resource,
            timeout=ns.timeout,
            diag=diag,
            allow_insecure_loopback=False,
        )
    else:
        actual_mode, secret, expires_at = _exchange_rfc7523(
            profile,
            token_url,
            src_token,
            client_id=client_id,
            scope=scope,
            audience=audience,
            strict_aud=bool(ns.strict_aud),
            timeout=ns.timeout,
            diag=diag,
            allow_insecure_loopback=False,
        )
    _emit_credential_notices(profile, actual_mode, expires_at, diag)
    _deliver_secret(profile, actual_mode, secret, expires_at, emit_mode, target_out, tmp_fd, tmp_norm, diag)
    return EXIT_OK


# -----------------------------------------------------------------------------
# CLI parser & entrypoint
# -----------------------------------------------------------------------------

def _add_dir_args(p: argparse.ArgumentParser) -> None:
    p.add_argument("--tmpdir", help="Explicit private tmpdir (must not be /tmp).")
    p.add_argument("--bash4llm-dir", dest="bash4llm_dir", help="Explicit Bash4LLM+ data dir (e.g. ~/bash4llm.d).")


def _build_parser() -> argparse.ArgumentParser:
    epilog = (
        "Examples (preferred via Core wrapper, zero env exports required):\n"
        "  ./bash4llm --auth wizard\n"
        "  ./bash4llm --auth list-profiles --verbose\n"
        "  ./bash4llm --auth self-check\n"
        "  ./bash4llm --auth login --profile openrouter-pkce --flow loopback --limit-usd 5 --expiration 30-days --out-auto\n"
        "  ./bash4llm --auth login --profile huggingface-device --client-id <ID> --save-defaults --out-auto\n"
        "  ./bash4llm --auth defaults show\n"
    )
    parser = argparse.ArgumentParser(
        prog=HELPER_NAME,
        description="Optional multi-provider OAuth 2.0 / STS helper for Bash4LLM+ (stdlib only).",
        epilog=epilog,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument("--version", action="version", version=f"{HELPER_NAME} {HELPER_VERSION}")
    parser.add_argument("--json-diagnostics", action="store_true", help="Emit JSON diagnostics on stderr.")
    parser.add_argument("--quiet", action="store_true", help="Suppress non-mandatory INFO messages.")
    parser.add_argument(
        "--ack-ephemeral-policy",
        action="store_true",
        help="Acknowledge non-vault ephemeral token policy for scripted runs.",
    )

    sub = parser.add_subparsers(dest="command", required=True)

    p_list = sub.add_parser("list-profiles", help="List available declarative auth profiles.")
    p_list.add_argument("--json", action="store_true")
    p_list.add_argument("--verbose", "-v", action="store_true", help="Show human-friendly summaries.")

    p_desc = sub.add_parser("describe", help="Describe a single declarative profile.")
    p_desc.add_argument("profile")
    p_desc.add_argument("--json", action="store_true")

    p_chk = sub.add_parser("self-check", help="Run non-destructive stdlib, TLS, and tmpdir checks.")
    p_chk.add_argument("--json", action="store_true")
    _add_dir_args(p_chk)

    p_wiz = sub.add_parser("wizard", help="Interactive guided flow selector (TTY only).")
    _add_dir_args(p_wiz)

    p_def = sub.add_parser("defaults", help="Inspect or clear non-secret public defaults (auth-defaults.json).")
    def_sub = p_def.add_subparsers(dest="defaults_action", required=True)
    p_def_show = def_sub.add_parser("show", help="Show saved public defaults.")
    p_def_show.add_argument("--json", action="store_true")
    _add_dir_args(p_def_show)
    p_def_clr = def_sub.add_parser("clear", help="Remove saved public defaults (all or one profile).")
    p_def_clr.add_argument("--profile", help="Optional profile ID to remove.")
    _add_dir_args(p_def_clr)

    p_login = sub.add_parser("login", help="Run interactive PKCE S256 or RFC 8628 device flow.")
    p_login.add_argument("--profile", required=True)
    p_login.add_argument("--flow", choices=("headless", "loopback", "device"))
    p_login.add_argument("--client-id")
    p_login.add_argument("--scope")
    p_login.add_argument("--redirect-uri")
    p_login.add_argument("--timeout", type=int, default=30)
    p_login.add_argument("--max-wait", type=int, default=300)
    p_login.add_argument("--open-browser", action="store_true")
    p_login.add_argument("--limit-usd")
    p_login.add_argument("--expiration")
    p_login.add_argument("--save-defaults", action="store_true", help="Save public client_id/scope/redirect_uri after success.")
    p_login.add_argument("--emit-mode", choices=("tty-summary", "out-file", "stdout-raw", "stdout-nul"))
    p_login.add_argument("--out-file")
    p_login.add_argument("--out-auto", action="store_true", help="Write credential to a unique 0600 file inside tmpdir.")
    _add_dir_args(p_login)

    p_ex = sub.add_parser("exchange", help="Run RFC 8693 or RFC 7523 token exchange.")
    p_ex.add_argument("--profile", required=True)
    p_ex.add_argument("--subject-token-file", required=True)
    p_ex.add_argument("--subject-token-type")
    p_ex.add_argument("--client-id")
    p_ex.add_argument("--scope")
    p_ex.add_argument("--audience")
    p_ex.add_argument("--strict-aud", action="store_true")
    p_ex.add_argument("--resource")
    p_ex.add_argument("--token-url")
    p_ex.add_argument("--allow-custom-endpoint", action="store_true")
    p_ex.add_argument("--allow-insecure-loopback-test", action="store_true")
    p_ex.add_argument("--timeout", type=int, default=30)
    p_ex.add_argument("--emit-mode", choices=("tty-summary", "out-file", "stdout-raw", "stdout-nul"))
    p_ex.add_argument("--out-file")
    p_ex.add_argument("--out-auto", action="store_true", help="Write credential to a unique 0600 file inside tmpdir.")
    _add_dir_args(p_ex)

    p_rev = sub.add_parser("revoke", help="Revoke a token using RFC 7009 when supported.")
    p_rev.add_argument("--profile", required=True)
    p_rev.add_argument("--token-file", required=True)
    p_rev.add_argument("--token-type-hint", choices=("access_token", "refresh_token"), default="access_token")
    p_rev.add_argument("--client-id")
    p_rev.add_argument("--timeout", type=int, default=30)
    _add_dir_args(p_rev)

    return parser


def _validate_int_range(value: int, low: int, high: int, label: str) -> None:
    if not (low <= value <= high):
        raise AuthError(EXIT_TMP, "INVALID_ARG", f"{label} must be between {low} and {high}.")


def main(argv: Optional[Sequence[str]] = None) -> int:
    _install_signal_handlers()
    parser = _build_parser()
    try:
        args = parser.parse_args(argv)
    except SystemExit as exc:
        return int(exc.code) if isinstance(exc.code, int) else EXIT_USAGE

    env_json_diag = _is_truthy(os.environ.get("JSON_DIAGNOSTICS", "0"))
    env_quiet = _is_truthy(os.environ.get("QUIET", "0"))
    diag = Diagnostics(
        json_mode=bool(args.json_diagnostics) or env_json_diag,
        quiet=bool(args.quiet) or env_quiet,
        ack_ephemeral=bool(args.ack_ephemeral_policy),
    )

    tmp_fd = -1
    try:
        _harden_runtime(diag)

        if args.command == "list-profiles":
            return _cmd_list_profiles(args)
        if args.command == "describe":
            return _cmd_describe(args)
        if args.command == "self-check":
            return _cmd_self_check(args, diag)
        if args.command == "defaults":
            return _cmd_defaults(args, diag)

        # Stateful commands require a validated private tmpdir and run stale cleanup.
        tmp_fd, _, tmp_norm = _resolve_validated_tmpdir(
            cli_tmpdir=args.tmpdir,
            cli_b4l_dir=args.bash4llm_dir,
        )
        _cleanup_stale_tmp_files(tmp_fd)

        if args.command == "wizard":
            return _cmd_wizard(args, diag, tmp_fd, tmp_norm)

        if args.command == "login":
            _validate_int_range(args.timeout, 1, 120, "--timeout")
            _validate_int_range(args.max_wait, 30, 900, "--max-wait")
            profile = _get_profile(args.profile)
            _enforce_require_vault_policy(profile)
            if not profile.allowed_flows:
                raise AuthError(EXIT_TMP, "UNSUPPORTED_FLOW", f'Use "exchange" for profile "{profile.profile_id}".')

            defaults = _load_defaults_profiles(args.bash4llm_dir).get(profile.profile_id, {})
            # Full pre-flight validation BEFORE browser, TTY, or network calls.
            emit_mode, target_out = _resolve_emit_target(profile, args, tmp_fd, tmp_norm)
            if profile.grant_mode == GRANT_DEVICE_RFC8628:
                client_id, scope = _prepare_device_params(profile, args, defaults)
                saved_redirect = None
                flow = "device"
            else:
                flow, client_id, scope, redirect_uri = _prepare_pkce_params(profile, args, defaults)
                saved_redirect = redirect_uri if flow == "loopback" else None

            _warn_vault_precedence_preflight(profile, diag, args.bash4llm_dir)
            if not _confirm_tty_summary_if_needed(profile, args, emit_mode):
                diag.emit("INFO", 0, "OK", "Cancelled before starting authorization.", mandatory=True)
                return EXIT_OK

            if profile.grant_mode == GRANT_DEVICE_RFC8628:
                actual_mode, secret, expires_at = _run_device_login(profile, args, client_id, scope, diag)
            else:
                actual_mode, secret, expires_at = _run_pkce_login(
                    profile, args, flow, client_id, scope, saved_redirect, diag
                )

            _emit_credential_notices(profile, actual_mode, expires_at, diag)
            _deliver_secret(profile, actual_mode, secret, expires_at, emit_mode, target_out, tmp_fd, tmp_norm, diag)
            if args.save_defaults:
                _update_profile_defaults(
                    profile,
                    client_id=client_id,
                    scope=scope,
                    redirect_uri=saved_redirect,
                    cli_b4l_dir=args.bash4llm_dir,
                    diag=diag,
                )
            return EXIT_OK

        if args.command == "exchange":
            _validate_int_range(args.timeout, 1, 120, "--timeout")
            profile = _get_profile(args.profile)
            if profile.grant_mode not in (GRANT_EXCHANGE_RFC8693, GRANT_JWT_BEARER_RFC7523):
                raise AuthError(EXIT_TMP, "UNSUPPORTED_FLOW", f'Use "login" for profile "{profile.profile_id}".')
            _enforce_require_vault_policy(profile)

            allow_insecure = bool(args.allow_insecure_loopback_test)
            if profile.allow_custom_token_url:
                if not args.token_url:
                    raise AuthError(EXIT_TMP, "INVALID_ARG", f'Profile "{profile.profile_id}" requires --token-url.')
                _validate_custom_token_url(
                    args.token_url,
                    allow_custom_endpoint=bool(args.allow_custom_endpoint),
                    allow_insecure_loopback_test=allow_insecure,
                    cli_b4l_dir=args.bash4llm_dir,
                    diag=diag,
                )
                token_url = args.token_url
            else:
                if args.token_url is not None:
                    raise AuthError(
                        EXIT_SEC,
                        "DISALLOWED_URL",
                        f'Profile "{profile.profile_id}" uses a fixed official endpoint; --token-url is rejected.',
                    )
                if allow_insecure:
                    raise AuthError(EXIT_SEC, "DISALLOWED_URL", "--allow-insecure-loopback-test is allowed only on generic-* profiles.")
                token_url = profile.token_endpoint or ""

            defaults = _load_defaults_profiles(args.bash4llm_dir).get(profile.profile_id, {})
            # Full pre-flight validation BEFORE reading token file or sending POST.
            emit_mode, target_out = _resolve_emit_target(profile, args, tmp_fd, tmp_norm)
            client_id, scope, audience, subject_type = _prepare_exchange_params(
                profile, args, defaults, allow_insecure_loopback=allow_insecure
            )
            _warn_vault_precedence_preflight(profile, diag, args.bash4llm_dir)
            if not _confirm_tty_summary_if_needed(profile, args, emit_mode):
                diag.emit("INFO", 0, "OK", "Cancelled before starting token exchange.", mandatory=True)
                return EXIT_OK

            src_token = _read_secure_secret_file(args.subject_token_file, "--subject-token-file")
            if profile.grant_mode == GRANT_EXCHANGE_RFC8693:
                actual_mode, secret, expires_at = _exchange_rfc8693(
                    profile,
                    token_url,
                    src_token,
                    subject_type=subject_type or RFC8693_DEFAULT_SUBJECT_TYPE,
                    client_id=client_id,
                    scope=scope,
                    audience=audience,
                    resource_url=args.resource,
                    timeout=args.timeout,
                    diag=diag,
                    allow_insecure_loopback=allow_insecure,
                )
            else:
                actual_mode, secret, expires_at = _exchange_rfc7523(
                    profile,
                    token_url,
                    src_token,
                    client_id=client_id,
                    scope=scope,
                    audience=audience,
                    strict_aud=bool(args.strict_aud),
                    timeout=args.timeout,
                    diag=diag,
                    allow_insecure_loopback=allow_insecure,
                )
            _emit_credential_notices(profile, actual_mode, expires_at, diag)
            _deliver_secret(profile, actual_mode, secret, expires_at, emit_mode, target_out, tmp_fd, tmp_norm, diag)
            return EXIT_OK

        if args.command == "revoke":
            _validate_int_range(args.timeout, 1, 120, "--timeout")
            profile = _get_profile(args.profile)
            rev_ep = profile.revocation_endpoint
            if not rev_ep:
                raise AuthError(
                    EXIT_TMP,
                    "UNSUPPORTED_FLOW",
                    f'Profile "{profile.profile_id}" does not define an RFC 7009 revocation endpoint.',
                )
            defaults = _load_defaults_profiles(args.bash4llm_dir).get(profile.profile_id, {})
            client_id_raw = args.client_id if args.client_id is not None else defaults.get("client_id")
            client_id = _validate_client_id(profile, client_id_raw)
            tok = _read_secure_secret_file(args.token_file, "--token-file")
            form: Dict[str, str] = {
                "token": tok,
                "token_type_hint": args.token_type_hint,
            }
            if client_id:
                form["client_id"] = client_id
            status, _parsed, err_code = _http_post(
                rev_ep,
                urllib.parse.urlencode(form).encode("utf-8"),
                "application/x-www-form-urlencoded",
                float(args.timeout),
                expect_json=False,
            )
            if status < 200 or status >= 300 or err_code:
                raise _map_oauth_error(err_code, status)
            if profile.revocation_non_discriminating_200:
                diag.emit(
                    "NOTICE",
                    0,
                    "REVOCATION_HTTP200_NON_DISCRIMINATING",
                    MSG_REVOCATION_NON_DISCRIM,
                    profile=profile.profile_id,
                    mandatory=True,
                )
            else:
                diag.emit("INFO", 0, "OK", "Token revocation request accepted.", profile=profile.profile_id)
            return EXIT_OK

        raise AuthError(EXIT_USAGE, "INVALID_USAGE", f"Unknown command: {args.command}")

    except AuthError as exc:
        diag.emit("ERROR", exc.code, exc.reason, exc.message, mandatory=True)
        return exc.code
    except KeyboardInterrupt:
        diag.emit("ERROR", EXIT_SIGINT, "INTERRUPTED", "Operation interrupted by user.", mandatory=True)
        return EXIT_SIGINT
    finally:
        if tmp_fd != -1:
            try:
                os.close(tmp_fd)
            except OSError:
                pass


if __name__ == "__main__":
    raise SystemExit(main())
