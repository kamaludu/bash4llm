#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# =============================================================================
# Bash4LLM+ — Bash-first wrapper for the LLM
# File: tests/smoke.sh
# Tests: smoke test
# Copyright (C) 2026 Cristian Evangelisti
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# =============================================================================
if [ -z "${BASH_VERSION:-}" ] || [ "${BASH_VERSINFO[0]:-0}" -lt 4 ] \
   || { [ "${BASH_VERSINFO[0]:-0}" -eq 4 ] && [ "${BASH_VERSINFO[1]:-0}" -lt 2 ]; }; then
  printf 'FAIL: Bash 4.2+ required for tests/smoke.sh (detected: %s).\n' "${BASH_VERSION:-non-bash}" >&2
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

SCRIPT_DIR="$(cd "$(dirname "$0")" >/dev/null 2>&1 && pwd -P)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." >/dev/null 2>&1 && pwd -P)"

# Locate bash4llm binary in order: $ROOT_DIR/bin/bash4llm, $ROOT_DIR/bash4llm, ./bin/bash4llm, ./bash4llm, PATH
declare -a B4L_CMD=()
if [ -x "${ROOT_DIR}/bin/bash4llm" ]; then
  B4L_CMD=("${ROOT_DIR}/bin/bash4llm")
elif [ -f "${ROOT_DIR}/bin/bash4llm" ]; then
  B4L_CMD=(bash "${ROOT_DIR}/bin/bash4llm")
elif [ -x "${ROOT_DIR}/bash4llm" ]; then
  B4L_CMD=("${ROOT_DIR}/bash4llm")
elif [ -f "${ROOT_DIR}/bash4llm" ]; then
  B4L_CMD=(bash "${ROOT_DIR}/bash4llm")
elif [ -x "./bin/bash4llm" ]; then
  B4L_CMD=(./bin/bash4llm)
elif [ -f "./bin/bash4llm" ]; then
  B4L_CMD=(bash ./bin/bash4llm)
elif [ -x "./bash4llm" ]; then
  B4L_CMD=(./bash4llm)
elif [ -f "./bash4llm" ]; then
  B4L_CMD=(bash ./bash4llm)
elif command -v bash4llm >/dev/null 2>&1; then
  B4L_CMD=("$(command -v bash4llm)")
else
  echo "FAIL: bash4llm non trovato. Assicurati che ./bin/bash4llm o ./bash4llm esistano o che bash4llm sia nel PATH."
  exit 2
fi

JSON_FILE="${ROOT_DIR}/tests/good.json"
if [ ! -f "$JSON_FILE" ] && [ -f "tests/good.json" ]; then
  JSON_FILE="tests/good.json"
fi
if [ ! -f "$JSON_FILE" ]; then
  echo "FAIL: tests/good.json non trovato nel repository."
  exit 2
fi

if ! command -v jq >/dev/null 2>&1; then
  echo "FAIL: jq non installato. Installare jq nel runner CI."
  exit 2
fi

if ! LC_ALL=C jq -n -e --rawfile _k /dev/null '$_k == ""' >/dev/null 2>&1; then
  echo "FAIL: jq >= 1.6 con supporto --rawfile richiesto."
  exit 2
fi

if ! jq -e '
  type == "object" and
  (.model | type == "string" and length > 0) and
  (.stream | type == "boolean") and
  (.temperature | type == "number" and . >= 0) and
  (.max_tokens | type == "number" and . > 0 and floor == .) and
  (.messages | type == "array" and length > 0)
' "$JSON_FILE" >/dev/null 2>&1; then
  echo "FAIL: $JSON_FILE non contiene un oggetto JSON di test valido."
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

# Allocate isolated canonical work directory outside /tmp, $PREFIX/tmp, UNC and WSL Tier-2 mounts
WORK_BASE=""
for cand in "${RUNNER_TEMP:-}" "${HOME:-}" "${PWD:-}"; do
  [ -n "$cand" ] && [ -d "$cand" ] && [ -w "$cand" ] && [ -x "$cand" ] || continue
  case "$_uname_s" in
    *CYGWIN*)
      case "$cand" in
        //[!/]*) continue ;;
      esac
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
    case "${canon%/}" in
      "${_pfx%/}/tmp"|"${_pfx%/}/tmp"/*) continue ;;
    esac
  fi
  if _is_wsl_non_tier1 "$canon"; then
    continue
  fi
  WORK_BASE="${canon%/}"
  break
done

if [ -z "$WORK_BASE" ]; then
  echo "FAIL: nessuna directory base canonica valida disponibile per il workspace di test."
  exit 2
fi

TEST_WORK="$( ( umask 077; mktemp -d "${WORK_BASE}/.b4l-smoke.XXXXXX" ) )"
B4L_DIR="${TEST_WORK}/bash4llm.d"
FAKE_HOME="${TEST_WORK}/fake-home"
DRY_LOG="${TEST_WORK}/smoke-dry.log"
STUB_BIN="${TEST_WORK}/stub-bin"
CURL_SENTINEL="${TEST_WORK}/curl-invoked.sentinel"
CURL_STUB_ACTIVE=0
mkdir -p "$B4L_DIR" "$FAKE_HOME" "$STUB_BIN"
chmod 700 "$TEST_WORK" "$B4L_DIR" "$FAKE_HOME" "$STUB_BIN"

trap 'if [ -n "${TEST_WORK:-}" ] && [ ! -L "$TEST_WORK" ] && [ -d "$TEST_WORK" ]; then rm -rf -- "$TEST_WORK" 2>/dev/null || true; fi' EXIT
trap 'if [ -n "${TEST_WORK:-}" ] && [ ! -L "$TEST_WORK" ] && [ -d "$TEST_WORK" ]; then rm -rf -- "$TEST_WORK" 2>/dev/null || true; fi; exit 130' INT
trap 'if [ -n "${TEST_WORK:-}" ] && [ ! -L "$TEST_WORK" ] && [ -d "$TEST_WORK" ]; then rm -rf -- "$TEST_WORK" 2>/dev/null || true; fi; exit 143' TERM

_probe_sh="${STUB_BIN}/probe-exec"
printf '#!/usr/bin/env bash\nexit 0\n' > "$_probe_sh"
chmod 700 "$_probe_sh"
if "$_probe_sh" >/dev/null 2>&1; then
  _sent_sq="${CURL_SENTINEL//\'/\'\\\'\'}"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> '\''%s'\''\nexit 99\n' "$_sent_sq" > "${STUB_BIN}/curl"
  chmod 700 "${STUB_BIN}/curl"
  CURL_STUB_ACTIVE=1
fi
rm -f -- "$_probe_sh"

EXP_MODEL="$(jq -r '.model' "$JSON_FILE")"
EXP_STREAM="$(jq -r '.stream' "$JSON_FILE")"
EXP_TEMP="$(jq -r '.temperature' "$JSON_FILE")"
EXP_MAX="$(jq -r '.max_tokens' "$JSON_FILE")"
STREAM_FLAG="--no-stream"
[ "$EXP_STREAM" = "true" ] && STREAM_FLAG="--stream"

# Run bash4llm --dry-run in isolated env; Core v2.9.0.0 reads messages from JSON_INPUT
# and stream/temperature/max_tokens from CLI/env/defaults.
set +e
(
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
  export HOME="$FAKE_HOME"
  export BASH4LLM_DIR="$B4L_DIR"
  export BASH4LLM_VAULT_ENABLED=0
  export BASH4LLM_SESSION_ENGINE=off
  export BASH4LLM_SKIP_NETWORK=1
  export JSON_DIAGNOSTICS=0
  export QUIET=0
  export DEBUG=1
  export DEBUG_PRESERVE=1
  if [ "$CURL_STUB_ACTIVE" -eq 1 ]; then
    export PATH="${STUB_BIN}:${PATH}"
  fi
  exec "${B4L_CMD[@]}" --no-color -m "$EXP_MODEL" "$STREAM_FLAG" --temperature "$EXP_TEMP" --max "$EXP_MAX" --dry-run --json-input - < "$JSON_FILE"
) >"$DRY_LOG" 2>&1
DRY_EXIT=$?
set -e

if [ "$DRY_EXIT" -ne 0 ]; then
  echo "FAIL: --dry-run ha restituito exit code $DRY_EXIT"
  if [ -s "$DRY_LOG" ]; then
    echo "Output (raw):"
    sed -n '1,200p' "$DRY_LOG"
  else
    echo "Output vuoto."
  fi
  exit 1
fi

if [ ! -s "$DRY_LOG" ]; then
  echo "FAIL: --dry-run non ha prodotto output"
  exit 1
fi

# 1. Validate redacted payload summary emitted by Core (DEBUG=1)
SUMMARY_JSON="$(awk 'match($0, /summary=\{[^}]*\}/) { s = substr($0, RSTART + 8, RLENGTH - 8) } END { print s }' "$DRY_LOG" || true)"
if [ -z "$SUMMARY_JSON" ]; then
  echo "FAIL: nessun riepilogo payload JSON (summary=...) trovato nell'output di --dry-run"
  sed -n '1,200p' "$DRY_LOG"
  exit 1
fi

if ! printf '%s' "$SUMMARY_JSON" | jq -e --slurpfile exp "$JSON_FILE" '
  .model == $exp[0].model and
  .stream == $exp[0].stream and
  .temperature == $exp[0].temperature and
  .max_tokens == $exp[0].max_tokens and
  .messages_count == ($exp[0].messages | length) and
  .roles == ($exp[0].messages | map(.role)) and
  .content_chars == ($exp[0].messages | map(.content | length))
' >/dev/null 2>&1; then
  echo "FAIL: summary JSON non valido o incoerente con $JSON_FILE"
  printf '%s\n' "$SUMMARY_JSON"
  exit 1
fi

# 2. Decode (if .b64) and validate actual staged payload JSON preserved inside isolated $B4L_DIR/tmp/
PAYLOAD_PATH="$(awk 'match($0, /Payload: .*$/) { p = substr($0, RSTART + 9); sub(/\r$/, "", p) } END { print p }' "$DRY_LOG" || true)"
if [ -z "$PAYLOAD_PATH" ] || [ -L "$PAYLOAD_PATH" ] || [ ! -f "$PAYLOAD_PATH" ]; then
  echo "FAIL: file payload generato non trovato o non regolare (${PAYLOAD_PATH:-<vuoto>})"
  sed -n '1,200p' "$DRY_LOG"
  exit 1
fi

case "$PAYLOAD_PATH" in
  "${B4L_DIR}/tmp/"*) ;;
  *)
    echo "FAIL: file payload fuori dal perimetro isolato ${B4L_DIR}/tmp/: $PAYLOAD_PATH"
    exit 1
    ;;
esac

DECODED_PAYLOAD="${TEST_WORK}/decoded-payload.json"
if [[ "$PAYLOAD_PATH" == *.b64 ]]; then
  if ! base64 -d < "$PAYLOAD_PATH" > "$DECODED_PAYLOAD" 2>/dev/null; then
    if ! base64 -D < "$PAYLOAD_PATH" > "$DECODED_PAYLOAD" 2>/dev/null; then
      if command -v openssl >/dev/null 2>&1 && ( LC_ALL=C fold -w 64 < "$PAYLOAD_PATH" && printf '\n' ) | openssl enc -base64 -d > "$DECODED_PAYLOAD" 2>/dev/null; then
        :
      else
        echo "FAIL: impossibile decodificare payload Base64 ($PAYLOAD_PATH)"
        exit 1
      fi
    fi
  fi
else
  cat -- "$PAYLOAD_PATH" > "$DECODED_PAYLOAD"
fi

if ! jq -e --slurpfile exp "$JSON_FILE" '
  .model == $exp[0].model and
  .stream == $exp[0].stream and
  .temperature == $exp[0].temperature and
  .max_tokens == $exp[0].max_tokens and
  .messages == $exp[0].messages
' "$DECODED_PAYLOAD" >/dev/null 2>&1; then
  echo "FAIL: payload JSON generato non valido o non conforme a $JSON_FILE"
  sed -n '1,200p' "$DECODED_PAYLOAD"
  exit 1
fi

if [ -n "$(find "$FAKE_HOME" -mindepth 1 -print 2>/dev/null || true)" ]; then
  echo "FAIL: bash4llm ha scritto dentro HOME isolata ($FAKE_HOME)"
  exit 1
fi

if [ "$CURL_STUB_ACTIVE" -eq 1 ]; then
  if [ -e "$CURL_SENTINEL" ]; then
    echo "FAIL: rilevata invocazione inattesa di curl durante --dry-run offline"
    exit 1
  fi
  echo "OK: --dry-run ha validato summary + payload completo (HOME isolata, 0 invocazioni curl)"
else
  echo "OK: --dry-run ha validato summary + payload completo (HOME isolata)"
  echo "SKIP: verifica runtime stub curl saltata (filesystem temporaneo non eseguibile)"
fi
exit 0
