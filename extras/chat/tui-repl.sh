#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# =============================================================================
# Bash4LLM⁺ — Bash-first wrapper for the LLM
# File: extras/chat/tui-repl.sh
# Component: TUI REPL Interactive Module
# Copyright (C) 2026 Cristian Evangelisti
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# =============================================================================

# Disable history recording globally during the parsing phase to prevent pollution
set +o history 2>/dev/null || true

# Prevent unbound variables
set -u

# Capture canonical script directory immediately before any cd
_TUI_SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"
if [ -z "$_TUI_SCRIPT_DIR" ] || [ -L "$_TUI_SCRIPT_DIR" ]; then
  printf 'tui-repl.sh: SECURITY ERROR: Invalid or symlinked script directory.\n' >&2
  exit 17
fi

# --- PHASE 1: BOOTSTRAP, SOURCING GUARD, AND CORE LIBRARY IMPORT ---
CORE_SCRIPT="${BASH4LLM_CORE_SCRIPT:-}"

if [ -z "$CORE_SCRIPT" ]; then
  _cand_2="$(cd -- "$_TUI_SCRIPT_DIR/../.." >/dev/null 2>&1 && pwd -P || true)"
  _cand_3="$(cd -- "$_TUI_SCRIPT_DIR/../../.." >/dev/null 2>&1 && pwd -P || true)"
  for _cand in \
    "${_cand_3:+${_cand_3}/bin/bash4llm}" \
    "${_cand_3:+${_cand_3}/bash4llm}" \
    "${_cand_2:+${_cand_2}/bin/bash4llm}" \
    "${_cand_2:+${_cand_2}/bash4llm}"; do
    [ -n "$_cand" ] || continue
    if [ -L "$_cand" ]; then
      printf 'tui-repl.sh: SECURITY ERROR: Core script candidate must not be a symbolic link: %s\n' "$_cand" >&2
      exit 17
    fi
    if [ -f "$_cand" ] && [ -r "$_cand" ]; then
      CORE_SCRIPT="$_cand"
      break
    fi
  done
  unset _cand_2 _cand_3 _cand
fi

if [ -z "$CORE_SCRIPT" ] || [ -L "$CORE_SCRIPT" ] || [ ! -f "$CORE_SCRIPT" ] || [ ! -r "$CORE_SCRIPT" ]; then
  if [ -n "$CORE_SCRIPT" ] && [ -L "$CORE_SCRIPT" ]; then
    printf 'tui-repl.sh: SECURITY ERROR: Core script path must not be a symbolic link.\n' >&2
    exit 17
  fi
  printf 'tui-repl.sh: ERROR: Cannot locate core bash4llm script.\n' >&2
  printf 'Please run directly using: bash4llm --chat\n' >&2
  exit 15
fi

# Minimal pre-source ownership and permission guard before executing Core
_cs_parent="$(dirname -- "$CORE_SCRIPT")"
if [ -L "$_cs_parent" ] || [ ! -d "$_cs_parent" ] || [ ! -O "$CORE_SCRIPT" ] || [ ! -O "$_cs_parent" ]; then
  printf 'tui-repl.sh: SECURITY ERROR: Core script or parent directory failed pre-source ownership/symlink check.\n' >&2
  exit 17
fi
if _pre_stat="$(type -P stat 2>/dev/null || type -P gnustat 2>/dev/null || type -P gstat 2>/dev/null || true)" && [ -n "$_pre_stat" ]; then
  for _pre_item in "$CORE_SCRIPT" "$_cs_parent"; do
    _pre_mode=""
    if _pre_mode="$(LC_ALL=C "$_pre_stat" -c '%a' -- "$_pre_item" 2>/dev/null)" && [[ "$_pre_mode" =~ ^[0-7]{1,4}$ ]]; then
      :
    elif _pre_mode="$(LC_ALL=C "$_pre_stat" -f '%p' -- "$_pre_item" 2>/dev/null)" && [[ "$_pre_mode" =~ ^[0-7]{1,7}$ ]]; then
      :
    else
      _pre_mode=""
    fi
    if [ -n "$_pre_mode" ] && [ $(( (8#$_pre_mode) & 8#0022 )) -ne 0 ]; then
      printf 'tui-repl.sh: SECURITY ERROR: Core path is group/world-writable: %s\n' "$_pre_item" >&2
      exit 17
    fi
  done
  unset _pre_mode _pre_item
fi
unset _cs_parent _pre_stat

export BASH4LLM_SOURCE_ONLY=1
# shellcheck source=/dev/null
. "$CORE_SCRIPT"
export BASH4LLM_SOURCE_ONLY=0

if type validate_path_security >/dev/null 2>&1 && ! validate_path_security "$CORE_SCRIPT"; then
  printf 'tui-repl.sh: SECURITY ERROR: Core script failed path security check.\n' >&2
  exit "${BASH4LLM_ERR_SEC:-17}"
fi

# Load verified Session Engine explicitly when enabled (Core exits before CORE_SETUP_SESSION_ENGINE under BASH4LLM_SOURCE_ONLY=1)
if [ "${BASH4LLM_SESSION_ENGINE:-on}" != "off" ] && ! type session_engine_build_window >/dev/null 2>&1; then
  _tui_ext_base="${BASH4LLM_EXTRAS_DIR:-}"
  _tui_ext_base="${_tui_ext_base%/}"
  if [ -n "$_tui_ext_base" ]; then
    _tui_se_src="${_tui_ext_base}/session/session-engine.sh"
    if [ -L "$_tui_se_src" ] || [ -e "$_tui_se_src" ]; then
      if [ -L "$_tui_se_src" ] || [ ! -f "$_tui_se_src" ] || [ ! -r "$_tui_se_src" ] || ! validate_path_security "$_tui_se_src"; then
        log_error "SEC" "Refusing unsafe or unreadable Session Engine module: $_tui_se_src"
        exit "${BASH4LLM_ERR_SEC:-17}"
      fi
      safe_mkdir "$BASH4LLM_TMPDIR" 700 || exit $?
      _tui_se_staged="$(_tmpf file "$BASH4LLM_TMPDIR" "staged.tui.se" 2>/dev/null || true)"
      if [ -z "$_tui_se_staged" ] || ! _safe_copy_regular_file "$_tui_se_src" "$_tui_se_staged" || [ -L "$_tui_se_staged" ] || [ ! -f "$_tui_se_staged" ]; then
        [ -n "${_tui_se_staged:-}" ] && [ ! -L "$_tui_se_staged" ] && rm -f -- "$_tui_se_staged" 2>/dev/null || true
        log_error "SEC" "Failed to stage Session Engine module safely: $_tui_se_src"
        exit "${BASH4LLM_ERR_SEC:-17}"
      fi
      if ! verify_module_integrity "$_tui_se_staged" "vendor" "session/session-engine.sh"; then
        rm -f -- "$_tui_se_staged" 2>/dev/null || true
        log_error "SEC" "Session Engine failed integrity or Ed25519 signature verification: $_tui_se_src"
        exit "${BASH4LLM_ERR_SEC:-17}"
      fi
      _tui_se_ok=1
      if ! bash -n "$_tui_se_staged" >/dev/null 2>&1 || ! . "$_tui_se_staged" 2>/dev/null; then
        _tui_se_ok=0
      fi
      rm -f -- "$_tui_se_staged" 2>/dev/null || true
      if [ "$_tui_se_ok" -ne 1 ]; then
        log_error "SEC" "Session Engine failed syntax validation or sourcing: $_tui_se_src"
        exit "${BASH4LLM_ERR_SEC:-17}"
      fi
      unset _tui_se_ok
    fi
    unset _tui_se_src _tui_se_staged
  fi
  unset _tui_ext_base
fi

# Ensure an interactive TTY environment is active when executed
if [ "${B4L_TUI_SOURCE_ONLY:-0}" -ne 1 ]; then
  if [ ! -t 0 ] || [ ! -t 1 ]; then
    printf 'tui-repl.sh: ERROR: TUI REPL requires a valid and active interactive TTY.\n' >&2
    exit 15
  fi
fi

# --- PHASE 2: TERMINAL CLEANUP AND SIGNAL LIFECYCLE MANAGEMENT ---

tui_cleanup() {
  local rc=$?

  # Restore terminal echo and disable Bracketed Paste Mode safely only on TTY
  if [ -t 0 ] && [ -c /dev/tty ]; then
    stty echo < /dev/tty 2>/dev/null || true
    printf '\e[?2004l' >&2
  fi

  # Restore standard Readline TAB binding and remove completion function/cache
  bind -r '\t' 2>/dev/null || true
  unset -f _tui_readline_complete 2>/dev/null || true
  unset -f _tui_load_models_cache 2>/dev/null || true
  unset _TUI_MODELS_CACHE 2>/dev/null || true

  # Delegate lock release and canonical RUN_TMPDIR cleanup to hardened Core handler
  if type cleanup_run_tmp_on_exit >/dev/null 2>&1; then
    cleanup_run_tmp_on_exit || true
  elif type release_thread_lock >/dev/null 2>&1; then
    release_thread_lock 2>/dev/null || true
  fi

  # Unset EXIT trap before calling exit to prevent redundant recursion
  trap - EXIT
  exit "$rc"
}

if [ "${B4L_TUI_SOURCE_ONLY:-0}" -ne 1 ]; then
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'exit 1' HUP QUIT
  trap tui_cleanup EXIT
fi

# Pipe-compatible reverse-line helper (uses tac when available, awk fallback otherwise)
tac_fallback() {
  local f="${1:-}"
  if command -v tac >/dev/null 2>&1; then
    if [ -n "$f" ]; then
      tac -- "$f"
    else
      tac
    fi
    return $?
  fi
  if [ -n "$f" ]; then
    awk '{ lines[NR] = $0 } END { for (i=NR; i>0; i--) print lines[i] }' "$f"
  else
    awk '{ lines[NR] = $0 } END { for (i=NR; i>0; i--) print lines[i] }'
  fi
  return 0
}

# Formatting utility for bracketed attributes wrapped in <...> with C_YELLOW
color_attributes() {
  local text="$1"
  if [ -n "${C_YELLOW:-}" ]; then
    local tmp="${text//</${C_YELLOW}<}"
    printf '%s' "${tmp//>/>${C_RST:-}}"
  else
    printf '%s' "$text"
  fi
}

# Stream Cleaning Function — delegates to Core stateful ECMA-48/C1/Bidi/RFC-3629 engine
sanitize_llm_output() {
  if type _sanitize_ecma48_utf8 >/dev/null 2>&1; then
    _sanitize_ecma48_utf8
    return $?
  fi
  LC_ALL=C tr -cd '\t\n -~'
}

# --- PHASE 3: REPL STATE AND VARIABLE INITIALIZATION ---
THREAD_ID="${BASH4LLM_ACTIVE_THREAD:-}"
MODEL="${BASH4LLM_ACTIVE_MODEL:-}"

# Inherit global parameters with safe, validated defaults
TEMPERATURE="${TEMPERATURE:-${TURE:-1.0}}"
TURE="$TEMPERATURE"
MAX_TOKENS="${MAX_TOKENS:-4096}"
THRESHOLD="${THRESHOLD:-1000}"
OUTPUT_MODE="${OUTPUT_MODE:-text}"

# Synchronize the TUI session window with the core's THREAD_WINDOW CLI parameter
SESSION_WINDOW="${THREAD_WINDOW:-10}"

# State variable for the Incognito/Private mode
PRIVATE_MODE=0
# Backup of the previous HISTFILE to restore when toggling private mode off
ORIG_HISTFILE=""

# Synchronize model cache path for the current provider
sync_models_file_path

[ -n "$MODEL" ] || {
  if resolve_model >/dev/null 2>&1 && [ -n "${FINAL_MODEL:-}" ]; then
    MODEL="$FINAL_MODEL"
  else
    MODEL=""
  fi
}

ensure_run_tmpdir >/dev/null 2>&1 || {
  printf 'tui-repl.sh: ERROR: Unable to initialize secure run-specific temporary directory.\n' >&2
  exit "$BASH4LLM_ERR_TMP"
}

# Variable for in-memory model caching to prevent I/O during TAB completion
_TUI_MODELS_CACHE=""

_tui_load_models_cache() {
  _TUI_MODELS_CACHE=""
  if [ -n "${MODELS_FILE:-}" ] && [ ! -L "$MODELS_FILE" ] && [ -f "$MODELS_FILE" ] && [ -s "$MODELS_FILE" ]; then
    local m_line norm_m
    while IFS= read -r m_line || [ -n "$m_line" ]; do
      [ -z "$m_line" ] && continue
      norm_m="$(_normalize_model_name "$m_line")"
      if is_supported_model "$norm_m"; then
        _TUI_MODELS_CACHE="${_TUI_MODELS_CACHE} ${norm_m}"
      fi
    done < "$MODELS_FILE"
  fi
}

# Helper function to list thread files sorted by mtime ascending
# Combined with tac_fallback, this delivers descending mtime order (newest thread first)
_tui_list_files_sorted_by_mtime() {
  local dir="${1:-}"
  [ -n "$dir" ] && [ ! -L "${dir%/}" ] && [ -d "$dir" ] || return 0
  local f mtime
  for f in "${dir%/}"/*.ndjson; do
    [ ! -L "$f" ] && [ -f "$f" ] || continue
    mtime=$(_file_mtime "$f" 2>/dev/null || echo 0)
    [[ "$mtime" =~ ^[0-9]+$ ]] || mtime=0
    printf '%s|%s\n' "$mtime" "$f"
  done | sort -n -t'|' -k1,1
}

# --- PHASE 4: DECLARATIVE DICTIONARIES & SECURE i18n PARSER ---
declare -A T_MSG

_tui_parse_lang_file() {
  local lang_file="${1:-}" key="" val="" safe_key="" trimmed_val=""
  if [ -z "$lang_file" ] || [ -L "$lang_file" ] || { [ -e "$lang_file" ] && [ ! -f "$lang_file" ]; }; then
    log_error "SEC" "Symbolic link or non-regular language file rejected: $lang_file"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ ! -f "$lang_file" ] || [ ! -r "$lang_file" ]; then
    return 1
  fi
  if type _verify_path_no_symlinks >/dev/null 2>&1 && ! _verify_path_no_symlinks "$lang_file" 0; then
    log_error "SEC" "Language file path failed symlink verification: $lang_file"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if type validate_path_security >/dev/null 2>&1 && ! validate_path_security "$lang_file"; then
    log_error "SEC" "Language file failed path security check: $lang_file"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi

  while IFS='=' read -r key val || [ -n "$key" ]; do
    [[ "$key" =~ ^[[:space:]]*# ]] && continue
    [[ -z "$key" ]] && continue

    safe_key="${key//[!A-Za-z0-9_]/}"
    [ -n "$safe_key" ] || continue

    trimmed_val="${val//$'\r'/}"
    trimmed_val="${trimmed_val//$'\e'/}"
    trimmed_val="$(trim_space "$trimmed_val")"

    T_MSG["$safe_key"]="$trimmed_val"
  done < "$lang_file"
  return 0
}

# Load translation properties file with strict path/symlink validation and en fallback
load_lang_secure() {
  local lang_code="${1:-en}" lang_dir="" en_file="" lang_file="" rc=0
  T_MSG=()
  lang_dir="${_TUI_SCRIPT_DIR%/}/langs"

  if [ -L "$lang_dir" ] || { [ -e "$lang_dir" ] && [ ! -d "$lang_dir" ]; }; then
    log_error "SEC" "Symbolic link or non-directory detected on langs dir: $lang_dir"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if type _verify_path_no_symlinks >/dev/null 2>&1 && ! _verify_path_no_symlinks "$lang_dir" 0; then
    log_error "SEC" "Languages directory failed path verification: $lang_dir"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi

  case "$lang_code" in
    en|it|es|fr|de) ;;
    *) lang_code="en" ;;
  esac

  en_file="${lang_dir}/en.properties"
  _tui_parse_lang_file "$en_file" || rc=$?
  if [ "$rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    T_MSG=()
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$rc" -ne 0 ]; then
    if type log_warn >/dev/null 2>&1; then
      log_warn "I18N" "Language translation files directory is missing or unreadable."
    else
      printf 'tui-repl.sh: WARN: Language translation files directory is missing or unreadable.\n' >&2
    fi
    return 1
  fi

  if [ "$lang_code" != "en" ]; then
    lang_file="${lang_dir}/${lang_code}.properties"
    if [ -L "$lang_file" ] || [ -e "$lang_file" ]; then
      rc=0
      _tui_parse_lang_file "$lang_file" || rc=$?
      if [ "$rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
        T_MSG=()
        return "${BASH4LLM_ERR_SEC:-17}"
      fi
    fi
  fi
  return 0
}

# Helper to retrieve translated strings by key with safe formatting
_msg() {
  local key="${1:-}"
  local val=""

  if [ -n "$key" ]; then
    if [ "${T_MSG[$key]+x}" = "x" ]; then
      val="${T_MSG[$key]}"
    fi
  fi

  if [ -z "$val" ]; then
    val="$key"
  fi

  if [ $# -gt 1 ]; then
    printf -- "$val" "${@:2}"
  else
    printf '%s' "$val"
  fi
}

# Read persisted language from local configuration file
get_stored_lang() {
  local cfg_dir="${BASH4LLM_CONFIG_DIR:-}"
  local cfg_file="${cfg_dir%/}/config"
  local stored_lang="" line=""

  if type _check_config_file_safe >/dev/null 2>&1 && ! _check_config_file_safe "$cfg_file"; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ ! -L "$cfg_file" ] && [ -f "$cfg_file" ] && [ -r "$cfg_file" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%$'\015'}"
      if [[ "$line" == BASH4LLM_LANG=* ]]; then
        stored_lang="${line#BASH4LLM_LANG=}"
        break
      fi
    done < "$cfg_file"

    stored_lang="${stored_lang// /}"
    stored_lang="${stored_lang,,}"
  fi
  printf '%s' "$stored_lang"
}

# Safely write chosen language preference to the configuration file
save_lang_config() {
  local lang="${1:-en}"
  local cfg_dir="${BASH4LLM_CONFIG_DIR:-}"
  local cfg_file="${cfg_dir%/}/config"
  local tmp_cfg=""

  case "$lang" in
    en|it|es|fr|de) ;;
    *) lang="en" ;;
  esac

  if type _check_config_file_safe >/dev/null 2>&1 && ! _check_config_file_safe "$cfg_file"; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  safe_mkdir "$(dirname -- "$cfg_file")" 700 || return $?

  tmp_cfg="$(_tmpf file "${RUN_TMPDIR:-$BASH4LLM_TMPDIR}" config_update 2>/dev/null || true)"
  if [ -z "$tmp_cfg" ]; then
    log_error "TUI" "Failed to create temporary file for language config update"
    return 1
  fi

  if [ -f "$cfg_file" ]; then
    grep -v "^BASH4LLM_LANG=" "$cfg_file" > "$tmp_cfg" 2>/dev/null || true
  fi

  printf 'BASH4LLM_LANG=%s\n' "$lang" >> "$tmp_cfg"

  if ! atomic_write "$cfg_file" 10 < "$tmp_cfg"; then
    rm -f -- "$tmp_cfg" 2>/dev/null || true
    return 1
  fi
  rm -f -- "$tmp_cfg" 2>/dev/null || true
  return 0
}

# Interactive language selection wizard
prompt_lang_selection() {
  local choice=""
  local selected_lang="en"

  while true; do
    printf '%b' "
${C_BANNER:-} LANGUAGE•LINGUA•IDIOMA•LANGUE•SPRACHE ${C_RST:-}
  1 - English
  2 - Italiano
  3 - Español
  4 - Français
  5 - Deutsch
" >&2
    printf '  %s (1-5) [Default: 1]: ' "$(_msg config_prompt)" >&2
    if ! IFS= read -r choice; then
      printf '\n' >&2
      choice="1"
    fi
    choice="${choice// /}"
    [ -z "$choice" ] && choice="1"

    case "$choice" in
      1) selected_lang="en"; break ;;
      2) selected_lang="it"; break ;;
      3) selected_lang="es"; break ;;
      4) selected_lang="fr"; break ;;
      5) selected_lang="de"; break ;;
      *)
        printf '\n  %s\n' "$(_msg wizard_invalid_choice)" >&2
        sleep 1
        ;;
    esac
  done

  save_lang_config "$selected_lang" || return $?
  BASH4LLM_LANG="$selected_lang"
  export BASH4LLM_LANG
}

# Perform safe i18n bootstrapping and load language arrays
bootstrap_i18n() {
  local lang="" gl_rc=0 ls_rc=0
  lang="$(get_stored_lang)" || gl_rc=$?
  [ "$gl_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ] && return "${BASH4LLM_ERR_SEC:-17}"

  if [ -z "$lang" ]; then
    load_lang_secure "en" >/dev/null 2>&1 || ls_rc=$?
    [ "$ls_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ] && return "${BASH4LLM_ERR_SEC:-17}"
    prompt_lang_selection || return $?
    lang="$(get_stored_lang)" || true
  fi

  case "$lang" in
    en|it|es|fr|de) ;;
    *) lang="en" ;;
  esac

  BASH4LLM_LANG="$lang"
  export BASH4LLM_LANG
  load_lang_secure "$BASH4LLM_LANG"
}

if [ "${B4L_TUI_SOURCE_ONLY:-0}" -ne 1 ]; then
  bootstrap_i18n || exit $?
fi

# --- PHASE 5: INPUT HISTORY CONFIGURATION (ISOLATED READLINE) ---

# Define Readline configuration parameters (history stays disabled during load)
export HISTSIZE=1000
export HISTFILESIZE=1000
export HISTFILE="${BASH4LLM_HISTORY_DIR:-}/tui_history"

# Securely initialize the local command history storage file if missing (reject symlinks)
if [ -L "$HISTFILE" ] || { [ -e "$HISTFILE" ] && [ ! -f "$HISTFILE" ]; }; then
  log_error "SEC" "Symbolic link or non-regular file detected at HISTFILE: $HISTFILE"
  exit "${BASH4LLM_ERR_SEC:-17}"
fi
if type _verify_path_no_symlinks >/dev/null 2>&1 && ! _verify_path_no_symlinks "$HISTFILE" 1; then
  log_error "SEC" "HISTFILE path failed symlink verification: $HISTFILE"
  exit "${BASH4LLM_ERR_SEC:-17}"
fi
if [ ! -f "$HISTFILE" ]; then
  safe_mkdir "$(dirname -- "$HISTFILE")" 700 || exit $?
  ( umask 077; : > "$HISTFILE" ) 2>/dev/null || exit "${BASH4LLM_ERR_TMP:-15}"
  chmod 600 "$HISTFILE" 2>/dev/null || true
fi

# Escape sequences wrapping readline-rendered non-printing characters to prevent cursor desync
RL_START=$'\001'
RL_END=$'\002'

# --- PHASE 5.1: UNIVERSAL READLINE TAB COMPLETION ENGINE ---

# Dispatcher generico dei candidati per TUTTI i comandi della TUI
_tui_get_cmd_candidates() {
  local cmd="$1" cur="$2"
  case "$cmd" in
    /format)
      local item
      for item in text raw json pretty; do
        [[ "$item" == "$cur"* ]] && printf '%s\n' "$item"
      done
      ;;
    /model)
      if [ -z "${_TUI_MODELS_CACHE:-}" ]; then _tui_load_models_cache; fi
      local item
      for item in ${_TUI_MODELS_CACHE:-}; do
        [[ "$item" == "$cur"* ]] && printf '%s\n' "$item"
      done
      ;;
    /temperature|/ture)
      local item
      for item in 0.2 0.5 0.7 1.0 1.2 1.5 2.0; do
        [[ "$item" == "$cur"* ]] && printf '%s\n' "$item"
      done
      ;;
    /max)
      local item
      for item in 1024 2048 4096 8192 16384 32768; do
        [[ "$item" == "$cur"* ]] && printf '%s\n' "$item"
      done
      ;;
    /threshold)
      local item
      for item in 500 1000 5000 10000 50000 100000 1048576; do
        [[ "$item" == "$cur"* ]] && printf '%s\n' "$item"
      done
      ;;
  esac
}

_tui_readline_complete() {
  # Force standard local IFS to prevent inheriting IFS="" from read -e
  local IFS=$' \t\n'

  local line="${READLINE_LINE:0:$READLINE_POINT}"
  local rest="${READLINE_LINE:$READLINE_POINT}"

  # 1. Universal /file handling (spaces and quotes in filesystem)
  if [[ "$line" =~ ^/file([[:space:]]+(.*))?$ ]]; then
    local raw_arg="${BASH_REMATCH[2]:-}"
    local clean_arg="${raw_arg#\"}"
    clean_arg="${clean_arg%\"}"
    clean_arg="${clean_arg#\'}"
    clean_arg="${clean_arg%\'}"

    # Expand tilde ~ to $HOME literally if followed by / or at end of string
    local expanded_arg="$clean_arg"
    if [[ "$clean_arg" =~ ^~(/|$) ]]; then
      expanded_arg="${HOME%/}${clean_arg#\~}"
    fi

    local -a file_matches=()
    local f_item
    while IFS= read -r f_item; do
      if [ -n "$f_item" ]; then
        if [ -d "$f_item" ]; then
          file_matches+=("${f_item%/}/")
        else
          file_matches+=("${f_item} ")
        fi
      fi
    done < <(compgen -f -- "$expanded_arg" 2>/dev/null)

    local num_f="${#file_matches[@]}"
    if [ "$num_f" -eq 0 ]; then
      return 0
    elif [ "$num_f" -eq 1 ]; then
      local match="${file_matches[0]}"
      READLINE_LINE="/file ${match}${rest}"
      READLINE_POINT=$(( 6 + ${#match} ))
    else
      local lcp="${file_matches[0]}"
      local item
      for item in "${file_matches[@]}"; do
        while [ -n "$lcp" ] && [[ "${item}" != "${lcp}"* ]]; do
          lcp="${lcp:0:$(( ${#lcp} - 1 ))}"
        done
      done

      if [ "${#lcp}" -gt "${#clean_arg}" ]; then
        READLINE_LINE="/file ${lcp}${rest}"
        READLINE_POINT=$(( 6 + ${#lcp} ))
      else
        printf '\n  File: %s\n' "${file_matches[*]}" >&2
      fi
    fi
    return 0
  fi

  # 2. Universal engine for all other commands and arguments
  local _glob_was_set=0
  if [[ $- == *f* ]]; then _glob_was_set=1; fi
  set -f

  local -a words=()
  read -r -a words <<< "$line" 2>/dev/null || true

  local trailing_space=0
  if [[ "$line" =~ [[:space:]]$ ]]; then
    trailing_space=1
  fi

  local cmd="" cur=""
  if [ "${#words[@]}" -gt 0 ]; then
    cmd="${words[0]}"
  fi

  if [ "$trailing_space" -eq 1 ] || [ "${#words[@]}" -eq 0 ]; then
    cur=""
  else
    local last_idx=$((${#words[@]} - 1))
    cur="${words[$last_idx]}"
  fi

  local num_words="${#words[@]}"
  if [ "$trailing_space" -eq 1 ]; then
    num_words=$((num_words + 1))
  fi

  local -a matches=()
  local append_space=1

  # Context dispatcher
  if [ "$num_words" -le 1 ] || { [ "$num_words" -eq 2 ] && [ "$trailing_space" -eq 0 ] && [[ "$cur" == /* ]]; }; then
    # Slash command name completion
    local -a tui_cmds=(/help /exit /quit /clear /thread /threads /private /config /undo /status /system /model /temperature /ture /max /threshold /format /file /block /edit)
    local item
    for item in "${tui_cmds[@]}"; do
      if [[ "$item" == "$cur"* ]]; then
        matches+=("$item")
      fi
    done
  else
    # Argument completion for any command via universal dispatcher
    append_space=1
    while IFS= read -r m; do
      [ -n "$m" ] && matches+=("$m")
    done < <(_tui_get_cmd_candidates "$cmd" "$cur")

    # Fallback for relative/absolute paths if command has no closed list
    if [ "${#matches[@]}" -eq 0 ] && { [[ "$cur" == ./* ]] || [[ "$cur" == ~/* ]] || [[ "$cur" == /* ]]; }; then
      append_space=0
      while IFS= read -r m; do
        if [ -n "$m" ]; then
          if [ -d "$m" ]; then
            matches+=("${m%/}/")
          else
            matches+=("$m ")
          fi
        fi
      done < <(compgen -f -- "$cur" 2>/dev/null)
    fi
  fi

  if [ "$_glob_was_set" -eq 0 ]; then set +f; fi

  local num_matches="${#matches[@]}"
  if [ "$num_matches" -eq 0 ]; then
    # Contextual syntax hints for free-form argument commands
    if [ "$cmd" = "/system" ] && [ "$trailing_space" -eq 1 ] && [ -z "$cur" ]; then
      printf '\n  Syntax: /system <system prompt text>\n' >&2
    fi
    return 0
  elif [ "$num_matches" -eq 1 ]; then
    local match="${matches[0]}"
    if [ "$append_space" -eq 1 ]; then
      match="${match} "
    fi
    local prefix="${line:0:$(( ${#line} - ${#cur} ))}"
    READLINE_LINE="${prefix}${match}${rest}"
    READLINE_POINT=$(( ${#prefix} + ${#match} ))

    # Unified automatic hint: when completing ANY slash command,
    # show available options/arguments for that command immediately!
    if [[ "$match" == /*[[:space:]] ]]; then
      local completed_cmd="${match// /}"
      local -a sub_cands=()
      while IFS= read -r cand; do
        [ -n "$cand" ] && sub_cands+=("$cand")
      done < <(_tui_get_cmd_candidates "$completed_cmd" "")

      if [ "${#sub_cands[@]}" -gt 0 ]; then
        printf '\n  Options for %s: %s\n' "$completed_cmd" "${sub_cands[*]}" >&2
      elif [ "$completed_cmd" = "/file" ]; then
        printf '\n  Usage: /file <file_path>\n' >&2
      elif [ "$completed_cmd" = "/system" ]; then
        printf '\n  Usage: /system <system_prompt_text>\n' >&2
      fi
    fi
  else
    local lcp="${matches[0]}"
    local match_item
    for match_item in "${matches[@]}"; do
      while [ -n "$lcp" ] && [[ "${match_item}" != "${lcp}"* ]]; do
        lcp="${lcp:0:$(( ${#lcp} - 1 ))}"
      done
    done

    if [ "${#lcp}" -gt "${#cur}" ]; then
      local prefix="${line:0:$(( ${#line} - ${#cur} ))}"
      READLINE_LINE="${prefix}${lcp}${rest}"
      READLINE_POINT=$(( ${#prefix} + ${#lcp} ))
    else
      printf '\n  Options: %s\n' "${matches[*]}" >&2
    fi
  fi
}

# --- PHASE 6: SEQUENTIAL RENDERING UTILITIES ---

# Render the stylized main header banner of the application
print_banner() {
  [ "${QUIET:-0}" -eq 1 ] && return 0
  local b_title b_sess b_help
  b_title="$(_msg banner_title)"
  
  local r_sess="${THREAD_ID:-}"
  local r_prov="${PROVIDER:-groq}"
  local r_model="${MODEL:-}"

  [ -n "$r_sess" ] || r_sess="$(_msg attribute_none)"
  [ -n "$r_model" ] || r_model="$(_msg attribute_default)"

  # Apply non-destructive color styling to state configurations
  local col_sess="${C_YELLOW:-}${r_sess}${C_RST:-}"
  local col_prov="${C_YELLOW:-}${r_prov}${C_RST:-}"
  local col_model="${C_YELLOW:-}${r_model}${C_RST:-}"

  b_sess="$(_msg banner_session_full "$col_sess" "$col_prov" "$col_model")"
  
  b_help="$(_msg banner_help)"
  b_help="$(color_attributes "$b_help")"

  # Print banner outputs directly to stderr to safeguard standard output redirection
  printf '\n%s Bash4LLM⁺ %s %s %s %s\n  %s\n  %s\n%s----------------------------------------%s\n' \
    "${C_LOGO:-}" "${C_RST:-}" "${C_BGREEN:-}" "$b_title" "${C_RST:-}" \
    "$b_sess" "$b_help" "${C_BGREEN:-}" "${C_RST:-}" >&2
}

# Standardize date output strings safely
_format_ts() {
  local ts="${1:-}"
  if [ -n "$ts" ]; then
    printf '%s' "${ts:0:10}"
  else
    printf '%s' "$(_msg attribute_na)"
  fi
}

# Print standardized modular configuration items inside interactive menus
print_menu_item() {
  local index="$1"
  local desc="$2"
  local value="${3:-}"
  local label="${4:-$(_msg menu_current)}"

  local colored_val
  colored_val="$(color_attributes "$value")"

  if [ -n "$value" ]; then
    printf "  ${C_BCYAN:-}%d)${C_RST:-} %-26s (${C_CYAN:-}%s${C_RST:-}: %s)\n" "$index" "$desc" "$label" "$colored_val" >&2
  else
    printf "  ${C_BCYAN:-}%d)${C_RST:-} %s\n" "$index" "$desc" >&2
  fi
}

# Display a unified horizontal parameter layout block
print_status_bar() {
  [ "${QUIET:-0}" -eq 1 ] && return 0
  local stream_status
  if [ "${STREAM_MODE:-0}" -eq 1 ]; then
    stream_status="$(_msg status_enabled)"
  else
    stream_status="$(_msg status_disabled)"
  fi

  local r_sess="${THREAD_ID:-}"
  local r_model="${MODEL:-}"
  [ -n "$r_sess" ] || r_sess="$(_msg attribute_none)"
  [ -n "$r_model" ] || r_model="$(_msg attribute_default)"

  # Print active parameters including the contextual Incognito indicator
  local col_sess="${C_YELLOW:-}${r_sess}${C_RST:-}"
  if [ "$PRIVATE_MODE" -eq 1 ]; then
    col_sess="${C_BRED:-}$(_msg status_private_mode)${C_RST:-}"
  fi

  local col_model="${C_YELLOW:-}${r_model}${C_RST:-}"
  local col_temp="${C_YELLOW:-}${TEMPERATURE:-1.0}${C_RST:-}"
  local col_tokens="${C_YELLOW:-}${MAX_TOKENS:-4096}${C_RST:-}"
  local col_threshold="${C_YELLOW:-}${THRESHOLD:-1000}${C_RST:-}"
  local col_format="${C_YELLOW:-}${OUTPUT_MODE:-text}${C_RST:-}"
  local col_stream="${C_YELLOW:-}${stream_status}${C_RST:-}"

  printf "  %b%s%b %s\n  %b%s%b %s | %b%s%b %s | %b%s%b %s | %b%s%b %s | %b%s%b %s | %b%s%b %s\n" \
    "${C_BCYAN:-}" "$(_msg label_repl_status)" "${C_RST:-}" "$col_sess" \
    "${C_BCYAN:-}" "$(_msg label_llm)" "${C_RST:-}" "$col_model" \
    "${C_BCYAN:-}" "$(_msg label_temp)" "${C_RST:-}" "$col_temp" \
    "${C_BCYAN:-}" "$(_msg label_tokens)" "${C_RST:-}" "$col_tokens" \
    "${C_BCYAN:-}" "$(_msg label_threshold)" "${C_RST:-}" "$col_threshold" \
    "${C_BCYAN:-}" "$(_msg label_format)" "${C_RST:-}" "$col_format" \
    "${C_BCYAN:-}" "$(_msg label_stream)" "${C_RST:-}" "$col_stream" >&2
}

# --- PHASE 7: PAGINATED THREAD SELECTION WIZARD ---

_tui_create_new_thread() {
  local thread_dir="${1:-}" new_id="" new_file="" seq=0
  safe_mkdir "$thread_dir" 700 || return $?
  if [ -L "${thread_dir%/}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  new_id="thread-$(date +%Y%m%d-%H%M%S)-${RANDOM}"
  new_file="${thread_dir%/}/${new_id}.ndjson"
  while [ -e "$new_file" ] || [ -L "$new_file" ]; do
    seq=$((seq + 1))
    new_id="thread-$(date +%Y%m%d-%H%M%S)-${RANDOM}-${seq}"
    new_file="${thread_dir%/}/${new_id}.ndjson"
  done
  ( umask 077; : > "$new_file" ) 2>/dev/null || return 1
  chmod 600 "$new_file" 2>/dev/null || return 1
  if type _thread_meta_and_index_locked >/dev/null 2>&1 && [ -n "${HISTORY_LOCK:-}" ]; then
    lock_exec "$HISTORY_LOCK" 10 -- _thread_meta_and_index_locked "$new_id" "$new_file" "true" "Thread ${new_id:0:8}" >/dev/null 2>&1 || true
  fi
  THREAD_ID="$new_id"
  return 0
}

# Display previous conversation streams on disk inside a paginated selection menu
load_threads_wizard() {
  local hist_dir="${BASH4LLM_HISTORY_DIR:-}"
  local thread_dir="${hist_dir%/}/threads"
  safe_mkdir "$thread_dir" 700 || return $?

  local -a files=()
  local mtime f
  while IFS='|' read -r mtime f; do
    if [ ! -L "$f" ] && [ -f "$f" ] && [ "${f##*.}" = "ndjson" ]; then
      files+=("$f")
    fi
  done < <(_tui_list_files_sorted_by_mtime "$thread_dir" | tac_fallback)

  local total_threads="${#files[@]}"

  # Instantly generate a new thread if no historical logs are found
  if [ "$total_threads" -eq 0 ]; then
    _tui_create_new_thread "$thread_dir" || return $?
    local init_msg
    init_msg="$(_msg wizard_no_sessions "$THREAD_ID")"
    log_info_user "TUI" "$init_msg"
    return 0
  fi

  local page_size=10
  local current_page=0
  local total_pages=$(( (total_threads + page_size - 1) / page_size ))

  while true; do
    if [ -t 1 ]; then
      clear 2>/dev/null || printf '\033[H\033[2J' >&2
    fi

    local w_title w_page
    w_title="$(_msg wizard_title)"
    w_page="$(_msg wizard_page "$((current_page + 1))" "$total_pages" "$total_threads")"

    printf '\n  %s  %s  %s\n\n' "${C_BANNER:-}" "${w_title}" "${C_RST:-}" >&2
    printf '  %s\n' "${w_page}" >&2
    printf '  %s----------------------------------------%s\n\n' "${C_BBLUE:-}" "${C_RST:-}" >&2

    local start_idx=$((current_page * page_size))
    local end_idx=$((start_idx + page_size))
    [ "$end_idx" -gt "$total_threads" ] && end_idx="$total_threads"

    local new_session_label=""
    new_session_label="<$(_msg wizard_new_session)>"
    local colored_new_session
    colored_new_session="$(color_attributes "$new_session_label")"

    printf "  ${C_BCYAN:-}[ 1]${C_RST:-} %s\n\n" "$colored_new_session" >&2

    local i
    for ((i = start_idx; i < end_idx; i++)); do
      local s_file="${files[i]}"
      local filename="${s_file##*/}"
      local s_id="${filename%.ndjson}"

      local last_line="" last_ts="" last_date=""
      if [ ! -L "$s_file" ] && [ -f "$s_file" ]; then
        last_line="$(tail -n 1 "$s_file" 2>/dev/null || true)"
        last_ts="$(printf '%s' "$last_line" | jq -r '.ts // empty' 2>/dev/null || true)"
      fi
      last_date="$(_format_ts "$last_ts")"

      local cfg_dir="${BASH4LLM_CONFIG_DIR:-}"
      local meta_file="${cfg_dir%/}/ui_state/threads/${s_id}.json"
      local title=""
      if [ ! -L "$meta_file" ] && [ -f "$meta_file" ]; then
        title="$(jq -r '.title // empty' "$meta_file" 2>/dev/null || true)"
      fi
      if [ -z "$title" ] && [ ! -L "$s_file" ] && [ -f "$s_file" ]; then
        title="$(jq -r 'select(.role=="user") | .content' "$s_file" 2>/dev/null | head -n 1 || true)"
        title="${title//$'\n'/}"
        title="${title//$'\r'/}"
        title="${title:0:18}"
      fi
      [ -n "$title" ] || title="$(_msg thread_default_title "${s_id:0:8}")"

      printf "  ${C_BCYAN:-}[%2d]${C_RST:-} %s ${C_CYAN:-}>${C_RST:-} %s\n\n" \
        "$((i + 2))" "$last_date" "$title" >&2
    done

    printf '%b' "  ${C_BBLUE:-}----------------------------------------${C_RST:-}\n\n" >&2
    printf "  ${BG_WHITE:-}${C_BBLUE:-} %s: ${C_RST:-}\n" "$(_msg wizard_nav)" >&2
    printf "  [ + / n ] %s\n" "$(_msg wizard_next_page)" >&2
    printf "  [ - / p ] %s\n" "$(_msg wizard_prev_page)" >&2
    printf "  [   q   ] %s\n\n" "$(_msg wizard_exit_repl)" >&2
    printf '%b' "  ${C_BBLUE:-}----------------------------------------${C_RST:-}\n" >&2

    local choice
    printf '  %s ' "$(_msg wizard_prompt)" >&2
    if ! IFS= read -r choice; then
      printf '\n' >&2
      exit 0
    fi
    choice="$(trim_space "$choice")"
    printf '\n' >&2

    case "$choice" in
      + | n | N)
        current_page=$(( (current_page + 1) % total_pages ))
        ;;
      - | p | P)
        current_page=$(( (current_page - 1 + total_pages) % total_pages ))
        ;;
      1 | c | C | new | NEW)
        _tui_create_new_thread "$thread_dir" || return $?
        break
        ;;
      q | Q | exit | EXIT)
        printf '\n%s\n' "$(_msg exited)" >&2
        exit 0
        ;;
      *)
        local rx_num='^[0-9]+$'
        if [[ "$choice" =~ $rx_num ]]; then
          local target_idx=$((choice - 2))
          if [ "$target_idx" -ge 0 ] && [ "$target_idx" -lt "$total_threads" ] && [ -n "${files[target_idx]+x}" ]; then
            local selected_file="${files[target_idx]}"
            local selfilename="${selected_file##*/}"
            local cand_id="${selfilename%.ndjson}"
            if thread_validate_id "$cand_id"; then
              THREAD_ID="$cand_id"
              break
            else
              printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg wizard_invalid_choice)" "${C_RST:-}" >&2
              sleep 1
            fi
          else
            printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg wizard_out_of_range)" "${C_RST:-}" >&2
            sleep 1
          fi
        else
          printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg wizard_invalid_choice)" "${C_RST:-}" >&2
          sleep 1
        fi
        ;;
    esac
  done

  if [ -t 1 ]; then
    clear 2>/dev/null || printf '\033[H\033[2J' >&2
  fi
  return 0
}

# --- ASSISTED PROVIDER SELECTION (WIZARD) ---
select_provider_wizard() {
  local -a prov_arr=()
  local p i sel idx chosen prev_provider target_provider_file lpm_rc=0

  IFS=' ' read -r -a prov_arr <<< "${SUPPORTED_PROVIDERS:-groq}"

  if [ "${#prov_arr[@]}" -eq 0 ]; then
    printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg err_no_providers)" "${C_RST:-}" >&2
    return 1
  fi

  local title_val
  title_val="$(_msg config_provider_title)"

  printf '\n%b%s%b\n\n' "${C_BANNER:-}" " ${title_val} " "${C_RST:-}" >&2

  for ((i=0; i<${#prov_arr[@]}; i++)); do
    p="${prov_arr[i]}"
    if [ "$p" = "${PROVIDER:-}" ]; then
      printf "  ${C_BCYAN:-}[%2d]${C_RST:-} %s (%s)\n" "$((i + 1))" "$p" "$(_msg menu_current)" >&2
    else
      printf "  ${C_BCYAN:-}[%2d]${C_RST:-} %s\n" "$((i + 1))" "$p" >&2
    fi
  done

  printf '%b----------------------------------------%b\n' "${C_BBLUE:-}" "${C_RST:-}" >&2

  printf '  %s ' "$(_msg config_prompt)" >&2
  if ! IFS= read -r sel; then
    return 0
  fi
  sel="$(trim_space "$sel")"

  if [ -z "$sel" ] || [ "$sel" = "q" ] || [ "$sel" = "Q" ]; then
    return 0
  fi

  chosen=""
  if [[ "$sel" =~ ^[0-9]+$ ]]; then
    idx=$((sel - 1))
    if [ "$idx" -ge 0 ] && [ "$idx" -lt "${#prov_arr[@]}" ]; then
      chosen="${prov_arr[idx]}"
    fi
  else
    for p in "${prov_arr[@]}"; do
      if [ "$p" = "$sel" ]; then
        chosen="$p"
        break
      fi
    done
  fi

  if [ -z "$chosen" ]; then
    printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg config_provider_unknown)" "${C_RST:-}" >&2
    sleep 1
    return 1
  fi

  prev_provider="${PROVIDER:-}"

  # Load & verify provider module BEFORE persisting config/provider (fail-closed)
  load_provider_module "$chosen" >/dev/null 2>&1 || lpm_rc=$?
  if [ "$lpm_rc" -ne 0 ]; then
    log_error "PROVIDER" "failed to load or verify provider module: $chosen"
    load_provider_module "$prev_provider" >/dev/null 2>&1 || true
    PROVIDER="$prev_provider"
    return 1
  fi
  PROVIDER="$chosen"

  if ! ensure_config_dir; then
    log_error "PROVIDER" "cannot persist provider selection: config dir unavailable."
    PROVIDER="$prev_provider"
    load_provider_module "$prev_provider" >/dev/null 2>&1 || true
    return 1
  fi

  target_provider_file="$(canonical_provider_file)"
  if ! printf '%s\n' "$PROVIDER" | atomic_write "$target_provider_file" 10; then
    log_error "PROVIDER" "cannot persist provider selection to $target_provider_file."
    PROVIDER="$prev_provider"
    load_provider_module "$prev_provider" >/dev/null 2>&1 || true
    return 1
  fi

  chmod 600 "$target_provider_file" 2>/dev/null || true

  # Reset in-memory URL cache only; preserve per-provider config/provider-url.<prov>
  unset BASH4LLM_PROVIDER_URL 2>/dev/null || true
  resolve_provider_url "$PROVIDER" >/dev/null 2>&1 || true

  if [ "$prev_provider" != "$PROVIDER" ]; then
    sync_models_file_path "$PROVIDER"
    resolve_model >/dev/null 2>&1 && MODEL="${FINAL_MODEL:-}"
    _tui_load_models_cache
  fi

  printf '\n  %s%s%s\n' "${C_GREEN:-}" "$(_msg config_provider_success "$PROVIDER")" "${C_RST:-}" >&2
  sleep 1
  return 0
}

# --- ASSISTED MODEL SELECTION (WIZARD) ---
select_model_wizard() {
  if [ -n "${MODELS_FILE:-}" ] && [ -L "$MODELS_FILE" ]; then
    log_error "SEC" "Symbolic link detected on models file: $MODELS_FILE"
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ ! -f "${MODELS_FILE:-}" ] || [ ! -s "${MODELS_FILE:-}" ]; then
    printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg err_no_local_models)" "${C_RST:-}" >&2
    sleep 2
    return 1
  fi

  local -a models_arr=()
  local line norm

  while IFS= read -r line || [ -n "$line" ]; do
    [ -z "$line" ] && continue
    norm="$(_normalize_model_name "$line")"
    if is_supported_model "$norm"; then
      models_arr+=("$norm")
    fi
  done < "$MODELS_FILE"

  local total_models="${#models_arr[@]}"
  if [ "$total_models" -eq 0 ]; then
    printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg err_no_compatible_models)" "${C_RST:-}" >&2
    sleep 2
    return 1
  fi

  local page_size=20
  local current_page=0
  local total_pages=$(( (total_models + page_size - 1) / page_size ))
  local title_val
  title_val="$(_msg config_model_title)"

  while true; do
    if [ -t 1 ]; then
      clear 2>/dev/null || printf '\033[H\033[2J' >&2
    fi

    printf '\n%b%s%b\n\n' "${C_BANNER:-}" " ${title_val} " "${C_RST:-}" >&2
    printf "  %s\n\n" "$(_msg model_wizard_page "$((current_page + 1))" "$total_pages" "$total_models")" >&2

    local start_idx=$((current_page * page_size))
    local end_idx=$((start_idx + page_size))
    [ "$end_idx" -gt "$total_models" ] && end_idx="$total_models"

    local i
    for ((i = start_idx; i < end_idx; i++)); do
      local m_name="${models_arr[i]}"
      if [ "$m_name" = "${MODEL:-}" ]; then
        printf "  ${C_BCYAN:-}[%2d]${C_RST:-} %s (%s)\n" "$((i + 1))" "$m_name" "$(_msg menu_current)" >&2
      else
        printf "  ${C_BCYAN:-}[%2d]${C_RST:-} %s\n" "$((i + 1))" "$m_name" >&2
      fi
    done

    printf '%b----------------------------------------%b\n' "${C_BBLUE:-}" "${C_RST:-}" >&2

    local btn_prev="${BG_WHITE:-}${C_BBLUE:-}< [ -/p ]${C_RST:-}"
    local btn_quit=""
    btn_quit="${BG_WHITE:-}${C_BBLUE:-}[ q ] $(_msg word_exit)${C_RST:-}"
    local btn_next="${BG_WHITE:-}${C_BBLUE:-}[ +/n ] >${C_RST:-}"
    
    printf "  %s  %s  %s\n\n" "$btn_prev" "$btn_quit" "$btn_next" >&2

    local choice
    printf '  %s ' "$(_msg wizard_prompt)" >&2
    if ! IFS= read -r choice; then
      return 0
    fi
    choice="$(trim_space "$choice")"

    if [ -z "$choice" ] || [ "$choice" = "q" ] || [ "$choice" = "Q" ]; then
      return 0
    fi

    case "$choice" in
      + | n | N)
        current_page=$(( (current_page + 1) % total_pages ))
        ;;
      - | p | P)
        current_page=$(( (current_page - 1 + total_pages) % total_pages ))
        ;;
      *)
        if [[ "$choice" =~ ^[0-9]+$ ]]; then
          local target_idx=$((choice - 1))
          if [ "$target_idx" -ge 0 ] && [ "$target_idx" -lt "$total_models" ]; then
            MODEL="${models_arr[target_idx]}"
            printf '\n  %s%s%s\n' "${C_GREEN:-}" "$(_msg config_model_success "$MODEL")" "${C_RST:-}" >&2
            sleep 1
            return 0
          else
            printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg wizard_out_of_range)" "${C_RST:-}" >&2
            sleep 1
          fi
        else
          printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg wizard_invalid_choice)" "${C_RST:-}" >&2
          sleep 1
        fi
        ;;
    esac
  done
}

# --- PHASE 8: PERSISTENT CONFIGURATION WRITER ---

# Save active configurations safely to the core config file using atomic writes
save_all_configs_to_file() {
  local cfg_file="${BASH4LLM_CONFIG_DIR:-}/config"
  local tmp_cfg=""
  if type _check_config_file_safe >/dev/null 2>&1 && ! _check_config_file_safe "$cfg_file"; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  safe_mkdir "$(dirname -- "$cfg_file")" 700 || return $?
  tmp_cfg="$(_tmpf file "${RUN_TMPDIR:-$BASH4LLM_TMPDIR}" config_save 2>/dev/null || true)"
  if [ -z "$tmp_cfg" ]; then
    log_error "TMP" "save_all_configs_to_file: failed to allocate secure temporary file"
    return "${BASH4LLM_ERR_TMP:-15}"
  fi

  if [ -f "$cfg_file" ]; then
    grep -vE "^(MODEL|TEMPERATURE|TURE|MAX_TOKENS|FORMAT|THRESHOLD|BASH4LLM_LANG)=" "$cfg_file" > "$tmp_cfg" 2>/dev/null || true
  else
    : > "$tmp_cfg"
  fi

  {
    printf 'MODEL=%s\n' "${MODEL:-}"
    printf 'TEMPERATURE=%s\n' "${TEMPERATURE:-1.0}"
    printf 'TURE=%s\n' "${TEMPERATURE:-1.0}"
    printf 'MAX_TOKENS=%s\n' "${MAX_TOKENS:-4096}"
    printf 'FORMAT=%s\n' "${OUTPUT_MODE:-text}"
    printf 'THRESHOLD=%s\n' "${THRESHOLD:-1000}"
    printf 'BASH4LLM_LANG=%s\n' "${BASH4LLM_LANG:-en}"
  } >> "$tmp_cfg"

  if ! atomic_write "$cfg_file" 10 < "$tmp_cfg"; then
    rm -f -- "$tmp_cfg" 2>/dev/null || true
    return 1
  fi
  rm -f -- "$tmp_cfg" 2>/dev/null || true
  return 0
}

_tui_store_key_non_exported() {
  local prov="${1:-groq}" key_var="${2:-}" secret="${3:-}"
  if [[ ! "$key_var" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]]; then
    return 17
  fi
  if type _is_protected_env_name >/dev/null 2>&1 && _is_protected_env_name "$key_var"; then
    return 17
  fi
  printf -v "$key_var" '%s' "$secret"
  export -n "$key_var" 2>/dev/null || true
  if [ "$prov" = "groq" ] && [ "$key_var" != "GROQ_API_KEY" ]; then
    GROQ_API_KEY="$secret"
    export -n GROQ_API_KEY 2>/dev/null || true
  fi
  return 0
}

# --- PHASE 9: INTERACTIVE CONFIGURATION MENU ---

# Display and handle settings wizard inputs
show_config_menu() {
  while true; do
    local config_title=""
    config_title=" $(_msg config_title) "
    printf '\n%s%s%s\n' "${C_BANNER:-}" "$config_title" "${C_RST:-}" >&2

    local key_var_disp=""
    key_var_disp="$(provider_api_env_var_name "${PROVIDER:-groq}")"
    if type _resolve_provider_api_env_var >/dev/null 2>&1; then
      key_var_disp="$(_resolve_provider_api_env_var "${PROVIDER:-groq}" 2>/dev/null || printf '%s' "$key_var_disp")"
    fi

    print_menu_item 1 "$(_msg config_opt_provider)" "${PROVIDER:-groq}"
    print_menu_item 2 "$(_msg config_opt_model)" "${MODEL:-<Default>}"
    print_menu_item 3 "$(_msg config_opt_key)" "$key_var_disp" "$(_msg menu_env)"
    print_menu_item 4 "$(_msg config_opt_lang)" "${BASH4LLM_LANG:-en}"
    print_menu_item 5 "$(_msg config_opt_temp)" "${TEMPERATURE:-1.0}"
    print_menu_item 6 "$(_msg config_opt_tokens)" "${MAX_TOKENS:-4096}"
    print_menu_item 7 "$(_msg config_opt_threshold)" "${THRESHOLD:-1000}"
    print_menu_item 8 "$(_msg config_opt_format)" "${OUTPUT_MODE:-text}"
    print_menu_item 9 "$(_msg config_opt_refresh)"
    print_menu_item 10 "$(_msg config_opt_list)"
    print_menu_item 11 "$(_msg config_opt_return)"

    printf '%b----------------------------------------%b\n' "${C_BBLUE:-}" "${C_RST:-}" >&2

    local m_sel
    printf '  %s ' "$(_msg config_prompt)" >&2
    if ! IFS= read -r m_sel; then
      return 0
    fi
    m_sel="$(trim_space "$m_sel")"
    printf '\n' >&2

    case "$m_sel" in
      1)
        if select_provider_wizard; then
          save_all_configs_to_file || true
        fi
        ;;
      2)
        printf '\n  %s ' "$(_msg config_model_prompt_choice)" >&2
        local new_model
        if IFS= read -r new_model; then
          new_model="$(trim_space "$new_model")"
          if [ -z "$new_model" ]; then
            select_model_wizard
          else
            if validate_model_core "$new_model" >/dev/null 2>&1 && validate_model_dispatch "$new_model" >/dev/null 2>&1; then
              MODEL="$new_model"
              printf '\n  %s%s%s\n' "${C_GREEN:-}" "$(_msg config_model_success "$MODEL")" "${C_RST:-}" >&2
              sleep 1
            else
              printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg config_model_invalid)" "${C_RST:-}" >&2
              sleep 1
            fi
          fi
          save_all_configs_to_file || true
        fi
        ;;
      3)
        local key_var="" key_val="" key_state="" _rpae_rc=0
        if type _resolve_provider_api_env_var >/dev/null 2>&1; then
          key_var="$(_resolve_provider_api_env_var "${PROVIDER:-groq}")" || _rpae_rc=$?
          if [ "$_rpae_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
            printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg err_invalid_option)" "${C_RST:-}" >&2
            continue
          fi
        fi
        [ -n "$key_var" ] || key_var="$(provider_api_env_var_name "${PROVIDER:-groq}")"

        if [[ "$key_var" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]]; then
          key_val="${!key_var:-}"
        fi
        if [ -n "$key_val" ]; then
          key_state="[SET]"
        else
          key_state="<not set>"
        fi
        key_val=""

        # Never print plaintext API key to terminal/scrollback
        printf '\n  %s\n' "$(_msg config_key_title "$key_var" "$key_state")" >&2

        local new_key="" read_rc=0
        read_secure_input "new_key" "  $(_msg config_key_prompt)" 0 0 0 || read_rc=$?
        if [ "$read_rc" -eq 0 ] && [ -n "$new_key" ]; then
          local val_rc=0 loop_active=1
          while [ "$loop_active" -eq 1 ]; do
            printf '\n  %s\n' "$(_msg config_key_checking)" >&2
            val_rc=0
            validate_provider_key_dispatch "$new_key" || val_rc=$?

            if [ "$val_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
              printf '\n  %s%s%s\n' "${C_BRED:-}" "$(_msg config_key_invalid)" "${C_RST:-}" >&2
              loop_active=0
            elif [ "$val_rc" -eq 127 ]; then
              printf '\n  %s%s%s\n' "${C_YELLOW:-}" "$(_msg config_key_not_supported)" "${C_RST:-}" >&2
              _tui_store_key_non_exported "${PROVIDER:-groq}" "$key_var" "$new_key" || true
              loop_active=0
            elif [ "$val_rc" -eq 28 ]; then
              printf '\n  %s%s%s\n' "${C_BRED:-}" "$(_msg config_key_timeout)" "${C_RST:-}" >&2
              printf '  %s ' "$(_msg config_key_timeout_prompt)" >&2
              local timeout_choice
              if IFS= read -r timeout_choice; then
                timeout_choice="$(trim_space "${timeout_choice,,}")"
                if [ "$timeout_choice" = "r" ]; then
                  continue
                elif [ "$timeout_choice" = "p" ]; then
                  _tui_store_key_non_exported "${PROVIDER:-groq}" "$key_var" "$new_key" || true
                  printf '\n  %s%s%s\n' "${C_GREEN:-}" "$(_msg config_key_success)" "${C_RST:-}" >&2
                  loop_active=0
                else
                  loop_active=0
                fi
              else
                loop_active=0
              fi
            elif [ "$val_rc" -eq 0 ]; then
              printf '\n  %s%s%s\n' "${C_GREEN:-}" "$(_msg config_key_valid)" "${C_RST:-}" >&2
              _tui_store_key_non_exported "${PROVIDER:-groq}" "$key_var" "$new_key" || true
              printf '  %s%s%s\n' "${C_GREEN:-}" "$(_msg config_key_success)" "${C_RST:-}" >&2
              loop_active=0
            else
              printf '\n  %s%s%s\n' "${C_BRED:-}" "$(_msg config_key_invalid)" "${C_RST:-}" >&2
              printf '  %s' "$(_msg config_key_save_invalid_prompt)" >&2
              local confirm_save
              if IFS= read -r confirm_save; then
                confirm_save="$(trim_space "${confirm_save,,}")"
                if [[ "$confirm_save" =~ ^[yY](es)?$ ]]; then
                  _tui_store_key_non_exported "${PROVIDER:-groq}" "$key_var" "$new_key" || true
                  printf '\n  %s%s%s\n' "${C_GREEN:-}" "$(_msg config_key_success)" "${C_RST:-}" >&2
                fi
              fi
              loop_active=0
            fi
          done
        fi
        new_key=""
        ;;
      4)
        if prompt_lang_selection; then
          load_lang_secure "$BASH4LLM_LANG" || true
          save_all_configs_to_file || true
          printf '\n  %s%s%s\n' "${C_GREEN:-}" "$(_msg config_lang_success "$BASH4LLM_LANG")" "${C_RST:-}" >&2
        fi
        ;;
      5)
        printf '\n  %s ' "$(_msg config_temp_prompt)" >&2
        local new_temp
        if IFS= read -r new_temp; then
          new_temp="$(trim_space "$new_temp")"
          if [[ "$new_temp" =~ ^((0|1)(\.[0-9]+)?|2(\.0+)?)$ ]]; then
            TEMPERATURE="$new_temp"
            TURE="$new_temp"
            save_all_configs_to_file || true
            printf '\n  %s%s%s\n' "${C_GREEN:-}" "$(_msg config_temp_success)" "${C_RST:-}" >&2
          else
            printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg err_invalid_temp)" "${C_RST:-}" >&2
          fi
          sleep 1
        fi
        ;;
      6)
        printf '\n  %s ' "$(_msg config_tokens_prompt)" >&2
        local new_tokens
        if IFS= read -r new_tokens; then
          new_tokens="$(trim_space "$new_tokens")"
          if [[ "$new_tokens" =~ ^[1-9][0-9]{0,4}$ ]] && [ "$((10#$new_tokens))" -ge 1 ] && [ "$((10#$new_tokens))" -le 32768 ]; then
            MAX_TOKENS="$((10#$new_tokens))"
            save_all_configs_to_file || true
            printf '\n  %s%s%s\n' "${C_GREEN:-}" "$(_msg config_tokens_success)" "${C_RST:-}" >&2
          else
            printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg err_invalid_tokens)" "${C_RST:-}" >&2
          fi
          sleep 1
        fi
        ;;
      7)
        printf '\n  %s ' "$(_msg config_threshold_prompt)" >&2
        local new_threshold
        if IFS= read -r new_threshold; then
          new_threshold="$(trim_space "$new_threshold")"
          if [[ "$new_threshold" =~ ^[0-9]{1,8}$ ]] && [ "$((10#$new_threshold))" -ge 0 ] && [ "$((10#$new_threshold))" -le 10485760 ]; then
            THRESHOLD="$new_threshold"
            save_all_configs_to_file || true
            printf '\n  %s%s%s\n' "${C_GREEN:-}" "$(_msg config_threshold_success)" "${C_RST:-}" >&2
          else
            printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg err_invalid_threshold)" "${C_RST:-}" >&2
          fi
          sleep 1
        fi
        ;;
      8)
        printf '\n  %s ' "$(_msg config_format_prompt)" >&2
        local new_format
        if IFS= read -r new_format; then
          new_format="$(trim_space "$new_format")"
          case "$new_format" in
            text|raw|json|pretty)
              OUTPUT_MODE="$new_format"
              save_all_configs_to_file || true
              printf '\n  %s%s%s\n' "${C_GREEN:-}" "$(_msg config_format_success)" "${C_RST:-}" >&2
              ;;
            *)
              printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg err_invalid_format)" "${C_RST:-}" >&2
              ;;
          esac
          sleep 1
        fi
        ;;
      9)
        printf '\n  %s\n' "$(_msg config_refresh_start)" >&2
        resolve_provider_url "$PROVIDER" >/dev/null 2>&1 || true
        if ensure_api_key_for_provider "$PROVIDER"; then
          if refresh_models_dispatch; then
            _tui_load_models_cache
            printf '\n  %s%s%s\n' "${C_GREEN:-}" "$(_msg config_refresh_success)" "${C_RST:-}" >&2
          else
            printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg config_refresh_failed)" "${C_RST:-}" >&2
          fi
        fi
        ;;
      10)
        local cached_title=""
        cached_title=" $(_msg config_cached_title "$PROVIDER") "
        printf '\n%s%s%s%s\n\n' "${BG_WHITE:-}" "${C_BBLUE:-}" "$cached_title" "${C_RST:-}" >&2
        list_models_cli >&2 || true
        printf '%b----------------------------------------%b\n' "${C_BBLUE:-}" "${C_RST:-}" >&2
        ;;
      11 | q | Q | "")
        return 0
        ;;
      *)
        printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg err_invalid_option)" "${C_RST:-}" >&2
        ;;
    esac
  done
}
# --- PHASE 10: INTERACTIVE CONTEXTUAL TOOLS MENU ---

_tui_undo_locked() {
  local tfile="${1:-}" tmp_u="${2:-}" nlines=0
  [ -n "$tfile" ] && [ -n "$tmp_u" ] || return 1
  if [ -L "$tfile" ] || { [ -e "$tfile" ] && [ ! -f "$tfile" ]; }; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  [ -f "$tfile" ] && [ -s "$tfile" ] || return 2
  nlines="$(wc -l < "$tfile" 2>/dev/null | tr -d ' ' || echo 0)"
  [[ "$nlines" =~ ^[0-9]+$ ]] || nlines=0
  if [ "$nlines" -ge 2 ]; then
    head -n "$((nlines - 2))" "$tfile" > "$tmp_u" 2>/dev/null || return 1
    chmod 600 "$tmp_u" 2>/dev/null || return 1
    mv -f -- "$tmp_u" "$tfile" 2>/dev/null || return 1
    return 0
  elif [ "$nlines" -eq 1 ]; then
    : > "$tfile" 2>/dev/null || return 1
    chmod 600 "$tfile" 2>/dev/null || true
    return 3
  fi
  return 2
}

# Display and handle thread management utility outputs
show_thread_menu() {
  while true; do
    local current_friendly_title=""
    local meta_file="${BASH4LLM_CONFIG_DIR:-}/ui_state/threads/${THREAD_ID}.json"
    if [ ! -L "$meta_file" ] && [ -f "$meta_file" ]; then
      current_friendly_title="$(jq -r '.title // empty' "$meta_file" 2>/dev/null || true)"
    fi
    [ -n "$current_friendly_title" ] || current_friendly_title="$THREAD_ID"

    local thread_title=""
    thread_title=" $(_msg tools_title) "
    printf '\n%s%s%s\n' "${C_BANNER:-}" "$thread_title" "${C_RST:-}" >&2
    print_menu_item 1 "$(_msg tools_opt_rename)" "${current_friendly_title}"
    print_menu_item 2 "$(_msg tools_opt_delete)"
    print_menu_item 3 "$(_msg tools_opt_start)"
    print_menu_item 4 "$(_msg tools_opt_read_past)"
    print_menu_item 5 "$(_msg tools_opt_load_past)"
    print_menu_item 6 "$(_msg tools_opt_return)"

    printf '%b----------------------------------------%b\n' "${C_BBLUE:-}" "${C_RST:-}" >&2

    local m_sel
    printf '  %s ' "$(_msg tools_prompt)" >&2
    if ! IFS= read -r m_sel; then
      return 0
    fi
    m_sel="$(trim_space "$m_sel")"
    printf '\n' >&2

    case "$m_sel" in
      1)
        printf '\n  %s ' "$(_msg tools_rename_prompt)" >&2
        local new_title
        if IFS= read -r new_title; then
          new_title="$(trim_space "$new_title")"
          if [ -n "$new_title" ]; then
            if thread_rename_core "$THREAD_ID" "$new_title"; then
              printf '\n  %s%s%s\n' "${C_GREEN:-}" "$(_msg tools_rename_success)" "${C_RST:-}" >&2
            fi
          fi
        fi
        ;;
      2)
        printf '\n  %s ' "$(_msg tools_delete_warn "$THREAD_ID")" >&2
        local confirm
        if IFS= read -r confirm; then
          confirm="$(trim_space "$confirm")"
          if [[ "$confirm" =~ ^[yY](es|ES)?$ ]]; then
            if thread_delete_core "$THREAD_ID"; then
              printf '\n  %s%s%s\n' "${C_YELLOW:-}" "$(_msg tools_delete_success)" "${C_RST:-}" >&2
              sleep 1
              load_threads_wizard
            fi
            return 0
          else
            printf '\n  %s\n' "$(_msg tools_delete_cancel)" >&2
          fi
        fi
        ;;
      3)
        if _tui_create_new_thread "${BASH4LLM_HISTORY_DIR:-}/threads"; then
          printf '\n  %s%s%s\n' "${C_GREEN:-}" "$(_msg tools_new_session "$THREAD_ID")" "${C_RST:-}" >&2
          return 0
        fi
        ;;
      4)
        local hist_dir="${BASH4LLM_HISTORY_DIR:-}"
        local thread_dir="${hist_dir%/}/threads"
        local -a files=()
        local f mtime
        while IFS='|' read -r mtime f; do
          if [ ! -L "$f" ] && [ -f "$f" ] && [ "${f##*.}" = "ndjson" ]; then
            files+=("$f")
          fi
        done < <(_tui_list_files_sorted_by_mtime "$thread_dir" | tac_fallback)

        if [ "${#files[@]}" -eq 0 ]; then
          printf '\n  %s%s%s\n' "${C_YELLOW:-}" "$(_msg tools_err_no_threads)" "${C_RST:-}" >&2
          sleep 1
          continue
        fi

        local tmp_preview
        tmp_preview="$(_tmpf file "${RUN_TMPDIR:-$BASH4LLM_TMPDIR}" threads_view 2>/dev/null || true)"
        if [ -n "$tmp_preview" ]; then
          for f in "${files[@]}"; do
            [ ! -L "$f" ] && [ -f "$f" ] || continue
            local filename="${f##*/}"
            local tid="${filename%.ndjson}"
            local last_line last_ts last_date
            last_line="$(tail -n 1 "$f" 2>/dev/null || true)"
            last_ts="$(printf '%s' "$last_line" | jq -r '.ts // empty' 2>/dev/null || true)"
            last_date="$(_format_ts "$last_ts")"

            local cfg_dir="${BASH4LLM_CONFIG_DIR:-}"
            local meta_file="${cfg_dir%/}/ui_state/threads/${tid}.json"
            local title=""
            if [ ! -L "$meta_file" ] && [ -f "$meta_file" ]; then
              title="$(jq -r '.title // empty' "$meta_file" 2>/dev/null || true)"
            fi
            [ -n "$title" ] || title="$(_msg thread_default_title "${tid:0:8}")"
            title="$(printf '%s' "$title" | sanitize_llm_output)"

            printf "=== [%s] %s (ID: %s) ===\n" "$last_date" "$title" "$tid" >> "$tmp_preview"
            tail -n 20 "$f" | while IFS= read -r line || [ -n "$line" ]; do
              local role content
              role="$(printf '%s' "$line" | jq -r '.role // empty' 2>/dev/null || true)"
              content="$(printf '%s' "$line" | jq -r '.content // empty' 2>/dev/null || true)"
              content="$(printf '%s' "$content" | sanitize_llm_output)"
              if [ "$role" = "user" ]; then
                printf "  %s > %s\n" "$(_msg role_user_label)" "$content" >> "$tmp_preview"
              elif [ "$role" = "assistant" ]; then
                printf "  %s > %s\n\n" "$(_msg role_assistant_label)" "$content" >> "$tmp_preview"
              fi
            done
            printf "\n\n" >> "$tmp_preview"
          done

          if command -v less >/dev/null 2>&1; then
            if type _run_clean_env >/dev/null 2>&1; then
              LESSSECURE=1 _run_clean_env less -- "$tmp_preview"
            else
              LESSSECURE=1 less -- "$tmp_preview"
            fi
          else
            head -n 100 -- "$tmp_preview"
          fi
          rm -f -- "$tmp_preview" 2>/dev/null || true
        fi
        ;;
      5)
        load_threads_wizard
        if type thread_cache_invalidate >/dev/null 2>&1; then
          thread_cache_invalidate "$THREAD_ID" >/dev/null 2>&1 || true
        fi
        return 0
        ;;
      6 | q | Q | "")
        return 0
        ;;
      *)
        printf '\n  %s%s%s\n' "${C_RED:-}" "$(_msg err_invalid_option)" "${C_RST:-}" >&2
        ;;
    esac
  done
}

# --- PHASE 11: INTERACTIVE REPL CHAT LOOP ---

handle_sigint() {
  printf '\n' >&2
}

run_repl() {
  if [ -z "$THREAD_ID" ]; then
    load_threads_wizard
  fi

  # Protect TTY output inside REPL by enabling Core native ECMA-48 sanitizer by default
  : "${SANITIZE_OUTPUT:=1}"
  export SANITIZE_OUTPUT

  print_banner

  _tui_load_models_cache
  bind -x '"\t": _tui_readline_complete' 2>/dev/null || true
  trap handle_sigint INT

  history -c 2>/dev/null || true
  if [ -n "${HISTFILE:-}" ] && [ ! -L "$HISTFILE" ] && [ -f "$HISTFILE" ]; then
    history -r "$HISTFILE" 2>/dev/null || true
  fi

  set +o history 2>/dev/null || true
  set +e 2>/dev/null || true
  set +u 2>/dev/null || true

  if [ -t 0 ] && [ -c /dev/tty ]; then
    printf '\e[?2004h' >&2
  fi

  while true; do
    CONTENT=""
    local prompt_sym prompt_str
    prompt_sym="$(_msg prompt_tu)"

    if [ "$PRIVATE_MODE" -eq 1 ]; then
      prompt_str="${RL_START}${C_MAGENTA:-}${RL_END}$(_msg prompt_incognito) ${RL_START}${C_BRED:-}${RL_END}${prompt_sym} ${RL_START}${C_RST:-}${RL_END}"
    else
      prompt_str="${RL_START}${C_BCYAN:-}${RL_END}${prompt_sym} ${RL_START}${C_RST:-}${RL_END}"
    fi

    local userline=""
    IFS= read -r -e -p "$prompt_str" userline
    local read_rc=$?

    if [ "$read_rc" -ne 0 ]; then
      if [ "$read_rc" -eq 130 ]; then
        printf '\n' >&2
        continue
      fi
      printf '\n%s\n' "$(_msg exited)" >&2
      break
    fi

    userline="${userline//$'\e'[200~/}"
    userline="${userline//$'\e'[201~/}"
    userline="$(trim_space "$userline")"
    [ -z "$userline" ] && continue

    if [ "$PRIVATE_MODE" -ne 1 ] && [ -n "${HISTFILE:-}" ] && [ ! -L "$HISTFILE" ]; then
      history -s "$userline" 2>/dev/null || true
      history -w "$HISTFILE" 2>/dev/null || true
    fi

    case "$userline" in
      /exit | /quit)
        break
        ;;
      /clear)
        if [ -t 1 ]; then
          clear 2>/dev/null || printf '\033[H\033[2J' >&2
        fi
        print_banner
        continue
        ;;
      /help | /\?)
        printf "\n${C_LOGO:-}.  %s   ${C_RST:-}\n" "$(_msg cmd_help_title)" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/help, /?" "$( _msg help_desc_help )" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/exit, /quit" "$( _msg help_desc_exit )" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/clear" "$( _msg help_desc_clear )" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/thread" "$(_msg help_desc_thread)" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/private" "$(_msg help_desc_private)" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/config" "$( _msg help_desc_config )" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/undo" "$( _msg help_desc_undo )" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/status" "$( _msg help_desc_status )" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/system [prompt]" "$( _msg help_desc_system )" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/model [name]" "$( _msg help_desc_model )" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/temperature, /ture [v]" "$( _msg help_desc_temp )" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/max [valore]" "$( _msg help_desc_max )" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/threshold [val]" "$( _msg help_desc_threshold )" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/format [format]" "$( _msg help_desc_format )" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/file <path>" "$( _msg help_desc_file )" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/block" "$( _msg help_desc_block )" >&2
        printf "  ${C_BGREEN:-}%-22s${C_RST:-} %s\n" "/edit" "$( _msg help_desc_edit )"

        printf "\n${C_LOGO:-} %s ${C_RST:-}\n" "$(_msg cmd_help_shortcuts_title)" >&2
        printf "  ${C_BYELLOW:-}%-15s${C_RST:-} %s\n" "Ctrl + D" "$( _msg help_sc_d_desc )" >&2
        printf "  ${C_BYELLOW:-}%-15s${C_RST:-} %s\n" "Ctrl + C" "$( _msg help_sc_c_desc )" >&2
        printf "  ${C_BYELLOW:-}%-15s${C_RST:-} %s\n" "Ctrl + L" "$( _msg help_sc_l_desc )" >&2
        printf "  ${C_BYELLOW:-}%-15s${C_RST:-} %s\n" "Ctrl + A / E" "$( _msg help_sc_ae_desc )" >&2
        printf "  ${C_BYELLOW:-}%-15s${C_RST:-} %s\n" "Ctrl + U / K" "$( _msg help_sc_uk_desc )"

        printf '%b----------------------------------------%b\n' "${C_BGREEN:-}" "${C_RST:-}" >&2
        continue
        ;;
      /private)
        if [ "$PRIVATE_MODE" -eq 0 ]; then
          PRIVATE_MODE=1
          ORIG_HISTFILE="${HISTFILE:-}"
          HISTFILE=""
          printf '\n%b########################################%b' "${C_MAGENTA:-}" "${C_RST:-}" >&2
          printf '\n%s%s%s\n\n' "${C_MAGENTA:-}" "$(_msg cmd_private_on)" "${C_RST:-}" >&2
        else
          PRIVATE_MODE=0
          HISTFILE="${ORIG_HISTFILE:-${BASH4LLM_HISTORY_DIR:-}/tui_history}"
          printf '\n%s%s%s\n\n' "${C_GREEN:-}" "$(_msg cmd_private_off)" "${C_RST:-}" >&2
        fi
        continue
        ;;
      /thread | /threads)
        show_thread_menu
        continue
        ;;
      /config)
        show_config_menu
        continue
        ;;
      /undo)
        local hist_dir="${BASH4LLM_HISTORY_DIR:-}"
        local thread_file="${hist_dir%/}/threads/${THREAD_ID}.ndjson"
        if [ -L "$thread_file" ] || { [ -e "$thread_file" ] && [ ! -f "$thread_file" ]; }; then
          log_error "SEC" "Symbolic link or non-regular thread file rejected: $thread_file"
          continue
        fi
        if [ -f "$thread_file" ] && [ -s "$thread_file" ]; then
          local tmp_undo="" undo_rc=0
          tmp_undo="$( ( umask 077; mktemp "${hist_dir%/}/threads/.tui-undo.XXXXXX" ) 2>/dev/null || true )"
          if [ -z "$tmp_undo" ]; then
            printf '%s\n' "$(_msg cmd_undo_error_tmp)" >&2
            continue
          fi
          lock_exec "${thread_file}.lock" "${BASH4LLM_LOCK_TIMEOUT_HISTORY:-10}" -- _tui_undo_locked "$thread_file" "$tmp_undo" || undo_rc=$?
          rm -f -- "$tmp_undo" 2>/dev/null || true
          if [ "$undo_rc" -eq 0 ]; then
            if type thread_cache_invalidate >/dev/null 2>&1; then
              thread_cache_invalidate "$THREAD_ID" >/dev/null 2>&1 || true
            fi
            if type _se_invalidate_cache_for_sid >/dev/null 2>&1; then
              _se_invalidate_cache_for_sid "$THREAD_ID" >/dev/null 2>&1 || true
            fi
            if type _thread_meta_and_index_locked >/dev/null 2>&1 && [ -n "${HISTORY_LOCK:-}" ]; then
              lock_exec "$HISTORY_LOCK" 10 -- _thread_meta_and_index_locked "$THREAD_ID" "$thread_file" "true" "" >/dev/null 2>&1 || true
            fi
            printf '\n%s%s%s\n\n' "${C_YELLOW:-}" "$(_msg cmd_undo_success)" "${C_RST:-}" >&2
          elif [ "$undo_rc" -eq 3 ]; then
            if type thread_cache_invalidate >/dev/null 2>&1; then
              thread_cache_invalidate "$THREAD_ID" >/dev/null 2>&1 || true
            fi
            if type _se_invalidate_cache_for_sid >/dev/null 2>&1; then
              _se_invalidate_cache_for_sid "$THREAD_ID" >/dev/null 2>&1 || true
            fi
            printf '\n%s%s%s\n\n' "${C_YELLOW:-}" "$(_msg cmd_undo_truncated)" "${C_RST:-}" >&2
          elif [ "$undo_rc" -eq 2 ]; then
            printf '\n%s\n\n' "$(_msg cmd_undo_empty)" >&2
          elif [ "$undo_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
            log_error "SEC" "Symbolic link or non-regular thread file rejected during /undo"
          else
            printf '%s\n' "$(_msg cmd_undo_error_tmp)" >&2
          fi
        else
          printf '\n%s\n\n' "$(_msg cmd_undo_no_hist)" >&2
        fi
        continue
        ;;
      /status)
        local hist_dir="${BASH4LLM_HISTORY_DIR:-}"
        local thread_file="${hist_dir%/}/threads/${THREAD_ID}.ndjson"
        local msg_count=0 size_bytes=0
        if [ ! -L "$thread_file" ] && [ -f "$thread_file" ]; then
          msg_count="$(wc -l < "$thread_file" 2>/dev/null | tr -d ' ' || echo 0)"
          size_bytes="$(file_size "$thread_file" 2>/dev/null || echo 0)"
        fi
        local stat_title=""
        stat_title=" $(_msg cmd_status_title) "
        printf '\n%s%s%s%s\n\n' "${BG_WHITE:-}" "${C_BBLUE:-}" "$stat_title" "${C_RST:-}" >&2

        printf "  %b%s%b : %s\n" "${C_CYAN:-}" "$(_msg cmd_status_provider)" "${C_RST:-}" "$(color_attributes "${PROVIDER:-}")" >&2
        printf "  %b%s%b : %s\n" "${C_CYAN:-}" "$(_msg cmd_status_model)" "${C_RST:-}" "$(color_attributes "${MODEL:-}")" >&2
        printf "  %b%s%b : %s\n" "${C_CYAN:-}" "$(_msg cmd_status_temp)" "${C_RST:-}" "${TEMPERATURE:-1.0}" >&2
        printf "  %b%s%b : %s\n" "${C_CYAN:-}" "$(_msg label_tokens)" "${C_RST:-}" "${MAX_TOKENS:-4096}" >&2

        local current_friendly_title=""
        local meta_file="${BASH4LLM_CONFIG_DIR:-}/ui_state/threads/${THREAD_ID}.json"
        if [ ! -L "$meta_file" ] && [ -f "$meta_file" ]; then
          current_friendly_title="$(jq -r '.title // empty' "$meta_file" 2>/dev/null || true)"
        fi
        [ -n "$current_friendly_title" ] || current_friendly_title="$(_msg attribute_not_configured)"

        printf "  %b%s%b : %s\n" "${C_CYAN:-}" "$(_msg label_threshold)" "${C_RST:-}" "${THRESHOLD:-1000}" >&2
        printf "  %b%s%b : %s\n" "${C_CYAN:-}" "$(_msg label_format)" "${C_RST:-}" "${OUTPUT_MODE:-text}" >&2
        printf "  %b%s%b : %s\n" "${C_CYAN:-}" "$(_msg label_thread_title)" "${C_RST:-}" "$(color_attributes "${current_friendly_title}")" >&2
        printf "  %b%s%b : %s\n" "${C_CYAN:-}" "$(_msg cmd_status_session)" "${C_RST:-}" "$(color_attributes "${THREAD_ID:-}")" >&2

        local bytes_msgs_fmt
        bytes_msgs_fmt="$(_msg cmd_status_bytes_msgs "$size_bytes" "$msg_count")"
        printf "  %b%s%b : %s (%s)\n" "${C_CYAN:-}" "$(_msg cmd_status_file)" "${C_RST:-}" "$(basename -- "$thread_file")" "$bytes_msgs_fmt" >&2

        if [ -n "${SYSTEM_PROMPT:-}" ]; then
          printf "  %b%s%b : %s\n" "${C_CYAN:-}" "$(_msg cmd_status_sys_prompt)" "${C_RST:-}" "${SYSTEM_PROMPT}" >&2
        else
          printf "  %b%s%b : %s\n" "${C_CYAN:-}" "$(_msg cmd_status_sys_prompt)" "${C_RST:-}" "$(color_attributes "$(_msg cmd_status_sys_not_set)")" >&2
        fi
        printf '\n' >&2
        continue
        ;;
      /system | /system\ *)
        if [ "$userline" = "/system" ]; then
          if [ -n "${SYSTEM_PROMPT:-}" ]; then
            printf '\n%s\n%s\n\n' "$(_msg cmd_system_active)" "${SYSTEM_PROMPT}" >&2
          else
            printf '\n%s\n\n' "$(_msg cmd_system_not_set)" >&2
          fi
        else
          local new_sys="${userline#/system }"
          SYSTEM_PROMPT="$(trim_space "$new_sys")"
          printf '\n%s%s%s\n\n' "${C_GREEN:-}" "$(_msg cmd_system_updated)" "${C_RST:-}" >&2
        fi
        continue
        ;;
      /model | /model\ *)
        if [ "$userline" = "/model" ]; then
          printf '\n  %s: %s\n\n' "$(_msg cmd_status_model)" "${MODEL}" >&2
        else
          local new_model="${userline#/model }"
          new_model="${new_model//[^a-zA-Z0-9._\/:+@=-]/}"
          new_model="$(trim_space "$new_model")"
          if [ -z "$new_model" ]; then
            printf '%s\n' "$(_msg cmd_model_invalid)" >&2
          else
            if validate_model_core "$new_model" >/dev/null 2>&1 && validate_model_dispatch "$new_model" >/dev/null 2>&1; then
              MODEL="$new_model"
              save_all_configs_to_file || true
              printf '\n%s%s%s\n\n' "${C_GREEN:-}" "$(_msg cmd_model_success "$MODEL")" "${C_RST:-}" >&2
            else
              printf '%s\n' "$(_msg cmd_model_not_supported "$new_model")" >&2
            fi
          fi
        fi
        continue
        ;;
      /temperature | /ture | /temperature\ * | /ture\ *)
        if [ "$userline" = "/temperature" ] || [ "$userline" = "/ture" ]; then
          printf '\n  %s: %s\n\n' "$(_msg cmd_status_temp)" "${TEMPERATURE}" >&2
        else
          local val=""
          if [[ "$userline" == /temperature\ * ]]; then
            val="${userline#/temperature }"
          else
            val="${userline#/ture }"
          fi
          val="$(trim_space "$val")"
          if [[ "$val" =~ ^((0|1)(\.[0-9]+)?|2(\.0+)?)$ ]]; then
            TEMPERATURE="$val"
            TURE="$val"
            save_all_configs_to_file || true
            printf '\n%s%s%s\n\n' "${C_GREEN:-}" "$(_msg cmd_temp_success "${TEMPERATURE}")" "${C_RST:-}" >&2
          else
            printf '\n%s%s%s\n\n' "${C_RED:-}" "$(_msg err_invalid_temp)" "${C_RST:-}" >&2
          fi
        fi
        continue
        ;;
      /max | /max\ *)
        if [ "$userline" = "/max" ]; then
          printf '\n  %s: %s\n\n' "$(_msg label_tokens)" "${MAX_TOKENS}" >&2
        else
          local val="${userline#/max }"
          val="$(trim_space "$val")"
          if [[ "$val" =~ ^[1-9][0-9]{0,4}$ ]] && [ "$((10#$val))" -ge 1 ] && [ "$((10#$val))" -le 32768 ]; then
            MAX_TOKENS="$((10#$val))"
            save_all_configs_to_file || true
            printf '\n%s%s%s\n\n' "${C_GREEN:-}" "$(_msg cmd_tokens_success "${MAX_TOKENS}")" "${C_RST:-}" >&2
          else
            printf '\n%s%s%s\n\n' "${C_RED:-}" "$(_msg err_invalid_tokens)" "${C_RST:-}" >&2
          fi
        fi
        continue
        ;;
      /threshold | /threshold\ *)
        if [ "$userline" = "/threshold" ]; then
          printf '\n  %s: %s\n\n' "$(_msg label_threshold)" "${THRESHOLD}" >&2
        else
          local val="${userline#/threshold }"
          val="$(trim_space "$val")"
          if [[ "$val" =~ ^[0-9]{1,8}$ ]] && [ "$((10#$val))" -ge 0 ] && [ "$((10#$val))" -le 10485760 ]; then
            THRESHOLD="$((10#$val))"
            save_all_configs_to_file || true
            printf '\n%s%s%s\n\n' "${C_GREEN:-}" "$(_msg cmd_threshold_success "${THRESHOLD}")" "${C_RST:-}" >&2
          else
            printf '\n%s%s%s\n\n' "${C_RED:-}" "$(_msg err_invalid_threshold)" "${C_RST:-}" >&2
          fi
        fi
        continue
        ;;
      /format | /format\ *)
        if [ "$userline" = "/format" ]; then
          printf '\n  %s: %s\n\n' "$(_msg label_format)" "${OUTPUT_MODE}" >&2
        else
          local val="${userline#/format }"
          val="$(trim_space "$val")"
          case "$val" in
            text|raw|json|pretty)
              OUTPUT_MODE="$val"
              save_all_configs_to_file || true
              printf '\n%s%s%s\n\n' "${C_GREEN:-}" "$(_msg cmd_format_success "${OUTPUT_MODE}")" "${C_RST:-}" >&2
              ;;
            *)
              printf '\n%s%s%s\n\n' "${C_RED:-}" "$(_msg err_invalid_format)" "${C_RST:-}" >&2
              ;;
          esac
        fi
        continue
        ;;
      /file | /file\ *)
        local file_cmd_args=""
        if [ "$userline" = "/file" ]; then
          printf '%s\n' "$(_msg cmd_file_syntax)" >&2
          continue
        fi
        file_cmd_args="${userline#/file }"
        file_cmd_args="$(trim_space "$file_cmd_args")"
        if [ -z "$file_cmd_args" ]; then
          printf '%s\n' "$(_msg cmd_file_syntax)" >&2
          continue
        fi

        local file_path file_prompt file_content combined_prompt
        if [[ "$file_cmd_args" =~ ^\"([^\"]+)\"[[:space:]]*(.*)$ ]]; then
          file_path="${BASH_REMATCH[1]}"
          file_prompt="${BASH_REMATCH[2]}"
        elif [[ "$file_cmd_args" =~ ^\'([^\']+)\'[[:space:]]*(.*)$ ]]; then
          file_path="${BASH_REMATCH[1]}"
          file_prompt="${BASH_REMATCH[2]}"
        else
          file_path="${file_cmd_args%% *}"
          if [ "$file_path" = "$file_cmd_args" ]; then
            file_prompt=""
          else
            file_prompt="${file_cmd_args#* }"
          fi
        fi
        file_prompt="$(trim_space "$file_prompt")"
        if [[ "$file_path" =~ ^~(/|$) ]]; then
          file_path="${HOME%/}${file_path#\~}"
        fi

        local _fv_rc=0
        if type _verify_path_no_symlinks >/dev/null 2>&1; then
          _verify_path_no_symlinks "$file_path" 0 || _fv_rc=$?
          if [ "$_fv_rc" -eq 1 ] || [ -L "$file_path" ]; then
            log_error "SEC" "Symbolic link or unverifiable file rejected for /file: $file_path"
            continue
          fi
        elif [ -L "$file_path" ]; then
          log_error "SEC" "Symbolic link rejected for /file: $file_path"
          continue
        fi

        validate_file_input "$file_path"
        local check_rc=$?
        case "$check_rc" in
          1) printf '%s\n' "$(_msg cmd_file_syntax)" >&2; continue ;;
          2) printf '%s\n' "$(_msg cmd_file_not_found "$file_path")" >&2; continue ;;
          3) printf '%s\n' "$(_msg cmd_file_err_empty "$file_path")" >&2; continue ;;
          4) printf '%s\n' "$(_msg cmd_file_err_binary "$file_path")" >&2; continue ;;
        esac

        local file_size_val
        file_size_val="$(file_size "$file_path" 2>/dev/null || echo 0)"
        if [ "$file_size_val" -gt 102400 ]; then
          printf '%s\n' "$(_msg cmd_file_limit "$file_path" "$((file_size_val / 1024))")" >&2
          continue
        fi

        file_content="$(cat -- "$file_path" 2>/dev/null || true)"
        if [ -n "$file_prompt" ]; then
          combined_prompt="$(printf 'Prompt: %s\n\n[File Attached: %s]\n---\n%s\n---\n' \
            "$file_prompt" "${file_path##*/}" "$file_content")"
        else
          combined_prompt="$(printf '[File Attached: %s]\n---\n%s\n---\n' \
            "${file_path##*/}" "$file_content")"
        fi

        CONTENT="$combined_prompt"
        ;;
      /block)
        printf '%s\n' "$(_msg cmd_block_enter)" >&2
        local block_content="" block_line="" read_block_rc=0
        while true; do
          block_line=""
          IFS= read -r -e -p "  | " block_line
          read_block_rc=$?
          if [ "$read_block_rc" -ne 0 ]; then
            printf '\n%s\n' "$(_msg cmd_block_interrupted)" >&2
            block_content=""
            break
          fi
          if [ "$block_line" = "/end" ]; then
            break
          fi
          if [ -z "$block_content" ]; then
            block_content="$block_line"
          else
            block_content="${block_content}"$'\n'"$block_line"
          fi
        done
        if [ -n "$block_content" ]; then
          CONTENT="$block_content"
        else
          continue
        fi
        ;;
      /edit)
        local editor_cmd editor_bin=""
        editor_cmd="${EDITOR:-nano}"
        editor_cmd="${editor_cmd%% *}"

        if [[ "$editor_cmd" =~ ^[a-zA-Z0-9._/+-]+$ ]]; then
          editor_bin="$(type -P "$editor_cmd" 2>/dev/null || true)"
        fi
        if [ -z "$editor_bin" ]; then
          editor_bin="$(type -P nano 2>/dev/null || type -P vi 2>/dev/null || true)"
        fi
        if [ -z "$editor_bin" ]; then
          printf '%s\n' "$(_msg cmd_edit_no_editor)" >&2
          continue
        fi

        local tmp_edit_file
        tmp_edit_file="$(_tmpf file "${RUN_TMPDIR:-$BASH4LLM_TMPDIR}" edit 2>/dev/null || true)"
        if [ -z "$tmp_edit_file" ] || [ -L "$tmp_edit_file" ] || [ ! -f "$tmp_edit_file" ]; then
          printf '%s\n' "$(_msg cmd_edit_error_tmp)" >&2
          continue
        fi

        (
          if type _strip_secret_vars >/dev/null 2>&1; then _strip_secret_vars; fi
          exec "$editor_bin" "$tmp_edit_file"
        )

        if [ ! -L "$tmp_edit_file" ] && [ -s "$tmp_edit_file" ]; then
          if validate_file_input "$tmp_edit_file" >/dev/null 2>&1; then
            local edit_sz
            edit_sz="$(file_size "$tmp_edit_file" 2>/dev/null || echo 0)"
            if [ "$edit_sz" -le 102400 ]; then
              CONTENT="$(cat -- "$tmp_edit_file")"
            else
              printf '%s\n' "$(_msg cmd_file_limit "$tmp_edit_file" "$((edit_sz / 1024))")" >&2
              rm -f -- "$tmp_edit_file" 2>/dev/null || true
              continue
            fi
          else
            printf '%s\n' "$(_msg cmd_file_err_binary "$tmp_edit_file")" >&2
            rm -f -- "$tmp_edit_file" 2>/dev/null || true
            continue
          fi
        else
          printf '%s\n' "$(_msg cmd_edit_empty)" >&2
          rm -f -- "$tmp_edit_file" 2>/dev/null || true
          continue
        fi
        rm -f -- "$tmp_edit_file" 2>/dev/null || true
        ;;
      /*)
        printf '  %s\n' "$(_msg cmd_unknown_slash)" >&2
        continue
        ;;
    esac

    if [ -z "${CONTENT:-}" ] && [ -n "${userline:-}" ]; then
      CONTENT="$userline"
    fi

    local run_tmp="${RUN_TMPDIR:-}"
    BUILD_MESSAGES_FILE="${run_tmp%/}/thread-${THREAD_ID}-messages.json"
    if [ -L "$BUILD_MESSAGES_FILE" ] || { [ -e "$BUILD_MESSAGES_FILE" ] && [ ! -f "$BUILD_MESSAGES_FILE" ]; } \
       || { type _verify_path_no_symlinks >/dev/null 2>&1 && ! _verify_path_no_symlinks "$BUILD_MESSAGES_FILE" 1; }; then
      log_error "SEC" "Symbolic link or unsafe BUILD_MESSAGES_FILE path rejected: $BUILD_MESSAGES_FILE"
      continue
    fi
    export BUILD_MESSAGES_FILE

    _engine_available=0
    _engine_path="${BASH4LLM_EXTRAS_DIR:-}/session/session-engine.sh"
    if [ ! -L "$_engine_path" ] && [ -f "$_engine_path" ] && type session_engine_build_window >/dev/null 2>&1; then
      _engine_available=1
    fi

    if [ "${_engine_available:-0}" -eq 1 ]; then
      local _se_rc=0
      session_engine_build_window "$THREAD_ID" "${SESSION_WINDOW:-10}" "${BASH4LLM_SESSION_TARGET_BYTES:-}" "$BUILD_MESSAGES_FILE" >/dev/null 2>&1 || _se_rc=$?
      if [ "$_se_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
        log_error "SEC" "session_engine_build_window rejected thread context"
        continue
      elif [ "$_se_rc" -ne 0 ]; then
        thread_read_window "$THREAD_ID" "${SESSION_WINDOW:-10}" "$BUILD_MESSAGES_FILE" >/dev/null 2>&1 || true
      fi
    else
      thread_read_window "$THREAD_ID" "${SESSION_WINDOW:-10}" "$BUILD_MESSAGES_FILE" >/dev/null 2>&1 || true
    fi

    if [ -z "${MODEL:-}" ]; then
      if resolve_model >/dev/null 2>&1 && [ -n "${FINAL_MODEL:-}" ]; then
        MODEL="$FINAL_MODEL"
      else
        log_error "TUI" "No valid model selected. Please select a model via /config."
        continue
      fi
    fi

    if ! build_payload_from_vars >/dev/null 2>&1; then
      log_error "TUI" "$(_msg cmd_err_payload)"
      continue
    fi

    if ! ensure_api_key_for_provider "$PROVIDER"; then
      log_error "APIKEY" "$(_msg cmd_err_key "$PROVIDER")"
      continue
    fi

    local model_header_color="${C_BGREEN:-}"
    if [ "$PRIVATE_MODE" -eq 1 ]; then
      model_header_color="${C_BMAGENTA:-}"
    fi

    printf '\n%s%s - %s:%s\n' "$model_header_color" "$PROVIDER" "$MODEL" "${C_RST:-}" >&2

    IS_STREAMING=1
    local call_rc=0

    trap 'printf "\n%s\n" "$(_msg err_interrupted_user)" >&2; call_rc=130' INT
    if [ "${STREAM_MODE:-0}" -eq 1 ] && [ "${OUTPUT_MODE:-text}" != "json" ] && [ "${OUTPUT_MODE:-text}" != "pretty" ]; then
      call_api_streaming
      call_rc=$?
    else
      perform_request_once
      call_rc=$?
    fi
    trap handle_sigint INT
    IS_STREAMING=0

    if [ "$call_rc" -eq 0 ] && [ "${DRY_RUN:-0}" -ne 1 ] && [ "$PRIVATE_MODE" -ne 1 ]; then
      local meta_source="cli"
      local meta_cmd
      meta_cmd="$(thread_sanitize_cmd "$0")"
      local meta_json
      meta_json="$(jq -c -n --arg source "$meta_source" --arg cmd "$meta_cmd" --arg id "" '{source:$source, cmd:$cmd, id:$id}')"

      if [ "${_engine_available:-0}" -eq 1 ]; then
        local _sea_u_rc=0
        session_engine_append "$THREAD_ID" "user" "$CONTENT" "$meta_json" >/dev/null 2>&1 || _sea_u_rc=$?
        if [ "$_sea_u_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
          log_error "SEC" "session_engine_append rejected user turn"
        elif [ "$_sea_u_rc" -ne 0 ]; then
          thread_append "$THREAD_ID" "user" "$CONTENT" "$meta_json" >/dev/null 2>&1 || true
        fi
      else
        thread_append "$THREAD_ID" "user" "$CONTENT" "$meta_json" >/dev/null 2>&1 || true
      fi

      if [ ! -L "${RESP:-}" ] && [ -s "${RESP:-}" ]; then
        local assistant_text
        assistant_text="$(extract_text_from_resp 2>/dev/null || true)"
        assistant_text="$(printf '%s' "$assistant_text" | sanitize_llm_output | tr -d '\015' || true)"

        if [ -n "$assistant_text" ]; then
          meta_source="provider"
          meta_json="$(jq -c -n --arg source "$meta_source" --arg model "$MODEL" --arg id "" '{source:$source, model:$model, id:$id}')"

          if [ "${_engine_available:-0}" -eq 1 ]; then
            local _sea_a_rc=0
            session_engine_append "$THREAD_ID" "assistant" "$assistant_text" "$meta_json" >/dev/null 2>&1 || _sea_a_rc=$?
            if [ "$_sea_a_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
              log_error "SEC" "session_engine_append rejected assistant turn"
            elif [ "$_sea_a_rc" -ne 0 ]; then
              thread_append "$THREAD_ID" "assistant" "$assistant_text" "$meta_json" >/dev/null 2>&1 || true
            fi
          else
            thread_append "$THREAD_ID" "assistant" "$assistant_text" "$meta_json" >/dev/null 2>&1 || true
          fi
        fi
      fi
    fi

    unset CONTENT
    printf '\n' >&2
  done

  if [ -t 0 ] && [ -c /dev/tty ]; then
    printf '\e[?2004l' >&2
    stty echo < /dev/tty 2>/dev/null || true
  fi
  return 0
}

# --- OPERATIONAL ENTRY POINT ---
if [ "${BASH_SOURCE[0]}" = "$0" ] && [ "${B4L_TUI_SOURCE_ONLY:-0}" -ne 1 ]; then
  run_repl
  exit 0
fi
