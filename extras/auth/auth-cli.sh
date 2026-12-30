#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# =============================================================================
# Bash4LLM+ -- Bash-first wrapper for the LLM
# File: extras/auth/auth-cli.sh
# Component: Verified Multi-Backend Authentication Hub (sourced in Core subshell)
# Copyright (C) 2026 Cristian Evangelisti
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# =============================================================================
# Notes:
#   - Designed to be staged, Ed25519-verified, and sourced strictly inside Core's
#     isolated subshell by _dispatch_auth_cli() (mode 0600; no _exec_rel entry).
#   - Default authentication in Bash4LLM Core remains API Key
#     (B4LV2 Vault > environment variable > blind TTY prompt).
#   - Zero eval, zero dynamic backend auto-discovery (closed backend registry),
#     zero secret handling inside this hub.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  printf 'auth-cli.sh: ERROR: This hub must be invoked via "./bash4llm --auth" (not directly).\n' >&2
  exit 15
fi

# Closed registry of optional vendor backends (beyond default API Key / B4LV2).
# Format per backend is hardcoded inside _b4l_acli_main().
_b4l_acli_usage() {
  cat >&2 <<'EOF'
Bash4LLM+ Optional Authentication Hub (--auth / --authentication)

Default Core authentication remains API Key:
  B4LV2 Vault -> environment variable -> blind TTY prompt
Manage API keys in the encrypted Vault with: ./bash4llm --vault

Usage:
  ./bash4llm --auth                         Interactive selector (TTY)
  ./bash4llm --auth status                  Show default Vault & backend status
  ./bash4llm --auth list-backends [--json]  List registered optional backends
  ./bash4llm --auth oauth <cmd> [args...]   Invoke OAuth 2.0 / STS backend
  ./bash4llm --auth <shortcut> [args...]    Direct shortcut for backend "oauth"

Shortcuts forwarded to backend "oauth" (extras/auth/oauth_sts.py):
  wizard | defaults | login | exchange | revoke | list-profiles | describe | self-check

Examples:
  ./bash4llm --auth wizard
  ./bash4llm --auth list-profiles --verbose
  ./bash4llm --auth login --profile openrouter-pkce --flow loopback --out-auto
  ./bash4llm --auth login --profile huggingface-device --client-id <ID> --out-auto
EOF
}

_b4l_acli_is_truthy() {
  case "${1:-}" in
    1|true|TRUE|True|yes|YES|Yes) return 0 ;;
    *) return 1 ;;
  esac
}

_b4l_acli_check_python310() {
  local _b4l_py="" _b4l_rc=0 _b4l_ver=""
  _b4l_py="$(type -P python3 2>/dev/null || true)"
  if [ -z "$_b4l_py" ] || [ ! -x "$_b4l_py" ] || [ -d "$_b4l_py" ]; then
    printf 'missing'
    return 1
  fi
  _run_clean_env "$_b4l_py" -I -B -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 15)' >/dev/null 2>&1 || _b4l_rc=$?
  if [ "$_b4l_rc" -eq 0 ]; then
    _b4l_ver="$(_run_clean_env "$_b4l_py" -I -B -c 'import sys; print(sys.version.split()[0])' 2>/dev/null || printf 'ok')"
    printf '%s' "$_b4l_ver"
    return 0
  elif [ "$_b4l_rc" -eq 15 ]; then
    _b4l_ver="$(_run_clean_env "$_b4l_py" -I -B -c 'import sys; print(sys.version.split()[0])' 2>/dev/null || printf '<3.10')"
    printf 'unsupported:%s' "$_b4l_ver"
    return 2
  fi
  printf 'error'
  return 3
}

_b4l_acli_oauth_file_state() {
  local _b4l_ext="${BASH4LLM_EXTRAS_DIR:-}" _b4l_p=""
  _b4l_ext="${_b4l_ext%/}"
  [ -n "$_b4l_ext" ] || { printf 'missing'; return 1; }
  _b4l_p="${_b4l_ext}/auth/oauth_sts.py"
  if [ -L "$_b4l_p" ] || { [ -e "$_b4l_p" ] && [ ! -f "$_b4l_p" ]; }; then
    printf 'unsafe'
    return 2
  fi
  if [ ! -f "$_b4l_p" ]; then
    printf 'missing'
    return 1
  fi
  if [ ! -r "$_b4l_p" ]; then
    printf 'unreadable'
    return 2
  fi
  printf 'present'
  return 0
}

_b4l_acli_status() {
  local _b4l_vstate="${B4L_VAULT_STATE:-0}" _b4l_vlabel="NOT_INITIALIZED"
  local _b4l_req="0" _b4l_py_st="" _b4l_py_rc=0 _b4l_f_st="" _b4l_f_rc=0
  local _b4l_oauth_ready="no"

  case "$_b4l_vstate" in
    1) _b4l_vlabel="INITIALIZED (takes priority over env vars)" ;;
    2) _b4l_vlabel="UNSAFE (symlink detected on vault file)" ;;
    *) _b4l_vlabel="NOT_INITIALIZED" ;;
  esac
  if _b4l_acli_is_truthy "${BASH4LLM_REQUIRE_VAULT:-0}"; then
    _b4l_req="1 (ephemeral non-vault tokens blocked, rc=17)"
  else
    _b4l_req="0"
  fi

  _b4l_f_st="$(_b4l_acli_oauth_file_state)" || _b4l_f_rc=$?
  _b4l_py_st="$(_b4l_acli_check_python310)" || _b4l_py_rc=$?
  if [ "$_b4l_f_rc" -eq 0 ] && [ "$_b4l_py_rc" -eq 0 ]; then
    _b4l_oauth_ready="yes"
  fi

  if _b4l_acli_is_truthy "${JSON_DIAGNOSTICS:-0}"; then
    local _b4l_jq=""
    _b4l_jq="$(type -P jq 2>/dev/null || true)"
    if [ -n "$_b4l_jq" ]; then
      _run_clean_env "$_b4l_jq" -n -c \
        --arg default_mode "api_key" \
        --arg vault_state "$_b4l_vstate" \
        --argjson require_vault "$(_b4l_acli_is_truthy "${BASH4LLM_REQUIRE_VAULT:-0}" && printf 'true' || printf 'false')" \
        --arg oauth_file "$_b4l_f_st" \
        --arg oauth_python "$_b4l_py_st" \
        --argjson oauth_ready "$([ "$_b4l_oauth_ready" = "yes" ] && printf 'true' || printf 'false')" \
        '{default_mode:$default_mode, vault_state:$vault_state, require_vault:$require_vault, backends:[{id:"oauth", module:"auth/oauth_sts.py", file_status:$oauth_file, python_status:$oauth_python, ready:$oauth_ready}]}'
      return 0
    fi
  fi

  printf 'Bash4LLM+ Authentication Status\n'
  printf '  Default mode         : api-key (Vault B4LV2 -> env -> blind TTY prompt)\n'
  printf '  B4LV2 Vault status   : %s\n' "$_b4l_vlabel"
  printf '  BASH4LLM_REQUIRE_VAULT: %s\n' "$_b4l_req"
  printf '  Vault manager        : ./bash4llm --vault\n'
  printf '  Temp dir (auth files): %s\n' "${BASH4LLM_TMPDIR:-<unset>}"
  printf 'Optional backends (verified Ed25519 + SHA-256 on each call):\n'
  printf '  - oauth (auth/oauth_sts.py): ready=%s file=%s python3=%s\n' \
    "$_b4l_oauth_ready" "$_b4l_f_st" "$_b4l_py_st"
  return 0
}

_b4l_acli_list_backends() {
  local _b4l_want_json=0
  if [ "$#" -gt 0 ]; then
    case "$1" in
      --json)
        if [ "$#" -gt 1 ]; then
          log_error "ARGS" "Unexpected argument after --json: $2" 2
          return 2
        fi
        _b4l_want_json=1
        ;;
      *)
        log_error "ARGS" "Unknown option for list-backends: $1" 2
        return 2
        ;;
    esac
  fi

  local _b4l_f_st="" _b4l_f_rc=0 _b4l_py_st="" _b4l_py_rc=0 _b4l_ready="false"
  _b4l_f_st="$(_b4l_acli_oauth_file_state)" || _b4l_f_rc=$?
  _b4l_py_st="$(_b4l_acli_check_python310)" || _b4l_py_rc=$?
  if [ "$_b4l_f_rc" -eq 0 ] && [ "$_b4l_py_rc" -eq 0 ]; then
    _b4l_ready="true"
  fi

  if [ "$_b4l_want_json" -eq 1 ]; then
    local _b4l_jq=""
    _b4l_jq="$(type -P jq 2>/dev/null || true)"
    if [ -n "$_b4l_jq" ]; then
      _run_clean_env "$_b4l_jq" -n -c \
        --arg file_status "$_b4l_f_st" \
        --arg python_status "$_b4l_py_st" \
        --argjson ready "$_b4l_ready" \
        '[{id:"oauth", module:"auth/oauth_sts.py", description:"OAuth 2.0 PKCE/Device and STS RFC 8693/7523 (stdlib only)", runtime:"python>=3.10", file_status:$file_status, python_status:$python_status, ready:$ready}]'
      return 0
    fi
    printf '[{"id":"oauth","module":"auth/oauth_sts.py","ready":%s}]\n' "$_b4l_ready"
    return 0
  fi

  printf 'oauth\tauth/oauth_sts.py\tready=%s\tOAuth 2.0 PKCE/Device & STS RFC 8693/7523 (Python >= 3.10 stdlib)\n' "$_b4l_ready"
  return 0
}

_b4l_acli_run_oauth() {
  local _b4l_ext="${BASH4LLM_EXTRAS_DIR:-}" _b4l_tmp="${BASH4LLM_TMPDIR:-}"
  local _b4l_py_src="" _b4l_py_bin="" _b4l_py_st="" _b4l_py_rc=0 _b4l_run_rc=0

  _b4l_ext="${_b4l_ext%/}"
  _b4l_tmp="${_b4l_tmp%/}"
  if [ -z "$_b4l_ext" ]; then
    log_error "SEC" "BASH4LLM_EXTRAS_DIR is empty; cannot verify oauth backend"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ -z "$_b4l_tmp" ] || [ -L "$_b4l_tmp" ] || [ ! -d "$_b4l_tmp" ] || [ ! -w "$_b4l_tmp" ]; then
    log_error "SEC" "BASH4LLM_TMPDIR unavailable or unsafe for staging oauth backend"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi

  _b4l_py_src="${_b4l_ext}/auth/oauth_sts.py"
  # Reject symlink or non-regular file before absence check (fail-closed)
  if [ -L "$_b4l_py_src" ] || { [ -e "$_b4l_py_src" ] && [ ! -f "$_b4l_py_src" ]; }; then
    log_error "SEC" "Unsafe file type or symbolic link detected for oauth backend: $_b4l_py_src"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ ! -f "$_b4l_py_src" ]; then
    log_error "TMP" "Backend module 'extras/auth/oauth_sts.py' is not installed. Run: ./bash4llm --install-extras"
    return "${BASH4LLM_ERR_TMP:-15}"
  fi
  if [ ! -r "$_b4l_py_src" ] || ! validate_path_security "$_b4l_py_src"; then
    log_error "SEC" "OAuth backend failed readability or path security validation: $_b4l_py_src"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi

  _b4l_py_bin="$(type -P python3 2>/dev/null || true)"
  if [ -z "$_b4l_py_bin" ] || [ ! -x "$_b4l_py_bin" ] || [ -d "$_b4l_py_bin" ]; then
    log_error "TMP" "Required on-demand runtime 'python3' (>= 3.10) not found in PATH for backend 'oauth'"
    return "${BASH4LLM_ERR_TMP:-15}"
  fi
  _b4l_py_st="$(_b4l_acli_check_python310)" || _b4l_py_rc=$?
  if [ "$_b4l_py_rc" -ne 0 ]; then
    log_error "TMP" "Python >= 3.10 is required for backend 'oauth' (status: ${_b4l_py_st})"
    return "${BASH4LLM_ERR_TMP:-15}"
  fi

  # Nested subshell keeps its own trap so _dispatch_auth_cli's staging trap stays intact
  (
    _b4l_py_staged=""
    _b4l_inner_rc=0
    trap '[ -n "${_b4l_py_staged:-}" ] && [ ! -L "$_b4l_py_staged" ] && rm -f -- "$_b4l_py_staged" 2>/dev/null || true' EXIT
    trap '[ -n "${_b4l_py_staged:-}" ] && [ ! -L "$_b4l_py_staged" ] && rm -f -- "$_b4l_py_staged" 2>/dev/null || true; exit 130' INT
    trap '[ -n "${_b4l_py_staged:-}" ] && [ ! -L "$_b4l_py_staged" ] && rm -f -- "$_b4l_py_staged" 2>/dev/null || true; exit 143' TERM

    _b4l_py_staged="$( ( umask 077; mktemp "${_b4l_tmp}/.staged.oauth.XXXXXX" ) 2>/dev/null || true )"
    if [ -z "$_b4l_py_staged" ] || ! _safe_copy_regular_file "$_b4l_py_src" "$_b4l_py_staged" || [ -L "$_b4l_py_staged" ] || [ ! -f "$_b4l_py_staged" ]; then
      log_error "SEC" "Failed to stage oauth backend safely: $_b4l_py_src"
      exit "${BASH4LLM_ERR_SEC:-17}"
    fi
    if ! verify_module_integrity "$_b4l_py_staged" "vendor" "auth/oauth_sts.py"; then
      log_error "SEC" "OAuth backend failed integrity or Ed25519 signature verification: $_b4l_py_src"
      exit "${BASH4LLM_ERR_SEC:-17}"
    fi

    _run_clean_env "$_b4l_py_bin" -I -B "$_b4l_py_staged" "$@" || _b4l_inner_rc=$?
    exit "$_b4l_inner_rc"
  ) || _b4l_run_rc=$?
  return "$_b4l_run_rc"
}

_b4l_acli_menu() {
  local _b4l_sel="" _b4l_rc=0
  if [ ! -t 0 ]; then
    _b4l_acli_usage
    return 2
  fi

  printf '\nBash4LLM+ Authentication Selector\n' >&2
  printf '  Default mode: API Key (B4LV2 Vault -> env -> blind TTY prompt)\n' >&2
  printf '  Manage saved API keys with: ./bash4llm --vault\n\n' >&2
  printf '  1) Show authentication & backend status\n' >&2
  printf '  2) Launch OAuth 2.0 / STS guided wizard (oauth_sts.py)\n' >&2
  printf '  3) List OAuth 2.0 / STS profiles\n' >&2
  printf '  4) Run OAuth 2.0 / STS self-check\n' >&2
  printf '  5) Exit\n' >&2

  while :; do
    printf '> ' >&2
    if ! IFS= read -r _b4l_sel; then
      printf '\n' >&2
      return 0
    fi
    _b4l_sel="${_b4l_sel#"${_b4l_sel%%[![:space:]]*}"}"
    _b4l_sel="${_b4l_sel%"${_b4l_sel##*[![:space:]]}"}"
    case "$_b4l_sel" in
      1)
        _b4l_acli_status || _b4l_rc=$?
        return "$_b4l_rc"
        ;;
      2)
        _b4l_acli_run_oauth wizard || _b4l_rc=$?
        return "$_b4l_rc"
        ;;
      3)
        _b4l_acli_run_oauth list-profiles --verbose || _b4l_rc=$?
        return "$_b4l_rc"
        ;;
      4)
        _b4l_acli_run_oauth self-check || _b4l_rc=$?
        return "$_b4l_rc"
        ;;
      5|q|Q|exit)
        return 0
        ;;
      *)
        printf 'Invalid selection. Enter 1-5.\n' >&2
        ;;
    esac
  done
}

_b4l_acli_main() {
  if [ "$#" -eq 0 ]; then
    _b4l_acli_menu
    return $?
  fi

  local _b4l_cmd="$1"
  shift

  case "$_b4l_cmd" in
    -h|--help|help)
      _b4l_acli_usage
      return 0
      ;;
    --version)
      printf 'auth-cli.sh 1.0.0\n'
      return 0
      ;;
    status)
      if [ "$#" -gt 0 ]; then
        log_error "ARGS" "Unexpected argument for 'status': $1" 2
        return 2
      fi
      _b4l_acli_status
      return $?
      ;;
    list-backends)
      _b4l_acli_list_backends "$@"
      return $?
      ;;
    oauth)
      _b4l_acli_run_oauth "$@"
      return $?
      ;;
    wizard|defaults|login|exchange|revoke|list-profiles|describe|self-check)
      _b4l_acli_run_oauth "$_b4l_cmd" "$@"
      return $?
      ;;
    *)
      log_error "ARGS" "Unknown --auth backend or command: ${_b4l_cmd}. Use './bash4llm --auth --help'." 2
      return 2
      ;;
  esac
}
