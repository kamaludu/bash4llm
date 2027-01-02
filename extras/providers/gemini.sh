#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# =============================================================================
# Bash4LLM⁺ — Bash-first wrapper for the LLM
# File: extras/providers/gemini.sh
# Component: Provider Gemini Adapter (P-NEUTRAL / API v1)
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# =============================================================================
# Purpose: Hardened adapter for Google Generative Language (Gemini) APIs.
# Invariants: Zero unwhitelisted helpers, strict URL/model validation, no secrets in argv.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
fi

BASH4LLM_PROVIDER_API_VERSION=1

# -----------------------------------------------------------------------------
# 1. buildpayload_gemini
# Transforms collected messages into Gemini-native generateContent JSON schema
# -----------------------------------------------------------------------------
buildpayload_gemini() {
  local tmp_payload="" f_msgs="" cm_rc=0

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

  tmp_payload="$(_mktemp_in_dir "$RUN_TMPDIR" payload.gemini.XXXXXX.json 2>/dev/null || _tmpf file "$RUN_TMPDIR" payload.gemini)" || return "${BASH4LLM_ERR_TMP:-15}"
  f_msgs="$(_tmpf file "$RUN_TMPDIR" bp.gemini.msgs 2>/dev/null)" || { rm -f -- "$tmp_payload" 2>/dev/null || true; return "${BASH4LLM_ERR_TMP:-15}"; }

  _b4l_provider_collect_messages "$f_msgs" || cm_rc=$?
  if [ "$cm_rc" -ne 0 ]; then
    rm -f -- "$tmp_payload" "$f_msgs" 2>/dev/null || true
    return "$cm_rc"
  fi

  if ! _run_clean_env jq -n \
       --arg temp "$TEMPERATURE" \
       --arg max_tok "$MAX_TOKENS" \
       --slurpfile _msgs "$f_msgs" '
       $_msgs[0] as $messages |
       (
         [$messages[] | select(.role == "system") | .content | select(type == "string") | gsub("^[[:space:]]+|[[:space:]]+$"; "") | select(length > 0)]
         | join("\n")
       ) as $sys_instruction |
       (
         [$messages[] | select(.role != "system") | {
           role: (if .role == "assistant" then "model" else "user" end),
           parts: [{text: (.content // "")}]
         }]
       ) as $contents |
       if ($contents | length) == 0 then
         error("empty_contents")
       else
         {
           contents: $contents,
           generationConfig: {
             temperature: ($temp | tonumber),
             maxOutputTokens: ($max_tok | tonumber)
           }
         } + (if ($sys_instruction | length) > 0 then {systemInstruction: {parts: [{text: $sys_instruction}]}} else {} end)
       end
       ' > "$tmp_payload" 2>/dev/null; then
    log_error "PARSE" "Failed to construct Gemini payload (empty conversation or invalid messages)"
    rm -f -- "$tmp_payload" "$f_msgs" 2>/dev/null || true
    return "${BASH4LLM_ERR_PARSE:-13}"
  fi
  rm -f -- "$f_msgs" 2>/dev/null || true

  _b4l_provider_finalize_payload "$tmp_payload" 1
}

# -----------------------------------------------------------------------------
# 2. call_api_gemini (Synchronous HTTP call)
# -----------------------------------------------------------------------------
call_api_gemini() {
  local api_key="" _rk_rc=0 _url_rc=0 raw_url="" clean_url="" api_base="" api_url=""
  local model_subst="" _resp_jq=""

  model_subst="${MODEL:-}"
  model_subst="${model_subst#models/}"
  if [[ "$model_subst" == *"/"* ]] || [[ "$model_subst" == *"\\"* ]] \
     || [[ "$model_subst" == *".."* ]] || [ "$model_subst" = "." ] \
     || [[ "$model_subst" == *"?"* ]] || [[ "$model_subst" == *"#"* ]] \
     || [[ "$model_subst" == *[[:cntrl:]]* ]]; then
    log_error "SEC" "Rejected unsafe Gemini model identifier for URL path: ${MODEL:-}"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ -z "$model_subst" ] || [[ ! "$model_subst" =~ ^[a-zA-Z0-9._-]+$ ]]; then
    log_error "BAD_MODEL" "Invalid or unset Gemini model name: ${MODEL:-}"
    return "${BASH4LLM_ERR_BAD_MODEL:-11}"
  fi

  resolve_provider_url "gemini" >/dev/null || _url_rc=$?
  if [ "$_url_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_url_rc" -eq 0 ] && [ -n "${BASH4LLM_PROVIDER_URL:-}" ]; then
    raw_url="${BASH4LLM_PROVIDER_URL}"
  else
    raw_url="https://generativelanguage.googleapis.com"
  fi
  clean_url="${raw_url%%[?#]*}"
  clean_url="${clean_url%/}"
  case "$clean_url" in
    */models/*)    api_base="${clean_url%%/models/*}" ;;
    */models)      api_base="${clean_url%/models}" ;;
    */v1beta|*/v1) api_base="$clean_url" ;;
    *)             api_base="${clean_url}/v1beta" ;;
  esac
  api_url="${api_base}/models/${model_subst}:generateContent"
  if ! _validate_provider_url "$api_url"; then
    log_error "SEC" "Rejected disallowed Gemini API URL (D1)"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi

  if ! enforce_network_policy >/dev/null 2>&1; then
    _b4l_provider_call_sync "$api_url" "" ""
    return $?
  fi

  _b4l_provider_resolve_key "gemini" api_key || _rk_rc=$?
  if [ "$_rk_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_rk_rc" -ne 0 ] || [ -z "$api_key" ]; then
    log_error "APIKEY" "GEMINI_API_KEY is not set."
    return "${BASH4LLM_ERR_NO_API_KEY:-10}"
  fi
  if [[ "$api_key" == *[[:cntrl:]]* ]]; then
    log_error "SEC" "Rejected Gemini API key containing control characters"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  api_key="$(trim_space "$api_key")"
  [ -n "$api_key" ] || { log_error "APIKEY" "GEMINI_API_KEY is empty."; return "${BASH4LLM_ERR_NO_API_KEY:-10}"; }

  _resp_jq='
    if type == "object" and (.error == null or .error == false) then
      ([(.candidates[]?.content?.parts[]?.text? | select(type == "string")),
        (.content?.parts[]?.text? | select(type == "string")),
        (.outputs[]?.content?.parts[]?.text? | select(type == "string"))] | join("")) as $txt |
      if ($txt | length) > 0 then
        {
          id: (.responseId // .id // "gemini-sync"),
          object: "chat.completion",
          created: 0,
          model: (.modelVersion // .model // "gemini"),
          choices: [{
            index: 0,
            message: {role: "assistant", content: $txt},
            finish_reason: (if (.candidates[0]?.finishReason | type) == "string" then (.candidates[0].finishReason | ascii_downcase) else "stop" end)
          }]
        } + (if (.usageMetadata | type) == "object" then {
          usage: {
            prompt_tokens: (.usageMetadata.promptTokenCount // 0),
            completion_tokens: (.usageMetadata.candidatesTokenCount // 0),
            total_tokens: (.usageMetadata.totalTokenCount // 0)
          }
        } else {} end)
      else . end
    else . end
  '

  _b4l_provider_call_sync "$api_url" "x-goog-api-key: ${api_key}" "$_resp_jq"
}

# -----------------------------------------------------------------------------
# 3. call_api_streaming_gemini (Bounded SSE Mode A & Mode B via P-NEUTRAL)
# -----------------------------------------------------------------------------
call_api_streaming_gemini() {
  local api_key="" _rk_rc=0 _url_rc=0 raw_url="" clean_url="" api_base="" api_url=""
  local model_subst="" _jq_mb="" _jq_sa="" _jq_ra="" _jq_es="" _jq_sy=""

  if { is_truthy "${VALIDATE_SML:-0}" || [ -n "${VALIDATE_REGEX:-}" ]; } && ! _has_head_c_bin; then
    log_error "TMP" "Mode B streaming validation (--stream with --validate-sml/--validate-regex) requires a 'head -c' compatible binary (head or ghead; on OpenBSD install coreutils)."
    return "${BASH4LLM_ERR_TMP:-15}"
  fi

  model_subst="${MODEL:-}"
  model_subst="${model_subst#models/}"
  if [[ "$model_subst" == *"/"* ]] || [[ "$model_subst" == *"\\"* ]] \
     || [[ "$model_subst" == *".."* ]] || [ "$model_subst" = "." ] \
     || [[ "$model_subst" == *"?"* ]] || [[ "$model_subst" == *"#"* ]] \
     || [[ "$model_subst" == *[[:cntrl:]]* ]]; then
    log_error "SEC" "Rejected unsafe Gemini model identifier for streaming URL path: ${MODEL:-}"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ -z "$model_subst" ] || [[ ! "$model_subst" =~ ^[a-zA-Z0-9._-]+$ ]]; then
    log_error "BAD_MODEL" "Invalid or unset Gemini model name: ${MODEL:-}"
    return "${BASH4LLM_ERR_BAD_MODEL:-11}"
  fi

  resolve_provider_url "gemini" >/dev/null || _url_rc=$?
  if [ "$_url_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_url_rc" -eq 0 ] && [ -n "${BASH4LLM_PROVIDER_URL:-}" ]; then
    raw_url="${BASH4LLM_PROVIDER_URL}"
  else
    raw_url="https://generativelanguage.googleapis.com"
  fi
  clean_url="${raw_url%%[?#]*}"
  clean_url="${clean_url%/}"
  case "$clean_url" in
    */models/*)    api_base="${clean_url%%/models/*}" ;;
    */models)      api_base="${clean_url%/models}" ;;
    */v1beta|*/v1) api_base="$clean_url" ;;
    *)             api_base="${clean_url}/v1beta" ;;
  esac
  api_url="${api_base}/models/${model_subst}:streamGenerateContent?alt=sse"
  if ! _validate_provider_url "$api_url"; then
    log_error "SEC" "Rejected disallowed Gemini streaming URL (D1)"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi

  _jq_mb='
    sub(([13]|implode) + "$"; "") |
    if startswith("data:") then sub("^data:[[:space:]]*"; "") else . end |
    select(. != "" and . != "[DONE]") |
    try (fromjson |
      (if type == "array" then .[] else . end) |
      if type == "object" then
        if (.error != null and .error != false) then
          ("E " + (("API Error: " + (if (.error | type) == "object" and (.error.message | type) == "string" then .error.message elif (.error | type) == "string" then .error else (.error | tostring) end)) | @base64))
        else
          ([(.candidates[]?.content?.parts[]?.text? | select(type == "string")),
            (.content?.parts[]?.text? | select(type == "string")),
            (.outputs[]?.content?.parts[]?.text? | select(type == "string"))] | join("")) |
          select(length > 0) | ("C " + @base64)
        end
      else empty end
    ) catch empty
  '
  _jq_sa='
    sub(([13]|implode) + "$"; "") |
    if startswith("data:") then sub("^data:[[:space:]]*"; "") else . end |
    select(. != "" and . != "[DONE]") |
    try (fromjson |
      (if type == "array" then .[] else . end) |
      if type == "object" then
        if (.error != null and .error != false) then
          (("API Error: " + (if (.error | type) == "object" and (.error.message | type) == "string" then .error.message elif (.error | type) == "string" then .error else (.error | tostring) end)) | @base64)
        else
          ([(.candidates[]?.content?.parts[]?.text? | select(type == "string")),
            (.content?.parts[]?.text? | select(type == "string")),
            (.outputs[]?.content?.parts[]?.text? | select(type == "string"))] | join("")) |
          select(length > 0) | @base64
        end
      else empty end
    ) catch empty
  '
  _jq_ra='
    sub(([13]|implode) + "$"; "") |
    if startswith("data:") then sub("^data:[[:space:]]*"; "") else . end |
    select(. != "" and . != "[DONE]") |
    try (fromjson |
      (if type == "array" then .[] else . end) |
      if type == "object" then
        if (.error != null and .error != false) then
          ("API Error: " + (if (.error | type) == "object" and (.error.message | type) == "string" then .error.message elif (.error | type) == "string" then .error else (.error | tostring) end))
        else
          ([(.candidates[]?.content?.parts[]?.text? | select(type == "string")),
            (.content?.parts[]?.text? | select(type == "string")),
            (.outputs[]?.content?.parts[]?.text? | select(type == "string"))] | join("")) |
          select(length > 0)
        end
      else empty end
    ) catch empty
  '
  _jq_es='
    sub(([13]|implode) + "$"; "") |
    if startswith("data:") then sub("^data:[[:space:]]*"; "") else . end |
    select(. != "" and . != "[DONE]") |
    try (fromjson |
      (if type == "array" then .[] else . end) |
      if type == "object" and (.error != null and .error != false) then
        (if (.error | type) == "object" and (.error.message | type) == "string" then .error.message elif (.error | type) == "string" then .error else (.error | tostring) end)
      else empty end
    ) catch empty
  '
  _jq_sy='
    if (length > 0) then
      .[0] as $first |
      .[-1] as $last |
      {
        id: ($last.responseId // $first.responseId // $last.id // $first.id // "gemini-synthetic"),
        object: "chat.completion",
        created: 0,
        model: ($last.modelVersion // $first.modelVersion // $last.model // $first.model // "gemini"),
        choices: [{
          index: 0,
          message: {
            role: "assistant",
            content: (map(
              [(.candidates[]?.content?.parts[]?.text? | select(type == "string")),
               (.content?.parts[]?.text? | select(type == "string")),
               (.outputs[]?.content?.parts[]?.text? | select(type == "string"))] | join("")
            ) | join(""))
          },
          finish_reason: (if ($last.candidates[0]?.finishReason | type) == "string" then ($last.candidates[0].finishReason | ascii_downcase) else "stop" end)
        }]
      } + (if ($last.usageMetadata | type) == "object" then {
        usage: {
          prompt_tokens: ($last.usageMetadata.promptTokenCount // 0),
          completion_tokens: ($last.usageMetadata.candidatesTokenCount // 0),
          total_tokens: ($last.usageMetadata.totalTokenCount // 0)
        }
      } else {} end)
    else
      {}
    end
  '

  if ! enforce_network_policy >/dev/null 2>&1; then
    _b4l_provider_call_streaming "$api_url" "" "$_jq_mb" "$_jq_sa" "$_jq_ra" "$_jq_es" "$_jq_sy"
    return $?
  fi

  _b4l_provider_resolve_key "gemini" api_key || _rk_rc=$?
  if [ "$_rk_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_rk_rc" -ne 0 ] || [ -z "$api_key" ]; then
    log_error "APIKEY" "GEMINI_API_KEY is not set."
    return "${BASH4LLM_ERR_NO_API_KEY:-10}"
  fi
  if [[ "$api_key" == *[[:cntrl:]]* ]]; then
    log_error "SEC" "Rejected Gemini API key containing control characters"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  api_key="$(trim_space "$api_key")"
  [ -n "$api_key" ] || { log_error "APIKEY" "GEMINI_API_KEY is empty."; return "${BASH4LLM_ERR_NO_API_KEY:-10}"; }

  _b4l_provider_call_streaming "$api_url" "x-goog-api-key: ${api_key}" "$_jq_mb" "$_jq_sa" "$_jq_ra" "$_jq_es" "$_jq_sy"
}

# -----------------------------------------------------------------------------
# 4. refresh_models_gemini
# -----------------------------------------------------------------------------
refresh_models_gemini() {
  local dest_file="${1:-${MODELS_FILE:-${BASH4LLM_MODELS_DIR:-}/gemini.txt}}"
  local api_key="" _rk_rc=0 _url_rc=0 _fr_rc=0 _sm_rc=0
  local raw_url="" clean_url="" api_base="" api_url="" workdir="" tmpd="" out="" errf="" tmp_parsed="" tmp_trim=""

  if ! enforce_network_policy >/dev/null 2>&1; then
    if is_truthy "${DRY_RUN:-0}" || is_truthy "${BASH4LLM_SKIP_NETWORK:-0}"; then
      [ "${DEBUG:-0}" -eq 1 ] && log_info "DRYRUN" "DRY-RUN/SKIP_NETWORK: skipping refresh_models_gemini HTTP call"
      return 0
    fi
    log_error "NETWORK" "Network calls disabled; aborting model refresh."
    return "${BASH4LLM_ERR_CURL_FAILED:-12}"
  fi

  _b4l_provider_resolve_key "gemini" api_key || _rk_rc=$?
  if [ "$_rk_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_rk_rc" -ne 0 ] || [ -z "$api_key" ]; then
    log_error "APIKEY" "GEMINI_API_KEY is required to refresh models."
    return "${BASH4LLM_ERR_NO_API_KEY:-10}"
  fi
  if [[ "$api_key" == *[[:cntrl:]]* ]]; then
    log_error "SEC" "Rejected Gemini API key containing control characters"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  api_key="$(trim_space "$api_key")"
  [ -n "$api_key" ] || return "${BASH4LLM_ERR_NO_API_KEY:-10}"

  resolve_provider_url "gemini" >/dev/null || _url_rc=$?
  if [ "$_url_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_url_rc" -eq 0 ] && [ -n "${BASH4LLM_PROVIDER_URL:-}" ]; then
    raw_url="${BASH4LLM_PROVIDER_URL}"
  else
    raw_url="https://generativelanguage.googleapis.com"
  fi
  clean_url="${raw_url%%[?#]*}"
  clean_url="${clean_url%/}"
  case "$clean_url" in
    */models/*)    api_base="${clean_url%%/models/*}" ;;
    */models)      api_base="${clean_url%/models}" ;;
    */v1beta|*/v1) api_base="$clean_url" ;;
    *)             api_base="${clean_url}/v1beta" ;;
  esac
  local _gm_ps="${MAX_MODELS:-200}"
  [[ "$_gm_ps" =~ ^[1-9][0-9]{0,6}$ ]] || _gm_ps=200
  [ "$((10#$_gm_ps))" -gt 1000 ] && _gm_ps=1000
  api_url="${api_base}/models?pageSize=$((10#$_gm_ps))"
  if ! _validate_provider_url "$api_url"; then
    log_error "SEC" "Rejected disallowed Gemini models URL (D1)"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi

  ensure_run_tmpdir || return "${BASH4LLM_ERR_TMP:-15}"
  workdir="${RUN_TMPDIR:-}"
  [ -n "$workdir" ] || return "${BASH4LLM_ERR_TMP:-15}"
  tmpd="$( ( umask 077; mktemp -d "${workdir%/}/gemini-models.XXXXXX" ) )" || return "${BASH4LLM_ERR_TMP:-15}"
  out="$tmpd/models.json"
  errf="$tmpd/curl.err"

  _b4l_provider_fetch_json "$api_url" "x-goog-api-key: ${api_key}" "$out" "$errf" || _fr_rc=$?
  if [ "$_fr_rc" -ne 0 ]; then
    rm -rf -- "$tmpd"
    return "$_fr_rc"
  fi

  tmp_parsed="$tmpd/parsed_models.txt"
  : > "$tmp_parsed"
  _run_clean_env jq -r '
    .models[]? |
    if (has("supportedGenerationMethods") and (.supportedGenerationMethods | type) == "array") then
      select(.supportedGenerationMethods | index("generateContent") != null)
    else . end |
    (.name // empty) | select(type == "string")
  ' "$out" | LC_ALL=C awk 'NF{print}' | LC_ALL=C sed -E 's/^[[:space:]]+//;s/[[:space:]]+$//;s/^models\///' | LC_ALL=C sort -u > "$tmp_parsed" 2>/dev/null || true

  tmp_trim="$tmpd/parsed_trimmed.txt"
  awk -v M="${MAX_MODELS:-200}" '
    $0 ~ /^[A-Za-z0-9._-]+$/ && $0 != "." && index($0, "..") == 0 {
      if (++n <= M) print
    }
  ' "$tmp_parsed" > "$tmp_trim" 2>/dev/null || true

  if [ ! -s "$tmp_trim" ]; then
    log_error "MODELREFRESH" "No valid Gemini generative models after normalization."
    rm -rf -- "$tmpd"
    return "${BASH4LLM_ERR_API:-16}"
  fi

  _b4l_provider_save_models "$tmp_trim" "$dest_file" || _sm_rc=$?
  rm -rf -- "$tmpd"
  return "$_sm_rc"
}

# -----------------------------------------------------------------------------
# 5. validate_model_gemini
# -----------------------------------------------------------------------------
validate_model_gemini() {
  local model="${1:-}" model_subst=""
  [ -n "$model" ] || { log_error "BAD_MODEL" "Model identifier parameter is required"; return 1; }
  model_subst="${model#models/}"
  if [[ "$model_subst" == *"/"* ]] || [[ "$model_subst" == *"\\"* ]] \
     || [[ "$model_subst" == *".."* ]] || [ "$model_subst" = "." ] \
     || [[ "$model_subst" == *"?"* ]] || [[ "$model_subst" == *"#"* ]] \
     || [[ "$model_subst" == *[[:cntrl:]]* ]]; then
    log_error "SEC" "Rejected unsafe Gemini model identifier: $model"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [[ ! "$model_subst" =~ ^[a-zA-Z0-9._-]+$ ]]; then
    log_error "BAD_MODEL" "Invalid Gemini model identifier: $model"
    return 1
  fi
  validate_model_core "$model"
}

# -----------------------------------------------------------------------------
# 6. auto_select_model_gemini
# -----------------------------------------------------------------------------
auto_select_model_gemini() {
  _b4l_provider_auto_select_model "gemini" "${MODELS_FILE:-}"
}

# -----------------------------------------------------------------------------
# 7. validate_key_gemini
# -----------------------------------------------------------------------------
validate_key_gemini() {
  local key="${1:-}" _url_rc=0 raw_url="" clean_url="" api_base="" api_url=""
  [ -n "$key" ] || return 1
  if [[ "$key" == *[[:cntrl:]]* ]]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  key="$(trim_space "$key")"
  [ -n "$key" ] || return 1

  resolve_provider_url "gemini" >/dev/null || _url_rc=$?
  if [ "$_url_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_url_rc" -eq 0 ] && [ -n "${BASH4LLM_PROVIDER_URL:-}" ]; then
    raw_url="${BASH4LLM_PROVIDER_URL}"
  else
    raw_url="https://generativelanguage.googleapis.com"
  fi
  clean_url="${raw_url%%[?#]*}"
  clean_url="${clean_url%/}"
  case "$clean_url" in
    */models/*)    api_base="${clean_url%%/models/*}" ;;
    */models)      api_base="${clean_url%/models}" ;;
    */v1beta|*/v1) api_base="$clean_url" ;;
    *)             api_base="${clean_url}/v1beta" ;;
  esac
  api_url="${api_base}/models"
  if ! _validate_provider_url "$api_url"; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  _b4l_provider_validate_key "$api_url" "x-goog-api-key: ${key}"
}

# -----------------------------------------------------------------------------
# 8. normalize_model_gemini
# -----------------------------------------------------------------------------
normalize_model_gemini() {
  local name="${1:-}"
  name="${name%$'\015'}"
  name="${name#models/}"
  printf '%s' "$name"
}
