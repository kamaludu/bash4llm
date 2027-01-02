#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# =============================================================================
# Bash4LLM⁺ — Bash-first wrapper for the LLM
# File: extras/providers/huggingface.sh
# Component: Provider Hugging Face Adapter (P-NEUTRAL / API v1)
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# =============================================================================
# Purpose: Hardened adapter for Hugging Face Serverless Router & Dedicated Endpoints.
# Invariants: Strict D1 URL validation, hf_endpoints symlink/mode checks, no secrets in argv.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
fi

BASH4LLM_PROVIDER_API_VERSION=1

# -----------------------------------------------------------------------------
# 1. buildpayload_huggingface
# Builds OpenAI Chat Completions payload (router) or legacy text-generation payload
# -----------------------------------------------------------------------------
buildpayload_huggingface() {
  local hf_file="${BASH4LLM_CONFIG_DIR%/}/providers/hf_endpoints"
  local _url_rc=0 endpoint_url="" is_openai=1
  local tmp_payload="" f_msgs="" cm_rc=0

  resolve_provider_url "huggingface" >/dev/null || _url_rc=$?
  if [ "$_url_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_url_rc" -eq 0 ] && [ -n "${BASH4LLM_PROVIDER_URL:-}" ]; then
    endpoint_url="${BASH4LLM_PROVIDER_URL}"
  elif [ -L "${BASH4LLM_CONFIG_DIR%/}/providers" ] || [ -L "$hf_file" ] || { [ -e "$hf_file" ] && [ ! -f "$hf_file" ]; }; then
    log_error "SEC" "Symbolic link or non-regular hf_endpoints path: $hf_file"
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ -f "$hf_file" ]; then
    if [ ! -r "$hf_file" ] || ! validate_path_security "$hf_file"; then
      log_error "SEC" "hf_endpoints failed security validation: $hf_file"
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    endpoint_url="$(B4L_MODEL="${MODEL:-}" LC_ALL=C _run_clean_env awk -F'|' '
      { sub(/\r$/, "") }
      /^[[:space:]]*($|#)/ { next }
      {
        m = $1; u = $2
        sub(/^[[:space:]]+/, "", m); sub(/[[:space:]]+$/, "", m)
        sub(/^[[:space:]]+/, "", u); sub(/[[:space:]]+$/, "", u)
        if (m == ENVIRON["B4L_MODEL"]) { print u; exit }
      }
    ' "$hf_file" 2>/dev/null || true)"
    if [ -n "$endpoint_url" ] && ! _validate_provider_url "$endpoint_url"; then
      log_error "SEC" "Rejected disallowed endpoint URL from hf_endpoints (D1)"
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
  fi

  if [ -n "$endpoint_url" ]; then
    local _ep_clean="${endpoint_url%%[?#]*}"
    _ep_clean="${_ep_clean%/}"
    if [[ "$_ep_clean" != */v1/chat/completions ]]; then
      is_openai=0
    fi
  fi

  if [ "$is_openai" -eq 1 ]; then
    _b4l_provider_build_payload_openai 1
    return $?
  fi

  # Legacy dedicated text-generation payload ({inputs, parameters})
  if type ensure_run_tmpdir >/dev/null 2>&1; then
    ensure_run_tmpdir || return "${BASH4LLM_ERR_TMP:-15}"
  fi
  if [ -z "${RUN_TMPDIR:-}" ] || [ ! -d "$RUN_TMPDIR" ]; then
    return "${BASH4LLM_ERR_TMP:-15}"
  fi

  if [[ ! "${TEMPERATURE:-}" =~ ^(0|[1-9][0-9]*)([.][0-9]+)?$ ]]; then
    log_error "ARGS" "Invalid TEMPERATURE value: ${TEMPERATURE:-}"
    return "${BASH4LLM_ERR_TMP:-15}"
  fi
  TURE="$TEMPERATURE"

  if [[ ! "${MAX_TOKENS:-}" =~ ^[1-9][0-9]{0,17}$ ]]; then
    log_error "ARGS" "Invalid MAX_TOKENS value: ${MAX_TOKENS:-}"
    return "${BASH4LLM_ERR_TMP:-15}"
  fi

  tmp_payload="$(_mktemp_in_dir "$RUN_TMPDIR" payload.hf.XXXXXX.json 2>/dev/null || _tmpf file "$RUN_TMPDIR" payload.hf)" || return "${BASH4LLM_ERR_TMP:-15}"
  f_msgs="$(_tmpf file "$RUN_TMPDIR" bp.hf.msgs 2>/dev/null)" || { rm -f -- "$tmp_payload" 2>/dev/null || true; return "${BASH4LLM_ERR_TMP:-15}"; }

  _b4l_provider_collect_messages "$f_msgs" || cm_rc=$?
  if [ "$cm_rc" -ne 0 ]; then
    rm -f -- "$tmp_payload" "$f_msgs" 2>/dev/null || true
    return "$cm_rc"
  fi

  if ! _run_clean_env jq -n \
       --arg temp "$TEMPERATURE" \
       --arg max_tok "$MAX_TOKENS" \
       --slurpfile _msgs "$f_msgs" '
       $_msgs[0] as $m |
       (if ($m | length) == 1 and ($m[0].role == "user") then
         ($m[0].content // "")
       else
         ($m | map(
           (if .role == "system" then "System: "
            elif .role == "assistant" then "Assistant: "
            else "User: " end) + (.content // "")
         ) | join("\n\n"))
       end) as $joined |
       {
         inputs: $joined,
         parameters: {
           max_new_tokens: ($max_tok | tonumber),
           temperature: ($temp | tonumber)
         }
       }
       ' > "$tmp_payload" 2>/dev/null; then
    log_error "PAYLOAD" "jq failed to construct legacy Hugging Face payload"
    rm -f -- "$tmp_payload" "$f_msgs" 2>/dev/null || true
    return "${BASH4LLM_ERR_TMP:-15}"
  fi
  rm -f -- "$f_msgs" 2>/dev/null || true

  _b4l_provider_finalize_payload "$tmp_payload" 1
}

# -----------------------------------------------------------------------------
# 2. call_api_huggingface (Synchronous HTTP call with legacy adapter)
# -----------------------------------------------------------------------------
call_api_huggingface() {
  local api_key="" _rk_rc=0 _url_rc=0 endpoint_url="" api_url="" _resp_jq=""
  local hf_file="${BASH4LLM_CONFIG_DIR%/}/providers/hf_endpoints"

  resolve_provider_url "huggingface" >/dev/null || _url_rc=$?
  if [ "$_url_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_url_rc" -eq 0 ] && [ -n "${BASH4LLM_PROVIDER_URL:-}" ]; then
    api_url="${BASH4LLM_PROVIDER_URL}"
  elif [ -L "${BASH4LLM_CONFIG_DIR%/}/providers" ] || [ -L "$hf_file" ] || { [ -e "$hf_file" ] && [ ! -f "$hf_file" ]; }; then
    log_error "SEC" "Symbolic link or non-regular hf_endpoints path: $hf_file"
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ -f "$hf_file" ]; then
    if [ ! -r "$hf_file" ] || ! validate_path_security "$hf_file"; then
      log_error "SEC" "hf_endpoints failed security validation: $hf_file"
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    endpoint_url="$(B4L_MODEL="${MODEL:-}" LC_ALL=C _run_clean_env awk -F'|' '
      { sub(/\r$/, "") }
      /^[[:space:]]*($|#)/ { next }
      {
        m = $1; u = $2
        sub(/^[[:space:]]+/, "", m); sub(/[[:space:]]+$/, "", m)
        sub(/^[[:space:]]+/, "", u); sub(/[[:space:]]+$/, "", u)
        if (m == ENVIRON["B4L_MODEL"]) { print u; exit }
      }
    ' "$hf_file" 2>/dev/null || true)"
    if [ -n "$endpoint_url" ]; then
      if ! _validate_provider_url "$endpoint_url"; then
        log_error "SEC" "Rejected disallowed endpoint URL from hf_endpoints (D1)"
        return "${BASH4LLM_ERR_SEC:-17}"
      fi
      api_url="${endpoint_url%/}"
    fi
  fi
  [ -n "$api_url" ] || api_url="https://router.huggingface.co/v1/chat/completions"

  if ! enforce_network_policy >/dev/null 2>&1; then
    _b4l_provider_call_sync "$api_url" "" ""
    return $?
  fi

  _b4l_provider_resolve_key "huggingface" api_key || _rk_rc=$?
  if [ "$_rk_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_rk_rc" -ne 0 ] || [ -z "$api_key" ]; then
    log_error "APIKEY" "HUGGINGFACE_API_KEY is not set."
    return "${BASH4LLM_ERR_NO_API_KEY:-10}"
  fi

  _resp_jq='
    if (type == "array") and (length > 0) and (.[0] | type == "object") and (.[0].generated_text | type == "string") then
      {
        id: "hf-legacy",
        object: "chat.completion",
        created: 0,
        model: "huggingface",
        choices: [{index: 0, message: {role: "assistant", content: .[0].generated_text}, finish_reason: "stop"}]
      }
    elif (type == "object") and (.error == null or .error == false) and (.generated_text | type == "string") and ((.choices | type) != "array") then
      {
        id: "hf-legacy",
        object: "chat.completion",
        created: 0,
        model: "huggingface",
        choices: [{index: 0, message: {role: "assistant", content: .generated_text}, finish_reason: "stop"}]
      }
    else . end
  '

  _b4l_provider_call_sync "$api_url" "$api_key" "$_resp_jq"
}

# -----------------------------------------------------------------------------
# 3. call_api_streaming_huggingface (Bounded SSE Mode A & Mode B via P-NEUTRAL)
# -----------------------------------------------------------------------------
call_api_streaming_huggingface() {
  local api_key="" _rk_rc=0 _url_rc=0 endpoint_url="" api_url=""
  local hf_file="${BASH4LLM_CONFIG_DIR%/}/providers/hf_endpoints"

  if { is_truthy "${VALIDATE_SML:-0}" || [ -n "${VALIDATE_REGEX:-}" ]; } && ! _has_head_c_bin; then
    log_error "TMP" "Mode B streaming validation (--stream with --validate-sml/--validate-regex) requires a 'head -c' compatible binary (head or ghead; on OpenBSD install coreutils)."
    return "${BASH4LLM_ERR_TMP:-15}"
  fi

  resolve_provider_url "huggingface" >/dev/null || _url_rc=$?
  if [ "$_url_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_url_rc" -eq 0 ] && [ -n "${BASH4LLM_PROVIDER_URL:-}" ]; then
    api_url="${BASH4LLM_PROVIDER_URL}"
  elif [ -L "${BASH4LLM_CONFIG_DIR%/}/providers" ] || [ -L "$hf_file" ] || { [ -e "$hf_file" ] && [ ! -f "$hf_file" ]; }; then
    log_error "SEC" "Symbolic link or non-regular hf_endpoints path: $hf_file"
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ -f "$hf_file" ]; then
    if [ ! -r "$hf_file" ] || ! validate_path_security "$hf_file"; then
      log_error "SEC" "hf_endpoints failed security validation: $hf_file"
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    endpoint_url="$(B4L_MODEL="${MODEL:-}" LC_ALL=C _run_clean_env awk -F'|' '
      { sub(/\r$/, "") }
      /^[[:space:]]*($|#)/ { next }
      {
        m = $1; u = $2
        sub(/^[[:space:]]+/, "", m); sub(/[[:space:]]+$/, "", m)
        sub(/^[[:space:]]+/, "", u); sub(/[[:space:]]+$/, "", u)
        if (m == ENVIRON["B4L_MODEL"]) { print u; exit }
      }
    ' "$hf_file" 2>/dev/null || true)"
    if [ -n "$endpoint_url" ]; then
      if ! _validate_provider_url "$endpoint_url"; then
        log_error "SEC" "Rejected disallowed endpoint URL from hf_endpoints (D1)"
        return "${BASH4LLM_ERR_SEC:-17}"
      fi
      api_url="${endpoint_url%/}"
    fi
  fi
  [ -n "$api_url" ] || api_url="https://router.huggingface.co/v1/chat/completions"

  if ! enforce_network_policy >/dev/null 2>&1; then
    _b4l_provider_call_streaming_openai "$api_url" ""
    return $?
  fi

  _b4l_provider_resolve_key "huggingface" api_key || _rk_rc=$?
  if [ "$_rk_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_rk_rc" -ne 0 ] || [ -z "$api_key" ]; then
    log_error "APIKEY" "HUGGINGFACE_API_KEY is not set."
    return "${BASH4LLM_ERR_NO_API_KEY:-10}"
  fi

  _b4l_provider_call_streaming_openai "$api_url" "$api_key"
}

# -----------------------------------------------------------------------------
# 4. refresh_models_huggingface (Seeds/reads local hf_endpoints safely)
# -----------------------------------------------------------------------------
refresh_models_huggingface() {
  local dest_file="${1:-${MODELS_FILE:-${BASH4LLM_MODELS_DIR:-}/huggingface.txt}}"
  local hf_file="${BASH4LLM_CONFIG_DIR%/}/providers/hf_endpoints"
  local hf_dir="" workdir="" tmpout="" _sm_rc=0

  if is_truthy "${DRY_RUN:-0}" || is_truthy "${BASH4LLM_SKIP_NETWORK:-0}"; then
    [ "${DEBUG:-0}" -eq 1 ] && log_info "DRYRUN" "DRY-RUN/SKIP_NETWORK: skipping refresh_models_huggingface disk update"
    return 0
  fi

  hf_dir="$(dirname -- "$hf_file")"
  if [ -L "$hf_dir" ] || [ -L "$hf_file" ] || { [ -e "$hf_file" ] && [ ! -f "$hf_file" ]; } || ! _verify_path_no_symlinks "$hf_file" 1; then
    log_error "SEC" "Symbolic link, unverifiable, or non-regular hf_endpoints path: $hf_file"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi

  if [ ! -f "$hf_file" ] || [ ! -s "$hf_file" ]; then
    safe_mkdir "$hf_dir" 700 || return $?
    atomic_write "$hf_file" 10 <<'EOF_HF_SEED' || return "${BASH4LLM_ERR_TMP:-15}"
# Hugging Face Endpoints Mapping (Format: <model_id>|<endpoint_url>)
meta-llama/Llama-3.3-70B-Instruct|https://router.huggingface.co/v1/chat/completions
meta-llama/Llama-3.1-8B-Instruct|https://router.huggingface.co/v1/chat/completions
deepseek-ai/DeepSeek-R1|https://router.huggingface.co/v1/chat/completions
Qwen/Qwen2.5-72B-Instruct|https://router.huggingface.co/v1/chat/completions
mistralai/Mistral-7B-Instruct-v0.3|https://router.huggingface.co/v1/chat/completions
microsoft/Phi-3.5-mini-instruct|https://router.huggingface.co/v1/chat/completions
EOF_HF_SEED
  elif [ ! -r "$hf_file" ] || ! validate_path_security "$hf_file"; then
    log_error "SEC" "hf_endpoints failed security validation: $hf_file"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi

  ensure_run_tmpdir || return "${BASH4LLM_ERR_TMP:-15}"
  workdir="${RUN_TMPDIR:-}"
  [ -n "$workdir" ] || return "${BASH4LLM_ERR_TMP:-15}"
  tmpout="$(_tmpf file "$workdir" hf-models 2>/dev/null)" || return "${BASH4LLM_ERR_TMP:-15}"

  LC_ALL=C _run_clean_env awk -F'|' -v M="${MAX_MODELS:-200}" '
    { sub(/\r$/, "") }
    /^[[:space:]]*($|#)/ { next }
    {
      m = $1
      sub(/^[[:space:]]+/, "", m); sub(/[[:space:]]+$/, "", m)
      if (m ~ /^[A-Za-z0-9._\/:@-]+$/ && index(m, "..") == 0 && !seen[m]++) {
        if (++n <= M) print m
      }
    }
  ' "$hf_file" | sort -u > "$tmpout" 2>/dev/null || true

  if [ ! -s "$tmpout" ]; then
    rm -f -- "$tmpout" 2>/dev/null || true
    log_error "MODELREFRESH" "No valid Hugging Face models found in $hf_file"
    return "${BASH4LLM_ERR_API:-16}"
  fi

  _b4l_provider_save_models "$tmpout" "$dest_file" || _sm_rc=$?
  rm -f -- "$tmpout" 2>/dev/null || true
  return "$_sm_rc"
}

# -----------------------------------------------------------------------------
# 5. validate_model_huggingface
# -----------------------------------------------------------------------------
validate_model_huggingface() {
  validate_model_core "${1:-}"
}

# -----------------------------------------------------------------------------
# 6. auto_select_model_huggingface
# -----------------------------------------------------------------------------
auto_select_model_huggingface() {
  _b4l_provider_auto_select_model "huggingface" "${MODELS_FILE:-}"
}

# -----------------------------------------------------------------------------
# 7. validate_key_huggingface
# -----------------------------------------------------------------------------
validate_key_huggingface() {
  local key="${1:-}" api_url="https://huggingface.co/api/whoami-v2"
  [ -n "$key" ] || return 1
  if [ -n "${HUGGINGFACE_WHOAMI_URL:-}" ]; then
    if ! _validate_provider_url "$HUGGINGFACE_WHOAMI_URL"; then
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    api_url="$HUGGINGFACE_WHOAMI_URL"
  fi
  _b4l_provider_validate_key "$api_url" "$key"
}

# -----------------------------------------------------------------------------
# 8. normalize_model_huggingface
# -----------------------------------------------------------------------------
normalize_model_huggingface() {
  local name="${1:-}"
  name="${name%$'\015'}"
  name="${name#models/}"
  printf '%s' "$name"
}

# =============================================================================
# INTERACTIVE SOURCING HELPERS (intentionally blocked by Core CLI whitelist)
# =============================================================================
hf_list_endpoints() {
  local cfg_dir="${BASH4LLM_CONFIG_DIR:-./bash4llm.d/config}"
  local hf_file="${cfg_dir%/}/providers/hf_endpoints"
  local i=0 model="" url=""

  if [ -L "${cfg_dir%/}/providers" ] || [ -L "$hf_file" ] || { [ -e "$hf_file" ] && [ ! -f "$hf_file" ]; }; then
    printf 'hf_list_endpoints: ERROR: Unsafe symlink or non-regular file: %s\n' "$hf_file" >&2
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ ! -f "$hf_file" ] || [ ! -s "$hf_file" ]; then
    printf 'No Hugging Face endpoints registered (file: %s)\n' "$hf_file" >&2
    return 0
  fi

  printf 'Configured Hugging Face Endpoints (%s):\n' "$hf_file"
  while IFS='|' read -r model url _ || [ -n "$model" ]; do
    model="${model%$'\015'}"
    url="${url%$'\015'}"
    [ -z "$model" ] && continue
    [[ "$model" == "#"* ]] && continue
    i=$((i + 1))
    printf '  %d) %s -> %s\n' "$i" "$model" "$url"
  done < "$hf_file"
  return 0
}

hf_add_endpoint() {
  local model="${1:-}" url="${2:-}"
  local cfg_dir="${BASH4LLM_CONFIG_DIR:-./bash4llm.d/config}"
  local hf_dir="${cfg_dir%/}/providers"
  local hf_file="${hf_dir}/hf_endpoints"
  local tmp_file=""

  case "${DRY_RUN:-0}" in
    1|true|TRUE|True|yes|YES|Yes)
      printf 'hf_add_endpoint: ERROR: Cannot modify hf_endpoints in DRY_RUN mode.\n' >&2
      return "${BASH4LLM_ERR_TMP:-15}"
      ;;
  esac
  if [ -z "$model" ] || [ -z "$url" ]; then
    printf 'Usage: hf_add_endpoint "<model_id>" "<endpoint_url>"\n' >&2
    return 1
  fi
  case "${model}${url}" in
    *\|*|*[[:cntrl:]]*|*[[:space:]]*)
      printf 'hf_add_endpoint: ERROR: Disallowed delimiter, whitespace, or control character.\n' >&2
      return "${BASH4LLM_ERR_SEC:-17}"
      ;;
  esac
  if [[ ! "$model" =~ ^[a-zA-Z0-9._/:+@=-]+$ ]] || [[ "/${model}/" == */../* ]]; then
    printf 'hf_add_endpoint: ERROR: Invalid model identifier: %s\n' "$model" >&2
    return 1
  fi
  if type _validate_provider_url >/dev/null 2>&1; then
    if ! _validate_provider_url "$url"; then
      printf 'hf_add_endpoint: ERROR: Disallowed endpoint URL (D1): %s\n' "$url" >&2
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
  else
    case "$url" in
      https://*@*|https://*%*) printf 'hf_add_endpoint: ERROR: Userinfo/percent not allowed in URL.\n' >&2; return "${BASH4LLM_ERR_SEC:-17}" ;;
      https://?*) ;;
      *) printf 'hf_add_endpoint: ERROR: Endpoint URL must start with https://\n' >&2; return 1 ;;
    esac
  fi

  if [ -L "$hf_dir" ] || [ -L "$hf_file" ] || { [ -e "$hf_file" ] && [ ! -f "$hf_file" ]; }; then
    printf 'hf_add_endpoint: ERROR: Unsafe symlink or non-regular path: %s\n' "$hf_file" >&2
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ -f "$hf_file" ] && type validate_path_security >/dev/null 2>&1 && ! validate_path_security "$hf_file"; then
    printf 'hf_add_endpoint: ERROR: hf_endpoints failed path security validation: %s\n' "$hf_file" >&2
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ ! -d "$hf_dir" ]; then
    ( umask 077; mkdir -p -- "$hf_dir" ) 2>/dev/null || return "${BASH4LLM_ERR_TMP:-15}"
    chmod 700 "$hf_dir" 2>/dev/null || return "${BASH4LLM_ERR_TMP:-15}"
  fi
  tmp_file="$( ( umask 077; mktemp "${hf_dir}/.hf-ep.XXXXXX" ) 2>/dev/null || true )"
  [ -n "$tmp_file" ] && [ ! -L "$tmp_file" ] && [ -f "$tmp_file" ] || return "${BASH4LLM_ERR_TMP:-15}"

  if [ -f "$hf_file" ]; then
    B4L_MODEL="$model" LC_ALL=C awk -F'|' '$1 != ENVIRON["B4L_MODEL"] { print }' "$hf_file" > "$tmp_file" 2>/dev/null || { rm -f -- "$tmp_file" 2>/dev/null || true; return 1; }
  fi
  printf '%s|%s\n' "$model" "$url" >> "$tmp_file" || { rm -f -- "$tmp_file" 2>/dev/null || true; return 1; }
  chmod 600 "$tmp_file" 2>/dev/null || { rm -f -- "$tmp_file" 2>/dev/null || true; return 1; }

  if type atomic_write >/dev/null 2>&1; then
    atomic_write "$hf_file" 10 < "$tmp_file" || { rm -f -- "$tmp_file" 2>/dev/null || true; return 1; }
    rm -f -- "$tmp_file" 2>/dev/null || true
  else
    [ ! -L "$hf_file" ] || { rm -f -- "$tmp_file" 2>/dev/null || true; return "${BASH4LLM_ERR_SEC:-17}"; }
    mv -f -- "$tmp_file" "$hf_file" 2>/dev/null || { rm -f -- "$tmp_file" 2>/dev/null || true; return 1; }
  fi

  printf 'Endpoint registered: %s -> %s\n' "$model" "$url"
  return 0
}

hf_remove_endpoint() {
  local model="${1:-}"
  local cfg_dir="${BASH4LLM_CONFIG_DIR:-./bash4llm.d/config}"
  local hf_dir="${cfg_dir%/}/providers"
  local hf_file="${hf_dir}/hf_endpoints"
  local tmp_file=""

  case "${DRY_RUN:-0}" in
    1|true|TRUE|True|yes|YES|Yes)
      printf 'hf_remove_endpoint: ERROR: Cannot modify hf_endpoints in DRY_RUN mode.\n' >&2
      return "${BASH4LLM_ERR_TMP:-15}"
      ;;
  esac
  if [ -z "$model" ]; then
    printf 'Usage: hf_remove_endpoint "<model_id>"\n' >&2
    return 1
  fi
  case "$model" in
    *\|*|*[[:cntrl:]]*)
      printf 'hf_remove_endpoint: ERROR: Disallowed delimiter or control character.\n' >&2
      return "${BASH4LLM_ERR_SEC:-17}"
      ;;
  esac
  if [ -L "$hf_dir" ] || [ -L "$hf_file" ] || { [ -e "$hf_file" ] && [ ! -f "$hf_file" ]; }; then
    printf 'hf_remove_endpoint: ERROR: Unsafe symlink or non-regular path: %s\n' "$hf_file" >&2
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ -f "$hf_file" ] && type validate_path_security >/dev/null 2>&1 && ! validate_path_security "$hf_file"; then
    printf 'hf_remove_endpoint: ERROR: hf_endpoints failed path security validation: %s\n' "$hf_file" >&2
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ ! -f "$hf_file" ]; then
    printf 'hf_remove_endpoint: ERROR: Configuration file not found: %s\n' "$hf_file" >&2
    return 1
  fi
  if ! B4L_MODEL="$model" LC_ALL=C awk -F'|' '$1 == ENVIRON["B4L_MODEL"] { found=1 } END { exit !found }' "$hf_file" 2>/dev/null; then
    printf 'hf_remove_endpoint: Model "%s" not found in %s\n' "$model" "$hf_file" >&2
    return 1
  fi

  tmp_file="$( ( umask 077; mktemp "${hf_dir}/.hf-ep.XXXXXX" ) 2>/dev/null || true )"
  [ -n "$tmp_file" ] && [ ! -L "$tmp_file" ] && [ -f "$tmp_file" ] || return "${BASH4LLM_ERR_TMP:-15}"

  B4L_MODEL="$model" LC_ALL=C awk -F'|' '$1 != ENVIRON["B4L_MODEL"] { print }' "$hf_file" > "$tmp_file" 2>/dev/null || { rm -f -- "$tmp_file" 2>/dev/null || true; return 1; }
  chmod 600 "$tmp_file" 2>/dev/null || { rm -f -- "$tmp_file" 2>/dev/null || true; return 1; }

  if type atomic_write >/dev/null 2>&1; then
    atomic_write "$hf_file" 10 < "$tmp_file" || { rm -f -- "$tmp_file" 2>/dev/null || true; return 1; }
    rm -f -- "$tmp_file" 2>/dev/null || true
  else
    [ ! -L "$hf_file" ] || { rm -f -- "$tmp_file" 2>/dev/null || true; return "${BASH4LLM_ERR_SEC:-17}"; }
    mv -f -- "$tmp_file" "$hf_file" 2>/dev/null || { rm -f -- "$tmp_file" 2>/dev/null || true; return 1; }
  fi

  printf 'Endpoint removed for model: %s\n' "$model"
  return 0
}
