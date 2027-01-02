#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# =============================================================================
# Bash4LLM⁺ — Bash-first wrapper for the LLM
# File: extras/providers/openrouter.sh
# Component: Provider OpenRouter Adapter (P-NEUTRAL / API v1)
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# =============================================================================
# Purpose: Thin hardened adapter for OpenRouter OpenAI-compatible APIs (free-first catalog).
# Invariants: Zero unwhitelisted helpers, strict D1 URL validation, no secrets in argv.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
fi

BASH4LLM_PROVIDER_API_VERSION=1

# -----------------------------------------------------------------------------
# 1. buildpayload_openrouter
# -----------------------------------------------------------------------------
buildpayload_openrouter() {
  if [ -n "${MODEL:-}" ] || [ -n "${BUILD_MESSAGES_FILE:-}" ]; then
    _b4l_provider_build_payload_openai 1
  else
    local MODEL="openrouter/free"
    _b4l_provider_build_payload_openai 1
  fi
}

# -----------------------------------------------------------------------------
# 2. call_api_openrouter (Synchronous HTTP call)
# -----------------------------------------------------------------------------
call_api_openrouter() {
  local api_key="" _rk_rc=0 _url_rc=0 api_url=""

  resolve_provider_url "openrouter" >/dev/null || _url_rc=$?
  if [ "$_url_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_url_rc" -eq 0 ] && [ -n "${BASH4LLM_PROVIDER_URL:-}" ]; then
    api_url="${BASH4LLM_PROVIDER_URL}"
  elif [ -n "${OPENROUTER_API_URL:-}" ]; then
    if ! _validate_provider_url "$OPENROUTER_API_URL"; then
      log_error "SEC" "Rejected disallowed provider URL from OPENROUTER_API_URL (D1)"
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    api_url="$OPENROUTER_API_URL"
  else
    api_url="https://openrouter.ai/api/v1/chat/completions"
  fi

  if ! enforce_network_policy >/dev/null 2>&1; then
    _b4l_provider_call_sync "$api_url" "" "" -- -H 'HTTP-Referer: https://github.com/kamaludu/bash4llm' -H 'X-Title: Bash4LLM+'
    return $?
  fi

  _b4l_provider_resolve_key "openrouter" api_key || _rk_rc=$?
  if [ "$_rk_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_rk_rc" -ne 0 ] || [ -z "$api_key" ]; then
    log_error "APIKEY" "OPENROUTER_API_KEY is not set."
    return "${BASH4LLM_ERR_NO_API_KEY:-10}"
  fi

  _b4l_provider_call_sync "$api_url" "$api_key" "" -- -H 'HTTP-Referer: https://github.com/kamaludu/bash4llm' -H 'X-Title: Bash4LLM+'
}

# -----------------------------------------------------------------------------
# 3. call_api_streaming_openrouter (Bounded SSE Mode A & Mode B via P-NEUTRAL)
# -----------------------------------------------------------------------------
call_api_streaming_openrouter() {
  local api_key="" _rk_rc=0 _url_rc=0 api_url=""

  if { is_truthy "${VALIDATE_SML:-0}" || [ -n "${VALIDATE_REGEX:-}" ]; } && ! _has_head_c_bin; then
    log_error "TMP" "Mode B streaming validation (--stream with --validate-sml/--validate-regex) requires a 'head -c' compatible binary (head or ghead; on OpenBSD install coreutils)."
    return "${BASH4LLM_ERR_TMP:-15}"
  fi

  resolve_provider_url "openrouter" >/dev/null || _url_rc=$?
  if [ "$_url_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_url_rc" -eq 0 ] && [ -n "${BASH4LLM_PROVIDER_URL:-}" ]; then
    api_url="${BASH4LLM_PROVIDER_URL}"
  elif [ -n "${OPENROUTER_API_URL:-}" ]; then
    if ! _validate_provider_url "$OPENROUTER_API_URL"; then
      log_error "SEC" "Rejected disallowed provider URL from OPENROUTER_API_URL (D1)"
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    api_url="$OPENROUTER_API_URL"
  else
    api_url="https://openrouter.ai/api/v1/chat/completions"
  fi

  if ! enforce_network_policy >/dev/null 2>&1; then
    _b4l_provider_call_streaming_openai "$api_url" "" -- -H 'HTTP-Referer: https://github.com/kamaludu/bash4llm' -H 'X-Title: Bash4LLM+'
    return $?
  fi

  _b4l_provider_resolve_key "openrouter" api_key || _rk_rc=$?
  if [ "$_rk_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_rk_rc" -ne 0 ] || [ -z "$api_key" ]; then
    log_error "APIKEY" "OPENROUTER_API_KEY is not set."
    return "${BASH4LLM_ERR_NO_API_KEY:-10}"
  fi

  _b4l_provider_call_streaming_openai "$api_url" "$api_key" -- -H 'HTTP-Referer: https://github.com/kamaludu/bash4llm' -H 'X-Title: Bash4LLM+'
}

# -----------------------------------------------------------------------------
# 4. refresh_models_openrouter (Prioritizes openrouter/free, :free, zero-cost)
# -----------------------------------------------------------------------------
refresh_models_openrouter() {
  local dest_file="${1:-${MODELS_FILE:-${BASH4LLM_MODELS_DIR:-}/openrouter.txt}}"
  local api_key="" _rk_rc=0 _url_rc=0 _fr_rc=0 _sm_rc=0
  local chat_url="" clean_url="" base_url="" api_url="" workdir="" tmpd="" out="" errf="" tmp_trim=""

  if ! enforce_network_policy >/dev/null 2>&1; then
    if is_truthy "${DRY_RUN:-0}" || is_truthy "${BASH4LLM_SKIP_NETWORK:-0}"; then
      [ "${DEBUG:-0}" -eq 1 ] && log_info "DRYRUN" "DRY-RUN/SKIP_NETWORK: skipping refresh_models_openrouter HTTP call"
      return 0
    fi
    log_error "NETWORK" "Network calls disabled; aborting model refresh."
    return "${BASH4LLM_ERR_CURL_FAILED:-12}"
  fi

  _b4l_provider_resolve_key "openrouter" api_key || _rk_rc=$?
  if [ "$_rk_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_rk_rc" -ne 0 ] || [ -z "$api_key" ]; then
    log_error "APIKEY" "OPENROUTER_API_KEY is required to refresh models."
    return "${BASH4LLM_ERR_NO_API_KEY:-10}"
  fi

  if [ -n "${OPENROUTER_MODELS_URL:-}" ]; then
    if ! _validate_provider_url "$OPENROUTER_MODELS_URL"; then
      log_error "SEC" "Rejected disallowed models URL from OPENROUTER_MODELS_URL (D1)"
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    api_url="$OPENROUTER_MODELS_URL"
  else
    resolve_provider_url "openrouter" >/dev/null || _url_rc=$?
    if [ "$_url_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
      return "${BASH4LLM_ERR_SEC:-17}"
    elif [ "$_url_rc" -eq 0 ] && [ -n "${BASH4LLM_PROVIDER_URL:-}" ]; then
      chat_url="${BASH4LLM_PROVIDER_URL}"
    elif [ -n "${OPENROUTER_API_URL:-}" ]; then
      if ! _validate_provider_url "$OPENROUTER_API_URL"; then
        log_error "SEC" "Rejected disallowed provider URL from OPENROUTER_API_URL (D1)"
        return "${BASH4LLM_ERR_SEC:-17}"
      fi
      chat_url="$OPENROUTER_API_URL"
    else
      chat_url="https://openrouter.ai/api/v1/chat/completions"
    fi
    clean_url="${chat_url%%[?#]*}"
    clean_url="${clean_url%/}"
    base_url="${clean_url%/chat/completions}"
    base_url="${base_url%/}"
    api_url="${base_url%/v1}/v1/models"
  fi
  if ! _validate_provider_url "$api_url"; then
    log_error "SEC" "Rejected disallowed OpenRouter models URL (D1)"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi

  ensure_run_tmpdir || return "${BASH4LLM_ERR_TMP:-15}"
  workdir="${RUN_TMPDIR:-}"
  [ -n "$workdir" ] || return "${BASH4LLM_ERR_TMP:-15}"
  tmpd="$( ( umask 077; mktemp -d "${workdir%/}/openrouter-models.XXXXXX" ) )" || return "${BASH4LLM_ERR_TMP:-15}"
  out="$tmpd/models.json"
  errf="$tmpd/curl.err"

  _b4l_provider_fetch_json "$api_url" "$api_key" "$out" "$errf" -- -H 'HTTP-Referer: https://github.com/kamaludu/bash4llm' -H 'X-Title: Bash4LLM+' || _fr_rc=$?
  if [ "$_fr_rc" -ne 0 ]; then
    rm -rf -- "$tmpd"
    return "$_fr_rc"
  fi

  tmp_trim="$tmpd/parsed_trimmed.txt"
  {
    printf 'openrouter/free\n'
    _run_clean_env jq -r '
      (if type == "object" and has("data") and (.data | type) == "array" then .data
       elif type == "array" then . else [] end) |
      .[] | select(type == "object" and (.id | type) == "string" and (.id | length > 0)) |
      select((.id | endswith(":free")) or ((.pricing | type) == "object" and (.pricing.prompt == "0" or .pricing.prompt == "0.0") and (.pricing.completion == "0" or .pricing.completion == "0.0"))) |
      .id
    ' "$out" 2>/dev/null
    _run_clean_env jq -r '
      (if type == "object" and has("data") and (.data | type) == "array" then .data
       elif type == "array" then . else [] end) |
      .[] | select(type == "object" and (.id | type) == "string" and (.id | length > 0)) |
      select((.id | endswith(":free") | not) and (((.pricing | type) != "object") or (.pricing.prompt != "0" and .pricing.prompt != "0.0") or (.pricing.completion != "0" and .pricing.completion != "0.0"))) |
      .id
    ' "$out" 2>/dev/null
  } | LC_ALL=C awk -v M="${MAX_MODELS:-200}" '
    {
      g = $0
      sub(/\r$/, "", g)
      sub(/^models\//, "", g)
      sub(/^[[:space:]]+/, "", g); sub(/[[:space:]]+$/, "", g)
      if (g ~ /^[[:alnum:]._\/:-]+$/ && index(g, "..") == 0 && !seen[g]++) {
        if (++n <= M) print g
      }
    }
  ' > "$tmp_trim" 2>/dev/null || true

  if [ ! -s "$tmp_trim" ]; then
    log_error "MODELREFRESH" "No valid OpenRouter models after normalization."
    rm -rf -- "$tmpd"
    return "${BASH4LLM_ERR_API:-16}"
  fi

  _b4l_provider_save_models "$tmp_trim" "$dest_file" || _sm_rc=$?
  rm -rf -- "$tmpd"
  return "$_sm_rc"
}

# -----------------------------------------------------------------------------
# 5. validate_model_openrouter
# -----------------------------------------------------------------------------
validate_model_openrouter() {
  local model="${1:-}"
  if [ "$model" = "openrouter/free" ] || [ "$model" = "openrouter/auto" ]; then
    return 0
  fi
  validate_model_core "$model"
}

# -----------------------------------------------------------------------------
# 6. auto_select_model_openrouter
# -----------------------------------------------------------------------------
auto_select_model_openrouter() {
  local file="${MODELS_FILE:-}" cfg_m="" norm=""
  if [ -n "$file" ] && { [ -L "$file" ] || { [ -e "$file" ] && [ ! -f "$file" ]; }; }; then
    log_error "SEC" "Symbolic link or non-regular models file rejected: $file"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  cfg_m="$(canonical_model_file "openrouter")"
  _check_config_file_safe "$cfg_m" || return "${BASH4LLM_ERR_SEC:-17}"
  if [ -f "$cfg_m" ] && [ -s "$cfg_m" ]; then
    norm="$(head -n1 "$cfg_m" 2>/dev/null || true)"
    norm="${norm%$'\015'}"
    norm="$(_normalize_model_name "$norm")"
    if [ -n "$norm" ] && is_supported_model "$norm"; then
      printf '%s' "$norm"
      return 0
    fi
  fi
  if [ -n "$file" ] && [ -f "$file" ] && [ -s "$file" ]; then
    if grep -x -F -q -- "openrouter/free" "$file" 2>/dev/null; then
      printf 'openrouter/free'
      return 0
    fi
    _b4l_provider_auto_select_model "openrouter" "$file"
    return $?
  fi
  printf 'openrouter/free'
  return 0
}

# -----------------------------------------------------------------------------
# 7. validate_key_openrouter
# -----------------------------------------------------------------------------
validate_key_openrouter() {
  local key="${1:-}" _url_rc=0 chat_url="" clean_url="" base_url="" api_url=""
  [ -n "$key" ] || return 1

  if [ -n "${OPENROUTER_AUTH_URL:-}" ]; then
    if ! _validate_provider_url "$OPENROUTER_AUTH_URL"; then
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    api_url="$OPENROUTER_AUTH_URL"
  else
    resolve_provider_url "openrouter" >/dev/null || _url_rc=$?
    if [ "$_url_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
      return "${BASH4LLM_ERR_SEC:-17}"
    elif [ "$_url_rc" -eq 0 ] && [ -n "${BASH4LLM_PROVIDER_URL:-}" ]; then
      chat_url="${BASH4LLM_PROVIDER_URL}"
    elif [ -n "${OPENROUTER_API_URL:-}" ]; then
      if ! _validate_provider_url "$OPENROUTER_API_URL"; then
        return "${BASH4LLM_ERR_SEC:-17}"
      fi
      chat_url="$OPENROUTER_API_URL"
    else
      chat_url="https://openrouter.ai/api/v1/chat/completions"
    fi
    clean_url="${chat_url%%[?#]*}"
    clean_url="${clean_url%/}"
    base_url="${clean_url%/chat/completions}"
    base_url="${base_url%/}"
    api_url="${base_url%/v1}/v1/key"
  fi
  if ! _validate_provider_url "$api_url"; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  _b4l_provider_validate_key "$api_url" "$key" -- -H 'HTTP-Referer: https://github.com/kamaludu/bash4llm' -H 'X-Title: Bash4LLM+'
}

# -----------------------------------------------------------------------------
# 8. normalize_model_openrouter
# -----------------------------------------------------------------------------
normalize_model_openrouter() {
  local name="${1:-}"
  name="${name%$'\015'}"
  name="${name#models/}"
  printf '%s' "$name"
}
