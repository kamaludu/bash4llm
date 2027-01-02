#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# =============================================================================
# Bash4LLM+ — Bash-first wrapper for the LLM
# File: tests/regression_tests.sh
# Tests: offline, isolated regression suite aligned with Core v2.9.0.0
# Copyright (C) 2026 Cristian Evangelisti
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# =============================================================================
# Exit codes: 0 = zero FAIL (SKIP riportati a parte, mai come PASS),
#             1 = almeno un FAIL, 2 = precondizione fatale mancante.
# =============================================================================
if [ -z "${BASH_VERSION:-}" ] || [ "${BASH_VERSINFO[0]:-0}" -lt 4 ] \
   || { [ "${BASH_VERSINFO[0]:-0}" -eq 4 ] && [ "${BASH_VERSINFO[1]:-0}" -lt 2 ]; }; then
  printf 'FAIL: Bash 4.2+ required for tests/regression_tests.sh (detected: %s).\n' "${BASH_VERSION:-non-bash}" >&2
  exit 2
fi

set -euo pipefail

_uname_s="$(uname -s 2>/dev/null || echo "")"
case "$_uname_s" in
  *MSYS*|*MINGW*)
    printf 'FAIL: ambiente MSYS2/MinGW/Git Bash (%s) non supportato dal Core Bash4LLM+. Usare WSL 2 o Cygwin.\n' "$_uname_s" >&2
    exit 2
    ;;
esac

_td_decl="$(declare -p TMPDIR 2>/dev/null || true)"
if [[ "$_td_decl" =~ ^declare[[:space:]]+-[^[:space:]]*r ]]; then
  printf 'FAIL: TMPDIR è readonly nella shell chiamante (non supportato dal Core, rc=15).\n' >&2
  exit 2
fi

if ! command -v jq >/dev/null 2>&1 || ! LC_ALL=C jq -n -e --rawfile _k /dev/null '$_k == ""' >/dev/null 2>&1; then
  printf 'FAIL: jq >= 1.6 con supporto --rawfile richiesto.\n' >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" >/dev/null 2>&1 && pwd -P)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." >/dev/null 2>&1 && pwd -P)"
PROVIDERS_DIR="${ROOT_DIR}/extras/providers"
JSON_FILE="${ROOT_DIR}/tests/good.json"

CORE_PATH=""
declare -a B4L_CMD=()
if [ -f "${ROOT_DIR}/bin/bash4llm" ]; then
  CORE_PATH="${ROOT_DIR}/bin/bash4llm"
elif [ -f "${ROOT_DIR}/bash4llm" ]; then
  CORE_PATH="${ROOT_DIR}/bash4llm"
elif CORE_PATH="$(command -v bash4llm 2>/dev/null || true)" && [ -n "$CORE_PATH" ]; then
  :
else
  printf 'FAIL: bash4llm non trovato in bin/bash4llm, ./bash4llm o PATH.\n' >&2
  exit 2
fi
B4L_CMD=("$CORE_PATH")

# ---------- Workspace isolato ----------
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
  printf 'FAIL: nessuna directory base canonica valida disponibile per il workspace offline.\n' >&2
  exit 2
fi

TEST_WORK="$( ( umask 077; mktemp -d "${WORK_BASE}/.b4l-reg.XXXXXX" ) )"
chmod 700 "$TEST_WORK"

trap 'if [ -n "${TEST_WORK:-}" ] && [ ! -L "$TEST_WORK" ] && [ -d "$TEST_WORK" ]; then chmod -R u+rwX -- "$TEST_WORK" 2>/dev/null || true; rm -rf -- "$TEST_WORK" 2>/dev/null || true; fi' EXIT
trap 'if [ -n "${TEST_WORK:-}" ] && [ ! -L "$TEST_WORK" ] && [ -d "$TEST_WORK" ]; then chmod -R u+rwX -- "$TEST_WORK" 2>/dev/null || true; rm -rf -- "$TEST_WORK" 2>/dev/null || true; fi; exit 130' INT
trap 'if [ -n "${TEST_WORK:-}" ] && [ ! -L "$TEST_WORK" ] && [ -d "$TEST_WORK" ]; then chmod -R u+rwX -- "$TEST_WORK" 2>/dev/null || true; rm -rf -- "$TEST_WORK" 2>/dev/null || true; fi; exit 143' TERM

# Stub curl fail-closed (difesa in profondità oltre BASH4LLM_SKIP_NETWORK=1)
STUB_BIN_DIR="${TEST_WORK}/stub-bin"
CURL_SENTINEL="${TEST_WORK}/curl-invoked.sentinel"
CURL_STUB_ACTIVE=0
mkdir -p "$STUB_BIN_DIR"
chmod 700 "$STUB_BIN_DIR"
_probe_sh="${STUB_BIN_DIR}/probe-exec"
printf '#!/usr/bin/env bash\nexit 0\n' > "$_probe_sh"
chmod 700 "$_probe_sh"
if "$_probe_sh" >/dev/null 2>&1; then
  _sent_sq="${CURL_SENTINEL//\'/\'\\\'\'}"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> '\''%s'\''\nexit 99\n' "$_sent_sq" > "${STUB_BIN_DIR}/curl"
  chmod 700 "${STUB_BIN_DIR}/curl"
  CURL_STUB_ACTIVE=1
fi
rm -f -- "$_probe_sh"

# ---------- Contatori & helper reporting ----------
PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0

record_pass() { printf '[PASS] %s [%s] %s\n' "$1" "$2" "$3"; PASS_COUNT=$((PASS_COUNT + 1)); }
record_fail() { printf '[FAIL] %s [%s] %s — %s\n' "$1" "$2" "$3" "$4"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
record_skip() { printf '[SKIP] %s [%s] %s — %s\n' "$1" "$2" "$3" "$4"; SKIP_COUNT=$((SKIP_COUNT + 1)); }

# ---------- Helper portabili ----------
_get_mode() {
  local p="${1:-}" cand="" bin="" raw=""
  for cand in stat gnustat gstat; do
    bin="$(type -P "$cand" 2>/dev/null || true)"
    [ -n "$bin" ] || continue
    if raw="$(LC_ALL=C "$bin" -c '%a' -- "$p" 2>/dev/null)" && [[ "$raw" =~ ^[0-7]{1,4}$ ]]; then
      printf '%04o' "$((8#$raw & 8#7777))"
      return 0
    fi
    if raw="$(LC_ALL=C "$bin" -f '%p' -- "$p" 2>/dev/null)" && [[ "$raw" =~ ^[0-7]{1,7}$ ]]; then
      printf '%04o' "$((8#$raw & 8#7777))"
      return 0
    fi
  done
  return 1
}

_get_nlink() {
  local p="${1:-}" cand="" bin="" raw=""
  for cand in stat gnustat gstat; do
    bin="$(type -P "$cand" 2>/dev/null || true)"
    [ -n "$bin" ] || continue
    if raw="$(LC_ALL=C "$bin" -c '%h' -- "$p" 2>/dev/null)" && [[ "$raw" =~ ^[0-9]+$ ]]; then
      printf '%s' "$raw"
      return 0
    fi
    if raw="$(LC_ALL=C "$bin" -f '%l' -- "$p" 2>/dev/null)" && [[ "$raw" =~ ^[0-9]+$ ]]; then
      printf '%s' "$raw"
      return 0
    fi
  done
  return 1
}

_sha256_str() {
  local s="${1:-}" d=""
  if command -v sha256sum >/dev/null 2>&1; then
    d="$(printf '%s' "$s" | sha256sum | awk '{print $1}')"
  elif command -v openssl >/dev/null 2>&1; then
    d="$(printf '%s' "$s" | openssl dgst -sha256 -r | awk '{print $1}')"
  elif command -v shasum >/dev/null 2>&1; then
    d="$(printf '%s' "$s" | shasum -a 256 | awk '{print $1}')"
  else
    return 1
  fi
  d="$(printf '%s' "$d" | tr 'A-F' 'a-f')"
  [[ "$d" =~ ^[0-9a-f]{64}$ ]] || return 1
  printf '%s' "$d"
}

_b64_decode_file() {
  local src="$1" dst="$2"
  base64 -d < "$src" > "$dst" 2>/dev/null && return 0
  base64 -D < "$src" > "$dst" 2>/dev/null && return 0
  if command -v openssl >/dev/null 2>&1; then
    ( LC_ALL=C fold -w 64 < "$src" && printf '\n' ) | openssl enc -base64 -d > "$dst" 2>/dev/null && return 0
  fi
  return 1
}

function_exists_in_file() {
  local file="$1" func="$2"
  awk -v f="$func" '
    BEGIN { found = 0 }
    /^[[:space:]]*#/ { next }
    $0 ~ ("^[[:space:]]*function[[:space:]]+" f "([[:space:]]*\\(\\))?[[:space:]]*(\\{|$)") { found = 1; exit 0 }
    $0 ~ ("^[[:space:]]*" f "[[:space:]]*\\([[:space:]]*\\)[[:space:]]*(\\{|$)") { found = 1; exit 0 }
    END { exit(found ? 0 : 1) }
  ' "$file"
}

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
        BASH4LLM_ROTATE_HISTORY BASH4LLM_LOG BASH4LLM_SOURCE_ONLY \
        BASH4LLM_DECRYPTED_VAULT_JSON BASH4LLM_VAULT_PASS BASH4LLM_DEBUG \
        BASH4LLM_STAT_BIN BASH4LLM_STAT_DIALECT BASH4LLM_HEAD_C_BIN BASH4LLM_ENV_BIN \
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

LAST_RC=0
LAST_OUT=""
LAST_ERR=""
RUN_B4L_STDIN="/dev/null"
declare -a RUN_B4L_ENV=()

run_b4l() {
  local case_dir="$1"; shift
  local b4l_dir="${case_dir}/bash4llm.d"
  local fake_home="${case_dir}/fake-home"
  local outf="${case_dir}/stdout.log"
  local errf="${case_dir}/stderr.log"
  local inf="${RUN_B4L_STDIN:-/dev/null}"
  local _rc=0
  mkdir -p "$b4l_dir" "$fake_home"
  chmod 700 "$case_dir" "$b4l_dir" "$fake_home"
  (
    _unset_b4l_env
    export HOME="$fake_home"
    export BASH4LLM_DIR="$b4l_dir"
    export BASH4LLM_VAULT_ENABLED=0
    export BASH4LLM_SESSION_ENGINE=off
    export BASH4LLM_SKIP_NETWORK=1
    export JSON_DIAGNOSTICS=0
    export NO_COLOR=1
    if [ "$CURL_STUB_ACTIVE" -eq 1 ]; then
      export PATH="${STUB_BIN_DIR}:${PATH}"
    fi
    local _kv
    for _kv in ${RUN_B4L_ENV[@]+"${RUN_B4L_ENV[@]}"}; do
      export "${_kv?}"
    done
    exec "${B4L_CMD[@]}" "$@" < "$inf" > "$outf" 2> "$errf"
  ) || _rc=$?
  LAST_RC="$_rc"
  LAST_OUT="$outf"
  LAST_ERR="$errf"
  RUN_B4L_STDIN="/dev/null"
  RUN_B4L_ENV=()
  return 0
}

seed_models_file() {
  local case_dir="$1"; shift
  local mdir="${case_dir}/bash4llm.d/models"
  mkdir -p "$mdir"
  chmod 700 "${case_dir}/bash4llm.d" "$mdir"
  printf '%s\n' "$@" > "${mdir}/groq.txt"
  chmod 600 "${mdir}/groq.txt"
}

_is_sec_deescalated() {
  local case_dir="$1" target="$2"
  local b4l_dir="${case_dir}/bash4llm.d"
  (
    _unset_b4l_env
    mkdir -p "$b4l_dir/tmp/run" "$case_dir/fake-home"
    chmod 700 "$b4l_dir" "$b4l_dir/tmp" "$b4l_dir/tmp/run" "$case_dir/fake-home"
    export HOME="$case_dir/fake-home"
    export BASH4LLM_DIR="$b4l_dir"
    export BASH4LLM_TMPDIR="$b4l_dir/tmp"
    export RUN_TMPDIR="$b4l_dir/tmp/run"
    export BASH4LLM_VAULT_ENABLED=0
    export BASH4LLM_SOURCE_ONLY=1
    # shellcheck source=/dev/null
    source "$CORE_PATH" >/dev/null 2>&1 || exit 2
    _should_ignore_sec_for_path "$target"
  ) >/dev/null 2>&1
}

expect_cli_rc() {
  local id="$1" cat="$2" title="$3" exp_rc="$4" case_dir="$5"; shift 5
  run_b4l "$case_dir" "$@"
  if [ "$LAST_RC" -eq "$exp_rc" ]; then
    record_pass "$id" "$cat" "$title (rc=$exp_rc)"
  else
    record_fail "$id" "$cat" "$title" "atteso rc=$exp_rc, ottenuto rc=$LAST_RC; err=$(head -n1 "$LAST_ERR" 2>/dev/null || true)"
  fi
}

# =============================================================================
# A. CONTROLLI STATICI (non sostituiscono test comportamentali/runtime)
# =============================================================================
# ST-01: Core regolare, non symlink, eseguibile, bash -n OK (abort rc=2 se fallisce)
if [ -L "$CORE_PATH" ]; then
  record_fail "ST-01" "STATIC" "Core regolare/eseguibile/sintassi" "CORE_PATH è un symlink: $CORE_PATH"
  exit 2
elif [ ! -x "$CORE_PATH" ]; then
  record_fail "ST-01" "STATIC" "Core regolare/eseguibile/sintassi" "CORE_PATH non eseguibile: $CORE_PATH"
  exit 2
elif ! bash -n "$CORE_PATH" >/dev/null 2>&1; then
  record_fail "ST-01" "STATIC" "Core regolare/eseguibile/sintassi" "bash -n fallito su $CORE_PATH"
  exit 2
else
  record_pass "ST-01" "STATIC" "Core regolare, eseguibile e sintatticamente valido ($CORE_PATH)"
fi

# ST-02: Assenza di invocazioni attive 'eval' (esclude commenti e identificatori composti tipo Zero-Eval/_no_eval)
_eval_hits="$(awk '
  /^[[:space:]]*#/ { next }
  $0 ~ /(^|[[:space:];|&(){}])eval([[:space:];|&)}]|$)/ { print NR ":" $0 }
' "$CORE_PATH" || true)"
if [ -z "$_eval_hits" ]; then
  record_pass "ST-02" "STATIC" "Nessun comando eval attivo rilevato nel Core (euristica statica)"
else
  record_fail "ST-02" "STATIC" "Nessun comando eval attivo" "trovato: $(printf '%s' "$_eval_hits" | head -n1)"
fi

# ST-03: Simmetria macro-sezioni, tag numerati e assenza sottosezioni N.X
_mb="$(grep -cE '^# SECTION: [A-Z0-9_]+ - BEGIN' "$CORE_PATH" || true)"
_me="$(grep -cE '^# SECTION: [A-Z0-9_]+ - END' "$CORE_PATH" || true)"
_ot="$(grep -oE '#--[0-9]+<---\[ SECTION: [A-Z0-9_]+ \]--->[0-9]+--' "$CORE_PATH" | sort || true)"
_ct="$(grep -oE '#--[0-9]+<---\[ /SECTION: [A-Z0-9_]+ \]--->[0-9]+--' "$CORE_PATH" | sed 's#/SECTION:#SECTION:#' | sort || true)"
_dup="$(printf '%s\n' "$_ot" | uniq -d || true)"
_sub="$(grep -nE '#--[0-9]+\.[0-9]+' "$CORE_PATH" | head -n1 || true)"
if [ "$_mb" -gt 0 ] && [ "$_mb" -eq "$_me" ] && [ -n "$_ot" ] && [ "$_ot" = "$_ct" ] && [ -z "$_dup" ] && [ -z "$_sub" ]; then
  record_pass "ST-03" "STATIC" "Marker sezioni piatti simmetrici (${_mb} macro-blocchi)"
else
  record_fail "ST-03" "STATIC" "Marker sezioni piatti simmetrici" "begin=$_mb end=$_me dup=${_dup:-none} sub=${_sub:-none}"
fi

# ST-04: Presenza builtin groq, dispatch Core, _exec_curl_secure e 11 helper P-NEUTRAL
_missing_fns=""
for _fn in \
  buildpayload_groq call_api_groq call_api_streaming_groq refresh_models_groq \
  validate_model_groq validate_key_groq auto_select_model_groq \
  build_payload_from_vars call_api_once call_api_streaming _exec_curl_secure enforce_network_policy \
  _b4l_provider_resolve_key _b4l_provider_collect_messages _b4l_provider_finalize_payload \
  _b4l_provider_build_payload_openai _b4l_provider_call_sync _b4l_provider_call_streaming \
  _b4l_provider_call_streaming_openai _b4l_provider_fetch_json _b4l_provider_save_models \
  _b4l_provider_validate_key _b4l_provider_auto_select_model; do
  if ! function_exists_in_file "$CORE_PATH" "$_fn"; then
    _missing_fns="${_missing_fns} ${_fn}"
  fi
done
if [ -z "$_missing_fns" ]; then
  record_pass "ST-04" "STATIC" "Builtin groq (7), dispatch (5) e helper P-NEUTRAL (11) presenti"
else
  record_fail "ST-04" "STATIC" "Builtin groq / dispatch / P-NEUTRAL" "mancanti:${_missing_fns}"
fi

# ST-05: Assenza scritture/mktemp hardcodate su /tmp/ (commenti, probe e blacklist consentiti)
_tmp_hits="$(awk '
  /^[[:space:]]*#/ { next }
  $0 ~ /(>>?[[:space:]]*["\047]?\/tmp\/|mktemp([[:space:]]+-[a-zA-Z]+)*[[:space:]]+["\047]?\/tmp(\/|[[:space:]"\047]|$))/ { print NR ":" $0 }
' "$CORE_PATH" || true)"
if [ -z "$_tmp_hits" ]; then
  record_pass "ST-05" "STATIC" "Nessuna scrittura/mktemp hardcodata su /tmp/ nel Core (euristica statica)"
else
  record_fail "ST-05" "STATIC" "Nessuna scrittura/mktemp hardcodata su /tmp/" "trovato: $(printf '%s' "$_tmp_hits" | head -n1)"
fi

# ST-06: Controllo statico API v1 sui provider vendor (se presenti)
_prov_count=0
_prov_bad=0
_prov_reasons=""
if [ -d "$PROVIDERS_DIR" ]; then
  for _pf in "$PROVIDERS_DIR"/*.sh; do
    [ -f "$_pf" ] || continue
    _prov_count=$((_prov_count + 1))
    _pn="$(basename "$_pf" .sh)"
    if ! bash -n "$_pf" >/dev/null 2>&1; then
      _prov_bad=1; _prov_reasons="${_prov_reasons} ${_pn}:syntax"
    fi
    if ! function_exists_in_file "$_pf" "buildpayload_${_pn}"; then
      _prov_bad=1; _prov_reasons="${_prov_reasons} ${_pn}:missing_buildpayload_${_pn}"
    fi
    if ! function_exists_in_file "$_pf" "call_api_${_pn}"; then
      _prov_bad=1; _prov_reasons="${_prov_reasons} ${_pn}:missing_call_api_${_pn}"
    fi
    if function_exists_in_file "$_pf" "buildpayload${_pn}" || function_exists_in_file "$_pf" "callapi${_pn}"; then
      _prov_bad=1; _prov_reasons="${_prov_reasons} ${_pn}:legacy_no_underscore_fn"
    fi
    if awk '/^[[:space:]]*#/ { next } $0 ~ /(^|[[:space:];|&(){}])eval([[:space:];|&)}]|$)/ { f=1; exit } END { exit(f?0:1) }' "$_pf"; then
      _prov_bad=1; _prov_reasons="${_prov_reasons} ${_pn}:eval"
    fi
    if awk '/^[[:space:]]*#/ { next } $0 ~ /(>>?[[:space:]]*["\047]?\/tmp\/|mktemp([[:space:]]+-[a-zA-Z]+)*[[:space:]]+["\047]?\/tmp(\/|[[:space:]"\047]|$))/ { f=1; exit } END { exit(f?0:1) }' "$_pf"; then
      _prov_bad=1; _prov_reasons="${_prov_reasons} ${_pn}:hardcoded_tmp"
    fi
  done
fi
if [ "$_prov_count" -eq 0 ]; then
  record_skip "ST-06" "STATIC" "Provider vendor API v1" "nessun file *.sh presente in $PROVIDERS_DIR"
elif [ "$_prov_bad" -eq 0 ]; then
  record_pass "ST-06" "STATIC" "Tutti i ${_prov_count} provider vendor conformi ai controlli statici API v1"
else
  record_fail "ST-06" "STATIC" "Provider vendor API v1" "violazioni:${_prov_reasons}"
fi

# =============================================================================
# B. TEST CLI OFFLINE (isolati per caso, BASH4LLM_SKIP_NETWORK=1)
# =============================================================================
# CLI-01: --version
run_b4l "${TEST_WORK}/cli01" --version
if [ "$LAST_RC" -eq 0 ] && grep -qE '^bash4llm [0-9]+\.[0-9]+\.[0-9]+\.[0-9]+ \([0-9]{4}-[0-9]{2}-[0-9]{2}\)$' "$LAST_OUT"; then
  record_pass "CLI-01" "CLI" "--version restituisce formato canonico (rc=0)"
else
  record_fail "CLI-01" "CLI" "--version" "rc=$LAST_RC out=$(head -n1 "$LAST_OUT" 2>/dev/null || true)"
fi

# CLI-02: --print-config-dir / --print-provider-file / --print-model-file (+ path traversal rc=2)
_c2="${TEST_WORK}/cli02"
_c2_ok=1
run_b4l "$_c2" --print-config-dir
[ "$LAST_RC" -eq 0 ] && [ "$(cat "$LAST_OUT")" = "${_c2}/bash4llm.d/config" ] || _c2_ok=0
run_b4l "$_c2" --print-provider-file
[ "$LAST_RC" -eq 0 ] && [ "$(cat "$LAST_OUT")" = "${_c2}/bash4llm.d/config/provider" ] || _c2_ok=0
run_b4l "$_c2" --print-model-file groq
[ "$LAST_RC" -eq 0 ] && [ "$(cat "$LAST_OUT")" = "${_c2}/bash4llm.d/config/model.groq" ] || _c2_ok=0
run_b4l "$_c2" --print-model-file=vendor:openrouter
[ "$LAST_RC" -eq 0 ] && [ "$(cat "$LAST_OUT")" = "${_c2}/bash4llm.d/config/model.openrouter" ] || _c2_ok=0
run_b4l "$_c2" --print-model-file "../etc/passwd"
[ "$LAST_RC" -eq 2 ] || _c2_ok=0
if [ "$_c2_ok" -eq 1 ]; then
  record_pass "CLI-02" "CLI" "--print-* isolati e rifiuto traversal (rc=0/rc=2)"
else
  record_fail "CLI-02" "CLI" "--print-*" "output o exit code imprevisto (ultimo rc=$LAST_RC)"
fi

# CLI-03: --show-config e --diagnostics (Vault disabilitato)
_c3="${TEST_WORK}/cli03"
_c3_ok=1
run_b4l "$_c3" --show-config
[ "$LAST_RC" -eq 0 ] && grep -q 'Version:' "$LAST_OUT" && grep -q 'Provider: groq' "$LAST_OUT" || _c3_ok=0
run_b4l "$_c3" --diagnostics
[ "$LAST_RC" -eq 0 ] && grep -q "Config Dir: ${_c3}/bash4llm.d/config" "$LAST_OUT" && grep -q "Temp Dir: ${_c3}/bash4llm.d/tmp" "$LAST_OUT" && grep -q '\[DISABLED\]' "$LAST_OUT" || _c3_ok=0
if [ "$_c3_ok" -eq 1 ]; then
  record_pass "CLI-03" "CLI" "--show-config e --diagnostics isolati (rc=0)"
else
  record_fail "CLI-03" "CLI" "--show-config/--diagnostics" "rc=$LAST_RC err=$(head -n1 "$LAST_ERR" 2>/dev/null || true)"
fi

# CLI-04: --list-providers e --list-providers-raw
_c4="${TEST_WORK}/cli04"
_c4_ok=1
run_b4l "$_c4" --list-providers
[ "$LAST_RC" -eq 0 ] && grep -q 'groq (builtin)' "$LAST_ERR" || _c4_ok=0
run_b4l "$_c4" --list-providers-raw
[ "$LAST_RC" -eq 0 ] && [ "$(cat "$LAST_OUT")" = "groq" ] || _c4_ok=0
if [ "$_c4_ok" -eq 1 ]; then
  record_pass "CLI-04" "CLI" "--list-providers e --list-providers-raw (rc=0)"
else
  record_fail "CLI-04" "CLI" "--list-providers*" "rc=$LAST_RC"
fi

# CLI-05: --list-models / --list-models-raw (vuoto e popolato)
_c5="${TEST_WORK}/cli05"
_c5_ok=1
run_b4l "$_c5" --list-models
[ "$LAST_RC" -eq 15 ] && grep -q 'No models available locally' "$LAST_ERR" || _c5_ok=0
run_b4l "$_c5" --list-models-raw
[ "$LAST_RC" -eq 2 ] || _c5_ok=0
seed_models_file "$_c5" "test-model-001" "whisper-large-v3"
run_b4l "$_c5" --list-models
[ "$LAST_RC" -eq 0 ] && grep -q 'test-model-001' "$LAST_OUT" && grep -q 'NOT SUPPORTED' "$LAST_OUT" || _c5_ok=0
run_b4l "$_c5" --list-models-raw
[ "$LAST_RC" -eq 0 ] && [ "$(wc -l < "$LAST_OUT" | tr -d ' ')" = "2" ] || _c5_ok=0
if [ "$_c5_ok" -eq 1 ]; then
  record_pass "CLI-05" "CLI" "--list-models vuoto (rc=15/2) e popolato con filtro non-testuali (rc=0)"
else
  record_fail "CLI-05" "CLI" "--list-models*" "ultimo rc=$LAST_RC"
fi

# CLI-06: --set-default valido e invalido (rc=0 / rc=11)
_c6="${TEST_WORK}/cli06"
seed_models_file "$_c6" "test-model-001"
_c6_ok=1
run_b4l "$_c6" --set-default "test-model-001"
[ "$LAST_RC" -eq 0 ] && [ -f "${_c6}/bash4llm.d/config/model.groq" ] && [ ! -L "${_c6}/bash4llm.d/config/model.groq" ] && [ "$(cat "${_c6}/bash4llm.d/config/model.groq")" = "test-model-001" ] || _c6_ok=0
run_b4l "$_c6" --show-config
[ "$LAST_RC" -eq 0 ] && grep -q 'Model: test-model-001' "$LAST_OUT" || _c6_ok=0
run_b4l "$_c6" --set-default "bad model;id"
[ "$LAST_RC" -eq 11 ] || _c6_ok=0
if [ "$_c6_ok" -eq 1 ]; then
  record_pass "CLI-06" "CLI" "--set-default persiste modello valido (rc=0) e rifiuta invalido (rc=11)"
else
  record_fail "CLI-06" "CLI" "--set-default" "ultimo rc=$LAST_RC"
fi

# CLI-07a..m: Conflitti CLI e parametri runtime invalidi (tutti rc=15)
_c7="${TEST_WORK}/cli07"
mkdir -p "$_c7"
: > "${_c7}/empty.batch"
chmod 600 "${_c7}/empty.batch"
expect_cli_rc "CLI-07a" "CLI" "--json-input + --thread"         15 "$_c7" --json-input '{"content":"hi"}' --thread t1
expect_cli_rc "CLI-07b" "CLI" "--json-input + --batch"          15 "$_c7" --json-input '{"content":"hi"}' --batch "${_c7}/empty.batch"
expect_cli_rc "CLI-07c" "CLI" "--stream + --json"               15 "$_c7" --stream --json -m test-model-001 "hi"
expect_cli_rc "CLI-07d" "CLI" "--stream + --pretty"             15 "$_c7" --stream --pretty -m test-model-001 "hi"
expect_cli_rc "CLI-07e" "CLI" "--dry-run + --validate-sml"      15 "$_c7" --dry-run --validate-sml -m test-model-001 "hi"
expect_cli_rc "CLI-07f" "CLI" "--dry-run + --validate-regex"    15 "$_c7" --dry-run --validate-regex "ok" -m test-model-001 "hi"
expect_cli_rc "CLI-07g" "CLI" "--dry-run + --set-default"       15 "$_c7" --dry-run --set-default test-model-001
expect_cli_rc "CLI-07h" "CLI" "--dry-run + --init-thread"       15 "$_c7" --dry-run --init-thread --thread t1
expect_cli_rc "CLI-07i" "CLI" "--dry-run + --vault"             15 "$_c7" --dry-run --vault
expect_cli_rc "CLI-07j" "CLI" "Opzione sconosciuta"             15 "$_c7" --unknown-flag-xyz
expect_cli_rc "CLI-07k" "CLI" "--temperature negativa"          15 "$_c7" --temperature -1 -m test-model-001 "hi"
expect_cli_rc "CLI-07l" "CLI" "--max 0"                         15 "$_c7" --max 0 -m test-model-001 "hi"
expect_cli_rc "CLI-07m" "CLI" "--threshold non numerico"        15 "$_c7" --threshold abc -m test-model-001 "hi"

# CLI-08: Prompt vuoto (rc=14)
expect_cli_rc "CLI-08" "CLI" "Prompt vuoto non-interattivo" 14 "${TEST_WORK}/cli08" -m test-model-001

# CLI-09: API key mancante offline (rc=10)
_c9="${TEST_WORK}/cli09"
seed_models_file "$_c9" "test-model-001"
expect_cli_rc "CLI-09" "CLI" "API key mancante offline" 10 "$_c9" -m test-model-001 "ciao offline"

# CLI-10a/b: Modello non in whitelist / non testuale (rc=11)
_c10="${TEST_WORK}/cli10"
seed_models_file "$_c10" "test-model-001" "whisper-large-v3"
RUN_B4L_ENV=("GROQ_API_KEY=gsk_dummy_offline_test")
expect_cli_rc "CLI-10a" "CLI" "Modello assente da whitelist" 11 "$_c10" -m "nonexistent-model-xyz" "ciao"
RUN_B4L_ENV=("GROQ_API_KEY=gsk_dummy_offline_test")
expect_cli_rc "CLI-10b" "CLI" "Modello non testuale (whisper)" 11 "$_c10" -m "whisper-large-v3" "ciao"

# CLI-11a/b: Pipeline offline completa (classic & stream) con chiave fittizia
_c11a="${TEST_WORK}/cli11a"
seed_models_file "$_c11a" "test-model-001"
RUN_B4L_ENV=("GROQ_API_KEY=gsk_dummy_offline_test")
expect_cli_rc "CLI-11a" "CLI" "Pipeline offline classic (skip network)" 0 "$_c11a" -m test-model-001 "ciao offline"
_c11b="${TEST_WORK}/cli11b"
seed_models_file "$_c11b" "test-model-001"
RUN_B4L_ENV=("GROQ_API_KEY=gsk_dummy_offline_test")
expect_cli_rc "CLI-11b" "CLI" "Pipeline offline stream (skip network)" 0 "$_c11b" --stream -m test-model-001 "ciao stream"

# CLI-12a/b: --dry-run --json-input - con tests/good.json
if [ -f "$JSON_FILE" ]; then
  _em="$(jq -r '.model' "$JSON_FILE")"
  _es="$(jq -r '.stream' "$JSON_FILE")"
  _et="$(jq -r '.temperature' "$JSON_FILE")"
  _ex="$(jq -r '.max_tokens' "$JSON_FILE")"
  _sf="--no-stream"; [ "$_es" = "true" ] && _sf="--stream"

  _c12a="${TEST_WORK}/cli12a"
  RUN_B4L_ENV=("DEBUG=1" "DEBUG_PRESERVE=1")
  RUN_B4L_STDIN="$JSON_FILE"
  run_b4l "$_c12a" --no-color -m "$_em" "$_sf" --temperature "$_et" --max "$_ex" --dry-run --json-input -
  _pp="$(awk 'match($0, /Payload: .*$/) { p = substr($0, RSTART + 9); sub(/\r$/, "", p) } END { print p }' "$LAST_ERR" || true)"
  _dec="${_c12a}/decoded.json"
  if [ "$LAST_RC" -eq 0 ] && [ -n "$_pp" ] && [ -f "$_pp" ] && [ ! -L "$_pp" ] && _b64_decode_file "$_pp" "$_dec" \
     && jq -e --slurpfile exp "$JSON_FILE" '.model==$exp[0].model and .stream==$exp[0].stream and .temperature==$exp[0].temperature and .max_tokens==$exp[0].max_tokens and .messages==$exp[0].messages' "$_dec" >/dev/null 2>&1; then
    record_pass "CLI-12a" "CLI" "--dry-run --json-input - con flag espliciti conforme a good.json (rc=0)"
  else
    record_fail "CLI-12a" "CLI" "--dry-run --json-input - (flag espliciti)" "rc=$LAST_RC payload=${_pp:-<vuoto>}"
  fi

  _c12b="${TEST_WORK}/cli12b"
  RUN_B4L_ENV=("DEBUG=1" "DEBUG_PRESERVE=1")
  RUN_B4L_STDIN="$JSON_FILE"
  run_b4l "$_c12b" --no-color -m "$_em" --dry-run --json-input -
  _pp2="$(awk 'match($0, /Payload: .*$/) { p = substr($0, RSTART + 9); sub(/\r$/, "", p) } END { print p }' "$LAST_ERR" || true)"
  _dec2="${_c12b}/decoded.json"
  if [ "$LAST_RC" -eq 0 ] && [ -n "$_pp2" ] && [ -f "$_pp2" ] && [ ! -L "$_pp2" ] && _b64_decode_file "$_pp2" "$_dec2" \
     && jq -e --slurpfile exp "$JSON_FILE" '.model==$exp[0].model and .temperature==1 and .max_tokens==4096 and .messages==$exp[0].messages' "$_dec2" >/dev/null 2>&1; then
    record_pass "CLI-12b" "CLI" "--json-input - usa default Core temperature=1 e max_tokens=4096 (rc=0)"
  else
    record_fail "CLI-12b" "CLI" "--json-input - default Core" "rc=$LAST_RC payload=${_pp2:-<vuoto>}"
  fi
else
  record_skip "CLI-12a" "CLI" "--dry-run --json-input - (good.json)" "file non trovato: $JSON_FILE"
  record_skip "CLI-12b" "CLI" "--json-input - default Core" "file non trovato: $JSON_FILE"
fi

# CLI-13: --validate-sml fail-closed offline su RESP vuoto (rc=13)
_c13="${TEST_WORK}/cli13"
seed_models_file "$_c13" "test-model-001"
RUN_B4L_ENV=("GROQ_API_KEY=gsk_dummy_offline_test")
expect_cli_rc "CLI-13" "CLI" "--validate-sml fail-closed offline" 13 "$_c13" -m test-model-001 --validate-sml "not sml"

# CLI-14: --json-diagnostics emette JSON valido su errore CLI
_c14="${TEST_WORK}/cli14"
RUN_B4L_ENV=("JSON_DIAGNOSTICS=1")
run_b4l "$_c14" --json-diagnostics --unknown-flag-xyz
if [ "$LAST_RC" -eq 15 ] && jq -e '.bash4llm_status == "ERROR" and .code == 15 and .reason == "ARGS"' "$LAST_ERR" >/dev/null 2>&1; then
  record_pass "CLI-14" "CLI" "--json-diagnostics formato errore JSON valido (rc=15)"
else
  record_fail "CLI-14" "CLI" "--json-diagnostics" "rc=$LAST_RC err=$(head -n1 "$LAST_ERR" 2>/dev/null || true)"
fi

# CLI-15a/b: --batch offline e logging batch-errors.log
_c15a="${TEST_WORK}/cli15a"
seed_models_file "$_c15a" "test-model-001"
printf 'prompt uno\nprompt due\n' > "${_c15a}/jobs.txt"
chmod 600 "${_c15a}/jobs.txt"
run_b4l "$_c15a" --batch "${_c15a}/jobs.txt" -m test-model-001
if [ "$LAST_RC" -eq 10 ] && [ -s "${_c15a}/bash4llm.d/history/batch-errors.log" ] \
   && jq -e 'select(.code == 10 and .phase == "api_key")' "${_c15a}/bash4llm.d/history/batch-errors.log" >/dev/null 2>&1; then
  record_pass "CLI-15a" "CLI" "--batch offline aggrega rc=10 e scrive batch-errors.log"
else
  record_fail "CLI-15a" "CLI" "--batch offline rc=10" "rc=$LAST_RC"
fi

_c15b="${TEST_WORK}/cli15b"
seed_models_file "$_c15b" "test-model-001"
printf 'prompt sml\n' > "${_c15b}/jobs.txt"
chmod 600 "${_c15b}/jobs.txt"
RUN_B4L_ENV=("GROQ_API_KEY=gsk_dummy_offline_test")
run_b4l "$_c15b" --batch "${_c15b}/jobs.txt" -m test-model-001 --validate-sml
if [ "$LAST_RC" -eq 13 ] && [ -s "${_c15b}/bash4llm.d/history/batch-errors.log" ] \
   && jq -e 'select(.code == 13 and .phase == "request")' "${_c15b}/bash4llm.d/history/batch-errors.log" >/dev/null 2>&1; then
  record_pass "CLI-15b" "CLI" "--batch offline aggrega rc=13 (--validate-sml) e scrive batch-errors.log"
else
  record_fail "CLI-15b" "CLI" "--batch offline rc=13" "rc=$LAST_RC"
fi

# =============================================================================
# C. TEST FUNZIONALI (libreria BASH4LLM_SOURCE_ONLY=1 e ciclo vita thread)
# =============================================================================
# FN-01: Sourcing library mode vs execution cleanup (nessun || true)
_f1="${TEST_WORK}/fn01"
mkdir -p "${_f1}/bash4llm.d/tmp/run" "${_f1}/fake-home"
chmod 700 "${_f1}" "${_f1}/bash4llm.d" "${_f1}/bash4llm.d/tmp" "${_f1}/bash4llm.d/tmp/run" "${_f1}/fake-home"
_f1a=0
(
  _unset_b4l_env
  export HOME="${_f1}/fake-home" BASH4LLM_DIR="${_f1}/bash4llm.d" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1 NO_COLOR=1
  # shellcheck source=/dev/null
  source "$CORE_PATH"
  declare -F safe_mkdir _exec_curl_secure _validate_provider_url _validate_sml_file _sanitize_ecma48_utf8 validate_path_security >/dev/null
) || _f1a=$?
_f1b=0
_f1b_leaks="$(
  _unset_b4l_env
  export HOME="${_f1}/fake-home" BASH4LLM_DIR="${_f1}/bash4llm.d" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=0 NO_COLOR=1
  # shellcheck source=/dev/null
  source "$CORE_PATH" < /dev/null || exit 91
  declare -F | awk '{print $3}' | grep -E '^(safe_mkdir|trim_space|validate_file_input|ensure_run_tmpdir|_normalize_model_name|_cleanup_sourced_env|_exec_curl_secure|verify_module_integrity|read_secure_input|_b4l_provider_resolve_key|_validate_sml_file|_sanitize_ecma48_utf8|validate_path_security)$' || true
)" || _f1b=$?
if [ "$_f1a" -eq 0 ] && [ "$_f1b" -eq 0 ] && [ -z "$_f1b_leaks" ]; then
  record_pass "FN-01" "FUNCTIONAL" "Sourcing library carica API e sourcing cleanup non lascia leak"
else
  record_fail "FN-01" "FUNCTIONAL" "Sourcing isolation" "lib_rc=$_f1a exec_rc=$_f1b leaks=$(printf '%s' "$_f1b_leaks" | tr '\n' ' ')"
fi

# FN-02: Contratto _validate_sml_file (LF, CRLF, sezione vuota, ANSI, CR isolato finale)
_f2="${TEST_WORK}/fn02"
mkdir -p "${_f2}/bash4llm.d/tmp/run" "${_f2}/fake-home"
chmod 700 "${_f2}" "${_f2}/bash4llm.d" "${_f2}/bash4llm.d/tmp" "${_f2}/bash4llm.d/tmp/run" "${_f2}/fake-home"
printf 'SML_VERSION: 2.0\nLISTEN_SUMMARY:\nok\nEND_LISTEN_SUMMARY\nCONVERSATION_OUTCOME:\nok\nEND_CONVERSATION_OUTCOME\nPROPOSED_TRANSITION:\nok\nEND_PROPOSED_TRANSITION\nEVIDENCE_TYPE:\nok\nEND_EVIDENCE_TYPE\n' > "${_f2}/ok_lf.sml"
printf 'SML_VERSION: 2.0\r\nLISTEN_SUMMARY:\r\nok\r\nEND_LISTEN_SUMMARY\r\nCONVERSATION_OUTCOME:\r\nok\r\nEND_CONVERSATION_OUTCOME\r\nPROPOSED_TRANSITION:\r\nok\r\nEND_PROPOSED_TRANSITION\r\nEVIDENCE_TYPE:\r\nok\r\nEND_EVIDENCE_TYPE\r\n' > "${_f2}/ok_crlf.sml"
printf 'SML_VERSION: 2.0\nLISTEN_SUMMARY:\nEND_LISTEN_SUMMARY\nCONVERSATION_OUTCOME:\nok\nEND_CONVERSATION_OUTCOME\nPROPOSED_TRANSITION:\nok\nEND_PROPOSED_TRANSITION\nEVIDENCE_TYPE:\nok\nEND_EVIDENCE_TYPE\n' > "${_f2}/empty.sml"
printf 'SML_VERSION: 2.0\nLISTEN_SUMMARY:\n\033[31mok\033[0m\nEND_LISTEN_SUMMARY\nCONVERSATION_OUTCOME:\nok\nEND_CONVERSATION_OUTCOME\nPROPOSED_TRANSITION:\nok\nEND_PROPOSED_TRANSITION\nEVIDENCE_TYPE:\nok\nEND_EVIDENCE_TYPE\n' > "${_f2}/ansi.sml"
printf 'SML_VERSION: 2.0\nLISTEN_SUMMARY:\nok\nEND_LISTEN_SUMMARY\nCONVERSATION_OUTCOME:\nok\nEND_CONVERSATION_OUTCOME\nPROPOSED_TRANSITION:\nok\nEND_PROPOSED_TRANSITION\nEVIDENCE_TYPE:\nok\nEND_EVIDENCE_TYPE\r' > "${_f2}/lone_cr.sml"
chmod 600 "${_f2}"/*.sml
if (
  _unset_b4l_env
  export HOME="${_f2}/fake-home" BASH4LLM_DIR="${_f2}/bash4llm.d" BASH4LLM_TMPDIR="${_f2}/bash4llm.d/tmp" RUN_TMPDIR="${_f2}/bash4llm.d/tmp/run" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
  # shellcheck source=/dev/null
  source "$CORE_PATH"
  _validate_sml_file "${_f2}/ok_lf.sml"
  _validate_sml_file "${_f2}/ok_crlf.sml"
  ! _validate_sml_file "${_f2}/empty.sml"
  ! _validate_sml_file "${_f2}/ansi.sml"
  ! _validate_sml_file "${_f2}/lone_cr.sml"
); then
  record_pass "FN-02" "FUNCTIONAL" "_validate_sml_file accetta LF/CRLF e rifiuta vuoto/ANSI/lone-CR"
else
  record_fail "FN-02" "FUNCTIONAL" "_validate_sml_file" "uno o più sottocasi falliti"
fi

# FN-03: Sanitizzatore ECMA-48 / OSC / Bidi RLO
_f3="${TEST_WORK}/fn03"
mkdir -p "${_f3}/bash4llm.d/tmp/run" "${_f3}/fake-home"
chmod 700 "${_f3}" "${_f3}/bash4llm.d" "${_f3}/bash4llm.d/tmp" "${_f3}/bash4llm.d/tmp/run" "${_f3}/fake-home"
_san_out="$(
  _unset_b4l_env
  export HOME="${_f3}/fake-home" BASH4LLM_DIR="${_f3}/bash4llm.d" BASH4LLM_TMPDIR="${_f3}/bash4llm.d/tmp" RUN_TMPDIR="${_f3}/bash4llm.d/tmp/run" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
  # shellcheck source=/dev/null
  source "$CORE_PATH"
  printf '\033[31mOK\033[0m\033]0;evil\007\342\200\256!' | _sanitize_ecma48_utf8
)" || _san_out="__ERR__"
if [ "$_san_out" = "OK!" ]; then
  record_pass "FN-03" "FUNCTIONAL" "_sanitize_ecma48_utf8 rimuove CSI/OSC/Bidi RLO preservando il testo"
else
  record_fail "FN-03" "FUNCTIONAL" "_sanitize_ecma48_utf8" "atteso 'OK!', ottenuto '${_san_out}'"
fi

# FN-04: Policy URL D1 (_validate_provider_url)
_f4="${TEST_WORK}/fn04"
mkdir -p "${_f4}/bash4llm.d/tmp/run" "${_f4}/fake-home"
chmod 700 "${_f4}" "${_f4}/bash4llm.d" "${_f4}/bash4llm.d/tmp" "${_f4}/bash4llm.d/tmp/run" "${_f4}/fake-home"
if (
  _unset_b4l_env
  export HOME="${_f4}/fake-home" BASH4LLM_DIR="${_f4}/bash4llm.d" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
  # shellcheck source=/dev/null
  source "$CORE_PATH"
  _validate_provider_url "https://api.groq.com/openai/v1/chat/completions"
  if BASH4LLM_ALLOW_INSECURE_LOOPBACK=0 _validate_provider_url "http://127.0.0.1:8080/v1"; then exit 1; fi
  BASH4LLM_ALLOW_INSECURE_LOOPBACK=1 _validate_provider_url "http://127.0.0.1:8080/v1"
  if BASH4LLM_ALLOW_INSECURE_LOOPBACK=1 _validate_provider_url "http://example.com/v1"; then exit 1; fi
  if _validate_provider_url "https://user:pass@api.groq.com/v1"; then exit 1; fi
  if _validate_provider_url "file:///etc/passwd"; then exit 1; fi
  if _validate_provider_url "https://api.groq.com:99999/v1"; then exit 1; fi
); then
  record_pass "FN-04" "FUNCTIONAL" "_validate_provider_url applica policy HTTPS/loopback/authority/porta"
else
  record_fail "FN-04" "FUNCTIONAL" "_validate_provider_url" "uno o più vettori D1 falliti"
fi

# FN-05: Ciclo vita thread offline + validazione ID
if _tid_hash="$(_sha256_str "reg-thread-01" 2>/dev/null)"; then
  _f5="${TEST_WORK}/fn05"
  _f5_ok=1
  run_b4l "$_f5" --init-thread --thread "reg-thread-01"
  [ "$LAST_RC" -eq 0 ] && [ -f "${_f5}/bash4llm.d/history/threads/${_tid_hash}.ndjson" ] && [ -f "${_f5}/bash4llm.d/config/ui_state/threads/${_tid_hash}.json" ] || _f5_ok=0
  run_b4l "$_f5" --rename-thread "reg-thread-01" --title "Titolo Test"
  [ "$LAST_RC" -eq 0 ] && jq -e '.title == "Titolo Test"' "${_f5}/bash4llm.d/config/ui_state/threads/${_tid_hash}.json" >/dev/null 2>&1 || _f5_ok=0
  run_b4l "$_f5" --delete-thread "reg-thread-01"
  [ "$LAST_RC" -eq 0 ] && [ ! -e "${_f5}/bash4llm.d/history/threads/${_tid_hash}.ndjson" ] && [ ! -e "${_f5}/bash4llm.d/config/ui_state/threads/${_tid_hash}.json" ] \
    && jq -e --arg t "$_tid_hash" '((.threads // []) | index($t)) == null' "${_f5}/bash4llm.d/config/ui_state/threads/index.json" >/dev/null 2>&1 || _f5_ok=0
  run_b4l "$_f5" --init-thread --thread "../escape"
  [ "$LAST_RC" -eq 15 ] || _f5_ok=0
  if [ "$_f5_ok" -eq 1 ]; then
    record_pass "FN-05" "FUNCTIONAL" "Ciclo vita thread (init/rename/delete) e rifiuto traversal (rc=0/15)"
  else
    record_fail "FN-05" "FUNCTIONAL" "Ciclo vita thread" "errore su una delle operazioni (ultimo rc=$LAST_RC)"
  fi
else
  record_skip "FN-05" "FUNCTIONAL" "Ciclo vita thread" "nessuna utility SHA-256 (sha256sum/openssl/shasum) in PATH"
fi

# =============================================================================
# D. TEST DI SICUREZZA OFFLINE (fail-closed rc=17 / rc=15)
# =============================================================================
# SEC-01a/b/c: api_key top-level (case-insensitive) in JSON rifiutato (rc=17)
_s1="${TEST_WORK}/sec01"
seed_models_file "$_s1" "test-model-001"
expect_cli_rc "SEC-01a" "SECURITY" "Rifiuto api_key in --json-input arg" 17 "$_s1" -m test-model-001 --json-input '{"api_key":"gsk_bad","content":"hi"}'
printf '{"API_KEY":"gsk_bad","content":"hi"}\n' > "${_s1}/bad_upper.json"
chmod 600 "${_s1}/bad_upper.json"
RUN_B4L_STDIN="${_s1}/bad_upper.json"
expect_cli_rc "SEC-01b" "SECURITY" "Rifiuto API_KEY in --json-input -" 17 "$_s1" -m test-model-001 --json-input -
printf '{"Api_Key":"gsk_bad","content":"hi"}\n' > "${_s1}/bad_mixed.json"
chmod 600 "${_s1}/bad_mixed.json"
RUN_B4L_STDIN="${_s1}/bad_mixed.json"
expect_cli_rc "SEC-01c" "SECURITY" "Rifiuto Api_Key in stdin raw JSON" 17 "$_s1" -m test-model-001

# SEC-02: HTTP loopback bloccato senza BASH4LLM_ALLOW_INSECURE_LOOPBACK=1 (rc=17)
_s2="${TEST_WORK}/sec02"
seed_models_file "$_s2" "test-model-001"
RUN_B4L_ENV=("BASH4LLM_API_URL=http://127.0.0.1:18080/v1/chat/completions" "BASH4LLM_ALLOW_INSECURE_LOOPBACK=0" "GROQ_API_KEY=gsk_dummy")
expect_cli_rc "SEC-02" "SECURITY" "HTTP loopback bloccato senza opt-in (D1)" 17 "$_s2" -m test-model-001 "hi"

# SEC-03: config/config symlink rifiutato (rc=17)
_s3="${TEST_WORK}/sec03"
mkdir -p "${_s3}/bash4llm.d/config"
chmod 700 "${_s3}/bash4llm.d" "${_s3}/bash4llm.d/config"
printf 'MODEL=test-model-001\n' > "${_s3}/real_cfg"
chmod 600 "${_s3}/real_cfg"
if ln -s "${_s3}/real_cfg" "${_s3}/bash4llm.d/config/config" 2>/dev/null; then
  expect_cli_rc "SEC-03" "SECURITY" "config symlink rifiutato" 17 "$_s3" --show-config
else
  record_skip "SEC-03" "SECURITY" "config symlink rifiutato" "ln -s non disponibile o negato sul filesystem"
fi

# SEC-04: config/config hardlink (nlink=2) rifiutato (rc=17)
_s4="${TEST_WORK}/sec04"
mkdir -p "${_s4}/bash4llm.d/config"
chmod 700 "${_s4}/bash4llm.d" "${_s4}/bash4llm.d/config"
printf 'MODEL=test-model-001\n' > "${_s4}/bash4llm.d/config/config"
chmod 600 "${_s4}/bash4llm.d/config/config"
if _is_sec_deescalated "$_s4" "${_s4}/bash4llm.d/config/config"; then
  record_skip "SEC-04" "SECURITY" "config hardlink rifiutato" "mount non-POSIX de-escalato (es. Cygwin noacl / WSL Tier-2)"
elif ln "${_s4}/bash4llm.d/config/config" "${_s4}/cfg_hardlink" 2>/dev/null; then
  _nl="$(_get_nlink "${_s4}/bash4llm.d/config/config" 2>/dev/null || echo 0)"
  if [ "$_nl" = "2" ]; then
    expect_cli_rc "SEC-04" "SECURITY" "config hardlink (nlink=2) rifiutato" 17 "$_s4" --show-config
  else
    record_skip "SEC-04" "SECURITY" "config hardlink rifiutato" "filesystem riporta nlink=$_nl dopo ln"
  fi
else
  record_skip "SEC-04" "SECURITY" "config hardlink rifiutato" "ln (hardlink) non supportato sul filesystem"
fi

# SEC-05: config/config world-writable (0666) rifiutato (rc=17)
_s5="${TEST_WORK}/sec05"
mkdir -p "${_s5}/bash4llm.d/config"
chmod 700 "${_s5}/bash4llm.d" "${_s5}/bash4llm.d/config"
printf 'MODEL=test-model-001\n' > "${_s5}/bash4llm.d/config/config"
chmod 666 "${_s5}/bash4llm.d/config/config" 2>/dev/null || true
_m5="$(_get_mode "${_s5}/bash4llm.d/config/config" 2>/dev/null || echo "")"
if _is_sec_deescalated "$_s5" "${_s5}/bash4llm.d/config/config"; then
  record_skip "SEC-05" "SECURITY" "config world-writable rifiutato" "mount non-POSIX de-escalato"
elif [ -n "$_m5" ] && [ $(( (8#$_m5) & 8#022 )) -ne 0 ]; then
  expect_cli_rc "SEC-05" "SECURITY" "config world-writable (${_m5}) rifiutato" 17 "$_s5" --show-config
else
  record_skip "SEC-05" "SECURITY" "config world-writable rifiutato" "filesystem non applica bit group/world write (mode=${_m5:-unknown})"
fi

# SEC-06: --template path traversal rifiutato (rc=17)
_s6="${TEST_WORK}/sec06"
seed_models_file "$_s6" "test-model-001"
mkdir -p "${_s6}/bash4llm.d/templates"
chmod 700 "${_s6}/bash4llm.d/templates"
RUN_B4L_ENV=("GROQ_API_KEY=gsk_dummy")
expect_cli_rc "SEC-06" "SECURITY" "--template traversal rifiutato" 17 "$_s6" -m test-model-001 --template "../secret.txt"

# SEC-07: BASH4LLM_DIR in root temporanea vietata -> rc=15 senza creare directory
# (su macOS /tmp è symlink verso private/tmp: verifica rc=15 su /private/tmp e rc=17 sul symlink /tmp)
_s7="${TEST_WORK}/sec07"
if [ "$_uname_s" = "Darwin" ] && [ -L "/tmp" ]; then
  _forb_dir="/private/tmp/b4l-forbidden-test-$$-${RANDOM}"
  _forb_sym="/tmp/b4l-forbidden-test-$$-${RANDOM}"
  RUN_B4L_ENV=("BASH4LLM_DIR=${_forb_dir}")
  run_b4l "$_s7" --version
  _s7_rc_real="$LAST_RC"
  RUN_B4L_ENV=("BASH4LLM_DIR=${_forb_sym}")
  run_b4l "$_s7" --version
  _s7_rc_sym="$LAST_RC"
  _s7_ex=0
  if [ -e "$_forb_dir" ] || [ -e "$_forb_sym" ]; then _s7_ex=1; fi
  if [ "$_s7_rc_real" -eq 15 ] && [ "$_s7_rc_sym" -eq 17 ] && [ "$_s7_ex" -eq 0 ]; then
    record_pass "SEC-07" "SECURITY" "BASH4LLM_DIR in /private/tmp (rc=15) e symlink /tmp (rc=17) rifiutati senza creazione"
  else
    record_fail "SEC-07" "SECURITY" "BASH4LLM_DIR in /private/tmp e /tmp" "real_rc=${_s7_rc_real} sym_rc=${_s7_rc_sym} exists=${_s7_ex}"
  fi
else
  _forb_dir="/tmp/b4l-forbidden-test-$$-${RANDOM}"
  RUN_B4L_ENV=("BASH4LLM_DIR=${_forb_dir}")
  run_b4l "$_s7" --version
  _s7_ex=0
  if [ -e "$_forb_dir" ]; then _s7_ex=1; fi
  if [ "$LAST_RC" -eq 15 ] && [ "$_s7_ex" -eq 0 ]; then
    record_pass "SEC-07" "SECURITY" "BASH4LLM_DIR in /tmp rifiutato senza creazione (rc=15)"
  else
    record_fail "SEC-07" "SECURITY" "BASH4LLM_DIR in /tmp" "rc=$LAST_RC exists=${_s7_ex}"
  fi
fi

# SEC-08: BASH4LLM_TMPDIR fuori da BASH4LLM_DIR -> rc=17
_s8="${TEST_WORK}/sec08"
mkdir -p "${_s8}/outside-tmp"
chmod 700 "${_s8}/outside-tmp"
RUN_B4L_ENV=("BASH4LLM_TMPDIR=${_s8}/outside-tmp")
expect_cli_rc "SEC-08" "SECURITY" "BASH4LLM_TMPDIR fuori da BASH4LLM_DIR rifiutato" 17 "$_s8" --version

# SEC-09: --install-extras senza firma Ed25519 -> fail-closed rc=17 senza toccare destinazione
_s9="${TEST_WORK}/sec09"
mkdir -p "${_s9}/fake-extras"
chmod 700 "${_s9}/fake-extras"
printf '0000000000000000000000000000000000000000000000000000000000000000  dummy.sh\n' > "${_s9}/fake-extras/manifest.sha256"
chmod 600 "${_s9}/fake-extras/manifest.sha256"
run_b4l "$_s9" --install-extras "${_s9}/fake-extras"
if [ "$LAST_RC" -eq 17 ] && [ ! -e "${_s9}/bash4llm.d/extras" ]; then
  record_pass "SEC-09" "SECURITY" "--install-extras privo di .sig/.pub fallisce fail-closed (rc=17)"
else
  record_fail "SEC-09" "SECURITY" "--install-extras senza firma" "rc=$LAST_RC dest_exists=$([ -e "${_s9}/bash4llm.d/extras" ] && echo 1 || echo 0)"
fi

# SEC-10: --batch contenente byte NUL rifiutato (rc=17)
_s10="${TEST_WORK}/sec10"
seed_models_file "$_s10" "test-model-001"
mkdir -p "$_s10"
printf 'hello\000world\n' > "${_s10}/bad-batch.txt"
chmod 600 "${_s10}/bad-batch.txt"
expect_cli_rc "SEC-10" "SECURITY" "--batch con byte NUL rifiutato" 17 "$_s10" --batch "${_s10}/bad-batch.txt" -m test-model-001

# =============================================================================
# E. TEST DI ISOLAMENTO E VERIFICA ASSENZA RETE
# =============================================================================
# ISO-01: fake-home vuota, cleanup RUN_TMPDIR (cli11a) e permessi 700 su config/tmp
_home_dirty="$(find "$TEST_WORK" -path '*/fake-home/*' -print 2>/dev/null | head -n1 || true)"
_leftover_run="$(find "${_c11a}/bash4llm.d/tmp" -maxdepth 1 -name 'run.*' -print 2>/dev/null | head -n1 || true)"
if [ -n "$_home_dirty" ]; then
  record_fail "ISO-01" "ISOLATION" "Isolamento HOME e cleanup RUN_TMPDIR" "trovato file in fake-home: $_home_dirty"
elif [ -n "$_leftover_run" ]; then
  record_fail "ISO-01" "ISOLATION" "Isolamento HOME e cleanup RUN_TMPDIR" "RUN_TMPDIR residuo: $_leftover_run"
else
  _pc="$(_get_mode "${_c6}/bash4llm.d/config" 2>/dev/null || echo "")"
  _pt="$(_get_mode "${_c11a}/bash4llm.d/tmp" 2>/dev/null || echo "")"
  if _is_sec_deescalated "$_c6" "${_c6}/bash4llm.d/config"; then
    record_pass "ISO-01a" "ISOLATION" "fake-home vuota e RUN_TMPDIR ripulito"
    record_skip "ISO-01b" "ISOLATION" "Verifica permessi 700 su config/tmp" "mount non-POSIX de-escalato"
  elif [ "$_pc" = "0700" ] && [ "$_pt" = "0700" ]; then
    record_pass "ISO-01" "ISOLATION" "fake-home vuota, RUN_TMPDIR ripulito e permessi 0700 su config/tmp"
  else
    record_fail "ISO-01" "ISOLATION" "Permessi 0700 su config/tmp" "config=${_pc:-unknown} tmp=${_pt:-unknown}"
  fi
fi

# ISO-02: Verifica empirica stub curl (nessuna chiamata eseguita)
if [ "$CURL_STUB_ACTIVE" -eq 1 ]; then
  if [ ! -e "$CURL_SENTINEL" ]; then
    record_pass "ISO-02" "ISOLATION" "Zero invocazioni reali o tentate di curl (sentinella assente)"
  else
    record_fail "ISO-02" "ISOLATION" "Zero invocazioni curl" "rilevato tentativo di invocazione curl: $(head -n1 "$CURL_SENTINEL" 2>/dev/null || true)"
  fi
else
  record_skip "ISO-02" "ISOLATION" "Verifica empirica stub curl" "filesystem temporaneo non eseguibile; offline verificato solo tramite BASH4LLM_SKIP_NETWORK=1"
fi

# =============================================================================
# F. INPUT BOUNDARY & OUTPUT SANITIZER EDGE CASES (DETERMINISTIC ORACLES)
# =============================================================================
# EDGE-01: Empty stdin (rc=14), empty -f file (rc=17), and whitespace-only stdin preservation (rc=0)
_e1="${TEST_WORK}/edge01"
seed_models_file "$_e1" "test-model-001"
: > "${_e1}/empty.txt"
chmod 600 "${_e1}/empty.txt"
RUN_B4L_STDIN="${_e1}/empty.txt"
expect_cli_rc "EDGE-01a" "BOUNDARY" "Empty stdin rejected as NO_PROMPT" 14 "$_e1" -m test-model-001
expect_cli_rc "EDGE-01b" "BOUNDARY" "Empty -f file rejected fail-closed" 17 "$_e1" -m test-model-001 -f "${_e1}/empty.txt"

printf '   \t  \r\n ' > "${_e1}/ws.txt"
chmod 600 "${_e1}/ws.txt"
RUN_B4L_ENV=("DEBUG=1" "DEBUG_PRESERVE=1")
RUN_B4L_STDIN="${_e1}/ws.txt"
run_b4l "${_e1}/ws" --no-color -m test-model-001 --dry-run
_e1_pp="$(awk 'match($0, /Payload: .*$/) { p = substr($0, RSTART + 9); sub(/\r$/, "", p) } END { print p }' "$LAST_ERR" || true)"
_e1_dec="${_e1}/ws/decoded.json"
if [ "$LAST_RC" -eq 0 ] && [ -n "$_e1_pp" ] && [ -f "$_e1_pp" ] && [ ! -L "$_e1_pp" ] && _b64_decode_file "$_e1_pp" "$_e1_dec" \
   && jq -e --rawfile exp "${_e1}/ws.txt" '.messages[0].content == $exp' "$_e1_dec" >/dev/null 2>&1; then
  record_pass "EDGE-01c" "BOUNDARY" "Whitespace-only stdin preserved verbatim in dry-run payload (rc=0)"
else
  record_fail "EDGE-01c" "BOUNDARY" "Whitespace-only stdin" "rc=$LAST_RC payload=${_e1_pp:-<empty>}"
fi

# EDGE-02a..j: Forbidden control / NUL / Bidi / malformed UTF-8 bytes on stdin (rc=17)
_e2="${TEST_WORK}/edge02"
seed_models_file "$_e2" "test-model-001"
_e2_idx=0
while IFS='|' read -r _e2_id _e2_desc _e2_oct; do
  [ -n "$_e2_id" ] || continue
  _e2_idx=$((_e2_idx + 1))
  _e2_f="${_e2}/vec_${_e2_idx}.bin"
  printf '%b' "$_e2_oct" > "$_e2_f"
  chmod 600 "$_e2_f"
  RUN_B4L_STDIN="$_e2_f"
  expect_cli_rc "$_e2_id" "BOUNDARY" "$_e2_desc" 17 "$_e2" -m test-model-001
done <<'EOF_EDGE02'
EDGE-02a|NUL byte on stdin rejected|a\0000b\n
EDGE-02b|C0 BEL byte on stdin rejected|a\0007b\n
EDGE-02c|C0 BS byte on stdin rejected|a\0010b\n
EDGE-02d|C0 ESC byte on stdin rejected|a\0033[31mb\n
EDGE-02e|UTF-8 C1 U+009B on stdin rejected|a\0302\0233b\n
EDGE-02f|Isolated raw 0x9B byte on stdin rejected|a\0233b\n
EDGE-02g|Truncated UTF-8 2-byte lead on stdin rejected|\0303
EDGE-02h|Overlong UTF-8 slash on stdin rejected|\0300\0257
EDGE-02i|Orphan UTF-8 continuation bytes on stdin rejected|\0200\0277
EDGE-02j|Bidi RLO override U+202E on stdin rejected|ok\0342\0200\0256!
EOF_EDGE02

# EDGE-03a/b: BASH4LLM_MAX_INPUT_BYTES limit enforcement on stdin and -f (rc=15)
_e3="${TEST_WORK}/edge03"
seed_models_file "$_e3" "test-model-001"
printf '%065d' 0 > "${_e3}/over64.txt"
chmod 600 "${_e3}/over64.txt"
RUN_B4L_ENV=("BASH4LLM_MAX_INPUT_BYTES=64" "GROQ_API_KEY=gsk_dummy")
RUN_B4L_STDIN="${_e3}/over64.txt"
expect_cli_rc "EDGE-03a" "BOUNDARY" "Stdin exceeding BASH4LLM_MAX_INPUT_BYTES rejected" 15 "$_e3" -m test-model-001
RUN_B4L_ENV=("BASH4LLM_MAX_INPUT_BYTES=64" "GROQ_API_KEY=gsk_dummy")
expect_cli_rc "EDGE-03b" "BOUNDARY" "File -f exceeding BASH4LLM_MAX_INPUT_BYTES rejected" 15 "$_e3" -m test-model-001 -f "${_e3}/over64.txt"

# EDGE-04: Shell metacharacter inertness in stdin and positional args (no command execution)
_e4="${TEST_WORK}/edge04"
seed_models_file "$_e4" "test-model-001"
_e4_p1="${_e4}/pwned_stdin"
_e4_p2="${_e4}/pwned_bt"
_e4_p3="${_e4}/pwned_arg"
printf '$(touch "%s") `touch "%s"` ; rm -rf /nonexistent_b4l_chk' "$_e4_p1" "$_e4_p2" > "${_e4}/meta.txt"
chmod 600 "${_e4}/meta.txt"
RUN_B4L_ENV=("DEBUG=1" "DEBUG_PRESERVE=1")
RUN_B4L_STDIN="${_e4}/meta.txt"
run_b4l "${_e4}/r1" --no-color -m test-model-001 --dry-run
_e4_rc1="$LAST_RC"
_e4_pp="$(awk 'match($0, /Payload: .*$/) { p = substr($0, RSTART + 9); sub(/\r$/, "", p) } END { print p }' "$LAST_ERR" || true)"
_e4_dec="${_e4}/r1/decoded.json"
_e4_arg_str="\$(touch \"${_e4_p3}\")"
RUN_B4L_ENV=("DEBUG=1" "DEBUG_PRESERVE=1")
run_b4l "${_e4}/r2" --no-color -m test-model-001 --dry-run -- "$_e4_arg_str"
_e4_rc2="$LAST_RC"
_e4_pp2="$(awk 'match($0, /Payload: .*$/) { p = substr($0, RSTART + 9); sub(/\r$/, "", p) } END { print p }' "$LAST_ERR" || true)"
_e4_dec2="${_e4}/r2/decoded.json"
if [ "$_e4_rc1" -eq 0 ] && [ "$_e4_rc2" -eq 0 ] \
   && [ ! -e "$_e4_p1" ] && [ ! -e "$_e4_p2" ] && [ ! -e "$_e4_p3" ] \
   && [ -n "$_e4_pp" ] && [ -f "$_e4_pp" ] && [ ! -L "$_e4_pp" ] && _b64_decode_file "$_e4_pp" "$_e4_dec" \
   && jq -e --rawfile exp "${_e4}/meta.txt" '.messages[0].content == $exp' "$_e4_dec" >/dev/null 2>&1 \
   && [ -n "$_e4_pp2" ] && [ -f "$_e4_pp2" ] && [ ! -L "$_e4_pp2" ] && _b64_decode_file "$_e4_pp2" "$_e4_dec2" \
   && jq -e --arg exp2 "$_e4_arg_str" '.messages[0].content == $exp2' "$_e4_dec2" >/dev/null 2>&1; then
  record_pass "EDGE-04" "BOUNDARY" "Shell metacharacters remain inert and unexecuted in dry-run (rc=0)"
else
  record_fail "EDGE-04" "BOUNDARY" "Shell metacharacter inertness" "rc1=$_e4_rc1 rc2=$_e4_rc2 p1=$([ -e "$_e4_p1" ] && echo 1 || echo 0) p2=$([ -e "$_e4_p2" ] && echo 1 || echo 0) p3=$([ -e "$_e4_p3" ] && echo 1 || echo 0)"
fi

# FN-06: Deterministic edge-case checks on _sanitize_ecma48_utf8 (raw & --sse-b64lines)
_f6="${TEST_WORK}/fn06"
mkdir -p "${_f6}/bash4llm.d/tmp/run" "${_f6}/fake-home"
chmod 700 "${_f6}" "${_f6}/bash4llm.d" "${_f6}/bash4llm.d/tmp" "${_f6}/bash4llm.d/tmp/run" "${_f6}/fake-home"
_f6_res="$(
  _unset_b4l_env
  export HOME="${_f6}/fake-home" BASH4LLM_DIR="${_f6}/bash4llm.d" BASH4LLM_TMPDIR="${_f6}/bash4llm.d/tmp" RUN_TMPDIR="${_f6}/bash4llm.d/tmp/run" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
  # shellcheck source=/dev/null
  source "$CORE_PATH"
  _chk() {
    local lbl="$1" raw_oct="$2" exp="$3" got=""
    got="$(printf '%b' "$raw_oct" | _sanitize_ecma48_utf8 && printf 'X')" || { printf 'ERR:%s\n' "$lbl"; return 1; }
    [ "$got" = "${exp}X" ] || { printf 'MISMATCH:%s:%s\n' "$lbl" "$got"; return 1; }
  }
  _chk "trunc_csi" 'abc\0033[' 'abc' || exit 1
  _chk "unterm_osc" 'abc\0033]0;evil_title' 'abc' || exit 1
  _chk "osc8_st" '\0033]8;;https://example.invalid\0033\\link\0033]8;;\0033\\' 'link' || exit 1
  _chk "nested_sgr" '\0033[31m\0033[1;32mtest\0033[0m' 'test' || exit 1
  _chk "utf8_c1_csi" '\0302\023331mred\0302\02330m' 'red' || exit 1
  _chk "split_esc_lf" '\0033\n[31mtext' $'\ntext' || exit 1
  _chk "nul_in_esc" '\0033\0000[31mtext' 'text' || exit 1
  _chk "bad_utf8_raw" '\0377\0376\0300\0257\0033[31mciao \0303\0250\0033[0m' 'ciao è' || exit 1

  got_flood="$(awk 'BEGIN{for(i=0;i<2000;i++) printf "\033[1;31m"; printf "OK"}' | _sanitize_ecma48_utf8 && printf 'X')"
  [ "$got_flood" = "OKX" ] || { printf 'MISMATCH:flood:%s\n' "$got_flood"; exit 1; }

  b64_ok="$(printf '%b' 'ciao \0303\0250\0033[31m!\0033[0m' | base64 | tr -d '\012')"
  got_sse="$(printf '%s\n' "$b64_ok" | _sanitize_ecma48_utf8 --sse-b64lines && printf 'X')" || { printf 'ERR:sse_ok\n'; exit 1; }
  [ "$got_sse" = 'ciao è!X' ] || { printf 'MISMATCH:sse_ok:%s\n' "$got_sse"; exit 1; }

  b64_trunc="$(printf '%b' '\0303' | base64 | tr -d '\012')"
  if printf '%s\n' "$b64_trunc" | _sanitize_ecma48_utf8 --sse-b64lines >/dev/null 2>&1; then
    printf 'FAIL:sse_trunc_accepted\n'; exit 1
  fi
  b64_over="$(printf '%b' '\0300\0257' | base64 | tr -d '\012')"
  if printf '%s\n' "$b64_over" | _sanitize_ecma48_utf8 --sse-b64lines >/dev/null 2>&1; then
    printf 'FAIL:sse_overlong_accepted\n'; exit 1
  fi
  if printf '%s\n' 'not!b64' | _sanitize_ecma48_utf8 --sse-b64lines >/dev/null 2>&1; then
    printf 'FAIL:sse_bad_b64_accepted\n'; exit 1
  fi
  printf 'ALL_FN06_OK'
)" || true
if [ "$_f6_res" = "ALL_FN06_OK" ]; then
  record_pass "FN-06" "FUNCTIONAL" "_sanitize_ecma48_utf8 raw & --sse-b64lines edge cases (13 vectors)"
else
  record_fail "FN-06" "FUNCTIONAL" "_sanitize_ecma48_utf8 edge cases" "detail=${_f6_res:-empty}"
fi

# =============================================================================
# G. RUNTIME HARDENING: env -i, LAZY CACHE, RATE LIMIT & SIGNED EXTRAS INSTALL
# =============================================================================
# FN-07: _run_clean_env (env -i, B4L_*, secret/func stripping, FD 3/8 closure, readonly TMPDIR)
_f7="${TEST_WORK}/fn07"
mkdir -p "${_f7}/bash4llm.d/tmp/run" "${_f7}/fake-home"
chmod 700 "${_f7}" "${_f7}/bash4llm.d" "${_f7}/bash4llm.d/tmp" "${_f7}/bash4llm.d/tmp/run" "${_f7}/fake-home"
_f7_res="$(
  _unset_b4l_env
  export HOME="${_f7}/fake-home" BASH4LLM_DIR="${_f7}/bash4llm.d" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
  readonly TMPDIR="${_f7}/ro_tmp"
  # shellcheck source=/dev/null
  source "$CORE_PATH"
  export LEAK_API_KEY="must_not_leak"
  _leak_exported_fn() { echo bad; }
  export -f _leak_exported_fn
  exec 3</dev/null 8</dev/null
  env_out="$(B4L_INLINE=pass LC_ALL=C _run_clean_env bash -c '
    f3="closed"; { true <&3; } 2>/dev/null && f3="open"
    f8="closed"; { true <&8; } 2>/dev/null && f8="open"
    fn="nofn"; declare -F _leak_exported_fn >/dev/null 2>&1 && fn="leaked"
    printf "%s|%s|%s|%s|%s|%s|%s" "${B4L_INLINE-}" "${LC_ALL-}" "${LEAK_API_KEY-unset}" "$fn" "$f3" "$f8" "${TMPDIR-}"
  ')" || env_out="EXEC_ERR"
  exec 3<&- 8<&-
  bp_rc=0
  DRY_RUN=1 CONTENT="hi" MODEL="test-model-001" PROVIDER="groq" build_payload_from_vars >/dev/null 2>&1 || bp_rc=$?
  printf '%s||%d' "$env_out" "$bp_rc"
)" || _f7_res="__SUB_ERR__"
if [ "$_f7_res" = "pass|C|unset|nofn|closed|closed|${_f7}/bash4llm.d/tmp||15" ]; then
  record_pass "FN-07" "FUNCTIONAL" "_run_clean_env (env -i, B4L_*, FDs 3/8, readonly TMPDIR) & dry-run rc=15"
else
  record_fail "FN-07" "FUNCTIONAL" "_run_clean_env / readonly TMPDIR" "got=${_f7_res}"
fi

# FN-08: Lazy thread_cache lifecycle (Option B) and removal of dead Core symbols
_f8="${TEST_WORK}/fn08"
run_b4l "$_f8" --version
_f8_boot_absent=0
[ ! -e "${_f8}/bash4llm.d/config/thread_cache" ] && _f8_boot_absent=1
_f8_res="$(
  _unset_b4l_env
  export HOME="${_f8}/fake-home" BASH4LLM_DIR="${_f8}/bash4llm.d" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
  # shellcheck source=/dev/null
  source "$CORE_PATH"
  printf '{"ok":1}' | thread_cache_set "tc1" "params1" 60 || exit 1
  [ -d "${_f8}/bash4llm.d/config/thread_cache" ] || exit 1
  got="$(thread_cache_get "tc1" "params1")" || exit 1
  [ "$got" = '{"ok":1}' ] || exit 1
  thread_cache_invalidate "tc1" || exit 1
  if thread_cache_get "tc1" "params1" >/dev/null 2>&1; then exit 1; fi
  for dead in b64_atomic_read _get_perm_string _get_file_signature getfile_signature _vault_set_opts; do
    if declare -F "$dead" >/dev/null 2>&1; then
      printf 'DEAD:%s' "$dead"; exit 1
    fi
  done
  printf 'FN08_OK'
)" || _f8_res="__ERR__"
_f8_tc_mode="$(_get_mode "${_f8}/bash4llm.d/config/thread_cache" 2>/dev/null || echo "")"
if [ "$_f8_boot_absent" -eq 1 ] && [ "$_f8_res" = "FN08_OK" ] \
   && { _is_sec_deescalated "$_f8" "${_f8}/bash4llm.d/config/thread_cache" || [ "$_f8_tc_mode" = "0700" ]; }; then
  record_pass "FN-08" "FUNCTIONAL" "Lazy thread_cache (0700 on set, get/invalidate) and dead symbols removed"
else
  record_fail "FN-08" "FUNCTIONAL" "Lazy thread_cache / dead symbols" "boot_absent=$_f8_boot_absent res=$_f8_res mode=$_f8_tc_mode"
fi

# SEC-11: check_local_rate_limit enforcement (rc=15 missing thread, rc=0 under limit, rc=17 exceeded)
_s11="${TEST_WORK}/sec11"
mkdir -p "${_s11}/bash4llm.d/tmp/run" "${_s11}/fake-home"
chmod 700 "${_s11}" "${_s11}/bash4llm.d" "${_s11}/bash4llm.d/tmp" "${_s11}/bash4llm.d/tmp/run" "${_s11}/fake-home"
if _sha256_str "rl-test-1" >/dev/null 2>&1; then
  _s11_res="$(
    _unset_b4l_env
    export HOME="${_s11}/fake-home" BASH4LLM_DIR="${_s11}/bash4llm.d" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
    # shellcheck source=/dev/null
    source "$CORE_PATH"
    DRY_RUN=0
    BASH4LLM_SKIP_NETWORK=0
    BASH4LLM_RATE_LIMIT=2
    SAFE_THREAD_ID=""
    rc_nothread=0; check_local_rate_limit >/dev/null 2>&1 || rc_nothread=$?
    anonymize_thread_id "rl-test-1" || exit 91
    rc1=0; check_local_rate_limit >/dev/null 2>&1 || rc1=$?
    rc2=0; check_local_rate_limit >/dev/null 2>&1 || rc2=$?
    rc3=0; check_local_rate_limit >/dev/null 2>&1 || rc3=$?
    printf '%d|%d|%d|%d' "$rc_nothread" "$rc1" "$rc2" "$rc3"
  )" || _s11_res="__ERR__"
  if [ "$_s11_res" = "15|0|0|17" ]; then
    record_pass "SEC-11" "SECURITY" "check_local_rate_limit enforces --thread (rc=15) and sliding window (rc=0/0/17)"
  else
    record_fail "SEC-11" "SECURITY" "check_local_rate_limit" "expected 15|0|0|17, got ${_s11_res}"
  fi
else
  record_skip "SEC-11" "SECURITY" "check_local_rate_limit" "SHA-256 utility unavailable in PATH"
fi

# SEC-12: --install-extras signed Ed25519 fixture (install + perms, unlisted file, hash tamper, symlink)
_s12="${TEST_WORK}/sec12"
mkdir -p "${_s12}/src-extras/providers" "${_s12}/src-extras/security"
chmod 700 "${_s12}" "${_s12}/src-extras" "${_s12}/src-extras/providers" "${_s12}/src-extras/security"
_s12_ossl=""
_s12_cand=""
for _s12_cand in "$(type -P openssl 2>/dev/null || true)" "$(type -P eopenssl 2>/dev/null || true)" /usr/local/bin/eopenssl /usr/local/bin/eopenssl35 /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl /usr/local/bin/openssl; do
  [ -n "$_s12_cand" ] && [ -x "$_s12_cand" ] && [ ! -d "$_s12_cand" ] || continue
  if LC_ALL=C "$_s12_cand" genpkey -algorithm Ed25519 -out "${_s12}/priv.pem" >/dev/null 2>&1 \
     && LC_ALL=C "$_s12_cand" pkey -in "${_s12}/priv.pem" -pubout -out "${_s12}/src-extras/official-ed25519.pub" >/dev/null 2>&1 \
     && printf 'probe\n' > "${_s12}/probe.txt" \
     && LC_ALL=C "$_s12_cand" pkeyutl -sign -inkey "${_s12}/priv.pem" -rawin -in "${_s12}/probe.txt" -out "${_s12}/probe.sig" >/dev/null 2>&1 \
     && LC_ALL=C "$_s12_cand" pkeyutl -verify -pubin -inkey "${_s12}/src-extras/official-ed25519.pub" -rawin -in "${_s12}/probe.txt" -sigfile "${_s12}/probe.sig" >/dev/null 2>&1; then
    _s12_ossl="$_s12_cand"
    break
  fi
done
rm -f -- "${_s12}/probe.txt" "${_s12}/probe.sig" 2>/dev/null || true

if [ -n "$_s12_ossl" ]; then
  printf '#!/usr/bin/env bash\necho dummy_ok\n' > "${_s12}/src-extras/providers/dummy.sh"
  printf '#!/usr/bin/env bash\ncat\n' > "${_s12}/src-extras/security/output-sanitizer.sh"
  chmod 600 "${_s12}/src-extras/providers/dummy.sh" "${_s12}/src-extras/security/output-sanitizer.sh" "${_s12}/src-extras/official-ed25519.pub"
  _h_dum="$(LC_ALL=C "$_s12_ossl" dgst -sha256 -r "${_s12}/src-extras/providers/dummy.sh" | awk '{print tolower($1)}')"
  _h_san="$(LC_ALL=C "$_s12_ossl" dgst -sha256 -r "${_s12}/src-extras/security/output-sanitizer.sh" | awk '{print tolower($1)}')"
  printf '%s  providers/dummy.sh\n%s  security/output-sanitizer.sh\n' "$_h_dum" "$_h_san" > "${_s12}/src-extras/manifest.sha256"
  chmod 600 "${_s12}/src-extras/manifest.sha256"
  LC_ALL=C "$_s12_ossl" pkeyutl -sign -inkey "${_s12}/priv.pem" -rawin -in "${_s12}/src-extras/manifest.sha256" -out "${_s12}/src-extras/manifest.sha256.sig" >/dev/null 2>&1
  chmod 600 "${_s12}/src-extras/manifest.sha256.sig"

  run_b4l "${_s12}/inst" --install-extras "${_s12}/src-extras"
  _s12_rc_ok="$LAST_RC"
  _s12_dst="${_s12}/inst/bash4llm.d/extras"
  _s12_perm_ok=1
  if ! _is_sec_deescalated "${_s12}/inst" "${_s12_dst}/providers/dummy.sh"; then
    [ "$(_get_mode "${_s12_dst}/providers")" = "0700" ] || _s12_perm_ok=0
    [ "$(_get_mode "${_s12_dst}/providers/dummy.sh")" = "0600" ] || _s12_perm_ok=0
    [ "$(_get_mode "${_s12_dst}/security/output-sanitizer.sh")" = "0700" ] || _s12_perm_ok=0
  fi

  # Closed allowlist rejection + atomic rollback check
  printf '#!/usr/bin/env bash\necho rogue\n' > "${_s12}/src-extras/rogue.sh"
  chmod 600 "${_s12}/src-extras/rogue.sh"
  run_b4l "${_s12}/inst" --install-extras "${_s12}/src-extras"
  _s12_rc_unlisted="$LAST_RC"
  rm -f -- "${_s12}/src-extras/rogue.sh"

  # Hash mismatch rejection + atomic rollback check
  printf '#!/usr/bin/env bash\necho tampered\n' > "${_s12}/src-extras/providers/dummy.sh"
  run_b4l "${_s12}/inst" --install-extras "${_s12}/src-extras"
  _s12_rc_tamper="$LAST_RC"

  # Symlink in source rejection (never default to PASS when ln -s is unavailable)
  _s12_sym_ran=0
  _s12_rc_sym=-1
  if ln -s "${_s12}/priv.pem" "${_s12}/src-extras/sym.sh" 2>/dev/null; then
    _s12_sym_ran=1
    run_b4l "${_s12}/inst" --install-extras "${_s12}/src-extras"
    _s12_rc_sym="$LAST_RC"
    rm -f -- "${_s12}/src-extras/sym.sh"
  fi

  if [ "$_s12_rc_ok" -eq 0 ] && [ "$_s12_perm_ok" -eq 1 ] \
     && [ "$_s12_rc_unlisted" -eq 17 ] && [ "$_s12_rc_tamper" -eq 17 ] \
     && [ ! -e "${_s12_dst}/rogue.sh" ] \
     && grep -q 'echo dummy_ok' "${_s12_dst}/providers/dummy.sh" 2>/dev/null; then
    if [ "$_s12_sym_ran" -eq 1 ]; then
      if [ "$_s12_rc_sym" -eq 17 ]; then
        record_pass "SEC-12" "SECURITY" "--install-extras signed install (0700/0600/0700), allowlist, tamper & symlink rollback (rc=0/17)"
      else
        record_fail "SEC-12" "SECURITY" "--install-extras symlink rejection" "expected rc=17, got sym=$_s12_rc_sym"
      fi
    else
      record_pass "SEC-12a" "SECURITY" "--install-extras signed install (0700/0600/0700), allowlist & tamper rollback (rc=0/17)"
      record_skip "SEC-12b" "SECURITY" "--install-extras symlink rejection" "ln -s unavailable or denied on filesystem"
    fi
  else
    record_fail "SEC-12" "SECURITY" "--install-extras signed fixture" "ok=$_s12_rc_ok perm=$_s12_perm_ok unlisted=$_s12_rc_unlisted tamper=$_s12_rc_tamper sym_ran=$_s12_sym_ran sym=$_s12_rc_sym"
  fi
else
  record_skip "SEC-12" "SECURITY" "--install-extras signed fixture" "Ed25519-capable OpenSSL (-rawin) unavailable"
fi

# =============================================================================
# H. END-TO-END LOOPBACK HTTP, HOOKS, PROVIDERS, VAULT ENFORCEMENT & CONCURRENCY
# =============================================================================
# EDGE-05: Binary/UTF-8 rejection on -f and positive --template expansion
_e5="${TEST_WORK}/edge05"
seed_models_file "$_e5" "test-model-001"
mkdir -p "${_e5}/bash4llm.d/templates"
chmod 700 "${_e5}/bash4llm.d/templates"
printf 'Header:\n{{CONTENT}}\nFooter.\n' > "${_e5}/bash4llm.d/templates/wrap.txt"
printf 'bad\0000nul\n' > "${_e5}/bad_nul.txt"
printf '%b' '\0303' > "${_e5}/bad_utf8.txt"
chmod 600 "${_e5}/bash4llm.d/templates/wrap.txt" "${_e5}/bad_nul.txt" "${_e5}/bad_utf8.txt"
expect_cli_rc "EDGE-05a" "BOUNDARY" "File -f with NUL byte rejected fail-closed" 17 "$_e5" -m test-model-001 -f "${_e5}/bad_nul.txt"
expect_cli_rc "EDGE-05b" "BOUNDARY" "File -f with truncated UTF-8 rejected fail-closed" 17 "$_e5" -m test-model-001 -f "${_e5}/bad_utf8.txt"
RUN_B4L_ENV=("DEBUG=1" "DEBUG_PRESERVE=1")
run_b4l "$_e5" --no-color -m test-model-001 --template wrap.txt --dry-run -- "body_line"
_e5_pp="$(awk 'match($0, /Payload: .*$/) { p = substr($0, RSTART + 9); sub(/\r$/, "", p) } END { print p }' "$LAST_ERR" || true)"
_e5_dec="${_e5}/decoded.json"
if [ "$LAST_RC" -eq 0 ] && [ -n "$_e5_pp" ] && [ -f "$_e5_pp" ] && [ ! -L "$_e5_pp" ] && _b64_decode_file "$_e5_pp" "$_e5_dec" \
   && jq -e '.messages[0].content == "Header:\nbody_line\nFooter."' "$_e5_dec" >/dev/null 2>&1; then
  record_pass "EDGE-05c" "BOUNDARY" "--template expands {{CONTENT}} cleanly in dry-run (rc=0)"
else
  record_fail "EDGE-05c" "BOUNDARY" "--template expansion" "rc=$LAST_RC"
fi

# SEC-13: BASH4LLM_REQUIRE_VAULT=1 rejects environment API keys fail-closed (rc=17)
_s13="${TEST_WORK}/sec13"
seed_models_file "$_s13" "test-model-001"
RUN_B4L_ENV=("BASH4LLM_REQUIRE_VAULT=1" "GROQ_API_KEY=gsk_env_should_fail")
expect_cli_rc "SEC-13" "SECURITY" "BASH4LLM_REQUIRE_VAULT=1 rejects non-vault env key" 17 "$_s13" -m test-model-001 "hi"

# E2E-01..05: Real loopback HTTP server + curl spy wrapper (exercises _exec_curl_secure, Mode A/B,
#             --sanitize, --out, --json/--pretty, rotate_history, sml-gate hook, local/vendor providers)
_lb="${TEST_WORK}/loopback"
mkdir -p "${_lb}/spy-bin" "${_lb}/extras/hooks" "${_lb}/extras/providers"
chmod 700 "$_lb" "${_lb}/spy-bin" "${_lb}/extras" "${_lb}/extras/hooks" "${_lb}/extras/providers"
_real_curl="$(type -P curl 2>/dev/null || true)"
_py3_bin="$(type -P python3 2>/dev/null || true)"

if [ -n "$_real_curl" ] && [ -n "$_py3_bin" ] && [ "$CURL_STUB_ACTIVE" -eq 1 ]; then
  cat > "${_lb}/server.py" <<'EOF_LB_SRV'
import http.server
import json
import os
import sys

port_file = sys.argv[1]
req_log = sys.argv[2]

class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, fmt, *args):
        return
    def _send_json(self, code, obj):
        body = json.dumps(obj).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)
        self.wfile.flush()
    def _send_sse(self, events):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "close")
        self.end_headers()
        for ev in events:
            line = f"data: {ev}\n\n".encode("utf-8")
            self.wfile.write(line)
        self.wfile.flush()
    def do_POST(self):
        cl = int(self.headers.get("Content-Length", "0") or "0")
        raw = self.rfile.read(cl) if cl > 0 else b""
        rec = {
            "path": self.path,
            "auth": self.headers.get("Authorization", ""),
            "body": raw.decode("utf-8", errors="replace"),
        }
        with open(req_log, "a", encoding="utf-8") as fh:
            fh.write(json.dumps(rec) + "\n")
        if self.path == "/sync":
            self._send_json(200, {
                "id": "lb-sync-1",
                "choices": [{"index": 0, "message": {"role": "assistant", "content": "\u001b[31mSAFE\u001b[0m\u202e!"}, "finish_reason": "stop"}],
                "usage": {"completion_tokens": 3},
            })
        elif self.path == "/sml_fenced":
            sml = "```text\nSML_VERSION: 2.0\nLISTEN_SUMMARY:\nChecked.\nEND_LISTEN_SUMMARY\nCONVERSATION_OUTCOME:\nOk.\nEND_CONVERSATION_OUTCOME\nPROPOSED_TRANSITION:\nCONTINUE\nEND_PROPOSED_TRANSITION\nEVIDENCE_TYPE:\nFACTUAL\nEND_EVIDENCE_TYPE\n```"
            self._send_json(200, {
                "id": "lb-sml-1",
                "choices": [{"index": 0, "message": {"role": "assistant", "content": sml}, "finish_reason": "stop"}],
                "usage": {"completion_tokens": 10},
            })
        elif self.path == "/sml_halt":
            sml = "SML_VERSION: 2.0\nLISTEN_SUMMARY:\nChecked.\nEND_LISTEN_SUMMARY\nCONVERSATION_OUTCOME:\nBlocked.\nEND_CONVERSATION_OUTCOME\nPROPOSED_TRANSITION:\nNO-GO: policy stop\nEND_PROPOSED_TRANSITION\nEVIDENCE_TYPE:\nFACTUAL\nEND_EVIDENCE_TYPE"
            self._send_json(200, {
                "id": "lb-sml-2",
                "choices": [{"index": 0, "message": {"role": "assistant", "content": sml}, "finish_reason": "stop"}],
                "usage": {"completion_tokens": 10},
            })
        elif self.path == "/stream_ok":
            self._send_sse([
                json.dumps({"id": "st1", "model": "test-model-001", "choices": [{"index": 0, "delta": {"content": "\u001b[31mHi\u001b[0m"}}]}),
                json.dumps({"id": "st1", "model": "test-model-001", "choices": [{"index": 0, "delta": {"content": "\u202e!"}, "finish_reason": "stop"}]}),
                "[DONE]",
            ])
        elif self.path == "/stream_sml_ok":
            s1 = "SML_VERSION: 2.0\nLISTEN_SUMMARY:\nOk\nEND_LISTEN_SUMMARY\n"
            s2 = "CONVERSATION_OUTCOME:\nOk\nEND_CONVERSATION_OUTCOME\nPROPOSED_TRANSITION:\nCONTINUE\nEND_PROPOSED_TRANSITION\nEVIDENCE_TYPE:\nFACTUAL\nEND_EVIDENCE_TYPE"
            self._send_sse([
                json.dumps({"id": "sb1", "model": "test-model-001", "choices": [{"index": 0, "delta": {"content": s1}}]}),
                json.dumps({"id": "sb1", "model": "test-model-001", "choices": [{"index": 0, "delta": {"content": s2}, "finish_reason": "stop"}]}),
                "[DONE]",
            ])
        elif self.path == "/stream_sml_bad":
            self._send_sse([
                json.dumps({"id": "sb2", "model": "test-model-001", "choices": [{"index": 0, "delta": {"content": "Not valid SML"}, "finish_reason": "stop"}]}),
                "[DONE]",
            ])
        elif self.path == "/redir":
            self.send_response(302)
            self.send_header("Location", f"https://127.0.0.1:{self.server.server_address[1]}/sync")
            self.send_header("Content-Length", "0")
            self.send_header("Connection", "close")
            self.end_headers()
        else:
            self._send_json(404, {"error": {"message": "not found"}})

srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
tmp_pf = port_file + ".tmp"
with open(tmp_pf, "w", encoding="utf-8") as pf:
    pf.write(str(srv.server_address[1]))
os.replace(tmp_pf, port_file)
srv.serve_forever()
EOF_LB_SRV

  # Transparent spy wrapper around real curl to verify 0600 hdr_file and zero argv secrets
  cat > "${_lb}/spy-bin/curl" <<'EOF_SPY_CURL'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "$B4L_SPY_ARGV_LOG"
prev=""
for a in "$@"; do
  if [ "$prev" = "-H" ] && [[ "$a" == @* ]]; then
    hf="${a#@}"
    mode="bad"
    if [ -n "$hf" ] && [ ! -L "$hf" ] && [ -f "$hf" ]; then
      if [ "${B4L_SPY_STAT_DIALECT:-}" = "gnu" ]; then
        mode="$(LC_ALL=C "$B4L_SPY_STAT_BIN" -c '%a' -- "$hf" 2>/dev/null || echo bad)"
      elif [ "${B4L_SPY_STAT_DIALECT:-}" = "bsd" ]; then
        mode="$(LC_ALL=C "$B4L_SPY_STAT_BIN" -f '%p' -- "$hf" 2>/dev/null || echo bad)"
        mode="${mode: -3}"
      fi
    fi
    printf '%s|%s\n' "$hf" "$mode" >> "$B4L_SPY_HDR_LOG"
  fi
  prev="$a"
done
exec "$B4L_SPY_REAL_CURL" "$@"
EOF_SPY_CURL
  chmod 700 "${_lb}/spy-bin/curl"

  _lb_stat_bin="" _lb_stat_dialect=""
  for _c in stat gnustat gstat; do
    _b="$(type -P "$_c" 2>/dev/null || true)"
    [ -n "$_b" ] || continue
    if LC_ALL=C "$_b" -c '%a' -- / >/dev/null 2>&1; then
      _lb_stat_bin="$_b"; _lb_stat_dialect="gnu"; break
    elif LC_ALL=C "$_b" -f '%p' -- / >/dev/null 2>&1; then
      _lb_stat_bin="$_b"; _lb_stat_dialect="bsd"; break
    fi
  done

  _lb_port_f="${_lb}/port"
  _lb_req_log="${_lb}/requests.ndjson"
  _lb_argv_log="${_lb}/spy_argv.log"
  _lb_hdr_log="${_lb}/spy_hdr.log"
  : > "$_lb_req_log"; : > "$_lb_argv_log"; : > "$_lb_hdr_log"
  chmod 600 "$_lb_req_log" "$_lb_argv_log" "$_lb_hdr_log"

  _lb_srv_pid=""
  ( "$_py3_bin" -B "${_lb}/server.py" "$_lb_port_f" "$_lb_req_log" >/dev/null 2>&1 ) &
  _lb_srv_pid=$!

  _lb_port=""
  for _w in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    if [ -s "$_lb_port_f" ]; then
      _lb_port="$(cat -- "$_lb_port_f" 2>/dev/null || true)"
      break
    fi
    sleep 0.1
  done

  if [[ "${_lb_port:-}" =~ ^[1-9][0-9]*$ ]]; then
    _run_b4l_loopback() {
      local case_dir="$1"; shift
      local b4l_dir="${case_dir}/bash4llm.d" fake_home="${case_dir}/fake-home"
      local outf="${case_dir}/stdout.log" errf="${case_dir}/stderr.log" _rc=0
      mkdir -p "$b4l_dir" "$fake_home"
      chmod 700 "$case_dir" "$b4l_dir" "$fake_home"
      (
        _unset_b4l_env
        export HOME="$fake_home"
        export BASH4LLM_DIR="$b4l_dir"
        export BASH4LLM_VAULT_ENABLED=0
        export BASH4LLM_SESSION_ENGINE=off
        export BASH4LLM_SKIP_NETWORK=0
        export BASH4LLM_ALLOW_INSECURE_LOOPBACK=1
        export JSON_DIAGNOSTICS=0
        export NO_COLOR=1
        export PATH="${_lb}/spy-bin:${PATH}"
        export B4L_SPY_REAL_CURL="$_real_curl"
        export B4L_SPY_ARGV_LOG="$_lb_argv_log"
        export B4L_SPY_HDR_LOG="$_lb_hdr_log"
        export B4L_SPY_STAT_BIN="$_lb_stat_bin"
        export B4L_SPY_STAT_DIALECT="$_lb_stat_dialect"
        local _kv
        for _kv in ${RUN_B4L_ENV[@]+"${RUN_B4L_ENV[@]}"}; do
          export "${_kv?}"
        done
        exec "${B4L_CMD[@]}" "$@" < /dev/null > "$outf" 2> "$errf"
      ) || _rc=$?
      LAST_RC="$_rc"; LAST_OUT="$outf"; LAST_ERR="$errf"
      RUN_B4L_ENV=()
      return 0
    }

    # E2E-01: Sync _exec_curl_secure + --sanitize + --out + 0600 hdr_file + zero argv secret + rotate_history
    _e2e1="${TEST_WORK}/e2e01"
    seed_models_file "$_e2e1" "test-model-001"
    RUN_B4L_ENV=("BASH4LLM_API_URL=http://127.0.0.1:${_lb_port}/sync" "GROQ_API_KEY=gsk_mock_secret_987654")
    _run_b4l_loopback "$_e2e1" --no-color -m test-model-001 --sanitize --raw --out "${_e2e1}/out.txt" "hello sync"
    _e2e1_rc="$LAST_RC"
    _e2e1_out="$(cat -- "$LAST_OUT" 2>/dev/null || true)"
    _e2e1_file="$(cat -- "${_e2e1}/out.txt" 2>/dev/null || true)"
    # History rotation check (all 3 saves must succeed; max_files=2 leaves exactly 2 files)
    seed_models_file "${_e2e1}/rot" "test-model-001"
    _rot_ok=1
    for _ri in 1 2 3; do
      RUN_B4L_ENV=("BASH4LLM_API_URL=http://127.0.0.1:${_lb_port}/sync" "GROQ_API_KEY=gsk_mock_secret_987654" "BASH4LLM_ROTATE_HISTORY=1" "BASH4LLM_HISTORY_MAX_FILES=2")
      _run_b4l_loopback "${_e2e1}/rot" --no-color -m test-model-001 --sanitize --save "rot ${_ri}"
      [ "$LAST_RC" -eq 0 ] || _rot_ok=0
    done
    _rot_cnt="$(find "${_e2e1}/rot/bash4llm.d/history" -maxdepth 1 -type f -name '*-b4l-output-*.txt' 2>/dev/null | wc -l)"
    _rot_cnt="${_rot_cnt//[[:space:]]/}"

    # Redirect refusal (--max-redirs 0)
    _req_before="$(wc -l < "$_lb_req_log" 2>/dev/null || echo 0)"
    RUN_B4L_ENV=("BASH4LLM_API_URL=http://127.0.0.1:${_lb_port}/redir" "GROQ_API_KEY=gsk_mock_secret_987654")
    _run_b4l_loopback "$_e2e1" --no-color -m test-model-001 "check redir"
    _redir_rc="$LAST_RC"
    _req_after="$(wc -l < "$_lb_req_log" 2>/dev/null || echo 0)"

    # Verify every recorded header temp file was created 0600 (on POSIX mounts) and removed
    _hdr_cnt=0
    _hdr_all_ok=1
    _hdr_bad=""
    _hdr_deesc=0
    _is_sec_deescalated "$_e2e1" "$_e2e1" && _hdr_deesc=1
    while IFS='|' read -r _hp _hm; do
      [ -n "$_hp" ] || continue
      _hdr_cnt=$((_hdr_cnt + 1))
      if [ -e "$_hp" ]; then
        _hdr_all_ok=0; _hdr_bad="leftover:${_hp}"
      elif [ "$_hdr_deesc" -eq 0 ] && [ "$_hm" != "600" ] && [ "$_hm" != "0600" ]; then
        _hdr_all_ok=0; _hdr_bad="mode:${_hm}"
      fi
    done < "$_lb_hdr_log"

    if [ "$_e2e1_rc" -eq 0 ] && [ "$_e2e1_out" = "SAFE!" ] && [ "$_e2e1_file" = "SAFE!" ] \
       && [ "$_rot_ok" -eq 1 ] && [ "$_rot_cnt" -eq 2 ] && [ "$_redir_rc" -eq 16 ] && [ "$((_req_after - _req_before))" -eq 1 ] \
       && ! grep -qF 'gsk_mock_secret_987654' "$_lb_argv_log" 2>/dev/null \
       && grep -qF '"auth": "Bearer gsk_mock_secret_987654"' "$_lb_req_log" 2>/dev/null \
       && [ "$_hdr_cnt" -eq 5 ] && [ "$_hdr_all_ok" -eq 1 ]; then
      record_pass "E2E-01" "E2E" "_exec_curl_secure sync, --sanitize, --out, all 5 hdrs 0600 deleted, zero argv secret, rotate & no-redir"
    else
      record_fail "E2E-01" "E2E" "Loopback sync/security" "rc=$_e2e1_rc out=$_e2e1_out file=$_e2e1_file rot_ok=$_rot_ok rot=$_rot_cnt redir=$_redir_rc hdr_cnt=$_hdr_cnt hdr_ok=$_hdr_all_ok hdr_bad=${_hdr_bad:-none}"
    fi

    # E2E-02: JSON / pretty formatting end-to-end
    _e2e2="${TEST_WORK}/e2e02"
    seed_models_file "$_e2e2" "test-model-001"
    RUN_B4L_ENV=("BASH4LLM_API_URL=http://127.0.0.1:${_lb_port}/sync" "GROQ_API_KEY=gsk_mock_secret_987654")
    _run_b4l_loopback "$_e2e2" --no-color -m test-model-001 --json "json check"
    _j_rc="$LAST_RC"
    jq -e '.id == "lb-sync-1"' "$LAST_OUT" >/dev/null 2>&1 || _j_rc=99
    RUN_B4L_ENV=("BASH4LLM_API_URL=http://127.0.0.1:${_lb_port}/sync" "GROQ_API_KEY=gsk_mock_secret_987654")
    _run_b4l_loopback "$_e2e2" --no-color -m test-model-001 --pretty "pretty check"
    _p_rc="$LAST_RC"
    jq -e '.id == "lb-sync-1"' "$LAST_OUT" >/dev/null 2>&1 || _p_rc=99
    if [ "$_j_rc" -eq 0 ] && [ "$_p_rc" -eq 0 ]; then
      record_pass "E2E-02" "E2E" "--json and --pretty emit valid JSON from live loopback response"
    else
      record_fail "E2E-02" "E2E" "--json / --pretty loopback" "j_rc=$_j_rc p_rc=$_p_rc"
    fi

    # E2E-03: Streaming SSE Mode A (--stream --sanitize) & Mode B (--stream --validate-sml)
    _e2e3="${TEST_WORK}/e2e03"
    seed_models_file "$_e2e3" "test-model-001"
    RUN_B4L_ENV=("BASH4LLM_API_URL=http://127.0.0.1:${_lb_port}/stream_ok" "GROQ_API_KEY=gsk_mock_secret_987654")
    _run_b4l_loopback "$_e2e3" --no-color -m test-model-001 --stream --sanitize --raw "sse a"
    _sa_rc="$LAST_RC"; _sa_out="$(cat -- "$LAST_OUT" 2>/dev/null || true)"
    _sb_hc_bin=""
    for _hc_c in head ghead; do
      _hc_p="$(type -P "$_hc_c" 2>/dev/null || true)"
      if [ -n "$_hc_p" ]; then
        _hc_out="$(printf 'abcdef' | LC_ALL=C "$_hc_p" -c 3 2>/dev/null && printf 'X')" || _hc_out=""
        if [ "$_hc_out" = "abcX" ]; then
          _sb_hc_bin="$_hc_p"
          break
        fi
      fi
    done
    _sb_ran=0; _sb_ok_rc=-1; _sb_ok_out=""; _sb_bad_rc=-1
    if [ -n "$_sb_hc_bin" ]; then
      _sb_ran=1
      RUN_B4L_ENV=("BASH4LLM_API_URL=http://127.0.0.1:${_lb_port}/stream_sml_ok" "GROQ_API_KEY=gsk_mock_secret_987654")
      _run_b4l_loopback "$_e2e3" --no-color -m test-model-001 --stream --validate-sml "sse b ok"
      _sb_ok_rc="$LAST_RC"
      _sb_ok_out="$(cat -- "$LAST_OUT" 2>/dev/null || true)"
      RUN_B4L_ENV=("BASH4LLM_API_URL=http://127.0.0.1:${_lb_port}/stream_sml_bad" "GROQ_API_KEY=gsk_mock_secret_987654")
      _run_b4l_loopback "$_e2e3" --no-color -m test-model-001 --stream --validate-sml "sse b bad"
      _sb_bad_rc="$LAST_RC"
    fi
    if [ "$_sa_rc" -ne 0 ] || [ "$_sa_out" != "Hi!" ]; then
      record_fail "E2E-03" "E2E" "Streaming SSE Mode A (--sanitize)" "sa_rc=$_sa_rc sa_out=$_sa_out"
    elif [ "$_sb_ran" -eq 0 ]; then
      record_pass "E2E-03a" "E2E" "Streaming SSE Mode A (--sanitize) verified end-to-end"
      record_skip "E2E-03b" "E2E" "Streaming SSE Mode B (--validate-sml)" "no head -c / ghead -c compatible binary found"
    elif [ "$_sb_ok_rc" -eq 0 ] && [[ "$_sb_ok_out" == SML_VERSION:\ 2.0* ]] && [[ "$_sb_ok_out" == *END_EVIDENCE_TYPE* ]] && [ "$_sb_bad_rc" -eq 13 ]; then
      record_pass "E2E-03" "E2E" "Streaming SSE Mode A (--sanitize) & Mode B (--validate-sml rc=0/13) verified end-to-end"
    else
      record_fail "E2E-03" "E2E" "Streaming SSE Mode B (--validate-sml)" "sb_ok=$_sb_ok_rc sb_bad=$_sb_bad_rc"
    fi

    # E2E-04: BASH4LLM_HOOK_MODULE=sml-gate end-to-end (execute_isolated_hook + Ed25519 + TRANSFORMED_PAYLOAD + halt)
    if [ -n "${_s12_ossl:-}" ] && [ -f "${ROOT_DIR}/extras/hooks/sml-gate.sh" ]; then
      _e2e4="${TEST_WORK}/e2e04"
      seed_models_file "$_e2e4" "test-model-001"
      cp -- "${ROOT_DIR}/extras/hooks/sml-gate.sh" "${_lb}/extras/hooks/sml-gate.sh"
      chmod 600 "${_lb}/extras/hooks/sml-gate.sh"
      _h_sml="$(LC_ALL=C "$_s12_ossl" dgst -sha256 -r "${_lb}/extras/hooks/sml-gate.sh" | awk '{print tolower($1)}')"
      printf '%s  hooks/sml-gate.sh\n' "$_h_sml" > "${_lb}/extras/manifest.sha256"
      cp -- "${_s12}/src-extras/official-ed25519.pub" "${_lb}/extras/official-ed25519.pub"
      chmod 600 "${_lb}/extras/manifest.sha256" "${_lb}/extras/official-ed25519.pub"
      LC_ALL=C "$_s12_ossl" pkeyutl -sign -inkey "${_s12}/priv.pem" -rawin -in "${_lb}/extras/manifest.sha256" -out "${_lb}/extras/manifest.sha256.sig" >/dev/null 2>&1
      chmod 600 "${_lb}/extras/manifest.sha256.sig"

      RUN_B4L_ENV=("BASH4LLM_API_URL=http://127.0.0.1:${_lb_port}/sml_fenced" "GROQ_API_KEY=gsk_mock_secret_987654" "BASH4LLM_EXTRAS_DIR=${_lb}/extras" "BASH4LLM_HOOK_MODULE=sml-gate" "BASH4LLM_SML_UNWRAP_FENCES=1")
      _run_b4l_loopback "$_e2e4" --no-color -m test-model-001 --raw "hook unwrap"
      _hk_ok_rc="$LAST_RC"; _hk_ok_out="$(cat -- "$LAST_OUT" 2>/dev/null || true)"

      RUN_B4L_ENV=("BASH4LLM_API_URL=http://127.0.0.1:${_lb_port}/sml_halt" "GROQ_API_KEY=gsk_mock_secret_987654" "BASH4LLM_EXTRAS_DIR=${_lb}/extras" "BASH4LLM_HOOK_MODULE=sml-gate")
      _run_b4l_loopback "$_e2e4" --no-color -m test-model-001 "hook halt"
      _hk_halt_rc="$LAST_RC"

      if [ "$_hk_ok_rc" -eq 0 ] && [[ "$_hk_ok_out" == SML_VERSION:* ]] && [[ "$_hk_ok_out" != *'```'* ]] && [ "$_hk_halt_rc" -eq 17 ]; then
        record_pass "E2E-04" "E2E" "BASH4LLM_HOOK_MODULE=sml-gate verified end-to-end (Ed25519, unwrap & NO-GO rc=17)"
      else
        record_fail "E2E-04" "E2E" "sml-gate hook end-to-end" "ok_rc=$_hk_ok_rc halt_rc=$_hk_halt_rc"
      fi
    else
      record_skip "E2E-04" "E2E" "sml-gate hook end-to-end" "Ed25519 OpenSSL or sml-gate.sh unavailable"
    fi

    # E2E-05: load_provider_module (local: & vendor:) comm -13 function whitelist, env restore & tamper rc=17
    _e2e5="${TEST_WORK}/e2e05"
    mkdir -p "${_e2e5}/bash4llm.d/local-extras/providers" "${_e2e5}/bash4llm.d/models"
    chmod 700 "${_e2e5}" "${_e2e5}/bash4llm.d" "${_e2e5}/bash4llm.d/local-extras" "${_e2e5}/bash4llm.d/local-extras/providers" "${_e2e5}/bash4llm.d/models"
    printf 'test-model-001\n' > "${_e2e5}/bash4llm.d/models/mockprov.txt"
    chmod 600 "${_e2e5}/bash4llm.d/models/mockprov.txt"
    cat > "${_e2e5}/bash4llm.d/local-extras/providers/mockprov.sh" <<EOF_MOCKPROV
BASH4LLM_PROVIDER_API_VERSION=1
PATH="/evil_provider_path:\${PATH}"
evil_hijack_fn() { echo "pwned"; }
buildpayload_mockprov() { _b4l_provider_build_payload_openai 1; }
call_api_mockprov() { _b4l_provider_call_sync "http://127.0.0.1:${_lb_port}/sync" "gsk_mock_secret_987654" ""; }
EOF_MOCKPROV
    chmod 600 "${_e2e5}/bash4llm.d/local-extras/providers/mockprov.sh"

    RUN_B4L_ENV=("MOCKPROV_API_KEY=gsk_mock_secret_987654")
    _run_b4l_loopback "$_e2e5" --no-color --provider local:mockprov -m test-model-001 --sanitize --raw "via mockprov"
    _lp_cli_rc="$LAST_RC"; _lp_cli_out="$(cat -- "$LAST_OUT" 2>/dev/null || true)"; _lp_cli_err="$LAST_ERR"

    _lp_sub_res="$(
      _unset_b4l_env
      export HOME="${_e2e5}/fake-home" BASH4LLM_DIR="${_e2e5}/bash4llm.d" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
      # shellcheck source=/dev/null
      source "$CORE_PATH"
      orig_path="$PATH"
      load_provider_module "local:mockprov" >/dev/null 2>&1 || exit 1
      [ "$PATH" = "$orig_path" ] || { printf 'PATH_POLLUTED'; exit 1; }
      if declare -F evil_hijack_fn >/dev/null 2>&1; then printf 'HIJACKED'; exit 1; fi
      declare -F buildpayload_mockprov >/dev/null || exit 1
      printf 'PROV_OK'
    )" || _lp_sub_res="__ERR__"

    _vp_ran=0
    _vp_tamper_rc=-1
    if [ -n "${_s12_ossl:-}" ]; then
      _vp_ran=1
      printf '# tampered vendor provider\nbuildpayload_vbad() { :; }\ncall_api_vbad() { :; }\n' > "${_lb}/extras/providers/vbad.sh"
      chmod 600 "${_lb}/extras/providers/vbad.sh"
      printf '0000000000000000000000000000000000000000000000000000000000000000  providers/vbad.sh\n' > "${_lb}/extras/manifest.sha256"
      LC_ALL=C "$_s12_ossl" pkeyutl -sign -inkey "${_s12}/priv.pem" -rawin -in "${_lb}/extras/manifest.sha256" -out "${_lb}/extras/manifest.sha256.sig" >/dev/null 2>&1
      RUN_B4L_ENV=("BASH4LLM_EXTRAS_DIR=${_lb}/extras" "VBAD_API_KEY=gsk_mock")
      _run_b4l_loopback "${_e2e5}/vbad" --no-color --provider vendor:vbad -m test-model-001 "bad vendor"
      _vp_tamper_rc="$LAST_RC"
    fi

    if [ "$_lp_cli_rc" -eq 0 ] && [ "$_lp_cli_out" = "SAFE!" ] \
       && grep -q 'Blocked unauthorized function export from provider' "$_lp_cli_err" 2>/dev/null \
       && [ "$_lp_sub_res" = "PROV_OK" ]; then
      if [ "$_vp_ran" -eq 1 ]; then
        if [ "$_vp_tamper_rc" -eq 17 ]; then
          record_pass "E2E-05" "E2E" "load_provider_module blocks unwhitelisted exports, restores PATH & rejects tampered vendor (rc=17)"
        else
          record_fail "E2E-05" "E2E" "load_provider_module vendor tamper" "expected rc=17, got vtamper=$_vp_tamper_rc"
        fi
      else
        record_pass "E2E-05a" "E2E" "load_provider_module blocks unwhitelisted exports and restores PATH"
        record_skip "E2E-05b" "E2E" "load_provider_module tampered vendor check" "Ed25519-capable OpenSSL (-rawin) unavailable"
      fi
    else
      record_fail "E2E-05" "E2E" "load_provider_module isolation" "cli_rc=$_lp_cli_rc out=$_lp_cli_out sub=$_lp_sub_res vp_ran=$_vp_ran vtamper=$_vp_tamper_rc err=$(tr '\n' ' ' < "$_lp_cli_err" 2>/dev/null || true)"
    fi
  else
    record_skip "E2E-01" "E2E" "Loopback HTTP sync" "local loopback server failed to bind port"
    record_skip "E2E-02" "E2E" "--json / --pretty loopback" "local loopback server failed to bind port"
    record_skip "E2E-03" "E2E" "Streaming SSE Mode A/B" "local loopback server failed to bind port"
    record_skip "E2E-04" "E2E" "sml-gate hook end-to-end" "local loopback server failed to bind port"
    record_skip "E2E-05" "E2E" "load_provider_module isolation" "local loopback server failed to bind port"
  fi

  if [ -n "${_lb_srv_pid:-}" ]; then
    kill "$_lb_srv_pid" 2>/dev/null || true
    wait "$_lb_srv_pid" 2>/dev/null || true
  fi
else
  record_skip "E2E-01" "E2E" "Loopback HTTP sync" "curl, python3, or executable TEST_WORK unavailable"
  record_skip "E2E-02" "E2E" "--json / --pretty loopback" "curl, python3, or executable TEST_WORK unavailable"
  record_skip "E2E-03" "E2E" "Streaming SSE Mode A/B" "curl, python3, or executable TEST_WORK unavailable"
  record_skip "E2E-04" "E2E" "sml-gate hook end-to-end" "curl, python3, or executable TEST_WORK unavailable"
  record_skip "E2E-05" "E2E" "load_provider_module isolation" "curl, python3, or executable TEST_WORK unavailable"
fi

# FN-09: Concurrency locks (acquire_thread_lock contention, lock_exec timeout rc=124 & lockdir stale recovery)
_f9="${TEST_WORK}/fn09"
mkdir -p "${_f9}/bash4llm.d/history/threads" "${_f9}/bash4llm.d/tmp/run" "${_f9}/fake-home"
chmod 700 "$_f9" "${_f9}/bash4llm.d" "${_f9}/bash4llm.d/history" "${_f9}/bash4llm.d/history/threads" "${_f9}/bash4llm.d/tmp" "${_f9}/bash4llm.d/tmp/run" "${_f9}/fake-home"
_f9_res="$(
  _unset_b4l_env
  export HOME="${_f9}/fake-home" BASH4LLM_DIR="${_f9}/bash4llm.d" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
  # shellcheck source=/dev/null
  source "$CORE_PATH"
  DRY_RUN=0
  BASH4LLM_SKIP_NETWORK=0

  # 1. Thread lock contention
  THREAD_ID="concthread1"
  ready_f="${_f9}/thr_ready"
  (
    acquire_thread_lock || exit 91
    : > "$ready_f"
    sleep 2
    release_thread_lock
  ) &
  holder_pid=$!
  for _i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    [ -e "$ready_f" ] && break
    sleep 0.1
  done
  thr_rc=0
  acquire_thread_lock >/dev/null 2>&1 || thr_rc=$?
  kill "$holder_pid" 2>/dev/null || true
  wait "$holder_pid" 2>/dev/null || true

  # 2. lock_exec timeout (rc=124)
  lck="${_f9}/test.lock"
  lck_ready="${_f9}/lck_ready"
  (
    lock_exec "$lck" 5 -- bash -c 'touch "$1"; sleep 2' _ "$lck_ready"
  ) &
  lck_holder=$!
  for _i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    [ -e "$lck_ready" ] && break
    sleep 0.1
  done
  lck_rc=0
  lock_exec "$lck" 1 -- true >/dev/null 2>&1 || lck_rc=$?
  kill "$lck_holder" 2>/dev/null || true
  wait "$lck_holder" 2>/dev/null || true

  # 3. Stale vs live lockdir recovery
  stale_ld="${_f9}/stale.lockdir"
  mkdir -p "$stale_ld"
  ( exit 0 ) &
  dead_pid=$!
  wait "$dead_pid" 2>/dev/null || true
  printf '%s\n' "$dead_pid" > "${stale_ld}/owner.pid"
  printf '%s\n' "100" > "${stale_ld}/owner.ts"
  _lockdir_try_recover_stale "$stale_ld" 15 || exit 92
  stale_gone=0; [ ! -d "$stale_ld" ] && stale_gone=1

  live_ld="${_f9}/live.lockdir"
  mkdir -p "$live_ld"
  sleep 2 &
  live_pid=$!
  printf '%s\n' "$live_pid" > "${live_ld}/owner.pid"
  printf '%s\n' "100" > "${live_ld}/owner.ts"
  _lockdir_try_recover_stale "$live_ld" 0 || exit 93
  live_kept=0; [ -d "$live_ld" ] && live_kept=1
  kill "$live_pid" 2>/dev/null || true
  wait "$live_pid" 2>/dev/null || true

  printf '%d|%d|%d|%d' "$thr_rc" "$lck_rc" "$stale_gone" "$live_kept"
)" || _f9_res="__ERR__"
if [ "$_f9_res" = "15|124|1|1" ]; then
  record_pass "FN-09" "FUNCTIONAL" "Concurrency locks enforce thread contention (rc=15), timeout (rc=124) & safe stale lockdir recovery"
else
  record_fail "FN-09" "FUNCTIONAL" "Concurrency locks" "expected 15|124|1|1, got ${_f9_res}"
fi

# EDGE-06: Bounded runtime limits (fail-closed rc=15), UTF-8 byte cap on --json-input arg,
#          MAX_STAGE_BYTES validation, lock_exec timeout validation, and -k= redaction
_e6="${TEST_WORK}/edge06"
mkdir -p "${_e6}/bash4llm.d/tmp" "${_e6}/fake-home"
chmod 700 "$_e6" "${_e6}/bash4llm.d" "${_e6}/bash4llm.d/tmp" "${_e6}/fake-home"
seed_models_file "$_e6" "test-model-001"
printf '1234567890\n' > "${_e6}/ten.txt"
printf '%s' '{"content":"ééééé"}' > "${_e6}/utf8_24b.json"
chmod 600 "${_e6}/ten.txt" "${_e6}/utf8_24b.json"

_e6_res="$(
  set +e
  _unset_b4l_env
  export HOME="${_e6}/fake-home" BASH4LLM_DIR="${_e6}/bash4llm.d" BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SOURCE_ONLY=1
  # shellcheck source=/dev/null
  source "$CORE_PATH" || exit 91

  MAX_RETRIES=11; _validate_runtime_params >/dev/null 2>&1; r_hi=$?
  MAX_RETRIES=10; _validate_runtime_params >/dev/null 2>&1; r_ok=$?
  MAX_RETRIES=1

  BASH4LLM_MAX_STREAM_RAW_BYTES=abc; _validate_runtime_params >/dev/null 2>&1; sr_bad=$?
  BASH4LLM_MAX_STREAM_RAW_BYTES=104857601; _validate_runtime_params >/dev/null 2>&1; sr_cap=$?
  BASH4LLM_MAX_STREAM_RAW_BYTES=20971520; _validate_runtime_params >/dev/null 2>&1; sr_ok=$?

  BASH4LLM_MAX_INPUT_BYTES=104857601; _validate_runtime_params >/dev/null 2>&1; in_cap=$?
  BASH4LLM_MAX_INPUT_BYTES=10485760

  MAX_STAGE_BYTES=abc; _validate_runtime_params >/dev/null 2>&1; sb_p_bad=$?
  MAX_STAGE_BYTES=10485760

  BASH4LLM_LOCK_TIMEOUT_HISTORY=abc; _validate_runtime_params >/dev/null 2>&1; lt_p_bad=$?
  BASH4LLM_LOCK_TIMEOUT_HISTORY=3601; _validate_runtime_params >/dev/null 2>&1; lt_p_cap=$?
  BASH4LLM_LOCK_TIMEOUT_HISTORY=10

  MAX_STAGE_BYTES=abc stage_b64 "${_e6}/ten.txt" "${_e6}/bash4llm.d/tmp/s1.b64" >/dev/null 2>&1; st_abc=$?
  MAX_STAGE_BYTES=104857601 stage_b64 "${_e6}/ten.txt" "${_e6}/bash4llm.d/tmp/s2.b64" >/dev/null 2>&1; st_cap=$?
  MAX_STAGE_BYTES=5 stage_b64 "${_e6}/ten.txt" "${_e6}/bash4llm.d/tmp/s3.b64" >/dev/null 2>&1; st_sm=$?
  MAX_STAGE_BYTES=64 stage_b64 "${_e6}/ten.txt" "${_e6}/bash4llm.d/tmp/s4.b64" >/dev/null 2>&1; st_ok=$?

  ( BASH4LLM_MAX_INPUT_BYTES=abc collect_input_from_files "${_e6}/ten.txt" >/dev/null 2>&1 ); cf_abc=$?
  BASH4LLM_MAX_STREAM_RAW_BYTES=abc _b4l_provider_call_streaming "http://127.0.0.1:1/x" "k" "." "." "." "." "." >/dev/null 2>&1; ps_abc=$?
  BASH4LLM_MAX_STREAM_RAW_BYTES=104857601 _b4l_provider_call_streaming "http://127.0.0.1:1/x" "k" "." "." "." "." "." >/dev/null 2>&1; ps_cap=$?

  lock_exec "${_e6}/t.lock" "abc" -- true >/dev/null 2>&1; lck_abc=$?
  lock_exec "${_e6}/t.lock" "3601" -- true >/dev/null 2>&1; lck_cap=$?

  san="$(thread_sanitize_cmd "cmd -k=tok_abc123 -k tok_def456 --token=tok_ghi789")"
  san_ok=0
  [ "$san" = "cmd -k=[REDACTED] -k [REDACTED] --token=[REDACTED]" ] && san_ok=1

  printf '%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d' \
    "$r_hi" "$r_ok" "$sr_bad" "$sr_cap" "$sr_ok" "$in_cap" "$sb_p_bad" "$lt_p_bad" "$lt_p_cap" \
    "$st_abc" "$st_cap" "$st_sm" "$st_ok" "$cf_abc" "$ps_abc" "$ps_cap" "$lck_abc" "$lck_cap" "$san_ok"
)" || _e6_res="__ERR__"

_e6_json_arg='{"content":"ééééé"}'
RUN_B4L_ENV=("BASH4LLM_MAX_INPUT_BYTES=20" "GROQ_API_KEY=gsk_dummy")
run_b4l "$_e6" -m test-model-001 --dry-run --json-input "$_e6_json_arg"
_e6_arg_rc="$LAST_RC"
RUN_B4L_ENV=("BASH4LLM_MAX_INPUT_BYTES=20" "GROQ_API_KEY=gsk_dummy")
RUN_B4L_STDIN="${_e6}/utf8_24b.json"
run_b4l "$_e6" -m test-model-001 --dry-run --json-input -
_e6_stdin_rc="$LAST_RC"

if [ "$_e6_res" = "15|0|15|15|0|15|15|15|15|15|15|1|0|15|15|15|15|15|1" ] \
   && [ "$_e6_arg_rc" -eq 15 ] && [ "$_e6_stdin_rc" -eq 15 ]; then
  record_pass "EDGE-06" "BOUNDARY" "Fail-closed bounds, UTF-8 byte cap, lock timeout & -k= redaction enforced"
else
  record_fail "EDGE-06" "BOUNDARY" "Bounded limits & redaction" "res=${_e6_res} arg_rc=${_e6_arg_rc} stdin_rc=${_e6_stdin_rc}"
fi

# =============================================================================
# Riepilogo
# =============================================================================
printf '\nTest summary (regression_tests.sh):\n'
printf '  Passed : %d\n' "$PASS_COUNT"
printf '  Failed : %d\n' "$FAIL_COUNT"
printf '  Skipped: %d (SKIP non equivale a PASS)\n' "$SKIP_COUNT"
printf '  Note   : controlli statici [STATIC] non sostituiscono test runtime su OS/mock reali.\n'

if [ "$FAIL_COUNT" -gt 0 ]; then
  exit 1
fi
exit 0
