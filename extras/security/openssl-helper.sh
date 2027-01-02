#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# =============================================================================
# Bash4LLM⁺ — Bash-first wrapper for the LLM
# File: extras/security/openssl-helper.sh
# Authority: Architecture Specification (Edition 2026.1)
# Component: Optional OpenSSL Security & Vault Helper (B4LV2 Encrypt-then-MAC)
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# =============================================================================

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
  umask 077
fi

# Standalone fallback aligned with Core (used only when sourced outside bash4llm)
if ! type _resolve_openssl_bin >/dev/null 2>&1; then
  _resolve_openssl_bin() {
    local mode="${1:-any}"
    local cand="" path_bin="" eossl_bin="" ver_str="" pkey_help=""
    local saw_libressl=0 saw_legacy=0 saw_exec_err=0 fallback_libressl_rawin=""
    local -a candidates=() seen_cands=()
    local existing="" dup=0

    path_bin="$(type -P openssl 2>/dev/null || true)"
    [ -n "$path_bin" ] && candidates+=("$path_bin")

    eossl_bin="$(type -P eopenssl 2>/dev/null || true)"
    [ -n "$eossl_bin" ] && candidates+=("$eossl_bin")
    candidates+=(
      "/usr/local/bin/eopenssl"
      "/usr/local/bin/eopenssl35"
      "/opt/homebrew/opt/openssl@3/bin/openssl"
      "/usr/local/opt/openssl@3/bin/openssl"
      "/usr/local/bin/openssl"
    )

    for cand in ${candidates[@]+"${candidates[@]}"}; do
      if [ -z "$cand" ] || [ ! -x "$cand" ] || [ -d "$cand" ]; then
        continue
      fi
      dup=0
      for existing in ${seen_cands[@]+"${seen_cands[@]}"}; do
        if [ "$existing" = "$cand" ]; then dup=1; break; fi
      done
      [ "$dup" -eq 1 ] && continue
      seen_cands+=("$cand")

      if [ "$mode" != "ed25519" ]; then
        printf '%s' "$cand"
        return 0
      fi

      ver_str=""
      if ! ver_str="$(LC_ALL=C "$cand" version 2>/dev/null)" || [ -z "$ver_str" ]; then
        saw_exec_err=1
        continue
      fi
      IFS= read -r ver_str <<< "$ver_str" || true
      ver_str="${ver_str%$'\r'}"
      pkey_help="$(LC_ALL=C "$cand" pkeyutl -help 2>&1 || true)"

      if [[ "$ver_str" == OpenSSL* ]]; then
        if [[ "$pkey_help" == *"-rawin"* ]]; then
          printf '%s' "$cand"
          return 0
        fi
        saw_legacy=1
      elif [[ "$ver_str" == LibreSSL* ]]; then
        if [[ "$pkey_help" == *"-rawin"* ]]; then
          [ -z "$fallback_libressl_rawin" ] && fallback_libressl_rawin="$cand"
        else
          saw_libressl=1
        fi
      else
        saw_exec_err=1
      fi
    done

    if [ -n "$fallback_libressl_rawin" ]; then
      printf '%s' "$fallback_libressl_rawin"
      return 0
    fi

    [ "$saw_libressl" -eq 1 ] && return 2
    [ "$saw_legacy" -eq 1 ] && return 3
    [ "$saw_exec_err" -eq 1 ] && return 4
    return 1
  }
fi

# Soft dependency check via unified OpenSSL resolver
_BASH4LLM_VAULT_PBKDF2=0
_b4l_ossl_boot="$(_resolve_openssl_bin "any" 2>/dev/null || true)"
if [ -z "$_b4l_ossl_boot" ] || [ ! -x "$_b4l_ossl_boot" ] || [ -d "$_b4l_ossl_boot" ]; then
  BASH4LLM_OPENSSL_ACTIVE=0
  unset _b4l_ossl_boot
  if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit 0
  else
    return 0
  fi
fi

# Set active flag once OpenSSL binary resolution succeeds
BASH4LLM_OPENSSL_ACTIVE=1

# Probe B4LV2 primitives via fd:3 (zero credentials in argv / env / temp files)
_b4l_awk_bin="$(type -P awk 2>/dev/null || true)"
_b4l_tr_bin="$(type -P tr 2>/dev/null || true)"
_b4l_fold_bin="$(type -P fold 2>/dev/null || true)"
if [ -n "$_b4l_awk_bin" ] && [ -n "$_b4l_tr_bin" ] && [ -n "$_b4l_fold_bin" ]; then
  _b4l_k_probe="$(LC_ALL=C "$_b4l_ossl_boot" enc -aes-256-cbc -md sha512 -pbkdf2 -iter 10 -S 0011223344556677 -pass fd:3 -P </dev/null 3< <(printf '%s\n' "b4lv2-probe") 2>/dev/null || true)"
  _b4l_k_hex="$(printf '%s\n' "$_b4l_k_probe" | LC_ALL=C "$_b4l_awk_bin" '{ sub(/\r$/, "") } /^key=[0-9A-Fa-f]+$/ { print tolower(substr($0, 5)); exit }' 2>/dev/null || true)"
  _b4l_d_probe="$(printf 'b4lv2' | LC_ALL=C "$_b4l_ossl_boot" dgst -sha256 -r 2>/dev/null || true)"
  _b4l_d_raw="${_b4l_d_probe%%$'\n'*}"
  _b4l_d_raw="${_b4l_d_raw%$'\r'}"
  _b4l_d_hex="${_b4l_d_raw%%[[:space:]]*}"
  _b4l_d_hex="${_b4l_d_hex,,}"
  if [[ "$_b4l_k_hex" =~ ^[0-9a-f]{64}$ ]] && [[ "$_b4l_d_hex" =~ ^[0-9a-f]{64}$ ]]; then
    _b4l_b64_probe="$(
      if printf 'ok' \
         | LC_ALL=C "$_b4l_ossl_boot" enc -aes-256-cbc -md sha256 -pbkdf2 -iter 1 -salt -pass fd:3 3< <(printf '%s\n' "b4lv2-probe") 2>/dev/null \
         | LC_ALL=C "$_b4l_ossl_boot" enc -base64 2>/dev/null \
         | LC_ALL=C "$_b4l_tr_bin" -d '\012\015'; then
        _b4l_ps=("${PIPESTATUS[@]}")
      else
        _b4l_ps=("${PIPESTATUS[@]}")
      fi
      [ "${#_b4l_ps[@]}" -eq 4 ] && [ "${_b4l_ps[0]:-1}" -eq 0 ] && [ "${_b4l_ps[1]:-1}" -eq 0 ] && [ "${_b4l_ps[2]:-1}" -eq 0 ] && [ "${_b4l_ps[3]:-1}" -eq 0 ]
    )" || _b4l_b64_probe=""
    if [ -n "$_b4l_b64_probe" ]; then
      _b4l_dec_probe="$(
        if ( if printf '%s' "$_b4l_b64_probe" | LC_ALL=C "$_b4l_fold_bin" -w 64; then _b4l_fps=("${PIPESTATUS[@]}"); [ "${#_b4l_fps[@]}" -eq 2 ] && [ "${_b4l_fps[0]:-1}" -eq 0 ] && [ "${_b4l_fps[1]:-1}" -eq 0 ] && printf '\012'; else exit 1; fi ) \
           | LC_ALL=C "$_b4l_ossl_boot" enc -base64 -d 2>/dev/null \
           | LC_ALL=C "$_b4l_ossl_boot" enc -aes-256-cbc -d -md sha256 -pbkdf2 -iter 1 -salt -pass fd:3 3< <(printf '%s\n' "b4lv2-probe") 2>/dev/null; then
          _b4l_ps=("${PIPESTATUS[@]}")
        else
          _b4l_ps=("${PIPESTATUS[@]}")
        fi
        [ "${#_b4l_ps[@]}" -eq 3 ] && [ "${_b4l_ps[0]:-1}" -eq 0 ] && [ "${_b4l_ps[1]:-1}" -eq 0 ] && [ "${_b4l_ps[2]:-1}" -eq 0 ] && printf 'X'
      )" || _b4l_dec_probe=""
      [ "$_b4l_dec_probe" = "okX" ] && _BASH4LLM_VAULT_PBKDF2=1
    fi
  fi
fi
unset _b4l_ossl_boot _b4l_awk_bin _b4l_tr_bin _b4l_fold_bin _b4l_k_probe _b4l_k_hex _b4l_d_probe _b4l_d_raw _b4l_d_hex _b4l_b64_probe _b4l_dec_probe _b4l_ps _b4l_fps

# Safe configuration directory resolution with isolated fallback
_B4L_CFG_DIR="${BASH4LLM_CONFIG_DIR:-}"
if [ -z "$_B4L_CFG_DIR" ]; then
  _B4L_CFG_DIR="./bash4llm.d/config"
fi

# Cryptographic Vault File Layout (B4LV2 Encrypt-then-MAC)
_VAULT_FILE="${_B4L_CFG_DIR%/}/keys.enc"       # Encrypted Vault Key (using Master Password)
_VAULT_REC_FILE="${_B4L_CFG_DIR%/}/keys.rec"   # Encrypted Vault Key (using Recovery Key)
_VAULT_DAT_FILE="${_B4L_CFG_DIR%/}/keys.dat"   # Encrypted JSON API Keys Payload (using Vault Key)

# -----------------------------------------------------------------------------
# Fail-safe fallbacks for core shell helpers to ensure independent solidity
# -----------------------------------------------------------------------------
if ! type trim_space >/dev/null 2>&1; then
  trim_space() {
    local var="${1:-}"
    var="${var#"${var%%[![:space:]]*}"}"
    var="${var%"${var##*[![:space:]]}"}"
    printf '%s' "$var"
  }
fi

if ! type safe_mkdir >/dev/null 2>&1; then
  safe_mkdir() {
    local _dir="${1:-}" _perm="${2:-700}"
    [ -n "$_dir" ] || return 1
    if [ -L "${_dir%/}" ] || { [ -e "$_dir" ] && [ ! -d "$_dir" ]; }; then
      printf 'openssl-helper: ERROR: directory path is a symlink or non-directory: %s\n' "$_dir" >&2
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    if [ ! -d "$_dir" ]; then
      ( umask 077; mkdir -p -- "$_dir" ) 2>/dev/null || return "${BASH4LLM_ERR_TMP:-15}"
      chmod "$_perm" "$_dir" 2>/dev/null || return "${BASH4LLM_ERR_TMP:-15}"
    fi
  }
fi

if ! type _tmpf >/dev/null 2>&1; then
  _tmpf() {
    local _mode="${1:-}" _base="${2:-}" _prefix="${3:-b4l}" _tmp=""
    [ "$_mode" = "file" ] || return 1
    if [ -z "$_base" ]; then
      _base="${RUN_TMPDIR:-${BASH4LLM_TMPDIR:-./bash4llm.d/tmp}}"
    fi
    if [ -L "${_base%/}" ] || { [ -e "$_base" ] && [ ! -d "$_base" ]; }; then
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
    if [ ! -d "$_base" ]; then
      ( umask 077; mkdir -p -- "$_base" ) 2>/dev/null || return "${BASH4LLM_ERR_TMP:-15}"
      chmod 700 "$_base" 2>/dev/null || return "${BASH4LLM_ERR_TMP:-15}"
    fi
    _tmp="$( ( umask 077; mktemp "${_base%/}/${_prefix}.XXXXXX" ) 2>/dev/null || true )"
    if [ -z "$_tmp" ] || [ -L "$_tmp" ] || [ ! -f "$_tmp" ]; then
      [ -n "$_tmp" ] && [ ! -L "$_tmp" ] && rm -f -- "$_tmp" 2>/dev/null || true
      return "${BASH4LLM_ERR_TMP:-15}"
    fi
    chmod 600 "$_tmp" 2>/dev/null || { rm -f -- "$_tmp" 2>/dev/null || true; return "${BASH4LLM_ERR_TMP:-15}"; }
    printf '%s' "$_tmp"
  }
fi

if ! type read_secure_input >/dev/null 2>&1; then
  # Aligned with Core Option 4A: strictly blind ($4 ignored), $5=preserve_ws (0=trim, 1=preserve edges), zero eval
  read_secure_input() {
    local _target_var="${1:-}"
    local _prompt_msg="${2:-Enter sensitive value}"
    local _min_len="${3:-0}"
    local _allow_verify="${4:-0}"
    local _preserve_ws="${5:-0}"

    if [[ ! "$_target_var" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]]; then
      printf 'bash4llm: ERROR [read_secure_input]: Invalid target variable identifier: %s\n' "$_target_var" >&2
      return 1
    fi

    if [[ ! "$_min_len" =~ ^[0-9]+$ ]]; then
      printf 'bash4llm: ERROR [read_secure_input]: Invalid minimum length: %s\n' "$_min_len" >&2
      printf -v "$_target_var" '%s' ""
      return 1
    fi
    _min_len="$((10#$_min_len))"

    case "$_preserve_ws" in
      0|1) ;;
      *)
        printf 'bash4llm: ERROR [read_secure_input]: Invalid preserve_ws flag (expected 0 or 1): %s\n' "$_preserve_ws" >&2
        printf -v "$_target_var" '%s' ""
        return 1
        ;;
    esac
    : "$_allow_verify"

    local _is_tty=0
    if [ -t 0 ] && [ -r /dev/tty ] && [ -c /dev/tty ]; then
      _is_tty=1
    fi

    local _stty_bin=""
    if [ "$_is_tty" -eq 1 ]; then
      if ! _stty_bin="$(type -P stty 2>/dev/null)"; then
        printf 'bash4llm: ERROR [read_secure_input]: Required utility stty not found in PATH\n' >&2
        return "${BASH4LLM_ERR_TMP:-15}"
      fi
    fi

    local _stty_orig=""
    if [ "$_is_tty" -eq 1 ]; then
      _stty_orig="$("$_stty_bin" -g < /dev/tty 2>/dev/null || "$_stty_bin" -g 2>/dev/null || true)"
    fi

    local _parent_trap_int="" _parent_trap_term=""
    _parent_trap_int="$(trap -p INT || true)"
    _parent_trap_term="$(trap -p TERM || true)"

    _rsi_cleanup() {
      if [ "$_is_tty" -eq 1 ]; then
        if [ -n "$_stty_orig" ]; then
          "$_stty_bin" "$_stty_orig" < /dev/tty 2>/dev/null || "$_stty_bin" echo < /dev/tty 2>/dev/null || true
        else
          "$_stty_bin" echo < /dev/tty 2>/dev/null || true
        fi
        _B4L_ECHO_DISABLED=0
        _B4L_STTY_ORIG=""
      fi
      if type _restore_trap_no_eval >/dev/null 2>&1; then
        _restore_trap_no_eval INT "$_parent_trap_int"
        _restore_trap_no_eval TERM "$_parent_trap_term"
      else
        local _sig="" _saved="" _cmd="" _pfx="trap -- '" _sfx="' " _q="'" _esc="'\''"
        for _sig in INT TERM; do
          if [ "$_sig" = "INT" ]; then _saved="$_parent_trap_int"; else _saved="$_parent_trap_term"; fi
          if [ -n "$_saved" ] && [[ "$_saved" == "${_pfx}"*"${_sfx}"* ]]; then
            _cmd="${_saved#"$_pfx"}"
            _cmd="${_cmd%"$_sfx"*}"
            _cmd="${_cmd//"$_esc"/"$_q"}"
            trap -- "$_cmd" "$_sig"
          else
            trap - "$_sig"
          fi
        done
      fi
      unset -f _rsi_cleanup 2>/dev/null || true
    }

    trap '_rsi_cleanup; printf "\012" >&2; return 130' INT
    trap '_rsi_cleanup; printf "\012" >&2; return 143' TERM

    # Disable echo ON /dev/tty BEFORE displaying prompt
    if [ "$_is_tty" -eq 1 ]; then
      _B4L_STTY_ORIG="$_stty_orig"
      _B4L_ECHO_DISABLED=1
      if ! "$_stty_bin" -echo < /dev/tty 2>/dev/null; then
        _rsi_cleanup
        printf 'bash4llm: ERROR [read_secure_input]: Failed to disable TTY echo via stty\n' >&2
        return "${BASH4LLM_ERR_TMP:-15}"
      fi
      printf -- '%s %s[input hidden]%s: ' "$_prompt_msg" "${C_MAGENTA:-}" "${C_RST:-}" >&2
    fi

    local _raw_input="" _clean_input=""
    if [ "$_is_tty" -eq 1 ]; then
      IFS= read -r _raw_input < /dev/tty || _raw_input=""
    else
      IFS= read -r _raw_input || _raw_input=""
    fi

    _rsi_cleanup
    if [ "$_is_tty" -eq 1 ]; then
      printf '\n' >&2
    fi

    if [ "$_preserve_ws" = "1" ]; then
      _clean_input="${_raw_input%$'\r'}"
      case "$_clean_input" in
        *$'\r'*)
          printf '  %s[ERROR] Embedded carriage return is not allowed.%s\n' \
            "${C_RED:-}" "${C_RST:-}" >&2
          printf -v "$_target_var" '%s' ""
          return 1
          ;;
      esac
      if [[ ! "$_clean_input" =~ [^[:space:]] ]]; then
        printf '  %s[ERROR] Input must not be empty or whitespace-only.%s\n' \
          "${C_RED:-}" "${C_RST:-}" >&2
        printf -v "$_target_var" '%s' ""
        return 1
      fi
    else
      _clean_input="${_raw_input//$'\r'/}"
      _clean_input="${_clean_input#"${_clean_input%%[![:space:]]*}"}"
      _clean_input="${_clean_input%"${_clean_input##*[![:space:]]}"}"
    fi

    local _input_len="${#_clean_input}"
    if [ "$_input_len" -lt "$_min_len" ]; then
      printf '  %s[ERROR] Input is too short (%d chars). Minimum required: %d.%s\n' \
        "${C_RED:-}" "$_input_len" "$_min_len" "${C_RST:-}" >&2
      printf -v "$_target_var" '%s' ""
      return 1
    fi

    printf -v "$_target_var" '%s' "$_clean_input"
    return 0
  }
fi

# -----------------------------------------------------------------------------
# Securely read silent passphrase input (strictly blind, preserve_ws=1 by default)
# Usage: _vault_read_password <var_name> <prompt> [min_len] [allow_verify] [preserve_ws]
# -----------------------------------------------------------------------------
_vault_read_password() {
  local _var_name="${1:-}"
  local _prompt="${2:-Password}"
  local _min_len="${3:-0}"
  local _allow_verify="${4:-0}"
  local _preserve_ws="${5:-1}"

  read_secure_input "$_var_name" "$_prompt" "$_min_len" "$_allow_verify" "$_preserve_ws"
}

# RFC 2104 HMAC-SHA256 in pure Bash/OpenSSL (zero temp files, zero key in argv)
# Usage: _b4lv2_hmac <openssl_bin> <64_hex_key> <message>
_b4lv2_hmac() {
  local _ossl="${1:-}" _khex="${2:-}" _msg="${3-}"
  local _ipad="" _opad="" _in_oct="" _t="" _i=0 _b=0 _ib=0 _ob=0
  local _in_raw="" _in_hex="" _out_raw="" _out_hex=""
  local -a _ps=()
  _khex="${_khex,,}"
  [ -n "$_ossl" ] && [ -x "$_ossl" ] && [ ! -d "$_ossl" ] || return 1
  [[ "$_khex" =~ ^[0-9a-f]{64}$ ]] || return 1
  for ((_i = 0; _i < 32; _i++)); do
    _b=$((16#${_khex:$((_i * 2)):2}))
    _ib=$((_b ^ 0x36))
    _ob=$((_b ^ 0x5c))
    printf -v _t '\\0%03o' "$_ib"
    _ipad+="$_t"
    printf -v _t '\\0%03o' "$_ob"
    _opad+="$_t"
  done
  for ((_i = 32; _i < 64; _i++)); do
    _ipad+='\0066'
    _opad+='\0134'
  done
  _in_raw="$(
    if { printf '%b' "$_ipad" && printf '%s' "$_msg"; } | LC_ALL=C "$_ossl" dgst -sha256 -r 2>/dev/null; then
      _ps=("${PIPESTATUS[@]}")
    else
      _ps=("${PIPESTATUS[@]}")
    fi
    [ "${#_ps[@]}" -eq 2 ] && [ "${_ps[0]:-1}" -eq 0 ] && [ "${_ps[1]:-1}" -eq 0 ]
  )" || return 1
  _in_raw="${_in_raw%%$'\n'*}"
  _in_raw="${_in_raw%$'\r'}"
  _in_hex="${_in_raw%%[[:space:]]*}"
  _in_hex="${_in_hex,,}"
  [[ "$_in_hex" =~ ^[0-9a-f]{64}$ ]] || return 1
  for ((_i = 0; _i < 32; _i++)); do
    _b=$((16#${_in_hex:$((_i * 2)):2}))
    printf -v _t '\\0%03o' "$_b"
    _in_oct+="$_t"
  done
  _out_raw="$(
    if { printf '%b' "$_opad" && printf '%b' "$_in_oct"; } | LC_ALL=C "$_ossl" dgst -sha256 -r 2>/dev/null; then
      _ps=("${PIPESTATUS[@]}")
    else
      _ps=("${PIPESTATUS[@]}")
    fi
    [ "${#_ps[@]}" -eq 2 ] && [ "${_ps[0]:-1}" -eq 0 ] && [ "${_ps[1]:-1}" -eq 0 ]
  )" || return 1
  _out_raw="${_out_raw%%$'\n'*}"
  _out_raw="${_out_raw%$'\r'}"
  _out_hex="${_out_raw%%[[:space:]]*}"
  _out_hex="${_out_hex,,}"
  [[ "$_out_hex" =~ ^[0-9a-f]{64}$ ]] || return 1
  printf '%s' "$_out_hex"
  return 0
}

# Atomic B4LV2 Encrypt-then-MAC writer (single line, 8 pipe-delimited fields)
# Usage: _vault_encrypt_to_file <plain_text> <dest_file> <key_material> [role]
# Limitation: pure-Bash TOCTOU races remain without openat2/renameat2.
_vault_encrypt_to_file() {
  local plain_text="${1-}"
  local dest_file="${2:-}"
  local key_material="${3-}"
  local role="${4:-}"
  local dest_dir="" dest_base="" tmp_file="" ossl_bin="" awk_bin="" tr_bin="" record=""

  if [ "${_BASH4LLM_VAULT_PBKDF2:-0}" -ne 1 ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  [ -n "$dest_file" ] || return 1
  case "$dest_file" in
    *[[:cntrl:]]*) return "${BASH4LLM_ERR_SEC:-17}" ;;
    */)
      [ "$dest_file" != "/" ] && [ -L "${dest_file%/}" ] && return "${BASH4LLM_ERR_SEC:-17}"
      return 1
      ;;
  esac

  dest_base="$(basename -- "$dest_file")"
  if [ -z "$role" ]; then
    case "$dest_base" in
      keys.enc) role="enc" ;;
      keys.rec) role="rec" ;;
      keys.dat) role="dat" ;;
      *) return 1 ;;
    esac
  else
    case "$dest_base" in
      keys.enc) [ "$role" = "enc" ] || return 1 ;;
      keys.rec) [ "$role" = "rec" ] || return 1 ;;
      keys.dat) [ "$role" = "dat" ] || return 1 ;;
    esac
  fi

  case "$role" in
    enc|rec)
      [ -n "$key_material" ] || return 1
      case "$key_material" in
        *$'\n'*|*$'\r'*) return 1 ;;
      esac
      ;;
    dat)
      [[ "$key_material" =~ ^[0-9a-fA-F]{64}$ ]] || return 1
      key_material="${key_material,,}"
      ;;
    *) return 1 ;;
  esac

  dest_dir="$(dirname -- "$dest_file")"
  if type _verify_path_no_symlinks >/dev/null 2>&1; then
    if ! _verify_path_no_symlinks "$dest_file" 1; then
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
  fi
  if [ -L "${dest_dir%/}" ] || { [ -e "$dest_dir" ] && [ ! -d "$dest_dir" ]; }; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ -L "$dest_file" ] || { [ -e "$dest_file" ] && [ ! -f "$dest_file" ]; }; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ ! -d "$dest_dir" ]; then
    safe_mkdir "$dest_dir" 700 || return $?
  fi
  [ -w "$dest_dir" ] || return 1

  ossl_bin="$(_resolve_openssl_bin "any" 2>/dev/null || true)"
  awk_bin="$(type -P awk 2>/dev/null || true)"
  tr_bin="$(type -P tr 2>/dev/null || true)"
  if [ -z "$ossl_bin" ] || [ ! -x "$ossl_bin" ] || [ -d "$ossl_bin" ] || [ -z "$awk_bin" ] || [ -z "$tr_bin" ]; then
    return 1
  fi

  record="$(
    exec 8>&- 2>/dev/null || true
    _v_pt="$plain_text"
    _v_sec="$key_material"
    _v_role="$role"
    _v_ossl="$ossl_bin"
    _v_awk="$awk_bin"
    _v_tr="$tr_bin"
    if type _strip_secret_vars >/dev/null 2>&1; then
      _strip_secret_vars
    fi
    unset BASH4LLM_VAULT_PASS 2>/dev/null || true

    _cipher="aes-256-cbc"
    _kdf=""
    _iter=""
    _salt_mac=""
    _kmac=""
    _kenc=""
    _enc_md=""
    _enc_in=""

    if [ "$_v_role" = "dat" ]; then
      _kdf="hmac-sha256"
      _iter="1"
      _salt_mac="$(LC_ALL=C "$_v_ossl" rand -hex 16 2>/dev/null || true)"
      _salt_mac="${_salt_mac,,}"
      [[ "$_salt_mac" =~ ^[0-9a-f]{32}$ ]] || exit 1
      _kmac="$(_b4lv2_hmac "$_v_ossl" "$_v_sec" "B4LV2-DAT-MAC:${_salt_mac}")" || exit 1
      _kenc="$(_b4lv2_hmac "$_v_ossl" "$_v_sec" "B4LV2-DAT-ENC:${_salt_mac}")" || exit 1
      [[ "$_kmac" =~ ^[0-9a-f]{64}$ ]] && [[ "$_kenc" =~ ^[0-9a-f]{64}$ ]] || exit 1
      _enc_md="sha256"
      _enc_in="B4LV2-ENC:dat:${_kenc}"
    else
      _kdf="pbkdf2-sha512"
      _iter="220000"
      _salt_mac="$(LC_ALL=C "$_v_ossl" rand -hex 8 2>/dev/null || true)"
      _salt_mac="${_salt_mac,,}"
      [[ "$_salt_mac" =~ ^[0-9a-f]{16}$ ]] || exit 1
      _kv="$(LC_ALL=C "$_v_ossl" enc -aes-256-cbc -md sha512 -pbkdf2 -iter 220000 -S "$_salt_mac" -pass fd:3 -P </dev/null 3< <(printf '%s\n' "B4LV2-MAC:${_v_role}:${_v_sec}") 2>/dev/null || true)"
      _kmac="$(printf '%s\n' "$_kv" | LC_ALL=C "$_v_awk" '{ sub(/\r$/, "") } /^key=[0-9A-Fa-f]+$/ { print tolower(substr($0, 5)); exit }' 2>/dev/null || true)"
      [[ "$_kmac" =~ ^[0-9a-f]{64}$ ]] || exit 1
      _enc_md="sha512"
      _enc_in="B4LV2-ENC:${_v_role}:${_v_sec}"
    fi

    _b64_ct="$(
      if printf '%s' "$_v_pt" \
         | LC_ALL=C "$_v_ossl" enc -aes-256-cbc -md "$_enc_md" -pbkdf2 -iter "$_iter" -salt -pass fd:3 3< <(printf '%s\n' "$_enc_in") 2>/dev/null \
         | LC_ALL=C "$_v_ossl" enc -base64 2>/dev/null \
         | LC_ALL=C "$_v_tr" -d '\012\015'; then
        _ps=("${PIPESTATUS[@]}")
      else
        _ps=("${PIPESTATUS[@]}")
      fi
      [ "${#_ps[@]}" -eq 4 ] && [ "${_ps[0]:-1}" -eq 0 ] && [ "${_ps[1]:-1}" -eq 0 ] && [ "${_ps[2]:-1}" -eq 0 ] && [ "${_ps[3]:-1}" -eq 0 ]
    )" || exit 1

    [[ -n "$_b64_ct" && "$_b64_ct" =~ ^([A-Za-z0-9+/]{4})*([A-Za-z0-9+/]{4}|[A-Za-z0-9+/]{3}=|[A-Za-z0-9+/]{2}==)$ ]] || exit 1

    _hdr="B4LV2|${_v_role}|${_cipher}|${_kdf}|${_iter}|${_salt_mac}|${_b64_ct}"
    _mac_hex="$(_b4lv2_hmac "$_v_ossl" "$_kmac" "$_hdr")" || exit 1
    [[ "$_mac_hex" =~ ^[0-9a-f]{64}$ ]] || exit 1

    printf '%s|%s' "$_hdr" "$_mac_hex"
  )" || return 1

  [ -n "$record" ] || return 1

  # Atomic same-filesystem replacement (chmod 600 strictly pre-mv; zero cp -f fallback)
  tmp_file="$( ( umask 077; mktemp "${dest_dir%/}/.b4l-vault.XXXXXX" ) 2>/dev/null || true )"
  if [ -z "$tmp_file" ] || [ -L "$tmp_file" ] || [ ! -f "$tmp_file" ]; then
    [ -n "$tmp_file" ] && [ ! -L "$tmp_file" ] && rm -f -- "$tmp_file" 2>/dev/null || true
    return 1
  fi

  if ! printf '%s\n' "$record" > "$tmp_file" 2>/dev/null; then
    rm -f -- "$tmp_file" 2>/dev/null || true
    return 1
  fi
  if [ -L "$tmp_file" ] || [ ! -f "$tmp_file" ] || ! chmod 600 "$tmp_file" 2>/dev/null; then
    rm -f -- "$tmp_file" 2>/dev/null || true
    return 1
  fi
  if [ -L "$dest_file" ] || { [ -e "$dest_file" ] && [ ! -f "$dest_file" ]; }; then
    rm -f -- "$tmp_file" 2>/dev/null || true
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if ! mv -f -- "$tmp_file" "$dest_file" 2>/dev/null; then
    rm -f -- "$tmp_file" 2>/dev/null || true
    return 1
  fi
  return 0
}

# B4LV2 Encrypt-then-MAC reader: strictly verifies header and HMAC-SHA256 BEFORE any enc -d
# Usage: _vault_decrypt_file <src_file> <key_material> [expected_role]
_vault_decrypt_file() {
  local src_file="${1:-}"
  local key_material="${2-}"
  local expected_role="${3:-}"
  local src_base="" max_bytes=0 f_sz="" raw_file="" line="" pipes="" rem=""
  local f_magic="" f_role="" f_cipher="" f_kdf="" f_iter="" f_salt="" f_b64="" f_mac=""
  local ossl_bin="" awk_bin="" fold_bin="" decrypted="" vns_rc=0

  if [ "${_BASH4LLM_VAULT_PBKDF2:-0}" -ne 1 ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  [ -n "$src_file" ] || return 1
  case "$src_file" in
    *[[:cntrl:]]*) return "${BASH4LLM_ERR_SEC:-17}" ;;
  esac

  if type _verify_path_no_symlinks >/dev/null 2>&1; then
    _verify_path_no_symlinks "$src_file" 0 || vns_rc=$?
    if [ "$vns_rc" -eq 1 ]; then
      return "${BASH4LLM_ERR_SEC:-17}"
    elif [ "$vns_rc" -eq 2 ]; then
      return 1
    elif [ "$vns_rc" -ne 0 ]; then
      return "${BASH4LLM_ERR_SEC:-17}"
    fi
  fi
  if [ -L "$src_file" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  [ -e "$src_file" ] || return 1
  if [ ! -f "$src_file" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  [ -r "$src_file" ] || return 1
  if type validate_path_security >/dev/null 2>&1; then
    validate_path_security "$src_file" || return "${BASH4LLM_ERR_SEC:-17}"
  fi

  src_base="$(basename -- "$src_file")"
  if [ -z "$expected_role" ]; then
    case "$src_base" in
      keys.enc) expected_role="enc" ;;
      keys.rec) expected_role="rec" ;;
      keys.dat) expected_role="dat" ;;
      *) return 1 ;;
    esac
  else
    case "$src_base" in
      keys.enc) [ "$expected_role" = "enc" ] || return 1 ;;
      keys.rec) [ "$expected_role" = "rec" ] || return 1 ;;
      keys.dat) [ "$expected_role" = "dat" ] || return 1 ;;
    esac
  fi

  case "$expected_role" in
    enc|rec)
      [ -n "$key_material" ] || return 1
      case "$key_material" in
        *$'\n'*|*$'\r'*) return 1 ;;
      esac
      max_bytes=4096
      ;;
    dat)
      [[ "$key_material" =~ ^[0-9a-fA-F]{64}$ ]] || return 1
      key_material="${key_material,,}"
      max_bytes=1048576
      ;;
    *) return 1 ;;
  esac

  if type file_size >/dev/null 2>&1; then
    f_sz="$(file_size "$src_file" 2>/dev/null)" || return 1
  else
    f_sz="$(LC_ALL=C wc -c < "$src_file" 2>/dev/null || true)"
    f_sz="${f_sz//[[:space:]]/}"
  fi
  if [[ ! "$f_sz" =~ ^[0-9]+$ ]] || [ "$f_sz" -eq 0 ] || [ "$f_sz" -gt "$max_bytes" ]; then
    return 1
  fi

  raw_file="$(LC_ALL=C cat -- "$src_file" 2>/dev/null && printf 'X')" || return 1
  case "$raw_file" in
    *X) raw_file="${raw_file%X}" ;;
    *) return 1 ;;
  esac
  case "$raw_file" in
    B4LV2\|*) ;;
    *)
      printf 'openssl-helper: ERROR: Unsupported or legacy Vault format (expected B4LV2).\n' >&2
      return 1
      ;;
  esac
  line="${raw_file%$'\n'}"
  [ "$raw_file" != "$line" ] || return 1
  case "$line" in
    ""|*$'\n'*|*$'\r'*|*[[:space:]]*|*[[:cntrl:]]*) return 1 ;;
  esac

  pipes="${line//[^|]/}"
  [ "${#pipes}" -eq 7 ] || return 1

  rem="$line"
  f_magic="${rem%%|*}";  rem="${rem#*|}"
  f_role="${rem%%|*}";   rem="${rem#*|}"
  f_cipher="${rem%%|*}"; rem="${rem#*|}"
  f_kdf="${rem%%|*}";    rem="${rem#*|}"
  f_iter="${rem%%|*}";   rem="${rem#*|}"
  f_salt="${rem%%|*}";   rem="${rem#*|}"
  f_b64="${rem%%|*}";    rem="${rem#*|}"
  f_mac="$rem"

  if [ "$f_magic" != "B4LV2" ]; then
    printf 'openssl-helper: ERROR: Unsupported or legacy Vault format (expected B4LV2).\n' >&2
    return 1
  fi
  [ "$f_role" = "$expected_role" ] || return 1
  [ "$f_cipher" = "aes-256-cbc" ] || return 1
  if [ "$f_role" = "dat" ]; then
    [ "$f_kdf" = "hmac-sha256" ] || return 1
    [ "$f_iter" = "1" ] || return 1
    [[ "$f_salt" =~ ^[0-9a-f]{32}$ ]] || return 1
  else
    [ "$f_kdf" = "pbkdf2-sha512" ] || return 1
    [ "$f_iter" = "220000" ] || return 1
    [[ "$f_salt" =~ ^[0-9a-f]{16}$ ]] || return 1
  fi
  [[ -n "$f_b64" && "$f_b64" =~ ^([A-Za-z0-9+/]{4})*([A-Za-z0-9+/]{4}|[A-Za-z0-9+/]{3}=|[A-Za-z0-9+/]{2}==)$ ]] || return 1
  [[ "$f_mac" =~ ^[0-9a-f]{64}$ ]] || return 1

  ossl_bin="$(_resolve_openssl_bin "any" 2>/dev/null || true)"
  awk_bin="$(type -P awk 2>/dev/null || true)"
  fold_bin="$(type -P fold 2>/dev/null || true)"
  if [ -z "$ossl_bin" ] || [ ! -x "$ossl_bin" ] || [ -d "$ossl_bin" ] || [ -z "$awk_bin" ] || [ -z "$fold_bin" ]; then
    return 1
  fi

  decrypted="$(
    exec 8>&- 2>/dev/null || true
    _v_sec="$key_material"
    _v_role="$f_role"
    _v_cipher="$f_cipher"
    _v_kdf="$f_kdf"
    _v_iter="$f_iter"
    _v_salt="$f_salt"
    _v_b64="$f_b64"
    _v_mac="$f_mac"
    _v_ossl="$ossl_bin"
    _v_awk="$awk_bin"
    _v_fold="$fold_bin"
    if type _strip_secret_vars >/dev/null 2>&1; then
      _strip_secret_vars
    fi
    unset BASH4LLM_VAULT_PASS 2>/dev/null || true

    _kmac=""
    _kenc=""
    _enc_md=""
    _enc_in=""
    if [ "$_v_role" = "dat" ]; then
      _kmac="$(_b4lv2_hmac "$_v_ossl" "$_v_sec" "B4LV2-DAT-MAC:${_v_salt}")" || exit 1
      _kenc="$(_b4lv2_hmac "$_v_ossl" "$_v_sec" "B4LV2-DAT-ENC:${_v_salt}")" || exit 1
      [[ "$_kmac" =~ ^[0-9a-f]{64}$ ]] && [[ "$_kenc" =~ ^[0-9a-f]{64}$ ]] || exit 1
      _enc_md="sha256"
      _enc_in="B4LV2-ENC:dat:${_kenc}"
    else
      _kv="$(LC_ALL=C "$_v_ossl" enc -aes-256-cbc -md sha512 -pbkdf2 -iter 220000 -S "$_v_salt" -pass fd:3 -P </dev/null 3< <(printf '%s\n' "B4LV2-MAC:${_v_role}:${_v_sec}") 2>/dev/null || true)"
      _kmac="$(printf '%s\n' "$_kv" | LC_ALL=C "$_v_awk" '{ sub(/\r$/, "") } /^key=[0-9A-Fa-f]+$/ { print tolower(substr($0, 5)); exit }' 2>/dev/null || true)"
      [[ "$_kmac" =~ ^[0-9a-f]{64}$ ]] || exit 1
      _enc_md="sha512"
      _enc_in="B4LV2-ENC:${_v_role}:${_v_sec}"
    fi

    _hdr="B4LV2|${_v_role}|${_v_cipher}|${_v_kdf}|${_v_iter}|${_v_salt}|${_v_b64}"
    _calc_mac="$(_b4lv2_hmac "$_v_ossl" "$_kmac" "$_hdr")" || exit 1
    [[ "$_calc_mac" =~ ^[0-9a-f]{64}$ ]] || exit 1

    # Constant-length comparison over all 64 hex chars before any enc -d attempt
    _diff=0
    for ((_i = 0; _i < 64; _i++)); do
      [ "${_calc_mac:$_i:1}" = "${_v_mac:$_i:1}" ] || _diff=1
    done
    [ "$_diff" -eq 0 ] || exit 1

    _plain_raw="$(
      if ( if printf '%s' "$_v_b64" | LC_ALL=C "$_v_fold" -w 64; then _fps=("${PIPESTATUS[@]}"); [ "${#_fps[@]}" -eq 2 ] && [ "${_fps[0]:-1}" -eq 0 ] && [ "${_fps[1]:-1}" -eq 0 ] && printf '\012'; else exit 1; fi ) \
         | LC_ALL=C "$_v_ossl" enc -base64 -d 2>/dev/null \
         | LC_ALL=C "$_v_ossl" enc -aes-256-cbc -d -md "$_enc_md" -pbkdf2 -iter "$_v_iter" -salt -pass fd:3 3< <(printf '%s\n' "$_enc_in") 2>/dev/null; then
        _ps=("${PIPESTATUS[@]}")
      else
        _ps=("${PIPESTATUS[@]}")
      fi
      [ "${#_ps[@]}" -eq 3 ] && [ "${_ps[0]:-1}" -eq 0 ] && [ "${_ps[1]:-1}" -eq 0 ] && [ "${_ps[2]:-1}" -eq 0 ] && printf 'X'
    )" || exit 1
    case "$_plain_raw" in
      *X) _plain_raw="${_plain_raw%X}" ;;
      *) exit 1 ;;
    esac
    printf '%sX' "$_plain_raw"
  )" || return 1

  case "$decrypted" in
    *X) decrypted="${decrypted%X}" ;;
    *) return 1 ;;
  esac
  printf '%s' "$decrypted"
  return 0
}

# Return 0 if vault is allocated OR if a symlink occupies keys.enc/keys.dat (prevents silent bypass)
vault_exists() {
  { [ -f "$_VAULT_FILE" ] && [ -f "$_VAULT_DAT_FILE" ]; } || [ -L "$_VAULT_FILE" ] || [ -L "$_VAULT_DAT_FILE" ]
}

# Create new credentials vault, master key wrapping and offline Recovery Key
vault_init() {
  local pass1="" pass2="" recovery_key="" vault_key="" initial_json='{}' ossl_bin="" rc=0 tries=0

  if [ "${_BASH4LLM_VAULT_PBKDF2:-0}" -ne 1 ]; then
    printf '  %sError: OpenSSL B4LV2/PBKDF2 support is missing. Vault init blocked.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ -L "${_B4L_CFG_DIR%/}" ] || [ -L "$_VAULT_FILE" ] || [ -L "$_VAULT_REC_FILE" ] || [ -L "$_VAULT_DAT_FILE" ]; then
    printf '  %sSecurity Error: Symbolic link detected on vault path.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if vault_exists; then
    printf '  %sError: Vault is already initialized.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return 1
  fi
  if [ -e "$_VAULT_FILE" ] || [ -e "$_VAULT_REC_FILE" ] || [ -e "$_VAULT_DAT_FILE" ]; then
    printf '  %sError: Partial or orphan vault file detected (e.g. keys.rec). Inspect, recover, or destroy before init.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return 1
  fi

  ossl_bin="$(_resolve_openssl_bin "any" 2>/dev/null || true)"
  if [ -z "$ossl_bin" ] || [ ! -x "$ossl_bin" ] || [ -d "$ossl_bin" ]; then
    printf '  %sFatal: OpenSSL binary unavailable.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi

  printf '\n  %s=== INITIALIZING SECURE KEY VAULT (B4LV2) ===%s\n\n' "${C_BANNER:-}" "${C_RST:-}" >&2

  while :; do
    tries=$((tries + 1))
    if [ "$tries" -gt 5 ]; then
      pass1="" pass2=""
      printf '  %sError: Too many invalid attempts. Aborting.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
      return 1
    fi
    rc=0
    _vault_read_password "pass1" "  Create a Master Password (min 11 chars)" 11 0 1 || rc=$?
    if [ "$rc" -eq "${BASH4LLM_ERR_TMP:-15}" ]; then
      pass1="" pass2=""
      return "${BASH4LLM_ERR_TMP:-15}"
    elif [ "$rc" -ne 0 ]; then
      pass1="" pass2=""
      [ -t 0 ] && continue
      return 1
    fi
    rc=0
    _vault_read_password "pass2" "  Confirm Master Password" 11 0 1 || rc=$?
    if [ "$rc" -eq "${BASH4LLM_ERR_TMP:-15}" ]; then
      pass1="" pass2=""
      return "${BASH4LLM_ERR_TMP:-15}"
    elif [ "$rc" -ne 0 ]; then
      pass1="" pass2=""
      [ -t 0 ] && continue
      return 1
    fi
    if [ "$pass1" != "$pass2" ]; then
      pass1="" pass2=""
      printf '  %sError: Passwords do not match. Try again.%s\n\n' "${C_BRED:-}" "${C_RST:-}" >&2
      [ -t 0 ] || return 1
    else
      break
    fi
  done

  # Fail-closed CSPRNG generation (zero date/$RANDOM fallback)
  recovery_key="$(LC_ALL=C "$ossl_bin" rand -hex 16 2>/dev/null || true)"
  recovery_key="${recovery_key,,}"
  if [[ ! "$recovery_key" =~ ^[0-9a-f]{32}$ ]]; then
    pass1="" pass2="" recovery_key=""
    printf '  %sFatal: CSPRNG failure generating Recovery Key.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi
  vault_key="$(LC_ALL=C "$ossl_bin" rand -hex 32 2>/dev/null || true)"
  vault_key="${vault_key,,}"
  if [[ ! "$vault_key" =~ ^[0-9a-f]{64}$ ]]; then
    pass1="" pass2="" recovery_key="" vault_key=""
    printf '  %sFatal: CSPRNG failure generating Vault Key.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi

  if ! safe_mkdir "$_B4L_CFG_DIR" 700; then
    pass1="" pass2="" recovery_key="" vault_key=""
    return 1
  fi

  if ! _vault_encrypt_to_file "$vault_key" "$_VAULT_FILE" "$pass1" "enc"; then
    pass1="" pass2="" recovery_key="" vault_key=""
    printf '  %sFatal: Failed to write master key file.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi
  if ! _vault_encrypt_to_file "$vault_key" "$_VAULT_REC_FILE" "$recovery_key" "rec"; then
    [ ! -L "$_VAULT_FILE" ] && rm -f -- "$_VAULT_FILE" 2>/dev/null || true
    pass1="" pass2="" recovery_key="" vault_key=""
    printf '  %sFatal: Failed to write recovery key file (rolled back keys.enc).%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi
  if ! _vault_encrypt_to_file "$initial_json" "$_VAULT_DAT_FILE" "$vault_key" "dat"; then
    [ ! -L "$_VAULT_FILE" ] && rm -f -- "$_VAULT_FILE" 2>/dev/null || true
    [ ! -L "$_VAULT_REC_FILE" ] && rm -f -- "$_VAULT_REC_FILE" 2>/dev/null || true
    pass1="" pass2="" recovery_key="" vault_key=""
    printf '  %sFatal: Failed to write data file (rolled back keys.enc and keys.rec).%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi

  pass1="" pass2="" vault_key=""
  printf '\n  %s[SUCCESS] Key Vault (B4LV2) initialized successfully.%s\n\n' "${C_BGREEN:-}" "${C_RST:-}" >&2
  printf '%s========================================%s\n' "${C_BYELLOW:-}" "${C_RST:-}" >&2
  printf '  %sCRITICAL WARNING: Record your emergency Recovery Key offline!%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
  printf '  You will need this key if you forget your Master Password.\n\n' >&2
  printf '  RECOVERY KEY:  %s%s%s\n\n' "${C_BGREEN:-}" "$recovery_key" "${C_RST:-}" >&2
  printf '%s========================================%s\n' "${C_BYELLOW:-}" "${C_RST:-}" >&2
  recovery_key=""
  printf '  Press ENTER to continue...' >&2
  IFS= read -r _ || true
  return 0
}

# Decrypt the vault using the Master Password (returns raw JSON object on stdout)
vault_load_keys() {
  local master_pass="" vault_key="" decrypted="" jq_bin="" rc=0

  if [ -L "${_B4L_CFG_DIR%/}" ] || [ -L "$_VAULT_FILE" ] || [ -L "$_VAULT_DAT_FILE" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if ! vault_exists; then
    return 1
  fi
  if [ "${_BASH4LLM_VAULT_PBKDF2:-0}" -ne 1 ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  jq_bin="$(type -P jq 2>/dev/null || true)"
  [ -n "$jq_bin" ] || return 1

  if [ -n "${_B4L_RT_CTX:-}" ]; then
    rc=0
    vault_key="$(_vault_decrypt_file "$_VAULT_FILE" "$_B4L_RT_CTX" "enc")" || rc=$?
    [ "$rc" -eq "${BASH4LLM_ERR_SEC:-17}" ] && return "${BASH4LLM_ERR_SEC:-17}"
    if [ "$rc" -ne 0 ] || [[ ! "$vault_key" =~ ^[0-9a-f]{64}$ ]]; then
      vault_key=""
    fi
  fi

  if [ -z "$vault_key" ]; then
    printf "  %sTip: Run %b%s. ./bash4llm%s%b once to unlock your session and bypass password prompts.%b\n\n" \
      "${C_BMAGENTA:-}" "${C_BGREEN:-}" "${C_UNDERLINE:-}" "${C_NOUNDERLINE:-}" "${C_RST:-}" "${C_RST:-}" >&2
    rc=0
    _vault_read_password "master_pass" "  Enter Master Password to unlock Vault" 0 0 1 || rc=$?
    if [ "$rc" -eq "${BASH4LLM_ERR_TMP:-15}" ]; then
      master_pass=""
      return "${BASH4LLM_ERR_TMP:-15}"
    elif [ "$rc" -ne 0 ] || [ -z "$master_pass" ]; then
      master_pass=""
      return 2
    fi
    rc=0
    vault_key="$(_vault_decrypt_file "$_VAULT_FILE" "$master_pass" "enc")" || rc=$?
    master_pass=""
    [ "$rc" -eq "${BASH4LLM_ERR_SEC:-17}" ] && return "${BASH4LLM_ERR_SEC:-17}"
    if [ "$rc" -ne 0 ] || [[ ! "$vault_key" =~ ^[0-9a-f]{64}$ ]]; then
      vault_key=""
      return 2
    fi
  fi

  rc=0
  decrypted="$(_vault_decrypt_file "$_VAULT_DAT_FILE" "$vault_key" "dat")" || rc=$?
  vault_key=""
  [ "$rc" -eq "${BASH4LLM_ERR_SEC:-17}" ] && return "${BASH4LLM_ERR_SEC:-17}"
  if [ "$rc" -ne 0 ] || [ -z "$decrypted" ] || ! printf '%s' "$decrypted" | "$jq_bin" -e 'type == "object"' >/dev/null 2>&1; then
    return 2
  fi

  printf '%s' "$decrypted"
}

# Re-encrypt internal Master Vault Key with a new Master Password & Recovery Key (atomic rollback)
vault_change_password() {
  local master_pass="" vault_key="" pass1="" pass2="" recovery_key="" ossl_bin=""
  local bak_enc="" bak_rec="" had_rec=0 rc=0 tries=0

  if [ "${_BASH4LLM_VAULT_PBKDF2:-0}" -ne 1 ]; then
    printf '  %sError: OpenSSL B4LV2/PBKDF2 support is missing.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ -L "${_B4L_CFG_DIR%/}" ] || [ -L "$_VAULT_FILE" ] || [ -L "$_VAULT_REC_FILE" ] || [ -L "$_VAULT_DAT_FILE" ]; then
    printf '  %sSecurity Error: Symbolic link detected on vault path.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if ! vault_exists; then
    printf '  %sError: Vault is not initialized. Please initialize it first.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return 1
  fi
  if [ -e "$_VAULT_REC_FILE" ] && [ ! -f "$_VAULT_REC_FILE" ]; then
    printf '  %sSecurity Error: Non-regular file at keys.rec.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return "${BASH4LLM_ERR_SEC:-17}"
  fi

  ossl_bin="$(_resolve_openssl_bin "any" 2>/dev/null || true)"
  if [ -z "$ossl_bin" ] || [ ! -x "$ossl_bin" ] || [ -d "$ossl_bin" ]; then
    printf '  %sError: OpenSSL binary unavailable.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return 1
  fi

  printf '\n  %s--- CHANGE MASTER PASSWORD ---%s\n\n' "${C_BANNER:-}" "${C_RST:-}" >&2

  rc=0
  _vault_read_password "master_pass" "  Enter CURRENT Master Password" 0 0 1 || rc=$?
  if [ "$rc" -eq "${BASH4LLM_ERR_TMP:-15}" ]; then
    master_pass=""
    return "${BASH4LLM_ERR_TMP:-15}"
  elif [ "$rc" -ne 0 ] || [ -z "$master_pass" ]; then
    master_pass=""
    printf '  %sError: Authentication failed. Password modification aborted.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return 1
  fi

  rc=0
  vault_key="$(_vault_decrypt_file "$_VAULT_FILE" "$master_pass" "enc")" || rc=$?
  master_pass=""
  if [ "$rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    vault_key=""
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ "$rc" -ne 0 ] || [[ ! "$vault_key" =~ ^[0-9a-f]{64}$ ]]; then
    vault_key=""
    printf '  %sError: Authentication failed. Password modification aborted.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return 1
  fi

  while :; do
    tries=$((tries + 1))
    if [ "$tries" -gt 5 ]; then
      pass1="" pass2="" vault_key=""
      printf '  %sError: Too many invalid attempts. Aborting.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
      return 1
    fi
    rc=0
    _vault_read_password "pass1" "  Enter NEW Master Password (min 11 chars)" 11 0 1 || rc=$?
    if [ "$rc" -eq "${BASH4LLM_ERR_TMP:-15}" ]; then
      pass1="" pass2="" vault_key=""
      return "${BASH4LLM_ERR_TMP:-15}"
    elif [ "$rc" -ne 0 ]; then
      pass1="" pass2="" vault_key=""
      [ -t 0 ] && continue
      return 1
    fi
    rc=0
    _vault_read_password "pass2" "  Confirm NEW Master Password" 11 0 1 || rc=$?
    if [ "$rc" -eq "${BASH4LLM_ERR_TMP:-15}" ]; then
      pass1="" pass2="" vault_key=""
      return "${BASH4LLM_ERR_TMP:-15}"
    elif [ "$rc" -ne 0 ]; then
      pass1="" pass2="" vault_key=""
      [ -t 0 ] && continue
      return 1
    fi
    if [ "$pass1" != "$pass2" ]; then
      pass1="" pass2=""
      printf '  %sError: Passwords do not match. Try again.%s\n\n' "${C_BRED:-}" "${C_RST:-}" >&2
      [ -t 0 ] || { vault_key=""; return 1; }
    else
      break
    fi
  done

  recovery_key="$(LC_ALL=C "$ossl_bin" rand -hex 16 2>/dev/null || true)"
  recovery_key="${recovery_key,,}"
  if [[ ! "$recovery_key" =~ ^[0-9a-f]{32}$ ]]; then
    pass1="" pass2="" vault_key="" recovery_key=""
    printf '  %sError: CSPRNG failure generating new Recovery Key.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi

  # Same-filesystem backups for atomic rollback if second file update fails
  bak_enc="$( ( umask 077; mktemp "${_B4L_CFG_DIR%/}/.b4l-bak.XXXXXX" ) 2>/dev/null || true )"
  if [ -z "$bak_enc" ] || [ -L "$bak_enc" ] || [ ! -f "$bak_enc" ] \
     || ! cat -- "$_VAULT_FILE" > "$bak_enc" 2>/dev/null || ! chmod 600 "$bak_enc" 2>/dev/null; then
    [ -n "$bak_enc" ] && [ ! -L "$bak_enc" ] && rm -f -- "$bak_enc" 2>/dev/null || true
    pass1="" pass2="" vault_key="" recovery_key=""
    printf '  %sError: Failed to snapshot existing keys.enc.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi
  if [ -f "$_VAULT_REC_FILE" ]; then
    had_rec=1
    bak_rec="$( ( umask 077; mktemp "${_B4L_CFG_DIR%/}/.b4l-bak.XXXXXX" ) 2>/dev/null || true )"
    if [ -z "$bak_rec" ] || [ -L "$bak_rec" ] || [ ! -f "$bak_rec" ] \
       || ! cat -- "$_VAULT_REC_FILE" > "$bak_rec" 2>/dev/null || ! chmod 600 "$bak_rec" 2>/dev/null; then
      [ -n "$bak_rec" ] && [ ! -L "$bak_rec" ] && rm -f -- "$bak_rec" 2>/dev/null || true
      rm -f -- "$bak_enc" 2>/dev/null || true
      pass1="" pass2="" vault_key="" recovery_key=""
      printf '  %sError: Failed to snapshot existing keys.rec.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
      return 1
    fi
  fi

  if ! _vault_encrypt_to_file "$vault_key" "$_VAULT_FILE" "$pass1" "enc"; then
    rm -f -- "$bak_enc" 2>/dev/null || true
    [ -n "$bak_rec" ] && rm -f -- "$bak_rec" 2>/dev/null || true
    pass1="" pass2="" vault_key="" recovery_key=""
    printf '  %sError: Failed to update master key file.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi

  if ! _vault_encrypt_to_file "$vault_key" "$_VAULT_REC_FILE" "$recovery_key" "rec"; then
    if [ ! -L "$_VAULT_FILE" ]; then
      mv -f -- "$bak_enc" "$_VAULT_FILE" 2>/dev/null || printf '  %sCRITICAL: Rollback failed for keys.enc; backup at %s%s\n' "${C_BRED:-}" "$bak_enc" "${C_RST:-}" >&2
    else
      rm -f -- "$bak_enc" 2>/dev/null || true
    fi
    if [ "$had_rec" -eq 1 ] && [ -n "$bak_rec" ]; then
      if [ ! -L "$_VAULT_REC_FILE" ]; then
        mv -f -- "$bak_rec" "$_VAULT_REC_FILE" 2>/dev/null || printf '  %sCRITICAL: Rollback failed for keys.rec; backup at %s%s\n' "${C_BRED:-}" "$bak_rec" "${C_RST:-}" >&2
      else
        rm -f -- "$bak_rec" 2>/dev/null || true
      fi
    else
      [ ! -L "$_VAULT_REC_FILE" ] && rm -f -- "$_VAULT_REC_FILE" 2>/dev/null || true
    fi
    pass1="" pass2="" vault_key="" recovery_key=""
    printf '  %sError: Failed to update recovery key file (previous keys.enc restored).%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi

  rm -f -- "$bak_enc" 2>/dev/null || true
  [ -n "$bak_rec" ] && rm -f -- "$bak_rec" 2>/dev/null || true
  pass1="" pass2="" vault_key=""
  export -n _B4L_RT_CTX BASH4LLM_DECRYPTED_VAULT_JSON 2>/dev/null || true
  unset _B4L_RT_CTX BASH4LLM_DECRYPTED_VAULT_JSON 2>/dev/null || true

  printf '\n  %sNotice: A new Recovery Key has been generated for your safety.%s\n' "${C_BYELLOW:-}" "${C_RST:-}" >&2
  printf '  NEW RECOVERY KEY:  %s%s%s\n\n' "${C_BGREEN:-}" "$recovery_key" "${C_RST:-}" >&2
  recovery_key=""
  printf '  Press ENTER to continue...' >&2
  IFS= read -r _ || true
  return 0
}

# Perform best-effort wipe of vault files and clear in-memory session context
# Limitation: on COW (Btrfs/ZFS/APFS), journaling FS, and flash/SSD/F2FS (Android),
# shred/dd cannot guarantee erasure of previous physical blocks.
vault_destroy() {
  local confirm="" file_to_wipe="" shred_bin="" dd_bin="" sz=0 blocks=0 wipe_err=0
  local -a wipe_list=("$_VAULT_FILE" "$_VAULT_REC_FILE" "$_VAULT_DAT_FILE")

  printf '\n  %sWARNING: This will permanently delete ALL saved API keys and credentials.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
  printf '  Type "DESTROY" to confirm absolute database purge:\n  > ' >&2

  if ! IFS= read -r confirm; then
    printf '  %sAborted.%s\n' "${C_BYELLOW:-}" "${C_RST:-}" >&2
    return 1
  fi
  if [ "$confirm" != "DESTROY" ]; then
    printf '  %sAborted.%s\n' "${C_BYELLOW:-}" "${C_RST:-}" >&2
    return 1
  fi

  shred_bin="$(type -P shred 2>/dev/null || true)"
  dd_bin="$(type -P dd 2>/dev/null || true)"

  for file_to_wipe in "${wipe_list[@]}"; do
    # Never follow symlinks during shred/dd wipe
    if [ -L "$file_to_wipe" ]; then
      rm -f -- "$file_to_wipe" 2>/dev/null || wipe_err=1
      continue
    fi
    if [ -f "$file_to_wipe" ]; then
      if [ -n "$shred_bin" ] && "$shred_bin" -u -n 3 -- "$file_to_wipe" 2>/dev/null; then
        :
      else
        if [ -n "$dd_bin" ]; then
          sz="$(LC_ALL=C wc -c < "$file_to_wipe" 2>/dev/null || echo 0)"
          sz="${sz//[[:space:]]/}"
          if [[ "$sz" =~ ^[1-9][0-9]*$ ]]; then
            blocks=$(( (sz + 1023) / 1024 ))
            "$dd_bin" if=/dev/zero of="$file_to_wipe" bs=1024 count="$blocks" conv=notrunc 2>/dev/null || true
          fi
        fi
        : > "$file_to_wipe" 2>/dev/null || true
        rm -f -- "$file_to_wipe" 2>/dev/null || true
      fi
    fi
    if [ -e "$file_to_wipe" ] || [ -L "$file_to_wipe" ]; then
      wipe_err=1
    fi
  done

  export -n _B4L_RT_CTX BASH4LLM_DECRYPTED_VAULT_JSON BASH4LLM_VAULT_PASS 2>/dev/null || true
  unset _B4L_RT_CTX BASH4LLM_DECRYPTED_VAULT_JSON BASH4LLM_VAULT_PASS 2>/dev/null || true

  if [ "$wipe_err" -ne 0 ]; then
    printf '\n  %sError: One or more vault entries could not be removed.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi
  printf '\n  %sVault destroyed and in-memory session context cleared.%s\n' "${C_BGREEN:-}" "${C_RST:-}" >&2
  printf '  %sNote: Physical block erasure cannot be guaranteed on COW, journaling, or flash/F2FS storage.%s\n' "${C_BYELLOW:-}" "${C_RST:-}" >&2
  return 0
}

# Decrypt Vault Key using Recovery Key and set a new Master Password
vault_recover() {
  local rec_key="" vault_key="" pass1="" pass2="" rc=0 tries=0

  if [ "${_BASH4LLM_VAULT_PBKDF2:-0}" -ne 1 ]; then
    printf '  %sError: OpenSSL B4LV2/PBKDF2 support is missing.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ -L "${_B4L_CFG_DIR%/}" ] || [ -L "$_VAULT_REC_FILE" ] || [ -L "$_VAULT_FILE" ] || [ -L "$_VAULT_DAT_FILE" ]; then
    printf '  %sSecurity Error: Symbolic link detected on vault path.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ ! -f "$_VAULT_REC_FILE" ]; then
    printf '  %sError: Recovery database keys.rec is missing. System unrecoverable.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return 1
  fi

  printf '\n  %s=== KEY VAULT PASSCODE RECOVERY ===%s\n' "${C_BCYAN:-}" "${C_RST:-}" >&2

  rc=0
  read_secure_input "rec_key" "  Enter your offline Recovery Key" 1 0 0 || rc=$?
  if [ "$rc" -eq "${BASH4LLM_ERR_TMP:-15}" ]; then
    rec_key=""
    return "${BASH4LLM_ERR_TMP:-15}"
  elif [ "$rc" -ne 0 ] || [ -z "$rec_key" ]; then
    rec_key=""
    printf '  %sError: Invalid Recovery Key or database corruption.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi

  rc=0
  vault_key="$(_vault_decrypt_file "$_VAULT_REC_FILE" "$rec_key" "rec")" || rc=$?
  rec_key=""
  if [ "$rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    vault_key=""
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ "$rc" -ne 0 ] || [[ ! "$vault_key" =~ ^[0-9a-f]{64}$ ]]; then
    vault_key=""
    printf '  %sError: Invalid Recovery Key or database corruption.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi

  printf '\n  %sRecovery authorization successful!%s\n' "${C_BGREEN:-}" "${C_RST:-}" >&2
  printf '  Define a new Master Password to restore standard vault operations.\n\n' >&2

  while :; do
    tries=$((tries + 1))
    if [ "$tries" -gt 5 ]; then
      pass1="" pass2="" vault_key=""
      printf '  %sError: Too many invalid attempts. Aborting.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
      return 1
    fi
    rc=0
    _vault_read_password "pass1" "  Enter NEW Master Password (min 11 chars)" 11 0 1 || rc=$?
    if [ "$rc" -eq "${BASH4LLM_ERR_TMP:-15}" ]; then
      pass1="" pass2="" vault_key=""
      return "${BASH4LLM_ERR_TMP:-15}"
    elif [ "$rc" -ne 0 ]; then
      pass1="" pass2="" vault_key=""
      [ -t 0 ] && continue
      return 1
    fi
    rc=0
    _vault_read_password "pass2" "  Confirm NEW Master Password" 11 0 1 || rc=$?
    if [ "$rc" -eq "${BASH4LLM_ERR_TMP:-15}" ]; then
      pass1="" pass2="" vault_key=""
      return "${BASH4LLM_ERR_TMP:-15}"
    elif [ "$rc" -ne 0 ]; then
      pass1="" pass2="" vault_key=""
      [ -t 0 ] && continue
      return 1
    fi
    if [ "$pass1" != "$pass2" ]; then
      pass1="" pass2=""
      printf '  %sError: Passwords do not match. Try again.%s\n\n' "${C_BRED:-}" "${C_RST:-}" >&2
      [ -t 0 ] || { vault_key=""; return 1; }
    else
      break
    fi
  done

  if ! _vault_encrypt_to_file "$vault_key" "$_VAULT_FILE" "$pass1" "enc"; then
    pass1="" pass2="" vault_key=""
    printf '  %sError: Failed to write recovered database files.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi

  pass1="" pass2="" vault_key=""
  export -n _B4L_RT_CTX BASH4LLM_DECRYPTED_VAULT_JSON 2>/dev/null || true
  unset _B4L_RT_CTX BASH4LLM_DECRYPTED_VAULT_JSON 2>/dev/null || true
  printf '  %sAccess recovered successfully. Master Password restored.%s\n' "${C_BGREEN:-}" "${C_RST:-}" >&2
  return 0
}

# Manage API key mappings (Add, Modify, and Delete keys; API keys never passed in jq argv)
vault_manage_keys() {
  local current_payload="" master_pass="" vault_key="" choice="" prov="" key_val="" updated_payload=""
  local jq_bin="" tmp_k="" k="" rc=0

  if [ "${_BASH4LLM_VAULT_PBKDF2:-0}" -ne 1 ]; then
    printf '  %sError: OpenSSL B4LV2/PBKDF2 support is missing.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ -L "${_B4L_CFG_DIR%/}" ] || [ -L "$_VAULT_FILE" ] || [ -L "$_VAULT_REC_FILE" ] || [ -L "$_VAULT_DAT_FILE" ]; then
    printf '  %sSecurity Error: Symbolic link detected on vault path.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  jq_bin="$(type -P jq 2>/dev/null || true)"
  if [ -z "$jq_bin" ]; then
    printf '  %sError: jq utility not found in PATH.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
    return 1
  fi

  if ! vault_exists; then
    vault_init || return $?
  fi

  rc=0
  _vault_read_password "master_pass" "  Enter Master Password to access Key Manager" 0 0 1 || rc=$?
  if [ "$rc" -eq "${BASH4LLM_ERR_TMP:-15}" ]; then
    master_pass=""
    return "${BASH4LLM_ERR_TMP:-15}"
  elif [ "$rc" -ne 0 ] || [ -z "$master_pass" ]; then
    master_pass=""
    printf '  %sAccess Denied: Incorrect Master Password.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi

  rc=0
  vault_key="$(_vault_decrypt_file "$_VAULT_FILE" "$master_pass" "enc")" || rc=$?
  master_pass=""
  if [ "$rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    vault_key=""
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ "$rc" -ne 0 ] || [[ ! "$vault_key" =~ ^[0-9a-f]{64}$ ]]; then
    vault_key=""
    printf '  %sAccess Denied: Incorrect Master Password.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi

  rc=0
  current_payload="$(_vault_decrypt_file "$_VAULT_DAT_FILE" "$vault_key" "dat")" || rc=$?
  if [ "$rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    vault_key="" current_payload=""
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if [ "$rc" -ne 0 ] || [ -z "$current_payload" ] || ! printf '%s' "$current_payload" | "$jq_bin" -e 'type == "object"' >/dev/null 2>&1; then
    vault_key="" current_payload=""
    printf '  %sError: Failed to decrypt or validate database payload.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
    return 1
  fi

  while :; do
    printf '\n  %s=== KEY VAULT OPERATIONS ===%s\n' "${C_BANNER:-}" "${C_RST:-}" >&2
    printf "    %s1)%s List Configured Providers\n" "${C_BCYAN:-}" "${C_RST:-}" >&2
    printf "    %s2)%s Add / Update Provider API Key\n" "${C_BCYAN:-}" "${C_RST:-}" >&2
    printf "    %s3)%s Delete Provider API Key\n" "${C_BCYAN:-}" "${C_RST:-}" >&2
    printf "    %s4)%s Return to Security Console\n" "${C_BCYAN:-}" "${C_RST:-}" >&2
    printf '  Choice:\n  > ' >&2

    if ! IFS= read -r choice; then
      break
    fi

    case "$choice" in
      1)
        printf '\n  %s--- CONFIGURED PROVIDERS ---%s\n' "${C_BCYAN:-}" "${C_RST:-}" >&2
        while IFS= read -r k; do
          [ -n "$k" ] && printf '    - %s:  %s[SECURED CARD SAVED]%s\n' "$k" "${C_BGREEN:-}" "${C_RST:-}" >&2
        done < <(printf '%s' "$current_payload" | "$jq_bin" -r 'keys[]' 2>/dev/null)
        ;;
      2)
        printf '\n  Enter Provider Name (e.g., groq, gemini, huggingface):\n  > ' >&2
        if ! IFS= read -r prov; then break; fi
        prov="$(trim_space "$prov")"
        prov="${prov,,}"
        if [ -z "$prov" ] || [[ ! "$prov" =~ ^[a-z0-9_-]+$ ]]; then
          printf '  %sError: Invalid provider name (allowed: a-z, 0-9, _, -).%s\n' "${C_RED:-}" "${C_RST:-}" >&2
          continue
        fi

        rc=0
        read_secure_input "key_val" "  Enter API Key for $prov" 1 0 0 || rc=$?
        if [ "$rc" -eq "${BASH4LLM_ERR_TMP:-15}" ]; then
          key_val="" vault_key="" current_payload=""
          return "${BASH4LLM_ERR_TMP:-15}"
        elif [ "$rc" -ne 0 ] || [ -z "$key_val" ]; then
          key_val=""
          continue
        fi
        case "$key_val" in
          *$'\n'*|*$'\r'*)
            key_val=""
            printf '  %sError: API key must not contain newlines.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
            continue
            ;;
        esac

        updated_payload="$(
          tmp_k=""
          trap '[ -n "${tmp_k:-}" ] && [ ! -L "$tmp_k" ] && rm -f -- "$tmp_k" 2>/dev/null || true' EXIT
          trap '[ -n "${tmp_k:-}" ] && [ ! -L "$tmp_k" ] && rm -f -- "$tmp_k" 2>/dev/null || true; exit 130' INT
          trap '[ -n "${tmp_k:-}" ] && [ ! -L "$tmp_k" ] && rm -f -- "$tmp_k" 2>/dev/null || true; exit 143' TERM
          tmp_k="$(_tmpf file "${RUN_TMPDIR:-${BASH4LLM_TMPDIR:-${_B4L_CFG_DIR%/}}}" vault.k 2>/dev/null || true)"
          [ -n "$tmp_k" ] && [ ! -L "$tmp_k" ] && printf '%s' "$key_val" > "$tmp_k" 2>/dev/null || exit 1
          if type _run_clean_env >/dev/null 2>&1; then
            printf '%s' "$current_payload" | _run_clean_env "$jq_bin" -c --arg p "$prov" --rawfile k "$tmp_k" '.[$p] = $k' 2>/dev/null
          else
            printf '%s' "$current_payload" | "$jq_bin" -c --arg p "$prov" --rawfile k "$tmp_k" '.[$p] = $k' 2>/dev/null
          fi
        )" || updated_payload=""
        key_val=""

        if [ -n "$updated_payload" ] && printf '%s' "$updated_payload" | "$jq_bin" -e 'type == "object"' >/dev/null 2>&1; then
          if _vault_encrypt_to_file "$updated_payload" "$_VAULT_DAT_FILE" "$vault_key" "dat"; then
            current_payload="$updated_payload"
            printf '  %sKey for "%s" saved securely.%s\n' "${C_BGREEN:-}" "$prov" "${C_RST:-}" >&2
          else
            printf '  %sError: Failed to write database update. Keys not saved.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
          fi
        else
          printf '  %sError: Internal database formatting failed. Operation aborted.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
        fi
        updated_payload=""
        ;;
      3)
        printf '\n  Enter Provider Name to remove:\n  > ' >&2
        if ! IFS= read -r prov; then break; fi
        prov="$(trim_space "$prov")"
        prov="${prov,,}"
        if [ -z "$prov" ] || [[ ! "$prov" =~ ^[a-z0-9_-]+$ ]]; then
          printf '  %sError: Invalid provider name (allowed: a-z, 0-9, _, -).%s\n' "${C_RED:-}" "${C_RST:-}" >&2
          continue
        fi

        updated_payload="$(printf '%s' "$current_payload" | "$jq_bin" -c --arg p "$prov" 'del(.[$p])' 2>/dev/null || true)"
        if [ -n "$updated_payload" ] && printf '%s' "$updated_payload" | "$jq_bin" -e 'type == "object"' >/dev/null 2>&1; then
          if _vault_encrypt_to_file "$updated_payload" "$_VAULT_DAT_FILE" "$vault_key" "dat"; then
            current_payload="$updated_payload"
            printf '  %sKey for "%s" deleted.%s\n' "${C_BGREEN:-}" "$prov" "${C_RST:-}" >&2
          else
            printf '  %sError: Failed to save changes to database. Deletion aborted.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
          fi
        else
          printf '  %sError: Internal database formatting failed. Operation aborted.%s\n' "${C_BRED:-}" "${C_RST:-}" >&2
        fi
        updated_payload=""
        ;;
      4)
        break
        ;;
      *)
        printf '  %sInvalid selection.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
        ;;
    esac
  done

  master_pass="" vault_key="" key_val="" current_payload="" updated_payload=""
  return 0
}

# Cryptographically unwrap secure key data from vault
vault_get_provider_key() {
  local prov="${1:-}"
  local master_pass="${2-}"
  local vault_key="" decrypted="" jq_bin="" rc=0

  if [ -z "$prov" ] || [ -z "$master_pass" ]; then
    return 1
  fi
  if [[ ! "$prov" =~ ^[a-z0-9_-]+$ ]]; then
    return 1
  fi
  if [ -L "${_B4L_CFG_DIR%/}" ] || [ -L "$_VAULT_FILE" ] || [ -L "$_VAULT_DAT_FILE" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  if ! vault_exists; then
    return 1
  fi
  if [ "${_BASH4LLM_VAULT_PBKDF2:-0}" -ne 1 ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  fi
  jq_bin="$(type -P jq 2>/dev/null || true)"
  [ -n "$jq_bin" ] || return 1

  rc=0
  vault_key="$(_vault_decrypt_file "$_VAULT_FILE" "$master_pass" "enc")" || rc=$?
  [ "$rc" -eq "${BASH4LLM_ERR_SEC:-17}" ] && return "${BASH4LLM_ERR_SEC:-17}"
  if [ "$rc" -ne 0 ] || [[ ! "$vault_key" =~ ^[0-9a-f]{64}$ ]]; then
    vault_key=""
    return 2
  fi

  rc=0
  decrypted="$(_vault_decrypt_file "$_VAULT_DAT_FILE" "$vault_key" "dat")" || rc=$?
  vault_key=""
  [ "$rc" -eq "${BASH4LLM_ERR_SEC:-17}" ] && return "${BASH4LLM_ERR_SEC:-17}"
  if [ "$rc" -ne 0 ] || [ -z "$decrypted" ] || ! printf '%s' "$decrypted" | "$jq_bin" -e 'type == "object"' >/dev/null 2>&1; then
    return 2
  fi

  printf '%s' "$decrypted" | "$jq_bin" -r --arg p "$prov" '.[$p] // empty' 2>/dev/null
  return 0
}

# Primary Interactive Console Entrypoint
vault_console() {
  local choice=""
  while :; do
    printf '\n  %s=== SECURITY & ENCRYPTION CONSOLE ===%s\n' "${C_BANNER:-}" "${C_RST:-}" >&2
    printf "    %s1)%s Access Key Vault Manager\n" "${C_BCYAN:-}" "${C_RST:-}" >&2
    printf "    %s2)%s Change Master Password\n" "${C_BCYAN:-}" "${C_RST:-}" >&2
    printf "    %s3)%s Emergency Access Recovery (Forgotten Password)\n" "${C_BCYAN:-}" "${C_RST:-}" >&2
    printf "    %s4)%s WIPE Vault (Destroy all credentials)\n" "${C_BCYAN:-}" "${C_RST:-}" >&2
    printf "    %s5)%s Close Console\n" "${C_BCYAN:-}" "${C_RST:-}" >&2
    printf '  Choice:\n  > ' >&2

    if ! IFS= read -r choice; then
      break
    fi

    case "$choice" in
      1) vault_manage_keys ;;
      2) vault_change_password ;;
      3) vault_recover ;;
      4)
        if vault_destroy; then
          break
        fi
        ;;
      5)
        break
        ;;
      *)
        printf '  %sInvalid selection.%s\n' "${C_RED:-}" "${C_RST:-}" >&2
        ;;
    esac
  done
}

# Unified cryptographic file hashing API (symlink-safe, leading-dash safe)
_secure_hash_sha256() {
  local target_file="${1:-}" ossl_bin="" raw="" h=""
  [ -n "$target_file" ] && [ ! -L "$target_file" ] && [ -f "$target_file" ] && [ -r "$target_file" ] || return 1
  case "$target_file" in
    /*|./*) ;;
    *) target_file="./${target_file}" ;;
  esac

  ossl_bin="$(_resolve_openssl_bin "any" 2>/dev/null || true)"
  [ -n "$ossl_bin" ] && [ -x "$ossl_bin" ] && [ ! -d "$ossl_bin" ] || return 1

  if type _run_clean_env >/dev/null 2>&1; then
    raw="$(_run_clean_env "$ossl_bin" dgst -sha256 -r "$target_file" 2>/dev/null)" || return 1
  else
    raw="$(LC_ALL=C "$ossl_bin" dgst -sha256 -r "$target_file" 2>/dev/null)" || return 1
  fi
  raw="${raw%%$'\n'*}"
  raw="${raw%$'\r'}"
  h="${raw%%[[:space:]]*}"
  h="${h,,}"
  [[ "$h" =~ ^[0-9a-f]{64}$ ]] || return 1
  printf '%s' "$h"
  return 0
}

# Diagnostically verify HTTPS TLS handshakes (strict https://, custom port, IPv4/IPv6, cert validation)
# Return codes: 0=verified TLS handshake, 1=invalid URL / missing openssl, 2=handshake or verification failed
diagnose_tls_connection() {
  local url="${1:-}" rest="" authority="" host="" port="443" is_ip=0
  local ossl_bin="" timeout_bin=""
  local -a t_cmd=() s_args=()

  [ -n "$url" ] || return 1
  case "$url" in
    *[[:space:][:cntrl:]]*|*\\*) return 1 ;;
    https://*) ;;
    *) return 1 ;;
  esac

  rest="${url#https://}"
  [ -n "$rest" ] || return 1
  authority="${rest%%[/?#]*}"
  [ -n "$authority" ] || return 1
  case "$authority" in
    *[@%*]*) return 1 ;;
  esac

  if type _validate_provider_url >/dev/null 2>&1; then
    _validate_provider_url "$url" || return 1
  fi

  if [[ "$authority" == \[* ]]; then
    if [[ "$authority" =~ ^\[([0-9a-fA-F:.]+)\](:([1-9][0-9]{0,4}))?$ ]]; then
      host="${BASH_REMATCH[1]}"
      [ -n "${BASH_REMATCH[3]:-}" ] && port="${BASH_REMATCH[3]}"
      is_ip=1
      # Validate IPv6 structure when Core _validate_provider_url is unavailable
      if ! type _validate_provider_url >/dev/null 2>&1; then
        local _has_dc=0 _left="" _right="" _side="" _grp="" _gcnt=0 _sidx=0 _o=""
        local -a _garr=()
        [[ "$host" == *:::* ]] && return 1
        if [[ "$host" == *::* ]]; then
          _has_dc=1; _left="${host%%::*}"; _right="${host#*::}"
          [[ "$_right" == *::* ]] && return 1
        else
          [[ "$host" == :* || "$host" == *: ]] && return 1
          _left="$host"; _right=""
        fi
        for _sidx in 0 1; do
          if [ "$_sidx" -eq 0 ]; then _side="$_left"; else _side="$_right"; fi
          [ -z "$_side" ] && continue
          [[ "$_side" == :* || "$_side" == *: ]] && return 1
          IFS=':' read -r -a _garr <<< "$_side"
          for _grp in ${_garr[@]+"${_garr[@]}"}; do
            [ -n "$_grp" ] || return 1
            if [[ "$_grp" == *.* ]]; then
              [ "$_sidx" -eq 1 ] || [ "$_has_dc" -eq 0 ] || return 1
              [ "$_grp" = "${_garr[$((${#_garr[@]} - 1))]}" ] || return 1
              [[ "$_grp" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
              for _o in "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}"; do
                [ "$((10#$_o))" -le 255 ] || return 1
              done
              _gcnt=$((_gcnt + 2))
            elif [[ "$_grp" =~ ^[0-9a-fA-F]{1,4}$ ]]; then
              _gcnt=$((_gcnt + 1))
            else
              return 1
            fi
          done
        done
        if [ "$_has_dc" -eq 1 ]; then [ "$_gcnt" -lt 8 ] || return 1; else [ "$_gcnt" -eq 8 ] || return 1; fi
      fi
    else
      return 1
    fi
  elif [[ "$authority" =~ ^([a-zA-Z0-9.-]+)(:([1-9][0-9]{0,4}))?$ ]]; then
    host="${BASH_REMATCH[1]}"
    [ -n "${BASH_REMATCH[3]:-}" ] && port="${BASH_REMATCH[3]}"
    case "$host" in
      ""|-*|*-|*..*|.*|*.) return 1 ;;
    esac
    [ "${#host}" -le 253 ] || return 1
    local _lbl=""
    local -a _lbls=()
    IFS='.' read -r -a _lbls <<< "$host"
    for _lbl in ${_lbls[@]+"${_lbls[@]}"}; do
      [ -n "$_lbl" ] && [ "${#_lbl}" -le 63 ] || return 1
      [[ "$_lbl" != -* && "$_lbl" != *- ]] || return 1
    done
    if [[ "$host" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]]; then
      if [ "$((10#${BASH_REMATCH[1]}))" -le 255 ] && [ "$((10#${BASH_REMATCH[2]}))" -le 255 ] \
         && [ "$((10#${BASH_REMATCH[3]}))" -le 255 ] && [ "$((10#${BASH_REMATCH[4]}))" -le 255 ]; then
        is_ip=1
      else
        return 1
      fi
    fi
  else
    return 1
  fi

  if [ "$((10#$port))" -gt 65535 ]; then
    return 1
  fi

  ossl_bin="$(_resolve_openssl_bin "any" 2>/dev/null || true)"
  [ -n "$ossl_bin" ] && [ -x "$ossl_bin" ] && [ ! -d "$ossl_bin" ] || return 1

  if timeout_bin="$(type -P timeout 2>/dev/null || type -P gtimeout 2>/dev/null || true)" && [ -n "$timeout_bin" ]; then
    t_cmd=("$timeout_bin" 5)
  fi

  if [ "$is_ip" -eq 1 ]; then
    if [[ "$host" == *:* ]]; then
      s_args=(-connect "[${host}]:${port}" -verify_return_error -verify_ip "$host")
    else
      s_args=(-connect "${host}:${port}" -verify_return_error -verify_ip "$host")
    fi
  else
    s_args=(-connect "${host}:${port}" -servername "$host" -verify_return_error -verify_hostname "$host")
  fi

  if type _run_clean_env >/dev/null 2>&1; then
    if _run_clean_env ${t_cmd[@]+"${t_cmd[@]}"} "$ossl_bin" s_client "${s_args[@]}" </dev/null >/dev/null 2>&1; then
      return 0
    else
      return 2
    fi
  else
    if LC_ALL=C ${t_cmd[@]+"${t_cmd[@]}"} "$ossl_bin" s_client "${s_args[@]}" </dev/null >/dev/null 2>&1; then
      return 0
    else
      return 2
    fi
  fi
}
