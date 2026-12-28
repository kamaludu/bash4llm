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
if [ -z "${BASH_VERSION:-}" ] || [ "${BASH_VERSINFO[0]:-0}" -lt 4 ]; then
  printf 'FAIL: Bash 4.0+ richiesto per tests/regression_tests.sh (rilevato: %s).\n' "${BASH_VERSION:-non-bash}" >&2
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
        BASH4LLM_ROTATE_HISTORY BASH4LLM_LOG BASH4LLM_SOURCE_ONLY \
        BASH4LLM_DECRYPTED_VAULT_JSON BASH4LLM_VAULT_PASS BASH4LLM_DEBUG \
        BASH4LLM_STAT_BIN BASH4LLM_STAT_DIALECT BASH4LLM_HEAD_C_BIN \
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
