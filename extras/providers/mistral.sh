#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# =============================================================================
# Bash4LLM⁺ — Bash-first wrapper for the LLM
# File: extras/providers/mistral.sh
# Component: Provider Mistral Adapter (P-NEUTRAL / API v1)
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# =============================================================================
# Purpose: Thin hardened adapter for Mistral AI OpenAI-compatible APIs.
# Invariants: Zero unwhitelisted helpers, strict D1 URL validation, no secrets in argv.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
fi

BASH4LLM_PROVIDER_API_VERSION=1

# -----------------------------------------------------------------------------
# 1. buildpayload_mistral
# -----------------------------------------------------------------------------
buildpayload_mistral() {
  _b4l_provider_build_payload_openai 1
}

# -----------------------------------------------------------------------------
# 2. call_api_mistral (Synchronous HTTP call)
# -----------------------------------------------------------------------------
call_api_mistral() {
  local api_key="" _rk_rc=0 _url_rc=0 api_url=""

  resolve_provider_url "mistral" >/dev/null || _url_rc=$?
  if [ "$_url_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_url_rc" -eq 0 ] && [ -n "${BASH4LLM_PROVIDER_URL:-}" ]; then
    api_url="${BASH4LLM_PROVIDER_URL}"
  elif [ -n "${MISTRAL_API_URL:-}" ]; then
    if ! _validate_provider_url "$MISTRAL_API_URL"; then
      log_error "SEC" "Rejected disallowed provider URL from MISTRAL_API_URL (D1)"
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    api_url="$MISTRAL_API_URL"
  else
    api_url="https://api.mistral.ai/v1/chat/completions"
  fi

  if ! enforce_network_policy >/dev/null 2>&1; then
    _b4l_provider_call_sync "$api_url" "" ""
    return $?
  fi

  _b4l_provider_resolve_key "mistral" api_key || _rk_rc=$?
  if [ "$_rk_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_rk_rc" -ne 0 ] || [ -z "$api_key" ]; then
    log_error "APIKEY" "MISTRAL_API_KEY is not set."
    return "${BASH4LLM_ERR_NO_API_KEY:-10}"
  fi

  _b4l_provider_call_sync "$api_url" "$api_key" ""
}

# -----------------------------------------------------------------------------
# 3. call_api_streaming_mistral (Bounded SSE Mode A & Mode B via P-NEUTRAL)
# -----------------------------------------------------------------------------
call_api_streaming_mistral() {
  local api_key="" _rk_rc=0 _url_rc=0 api_url=""

  if { is_truthy "${VALIDATE_SML:-0}" || [ -n "${VALIDATE_REGEX:-}" ]; } && ! _has_head_c_bin; then
    log_error "TMP" "Mode B streaming validation (--stream with --validate-sml/--validate-regex) requires a 'head -c' compatible binary (head or ghead; on OpenBSD install coreutils)."
    return "${BASH4LLM_ERR_TMP:-15}"
  fi

  resolve_provider_url "mistral" >/dev/null || _url_rc=$?
  if [ "$_url_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_url_rc" -eq 0 ] && [ -n "${BASH4LLM_PROVIDER_URL:-}" ]; then
    api_url="${BASH4LLM_PROVIDER_URL}"
  elif [ -n "${MISTRAL_API_URL:-}" ]; then
    if ! _validate_provider_url "$MISTRAL_API_URL"; then
      log_error "SEC" "Rejected disallowed provider URL from MISTRAL_API_URL (D1)"
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    api_url="$MISTRAL_API_URL"
  else
    api_url="https://api.mistral.ai/v1/chat/completions"
  fi

  if ! enforce_network_policy >/dev/null 2>&1; then
    _b4l_provider_call_streaming_openai "$api_url" ""
    return $?
  fi

  _b4l_provider_resolve_key "mistral" api_key || _rk_rc=$?
  if [ "$_rk_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_rk_rc" -ne 0 ] || [ -z "$api_key" ]; then
    log_error "APIKEY" "MISTRAL_API_KEY is not set."
    return "${BASH4LLM_ERR_NO_API_KEY:-10}"
  fi

  _b4l_provider_call_streaming_openai "$api_url" "$api_key"
}

# -----------------------------------------------------------------------------
# 4. refresh_models_mistral
# -----------------------------------------------------------------------------
refresh_models_mistral() {
  local dest_file="${1:-${MODELS_FILE:-${BASH4LLM_MODELS_DIR:-}/mistral.txt}}"
  local api_key="" _rk_rc=0 _url_rc=0 _fr_rc=0 _sm_rc=0
  local chat_url="" clean_url="" base_url="" api_url="" workdir="" tmpd="" out="" errf="" tmp_parsed="" tmp_trim=""

  if ! enforce_network_policy >/dev/null 2>&1; then
    if is_truthy "${DRY_RUN:-0}" || is_truthy "${BASH4LLM_SKIP_NETWORK:-0}"; then
      [ "${DEBUG:-0}" -eq 1 ] && log_info "DRYRUN" "DRY-RUN/SKIP_NETWORK: skipping refresh_models_mistral HTTP call"
      return 0
    fi
    log_error "NETWORK" "Network calls disabled; aborting model refresh."
    return "${BASH4LLM_ERR_CURL_FAILED:-12}"
  fi

  _b4l_provider_resolve_key "mistral" api_key || _rk_rc=$?
  if [ "$_rk_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_rk_rc" -ne 0 ] || [ -z "$api_key" ]; then
    log_error "APIKEY" "MISTRAL_API_KEY is required to refresh models."
    return "${BASH4LLM_ERR_NO_API_KEY:-10}"
  fi

  if [ -n "${MISTRAL_MODELS_URL:-}" ]; then
    if ! _validate_provider_url "$MISTRAL_MODELS_URL"; then
      log_error "SEC" "Rejected disallowed models URL from MISTRAL_MODELS_URL (D1)"
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    api_url="$MISTRAL_MODELS_URL"
  else
    resolve_provider_url "mistral" >/dev/null || _url_rc=$?
    if [ "$_url_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
      return "${BASH4LLM_ERR_SEC:-17}"
    elif [ "$_url_rc" -eq 0 ] && [ -n "${BASH4LLM_PROVIDER_URL:-}" ]; then
      chat_url="${BASH4LLM_PROVIDER_URL}"
    elif [ -n "${MISTRAL_API_URL:-}" ]; then
      if ! _validate_provider_url "$MISTRAL_API_URL"; then
        log_error "SEC" "Rejected disallowed provider URL from MISTRAL_API_URL (D1)"
        return "${BASH4LLM_ERR_SEC:-17}"
      fi
      chat_url="$MISTRAL_API_URL"
    else
      chat_url="https://api.mistral.ai/v1/chat/completions"
    fi
    clean_url="${chat_url%%[?#]*}"
    clean_url="${clean_url%/}"
    base_url="${clean_url%/chat/completions}"
    base_url="${base_url%/}"
    api_url="${base_url%/v1}/v1/models"
  fi
  if ! _validate_provider_url "$api_url"; then
    log_error "SEC" "Rejected disallowed Mistral models URL (D1)"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi

  ensure_run_tmpdir || return "${BASH4LLM_ERR_TMP:-15}"
  workdir="${RUN_TMPDIR:-}"
  [ -n "$workdir" ] || return "${BASH4LLM_ERR_TMP:-15}"
  tmpd="$( ( umask 077; mktemp -d "${workdir%/}/mistral-models.XXXXXX" ) )" || return "${BASH4LLM_ERR_TMP:-15}"
  out="$tmpd/models.json"
  errf="$tmpd/curl.err"

  _b4l_provider_fetch_json "$api_url" "$api_key" "$out" "$errf" || _fr_rc=$?
  if [ "$_fr_rc" -ne 0 ]; then
    rm -rf -- "$tmpd"
    return "$_fr_rc"
  fi

  tmp_parsed="$tmpd/parsed_models.txt"
  : > "$tmp_parsed"
  _run_clean_env jq -r '
    if (has("data") and (.data | type) == "array") then
      .data[]? | (.id // .name // empty)
    elif (type == "array") then
      .[]? | (.id // .name // empty)
    else
      empty
    end
  ' "$out" | awk 'NF{print}' | sed -E 's/^[[:space:]]+//;s/[[:space:]]+$//' | sort -u > "$tmp_parsed" 2>/dev/null || true

  tmp_trim="$tmpd/parsed_trimmed.txt"
  awk '{
    g=$0
    sub(/^models\//,"",g)
    if (g ~ /^[[:alnum:]._\/:-]+$/ && g != "." && index(g, "..") == 0) print g
  }' "$tmp_parsed" | awk -v M="${MAX_MODELS:-200}" 'NR<=M{print}' > "$tmp_trim" 2>/dev/null || true

  if [ ! -s "$tmp_trim" ]; then
    log_error "MODELREFRESH" "No valid Mistral models after normalization."
    rm -rf -- "$tmpd"
    return "${BASH4LLM_ERR_API:-16}"
  fi

  _b4l_provider_save_models "$tmp_trim" "$dest_file" || _sm_rc=$?
  rm -rf -- "$tmpd"
  return "$_sm_rc"
}

# -----------------------------------------------------------------------------
# 5. validate_model_mistral
# -----------------------------------------------------------------------------
validate_model_mistral() {
  validate_model_core "${1:-}"
}

# -----------------------------------------------------------------------------
# 6. auto_select_model_mistral
# -----------------------------------------------------------------------------
auto_select_model_mistral() {
  _b4l_provider_auto_select_model "mistral" "${MODELS_FILE:-}"
}

# -----------------------------------------------------------------------------
# 7. validate_key_mistral
# -----------------------------------------------------------------------------
validate_key_mistral() {
  local key="${1:-}" _url_rc=0 chat_url="" clean_url="" base_url="" api_url=""
  [ -n "$key" ] || return 1

  if [ -n "${MISTRAL_MODELS_URL:-}" ]; then
    if ! _validate_provider_url "$MISTRAL_MODELS_URL"; then
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    api_url="$MISTRAL_MODELS_URL"
  else
    resolve_provider_url "mistral" >/dev/null || _url_rc=$?
    if [ "$_url_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
      return "${BASH4LLM_ERR_SEC:-17}"
    elif [ "$_url_rc" -eq 0 ] && [ -n "${BASH4LLM_PROVIDER_URL:-}" ]; then
      chat_url="${BASH4LLM_PROVIDER_URL}"
    elif [ -n "${MISTRAL_API_URL:-}" ]; then
      if ! _validate_provider_url "$MISTRAL_API_URL"; then
        return "${BASH4LLM_ERR_SEC:-17}"
      fi
      chat_url="$MISTRAL_API_URL"
    else
      chat_url="https://api.mistral.ai/v1/chat/completions"
    fi
    clean_url="${chat_url%%[?#]*}"
    clean_url="${clean_url%/}"
    base_url="${clean_url%/chat/completions}"
    base_url="${base_url%/}"
    api_url="${base_url%/v1}/v1/models"
  fi
  if ! _validate_provider_url "$api_url"; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  _b4l_provider_validate_key "$api_url" "$key"
}

# -----------------------------------------------------------------------------
# 8. normalize_model_mistral
# -----------------------------------------------------------------------------
normalize_model_mistral() {
  local name="${1:-}"
  name="${name%$'\015'}"
  name="${name#models/}"
  printf '%s' "$name"
}
