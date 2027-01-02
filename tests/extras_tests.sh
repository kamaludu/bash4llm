#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# =============================================================================
# Bash4LLM+ — Bash-first wrapper for the LLM
# File: tests/extras_tests.sh
# Tests: offline, isolated test suite for optional modules in extras/
# Copyright (C) 2026 Cristian Evangelisti
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# =============================================================================
# Exit codes: 0 = zero FAIL (SKIP reported separately, never counted as PASS),
#             1 = at least one FAIL, 2 = missing fatal precondition.
# =============================================================================
if [ -z "${BASH_VERSION:-}" ] || [ "${BASH_VERSINFO[0]:-0}" -lt 4 ] \
   || { [ "${BASH_VERSINFO[0]:-0}" -eq 4 ] && [ "${BASH_VERSINFO[1]:-0}" -lt 2 ]; }; then
  printf 'FAIL: Bash 4.2+ required for tests/extras_tests.sh (detected: %s).\n' "${BASH_VERSION:-non-bash}" >&2
  exit 2
fi

set -euo pipefail

_uname_s="$(uname -s 2>/dev/null || echo "")"
case "$_uname_s" in
  *MSYS*|*MINGW*)
    printf 'FAIL: MSYS2/MinGW/Git Bash (%s) is not supported by Bash4LLM+ Core.\n' "$_uname_s" >&2
    exit 2
    ;;
esac

_td_decl="$(declare -p TMPDIR 2>/dev/null || true)"
if [[ "$_td_decl" =~ ^declare[[:space:]]+-[^[:space:]]*r ]]; then
  printf 'FAIL: TMPDIR is readonly in the calling shell (not supported, rc=15).\n' >&2
  exit 2
fi

if ! command -v jq >/dev/null 2>&1 || ! LC_ALL=C jq -n -e --rawfile _k /dev/null '$_k == ""' >/dev/null 2>&1; then
  printf 'FAIL: jq >= 1.6 with --rawfile support is required.\n' >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" >/dev/null 2>&1 && pwd -P)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." >/dev/null 2>&1 && pwd -P)"
EXTRAS_DIR="${ROOT_DIR}/extras"

CORE_PATH=""
if [ -f "${ROOT_DIR}/bin/bash4llm" ]; then
  CORE_PATH="${ROOT_DIR}/bin/bash4llm"
elif [ -f "${ROOT_DIR}/bash4llm" ]; then
  CORE_PATH="${ROOT_DIR}/bash4llm"
else
  printf 'FAIL: bash4llm Core not found in bin/bash4llm or ./bash4llm.\n' >&2
  exit 2
fi

if [ ! -d "$EXTRAS_DIR" ]; then
  printf 'FAIL: extras directory not found at %s.\n' "$EXTRAS_DIR" >&2
  exit 2
fi

_is_wsl_non_tier1() {
  local p="${1:-}" ur=""
  ur="$(uname -r 2>/dev/null || echo "")"
  case "$ur" in
    *microsoft*|*Microsoft*) ;;
    *) return 1 ;;
  esac
  [ -r /proc/mounts ] || return 0
  B4L_TARGET="$p" LC_ALL=C awk '
    BEGIN {
      t = ENVIRON["B4L_TARGET"]
      while (length(t) > 1 && substr(t, length(t), 1) == "/") t = substr(t, 1, length(t) - 1)
      best_len = -1; best_fs = ""
    }
    /^[[:space:]]*($|#)/ { next }
    NF >= 6 {
      mp = $2
      gsub(/\\040/, " ", mp)
      while (length(mp) > 1 && substr(mp, length(mp), 1) == "/") mp = substr(mp, 1, length(mp) - 1)
      ml = length(mp)
      if (mp == "/" || t == mp || (length(t) > ml && substr(t, 1, ml + 1) == mp "/")) {
        if (ml >= best_len) { best_len = ml; best_fs = tolower($3) }
      }
    }
    END {
      if (best_fs == "ext4" || best_fs == "tmpfs") exit 1
      exit 0
    }
  ' /proc/mounts 2>/dev/null
}

WORK_BASE=""
for cand in "${RUNNER_TEMP:-}" "${HOME:-}" "${PWD:-}"; do
  [ -n "$cand" ] && [ -d "$cand" ] && [ -w "$cand" ] && [ -x "$cand" ] || continue
  case "$_uname_s" in
    *CYGWIN*)
      case "$cand" in //[!/]*) continue ;; esac
      ;;
  esac
  canon="$(cd -P -- "$cand" >/dev/null 2>&1 && pwd -P)" || continue
  [ -n "$canon" ] && [ "$canon" != "/" ] || continue
  case "${canon%/}" in
    /|/tmp|/tmp/*|/var/tmp|/var/tmp/*|/dev/shm|/dev/shm/*|/private/tmp|/private/tmp/*|/private/var/tmp|/private/var/tmp/*|/data/local/tmp|/data/local/tmp/*)
      continue ;;
  esac
  if [ -n "${PREFIX:-}" ]; then
    _pfx="$(cd -P -- "${PREFIX}" >/dev/null 2>&1 && pwd -P || printf '%s' "${PREFIX%/}")"
    case "${canon%/}" in "${_pfx%/}/tmp"|"${_pfx%/}/tmp"/*) continue ;; esac
  fi
  _is_wsl_non_tier1 "$canon" && continue
  WORK_BASE="${canon%/}"
  break
done

if [ -z "$WORK_BASE" ]; then
  printf 'FAIL: no valid canonical base directory available for isolated test workspace.\n' >&2
  exit 2
fi

TEST_WORK="$( ( umask 077; mktemp -d "${WORK_BASE}/.b4l-extras.XXXXXX" ) )"
chmod 700 "$TEST_WORK"

trap 'if [ -n "${TEST_WORK:-}" ] && [ ! -L "$TEST_WORK" ] && [ -d "$TEST_WORK" ]; then chmod -R u+rwX -- "$TEST_WORK" 2>/dev/null || true; rm -rf -- "$TEST_WORK" 2>/dev/null || true; fi' EXIT
trap 'if [ -n "${TEST_WORK:-}" ] && [ ! -L "$TEST_WORK" ] && [ -d "$TEST_WORK" ]; then chmod -R u+rwX -- "$TEST_WORK" 2>/dev/null || true; rm -rf -- "$TEST_WORK" 2>/dev/null || true; fi; exit 130' INT
trap 'if [ -n "${TEST_WORK:-}" ] && [ ! -L "$TEST_WORK" ] && [ -d "$TEST_WORK" ]; then chmod -R u+rwX -- "$TEST_WORK" 2>/dev/null || true; rm -rf -- "$TEST_WORK" 2>/dev/null || true; fi; exit 143' TERM

PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0

record_pass() { printf '[PASS] %s [%s] %s\n' "$1" "$2" "$3"; PASS_COUNT=$((PASS_COUNT + 1)); }
record_fail() { printf '[FAIL] %s [%s] %s -- %s\n' "$1" "$2" "$3" "$4"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
record_skip() { printf '[SKIP] %s [%s] %s -- %s\n' "$1" "$2" "$3" "$4"; SKIP_COUNT=$((SKIP_COUNT + 1)); }

_unset_b4l_env() {
  unset BASH4LLM_DIR BASH4LLM_ROOT BASH4LLM_CONFIG_DIR BASH4LLM_MODELS_DIR \
        BASH4LLM_TEMPLATES_DIR BASH4LLM_HISTORY_DIR BASH4LLM_TMPDIR \
        BASH4LLM_RUN_DIR BASH4LLM_LOCKS_DIR BASH4LLM_RATES_DIR \
        BASH4LLM_EXTRAS_DIR PROVIDERS_DIR BASH4LLM_LOCAL_EXTRAS_DIR \
        LOCAL_PROVIDERS_DIR BASH4LLM_PROVIDER_URL BASH4LLM_API_URL \
        BASH4LLM_API_KEY BASH4LLM_ALLOW_INSECURE_LOOPBACK \
        BASH4LLM_REQUIRE_VAULT BASH4LLM_VAULT_ENABLED \
        BASH4LLM_SESSION_ENGINE BASH4LLM_HOOK_MODULE \
        BASH4LLM_SKIP_NETWORK BASH4LLM_ENFORCE_NO_NETWORK_IF_QUIET \
        BASH4LLM_RATE_LIMIT BASH4LLM_MAX_INPUT_BYTES \
        BASH4LLM_MAX_STREAM_RAW_BYTES MAX_STAGE_BYTES \
        BASH4LLM_LOCK_TIMEOUT_TMP BASH4LLM_LOCK_TIMEOUT_MODELS BASH4LLM_LOCK_TIMEOUT_HISTORY \
        BASH4LLM_SESSION_SEGMENT_MAX_BYTES BASH4LLM_SESSION_SEGMENT_MAX_FILES \
        BASH4LLM_SESSION_COMPRESSION_ENABLED BASH4LLM_SESSION_COMPRESSION_CMD \
        BASH4LLM_SESSION_MAX_GZ_BYTES BASH4LLM_SESSION_TARGET_BYTES \
        BASH4LLM_SESSION_MIN_MESSAGES BASH4LLM_SESSION_MAX_MESSAGES \
        BASH4LLM_SESSION_DEDUP_ENABLED BASH4LLM_SESSION_DEDUP_WINDOW \
        SESSION_CACHE_ENABLED SESSION_CACHE_TTL_SEC \
        BASH4LLM_SML_GATE_RATE_LIMIT BASH4LLM_SML_CHECK_SECRETS \
        BASH4LLM_SML_CHECK_INVISIBLES BASH4LLM_SML_UNWRAP_FENCES \
        BASH4LLM_SML_NORMALIZE_CRLF BASH4LLM_SML_FAIL_ON_HALT_TRANSITION \
        BASH4LLM_SML_ALLOWED_EVIDENCE BASH4LLM_SML_DENY_EVIDENCE \
        BASH4LLM_SML_BLOCK_TRANSITIONS BASH4LLM_SML_GATE_LOG \
        BASH4LLM_ROTATE_HISTORY BASH4LLM_LOG BASH4LLM_SOURCE_ONLY \
        BASH4LLM_DECRYPTED_VAULT_JSON BASH4LLM_VAULT_PASS BASH4LLM_DEBUG \
        BASH4LLM_STAT_BIN BASH4LLM_STAT_DIALECT BASH4LLM_HEAD_C_BIN BASH4LLM_ENV_BIN \
        BASH4LLM_CORE_SCRIPT BASH4LLM_ACTIVE_THREAD BASH4LLM_ACTIVE_MODEL \
        BASH4LLM_ACTIVE_TEMPERATURE B4L_TUI_SOURCE_ONLY \
        PROVIDER PROVIDER_CLI PROVIDER_API_ENV_groq MODELS_FILE \
        MODEL TEMPERATURE TURE MAX_TOKENS MAX_RETRIES MAX_MODELS \
        STREAM_MODE OUTPUT_MODE THRESHOLD FORMAT CONTENT JSON_INPUT \
        MESSAGES_JSON BUILD_MESSAGES_FILE SYSTEM_PROMPT TEMPLATE \
        BATCH_FILE THREAD_ID THREAD_WINDOW VALIDATE_SML VALIDATE_REGEX \
        SANITIZE_OUTPUT JSON_DIAGNOSTICS DEBUG DEBUG_PRESERVE QUIET \
        DRY_RUN ALLOW_API_CALLS FORCE_SAVE_MODE OUT_PATH \
        RUN_TMPDIR PAYLOAD RESP ERRF GROQ_API_KEY BOOTSTRAP_ONLY \
        NO_COLOR _B4L_RT_CTX 2>/dev/null || true
}

_has_python310() {
  local py=""
  py="$(type -P python3 2>/dev/null || true)"
  [ -n "$py" ] && [ -x "$py" ] && [ ! -d "$py" ] || return 1
  "$py" -I -B -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' >/dev/null 2>&1
}

# =============================================================================
# A. STATIC SYNTAX & HYGIENE CHECKS ACROSS EXTRAS
# =============================================================================
# EX-ST-01: bash -n across all .sh scripts in extras/
_st1_bad=""
_st1_cnt=0
while IFS= read -r -d '' _sf; do
  _st1_cnt=$((_st1_cnt + 1))
  if ! bash -n "$_sf" >/dev/null 2>&1; then
    _st1_bad="${_st1_bad} ${_sf#"${ROOT_DIR}/"}"
  fi
done < <(find "$EXTRAS_DIR" -type f -name '*.sh' -print0 2>/dev/null)
if [ "$_st1_cnt" -gt 0 ] && [ -z "$_st1_bad" ]; then
  record_pass "EX-ST-01" "STATIC" "All ${_st1_cnt} shell modules in extras/ pass bash -n"
else
  record_fail "EX-ST-01" "STATIC" "Shell syntax check in extras/" "count=$_st1_cnt bad=${_st1_bad:-none}"
fi

# EX-ST-02: Zero active eval and zero hardcoded /tmp/ writes in extras/ shell modules
_st2_bad=""
while IFS= read -r -d '' _sf; do
  if [ "${_sf#"${EXTRAS_DIR}/"}" = "docs/core-notes.sh" ]; then
    continue
  fi
  if awk '/^[[:space:]]*#/ { next } $0 ~ /(^|[[:space:];|&(){}])eval([[:space:];|&)}]|$)/ { f=1; exit } END { exit(f?0:1) }' "$_sf"; then
    _st2_bad="${_st2_bad} ${_sf#"${ROOT_DIR}/"}:eval"
  fi
  if awk '/^[[:space:]]*#/ { next } $0 ~ /(>>?[[:space:]]*["\047]?\/tmp\/|mktemp([[:space:]]+-[a-zA-Z]+)*[[:space:]]+["\047]?\/tmp(\/|[[:space:]"\047]|$))/ { f=1; exit } END { exit(f?0:1) }' "$_sf"; then
    _st2_bad="${_st2_bad} ${_sf#"${ROOT_DIR}/"}:tmp"
  fi
done < <(find "$EXTRAS_DIR" -type f -name '*.sh' -print0 2>/dev/null)
if [ -z "$_st2_bad" ]; then
  record_pass "EX-ST-02" "STATIC" "No active eval or hardcoded /tmp/ writes in extras/ shell scripts"
else
  record_fail "EX-ST-02" "STATIC" "Zero-eval / no-/tmp check in extras/" "violations:${_st2_bad}"
fi

# EX-ST-03 & EX-ST-04: Python AST parse (zero .pyc writes in repo) & ipc.py/security.py contract
_py_bin="$(type -P python3 2>/dev/null || true)"
if _has_python310; then
  _py_list=()
  while IFS= read -r -d '' _pf; do
    _py_list+=("$_pf")
  done < <(find "$EXTRAS_DIR" -type f -name '*.py' -print0 2>/dev/null)
  if [ "${#_py_list[@]}" -gt 0 ] && "$_py_bin" -I -B -c '
import ast, sys
for p in sys.argv[1:]:
    with open(p, encoding="utf-8") as fh:
        ast.parse(fh.read(), filename=p)
' "${_py_list[@]}" >/dev/null 2>&1; then
    record_pass "EX-ST-03" "STATIC" "All ${#_py_list[@]} Python files in extras/ parse cleanly via ast.parse"
  else
    record_fail "EX-ST-03" "STATIC" "Python AST parse in extras/" "parse error or missing files"
  fi

  if [ -f "${EXTRAS_DIR}/gui-py/ipc.py" ] && [ -f "${EXTRAS_DIR}/gui-py/security.py" ] \
     && "$_py_bin" -I -B -c '
import ast, sys
ipc_t = ast.parse(open(sys.argv[1], encoding="utf-8").read(), filename=sys.argv[1])
sec_t = ast.parse(open(sys.argv[2], encoding="utf-8").read(), filename=sys.argv[2])
imported = {a.name for n in ast.walk(ipc_t) if isinstance(n, ast.ImportFrom) and n.module == "security" for a in n.names}
used = any(isinstance(n, ast.Name) and n.id == "MAX_REQUEST_BODY_BYTES" for n in ast.walk(ipc_t))
defined = any(
    isinstance(n, ast.Assign) and any(isinstance(t, ast.Name) and t.id == "MAX_REQUEST_BODY_BYTES" for t in n.targets)
    for n in ast.walk(sec_t)
)
assert "MAX_REQUEST_BODY_BYTES" in imported and used and defined
' "${EXTRAS_DIR}/gui-py/ipc.py" "${EXTRAS_DIR}/gui-py/security.py" >/dev/null 2>&1; then
    record_pass "EX-ST-04" "STATIC" "gui-py/ipc.py imports and uses MAX_REQUEST_BODY_BYTES from security.py"
  else
    record_fail "EX-ST-04" "STATIC" "gui-py MAX_REQUEST_BODY_BYTES contract" "missing definition, import, or usage"
  fi
else
  record_skip "EX-ST-03" "STATIC" "Python AST parse in extras/" "python3 >= 3.10 unavailable"
  record_skip "EX-ST-04" "STATIC" "gui-py MAX_REQUEST_BODY_BYTES contract" "python3 >= 3.10 unavailable"
fi

# EX-ST-05: Real repo extras/manifest.sha256 checksums + closed allowlist consistency
_mf_real="${EXTRAS_DIR}/manifest.sha256"
if [ -f "$_mf_real" ] && [ ! -L "$_mf_real" ]; then
  _mf_err=""
  _mf_list="${TEST_WORK}/mf_real.list"
  LC_ALL=C awk '
    BEGIN { cr = sprintf("%c", 13); tab = sprintf("%c", 9) }
    { sub(cr "$", "") }
    /^[[:space:]]*($|#)/ { next }
    {
      if (NF != 2) { bad=1; next }
      h = tolower($1); p = $2; sub(/^\*/, "", p)
      if (length(h) != 64 || h !~ /^[0-9a-f]+$/ || p == "" || p ~ /^\// || p ~ /\/\// || p ~ /\\/ || p ~ /(^|\/)\.\.?(\/|$)/ || p ~ /[[:cntrl:]]/ || seen[p]++) { bad=1; next }
      cnt++; print h tab p
    }
    END { if (bad || cnt == 0) exit 1 }
  ' "$_mf_real" > "$_mf_list" || _mf_err="malformed_manifest"
  if [ -z "$_mf_err" ]; then
    _tab_ch="$(printf '\t')"
    while IFS="$_tab_ch" read -r _mh _mp; do
      _fp="${EXTRAS_DIR}/${_mp}"
      if [ ! -f "$_fp" ] || [ -L "$_fp" ]; then
        _mf_err="missing:${_mp}"; break
      fi
      _act=""
      if command -v sha256sum >/dev/null 2>&1; then
        _act="$(sha256sum "$_fp" | awk '{print tolower($1)}')"
      elif command -v openssl >/dev/null 2>&1; then
        _act="$(openssl dgst -sha256 -r "$_fp" | awk '{print tolower($1)}')"
      elif command -v shasum >/dev/null 2>&1; then
        _act="$(shasum -a 256 "$_fp" | awk '{print tolower($1)}')"
      fi
      if [ "$_act" != "$_mh" ]; then
        _mf_err="mismatch:${_mp}"; break
      fi
    done < "$_mf_list"
  fi
  if [ -z "$_mf_err" ]; then
    while IFS= read -r -d '' _disk_p; do
      _rel_d="${_disk_p#"${EXTRAS_DIR}/"}"
      case "$_rel_d" in
        manifest.sha256|manifest.sha256.sig|official-ed25519.pub) continue ;;
      esac
      if ! B4L_D="$_rel_d" LC_ALL=C awk 'BEGIN{FS=sprintf("%c",9); t=ENVIRON["B4L_D"]} $2==t{f=1;exit} END{exit(f?0:1)}' "$_mf_list"; then
        _mf_err="unlisted:${_rel_d}"; break
      fi
    done < <(find "$EXTRAS_DIR" -type f -print0 2>/dev/null)
  fi
  if [ -z "$_mf_err" ]; then
    record_pass "EX-ST-05" "STATIC" "Repository extras/manifest.sha256 matches all files and closed allowlist"
  else
    record_fail "EX-ST-05" "STATIC" "Repository extras/manifest.sha256 integrity" "$_mf_err"
  fi
else
  record_fail "EX-ST-05" "STATIC" "Repository extras/manifest.sha256 integrity" "manifest.sha256 missing or symlink"
fi

# EX-ST-06: Real repo extras/manifest.sha256.sig Ed25519 signature verification (anti-false-safety)
_sig_w="${TEST_WORK}/sig_chk"
mkdir -p "${_sig_w}/bash4llm.d/tmp/run" "${_sig_w}/fake-home"
chmod 700 "$_sig_w" "${_sig_w}/bash4llm.d" "${_sig_w}/bash4llm.d/tmp" "${_sig_w}/bash4llm.d/tmp/run" "${_sig_w}/fake-home"
_sig_rc=0
(
  _unset_b4l_env
  export HOME="${_sig_w}/fake-home" BASH4LLM_DIR="${_sig_w}/bash4llm.d" BASH4LLM_EXTRAS_DIR="$EXTRAS_DIR"
  export BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
  # shellcheck source=/dev/null
  source "$CORE_PATH"
  _verify_manifest_signature "$_mf_real" >/dev/null 2>&1
) || _sig_rc=$?
if [ "$_sig_rc" -eq 0 ]; then
  record_pass "EX-ST-06" "STATIC" "Repository extras/manifest.sha256.sig passes Ed25519 verification"
else
  record_fail "EX-ST-06" "STATIC" "Repository extras/manifest.sha256.sig Ed25519 signature" "rc=${_sig_rc} (re-sign via tools/generate-manifest.sh --key <private-ed25519.pem>)"
fi

# =============================================================================
# B. SECURITY EXTENSION: openssl-helper.sh (B4LV2 ENCRYPT-THEN-MAC)
# =============================================================================
_oh_w="${TEST_WORK}/vault"
mkdir -p "${_oh_w}/bash4llm.d/config" "${_oh_w}/bash4llm.d/tmp/run" "${_oh_w}/fake-home"
chmod 700 "$_oh_w" "${_oh_w}/bash4llm.d" "${_oh_w}/bash4llm.d/config" "${_oh_w}/bash4llm.d/tmp" "${_oh_w}/bash4llm.d/tmp/run" "${_oh_w}/fake-home"

_oh_probe="$(
  _unset_b4l_env
  export HOME="${_oh_w}/fake-home" BASH4LLM_DIR="${_oh_w}/bash4llm.d" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
  # shellcheck source=/dev/null
  source "$CORE_PATH"
  # shellcheck source=/dev/null
  source "${EXTRAS_DIR}/security/openssl-helper.sh"
  printf '%s|%s' "${BASH4LLM_OPENSSL_ACTIVE:-0}" "${_BASH4LLM_VAULT_PBKDF2:-0}"
)" || _oh_probe="0|0"

if [ "$_oh_probe" = "1|1" ]; then
  # EX-VAULT-01: Shared _b4lv2_hmac + dat round-trip + zero _vault_set_opts
  _v1_res="$(
    _unset_b4l_env
    export HOME="${_oh_w}/fake-home" BASH4LLM_DIR="${_oh_w}/bash4llm.d" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
    # shellcheck source=/dev/null
    source "$CORE_PATH"
    # shellcheck source=/dev/null
    source "${EXTRAS_DIR}/security/openssl-helper.sh"
    declare -F _b4lv2_hmac >/dev/null || exit 1
    if declare -F _vault_set_opts >/dev/null 2>&1; then exit 1; fi
    ossl="$(_resolve_openssl_bin "any")" || exit 1
    vkey="$(LC_ALL=C "$ossl" rand -hex 32)"
    _vault_encrypt_to_file '{"groq":"gsk_test_secret"}' "${_oh_w}/bash4llm.d/config/keys.dat" "$vkey" "dat" || exit 1
    dec="$(_vault_decrypt_file "${_oh_w}/bash4llm.d/config/keys.dat" "$vkey" "dat")" || exit 1
    printf '%s' "$dec"
  )" || _v1_res="__ERR__"
  if [ "$_v1_res" = '{"groq":"gsk_test_secret"}' ]; then
    record_pass "EX-VAULT-01" "VAULT" "B4LV2 dat round-trip with shared _b4lv2_hmac succeeds"
  else
    record_fail "EX-VAULT-01" "VAULT" "B4LV2 dat round-trip" "got=${_v1_res}"
  fi

  # EX-VAULT-02: B4LV2 enc round-trip (pbkdf2-sha512) + wrong password rejection
  _v2_res="$(
    _unset_b4l_env
    export HOME="${_oh_w}/fake-home" BASH4LLM_DIR="${_oh_w}/bash4llm.d" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
    # shellcheck source=/dev/null
    source "$CORE_PATH"
    # shellcheck source=/dev/null
    source "${EXTRAS_DIR}/security/openssl-helper.sh"
    ossl="$(_resolve_openssl_bin "any")" || exit 1
    vkey="$(LC_ALL=C "$ossl" rand -hex 32)"
    _vault_encrypt_to_file "$vkey" "${_oh_w}/bash4llm.d/config/keys.enc" "CorrectHorseBattery11" "enc" || exit 1
    dec_ok="$(_vault_decrypt_file "${_oh_w}/bash4llm.d/config/keys.enc" "CorrectHorseBattery11" "enc")" || exit 1
    [ "$dec_ok" = "$vkey" ] || exit 1
    if _vault_decrypt_file "${_oh_w}/bash4llm.d/config/keys.enc" "WrongPassword11" "enc" >/dev/null 2>&1; then
      exit 1
    fi
    printf 'V2_OK'
  )" || _v2_res="__ERR__"
  if [ "$_v2_res" = "V2_OK" ]; then
    record_pass "EX-VAULT-02" "VAULT" "B4LV2 enc round-trip (220k PBKDF2-SHA512) & wrong password rejection"
  else
    record_fail "EX-VAULT-02" "VAULT" "B4LV2 enc round-trip" "got=${_v2_res}"
  fi

  # EX-VAULT-03: B4LV2 Encrypt-then-MAC tamper rejection (ciphertext & MAC flip)
  _v3_res="$(
    _unset_b4l_env
    export HOME="${_oh_w}/fake-home" BASH4LLM_DIR="${_oh_w}/bash4llm.d" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
    # shellcheck source=/dev/null
    source "$CORE_PATH"
    # shellcheck source=/dev/null
    source "${EXTRAS_DIR}/security/openssl-helper.sh"
    ossl="$(_resolve_openssl_bin "any")" || exit 1
    vkey="$(LC_ALL=C "$ossl" rand -hex 32)"
    dat="${_oh_w}/bash4llm.d/config/keys.dat"
    _vault_encrypt_to_file '{"groq":"clean"}' "$dat" "$vkey" "dat" || exit 1
    orig="$(cat -- "$dat")"
    # Tamper trailing MAC character
    last="${orig: -1}"
    repl="0"; [ "$last" = "0" ] && repl="1"
    printf '%s%s\n' "${orig%?}" "$repl" > "$dat"
    if _vault_decrypt_file "$dat" "$vkey" "dat" >/dev/null 2>&1; then
      printf 'MAC_TAMPER_ACCEPTED'; exit 1
    fi
    # Tamper header/role/payload field while preserving structure
    printf '%s\n' "${orig/B4LV2|dat|/B4LV2|dat|}" >/dev/null
    tampered_ct="${orig/|aes-256-cbc|/|aes-128-cbc|}"
    printf '%s\n' "$tampered_ct" > "$dat"
    if _vault_decrypt_file "$dat" "$vkey" "dat" >/dev/null 2>&1; then
      printf 'HDR_TAMPER_ACCEPTED'; exit 1
    fi
    printf 'V3_OK'
  )" || _v3_res="__ERR__"
  if [ "$_v3_res" = "V3_OK" ]; then
    record_pass "EX-VAULT-03" "VAULT" "B4LV2 Encrypt-then-MAC rejects tampered MAC or header fail-closed"
  else
    record_fail "EX-VAULT-03" "VAULT" "B4LV2 tamper rejection" "got=${_v3_res}"
  fi

  # EX-VAULT-04: Symlink on keys.dat causes vault_exists=0 and _vault_decrypt_file rc=17
  _v4_w="${TEST_WORK}/vault_sym"
  mkdir -p "${_v4_w}/bash4llm.d/config" "${_v4_w}/bash4llm.d/tmp/run" "${_v4_w}/fake-home"
  chmod 700 "$_v4_w" "${_v4_w}/bash4llm.d" "${_v4_w}/bash4llm.d/config" "${_v4_w}/bash4llm.d/tmp" "${_v4_w}/bash4llm.d/tmp/run" "${_v4_w}/fake-home"
  printf 'dummy\n' > "${_v4_w}/target.txt"
  chmod 600 "${_v4_w}/target.txt"
  if ln -s "${_v4_w}/target.txt" "${_v4_w}/bash4llm.d/config/keys.dat" 2>/dev/null; then
    _v4_res="$(
      _unset_b4l_env
      export HOME="${_v4_w}/fake-home" BASH4LLM_DIR="${_v4_w}/bash4llm.d" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
      # shellcheck source=/dev/null
      source "$CORE_PATH"
      # shellcheck source=/dev/null
      source "${EXTRAS_DIR}/security/openssl-helper.sh"
      vault_exists || exit 1
      rc=0; _vault_decrypt_file "${_v4_w}/bash4llm.d/config/keys.dat" "$(printf '%064d' 0)" "dat" >/dev/null 2>&1 || rc=$?
      printf '%d' "$rc"
    )" || _v4_res="__ERR__"
    if [ "$_v4_res" = "17" ]; then
      record_pass "EX-VAULT-04" "VAULT" "Symlink on keys.dat triggers vault_exists=0 and decrypt rc=17"
    else
      record_fail "EX-VAULT-04" "VAULT" "Vault symlink check" "expected rc=17, got ${_v4_res}"
    fi
  else
    record_skip "EX-VAULT-04" "VAULT" "Vault symlink check" "ln -s unavailable on filesystem"
  fi
else
  record_skip "EX-VAULT-01" "VAULT" "B4LV2 dat round-trip" "OpenSSL PBKDF2 unavailable ($_oh_probe)"
  record_skip "EX-VAULT-02" "VAULT" "B4LV2 enc round-trip" "OpenSSL PBKDF2 unavailable ($_oh_probe)"
  record_skip "EX-VAULT-03" "VAULT" "B4LV2 tamper rejection" "OpenSSL PBKDF2 unavailable ($_oh_probe)"
  record_skip "EX-VAULT-04" "VAULT" "Vault symlink check" "OpenSSL PBKDF2 unavailable ($_oh_probe)"
fi

# =============================================================================
# C. OUTPUT SANITIZER EXTENSION: extras/security/output-sanitizer.sh
# =============================================================================
_san_bin="${EXTRAS_DIR}/security/output-sanitizer.sh"

# EX-SAN-01: ECMA-48 CSI/OSC/Bidi stripping with valid UTF-8 preservation
_s1_out="$(printf '%b' 'ciao \0303\0250 \0033[31mOK\0033[0m\0033]0;evil\0007\0342\0200\0256!' | bash "$_san_bin" --no-redact && printf 'X')" || _s1_out="__ERR__"
if [ "$_s1_out" = 'ciao è OK!X' ]; then
  record_pass "EX-SAN-01" "SANITIZER" "Strips ANSI/OSC/Bidi while preserving valid UTF-8"
else
  record_fail "EX-SAN-01" "SANITIZER" "ANSI/UTF-8 filtering" "got=${_s1_out}"
fi

# EX-SAN-02: Invisible Unicode tags/ZWSP, CRLF/stray CR, U+2028, & --strict NBSP/U+FFFD
_s2_a="$(printf '%b' 'a\rb\r\nc\0342\0200\0250d\0363\0240\0201\0241\0342\0200\0213e' | bash "$_san_bin" --no-redact && printf 'X')" || _s2_a="__ERR__"
_s2_b="$(printf '%b' 'x\0302\0240y\0357\0277\0275z' | bash "$_san_bin" --no-redact --strict-output && printf 'X')" || _s2_b="__ERR__"
if [ "$_s2_a" = $'a\nb\nc\ndeX' ] && [ "$_s2_b" = 'x yzX' ]; then
  record_pass "EX-SAN-02" "SANITIZER" "Strips smuggling/invisibles, normalizes CR/U+2028, and --strict strips U+FFFD/NBSP"
else
  record_fail "EX-SAN-02" "SANITIZER" "Invisibles/CR/strict" "s2_a=${_s2_a} s2_b=${_s2_b}"
fi

# EX-SAN-03: Secret redaction (API keys, JWT, Bearer, URL userinfo, PEM block, kv)
_s3_in=$(cat <<'EOF_SEC_SAN'
groq=gsk_abcdefghijklmnopqrstuvwxyz1234
openrouter=sk-or-v1-0123456789abcdef0123456789abcdef
google=AIzaSyDummyKeyValue12345678901234567890
jwt=eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.signaturepart12345
auth=Bearer my_super_secret_bearer_token_99
url=https://alice:topsecretpass@example.com/api
api_key="my_very_secret_assignment_value"
-----BEGIN PRIVATE KEY-----
MIIBVQIBADANBgkqhkiG9w0BAQEFAASCAT8wggE7AgEAAkEA
-----END PRIVATE KEY-----
EOF_SEC_SAN
)
_s3_out="$(printf '%s\n' "$_s3_in" | bash "$_san_bin" 2>/dev/null)" || _s3_out="__ERR__"
if grep -qF '[REDACTED:GROQ_KEY]' <<< "$_s3_out" \
   && grep -qF '[REDACTED:OPENROUTER_KEY]' <<< "$_s3_out" \
   && grep -qF '[REDACTED:GOOGLE_KEY]' <<< "$_s3_out" \
   && grep -qF '[REDACTED:JWT]' <<< "$_s3_out" \
   && grep -qF '[REDACTED:BEARER_TOKEN]' <<< "$_s3_out" \
   && grep -qF '[REDACTED:URL_SECRET]' <<< "$_s3_out" \
   && grep -qF '[REDACTED:CREDENTIAL]' <<< "$_s3_out" \
   && grep -qF '[REDACTED:PRIVATE_KEY]' <<< "$_s3_out" \
   && ! grep -qE 'gsk_abcd|topsecretpass|MIIBVQIBADAN|super_secret_bearer|very_secret_assignment' <<< "$_s3_out"; then
  record_pass "EX-SAN-03" "SANITIZER" "Redacts provider keys, JWT, Bearer, URL creds, KV, and PEM blocks"
else
  record_fail "EX-SAN-03" "SANITIZER" "Secret redaction" "out=${_s3_out}"
fi

# EX-SAN-04: --fail-on-finding (rc=17 + stdout) and --check (rc=17 empty stdout; rc=0 on clean)
_s4_fof_rc=0
_s4_fof_out="$(printf '%b' '\0033[31mhi\0033[0m' | bash "$_san_bin" --no-redact --fail-on-finding 2>/dev/null)" || _s4_fof_rc=$?
_s4_chk_rc=0
_s4_chk_out="$(printf '%b' '\0033[31mhi\0033[0m' | bash "$_san_bin" --no-redact --check 2>/dev/null)" || _s4_chk_rc=$?
_s4_ok_rc=0
printf 'clean text\n' | bash "$_san_bin" --no-redact --check >/dev/null 2>&1 || _s4_ok_rc=$?
if [ "$_s4_fof_rc" -eq 17 ] && [ "$_s4_fof_out" = "hi" ] \
   && [ "$_s4_chk_rc" -eq 17 ] && [ -z "$_s4_chk_out" ] \
   && [ "$_s4_ok_rc" -eq 0 ]; then
  record_pass "EX-SAN-04" "SANITIZER" "--fail-on-finding (rc=17) and --check (rc=17/0) behave deterministically"
else
  record_fail "EX-SAN-04" "SANITIZER" "--fail-on-finding / --check" "fof=${_s4_fof_rc}:${_s4_fof_out} chk=${_s4_chk_rc}:${_s4_chk_out} ok=${_s4_ok_rc}"
fi

# EX-SAN-05: --max-bytes cap fails closed (rc=15)
_s5_rc=0
printf '0123456789abcdef\n' | bash "$_san_bin" --no-redact --max-bytes 10 >/dev/null 2>&1 || _s5_rc=$?
if [ "$_s5_rc" -eq 15 ]; then
  record_pass "EX-SAN-05" "SANITIZER" "--max-bytes cap enforces fail-closed rc=15"
else
  record_fail "EX-SAN-05" "SANITIZER" "--max-bytes cap" "expected rc=15, got ${_s5_rc}"
fi

# =============================================================================
# D. SEMANTIC SAFETY HOOK: extras/hooks/sml-gate.sh
# =============================================================================
_sml_hook="${EXTRAS_DIR}/hooks/sml-gate.sh"
_valid_sml=$'SML_VERSION: 2.0\nLISTEN_SUMMARY:\nUser asked for check.\nEND_LISTEN_SUMMARY\nCONVERSATION_OUTCOME:\nVerified.\nEND_CONVERSATION_OUTCOME\nPROPOSED_TRANSITION:\nCONTINUE\nEND_PROPOSED_TRANSITION\nEVIDENCE_TYPE:\nFACTUAL\nEND_EVIDENCE_TYPE'

_run_sml_hook() {
  local raw="$1" extra_env="${2:-}" status="${3:-SUCCESS}" exit_c="${4:-0}" http_c="${5:-200}"
  (
    _unset_b4l_env
    # shellcheck source=/dev/null
    source "$_sml_hook"
    export RAW_RESPONSE_TEXT="$raw"
    case "$extra_env" in
      UNWRAP=1) export BASH4LLM_SML_UNWRAP_FENCES=1 ;;
      DENY=SYNTHETIC) export BASH4LLM_SML_DENY_EVIDENCE=SYNTHETIC ;;
    esac
    post_execution_hook "$status" "$exit_c" "$http_c"
  ) 2>/dev/null
}

# EX-SML-01: Valid SML v2.0 -> rc=0
_sml1_rc=0
_run_sml_hook "$_valid_sml" "" >/dev/null || _sml1_rc=$?

# EX-SML-02: Outer fences rejected by default (rc=13), normalized to TRANSFORMED_PAYLOAD when UNWRAP=1 (rc=0)
_sml_fenced=$'```text\n'"${_valid_sml}"$'\n```'
_sml2_def_rc=0
_run_sml_hook "$_sml_fenced" "" >/dev/null || _sml2_def_rc=$?
_sml2_unw_rc=0
_sml2_unw_out="$(_run_sml_hook "$_sml_fenced" "UNWRAP=1")" || _sml2_unw_rc=$?

# EX-SML-03: Out-of-enum EVIDENCE_TYPE (rc=13) and denied EVIDENCE_TYPE (rc=17)
_sml_bad_ev="${_valid_sml/FACTUAL/MADE_UP}"
_sml_syn_ev="${_valid_sml/FACTUAL/SYNTHETIC}"
_sml3_bad_rc=0; _run_sml_hook "$_sml_bad_ev" "" >/dev/null || _sml3_bad_rc=$?
_sml3_den_rc=0; _run_sml_hook "$_sml_syn_ev" "DENY=SYNTHETIC" >/dev/null || _sml3_den_rc=$?

# EX-SML-04: Halt transition blocked (rc=17)
_sml_halt="${_valid_sml/CONTINUE/NO-GO: policy violation}"
_sml4_rc=0; _run_sml_hook "$_sml_halt" "" >/dev/null || _sml4_rc=$?

# EX-SML-05: Secret leak & Bidi blocked inside SML (rc=17)
_sml_secret="${_valid_sml/Verified./Leaked gsk_abcdefghijklmnopqrstuvwxyz1234}"
_sml_bidi="${_valid_sml/Verified./$(printf 'Bad\342\200\256text')}"
_sml5_sec_rc=0; _run_sml_hook "$_sml_secret" "" >/dev/null || _sml5_sec_rc=$?
_sml5_bid_rc=0; _run_sml_hook "$_sml_bidi" "" >/dev/null || _sml5_bid_rc=$?

# EX-SML-06: Anti-Poison-Fallback on upstream ERROR (rc=0, empty stdout)
_sml6_rc=0
_sml6_out="$(_run_sml_hook "" "" "ERROR" 12 0)" || _sml6_rc=$?

if [ "$_sml1_rc" -eq 0 ] \
   && [ "$_sml2_def_rc" -eq 13 ] && [ "$_sml2_unw_rc" -eq 0 ] && [[ "$_sml2_unw_out" == TRANSFORMED_PAYLOAD=* ]] \
   && [ "$_sml3_bad_rc" -eq 13 ] && [ "$_sml3_den_rc" -eq 17 ] \
   && [ "$_sml4_rc" -eq 17 ] \
   && [ "$_sml5_sec_rc" -eq 17 ] && [ "$_sml5_bid_rc" -eq 17 ] \
   && [ "$_sml6_rc" -eq 0 ] && [ -z "$_sml6_out" ]; then
  record_pass "EX-SML-01" "HOOK" "sml-gate.sh enforces SML v2.0, fence unwrap, enums, halt transitions, secrets/Bidi & anti-fallback"
else
  record_fail "EX-SML-01" "HOOK" "sml-gate.sh checks" "s1=$_sml1_rc s2d=$_sml2_def_rc s2u=$_sml2_unw_rc s3b=$_sml3_bad_rc s3d=$_sml3_den_rc s4=$_sml4_rc s5s=$_sml5_sec_rc s5b=$_sml5_bid_rc s6=$_sml6_rc"
fi

# =============================================================================
# E. SESSION ENGINE: extras/session/session-engine.sh
# =============================================================================
_se_w="${TEST_WORK}/session"
mkdir -p "${_se_w}/bash4llm.d/tmp/run" "${_se_w}/fake-home"
chmod 700 "$_se_w" "${_se_w}/bash4llm.d" "${_se_w}/bash4llm.d/tmp" "${_se_w}/bash4llm.d/tmp/run" "${_se_w}/fake-home"

# EX-SE-01 & EX-SE-02: Append, idempotency, dedup, rotation & reverse window (Option A/B)
_se_res="$(
  _unset_b4l_env
  export HOME="${_se_w}/fake-home" BASH4LLM_DIR="${_se_w}/bash4llm.d" BASH4LLM_EXTRAS_DIR="$EXTRAS_DIR"
  export BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
  export BASH4LLM_SESSION_SEGMENT_MAX_BYTES=140
  export BASH4LLM_SESSION_MIN_MESSAGES=1
  # shellcheck source=/dev/null
  source "$CORE_PATH"
  # shellcheck source=/dev/null
  source "${EXTRAS_DIR}/session/session-engine.sh"
  session_engine_enabled || exit 1

  session_engine_append "sid1" "user" "first message payload" '{"id":"m1"}' || exit 1
  # Idempotent duplicate message_id must be skipped
  session_engine_append "sid1" "user" "first message payload" '{"id":"m1"}' || exit 1
  # Duplicate content without id must be marked ignored
  session_engine_append "sid1" "user" "first message payload" '{"id":"m2"}' || exit 1
  session_engine_append "sid1" "assistant" "second reply payload" '{"id":"m3"}' || exit 1
  session_engine_append "sid1" "user" "third turn payload" '{"id":"m4"}' || exit 1

  win_a="${_se_w}/win_a.json"
  session_engine_build_window "sid1" 2 "" "$win_a" || exit 1
  jq -e '.messages | length == 2 and .[0].content == "second reply payload" and .[1].content == "third turn payload"' "$win_a" >/dev/null || exit 1

  win_b="${_se_w}/win_b.json"
  session_engine_build_window "sid1" 0 30 "$win_b" || exit 1
  jq -e '.messages | length == 1 and .[0].content == "third turn payload"' "$win_b" >/dev/null || exit 1

  snap="${_se_w}/snap.json"
  session_engine_snapshot "sid1" "$snap" || exit 1
  jq -e '.session_id == "sid1" and .stats.message_count == 4 and .stats.segments >= 2' "$snap" >/dev/null || exit 1
  printf 'SE_OK'
)" || _se_res="__ERR__"
if [ "$_se_res" = "SE_OK" ]; then
  record_pass "EX-SE-01" "SESSION" "Append, idempotency, dedup, rotation, window A/B & snapshot succeed"
else
  record_fail "EX-SE-01" "SESSION" "session-engine lifecycle" "got=${_se_res}"
fi

# EX-SE-02: Compressed segment decompression cap (gzip bomb protection -> rc=17)
if command -v gzip >/dev/null 2>&1; then
  _se_gz_w="${TEST_WORK}/session_gz"
  mkdir -p "${_se_gz_w}/bash4llm.d/history/threads" "${_se_gz_w}/bash4llm.d/tmp/run" "${_se_gz_w}/fake-home"
  chmod 700 "$_se_gz_w" "${_se_gz_w}/bash4llm.d" "${_se_gz_w}/bash4llm.d/history" "${_se_gz_w}/bash4llm.d/history/threads" "${_se_gz_w}/bash4llm.d/tmp" "${_se_gz_w}/bash4llm.d/tmp/run" "${_se_gz_w}/fake-home"
  printf '{"role":"user","content":"%0300d"}\n' 0 | gzip -c > "${_se_gz_w}/bash4llm.d/history/threads/gzbomb.001.ndjson.gz"
  chmod 600 "${_se_gz_w}/bash4llm.d/history/threads/gzbomb.001.ndjson.gz"
  _se_gz_rc=0
  (
    _unset_b4l_env
    export HOME="${_se_gz_w}/fake-home" BASH4LLM_DIR="${_se_gz_w}/bash4llm.d" BASH4LLM_EXTRAS_DIR="$EXTRAS_DIR"
    export BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1 BASH4LLM_SESSION_MAX_GZ_BYTES=100
    # shellcheck source=/dev/null
    source "$CORE_PATH"
    # shellcheck source=/dev/null
    source "${EXTRAS_DIR}/session/session-engine.sh"
    session_engine_build_window "gzbomb" 5 "" "${_se_gz_w}/out.json" >/dev/null 2>&1
  ) || _se_gz_rc=$?
  if [ "$_se_gz_rc" -eq 17 ]; then
    record_pass "EX-SE-02" "SESSION" "Oversized compressed segment triggers fail-closed gzip-bomb guard (rc=17)"
  else
    record_fail "EX-SE-02" "SESSION" "gzip-bomb guard" "expected rc=17, got ${_se_gz_rc}"
  fi
else
  record_skip "EX-SE-02" "SESSION" "gzip-bomb guard" "gzip unavailable in PATH"
fi

# EX-SE-03: Symlink guard on session file (rc=17)
_se_sym_w="${TEST_WORK}/session_sym"
mkdir -p "${_se_sym_w}/bash4llm.d/history/threads" "${_se_sym_w}/bash4llm.d/tmp/run" "${_se_sym_w}/fake-home"
chmod 700 "$_se_sym_w" "${_se_sym_w}/bash4llm.d" "${_se_sym_w}/bash4llm.d/history" "${_se_sym_w}/bash4llm.d/history/threads" "${_se_sym_w}/bash4llm.d/tmp" "${_se_sym_w}/bash4llm.d/tmp/run" "${_se_sym_w}/fake-home"
printf '{"role":"user","content":"sym"}\n' > "${_se_sym_w}/real.ndjson"
chmod 600 "${_se_sym_w}/real.ndjson"
if ln -s "${_se_sym_w}/real.ndjson" "${_se_sym_w}/bash4llm.d/history/threads/sym1.ndjson" 2>/dev/null; then
  _se_sym_rc=0
  (
    _unset_b4l_env
    export HOME="${_se_sym_w}/fake-home" BASH4LLM_DIR="${_se_sym_w}/bash4llm.d" BASH4LLM_EXTRAS_DIR="$EXTRAS_DIR"
    export BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
    # shellcheck source=/dev/null
    source "$CORE_PATH"
    # shellcheck source=/dev/null
    source "${EXTRAS_DIR}/session/session-engine.sh"
    session_engine_build_window "sym1" 5 "" "${_se_sym_w}/out.json" >/dev/null 2>&1
  ) || _se_sym_rc=$?
  if [ "$_se_sym_rc" -eq 17 ]; then
    record_pass "EX-SE-03" "SESSION" "Symlinked session NDJSON file rejected fail-closed (rc=17)"
  else
    record_fail "EX-SE-03" "SESSION" "Session symlink guard" "expected rc=17, got ${_se_sym_rc}"
  fi
else
  record_skip "EX-SE-03" "SESSION" "Session symlink guard" "ln -s unavailable on filesystem"
fi

# =============================================================================
# F. AUTH HUB & OAUTH/STS BACKEND: extras/auth/{auth-cli.sh,oauth_sts.py}
# =============================================================================
_auth_w="${TEST_WORK}/auth"
mkdir -p "${_auth_w}/bash4llm.d/tmp" "${_auth_w}/bash4llm.d/config" "${_auth_w}/fake-home"
chmod 700 "$_auth_w" "${_auth_w}/bash4llm.d" "${_auth_w}/bash4llm.d/tmp" "${_auth_w}/bash4llm.d/config" "${_auth_w}/fake-home"

# EX-AUTH-01: auth-cli.sh direct execution rejected (rc=15) & sourced status/list-backends JSON
_a1_dir_rc=0
bash "${EXTRAS_DIR}/auth/auth-cli.sh" >/dev/null 2>&1 || _a1_dir_rc=$?
_a1_json="$(
  _unset_b4l_env
  export HOME="${_auth_w}/fake-home" BASH4LLM_DIR="${_auth_w}/bash4llm.d" BASH4LLM_EXTRAS_DIR="$EXTRAS_DIR"
  export BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
  # shellcheck source=/dev/null
  source "$CORE_PATH"
  # shellcheck source=/dev/null
  source "${EXTRAS_DIR}/auth/auth-cli.sh"
  JSON_DIAGNOSTICS=1 _b4l_acli_main status | jq -e '.default_mode == "api_key" and (.backends | length == 1)' >/dev/null || exit 1
  _b4l_acli_main list-backends --json | jq -e '.[0].id == "oauth"' >/dev/null || exit 1
  printf 'AUTH_CLI_OK'
)" || _a1_json="__ERR__"
if [ "$_a1_dir_rc" -eq 15 ] && [ "$_a1_json" = "AUTH_CLI_OK" ]; then
  record_pass "EX-AUTH-01" "AUTH" "auth-cli.sh blocks direct execution (rc=15) & emits valid status/backends JSON"
else
  record_fail "EX-AUTH-01" "AUTH" "auth-cli.sh checks" "dir_rc=$_a1_dir_rc json=$_a1_json"
fi

# EX-AUTH-02: oauth_sts.py --version/--help, self-check & list-profiles (Python >= 3.10 stdlib only)
if _has_python310; then
  _a2_meta_rc=0
  "$_py_bin" -I -B "${EXTRAS_DIR}/auth/oauth_sts.py" --version >/dev/null 2>&1 \
    && "$_py_bin" -I -B "${EXTRAS_DIR}/auth/oauth_sts.py" --help >/dev/null 2>&1 || _a2_meta_rc=$?

  _a2_sc_err="${_auth_w}/selfcheck.err"
  _a2_sc_rc=0
  (
    _unset_b4l_env
    export HOME="${_auth_w}/fake-home" BASH4LLM_DIR="${_auth_w}/bash4llm.d"
    "$_py_bin" -I -B "${EXTRAS_DIR}/auth/oauth_sts.py" self-check >/dev/null 2>"$_a2_sc_err"
  ) || _a2_sc_rc=$?

  if [ "$_a2_meta_rc" -ne 0 ]; then
    record_fail "EX-AUTH-02" "AUTH" "oauth_sts.py --version/--help" "rc=${_a2_meta_rc}"
  elif [ "$_a2_sc_rc" -eq 15 ] && grep -q 'DIR_FD_UNSUPPORTED' "$_a2_sc_err" 2>/dev/null; then
    record_skip "EX-AUTH-02" "AUTH" "oauth_sts.py runtime checks" "platform Python lacks dir_fd/O_NOFOLLOW/O_DIRECTORY support (fail-closed rc=15)"
  else
    _a2_lp_rc=0
    (
      _unset_b4l_env
      export HOME="${_auth_w}/fake-home" BASH4LLM_DIR="${_auth_w}/bash4llm.d"
      "$_py_bin" -I -B "${EXTRAS_DIR}/auth/oauth_sts.py" list-profiles >/dev/null 2>&1
    ) || _a2_lp_rc=$?
    if [ "$_a2_sc_rc" -eq 0 ] && [ "$_a2_lp_rc" -eq 0 ]; then
      record_pass "EX-AUTH-02" "AUTH" "oauth_sts.py self-check & list-profiles pass under python3 -I -B"
    else
      record_fail "EX-AUTH-02" "AUTH" "oauth_sts.py runtime checks" "self_check=$_a2_sc_rc list_profiles=$_a2_lp_rc err=$(head -n1 "$_a2_sc_err" 2>/dev/null || true)"
    fi
  fi
else
  record_skip "EX-AUTH-02" "AUTH" "oauth_sts.py runtime checks" "python3 >= 3.10 unavailable"
fi

# =============================================================================
# G. TUI & GUI-PY RUNTIME CHECKS
# =============================================================================
# EX-TUI-01: tui-repl.sh sourced library (sanitize_llm_output, tac_fallback, load_lang_secure)
_tui_w="${TEST_WORK}/tui"
mkdir -p "${_tui_w}/bash4llm.d/history" "${_tui_w}/bash4llm.d/tmp/run" "${_tui_w}/fake-home"
chmod 700 "$_tui_w" "${_tui_w}/bash4llm.d" "${_tui_w}/bash4llm.d/history" "${_tui_w}/bash4llm.d/tmp" "${_tui_w}/bash4llm.d/tmp/run" "${_tui_w}/fake-home"
_tui_res="$(
  _unset_b4l_env
  export HOME="${_tui_w}/fake-home" BASH4LLM_DIR="${_tui_w}/bash4llm.d" BASH4LLM_EXTRAS_DIR="$EXTRAS_DIR"
  export BASH4LLM_CORE_SCRIPT="$CORE_PATH" BASH4LLM_VAULT_ENABLED=0 B4L_TUI_SOURCE_ONLY=1
  # shellcheck source=/dev/null
  source "${EXTRAS_DIR}/chat/tui-repl.sh"
  san="$(printf '%b' '\0033[31mOK\0033[0m\0342\0200\0256\0303\0250!' | sanitize_llm_output)" || exit 1
  [ "$san" = 'OKè!' ] || exit 1
  rev="$(printf 'a\nb\nc\n' | tac_fallback | tr -d '\012')" || exit 1
  [ "$rev" = "cba" ] || exit 1
  load_lang_secure "en" >/dev/null 2>&1 || exit 1
  [ -n "${T_MSG[banner_title]:-}" ] || exit 1
  printf 'TUI_OK'
)" || _tui_res="__ERR__"
if [ "$_tui_res" = "TUI_OK" ]; then
  record_pass "EX-TUI-01" "TUI" "tui-repl.sh delegates to Core sanitizer, reverses lines & loads i18n securely"
else
  record_fail "EX-TUI-01" "TUI" "tui-repl.sh checks" "got=${_tui_res}"
fi

# EX-GUI-01: Runtime import & security validation of extras/gui-py/ when deps exist
if _has_python310 && "$_py_bin" -B -c 'import fastapi, pydantic, uvicorn' >/dev/null 2>&1; then
  if PYTHONPATH="${EXTRAS_DIR}/gui-py" "$_py_bin" -B -c '
import ipc, security
assert ipc.MAX_REQUEST_BODY_BYTES == security.MAX_REQUEST_BODY_BYTES
assert security.validate_text_bytes(b"hello utf-8 \xc3\xa8")
assert not security.validate_text_bytes(b"bad\x00nul")
assert not security.validate_text_bytes(b"bad\xe2\x80\xaebidi")
' >/dev/null 2>&1; then
    record_pass "EX-GUI-01" "GUI" "gui-py security.py & ipc.py runtime import and byte validation pass"
  else
    record_fail "EX-GUI-01" "GUI" "gui-py runtime validation" "import or validation assertion failed"
  fi
else
  record_skip "EX-GUI-01" "GUI" "gui-py runtime validation" "optional fastapi/pydantic/uvicorn not installed in active Python"
fi

# EX-SAN-06: --max-bytes SIGPIPE preservation (rc=15), 64-bit overflow cap (rc=15) & Basic/token@host/api-key redaction
_s6_sig_rc=0
awk 'BEGIN{for(i=0;i<3000;i++) print "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}' \
  | bash "$_san_bin" --max-bytes 100 >/dev/null 2>&1 || _s6_sig_rc=$?
_s6_ovf_rc=0
printf '0123456789ABCDEF\n' | bash "$_san_bin" --max-bytes 9223372036854775808 >/dev/null 2>&1 || _s6_ovf_rc=$?
_s6_red="$(
  printf 'api-key: abcdefghijkl123\nAuthorization: Basic dXNlcjpwYXNzMTIzNA==\nhttps://mysecret12345@example.com\n' \
    | bash "$_san_bin" 2>/dev/null
)" || _s6_red="__ERR__"
if [ "$_s6_sig_rc" -eq 15 ] && [ "$_s6_ovf_rc" -eq 15 ] \
   && grep -qF '[REDACTED:CREDENTIAL]' <<< "$_s6_red" \
   && grep -qF '[REDACTED:BASIC_AUTH]' <<< "$_s6_red" \
   && grep -qF '[REDACTED:URL_SECRET]' <<< "$_s6_red" \
   && ! grep -qE 'abcdefghijkl123|dXNlcjpwYXNzMTIzNA==|mysecret12345' <<< "$_s6_red"; then
  record_pass "EX-SAN-06" "SANITIZER" "--max-bytes SIGPIPE/overflow (rc=15) and Basic/api-key/token@host redaction hold"
else
  record_fail "EX-SAN-06" "SANITIZER" "Hardened sanitizer bounds/redaction" "sig=$_s6_sig_rc ovf=$_s6_ovf_rc red=$_s6_red"
fi

# EX-SML-02: subject_token redaction, NORMALIZE_CRLF=0 behavior & BLOCK_TRANSITIONS regex validation
_sml_st_txt="${_valid_sml/Verified./subject_token=abcdefghijkl123}"
_sml_crlf_txt="${_valid_sml//$'\n'/$'\r\n'}"
_sml2a_rc=0
( _unset_b4l_env; source "$_sml_hook"; export RAW_RESPONSE_TEXT="$_sml_st_txt"; post_execution_hook SUCCESS 0 200 ) >/dev/null 2>&1 || _sml2a_rc=$?
_sml2b_rc=0
_sml2b_out="$( _unset_b4l_env; source "$_sml_hook"; export BASH4LLM_SML_NORMALIZE_CRLF=0 RAW_RESPONSE_TEXT="${_valid_sml}"$'\n'; post_execution_hook SUCCESS 0 200 2>/dev/null )" || _sml2b_rc=$?
_sml2c_rc=0
( _unset_b4l_env; source "$_sml_hook"; export BASH4LLM_SML_NORMALIZE_CRLF=0 RAW_RESPONSE_TEXT="$_sml_crlf_txt"; post_execution_hook SUCCESS 0 200 ) >/dev/null 2>&1 || _sml2c_rc=$?
_sml2d_rc=0
( _unset_b4l_env; source "$_sml_hook"; export BASH4LLM_SML_BLOCK_TRANSITIONS='[unclosed' RAW_RESPONSE_TEXT="$_valid_sml"; post_execution_hook SUCCESS 0 200 ) >/dev/null 2>&1 || _sml2d_rc=$?
_sml2e_rc=0
( _unset_b4l_env; source "$_sml_hook"; export BASH4LLM_SML_BLOCK_TRANSITIONS='FORBIDDEN_OP' RAW_RESPONSE_TEXT="${_valid_sml/CONTINUE/FORBIDDEN_OP}"; post_execution_hook SUCCESS 0 200 ) >/dev/null 2>&1 || _sml2e_rc=$?
if [ "$_sml2a_rc" -eq 17 ] && [ "$_sml2b_rc" -eq 0 ] && [ -z "$_sml2b_out" ] \
   && [ "$_sml2c_rc" -eq 13 ] && [ "$_sml2d_rc" -eq 17 ] && [ "$_sml2e_rc" -eq 17 ]; then
  record_pass "EX-SML-02" "HOOK" "sml-gate enforces subject_token, NORMALIZE_CRLF=0 & BLOCK_TRANSITIONS validation"
else
  record_fail "EX-SML-02" "HOOK" "sml-gate hardening checks" "a=$_sml2a_rc b=$_sml2b_rc:${_sml2b_out} c=$_sml2c_rc d=$_sml2d_rc e=$_sml2e_rc"
fi

# EX-SE-04: Post-rotation metadata preservation & bounded integer overflow rejection (rc=15)
_se4_w="${TEST_WORK}/session_rot_meta"
mkdir -p "${_se4_w}/bash4llm.d/tmp/run" "${_se4_w}/fake-home"
chmod 700 "$_se4_w" "${_se4_w}/bash4llm.d" "${_se4_w}/bash4llm.d/tmp" "${_se4_w}/bash4llm.d/tmp/run" "${_se4_w}/fake-home"
_se4_res="$(
  _unset_b4l_env
  export HOME="${_se4_w}/fake-home" BASH4LLM_DIR="${_se4_w}/bash4llm.d" BASH4LLM_EXTRAS_DIR="$EXTRAS_DIR"
  export BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
  export BASH4LLM_SESSION_SEGMENT_MAX_BYTES=10 BASH4LLM_SESSION_DEDUP_ENABLED=0
  # shellcheck source=/dev/null
  source "$CORE_PATH"
  # shellcheck source=/dev/null
  source "${EXTRAS_DIR}/session/session-engine.sh"
  session_engine_append "rot1" "user" "hello world long msg" "{}" >/dev/null 2>&1 || exit 1
  jq -e '.msg_count == 1 and (.last_ts | length > 0)' "${_se4_w}/bash4llm.d/config/ui_state/threads/rot1.json" >/dev/null 2>&1 || exit 1
  ovf_rc=0
  session_engine_build_window "rot1" 0 "9223372036854775808" "${_se4_w}/win.json" >/dev/null 2>&1 || ovf_rc=$?
  [ "$ovf_rc" -eq 15 ] || exit 1
  printf 'SE4_OK'
)" || _se4_res="__ERR__"
if [ "$_se4_res" = "SE4_OK" ]; then
  record_pass "EX-SE-04" "SESSION" "session-engine preserves post-rotation metadata & rejects integer overflow (rc=15)"
else
  record_fail "EX-SE-04" "SESSION" "session-engine rotation/overflow" "got=${_se4_res}"
fi

# EX-GM-01: tools/generate-manifest.sh refuses key inside EXTRAS_DIR & preserves clean state on missing key
_gm_tool="${ROOT_DIR}/tools/generate-manifest.sh"
if [ -f "$_gm_tool" ]; then
  _gm_w="${TEST_WORK}/gen_manifest"
  mkdir -p "${_gm_w}/ext"
  chmod 700 "$_gm_w" "${_gm_w}/ext"
  printf 'x\n' > "${_gm_w}/ext/a.sh"
  chmod 600 "${_gm_w}/ext/a.sh"
  _gm_in_rc=0
  bash "$_gm_tool" --extras-dir "${_gm_w}/ext" --key "${_gm_w}/ext/priv.pem" >/dev/null 2>&1 || _gm_in_rc=$?
  _gm_miss_rc=0
  bash "$_gm_tool" --extras-dir "${_gm_w}/ext" --key "${_gm_w}/missing.pem" >/dev/null 2>&1 || _gm_miss_rc=$?
  _gm_nocl=0
  [ ! -e "${_gm_w}/ext/manifest.sha256" ] && _gm_nocl=1

  _gm_ossl_ok=0
  _gm_cand=""
  for _gm_cand in "$(type -P openssl 2>/dev/null || true)" "$(type -P eopenssl 2>/dev/null || true)" /usr/local/bin/eopenssl /usr/local/bin/eopenssl35 /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl /usr/local/bin/openssl; do
    [ -n "$_gm_cand" ] && [ -x "$_gm_cand" ] && [ ! -d "$_gm_cand" ] || continue
    if LC_ALL=C "$_gm_cand" genpkey -algorithm Ed25519 -out "${_gm_w}/probe.pem" >/dev/null 2>&1 \
       && grep -q -- '-rawin' < <(LC_ALL=C "$_gm_cand" pkeyutl -help 2>&1); then
      _gm_ossl_ok=1
      rm -f -- "${_gm_w}/probe.pem" 2>/dev/null || true
      break
    fi
    rm -f -- "${_gm_w}/probe.pem" 2>/dev/null || true
  done

  if [ "$_gm_in_rc" -eq 1 ] && [ "$_gm_miss_rc" -eq 1 ] && [ "$_gm_nocl" -eq 1 ]; then
    if [ "$_gm_ossl_ok" -eq 1 ]; then
      _gm_sign_rc=0
      bash "$_gm_tool" --extras-dir "${_gm_w}/ext" --key "${_gm_w}/priv.pem" --generate-key >/dev/null 2>&1 || _gm_sign_rc=$?
      if [ "$_gm_sign_rc" -eq 0 ] && [ -s "${_gm_w}/ext/manifest.sha256" ] && [ -s "${_gm_w}/ext/manifest.sha256.sig" ] && [ -s "${_gm_w}/ext/official-ed25519.pub" ]; then
        record_pass "EX-GM-01" "MANIFEST" "generate-manifest.sh enforces key isolation, non-clobber & Ed25519 self-test"
      else
        record_fail "EX-GM-01" "MANIFEST" "generate-manifest.sh signing" "sign_rc=$_gm_sign_rc"
      fi
    else
      record_pass "EX-GM-01a" "MANIFEST" "generate-manifest.sh enforces key isolation & non-clobber on missing key"
      record_skip "EX-GM-01b" "MANIFEST" "generate-manifest.sh Ed25519 signing" "Ed25519-capable OpenSSL (-rawin) unavailable"
    fi
  else
    record_fail "EX-GM-01" "MANIFEST" "generate-manifest.sh guards" "in_rc=$_gm_in_rc miss_rc=$_gm_miss_rc nocl=$_gm_nocl"
  fi
else
  record_skip "EX-GM-01" "MANIFEST" "generate-manifest.sh checks" "tools/generate-manifest.sh not found"
fi

# EX-TUI-02: tui-repl.sh blocks dangling HISTFILE symlink & loads verified Session Engine
_tui2_w="${TEST_WORK}/tui2"
mkdir -p "${_tui2_w}/bash4llm.d/history" "${_tui2_w}/bash4llm.d/tmp/run" "${_tui2_w}/fake-home"
chmod 700 "$_tui2_w" "${_tui2_w}/bash4llm.d" "${_tui2_w}/bash4llm.d/history" "${_tui2_w}/bash4llm.d/tmp" "${_tui2_w}/bash4llm.d/tmp/run" "${_tui2_w}/fake-home"
_tui2_sym_rc=0
if ln -s "${_tui2_w}/SYMLINK_TARGET" "${_tui2_w}/bash4llm.d/history/tui_history" 2>/dev/null; then
  (
    _unset_b4l_env
    export HOME="${_tui2_w}/fake-home" BASH4LLM_DIR="${_tui2_w}/bash4llm.d" BASH4LLM_EXTRAS_DIR="$EXTRAS_DIR"
    export BASH4LLM_CORE_SCRIPT="$CORE_PATH" BASH4LLM_VAULT_ENABLED=0 B4L_TUI_SOURCE_ONLY=1 BASH4LLM_SESSION_ENGINE=off
    # shellcheck source=/dev/null
    source "${EXTRAS_DIR}/chat/tui-repl.sh"
  ) >/dev/null 2>&1 || _tui2_sym_rc=$?
  rm -f -- "${_tui2_w}/bash4llm.d/history/tui_history" 2>/dev/null || true
else
  _tui2_sym_rc=17
fi

_tui2_se_ok="skip"
if [ -f "${ROOT_DIR}/tools/generate-manifest.sh" ]; then
  _tui2_ossl=""
  for _gm_cand in "$(type -P openssl 2>/dev/null || true)" "$(type -P eopenssl 2>/dev/null || true)" /usr/local/bin/eopenssl /usr/local/bin/eopenssl35 /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl /usr/local/bin/openssl; do
    [ -n "$_gm_cand" ] && [ -x "$_gm_cand" ] && [ ! -d "$_gm_cand" ] || continue
    if LC_ALL=C "$_gm_cand" genpkey -algorithm Ed25519 -out "${_tui2_w}/probe.pem" >/dev/null 2>&1 \
       && grep -q -- '-rawin' < <(LC_ALL=C "$_gm_cand" pkeyutl -help 2>&1); then
      _tui2_ossl="$_gm_cand"
      rm -f -- "${_tui2_w}/probe.pem" 2>/dev/null || true
      break
    fi
    rm -f -- "${_tui2_w}/probe.pem" 2>/dev/null || true
  done
  if [ -n "$_tui2_ossl" ]; then
    mkdir -p "${_tui2_w}/ext"
    chmod 700 "${_tui2_w}/ext"
    cp -R -P "${EXTRAS_DIR}/." "${_tui2_w}/ext/"
    chmod -R go-rwx -- "${_tui2_w}/ext"
    if bash "${ROOT_DIR}/tools/generate-manifest.sh" --extras-dir "${_tui2_w}/ext" --key "${_tui2_w}/priv.pem" --generate-key >/dev/null 2>&1; then
      _tui2_se_out="$(
        _unset_b4l_env
        export HOME="${_tui2_w}/fake-home" BASH4LLM_DIR="${_tui2_w}/bash4llm.d" BASH4LLM_EXTRAS_DIR="${_tui2_w}/ext"
        export BASH4LLM_CORE_SCRIPT="$CORE_PATH" BASH4LLM_VAULT_ENABLED=0 B4L_TUI_SOURCE_ONLY=1 BASH4LLM_SESSION_ENGINE=on
        # shellcheck source=/dev/null
        source "${_tui2_w}/ext/chat/tui-repl.sh"
        type session_engine_build_window >/dev/null 2>&1 && printf 'TUI_SE_OK'
      )" || _tui2_se_out="ERR"
      if [ "$_tui2_se_out" = "TUI_SE_OK" ]; then
        _tui2_se_ok="ok"
      else
        _tui2_se_ok="fail:${_tui2_se_out}"
      fi
    else
      _tui2_se_ok="fail:manifest"
    fi
  fi
fi

if [ "$_tui2_sym_rc" -eq 17 ] && [ ! -e "${_tui2_w}/SYMLINK_TARGET" ]; then
  if [ "$_tui2_se_ok" = "ok" ]; then
    record_pass "EX-TUI-02" "TUI" "tui-repl.sh blocks dangling HISTFILE symlink (rc=17) & loads verified Session Engine"
  elif [ "$_tui2_se_ok" = "skip" ]; then
    record_pass "EX-TUI-02a" "TUI" "tui-repl.sh blocks dangling HISTFILE symlink without target creation (rc=17)"
    record_skip "EX-TUI-02b" "TUI" "tui-repl.sh Session Engine verification" "Ed25519-capable OpenSSL (-rawin) unavailable"
  else
    record_fail "EX-TUI-02" "TUI" "tui-repl.sh Session Engine verification" "state=$_tui2_se_ok"
  fi
else
  record_fail "EX-TUI-02" "TUI" "tui-repl.sh dangling HISTFILE symlink" "sym_rc=$_tui2_sym_rc target_exists=$([ -e "${_tui2_w}/SYMLINK_TARGET" ] && echo 1 || echo 0)"
fi

# EX-GUI-02: Syntax check of gui-py/static/app.js via node --check (if node available)
_node_bin="$(type -P node 2>/dev/null || true)"
if [ -n "$_node_bin" ] && [ -f "${EXTRAS_DIR}/gui-py/static/app.js" ]; then
  if "$_node_bin" --check "${EXTRAS_DIR}/gui-py/static/app.js" >/dev/null 2>&1; then
    record_pass "EX-GUI-02" "GUI" "gui-py/static/app.js passes node --check syntax validation"
  else
    record_fail "EX-GUI-02" "GUI" "gui-py/static/app.js syntax validation" "node --check failed"
  fi
else
  record_skip "EX-GUI-02" "GUI" "gui-py/static/app.js syntax validation" "node unavailable in PATH"
fi

# =============================================================================
# Summary
# =============================================================================
printf '\nTest summary (extras_tests.sh):\n'
printf '  Passed : %d\n' "$PASS_COUNT"
printf '  Failed : %d\n' "$FAIL_COUNT"
printf '  Skipped: %d (SKIP does not equal PASS)\n' "$SKIP_COUNT"
printf '  Note   : optional modules with missing soft dependencies report SKIP cleanly.\n'

if [ "$FAIL_COUNT" -gt 0 ]; then
  exit 1
fi
exit 0
