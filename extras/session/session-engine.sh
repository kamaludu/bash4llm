#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# =============================================================================
# Bash4LLM⁺ — Bash-first wrapper for the LLM
# File: extras/session/session-engine.sh
# Component: Optional Token-Aware Session Engine (history/threads aligned)
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# =============================================================================
# Public API: session_engine_enabled, session_engine_build_window,
#             session_engine_append, session_engine_snapshot
# Invariants: Aligned with Core history/threads/, safe gzip allowlist + byte cap,
#             reverse-chronological segment reading, symlink guards (rc=17),
#             atomic 0600 writes (no cp -f), zero content in jq argv (--rawfile).

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
fi

# --- Defaults (validated at use time) ---
: "${BASH4LLM_SESSION_ENGINE:=on}"
: "${BASH4LLM_SESSION_SEGMENT_MAX_BYTES:=1048576}"
: "${BASH4LLM_SESSION_SEGMENT_MAX_FILES:=100}"
: "${BASH4LLM_SESSION_COMPRESSION_ENABLED:=0}"
: "${BASH4LLM_SESSION_COMPRESSION_CMD:=gzip}"
: "${BASH4LLM_SESSION_MAX_GZ_BYTES:=10485760}"
: "${BASH4LLM_SESSION_TARGET_BYTES:=32768}"
: "${BASH4LLM_SESSION_MIN_MESSAGES:=3}"
: "${BASH4LLM_SESSION_MAX_MESSAGES:=200}"
: "${BASH4LLM_SESSION_DEDUP_ENABLED:=1}"
: "${BASH4LLM_SESSION_DEDUP_WINDOW:=20}"
: "${SESSION_CACHE_ENABLED:=1}"
: "${SESSION_CACHE_TTL_SEC:=30}"

# In-process cache (non-persistent)
declare -A SE_CACHE_SIG=()
declare -A SE_CACHE_WINDOW=()
declare -A SE_CACHE_STORED_TS=()

_se_log() {
  local lvl="${1:-info}" msg="${2:-}"
  if type log_info >/dev/null 2>&1; then
    case "$lvl" in
      info) log_info "SESSION" "$msg" ;;
      warn) log_warn "SESSION" "$msg" ;;
      err)  log_error "SESSION" "$msg" ;;
      sec)  log_error "SEC" "SESSION: $msg" ;;
      *)    printf 'session-engine: %s: %s\n' "$lvl" "$msg" >&2 ;;
    esac
  else
    printf 'session-engine: %s: %s\n' "$lvl" "$msg" >&2
  fi
}

_se_session_dir() {
  if [ -n "${THREAD_DIR:-}" ]; then
    printf '%s' "${THREAD_DIR%/}"
  elif [ -n "${BASH4LLM_HISTORY_DIR:-}" ]; then
    printf '%s' "${BASH4LLM_HISTORY_DIR%/}/threads"
  else
    return 1
  fi
}

_se_validate_sid() {
  local sid="${1:-}"
  if type thread_validate_id >/dev/null 2>&1; then
    thread_validate_id "$sid"
    return $?
  fi
  case "$sid" in
    ""|.|..|*$'\012'*|*$'\015'*) return 1 ;;
  esac
  [[ "$sid" =~ ^[A-Za-z0-9._-]{1,128}$ ]]
}

# Validate bounded non-negative integers fail-closed (avoids 64-bit arithmetic overflow).
_se_validate_int() {
  local name="${1:-VALUE}" raw="${2:-}" def="${3:-0}" min="${4:-0}" max="${5:-104857600}" val=0
  if [ -z "$raw" ]; then
    printf '%s' "$def"
    return 0
  fi
  if [[ ! "$raw" =~ ^[0-9]{1,12}$ ]]; then
    _se_log err "invalid ${name} (expected integer ${min}..${max}): ${raw}"
    return "${BASH4LLM_ERR_TMP:-15}"
  fi
  val="$((10#$raw))"
  if [ "$val" -lt "$min" ] || [ "$val" -gt "$max" ]; then
    _se_log err "invalid ${name} (expected integer ${min}..${max}): ${raw}"
    return "${BASH4LLM_ERR_TMP:-15}"
  fi
  printf '%s' "$val"
  return 0
}

_se_tmpf() {
  local base="${RUN_TMPDIR:-${BASH4LLM_TMPDIR:-}}" f=""
  [ -n "$base" ] && [ ! -L "${base%/}" ] && [ -d "$base" ] && [ -w "$base" ] || return 1
  if type _tmpf >/dev/null 2>&1; then
    _tmpf file "$base" se 2>/dev/null
    return $?
  fi
  f="$( ( umask 077; mktemp "${base%/}/se.XXXXXX" ) 2>/dev/null || true )"
  [ -n "$f" ] && [ ! -L "$f" ] && [ -f "$f" ] || return 1
  chmod 600 "$f" 2>/dev/null || { rm -f -- "$f" 2>/dev/null || true; return 1; }
  printf '%s' "$f"
}

_se_file_size() {
  local f="${1:-}" sz=""
  [ -n "$f" ] && [ ! -L "$f" ] && [ -f "$f" ] || { printf '0'; return 1; }
  if type file_size >/dev/null 2>&1; then
    file_size "$f"
    return $?
  fi
  sz="$(LC_ALL=C wc -c < "$f" 2>/dev/null || true)"
  sz="${sz//[[:space:]]/}"
  [[ "$sz" =~ ^[0-9]+$ ]] || { printf '0'; return 1; }
  printf '%s' "$sz"
}

_se_file_sig() {
  local f="${1:-}"
  [ -n "$f" ] && [ ! -L "$f" ] && [ -f "$f" ] || return 1
  if type _get_file_signature_tuple >/dev/null 2>&1; then
    _get_file_signature_tuple "$f"
    return $?
  fi
  local sz="" mt=""
  sz="$(_se_file_size "$f")" || return 1
  if type _file_mtime >/dev/null 2>&1; then
    mt="$(_file_mtime "$f")" || return 1
  else
    mt="0"
  fi
  printf '%s|%s' "$mt" "$sz"
}

_se_jq() {
  if type _run_clean_env >/dev/null 2>&1; then
    _run_clean_env jq "$@"
  else
    jq "$@"
  fi
}

_se_sha256_str() {
  local s="${1-}" h="" bin=""
  if bin="$(type -P sha256sum 2>/dev/null)" && [ -n "$bin" ]; then
    h="$(printf '%s' "$s" | if type _run_clean_env >/dev/null 2>&1; then _run_clean_env "$bin"; else LC_ALL=C "$bin"; fi 2>/dev/null | awk '{print $1}')" || h=""
  elif type _resolve_openssl_bin >/dev/null 2>&1 && bin="$(_resolve_openssl_bin "any" 2>/dev/null)" && [ -n "$bin" ]; then
    h="$(printf '%s' "$s" | if type _run_clean_env >/dev/null 2>&1; then _run_clean_env "$bin" dgst -sha256 -r; else LC_ALL=C "$bin" dgst -sha256 -r; fi 2>/dev/null | awk '{print $1}')" || h=""
  elif bin="$(type -P shasum 2>/dev/null)" && [ -n "$bin" ]; then
    h="$(printf '%s' "$s" | if type _run_clean_env >/dev/null 2>&1; then _run_clean_env "$bin" -a 256; else LC_ALL=C "$bin" -a 256; fi 2>/dev/null | awk '{print $1}')" || h=""
  fi
  h="${h,,}"
  [[ "$h" =~ ^[0-9a-f]{64}$ ]] || return 1
  printf '%s' "$h"
}

_se_resolve_gzip() {
  local cmd="${BASH4LLM_SESSION_COMPRESSION_CMD:-gzip}" bin=""
  case "$cmd" in
    ""|gzip) ;;
    *)
      _se_log sec "Disallowed BASH4LLM_SESSION_COMPRESSION_CMD (only 'gzip' allowed): $cmd"
      return "${BASH4LLM_ERR_SEC:-17}"
      ;;
  esac
  bin="$(type -P gzip 2>/dev/null || true)"
  [ -n "$bin" ] && [ -x "$bin" ] && [ ! -d "$bin" ] || return 1
  printf '%s' "$bin"
}

# Lists segments in reverse chronological order (newest first: active .ndjson, then highest rotated idx -> 001).
# Output: NUL-separated paths (safe for any valid directory path).
_se_list_segments_rev0() {
  local sid="${1:-}" dir="" active="" f="" bn="" stem="" idx="" rec=""
  local -a entries=() sorted=()
  dir="$(_se_session_dir)" || return 1
  [ -n "$sid" ] || return 1
  if [ -L "$dir" ] || { [ -e "$dir" ] && [ ! -d "$dir" ]; }; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  [ -d "$dir" ] || return 0

  active="${dir}/${sid}.ndjson"
  if [ -L "$active" ] || { [ -e "$active" ] && [ ! -f "$active" ]; }; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  [ -f "$active" ] && printf '%s\000' "$active"

  for f in "${dir}/${sid}."*.ndjson "${dir}/${sid}."*.ndjson.gz; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    bn="$(basename -- "$f")"
    stem="${bn#"${sid}."}"
    [ "$stem" != "$bn" ] || continue
    idx="${stem%.ndjson.gz}"
    if [ "$idx" = "$stem" ]; then
      idx="${stem%.ndjson}"
      [ "$idx" != "$stem" ] || continue
    fi
    [[ "$idx" =~ ^[0-9]+$ ]] || continue
    if [ -L "$f" ] || [ ! -f "$f" ]; then
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    entries+=("$((10#$idx))|${f}")
  done

  if [ "${#entries[@]}" -gt 0 ]; then
    while IFS= read -r rec; do
      [ -n "$rec" ] || continue
      sorted+=("${rec#*|}")
    done < <(printf '%s\n' "${entries[@]}" | LC_ALL=C sort -t'|' -k1,1nr)
    for f in ${sorted[@]+"${sorted[@]}"}; do
      printf '%s\000' "$f"
    done
  fi
  return 0
}

# Safely decompresses a .gz segment into <dst> with strict decompression byte cap.
# Return codes: 0=ok, 1=error/corrupt/missing gzip, 17=symlink or gzip bomb (> max_gz bytes).
_se_decompress_safe() {
  local src="${1:-}" dst="${2:-}" gzip_bin="" max_gz=""
  local out_sz=0 rc_gz=0 rc_cap=0
  local -a ps=()
  max_gz="$(_se_validate_int "BASH4LLM_SESSION_MAX_GZ_BYTES" "${BASH4LLM_SESSION_MAX_GZ_BYTES:-}" 10485760 1 104857600)" || return $?
  if [ -L "$src" ] || [ ! -f "$src" ] || [ ! -r "$src" ] || [ -L "$dst" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  gzip_bin="$(_se_resolve_gzip)" || return $?

  if type _has_head_c_bin >/dev/null 2>&1 && _has_head_c_bin; then
    if (if type _run_clean_env >/dev/null 2>&1; then _run_clean_env "$gzip_bin" -dc -- "$src"; else LC_ALL=C "$gzip_bin" -dc -- "$src"; fi 2>/dev/null) \
       | "$BASH4LLM_HEAD_C_BIN" -c "$((max_gz + 1))" > "$dst"; then
      ps=("${PIPESTATUS[@]}")
    else
      ps=("${PIPESTATUS[@]}")
    fi
    rc_gz="${ps[0]:-1}"
    rc_cap="${ps[1]:-1}"
    out_sz="$(_se_file_size "$dst" 2>/dev/null || echo 0)"
    if [ "${out_sz:-0}" -gt "$max_gz" ]; then
      _se_log sec "Compressed segment exceeded ${max_gz} byte cap (possible gzip bomb): $src"
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    [ "$rc_gz" -eq 0 ] && [ "$rc_cap" -eq 0 ] || return 1
  else
    if (if type _run_clean_env >/dev/null 2>&1; then _run_clean_env "$gzip_bin" -dc -- "$src"; else LC_ALL=C "$gzip_bin" -dc -- "$src"; fi 2>/dev/null) \
       | B4L_CAP="$max_gz" LC_ALL=C awk '{ sz += length($0) + 1; if (sz > ENVIRON["B4L_CAP"] + 0) exit 2; print }' > "$dst"; then
      ps=("${PIPESTATUS[@]}")
    else
      ps=("${PIPESTATUS[@]}")
    fi
    rc_gz="${ps[0]:-1}"
    rc_cap="${ps[1]:-1}"
    if [ "$rc_cap" -eq 2 ]; then
      _se_log sec "Compressed segment exceeded ${max_gz} byte cap (possible gzip bomb): $src"
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    [ "$rc_gz" -eq 0 ] && [ "$rc_cap" -eq 0 ] || return 1
  fi
  chmod 600 "$dst" 2>/dev/null || return 1
  return 0
}

_se_compress_segment() {
  local seg="${1:-}" seg_dir="" gzip_bin="" tmpc="" gz_dst="" grc=0
  [ "${BASH4LLM_SESSION_COMPRESSION_ENABLED:-0}" = "1" ] || return 0
  if [ -L "$seg" ] || { [ -e "$seg" ] && [ ! -f "$seg" ]; }; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  [ -f "$seg" ] || return 0
  gz_dst="${seg}.gz"
  if [ -L "$gz_dst" ] || { [ -e "$gz_dst" ] && [ ! -f "$gz_dst" ]; }; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  gzip_bin="$(_se_resolve_gzip)" || grc=$?
  if [ "$grc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$grc" -ne 0 ]; then
    _se_log warn "gzip not available; skipping segment compression"
    return 0
  fi

  seg_dir="$(dirname -- "$seg")"
  tmpc="$( ( umask 077; mktemp "${seg_dir%/}/.se-gz.XXXXXX" ) 2>/dev/null || true )"
  [ -n "$tmpc" ] && [ ! -L "$tmpc" ] && [ -f "$tmpc" ] || return 1

  if ! (if type _run_clean_env >/dev/null 2>&1; then _run_clean_env "$gzip_bin" -c -- "$seg"; else LC_ALL=C "$gzip_bin" -c -- "$seg"; fi 2>/dev/null) > "$tmpc"; then
    rm -f -- "$tmpc" 2>/dev/null || true
    return 1
  fi
  if ! (if type _run_clean_env >/dev/null 2>&1; then _run_clean_env "$gzip_bin" -t -- "$tmpc"; else LC_ALL=C "$gzip_bin" -t -- "$tmpc"; fi >/dev/null 2>&1); then
    rm -f -- "$tmpc" 2>/dev/null || true
    return 1
  fi
  if ! chmod 600 "$tmpc" 2>/dev/null; then
    rm -f -- "$tmpc" 2>/dev/null || true
    return 1
  fi
  if [ -L "$gz_dst" ] || { [ -e "$gz_dst" ] && [ ! -f "$gz_dst" ]; }; then
    rm -f -- "$tmpc" 2>/dev/null || true
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if ! mv -f -- "$tmpc" "$gz_dst" 2>/dev/null; then
    rm -f -- "$tmpc" 2>/dev/null || true
    return 1
  fi
  if [ -s "$gz_dst" ] && [ ! -L "$seg" ]; then
    rm -f -- "$seg" 2>/dev/null || true
  fi
  return 0
}

_se_rotate_locked() {
  local session_file="${1:-}" max_bytes="${2:-1048576}"
  local dir="" base="" sz=0 max=0 p="" bn="" stem="" idx="" next=0 nextp="" dest=""
  if [ -L "$session_file" ] || { [ -e "$session_file" ] && [ ! -f "$session_file" ]; }; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  [ -f "$session_file" ] || return 0
  sz="$(_se_file_size "$session_file")" || return 1
  [ "$sz" -gt "$max_bytes" ] || return 0

  dir="$(dirname -- "$session_file")"
  base="$(basename -- "$session_file" .ndjson)"
  for p in "${dir}/${base}."*.ndjson "${dir}/${base}."*.ndjson.gz; do
    [ -e "$p" ] || [ -L "$p" ] || continue
    bn="$(basename -- "$p")"
    stem="${bn#"${base}."}"
    [ "$stem" != "$bn" ] || continue
    idx="${stem%.ndjson.gz}"
    if [ "$idx" = "$stem" ]; then
      idx="${stem%.ndjson}"
      [ "$idx" != "$stem" ] || continue
    fi
    [[ "$idx" =~ ^[0-9]+$ ]] || continue
    if [ "$((10#$idx))" -gt "$max" ]; then max="$((10#$idx))"; fi
  done
  next=$((max + 1))
  nextp="$(printf '%03d' "$next")"
  dest="${dir}/${base}.${nextp}.ndjson"
  if [ -L "$dest" ] || [ -e "$dest" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  mv -f -- "$session_file" "$dest" || return 1
  chmod 600 "$dest" 2>/dev/null || return 1
  return 0
}

_se_rotate_and_compress_locked() {
  local session_file="${1:-}" max_bytes="${2:-1048576}" max_files="${3:-100}"
  local r_rc=0 dir="" base="" p="" bn="" stem="" idx="" excess=0 c_rc=0 rec="" i=0
  local -a uncomp=() sorted_uncomp=()

  _se_rotate_locked "$session_file" "$max_bytes" || r_rc=$?
  [ "$r_rc" -eq 0 ] || return "$r_rc"

  if [ "${BASH4LLM_SESSION_COMPRESSION_ENABLED:-0}" = "1" ]; then
    dir="$(dirname -- "$session_file")"
    base="$(basename -- "$session_file" .ndjson)"
    for p in "${dir}/${base}."*.ndjson; do
      [ -e "$p" ] || [ -L "$p" ] || continue
      bn="$(basename -- "$p")"
      stem="${bn#"${base}."}"
      [ "$stem" != "$bn" ] || continue
      idx="${stem%.ndjson}"
      [ "$idx" != "$stem" ] || continue
      [[ "$idx" =~ ^[0-9]+$ ]] || continue
      uncomp+=("$((10#$idx))|${p}")
    done
    if [ "${#uncomp[@]}" -gt "$max_files" ]; then
      excess=$(( ${#uncomp[@]} - max_files ))
      while IFS= read -r rec; do
        [ -n "$rec" ] || continue
        sorted_uncomp+=("${rec#*|}")
      done < <(printf '%s\n' "${uncomp[@]}" | LC_ALL=C sort -t'|' -k1,1n)
      for ((i = 0; i < excess; i++)); do
        c_rc=0
        _se_compress_segment "${sorted_uncomp[$i]}" || c_rc=$?
        if [ "$c_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
          return "${BASH4LLM_ERR_SEC:-17}"
        elif [ "$c_rc" -ne 0 ]; then
          _se_log warn "failed to compress segment ${sorted_uncomp[$i]}"
        fi
      done
    fi
  fi
  return 0
}

_se_segment_rotate_if_needed() {
  local session_file="${1:-}" max_bytes="" max_files="" lockfile=""
  lockfile="${session_file}.lock"
  local sz=0 r_rc=0

  max_bytes="$(_se_validate_int "BASH4LLM_SESSION_SEGMENT_MAX_BYTES" "${BASH4LLM_SESSION_SEGMENT_MAX_BYTES:-}" 1048576 1 104857600)" || return $?
  max_files="$(_se_validate_int "BASH4LLM_SESSION_SEGMENT_MAX_FILES" "${BASH4LLM_SESSION_SEGMENT_MAX_FILES:-}" 100 1 10000)" || return $?
  if [ -L "$session_file" ] || { [ -e "$session_file" ] && [ ! -f "$session_file" ]; }; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  [ -f "$session_file" ] || return 0
  sz="$(_se_file_size "$session_file")" || return 1
  [ "$sz" -gt "$max_bytes" ] || return 0

  lock_exec "$lockfile" 10 -- _se_rotate_and_compress_locked "$session_file" "$max_bytes" "$max_files" || r_rc=$?
  if [ "$r_rc" -ne 0 ]; then
    [ "$r_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ] && return "${BASH4LLM_ERR_SEC:-17}"
    _se_log err "segment rotation failed for $session_file"
    return 1
  fi
  return 0
}

_se_append_locked() {
  local tfile="${1:-}" line="${2:-}" mid="${3:-}"
  if [ -L "$tfile" ] || { [ -e "$tfile" ] && [ ! -f "$tfile" ]; }; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ ! -f "$tfile" ]; then
    ( umask 077; : > "$tfile" ) 2>/dev/null || return 1
    chmod 600 "$tfile" 2>/dev/null || return 1
  fi
  if [ -n "$mid" ] && grep -F -q -- "\"id\":\"${mid}\"" "$tfile" 2>/dev/null; then
    return 0
  fi
  printf '%s\012' "$line" >> "$tfile" || return 1
  chmod 600 "$tfile" 2>/dev/null || return 1
  return 0
}

_se_dedupe_check() {
  local session_file="${1:-}" role="${2:-}" content="${3:-}" window="${4:-20}"
  local tmp="" f_cnt="" rc=1
  window="$(_se_validate_int "BASH4LLM_SESSION_DEDUP_WINDOW" "$window" 20 1 1000)" || return 1
  if [ -L "$session_file" ] || [ ! -f "$session_file" ]; then
    return 1
  fi
  tmp="$(_se_tmpf)" || return 1
  f_cnt="$(_se_tmpf)" || { rm -f -- "$tmp" 2>/dev/null || true; return 1; }
  if ! tail -n "$window" "$session_file" 2>/dev/null > "$tmp"; then
    rm -f -- "$tmp" "$f_cnt" 2>/dev/null || true
    return 1
  fi
  if ! printf '%s' "$content" > "$f_cnt" 2>/dev/null; then
    rm -f -- "$tmp" "$f_cnt" 2>/dev/null || true
    return 1
  fi
  _se_jq -s -R -e --arg r "$role" --rawfile c "$f_cnt" '
    [split("\n")[] | select(length > 0) | try fromjson catch null
     | select(type == "object" and .role == $r and (.content // "") == $c and (.meta?.ignored != true))]
    | length > 0
  ' "$tmp" >/dev/null 2>&1
  rc=$?
  rm -f -- "$tmp" "$f_cnt" 2>/dev/null || true
  return "$rc"
}

_se_invalidate_cache_for_sid() {
  local sid="${1:-}" k=""
  [ "${#SE_CACHE_WINDOW[@]}" -gt 0 ] || return 0
  for k in "${!SE_CACHE_WINDOW[@]}"; do
    case "$k" in
      "${sid}"\|*) unset "SE_CACHE_WINDOW[$k]" "SE_CACHE_SIG[$k]" "SE_CACHE_STORED_TS[$k]" ;;
    esac
  done
}

# --- Public API: session_engine_enabled ---
session_engine_enabled() {
  if [ "${BASH4LLM_SESSION_ENGINE:-on}" = "off" ]; then return 1; fi
  local se_dir="${BASH4LLM_EXTRAS_DIR:-}"
  se_dir="${se_dir%/}/session"
  if [ -z "${BASH4LLM_EXTRAS_DIR:-}" ] || [ -L "$se_dir" ] || [ ! -d "$se_dir" ]; then
    return 1
  fi
  if [ -z "${BASH4LLM_HISTORY_DIR:-}" ] && [ -z "${THREAD_DIR:-}" ]; then
    return 1
  fi
  if [ -z "${RUN_TMPDIR:-}" ] && [ -z "${BASH4LLM_TMPDIR:-}" ]; then
    _se_log warn "session engine disabled: RUN_TMPDIR/BASH4LLM_TMPDIR not set"
    return 1
  fi
  return 0
}

# --- Public API: session_engine_append <session_id> <role> <content> <meta_json> ---
session_engine_append() {
  local sid="${1:-}" role="${2:-}" content="${3-}" meta_json="${4:-}"
  local sess_dir="" session_file="" lockfile="" marker_dir="" created_marker=0
  local f_cnt="" meta_line="{}" ts="" hash="" message_id="" line="" mark_ignored=0
  local _rot_rc=0 _app_rc=0 _m_pid="${BASHPID:-$$}" _m_ts="" _m_ok=0 _m_fail=""

  if is_truthy "${DRY_RUN:-0}"; then
    return 0
  fi
  if ! _se_validate_sid "$sid"; then
    _se_log sec "append: invalid session id rejected"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  case "$role" in user|assistant|system) ;; *) role="user" ;; esac

  sess_dir="$(_se_session_dir)" || return 1
  if [ -L "$sess_dir" ] || { [ -e "$sess_dir" ] && [ ! -d "$sess_dir" ]; }; then
    _se_log sec "append: symlink or non-directory on session dir: $sess_dir"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if type _verify_path_no_symlinks >/dev/null 2>&1; then
    _verify_path_no_symlinks "$sess_dir" 1 || return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if type safe_mkdir >/dev/null 2>&1; then
    safe_mkdir "$sess_dir" 700 || return $?
  else
    ( umask 077; mkdir -p -- "$sess_dir" ) 2>/dev/null || return 1
    chmod 700 "$sess_dir" 2>/dev/null || return 1
  fi

  session_file="${sess_dir}/${sid}.ndjson"
  lockfile="${session_file}.lock"
  if [ -L "$session_file" ] || { [ -e "$session_file" ] && [ ! -f "$session_file" ]; }; then
    _se_log sec "append: symlink or non-regular session file: $session_file"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi

  if type ensure_run_tmpdir >/dev/null 2>&1; then
    ensure_run_tmpdir >/dev/null 2>&1 || { _se_log err "append: cannot ensure RUN_TMPDIR"; return 1; }
  fi

  _se_segment_rotate_if_needed "$session_file" || _rot_rc=$?
  if [ "$_rot_rc" -ne 0 ]; then
    [ "$_rot_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ] && return "${BASH4LLM_ERR_SEC:-17}"
    return 1
  fi

  if [ "${BASH4LLM_SESSION_DEDUP_ENABLED:-1}" = "1" ]; then
    if _se_dedupe_check "$session_file" "$role" "$content" "${BASH4LLM_SESSION_DEDUP_WINDOW:-20}"; then
      mark_ignored=1
    fi
  fi

  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  hash="$(_se_sha256_str "${role}|${content}" 2>/dev/null || true)"

  if [ -n "$meta_json" ]; then
    meta_line="$(printf '%s' "$meta_json" | _se_jq -c 'if type == "object" then . else {} end' 2>/dev/null || printf '%s' '{}')"
    [ -n "$meta_line" ] || meta_line="{}"
  fi
  message_id="$(printf '%s' "$meta_line" | _se_jq -r '.id // empty' 2>/dev/null || true)"
  message_id="${message_id//[^A-Za-z0-9._-]/}"
  if [ "$mark_ignored" -eq 1 ]; then
    meta_line="$(printf '%s' "$meta_line" | _se_jq -c '. + {ignored:true}' 2>/dev/null || printf '%s' "$meta_line")"
  fi

  f_cnt="$(_se_tmpf)" || return 1
  if ! printf '%s' "$content" > "$f_cnt" 2>/dev/null; then
    rm -f -- "$f_cnt" 2>/dev/null || true
    return 1
  fi
  line="$(_se_jq -c -n \
    --arg ts "$ts" \
    --arg role "$role" \
    --rawfile content "$f_cnt" \
    --arg hash "$hash" \
    --arg schema "1" \
    --arg mid "$message_id" \
    --argjson meta "$meta_line" \
    '{ts:$ts, role:$role, content:$content, hash:$hash, schema_version:$schema, meta:($meta + (if $mid != "" then {id:$mid} else {} end))}')" || {
    rm -f -- "$f_cnt" 2>/dev/null || true
    _se_log err "append: failed to compose JSON line"
    return 1
  }
  rm -f -- "$f_cnt" 2>/dev/null || true

  # Idempotency marker shared with Core thread_append namespace
  if [ -n "$message_id" ]; then
    marker_dir="${RUN_TMPDIR:-$BASH4LLM_TMPDIR}/thread-msg-${message_id}.lockdir"
    if [ -L "$marker_dir" ]; then
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    if ( umask 077; mkdir -- "$marker_dir" ) 2>/dev/null; then
      _m_ok=0
      if (
        umask 077
        printf -v _m_ts '%(%s)T' -1 || exit 1
        [[ "$_m_ts" =~ ^[1-9][0-9]*$ ]] || exit 1
        printf '%s\012' "$_m_ts" > "${marker_dir}/owner.ts" || exit 1
        printf '%s\012' "$_m_pid" > "${marker_dir}/owner.pid" || exit 1
      ); then
        _m_ok=1
      fi
      if [ "$_m_ok" -ne 1 ]; then
        rm -f -- "${marker_dir}/owner.pid" "${marker_dir}/owner.ts" 2>/dev/null || true
        _m_fail="${marker_dir}.fail.${_m_pid}.${RANDOM:-0}"
        if [ ! -L "$marker_dir" ] && [ ! -e "$_m_fail" ] && [ ! -L "$_m_fail" ] && mv -- "$marker_dir" "$_m_fail" 2>/dev/null; then
          rm -rf -- "$_m_fail" 2>/dev/null || true
        fi
        return "${BASH4LLM_ERR_TMP:-15}"
      fi
      chmod 700 "$marker_dir" 2>/dev/null || true
      created_marker=1
    else
      if [ -L "$marker_dir" ]; then
        return "${BASH4LLM_ERR_SEC:-17}"
      fi
      _se_log info "append skipped: marker exists for message_id $message_id"
      return 0
    fi
  fi

  lock_exec "$lockfile" "${BASH4LLM_LOCK_TIMEOUT_HISTORY:-10}" -- _se_append_locked "$session_file" "$line" "$message_id" || _app_rc=$?
  if [ "$_app_rc" -ne 0 ]; then
    if [ "$created_marker" -eq 1 ] && [ ! -L "$marker_dir" ]; then
      rm -rf -- "$marker_dir" 2>/dev/null || true
    fi
    [ "$_app_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ] && return "${BASH4LLM_ERR_SEC:-17}"
    _se_log err "append: failed to write to $session_file (rc=$_app_rc)"
    return 1
  fi

  if [ "$created_marker" -eq 1 ] && [ ! -L "$marker_dir" ]; then
    ( umask 077; touch "${marker_dir}/done" ) 2>/dev/null || true
  fi

  _se_invalidate_cache_for_sid "$sid"

  # Update thread metadata while the active segment still holds the new turn (before rotation)
  if type _thread_meta_and_index_locked >/dev/null 2>&1 && [ -n "${HISTORY_LOCK:-}" ]; then
    lock_exec "$HISTORY_LOCK" 10 -- _thread_meta_and_index_locked "$sid" "$session_file" "true" "" \
      || _se_log warn "failed to update thread meta/index for $sid"
  fi

  _rot_rc=0
  _se_segment_rotate_if_needed "$session_file" || _rot_rc=$?
  if [ "$_rot_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_rot_rc" -ne 0 ]; then
    _se_log warn "append: post-append rotation failed for $session_file"
  fi

  return 0
}

# --- Public API: session_engine_build_window <session_id> <N> <target_bytes> <out_file> ---
# Option A: N > 0 -> last N non-ignored messages (reverse scan across segments incl. .gz).
# Option B: N = 0 -> reverse weight-based accumulation (UTF-8 bytes) up to target_bytes.
session_engine_build_window() {
  local sid="${1:-}" N="${2:-0}" target_bytes="${3:-}" out="${4:-}"
  local target="" min_msgs="" max_msgs="" ttl="" params_hash="" cache_key="" seg_sig=""
  local seg="" seg_list_rc=0 work_seg="" is_tmp_seg=0 d_rc=0 stop_flag="false"
  local state_f="" state_tmp="" out_tmp="" out_dir="" now="" stored_ts=""
  local -a seg_arr=()

  if ! _se_validate_sid "$sid"; then
    _se_log sec "build_window: invalid session id rejected"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  [ -n "$out" ] || { _se_log err "build_window: missing out file"; return 1; }
  if [ -L "$out" ] || { [ -e "$out" ] && [ ! -f "$out" ]; }; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if type _verify_path_no_symlinks >/dev/null 2>&1; then
    _verify_path_no_symlinks "$out" 1 || return "${BASH4LLM_ERR_SEC:-17}"
  fi

  N="$(_se_validate_int "N" "${N:-}" 0 0 100000)" || return $?
  target="$(_se_validate_int "target_bytes" "${target_bytes:-${BASH4LLM_SESSION_TARGET_BYTES:-}}" 32768 1 104857600)" || return $?
  min_msgs="$(_se_validate_int "BASH4LLM_SESSION_MIN_MESSAGES" "${BASH4LLM_SESSION_MIN_MESSAGES:-}" 3 0 10000)" || return $?
  max_msgs="$(_se_validate_int "BASH4LLM_SESSION_MAX_MESSAGES" "${BASH4LLM_SESSION_MAX_MESSAGES:-}" 200 1 10000)" || return $?
  [ "$min_msgs" -le "$max_msgs" ] || min_msgs="$max_msgs"
  ttl="$(_se_validate_int "SESSION_CACHE_TTL_SEC" "${SESSION_CACHE_TTL_SEC:-}" 30 0 86400)" || return $?

  if type ensure_run_tmpdir >/dev/null 2>&1; then
    ensure_run_tmpdir >/dev/null 2>&1 || return 1
  fi

  while IFS= read -r -d '' seg; do
    [ -n "$seg" ] && seg_arr+=("$seg")
  done < <(_se_list_segments_rev0 "$sid") || seg_list_rc=$?
  if [ "$seg_list_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  # Re-check directory/segment symlink violations explicitly (process substitution masks rc in Bash)
  _se_list_segments_rev0 "$sid" >/dev/null || seg_list_rc=$?
  if [ "$seg_list_rc" -ne 0 ]; then
    [ "$seg_list_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ] && return "${BASH4LLM_ERR_SEC:-17}"
    return 1
  fi

  out_dir="$(dirname -- "$out")"
  if [ ! -d "$out_dir" ]; then
    if type safe_mkdir >/dev/null 2>&1; then
      safe_mkdir "$out_dir" 700 || return $?
    else
      ( umask 077; mkdir -p -- "$out_dir" ) 2>/dev/null || return 1
    fi
  fi

  if [ "${#seg_arr[@]}" -eq 0 ]; then
    out_tmp="$( ( umask 077; mktemp "${out_dir%/}/.se-win.XXXXXX" ) 2>/dev/null || true )"
    [ -n "$out_tmp" ] && [ ! -L "$out_tmp" ] || return 1
    printf '%s' '{"messages":[]}' > "$out_tmp" 2>/dev/null && chmod 600 "$out_tmp" 2>/dev/null || { rm -f -- "$out_tmp" 2>/dev/null || true; return 1; }
    if [ -L "$out" ] || { [ -e "$out" ] && [ ! -f "$out" ]; }; then
      rm -f -- "$out_tmp" 2>/dev/null || true; return "${BASH4LLM_ERR_SEC:-17}"
    fi
    mv -f -- "$out_tmp" "$out" 2>/dev/null || { rm -f -- "$out_tmp" 2>/dev/null || true; return 1; }
    return 0
  fi

  # Compute full multi-segment signature; disable cache if any segment stat fails
  local _s_one="" _sig_all="" _sig_ok=1
  for seg in "${seg_arr[@]}"; do
    if _s_one="$(_se_file_sig "$seg" 2>/dev/null)" && [ -n "$_s_one" ]; then
      _sig_all+="${seg}:${_s_one};"
    else
      _sig_ok=0
      break
    fi
  done
  params_hash="$(_se_sha256_str "${N}|${target}|${min_msgs}|${max_msgs}" 2>/dev/null || printf '%s_%s_%s_%s' "$N" "$target" "$min_msgs" "$max_msgs")"
  cache_key="${sid}|${params_hash}"

  if [ "$_sig_ok" -eq 1 ] && [ "$ttl" -gt 0 ] && [ "${SESSION_CACHE_ENABLED:-1}" = "1" ] && ! is_truthy "${DRY_RUN:-0}"; then
    stored_ts="${SE_CACHE_STORED_TS[$cache_key]:-}"
    printf -v now '%(%s)T' -1 2>/dev/null || now=0
    if [ "${SE_CACHE_SIG[$cache_key]:-}" = "$_sig_all" ] && [ -n "${SE_CACHE_WINDOW[$cache_key]:-}" ]; then
      if [[ "$stored_ts" =~ ^[1-9][0-9]*$ ]] && [ $((now - stored_ts)) -le "$ttl" ]; then
        out_tmp="$( ( umask 077; mktemp "${out_dir%/}/.se-win.XXXXXX" ) 2>/dev/null || true )"
        [ -n "$out_tmp" ] && [ ! -L "$out_tmp" ] || return 1
        printf '%s' "${SE_CACHE_WINDOW[$cache_key]}" > "$out_tmp" 2>/dev/null && chmod 600 "$out_tmp" 2>/dev/null || { rm -f -- "$out_tmp" 2>/dev/null || true; return 1; }
        if [ -L "$out" ] || { [ -e "$out" ] && [ ! -f "$out" ]; }; then
          rm -f -- "$out_tmp" 2>/dev/null || true; return "${BASH4LLM_ERR_SEC:-17}"
        fi
        mv -f -- "$out_tmp" "$out" 2>/dev/null || { rm -f -- "$out_tmp" 2>/dev/null || true; return 1; }
        return 0
      fi
    fi
  fi

  state_f="$(_se_tmpf)" || return 1
  state_tmp="$(_se_tmpf)" || { rm -f -- "$state_f" 2>/dev/null || true; return 1; }
  printf '%s' '{"acc":[],"bytes":0,"count":0,"stop":false}' > "$state_f" 2>/dev/null || { rm -f -- "$state_f" "$state_tmp" 2>/dev/null || true; return 1; }

  for seg in "${seg_arr[@]}"; do
    work_seg="$seg"
    is_tmp_seg=0
    case "$seg" in
      *.gz)
        work_seg="$(_se_tmpf)" || { rm -f -- "$state_f" "$state_tmp" 2>/dev/null || true; return 1; }
        is_tmp_seg=1
        d_rc=0
        _se_decompress_safe "$seg" "$work_seg" || d_rc=$?
        if [ "$d_rc" -ne 0 ]; then
          rm -f -- "$work_seg" "$state_f" "$state_tmp" 2>/dev/null || true
          [ "$d_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ] && return "${BASH4LLM_ERR_SEC:-17}"
          return 1
        fi
        ;;
      *)
        if [ -L "$seg" ] || [ ! -f "$seg" ] || [ ! -r "$seg" ]; then
          rm -f -- "$state_f" "$state_tmp" 2>/dev/null || true
          return "${BASH4LLM_ERR_SEC:-17}"
        fi
        ;;
    esac

    if [ "$N" -gt 0 ]; then
      if ! _se_jq -s -R -c --slurpfile st "$state_f" --argjson n "$N" '
        ( [ split("\n")[] | select(length > 0) | try fromjson catch null
            | select(type == "object" and (.meta?.ignored != true)) ]
          | reverse
          | map({
              role: (if .role == "user" or .role == "assistant" or .role == "system" then .role else "user" end),
              content: (if (.content | type) == "string" then .content elif .content == null then "" else (.content | tostring) end)
            })
        ) as $items |
        reduce $items[] as $msg ($st[0];
          if .stop then .
          elif .count >= $n then .stop = true
          else .acc += [$msg] | .count += 1 | (if .count >= $n then .stop = true else . end)
          end
        )
      ' "$work_seg" > "$state_tmp" 2>/dev/null; then
        [ "$is_tmp_seg" -eq 1 ] && rm -f -- "$work_seg" 2>/dev/null || true
        rm -f -- "$state_f" "$state_tmp" 2>/dev/null || true
        return 1
      fi
    else
      if ! _se_jq -s -R -c --slurpfile st "$state_f" --argjson min "$min_msgs" --argjson max "$max_msgs" --argjson target "$target" '
        ( [ split("\n")[] | select(length > 0) | try fromjson catch null
            | select(type == "object" and (.meta?.ignored != true)) ]
          | reverse
          | map({
              role: (if .role == "user" or .role == "assistant" or .role == "system" then .role else "user" end),
              content: (if (.content | type) == "string" then .content elif .content == null then "" else (.content | tostring) end)
            })
        ) as $items |
        reduce $items[] as $msg ($st[0];
          if .stop then .
          else
            (($msg.role | utf8bytelength) + ($msg.content | utf8bytelength)) as $w |
            if .count < $min then
              .acc += [$msg] | .bytes += $w | .count += 1
            elif .count >= $max then
              .stop = true
            elif (.bytes + $w) <= $target then
              .acc += [$msg] | .bytes += $w | .count += 1
            else
              .stop = true
            end
          end
        )
      ' "$work_seg" > "$state_tmp" 2>/dev/null; then
        [ "$is_tmp_seg" -eq 1 ] && rm -f -- "$work_seg" 2>/dev/null || true
        rm -f -- "$state_f" "$state_tmp" 2>/dev/null || true
        return 1
      fi
    fi

    [ "$is_tmp_seg" -eq 1 ] && rm -f -- "$work_seg" 2>/dev/null || true
    mv -f -- "$state_tmp" "$state_f" 2>/dev/null || { rm -f -- "$state_f" "$state_tmp" 2>/dev/null || true; return 1; }
    stop_flag="$(_se_jq -r '.stop // false' "$state_f" 2>/dev/null || echo false)"
    [ "$stop_flag" = "true" ] && break
  done

  out_tmp="$( ( umask 077; mktemp "${out_dir%/}/.se-win.XXXXXX" ) 2>/dev/null || true )"
  if [ -z "$out_tmp" ] || [ -L "$out_tmp" ]; then
    rm -f -- "$state_f" "$state_tmp" 2>/dev/null || true
    return 1
  fi
  if ! _se_jq -c '{messages: (.acc | reverse)}' "$state_f" > "$out_tmp" 2>/dev/null || [ ! -s "$out_tmp" ]; then
    rm -f -- "$state_f" "$state_tmp" "$out_tmp" 2>/dev/null || true
    return 1
  fi
  rm -f -- "$state_f" "$state_tmp" 2>/dev/null || true
  if ! chmod 600 "$out_tmp" 2>/dev/null; then
    rm -f -- "$out_tmp" 2>/dev/null || true
    return 1
  fi
  if [ -L "$out" ] || { [ -e "$out" ] && [ ! -f "$out" ]; }; then
    rm -f -- "$out_tmp" 2>/dev/null || true
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if ! mv -f -- "$out_tmp" "$out" 2>/dev/null; then
    rm -f -- "$out_tmp" 2>/dev/null || true
    return 1
  fi

  if [ "$_sig_ok" -eq 1 ] && [ "$ttl" -gt 0 ] && [ "${SESSION_CACHE_ENABLED:-1}" = "1" ] && ! is_truthy "${DRY_RUN:-0}"; then
    local _se_now_ts=0
    printf -v _se_now_ts '%(%s)T' -1 2>/dev/null || _se_now_ts=0
    SE_CACHE_SIG["$cache_key"]="$_sig_all"
    SE_CACHE_WINDOW["$cache_key"]="$(cat -- "$out" 2>/dev/null || true)"
    SE_CACHE_STORED_TS["$cache_key"]="$_se_now_ts"
  fi
  return 0
}

# --- Public API: session_engine_snapshot <session_id> <out_file> ---
session_engine_snapshot() {
  local sid="${1:-}" out="${2:-}" dir="" seg="" seg_list_rc=0
  local total_msgs=0 total_size=0 seg_count=0 sz=0 c=0
  local work_seg="" is_tmp_seg=0 d_rc=0 last_f="" sums_f="" out_dir="" out_tmp=""
  local -a seg_arr=()

  if ! _se_validate_sid "$sid"; then
    _se_log sec "snapshot: invalid session id rejected"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  [ -n "$out" ] || return 1
  if [ -L "$out" ] || { [ -e "$out" ] && [ ! -f "$out" ]; }; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if type _verify_path_no_symlinks >/dev/null 2>&1; then
    _verify_path_no_symlinks "$out" 1 || return "${BASH4LLM_ERR_SEC:-17}"
  fi

  dir="$(_se_session_dir)" || return 1
  if [ -L "$dir" ] || { [ -e "$dir" ] && [ ! -d "$dir" ]; }; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi

  if type ensure_run_tmpdir >/dev/null 2>&1; then
    ensure_run_tmpdir >/dev/null 2>&1 || return 1
  fi

  while IFS= read -r -d '' seg; do
    [ -n "$seg" ] && seg_arr+=("$seg")
  done < <(_se_list_segments_rev0 "$sid")
  _se_list_segments_rev0 "$sid" >/dev/null || seg_list_rc=$?
  if [ "$seg_list_rc" -ne 0 ]; then
    [ "$seg_list_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ] && return "${BASH4LLM_ERR_SEC:-17}"
    return 1
  fi

  last_f="$(_se_tmpf)" || return 1
  sums_f="$(_se_tmpf)" || { rm -f -- "$last_f" 2>/dev/null || true; return 1; }
  printf '%s' '[]' > "$last_f" 2>/dev/null || { rm -f -- "$last_f" "$sums_f" 2>/dev/null || true; return 1; }
  : > "$sums_f" 2>/dev/null || { rm -f -- "$last_f" "$sums_f" 2>/dev/null || true; return 1; }

  # Process segments newest -> oldest for last 50 messages; aggregate all counts/summaries
  local last_tmp="" last_cnt=0
  last_tmp="$(_se_tmpf)" || { rm -f -- "$last_f" "$sums_f" 2>/dev/null || true; return 1; }

  for seg in ${seg_arr[@]+"${seg_arr[@]}"}; do
    seg_count=$((seg_count + 1))
    sz="$(_se_file_size "$seg" 2>/dev/null || echo 0)"
    total_size=$((total_size + sz))

    work_seg="$seg"
    is_tmp_seg=0
    case "$seg" in
      *.gz)
        work_seg="$(_se_tmpf)" || { rm -f -- "$last_f" "$last_tmp" "$sums_f" 2>/dev/null || true; return 1; }
        is_tmp_seg=1
        d_rc=0
        _se_decompress_safe "$seg" "$work_seg" || d_rc=$?
        if [ "$d_rc" -ne 0 ]; then
          rm -f -- "$work_seg" "$last_f" "$last_tmp" "$sums_f" 2>/dev/null || true
          [ "$d_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ] && return "${BASH4LLM_ERR_SEC:-17}"
          return 1
        fi
        ;;
      *)
        if [ -L "$seg" ] || [ ! -f "$seg" ] || [ ! -r "$seg" ]; then
          rm -f -- "$last_f" "$last_tmp" "$sums_f" 2>/dev/null || true
          return "${BASH4LLM_ERR_SEC:-17}"
        fi
        ;;
    esac

    c="$(LC_ALL=C wc -l < "$work_seg" 2>/dev/null || echo 0)"
    c="${c//[[:space:]]/}"
    [[ "$c" =~ ^[0-9]+$ ]] || c=0
    total_msgs=$((total_msgs + c))

    _se_jq -R -c 'try fromjson catch empty | select(type == "object" and .meta?.summary == true)' "$work_seg" >> "$sums_f" 2>/dev/null || true

    last_cnt="$(_se_jq -r 'length' "$last_f" 2>/dev/null || echo 0)"
    if [ "${last_cnt:-0}" -lt 50 ]; then
      if _se_jq -s -R -c --slurpfile prev "$last_f" '
        ($prev[0] + (
          [ split("\n")[] | select(length > 0) | try fromjson catch null | select(type == "object") ] | reverse
        )) | .[0:50]
      ' "$work_seg" > "$last_tmp" 2>/dev/null; then
        mv -f -- "$last_tmp" "$last_f" 2>/dev/null || true
      fi
    fi

    [ "$is_tmp_seg" -eq 1 ] && rm -f -- "$work_seg" 2>/dev/null || true
  done
  rm -f -- "$last_tmp" 2>/dev/null || true

  out_dir="$(dirname -- "$out")"
  if [ ! -d "$out_dir" ]; then
    if type safe_mkdir >/dev/null 2>&1; then
      safe_mkdir "$out_dir" 700 || { rm -f -- "$last_f" "$sums_f" 2>/dev/null || true; return $?; }
    else
      ( umask 077; mkdir -p -- "$out_dir" ) 2>/dev/null || { rm -f -- "$last_f" "$sums_f" 2>/dev/null || true; return 1; }
    fi
  fi
  out_tmp="$( ( umask 077; mktemp "${out_dir%/}/.se-snap.XXXXXX" ) 2>/dev/null || true )"
  if [ -z "$out_tmp" ] || [ -L "$out_tmp" ]; then
    rm -f -- "$last_f" "$sums_f" 2>/dev/null || true
    return 1
  fi

  if ! _se_jq -n \
       --arg sid "$sid" \
       --argjson message_count "$total_msgs" \
       --argjson segments "$seg_count" \
       --argjson total_size "$total_size" \
       --slurpfile last "$last_f" \
       --slurpfile sums "$sums_f" \
       '{session_id:$sid, stats:{message_count:$message_count, segments:$segments, total_size_bytes:$total_size}, last_messages:($last[0] | reverse), summaries:$sums}' \
       > "$out_tmp" 2>/dev/null; then
    rm -f -- "$last_f" "$sums_f" "$out_tmp" 2>/dev/null || true
    _se_log err "snapshot: failed to assemble JSON"
    return 1
  fi
  rm -f -- "$last_f" "$sums_f" 2>/dev/null || true

  if ! chmod 600 "$out_tmp" 2>/dev/null; then
    rm -f -- "$out_tmp" 2>/dev/null || true
    return 1
  fi
  if [ -L "$out" ] || { [ -e "$out" ] && [ ! -f "$out" ]; }; then
    rm -f -- "$out_tmp" 2>/dev/null || true
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  mv -f -- "$out_tmp" "$out" 2>/dev/null || { rm -f -- "$out_tmp" 2>/dev/null || true; return 1; }
  return 0
}
