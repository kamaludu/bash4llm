#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# =============================================================================
# Bash4LLM⁺ — Bash-first wrapper for the LLM
# File: extras/security/output-sanitizer.sh
# Authority: Architecture Specification (Edition 2026.1)
# Component: Extra Content Safety & Output Sanitizer Engine
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# =============================================================================
# Purpose: Zero-Eval Output Sanitization & Terminal Escape Code Filter

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
fi

_b4l_sanitizer_usage() {
  cat <<'EOF'
Bash4LLM+ Advanced Output Sanitizer (opt-in post-filter)

Usage:
  output-sanitizer.sh [options] < input > output
  . output-sanitizer.sh && sanitize_stream [options] < input > output

Capabilities beyond Core _sanitize_ecma48_utf8():
  - Full ECMA-48 (CSI/OSC/DCS/SOS/PM/APC), C0/C1, Bidi, and RFC 3629 UTF-8
    parity (preserves all valid multi-byte UTF-8 text; never ASCII-truncates)
  - Strips invisible/smuggling Unicode (Tags U+E0000..E007F, Variation
    Selectors U+FE00..FE0F & U+E0100..E01EF, Zero-Width/Format codepoints)
  - Normalizes U+2028/U+2029 and CRLF/stray CR (blocks terminal overwrite)
  - Deterministic secret & credential redaction (PEM keys, API keys, JWT,
    Bearer tokens, URL credentials, explicit secret assignments)

Options:
  --redact-secrets       Redact credentials/private keys (default: on)
  --no-redact            Disable secret redaction
  --strip-invisibles     Strip invisible/smuggling Unicode (default: on)
  --no-invisibles        Keep non-Bidi invisibles (Core Bidi always stripped)
  --normalize-spaces     Convert NBSP & exotic spaces to ASCII space
  --no-normalize-spaces  Keep exotic Unicode spaces (default)
  --strip-cr             Convert CRLF and stray CR to LF (default: on)
  --keep-cr              Preserve raw CR characters
  --strict, --strict-output
                         Enable all filters, normalize spaces, strip U+FFFD
  --no-ansi              Compatibility flag (ECMA-48 stripping always active)
  --max-bytes <N>        Fail-closed (rc=15) if output exceeds N bytes
  --fail-on-finding      Emit sanitized stdout and exit 17 if modified
  --check                Suppress stdout and exit 17 if findings detected
  --report               Emit finding counters to stderr
  --version              Show module version
  -h, --help             Show this help
EOF
}

sanitize_stream() {
  local IFS=$' \t\n'
  local strict_mode=0 redact_secrets=1 strip_invis=1 norm_spaces=0 strip_cr=1
  local fail_on_finding=0 check_only=0 emit_report=0 max_bytes=0
  local b64_bin="" fold_bin="" awk_bin="" opt="" val="" rc=0
  local -a ps=()

  case "${BASH4LLM_STRICT_OUTPUT:-0}" in
    1|true|TRUE|True|yes|YES|Yes)
      strict_mode=1
      norm_spaces=1
      ;;
  esac

  while [ "$#" -gt 0 ]; do
    opt="$1"
    case "$opt" in
      --strict-output|--strict)
        strict_mode=1
        norm_spaces=1
        shift
        ;;
      --redact-secrets) redact_secrets=1; shift ;;
      --no-redact)      redact_secrets=0; shift ;;
      --strip-invisibles) strip_invis=1; shift ;;
      --no-invisibles)    strip_invis=0; shift ;;
      --normalize-spaces)    norm_spaces=1; shift ;;
      --no-normalize-spaces) norm_spaces=0; shift ;;
      --strip-cr) strip_cr=1; shift ;;
      --keep-cr)  strip_cr=0; shift ;;
      --no-ansi)  shift ;;
      --fail-on-finding) fail_on_finding=1; shift ;;
      --check)           check_only=1; fail_on_finding=1; shift ;;
      --report)          emit_report=1; shift ;;
      --max-bytes)
        if [ "$#" -lt 2 ]; then
          printf 'output-sanitizer: ERROR: --max-bytes requires a positive integer\n' >&2
          return 2
        fi
        val="$2"
        if [[ ! "$val" =~ ^[1-9][0-9]{0,11}$ ]] || [ "$((10#$val))" -gt 104857600 ]; then
          printf 'output-sanitizer: ERROR: invalid --max-bytes value (expected integer 1..104857600): %s\n' "$val" >&2
          return 15
        fi
        max_bytes="$((10#$val))"
        shift 2
        ;;
      --max-bytes=*)
        val="${opt#--max-bytes=}"
        if [[ ! "$val" =~ ^[1-9][0-9]{0,11}$ ]] || [ "$((10#$val))" -gt 104857600 ]; then
          printf 'output-sanitizer: ERROR: invalid --max-bytes value (expected integer 1..104857600): %s\n' "$val" >&2
          return 15
        fi
        max_bytes="$((10#$val))"
        shift
        ;;
      --version)
        printf 'output-sanitizer.sh 2.0.0\n'
        return 0
        ;;
      -h|--help)
        _b4l_sanitizer_usage
        return 0
        ;;
      --)
        shift
        if [ "$#" -gt 0 ]; then
          printf 'output-sanitizer: ERROR: unexpected positional argument: %s\n' "$1" >&2
          return 2
        fi
        break
        ;;
      -*)
        printf 'output-sanitizer: ERROR: unknown option: %s\n' "$opt" >&2
        return 2
        ;;
      *)
        printf 'output-sanitizer: ERROR: unexpected positional argument: %s\n' "$opt" >&2
        return 2
        ;;
    esac
  done

  b64_bin="$(type -P base64 2>/dev/null || true)"
  fold_bin="$(type -P fold 2>/dev/null || true)"
  awk_bin="$(type -P awk 2>/dev/null || true)"
  if [ -z "$b64_bin" ] || [ -z "$fold_bin" ] || [ -z "$awk_bin" ]; then
    printf 'output-sanitizer: ERROR: required utility (base64, fold, awk) not found in PATH\n' >&2
    return 15
  fi

  local _awk_prog='
function is_ident(ch) {
  return (ch ~ /^[A-Za-z0-9_]$/)
}

function redact_prefixed(s, pfx_re, body_re, min_len, exact_len, tag,
                         out, rest, pstart, plen, prev_ch, bpos, blen, next_ch, ok) {
  out = ""
  rest = s
  while (match(rest, pfx_re)) {
    pstart = RSTART
    plen = RLENGTH
    ok = 1
    if (pstart > 1) {
      prev_ch = substr(rest, pstart - 1, 1)
      if (is_ident(prev_ch)) ok = 0
    }
    bpos = pstart + plen
    blen = 0
    if (ok) {
      while (bpos + blen <= length(rest) && substr(rest, bpos + blen, 1) ~ body_re) {
        blen++
      }
      if (exact_len > 0) {
        if (blen != exact_len) ok = 0
        else if (bpos + blen <= length(rest)) {
          next_ch = substr(rest, bpos + blen, 1)
          if (is_ident(next_ch)) ok = 0
        }
      } else if (blen < min_len) {
        ok = 0
      }
    }
    if (ok) {
      out = out substr(rest, 1, pstart - 1) tag
      rest = substr(rest, bpos + blen)
      cnt_secrets++
    } else {
      out = out substr(rest, 1, pstart + plen - 1)
      rest = substr(rest, pstart + plen)
    }
  }
  return out rest
}

function redact_jwt(s,   out, rest, mstart, mlen, tok, parts, np, ok) {
  out = ""
  rest = s
  while (match(rest, /eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/)) {
    mstart = RSTART
    mlen = RLENGTH
    ok = 1
    if (mstart > 1 && is_ident(substr(rest, mstart - 1, 1))) ok = 0
    if (mstart + mlen <= length(rest) && is_ident(substr(rest, mstart + mlen, 1))) ok = 0
    if (ok) {
      tok = substr(rest, mstart, mlen)
      np = split(tok, parts, ".")
      if (np != 3 || length(parts[1]) < 10 || length(parts[2]) < 10 || length(parts[3]) < 10) ok = 0
    }
    if (ok) {
      out = out substr(rest, 1, mstart - 1) "[REDACTED:JWT]"
      rest = substr(rest, mstart + mlen)
      cnt_secrets++
    } else {
      out = out substr(rest, 1, mstart + mlen - 1)
      rest = substr(rest, mstart + mlen)
    }
  }
  return out rest
}

function redact_bearer(s,   out, rest, mstart, mlen, bpos, blen, ok, ch) {
  out = ""
  rest = s
  while (match(rest, /[Bb][Ee][Aa][Rr][Ee][Rr][ \t]+/)) {
    mstart = RSTART
    mlen = RLENGTH
    ok = 1
    if (mstart > 1 && is_ident(substr(rest, mstart - 1, 1))) ok = 0
    bpos = mstart + mlen
    blen = 0
    if (ok) {
      if (substr(rest, bpos, 9) == "[REDACTED") ok = 0
      else {
        while (bpos + blen <= length(rest)) {
          ch = substr(rest, bpos + blen, 1)
          if (ch ~ /^[A-Za-z0-9._~+\/=-]$/) blen++
          else break
        }
        if (blen < 12) ok = 0
      }
    }
    if (ok) {
      out = out substr(rest, 1, bpos - 1) "[REDACTED:BEARER_TOKEN]"
      rest = substr(rest, bpos + blen)
      cnt_secrets++
    } else {
      out = out substr(rest, 1, mstart + mlen - 1)
      rest = substr(rest, mstart + mlen)
    }
  }
  return out rest
}

function redact_basic(s,   out, rest, mstart, mlen, bpos, blen, ok, ch) {
  out = ""
  rest = s
  while (match(rest, /[Aa][Uu][Tt][Hh][Oo][Rr][Ii][Zz][Aa][Tt][Ii][Oo][Nn][ \t]*:[ \t]*[Bb][Aa][Ss][Ii][Cc][ \t]+/)) {
    mstart = RSTART
    mlen = RLENGTH
    ok = 1
    if (mstart > 1 && is_ident(substr(rest, mstart - 1, 1))) ok = 0
    bpos = mstart + mlen
    blen = 0
    if (ok) {
      if (substr(rest, bpos, 9) == "[REDACTED") ok = 0
      else {
        while (bpos + blen <= length(rest)) {
          ch = substr(rest, bpos + blen, 1)
          if (ch ~ /^[A-Za-z0-9+\/=_-]$/) blen++
          else break
        }
        if (blen < 8) ok = 0
      }
    }
    if (ok) {
      out = out substr(rest, 1, bpos - 1) "[REDACTED:BASIC_AUTH]"
      rest = substr(rest, bpos + blen)
      cnt_secrets++
    } else {
      out = out substr(rest, 1, mstart + mlen - 1)
      rest = substr(rest, mstart + mlen)
    }
  }
  return out rest
}

function redact_url_userinfo(s,   out, rest, mstart, mlen, apos, i, n, ch, colon_pos, at_pos, user, pass) {
  out = ""
  rest = s
  while (match(rest, /[Hh][Tt][Tt][Pp][Ss]?:\/\//)) {
    mstart = RSTART
    mlen = RLENGTH
    apos = mstart + mlen
    n = length(rest)
    colon_pos = 0
    at_pos = 0
    for (i = apos; i <= n; i++) {
      ch = substr(rest, i, 1)
      if (ch == "@") { at_pos = i; break }
      if (ch == "/" || ch == "?" || ch == "#" || ch == " " || ch == "\t" || ch == "\"" || ch == sq) break
      if (ch == ":" && colon_pos == 0) colon_pos = i
    }
    if (at_pos > 0 && colon_pos > apos && colon_pos + 1 < at_pos) {
      user = substr(rest, apos, colon_pos - apos)
      pass = substr(rest, colon_pos + 1, at_pos - colon_pos - 1)
      if (length(user) > 0 && length(pass) > 0 && substr(pass, 1, 9) != "[REDACTED") {
        out = out substr(rest, 1, colon_pos) "[REDACTED:URL_SECRET]@"
        rest = substr(rest, at_pos + 1)
        cnt_secrets++
        continue
      }
    } else if (at_pos > apos && colon_pos == 0) {
      user = substr(rest, apos, at_pos - apos)
      if (length(user) >= 12 && substr(user, 1, 9) != "[REDACTED") {
        out = out substr(rest, 1, apos - 1) "[REDACTED:URL_SECRET]@"
        rest = substr(rest, at_pos + 1)
        cnt_secrets++
        continue
      }
    }
    out = out substr(rest, 1, mstart + mlen - 1)
    rest = substr(rest, mstart + mlen)
  }
  return out rest
}

function is_secret_kv_name(name,   low) {
  low = tolower(name)
  gsub(/-/, "_", low)
  if (low ~ /^(api_key|apikey|secret|secret_key|access_key|auth_token|access_token|refresh_token|bearer_token|client_secret|private_key|password|passwd|token|subject_token|id_token|device_code|code_verifier)$/) return 1
  if (low ~ /_(api_key|apikey|secret_key|access_key|auth_token|access_token|refresh_token|bearer_token|session_token|oauth_token|private_key|password|passwd|secret|subject_token|id_token|device_code|code_verifier)$/) return 1
  return 0
}

function redact_kv(s,   out, rest, mstart, mlen, ident, pos, n, qk, delim, qv, vstart, vend, val, ch, ok) {
  out = ""
  rest = s
  while (match(rest, /[A-Za-z_][A-Za-z0-9_-]*/)) {
    mstart = RSTART
    mlen = RLENGTH
    ident = substr(rest, mstart, mlen)
    if (!is_secret_kv_name(ident)) {
      out = out substr(rest, 1, mstart + mlen - 1)
      rest = substr(rest, mstart + mlen)
      continue
    }
    n = length(rest)
    pos = mstart + mlen
    qk = ""
    if (pos <= n) {
      ch = substr(rest, pos, 1)
      if (ch == "\"" || ch == sq) { qk = ch; pos++ }
    }
    while (pos <= n && substr(rest, pos, 1) ~ /^[ \t]$/) pos++
    if (pos > n) {
      out = out substr(rest, 1, mstart + mlen - 1)
      rest = substr(rest, mstart + mlen)
      continue
    }
    delim = substr(rest, pos, 1)
    if (delim != "=" && delim != ":") {
      out = out substr(rest, 1, mstart + mlen - 1)
      rest = substr(rest, mstart + mlen)
      continue
    }
    pos++
    while (pos <= n && substr(rest, pos, 1) ~ /^[ \t]$/) pos++
    qv = ""
    if (pos <= n) {
      ch = substr(rest, pos, 1)
      if (ch == "\"" || ch == sq) { qv = ch; pos++ }
    }
    vstart = pos
    vend = pos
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
    ok = 1
    if (length(val) < 12) ok = 0
    else if (val ~ /^\[REDACTED/ || val ~ /^<[^>]+>$/ || val ~ /^\$\{?[A-Za-z_]/ || val ~ /^\*+$/ || val ~ /[ \t]/) ok = 0
    if (ok) {
      out = out substr(rest, 1, vstart - 1) "[REDACTED:CREDENTIAL]"
      rest = substr(rest, vend)
      cnt_secrets++
    } else {
      out = out substr(rest, 1, mstart + mlen - 1)
      rest = substr(rest, mstart + mlen)
    }
  }
  return out rest
}

function redact_pem(s,   out, rest, b_pat, e_pat, b_start, b_end) {
  b_pat = "-----BEGIN ([A-Z0-9 -]*PRIVATE KEY|PGP PRIVATE KEY BLOCK)-----"
  e_pat = "-----END ([A-Z0-9 -]*PRIVATE KEY|PGP PRIVATE KEY BLOCK)-----"
  out = ""
  rest = s
  while (length(rest) > 0) {
    if (in_pem) {
      if (match(rest, e_pat)) {
        in_pem = 0
        rest = substr(rest, RSTART + RLENGTH)
        if (rest == "") {
          suppress_line = 1
          return out
        }
      } else {
        suppress_line = 1
        return out
      }
    } else if (match(rest, b_pat)) {
      b_start = RSTART
      b_end = RSTART + RLENGTH
      out = out substr(rest, 1, b_start - 1) "[REDACTED:PRIVATE_KEY]"
      cnt_secrets++
      rest = substr(rest, b_end)
      if (match(rest, e_pat)) {
        rest = substr(rest, RSTART + RLENGTH)
      } else {
        in_pem = 1
        return out
      }
    } else {
      out = out rest
      break
    }
  }
  return out
}

function redact_line(s) {
  suppress_line = 0
  s = redact_pem(s)
  if (suppress_line) return ""
  s = redact_prefixed(s, "sk-or-v1-", "[A-Za-z0-9]", 32, 0, "[REDACTED:OPENROUTER_KEY]")
  s = redact_prefixed(s, "sk-ant-", "[A-Za-z0-9_-]", 20, 0, "[REDACTED:ANTHROPIC_KEY]")
  s = redact_prefixed(s, "sk-(proj-|svcacct-|admin-)?", "[A-Za-z0-9_-]", 20, 0, "[REDACTED:OPENAI_KEY]")
  s = redact_prefixed(s, "gsk_", "[A-Za-z0-9_-]", 20, 0, "[REDACTED:GROQ_KEY]")
  s = redact_prefixed(s, "hf_", "[A-Za-z0-9]", 20, 0, "[REDACTED:HF_TOKEN]")
  s = redact_prefixed(s, "AIza", "[0-9A-Za-z_-]", 35, 35, "[REDACTED:GOOGLE_KEY]")
  s = redact_prefixed(s, "github_pat_", "[A-Za-z0-9_]", 30, 0, "[REDACTED:GITHUB_TOKEN]")
  s = redact_prefixed(s, "gh[pousr]_", "[A-Za-z0-9]", 30, 0, "[REDACTED:GITHUB_TOKEN]")
  s = redact_prefixed(s, "glpat-", "[A-Za-z0-9_-]", 20, 0, "[REDACTED:GITLAB_TOKEN]")
  s = redact_prefixed(s, "(AKIA|ASIA)", "[0-9A-Z]", 16, 16, "[REDACTED:AWS_KEY_ID]")
  s = redact_prefixed(s, "xox[baprs]-", "[0-9A-Za-z-]", 10, 0, "[REDACTED:SLACK_TOKEN]")
  s = redact_prefixed(s, "[rs]k_(live|test)_", "[0-9A-Za-z]", 16, 0, "[REDACTED:STRIPE_KEY]")
  s = redact_jwt(s)
  s = redact_bearer(s)
  s = redact_basic(s)
  s = redact_url_userinfo(s)
  s = redact_kv(s)
  return s
}

function flush_line(line, add_nl,   nbytes) {
  if (do_redact) line = redact_line(line)
  if (suppress_line) return
  nbytes = length(line) + (add_nl ? 1 : 0)
  if (max_bytes > 0 && emitted_bytes + nbytes > max_bytes) {
    exceeded_max = 1
    exit 15
  }
  emitted_bytes += nbytes
  if (!check_only) {
    if (add_nl) printf "%s\n", line
    else printf "%s", line
    fflush()
  }
}

function emit_ascii(cp) {
  if (pending_cr) {
    pending_cr = 0
    cnt_cr++
    flush_line(cur_line, 1)
    cur_line = ""
    if (cp == 10) return
  }
  if (cp == 10) {
    flush_line(cur_line, 1)
    cur_line = ""
  } else {
    cur_line = cur_line sprintf("%c", cp)
  }
}

function emit_utf8_str(s) {
  if (pending_cr) {
    pending_cr = 0
    cnt_cr++
    flush_line(cur_line, 1)
    cur_line = ""
  }
  cur_line = cur_line s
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

function is_exotic_space(cp) {
  return (cp == 160 || cp == 5760 || (cp >= 8192 && cp <= 8202) || cp == 8239 || cp == 8287 || cp == 12288)
}

function ansi_feed(cp, s) {
  if (st == 5) {
    if (cp == 92 || cp == 156 || cp == 7 || cp == 24 || cp == 26) { st = 0; return }
    if (cp == 27) return
    st = 1
  }
  if (st == 4) {
    if (cp == 7 || cp == 156 || cp == 24 || cp == 26) { st = 0; return }
    if (cp == 27) { st = 5; return }
    if (cp == 155) { st = 3; return }
    return
  }
  if (st == 3) {
    if ((cp >= 48 && cp <= 63) || (cp >= 32 && cp <= 47) || cp == 155) return
    if (cp >= 64 && cp <= 126) { st = 0; return }
    if (cp == 27) { st = 1; return }
    if (cp == 24 || cp == 26 || cp == 156) { st = 0; return }
    if (cp == 144 || cp == 152 || cp == 157 || cp == 158 || cp == 159) { st = 4; return }
    if (cp == 10 || cp == 13) {
      if (cp == 13 && strip_cr) { pending_cr = 1 } else emit_ascii(cp)
    }
    return
  }
  if (st == 2) {
    if (cp >= 32 && cp <= 47) return
    if (cp >= 48 && cp <= 126) { st = 0; return }
    if (cp == 27) { st = 1; return }
    if (cp == 24 || cp == 26 || cp == 156) { st = 0; return }
    if (cp == 155) { st = 3; return }
    if (cp == 144 || cp == 152 || cp == 157 || cp == 158 || cp == 159) { st = 4; return }
    if (cp == 10 || cp == 13) {
      if (cp == 13 && strip_cr) { pending_cr = 1 } else emit_ascii(cp)
    }
    return
  }
  if (st == 1) {
    if (cp == 91 || cp == 155) { st = 3; return }
    if (cp == 80 || cp == 88 || cp == 93 || cp == 94 || cp == 95 || cp == 144 || cp == 152 || cp == 157 || cp == 158 || cp == 159) { st = 4; return }
    if (cp >= 32 && cp <= 47) { st = 2; return }
    if (cp == 27) return
    if (cp == 24 || cp == 26 || cp == 156 || (cp >= 48 && cp <= 126)) { st = 0; return }
    if (cp == 10 || cp == 13) {
      if (cp == 13 && strip_cr) { pending_cr = 1 } else emit_ascii(cp)
    }
    return
  }
  if (cp == 27) { st = 1; cnt_ansi++; return }
  if (cp == 155) { st = 3; cnt_ansi++; return }
  if (cp == 144 || cp == 152 || cp == 157 || cp == 158 || cp == 159) { st = 4; cnt_ansi++; return }
  if (cp == 13) {
    if (strip_cr) {
      if (pending_cr) {
        cnt_cr++
        flush_line(cur_line, 1)
        cur_line = ""
      }
      pending_cr = 1
    } else {
      emit_ascii(13)
    }
    return
  }
  if (cp == 9 || cp == 10 || (cp >= 32 && cp <= 126)) { emit_ascii(cp); return }
  if (cp < 128 || (cp >= 128 && cp <= 159)) { cnt_ctrl++; return }
  if (is_bidi(cp)) { cnt_bidi++; return }
  if (strip_invis) {
    if (cp == 8232 || cp == 8233) {
      cnt_invis++
      emit_ascii(10)
      return
    }
    if (is_extra_invisible(cp)) { cnt_invis++; return }
  }
  if (strict_mode && cp == 65533) { cnt_ctrl++; return }
  if (norm_spaces && is_exotic_space(cp)) {
    cnt_spaces++
    emit_ascii(32)
    return
  }
  emit_utf8_str(s)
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
    if (ok) {
      u_cp = u_cp * 64 + (b - 128)
      u_buf = u_buf sprintf("%c", b)
      u_need--
      if (u_need == 0) { ansi_feed(u_cp, u_buf); u_buf = "" }
      return
    }
    cnt_utf8++
    u_need = 0; u_buf = ""
    if (b >= 128 && b <= 191) return
  }
  if (b < 128) ansi_feed(b, "")
  else if (b >= 128 && b <= 193) { cnt_utf8++ }
  else if (b >= 194 && b <= 223) { u_len = 2; u_need = 1; u_b0 = b; u_cp = b - 192; u_buf = sprintf("%c", b) }
  else if (b >= 224 && b <= 239) { u_len = 3; u_need = 2; u_b0 = b; u_cp = b - 224; u_buf = sprintf("%c", b) }
  else if (b >= 240 && b <= 244) { u_len = 4; u_need = 3; u_b0 = b; u_cp = b - 240; u_buf = sprintf("%c", b) }
  else { cnt_utf8++ }
}

BEGIN {
  sq = sprintf("%c", 39)
  st = 0; u_need = 0; u_len = 0; u_b0 = 0; u_cp = 0; u_buf = ""; qlen = 0
  cur_line = ""; pending_cr = 0; in_pem = 0; suppress_line = 0
  emitted_bytes = 0; exceeded_max = 0
  cnt_ansi = 0; cnt_ctrl = 0; cnt_utf8 = 0; cnt_bidi = 0
  cnt_invis = 0; cnt_spaces = 0; cnt_cr = 0; cnt_secrets = 0
  b64s = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  for (i = 1; i <= 64; i++) b64v[substr(b64s, i, 1)] = i - 1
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
  if (exceeded_max) {
    printf "output-sanitizer: ERROR: sanitized output exceeded --max-bytes limit (%d bytes)\n", max_bytes > "/dev/stderr"
    exit 15
  }
  if (u_need > 0) { cnt_utf8++; u_need = 0; u_buf = "" }
  if (pending_cr) {
    pending_cr = 0
    cnt_cr++
    flush_line(cur_line, 1)
    cur_line = ""
  } else if (cur_line != "") {
    flush_line(cur_line, 0)
    cur_line = ""
  }
  if (emit_report) {
    printf "output-sanitizer: ansi=%d ctrl=%d bad_utf8=%d bidi=%d invis=%d spaces=%d cr=%d secrets=%d\n", \
      cnt_ansi, cnt_ctrl, cnt_utf8, cnt_bidi, cnt_invis, cnt_spaces, cnt_cr, cnt_secrets > "/dev/stderr"
  }
  if (fail_on_finding && (cnt_ansi + cnt_ctrl + cnt_utf8 + cnt_bidi + cnt_invis + cnt_spaces + cnt_cr + cnt_secrets) > 0) {
    exit 17
  }
}
'

  if (
    LC_ALL=C "$b64_bin" | LC_ALL=C "$fold_bin" -w 64
    _ps_in=("${PIPESTATUS[@]}")
    [ "${#_ps_in[@]}" -eq 2 ] && [ "${_ps_in[0]:-1}" -eq 0 ] && [ "${_ps_in[1]:-1}" -eq 0 ]
  ) | LC_ALL=C "$awk_bin" \
      -v strict_mode="$strict_mode" \
      -v do_redact="$redact_secrets" \
      -v strip_invis="$strip_invis" \
      -v norm_spaces="$norm_spaces" \
      -v strip_cr="$strip_cr" \
      -v fail_on_finding="$fail_on_finding" \
      -v check_only="$check_only" \
      -v emit_report="$emit_report" \
      -v max_bytes="$max_bytes" \
      "$_awk_prog"; then
    ps=("${PIPESTATUS[@]}")
  else
    ps=("${PIPESTATUS[@]}")
  fi

  # Preserve awk exit 15 (--max-bytes) when early exit causes SIGPIPE upstream
  if [ "${ps[1]:-1}" -eq 15 ]; then
    return 15
  fi
  if [ "${ps[0]:-1}" -ne 0 ]; then
    return "${ps[0]:-15}"
  fi
  rc="${ps[1]:-1}"
  return "$rc"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  sanitize_stream "$@"
  exit $?
fi
