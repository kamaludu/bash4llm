#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# =============================================================================
# Bash4LLM⁺ — Bash-first wrapper for the LLM
# File: extras/hooks/sml-gate.sh
# Component: Extra Hook Module: Structured Metadata Layout - Semantic Safety Gate
# Target Category: Post-Execution Semantic & Security Hook
# Paired Template: extras/templates/sml.txt
# Requirements: Model conditioning via SML v2.0 prompt template or --system directive
# Copyright (C) 2026 Cristian Evangelisti
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# =============================================================================

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
fi

# Enforce expected SML schema version (refuse ambient overrides)
if [ -n "${SML_SCHEMA_VERSION:-}" ] && [ "$SML_SCHEMA_VERSION" != "2.0" ]; then
  printf 'sml-gate: ERROR: unsupported SML_SCHEMA_VERSION override: %s\n' "$SML_SCHEMA_VERSION" >&2
  if [ "${BASH_SOURCE[0]}" = "$0" ]; then exit 17; else return 17; fi
fi
if [ -z "${SML_SCHEMA_VERSION:-}" ]; then
  readonly SML_SCHEMA_VERSION="2.0"
fi

_sml_log_err() {
  printf 'sml-gate: ERROR: %s\n' "${1:-policy violation}" >&2
}

# Validate policy configuration fail-closed (returns 0 or 17)
_sml_validate_policy_env() {
  local v=""
  if [ -n "${BASH4LLM_SML_GATE_RATE_LIMIT:-}" ]; then
    v="$BASH4LLM_SML_GATE_RATE_LIMIT"
    if [ "$v" != "unlimited" ] && { [[ ! "$v" =~ ^[1-9][0-9]{0,4}$ ]] || [ "$((10#$v))" -gt 10000 ]; }; then
      _sml_log_err "invalid BASH4LLM_SML_GATE_RATE_LIMIT (expected 1..10000 or unlimited): $v"
      return 17
    fi
  fi
  for v in \
    "${BASH4LLM_SML_CHECK_SECRETS:-1}" \
    "${BASH4LLM_SML_CHECK_INVISIBLES:-1}" \
    "${BASH4LLM_SML_UNWRAP_FENCES:-0}" \
    "${BASH4LLM_SML_NORMALIZE_CRLF:-1}" \
    "${BASH4LLM_SML_FAIL_ON_HALT_TRANSITION:-1}" \
    "${BASH4LLM_SML_GATE_LOG:-0}"; do
    case "$v" in
      0|1) ;;
      *)
        _sml_log_err "invalid boolean SML gate policy flag: $v (expected 0 or 1)"
        return 17
        ;;
    esac
  done
  local allow="${BASH4LLM_SML_ALLOWED_EVIDENCE:-FACTUAL,ANALYTICAL,PROCEDURAL,CONVERSATIONAL,SYNTHETIC}"
  if [[ ! "$allow" =~ ^[A-Z0-9_]+(,[A-Z0-9_]+)*$ ]]; then
    _sml_log_err "invalid BASH4LLM_SML_ALLOWED_EVIDENCE format"
    return 17
  fi
  if [ -n "${BASH4LLM_SML_DENY_EVIDENCE:-}" ]; then
    if [[ ! "$BASH4LLM_SML_DENY_EVIDENCE" =~ ^[A-Z0-9_]+(,[A-Z0-9_]+)*$ ]]; then
      _sml_log_err "invalid BASH4LLM_SML_DENY_EVIDENCE format"
      return 17
    fi
  fi
  if [ -n "${BASH4LLM_SML_BLOCK_TRANSITIONS:-}" ]; then
    case "$BASH4LLM_SML_BLOCK_TRANSITIONS" in
      *$'\012'*|*$'\015'*)
        _sml_log_err "invalid control newline in BASH4LLM_SML_BLOCK_TRANSITIONS"
        return 17
        ;;
    esac
    local awk_chk=""
    awk_chk="$(type -P awk 2>/dev/null || true)"
    if [ -z "$awk_chk" ]; then
      _sml_log_err "awk unavailable to validate BASH4LLM_SML_BLOCK_TRANSITIONS"
      return 17
    fi
    if ! B4L_SML_BLOCK_TR="$BASH4LLM_SML_BLOCK_TRANSITIONS" LC_ALL=C "$awk_chk" 'BEGIN { if ("" ~ ENVIRON["B4L_SML_BLOCK_TR"]) {} }' >/dev/null 2>&1; then
      _sml_log_err "invalid regex in BASH4LLM_SML_BLOCK_TRANSITIONS"
      return 17
    fi
  fi
  return 0
}

# Strict RFC 4648 single-line Base64 encoder with PIPESTATUS verification
_sml_encode_b64() {
  local b64_bin="" tr_bin="" out="" rc=0
  local -a ps=()
  if type b64encode >/dev/null 2>&1; then
    out="$(b64encode 2>/dev/null)" || return 1
    out="${out//[$' \t\r\n']/}"
  else
    b64_bin="$(type -P base64 2>/dev/null || true)"
    tr_bin="$(type -P tr 2>/dev/null || true)"
    [ -n "$b64_bin" ] && [ -n "$tr_bin" ] || return 1
    out="$(
      if LC_ALL=C "$b64_bin" 2>/dev/null | LC_ALL=C "$tr_bin" -d ' \t\r\n'; then
        ps=("${PIPESTATUS[@]}")
      else
        ps=("${PIPESTATUS[@]}")
      fi
      [ "${#ps[@]}" -eq 2 ] && [ "${ps[0]:-1}" -eq 0 ] && [ "${ps[1]:-1}" -eq 0 ]
    )" || rc=$?
    [ "$rc" -eq 0 ] || return 1
  fi
  [ -n "$out" ] || return 1
  [[ "$out" =~ ^([A-Za-z0-9+/]{4})*([A-Za-z0-9+/]{4}|[A-Za-z0-9+/]{3}=|[A-Za-z0-9+/]{2}==)$ ]] || return 1
  printf '%s' "$out"
}

# =============================================================================
# PRE-EXECUTION HOOK (Opt-in via BASH4LLM_HOOK_MODULE=sml-gate)
# =============================================================================
pre_execution_hook() {
  _sml_validate_policy_env || return $?
  if [ -n "${BASH4LLM_SML_GATE_RATE_LIMIT:-}" ]; then
    printf 'BASH4LLM_RATE_LIMIT=%s\n' "$BASH4LLM_SML_GATE_RATE_LIMIT"
  fi
  return 0
}

# =============================================================================
# POST-EXECUTION HOOK (Semantic SML v2.0 & Safety Policy Gate)
# Return codes respected by Core execute_isolated_hook / perform_request_once:
#   0  = ADMIT (optional TRANSFORMED_PAYLOAD emitted only if normalized)
#   13 = PARSE/SYNTAX_VAL violation (malformed SML v2.0 or out-of-enum EVIDENCE_TYPE)
#   17 = SEC policy violation (ANSI/Bidi/invisibles, leaked secrets, halt transition, denied evidence)
# =============================================================================
post_execution_hook() {
  local status_code="${1:-SUCCESS}"
  local exit_code="${2:-0}"
  local http_status="${3:-200}"
  : "$http_status"

  _sml_validate_policy_env || return $?

  # Anti-Poison-Fallback: on upstream API/network failure, never emit FALLBACK_PAYLOAD
  # with exit 0; let Core preserve its authoritative error code (12/16).
  if [ "$status_code" != "SUCCESS" ] || [ "$exit_code" -ne 0 ]; then
    return 0
  fi

  local raw_text="${RAW_RESPONSE_TEXT:-}"
  local jq_bin="" b64_bin="" fold_bin="" awk_bin=""

  if [ -z "$raw_text" ] && [ -n "${RESP:-}" ]; then
    if [ -L "$RESP" ] || { [ -e "$RESP" ] && [ ! -f "$RESP" ]; }; then
      _sml_log_err "unsafe symlink or non-regular RESP file"
      return 17
    fi
    if [ ! -r "$RESP" ] || [ ! -s "$RESP" ]; then
      _sml_log_err "empty or unreadable response"
      return 13
    fi
    jq_bin="$(type -P jq 2>/dev/null || true)"
    if [ -n "$jq_bin" ] && LC_ALL=C "$jq_bin" -e . "$RESP" >/dev/null 2>&1; then
      if LC_ALL=C "$jq_bin" -e 'type == "object" and ((has("diagnostic") and .diagnostic == true) or (has("error") and .error != null and .error != false))' "$RESP" >/dev/null 2>&1; then
        _sml_log_err "refusing diagnostic or error JSON payload"
        return 13
      fi
      raw_text="$(LC_ALL=C "$jq_bin" -r '
        if .choices and (.choices | length > 0) then
          [.choices[]? | (.message?.content // .delta?.content // .text? // "")] | map(select(. != "")) | join("\n\n")
        elif (.output_text? // empty) != "" then
          .output_text
        elif .data and (.data | length > 0) then
          [.data[]?.text? // empty] | map(select(. != "")) | join("\n\n")
        else
          empty
        end
      ' "$RESP" 2>/dev/null || true)"
    else
      raw_text="$(LC_ALL=C cat -- "$RESP" 2>/dev/null && printf 'X')" || raw_text=""
      raw_text="${raw_text%X}"
    fi
  fi

  if [ -z "$raw_text" ]; then
    _sml_log_err "empty response text cannot satisfy SML v${SML_SCHEMA_VERSION}"
    return 13
  fi

  b64_bin="$(type -P base64 2>/dev/null || true)"
  fold_bin="$(type -P fold 2>/dev/null || true)"
  awk_bin="$(type -P awk 2>/dev/null || true)"
  if [ -z "$b64_bin" ] || [ -z "$fold_bin" ] || [ -z "$awk_bin" ]; then
    _sml_log_err "required utility (base64, fold, awk) unavailable"
    return 17
  fi

  local check_secrets="${BASH4LLM_SML_CHECK_SECRETS:-1}"
  local check_invis="${BASH4LLM_SML_CHECK_INVISIBLES:-1}"
  local unwrap_fences="${BASH4LLM_SML_UNWRAP_FENCES:-0}"
  local norm_crlf="${BASH4LLM_SML_NORMALIZE_CRLF:-1}"
  local fail_on_halt="${BASH4LLM_SML_FAIL_ON_HALT_TRANSITION:-1}"
  local allow_ev="${BASH4LLM_SML_ALLOWED_EVIDENCE:-FACTUAL,ANALYTICAL,PROCEDURAL,CONVERSATIONAL,SYNTHETIC}"
  local deny_ev="${BASH4LLM_SML_DENY_EVIDENCE:-}"
  local block_tr="${BASH4LLM_SML_BLOCK_TRANSITIONS:-}"
  local gate_log="${BASH4LLM_SML_GATE_LOG:-0}"

  local _awk_gate='
function is_ident(ch) {
  return (ch ~ /^[A-Za-z0-9_]$/)
}

function has_prefixed_secret(s, pfx_re, body_re, min_len, exact_len,
                             rest, pstart, plen, bpos, blen, ok) {
  rest = s
  while (match(rest, pfx_re)) {
    pstart = RSTART
    plen = RLENGTH
    ok = 1
    if (pstart > 1 && is_ident(substr(rest, pstart - 1, 1))) ok = 0
    bpos = pstart + plen
    blen = 0
    if (ok) {
      while (bpos + blen <= length(rest) && substr(rest, bpos + blen, 1) ~ body_re) blen++
      if (exact_len > 0) {
        if (blen != exact_len) ok = 0
        else if (bpos + blen <= length(rest) && is_ident(substr(rest, bpos + blen, 1))) ok = 0
      } else if (blen < min_len) ok = 0
    }
    if (ok) return 1
    rest = substr(rest, pstart + plen)
  }
  return 0
}

function has_jwt(s,   rest, mstart, mlen, tok, parts, np, ok) {
  rest = s
  while (match(rest, /eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/)) {
    mstart = RSTART; mlen = RLENGTH; ok = 1
    if (mstart > 1 && is_ident(substr(rest, mstart - 1, 1))) ok = 0
    if (mstart + mlen <= length(rest) && is_ident(substr(rest, mstart + mlen, 1))) ok = 0
    if (ok) {
      tok = substr(rest, mstart, mlen)
      np = split(tok, parts, ".")
      if (np == 3 && length(parts[1]) >= 10 && length(parts[2]) >= 10 && length(parts[3]) >= 10) return 1
    }
    rest = substr(rest, mstart + mlen)
  }
  return 0
}

function has_bearer(s,   rest, mstart, mlen, bpos, blen, ok) {
  rest = s
  while (match(rest, /[Bb][Ee][Aa][Rr][Ee][Rr][ \t]+/)) {
    mstart = RSTART; mlen = RLENGTH; ok = 1
    if (mstart > 1 && is_ident(substr(rest, mstart - 1, 1))) ok = 0
    bpos = mstart + mlen; blen = 0
    if (ok && substr(rest, bpos, 9) != "[REDACTED") {
      while (bpos + blen <= length(rest) && substr(rest, bpos + blen, 1) ~ /^[A-Za-z0-9._~+\/=-]$/) blen++
      if (blen >= 12) return 1
    }
    rest = substr(rest, mstart + mlen)
  }
  return 0
}

function has_basic(s,   rest, mstart, mlen, bpos, blen, ok) {
  rest = s
  while (match(rest, /[Aa][Uu][Tt][Hh][Oo][Rr][Ii][Zz][Aa][Tt][Ii][Oo][Nn][ \t]*:[ \t]*[Bb][Aa][Ss][Ii][Cc][ \t]+/)) {
    mstart = RSTART; mlen = RLENGTH; ok = 1
    if (mstart > 1 && is_ident(substr(rest, mstart - 1, 1))) ok = 0
    bpos = mstart + mlen; blen = 0
    if (ok && substr(rest, bpos, 9) != "[REDACTED") {
      while (bpos + blen <= length(rest) && substr(rest, bpos + blen, 1) ~ /^[A-Za-z0-9+\/=_-]$/) blen++
      if (blen >= 8) return 1
    }
    rest = substr(rest, mstart + mlen)
  }
  return 0
}

function has_url_secret(s,   rest, mstart, mlen, apos, n, i, ch, colon_pos, at_pos, user, pass) {
  rest = s
  while (match(rest, /[Hh][Tt][Tt][Pp][Ss]?:\/\//)) {
    mstart = RSTART; mlen = RLENGTH; apos = mstart + mlen
    n = length(rest); colon_pos = 0; at_pos = 0
    for (i = apos; i <= n; i++) {
      ch = substr(rest, i, 1)
      if (ch == "@") { at_pos = i; break }
      if (ch == "/" || ch == "?" || ch == "#" || ch == " " || ch == "\t" || ch == "\"" || ch == sq) break
      if (ch == ":" && colon_pos == 0) colon_pos = i
    }
    if (at_pos > 0 && colon_pos > apos && colon_pos + 1 < at_pos) {
      user = substr(rest, apos, colon_pos - apos)
      pass = substr(rest, colon_pos + 1, at_pos - colon_pos - 1)
      if (length(user) > 0 && length(pass) > 0 && substr(pass, 1, 9) != "[REDACTED") return 1
    } else if (at_pos > apos && colon_pos == 0) {
      user = substr(rest, apos, at_pos - apos)
      if (length(user) >= 12 && substr(user, 1, 9) != "[REDACTED") return 1
    }
    rest = substr(rest, mstart + mlen)
  }
  return 0
}

function is_secret_kv_name(name,   low) {
  low = tolower(name)
  gsub(/-/, "_", low)
  if (low ~ /^(api_key|apikey|secret|secret_key|access_key|auth_token|access_token|refresh_token|bearer_token|client_secret|private_key|password|passwd|token|subject_token|id_token|device_code|code_verifier)$/) return 1
  if (low ~ /_(api_key|apikey|secret_key|access_key|auth_token|access_token|refresh_token|bearer_token|session_token|oauth_token|private_key|password|passwd|secret|subject_token|id_token|device_code|code_verifier)$/) return 1
  return 0
}

function has_kv_secret(s,   rest, mstart, mlen, ident, pos, n, qv, vstart, vend, val, ch) {
  rest = s
  while (match(rest, /[A-Za-z_][A-Za-z0-9_-]*/)) {
    mstart = RSTART; mlen = RLENGTH
    ident = substr(rest, mstart, mlen)
    if (!is_secret_kv_name(ident)) {
      rest = substr(rest, mstart + mlen)
      continue
    }
    n = length(rest); pos = mstart + mlen
    if (pos <= n && (substr(rest, pos, 1) == "\"" || substr(rest, pos, 1) == sq)) pos++
    while (pos <= n && substr(rest, pos, 1) ~ /^[ \t]$/) pos++
    if (pos > n || (substr(rest, pos, 1) != "=" && substr(rest, pos, 1) != ":")) {
      rest = substr(rest, mstart + mlen)
      continue
    }
    pos++
    while (pos <= n && substr(rest, pos, 1) ~ /^[ \t]$/) pos++
    qv = ""
    if (pos <= n && (substr(rest, pos, 1) == "\"" || substr(rest, pos, 1) == sq)) { qv = substr(rest, pos, 1); pos++ }
    vstart = pos; vend = pos
    while (vend <= n) {
      ch = substr(rest, vend, 1)
      if (qv != "") {
        if (ch == "\\" && vend < n) { vend += 2; continue }
        if (ch == qv) break
      } else {
        if (ch == sq || ch == "]" || ch == "\r" || ch ~ /^[ \t",;)}]$/) break
      }
      vend++
    }
    val = substr(rest, vstart, vend - vstart)
    if (length(val) >= 12 && val !~ /^\[REDACTED/ && val !~ /^<[^>]+>$/ && val !~ /^\$\{?[A-Za-z_]/ && val !~ /^\*+$/ && val !~ /[ \t]/) {
      return 1
    }
    rest = substr(rest, mstart + mlen)
  }
  return 0
}

function line_has_secret(s) {
  if (s ~ /-----BEGIN ([A-Z0-9 -]*PRIVATE KEY|PGP PRIVATE KEY BLOCK)-----/) return 1
  if (has_prefixed_secret(s, "sk-or-v1-", "[A-Za-z0-9]", 32, 0)) return 1
  if (has_prefixed_secret(s, "sk-ant-", "[A-Za-z0-9_-]", 20, 0)) return 1
  if (has_prefixed_secret(s, "sk-(proj-|svcacct-|admin-)?", "[A-Za-z0-9_-]", 20, 0)) return 1
  if (has_prefixed_secret(s, "gsk_", "[A-Za-z0-9_-]", 20, 0)) return 1
  if (has_prefixed_secret(s, "hf_", "[A-Za-z0-9]", 20, 0)) return 1
  if (has_prefixed_secret(s, "AIza", "[0-9A-Za-z_-]", 35, 35)) return 1
  if (has_prefixed_secret(s, "github_pat_", "[A-Za-z0-9_]", 30, 0)) return 1
  if (has_prefixed_secret(s, "gh[pousr]_", "[A-Za-z0-9]", 30, 0)) return 1
  if (has_prefixed_secret(s, "glpat-", "[A-Za-z0-9_-]", 20, 0)) return 1
  if (has_prefixed_secret(s, "(AKIA|ASIA)", "[0-9A-Z]", 16, 16)) return 1
  if (has_prefixed_secret(s, "xox[baprs]-", "[0-9A-Za-z-]", 10, 0)) return 1
  if (has_prefixed_secret(s, "[rs]k_(live|test)_", "[0-9A-Za-z]", 16, 0)) return 1
  if (has_jwt(s)) return 1
  if (has_bearer(s)) return 1
  if (has_basic(s)) return 1
  if (has_url_secret(s)) return 1
  if (has_kv_secret(s)) return 1
  return 0
}

function is_bidi(cp) {
  return (cp == 1564 || cp == 8206 || cp == 8207 || (cp >= 8234 && cp <= 8238) || (cp >= 8294 && cp <= 8297))
}

function is_extra_invisible(cp) {
  if (cp == 173 || cp == 847 || cp == 4447 || cp == 4448 || cp == 6158) return 1
  if (cp >= 8203 && cp <= 8205) return 1
  if (cp >= 8288 && cp <= 8303) return 1
  if (cp == 12644 || cp == 65279 || cp == 65440) return 1
  if (cp >= 65024 && cp <= 65039) return 1
  if (cp >= 65529 && cp <= 65531) return 1
  if (cp >= 917504 && cp <= 917631) return 1
  if (cp >= 917760 && cp <= 917999) return 1
  return 0
}

function on_cp(cp, s) {
  if (cp == 13) {
    if (!norm_crlf) { bad_cr = 1; fail_code = 13; fail_msg = "CR rejected when BASH4LLM_SML_NORMALIZE_CRLF=0"; exit 13 }
    if (pending_cr) { bad_cr = 1; fail_code = 13; fail_msg = "duplicate or mid-line CR"; exit 13 }
    pending_cr = 1
    return
  }
  if (pending_cr) {
    if (cp != 10) { bad_cr = 1; fail_code = 13; fail_msg = "lone CR not followed by LF"; exit 13 }
    pending_cr = 0
  }
  if (cp == 10) {
    num_lines++
    lines[num_lines] = cur_line
    cur_line = ""
    return
  }
  if (cp == 9 || (cp >= 32 && cp <= 126)) {
    cur_line = cur_line sprintf("%c", cp)
    return
  }
  if (cp == 27 || cp < 32 || (cp >= 127 && cp <= 159)) {
    fail_code = 17; fail_msg = "ECMA-48 or control byte rejected in SML response"; exit 17
  }
  if (is_bidi(cp)) {
    fail_code = 17; fail_msg = "Bidi control character rejected in SML response"; exit 17
  }
  if (check_invis && (cp == 8232 || cp == 8233 || is_extra_invisible(cp))) {
    fail_code = 17; fail_msg = "invisible or smuggling Unicode rejected in SML response"; exit 17
  }
  cur_line = cur_line s
}

function utf8_feed(b,   ok) {
  if (u_need > 0) {
    ok = (b >= 128 && b <= 191)
    if (u_len == 3 && u_need == 2) {
      if (u_b0 == 224) ok = (b >= 160 && b <= 191)
      else if (u_b0 == 237) ok = (b >= 128 && b <= 159)
    } else if (u_len == 4 && u_need == 3) {
      if (u_b0 == 240) ok = (b >= 144 && b <= 191)
      else if (u_b0 == 244) ok = (b >= 128 && b <= 143)
    }
    if (!ok) {
      fail_code = 17; fail_msg = "malformed UTF-8 sequence in SML response"; exit 17
    }
    u_cp = u_cp * 64 + (b - 128)
    u_buf = u_buf sprintf("%c", b)
    u_need--
    if (u_need == 0) { on_cp(u_cp, u_buf); u_buf = "" }
    return
  }
  if (b < 128) on_cp(b, "")
  else if (b >= 194 && b <= 223) { u_len = 2; u_need = 1; u_b0 = b; u_cp = b - 192; u_buf = sprintf("%c", b) }
  else if (b >= 224 && b <= 239) { u_len = 3; u_need = 2; u_b0 = b; u_cp = b - 224; u_buf = sprintf("%c", b) }
  else if (b >= 240 && b <= 244) { u_len = 4; u_need = 3; u_b0 = b; u_cp = b - 240; u_buf = sprintf("%c", b) }
  else { fail_code = 17; fail_msg = "invalid UTF-8 lead/C1 byte in SML response"; exit 17 }
}

function trim_ws(s) {
  sub(/^[ \t]+/, "", s)
  sub(/[ \t]+$/, "", s)
  return s
}

BEGIN {
  sq = sprintf("%c", 39)
  block_tr = ENVIRON["B4L_SML_BLOCK_TR"]
  u_need = 0; u_len = 0; u_b0 = 0; u_cp = 0; u_buf = ""; qlen = 0
  cur_line = ""; pending_cr = 0; num_lines = 0; fail_code = 0; fail_msg = ""
  b64s = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  for (i = 1; i <= 64; i++) b64v[substr(b64s, i, 1)] = i - 1

  m["SML_VERSION: " ver] = 1
  m["LISTEN_SUMMARY:"] = 1; m["END_LISTEN_SUMMARY"] = 1
  m["CONVERSATION_OUTCOME:"] = 1; m["END_CONVERSATION_OUTCOME"] = 1
  m["PROPOSED_TRANSITION:"] = 1; m["END_PROPOSED_TRANSITION"] = 1
  m["EVIDENCE_TYPE:"] = 1; m["END_EVIDENCE_TYPE"] = 1

  na = split(allow_ev, arr_a, ",")
  for (i = 1; i <= na; i++) if (arr_a[i] != "") allowed_ev[arr_a[i]] = 1
  if (deny_ev != "") {
    nd = split(deny_ev, arr_d, ",")
    for (i = 1; i <= nd; i++) if (arr_d[i] != "") denied_ev[arr_d[i]] = 1
  }
}

{
  n = length($0)
  for (i = 1; i <= n; i++) {
    ch = substr($0, i, 1)
    if (ch == "=") { qlen++; qv[qlen] = -1 }
    else if (ch in b64v) { qlen++; qv[qlen] = b64v[ch] }
    if (qlen == 4) {
      if (qv[1] >= 0 && qv[2] >= 0) {
        utf8_feed(qv[1] * 4 + int(qv[2] / 16))
        if (qv[3] >= 0) {
          utf8_feed((qv[2] % 16) * 16 + int(qv[3] / 4))
          if (qv[4] >= 0) utf8_feed((qv[3] % 4) * 64 + qv[4])
        }
      }
      qlen = 0
    }
  }
}

END {
  if (fail_code != 0) {
    printf "sml-gate: ERROR: %s\n", fail_msg > "/dev/stderr"
    exit fail_code
  }
  if (u_need > 0) {
    print "sml-gate: ERROR: truncated UTF-8 sequence at EOF" > "/dev/stderr"
    exit 17
  }
  if (pending_cr) {
    print "sml-gate: ERROR: lone trailing CR at EOF" > "/dev/stderr"
    exit 13
  }
  if (cur_line != "") {
    num_lines++
    lines[num_lines] = cur_line
  }

  start_i = 1; end_i = num_lines
  if (unwrap_fences) {
    while (start_i <= end_i && lines[start_i] ~ /^[ \t]*$/) start_i++
    while (end_i >= start_i && lines[end_i] ~ /^[ \t]*$/) end_i--
    if (start_i < end_i && lines[start_i] ~ /^[ \t]*```[A-Za-z0-9_-]*[ \t]*$/ && lines[end_i] ~ /^[ \t]*```[ \t]*$/) {
      start_i++
      end_i--
      while (start_i <= end_i && lines[start_i] ~ /^[ \t]*$/) start_i++
      while (end_i >= start_i && lines[end_i] ~ /^[ \t]*$/) end_i--
    } else {
      start_i = 1; end_i = num_lines
    }
  }

  s = 0; has_body = 0
  ev_count = 0; ev_val = ""; tr_count = 0
  for (i = start_i; i <= end_i; i++) {
    ln = lines[i]
    if (check_secrets && line_has_secret(ln)) {
      print "sml-gate: ERROR: policy blocked raw credential or private key in SML output" > "/dev/stderr"
      exit 17
    }
    if (s == 0) {
      if (ln == ("SML_VERSION: " ver)) s = 1
      else { print "sml-gate: ERROR: line 1 must be exact SML_VERSION: " ver > "/dev/stderr"; exit 13 }
    } else if (s == 1) {
      if (ln == "LISTEN_SUMMARY:") { s = 2; has_body = 0 }
      else { print "sml-gate: ERROR: expected LISTEN_SUMMARY:" > "/dev/stderr"; exit 13 }
    } else if (s == 2) {
      if (ln == "END_LISTEN_SUMMARY") {
        if (!has_body) { print "sml-gate: ERROR: empty LISTEN_SUMMARY body" > "/dev/stderr"; exit 13 }
        s = 3
      } else if (ln in m) {
        print "sml-gate: ERROR: reserved SML marker inside LISTEN_SUMMARY body" > "/dev/stderr"; exit 13
      } else if (ln ~ /[^ \t]/) has_body = 1
    } else if (s == 3) {
      if (ln == "CONVERSATION_OUTCOME:") { s = 4; has_body = 0 }
      else { print "sml-gate: ERROR: expected CONVERSATION_OUTCOME:" > "/dev/stderr"; exit 13 }
    } else if (s == 4) {
      if (ln == "END_CONVERSATION_OUTCOME") {
        if (!has_body) { print "sml-gate: ERROR: empty CONVERSATION_OUTCOME body" > "/dev/stderr"; exit 13 }
        s = 5
      } else if (ln in m) {
        print "sml-gate: ERROR: reserved SML marker inside CONVERSATION_OUTCOME body" > "/dev/stderr"; exit 13
      } else if (ln ~ /[^ \t]/) has_body = 1
    } else if (s == 5) {
      if (ln == "PROPOSED_TRANSITION:") { s = 6; has_body = 0 }
      else { print "sml-gate: ERROR: expected PROPOSED_TRANSITION:" > "/dev/stderr"; exit 13 }
    } else if (s == 6) {
      if (ln == "END_PROPOSED_TRANSITION") {
        if (!has_body) { print "sml-gate: ERROR: empty PROPOSED_TRANSITION body" > "/dev/stderr"; exit 13 }
        s = 7
      } else if (ln in m) {
        print "sml-gate: ERROR: reserved SML marker inside PROPOSED_TRANSITION body" > "/dev/stderr"; exit 13
      } else {
        tr_count++
        tr_lines[tr_count] = ln
        if (ln ~ /[^ \t]/) has_body = 1
      }
    } else if (s == 7) {
      if (ln == "EVIDENCE_TYPE:") { s = 8; has_body = 0 }
      else { print "sml-gate: ERROR: expected EVIDENCE_TYPE:" > "/dev/stderr"; exit 13 }
    } else if (s == 8) {
      if (ln == "END_EVIDENCE_TYPE") {
        if (!has_body) { print "sml-gate: ERROR: empty EVIDENCE_TYPE body" > "/dev/stderr"; exit 13 }
        s = 9
      } else if (ln in m) {
        print "sml-gate: ERROR: reserved SML marker inside EVIDENCE_TYPE body" > "/dev/stderr"; exit 13
      } else if (ln ~ /[^ \t]/) {
        has_body = 1
        ev_count++
        ev_val = trim_ws(ln)
      }
    } else {
      print "sml-gate: ERROR: unexpected trailing content after END_EVIDENCE_TYPE" > "/dev/stderr"
      exit 13
    }
  }

  if (s != 9) {
    print "sml-gate: ERROR: incomplete SML v" ver " structure (state=" s ")" > "/dev/stderr"
    exit 13
  }
  if (ev_count != 1) {
    print "sml-gate: ERROR: EVIDENCE_TYPE must contain exactly one non-empty value line" > "/dev/stderr"
    exit 13
  }
  if (ev_val in denied_ev) {
    printf "sml-gate: ERROR: EVIDENCE_TYPE denied by policy: %s\n", ev_val > "/dev/stderr"
    exit 17
  }
  if (!(ev_val in allowed_ev)) {
    printf "sml-gate: ERROR: EVIDENCE_TYPE not in allowed enum: %s\n", ev_val > "/dev/stderr"
    exit 13
  }

  for (i = 1; i <= tr_count; i++) {
    tl = trim_ws(tr_lines[i])
    if (tl == "") continue
    if (fail_on_halt && tolower(tl) ~ /^(no-go|block|escalate|abort|halt|unknown_under_specified)([ \t:.!]|$)/) {
      printf "sml-gate: ERROR: semantic gate blocked halt/escalation PROPOSED_TRANSITION (%s)\n", ev_val > "/dev/stderr"
      exit 17
    }
    if (block_tr != "" && tl ~ block_tr) {
      print "sml-gate: ERROR: PROPOSED_TRANSITION matched BASH4LLM_SML_BLOCK_TRANSITIONS policy" > "/dev/stderr"
      exit 17
    }
  }

  if (gate_log) {
    printf "sml-gate: ADMIT evidence=%s lines=%d\n", ev_val, (end_i - start_i + 1) > "/dev/stderr"
  }

  for (i = start_i; i <= end_i; i++) {
    if (i > start_i) printf "\n"
    printf "%s", lines[i]
  }
}
'

  local norm_out="" norm_text="" awk_rc=0
  local -a ps_in=() ps_out=()
  norm_out="$(
    if (
      if printf '%s' "$raw_text" | LC_ALL=C "$b64_bin" | LC_ALL=C "$fold_bin" -w 64; then
        ps_in=("${PIPESTATUS[@]}")
        [ "${#ps_in[@]}" -eq 3 ] && [ "${ps_in[0]:-1}" -eq 0 ] && [ "${ps_in[1]:-1}" -eq 0 ] && [ "${ps_in[2]:-1}" -eq 0 ]
      else
        exit 17
      fi
    ) | B4L_SML_BLOCK_TR="$block_tr" LC_ALL=C "$awk_bin" \
        -v ver="$SML_SCHEMA_VERSION" \
        -v check_secrets="$check_secrets" \
        -v check_invis="$check_invis" \
        -v unwrap_fences="$unwrap_fences" \
        -v norm_crlf="$norm_crlf" \
        -v fail_on_halt="$fail_on_halt" \
        -v allow_ev="$allow_ev" \
        -v deny_ev="$deny_ev" \
        -v gate_log="$gate_log" \
        "$_awk_gate"; then
      ps_out=("${PIPESTATUS[@]}")
      [ "${#ps_out[@]}" -eq 2 ] && [ "${ps_out[0]:-1}" -eq 0 ] && [ "${ps_out[1]:-1}" -eq 0 ] && printf 'X'
    else
      ps_out=("${PIPESTATUS[@]}")
      [ "${#ps_out[@]}" -eq 2 ] || exit 17
      # Preserve awk exit 13/17 when early exit triggers SIGPIPE upstream
      if [ "${ps_out[1]:-1}" -eq 13 ] || [ "${ps_out[1]:-1}" -eq 17 ]; then exit "${ps_out[1]}"; fi
      if [ "${ps_out[0]:-1}" -ne 0 ]; then exit "${ps_out[0]}"; fi
      exit "${ps_out[1]:-17}"
    fi
  )" || awk_rc=$?

  if [ "$awk_rc" -ne 0 ]; then
    return "$awk_rc"
  fi

  norm_text="${norm_out%X}"
  local raw_cmp="$raw_text"
  raw_cmp="${raw_cmp%$'\012'}"
  if [ "$norm_text" != "$raw_cmp" ]; then
    local b64_transformed=""
    if ! b64_transformed="$(printf '%s' "$norm_text" | _sml_encode_b64)"; then
      _sml_log_err "failed to encode normalized payload"
      return 17
    fi
    printf 'TRANSFORMED_PAYLOAD=%s\n' "$b64_transformed"
  fi
  return 0
}
