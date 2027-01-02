#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# ======================================
# Bash4LLM⁺ — Bash-first wrapper for the LLM
# File: extras/gui-py/gui-py.sh
# Component: GUI WebApp Launcher Wrapper for bash4llm⁺
# Copyright (C) 2026 Cristian Evangelisti
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# ======================================
# Security Level: T3 Hardened | POSIX compliant wrapper

set -euo pipefail

# Environment Sanitization
umask 077
unset BASH_ENV ENV CDPATH GLOBIGNORE BASH4LLM_AUTH_TOKEN PS4 BASH_XTRACEFD BASH_LOADABLES_PATH PYTHONSTARTUP PYTHONPATH

_gui_src_dir="$(dirname -- "${BASH_SOURCE[0]}")"
if [ -L "${_gui_src_dir%/}" ]; then
  printf 'bash4llm-gui: FATAL ERROR: GUI directory must not be a symbolic link.\n' >&2
  exit 17
fi
SCRIPT_DIR="$(cd -P -- "${_gui_src_dir}" >/dev/null 2>&1 && pwd -P)" || {
  printf 'bash4llm-gui: FATAL ERROR: Cannot resolve GUI directory.\n' >&2
  exit 15
}
unset _gui_src_dir

# Deterministic Core Script Resolution (Closed-World Data Policy, fail-closed on symlinks)
if [ -n "${BASH4LLM_CORE_SCRIPT:-}" ]; then
  if [ -L "${BASH4LLM_CORE_SCRIPT}" ] || [ ! -f "${BASH4LLM_CORE_SCRIPT}" ] || [ ! -r "${BASH4LLM_CORE_SCRIPT}" ]; then
    printf 'bash4llm-gui: FATAL ERROR: BASH4LLM_CORE_SCRIPT is a symlink, non-regular, or unreadable.\n' >&2
    exit 17
  fi
  _cs_dir="$(cd -P -- "$(dirname -- "${BASH4LLM_CORE_SCRIPT}")" >/dev/null 2>&1 && pwd -P)" || exit 17
  CORE_SCRIPT="${_cs_dir%/}/$(basename -- "${BASH4LLM_CORE_SCRIPT}")"
  unset _cs_dir
  if [ -L "$CORE_SCRIPT" ] || [ ! -f "$CORE_SCRIPT" ] || [ ! -r "$CORE_SCRIPT" ]; then
    printf 'bash4llm-gui: FATAL ERROR: Resolved BASH4LLM_CORE_SCRIPT is unsafe.\n' >&2
    exit 17
  fi
else
  _cand_2="$(cd -P -- "${SCRIPT_DIR}/../.." >/dev/null 2>&1 && pwd -P || true)"
  _cand_3="$(cd -P -- "${SCRIPT_DIR}/../../.." >/dev/null 2>&1 && pwd -P || true)"
  CORE_SCRIPT=""
  for _cand in \
    "${_cand_3:+${_cand_3}/bin/bash4llm}" \
    "${_cand_3:+${_cand_3}/bash4llm}" \
    "${_cand_2:+${_cand_2}/bin/bash4llm}" \
    "${_cand_2:+${_cand_2}/bash4llm}"; do
    [ -n "$_cand" ] || continue
    if [ -L "$_cand" ]; then
      printf 'bash4llm-gui: FATAL ERROR: Core script candidate must not be a symbolic link: %s\n' "$_cand" >&2
      exit 17
    fi
    if [ -f "$_cand" ] && [ -r "$_cand" ]; then
      CORE_SCRIPT="$_cand"
      break
    fi
  done
  unset _cand_2 _cand_3 _cand
  if [ -z "$CORE_SCRIPT" ]; then
    printf 'bash4llm-gui: FATAL ERROR: Core script bash4llm not found at canonical path.\n' >&2
    exit 15
  fi
fi
export BASH4LLM_CORE_SCRIPT="${CORE_SCRIPT}"

MAIN_PY="${SCRIPT_DIR}/main.py"
if [ -L "$MAIN_PY" ] || [ ! -f "$MAIN_PY" ] || [ ! -r "$MAIN_PY" ]; then
  printf 'bash4llm-gui: FATAL ERROR: main.py is missing, unreadable, or a symbolic link.\n' >&2
  exit 17
fi

# 1. Python Interpreter Presence Check (physical executable only)
PYTHON_BIN="$(type -P python3 2>/dev/null || true)"
if [ -z "$PYTHON_BIN" ] || [ ! -x "$PYTHON_BIN" ]; then
  printf 'bash4llm-gui: FATAL ERROR: python3 is not installed or not available in PATH.\n' >&2
  printf 'Please install Python 3.10 or higher using your platform package manager.\n' >&2
  exit 15
fi

# 2. Python Version Check (>= 3.10 via native Python tuple comparison)
if ! "$PYTHON_BIN" -B -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null; then
  PYTHON_VER="$("$PYTHON_BIN" -B -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")' 2>/dev/null || echo "unknown")"
  printf 'bash4llm-gui: FATAL ERROR: Python 3.10 or superior is required (found %s).\n' "$PYTHON_VER" >&2
  exit 15
fi

# 3. Check Required Python Dependencies - ZERO AUTOMATISMS POLICY
MISSING_DEPS=""
"$PYTHON_BIN" -B -c "import fastapi" 2>/dev/null || MISSING_DEPS="${MISSING_DEPS} fastapi"
"$PYTHON_BIN" -B -c "import uvicorn" 2>/dev/null || MISSING_DEPS="${MISSING_DEPS} uvicorn"
"$PYTHON_BIN" -B -c "import pydantic" 2>/dev/null || MISSING_DEPS="${MISSING_DEPS} pydantic"
"$PYTHON_BIN" -B -c "import python_multipart" 2>/dev/null \
  || "$PYTHON_BIN" -B -c "import multipart" 2>/dev/null \
  || MISSING_DEPS="${MISSING_DEPS} python-multipart"

if [ -n "$MISSING_DEPS" ]; then
  printf 'bash4llm-gui: FATAL ERROR: Missing required Python dependencies:%s\n' "$MISSING_DEPS" >&2
  printf 'Automatic package installation is strictly prohibited by security policy.\n' >&2
  printf 'Please install missing dependencies manually using your system package manager or pip:\n' >&2
  printf '    python3 -m pip install%s\n' "$MISSING_DEPS" >&2
  exit 15
fi

# 4. Verify integrity of Python GUI modules via Core Ed25519 + SHA-256 before execution
_gui_extras_dir="${BASH4LLM_EXTRAS_DIR:-}"
if [ -z "$_gui_extras_dir" ]; then
  _gui_extras_dir="$(cd -P -- "${SCRIPT_DIR}/.." >/dev/null 2>&1 && pwd -P || true)"
fi
(
  _gui_stg=""
  trap '[ -n "${_gui_stg:-}" ] && [ ! -L "$_gui_stg" ] && rm -f -- "$_gui_stg" 2>/dev/null || true' EXIT
  trap '[ -n "${_gui_stg:-}" ] && [ ! -L "$_gui_stg" ] && rm -f -- "$_gui_stg" 2>/dev/null || true; exit 130' INT
  trap '[ -n "${_gui_stg:-}" ] && [ ! -L "$_gui_stg" ] && rm -f -- "$_gui_stg" 2>/dev/null || true; exit 143' TERM
  BASH4LLM_EXTRAS_DIR="${_gui_extras_dir}"
  export BASH4LLM_EXTRAS_DIR
  BASH4LLM_SOURCE_ONLY=1
  BASH4LLM_VAULT_ENABLED=0
  # shellcheck source=/dev/null
  . "$CORE_SCRIPT" >/dev/null || exit $?
  validate_path_security "$CORE_SCRIPT" || exit 17
  safe_mkdir "$BASH4LLM_TMPDIR" 700 || exit $?
  for _pyf in main.py config.py models.py security.py ipc.py; do
    _pysrc="${SCRIPT_DIR}/${_pyf}"
    if [ -L "$_pysrc" ] || [ ! -f "$_pysrc" ] || [ ! -r "$_pysrc" ] || ! validate_path_security "$_pysrc"; then
      exit 17
    fi
    _gui_stg="$(_tmpf file "$BASH4LLM_TMPDIR" "staged.gui" 2>/dev/null || true)"
    [ -n "$_gui_stg" ] && _safe_copy_regular_file "$_pysrc" "$_gui_stg" && [ ! -L "$_gui_stg" ] && [ -f "$_gui_stg" ] || exit 17
    verify_module_integrity "$_gui_stg" "vendor" "gui-py/${_pyf}" || exit 17
    rm -f -- "$_gui_stg" 2>/dev/null || true
    _gui_stg=""
  done
) || {
  _iv_rc=$?
  printf 'bash4llm-gui: FATAL ERROR: Integrity verification failed for GUI Python modules (rc=%d).\n' "$_iv_rc" >&2
  exit "$_iv_rc"
}
unset _gui_extras_dir

# 5. Delegate Execution to Python Adapter Entrypoint (-B avoids writing .pyc into signed extras)
exec "$PYTHON_BIN" -B "${MAIN_PY}" "$@"
