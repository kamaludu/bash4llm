#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# ======================================
# Bash4LLM⁺ — Bash-first wrapper for the LLM
# File: tools/generate-manifest.sh
# Component: Official Extras Manifest Generator & Ed25519 Signer
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# ======================================
# Manifest signing and local test keys:
#   - This script ALWAYS writes manifest.sha256 and, when signing, atomically
#     overwrites BOTH manifest.sha256.sig and official-ed25519.pub inside
#     EXTRAS_DIR to match --key.
# 
#   - For local testing without altering the official trust key in the repo,
#     work on a separate copy of extras/ (passed via --extras-dir) and store
#     the temporary private key strictly outside EXTRAS_DIR (via --key with
#     --generate-key on first run). Do NOT commit test-signed .sig/.pub files
#     to main; official releases must be re-signed with the release key.
# 
#   - Security note: Bash4LLM Core does NOT pin official-ed25519.pub. Ed25519
#     verification checks internal bundle integrity against the public key on
#     disk; verify the public key SHA-256 fingerprint out-of-band before use.

set -euo pipefail
umask 077

SCRIPT_NAME="generate-manifest.sh"
SCRIPT_VERSION="1.2.1"
SCRIPT_DATE="2026-12-28"

# --------------------------------------------------
# Pre-parse arguments for early flags
# --------------------------------------------------
if [ "$#" -gt 0 ]; then
  for _arg in "$@"; do
    if [ "$_arg" = "--no-color" ]; then
      export NO_COLOR=1
    fi
  done
  unset _arg
fi

# --------------------------------------------------
# Terminal Color Theme Initialization (conforms to NO_COLOR standard)
# --------------------------------------------------
if { [ -t 1 ] || [ -t 2 ]; } && [ "${TERM:-}" != "dumb" ] && [ -z "${NO_COLOR:-}" ]; then
  C_RST=$'\e[0m'
  C_BOLD=$'\e[1m'
  C_NOBOLD=$'\e[22m'

  # Foreground - Normal
  C_BLACK=$'\e[0;30m'
  C_RED=$'\e[0;31m'
  C_GREEN=$'\e[0;32m'
  C_YELLOW=$'\e[0;33m'
  C_BLUE=$'\e[0;34m'
  C_MAGENTA=$'\e[0;35m'
  C_CYAN=$'\e[0;36m'
  C_WHITE=$'\e[0;37m'

  # Foreground - Bold
  C_BBLACK=$'\e[1;30m'
  C_BRED=$'\e[1;31m'
  C_BGREEN=$'\e[1;32m'
  C_BYELLOW=$'\e[1;33m'
  C_BBLUE=$'\e[1;34m'
  C_BMAGENTA=$'\e[1;35m'
  C_BCYAN=$'\e[1;36m'
  C_BWHITE=$'\e[1;37m'
else
  C_RST="" C_BOLD="" C_NOBOLD=""
  C_BLACK="" C_RED="" C_GREEN="" C_YELLOW="" C_BLUE="" C_MAGENTA="" C_CYAN="" C_WHITE=""
  C_BBLACK="" C_BRED="" C_BGREEN="" C_BYELLOW="" C_BBLUE="" C_BMAGENTA="" C_BCYAN="" C_BWHITE=""
fi

# --------------------------------------------------
# Logging Functions (All diagnostic outputs directed to stderr)
# --------------------------------------------------
log_prefix() { printf '%s: ' "$SCRIPT_NAME"; }

log_info() {
  printf '%s%sINFO%s: %s\n' "$(log_prefix)" "${C_GREEN}" "${C_RST}" "$*" >&2
}

log_warn() {
  printf '%s%sWARN%s: %s\n' "$(log_prefix)" "${C_BYELLOW}" "${C_RST}" "$*" >&2
}

log_error() {
  printf '%s%sERROR%s: %s\n' "$(log_prefix)" "${C_RED}" "${C_RST}" "$*" >&2
}

show_help() {
  cat <<EOF
${C_BOLD}Bash4LLM⁺ Manifest Generator and Ed25519 Signer${C_RST}

${C_BCYAN}Usage:${C_RST}
  generate-manifest.sh [options]

${C_BCYAN}Options:${C_RST}
  ${C_BGREEN}--extras-dir <dir>${C_RST}            Path to extras directory (default: auto-detect)
  ${C_BGREEN}--key <file>${C_RST}                  Path to Ed25519 private key file (default: <extras_parent>/extras-private-key.pem)
  ${C_BGREEN}--generate-key${C_RST}                Generate a new Ed25519 key pair if missing
  ${C_BGREEN}--no-sign-if-missing-key${C_RST}      Do not fail if private key is missing; update SHA-256 manifest only
  ${C_BGREEN}--no-color${C_RST}                    Disable ANSI color outputs
  ${C_BGREEN}--version${C_RST}                     Show version information
  ${C_BGREEN}-h, --help${C_RST}                    Show this help message

${C_BCYAN}Examples:${C_RST}
  ./tools/generate-manifest.sh --generate-key --key /path/outside/repo/extras-private-key.pem
  ./tools/generate-manifest.sh --key /path/outside/repo/extras-private-key.pem --extras-dir ./bash4llm.d/extras
EOF
}

# Resolve script directory
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"

# Intelligent auto-detection of extras directory (supports tools/, extras/, or extras/security/)
_parent_dir="$(cd -- "$SCRIPT_DIR/.." >/dev/null 2>&1 && pwd -P)"
if [ -d "${SCRIPT_DIR}/providers" ] || [ -f "${SCRIPT_DIR}/manifest.sha256" ]; then
  EXTRAS_DIR="$SCRIPT_DIR"
elif [ -d "${_parent_dir}/providers" ] || [ -f "${_parent_dir}/manifest.sha256" ]; then
  EXTRAS_DIR="$_parent_dir"
elif [ -e "${_parent_dir%/}/extras" ] || [ -L "${_parent_dir%/}/extras" ]; then
  EXTRAS_DIR="${_parent_dir%/}/extras"
else
  EXTRAS_DIR=""
fi
unset _parent_dir

KEY_FILE=""
GENERATE_KEY=0
ALLOW_MISSING_KEY=0
err_out=""

# Parse command line options
while [ $# -gt 0 ]; do
  case "$1" in
    --no-color)
      shift
      ;;
    --extras-dir)
      if [ -n "${2:-}" ] && [ "${2:0:1}" != "-" ] && [ ! -L "${2%/}" ] && [ -d "$2" ]; then
        EXTRAS_DIR="$(cd -- "$2" >/dev/null 2>&1 && pwd -P)"
        shift 2
      else
        log_error "Option --extras-dir requires a valid non-symlink directory argument"
        exit 1
      fi
      ;;
    --extras-dir=*)
      val="${1#--extras-dir=}"
      if [ -n "$val" ] && [ ! -L "${val%/}" ] && [ -d "$val" ]; then
        EXTRAS_DIR="$(cd -- "$val" >/dev/null 2>&1 && pwd -P)"
        shift
      else
        log_error "Option --extras-dir requires a valid non-symlink directory argument"
        exit 1
      fi
      ;;
    --key)
      if [ -n "${2:-}" ] && [ "${2:0:1}" != "-" ]; then
        KEY_FILE="$2"
        shift 2
      else
        log_error "Option --key requires a private key file path"
        exit 1
      fi
      ;;
    --key=*)
      val="${1#--key=}"
      if [ -n "$val" ]; then
        KEY_FILE="$val"
        shift
      else
        log_error "Option --key requires a private key file path"
        exit 1
      fi
      ;;
    --generate-key)
      GENERATE_KEY=1
      shift
      ;;
    --no-sign-if-missing-key)
      ALLOW_MISSING_KEY=1
      shift
      ;;
    --version)
      printf '%s %s (%s)\n' "$SCRIPT_NAME" "$SCRIPT_VERSION" "$SCRIPT_DATE"
      exit 0
      ;;
    -h|--help)
      show_help
      exit 0
      ;;
    *)
      log_error "Unknown option: $1"
      show_help
      exit 1
      ;;
  esac
done

unset val 2>/dev/null || true

if [ -z "$EXTRAS_DIR" ] || [ "$EXTRAS_DIR" = "/" ] || [ -L "${EXTRAS_DIR%/}" ] || [ ! -d "$EXTRAS_DIR" ]; then
  log_error "Invalid or symlinked EXTRAS_DIR: ${EXTRAS_DIR:-<empty>}"
  exit 1
fi
EXTRAS_DIR="${EXTRAS_DIR%/}"

# Default KEY_FILE strictly outside EXTRAS_DIR so --install-extras bundles never include private keys
if [ -z "$KEY_FILE" ]; then
  KEY_FILE="$(dirname -- "$EXTRAS_DIR")/extras-private-key.pem"
fi

# Normalize KEY_FILE to absolute path and reject symlinks/non-regular files
_key_dir="$(dirname -- "$KEY_FILE")"
_key_base="$(basename -- "$KEY_FILE")"
if [ -L "$_key_dir" ]; then
  log_error "Private key parent directory must not be a symbolic link: $_key_dir"
  exit 1
fi
if [ -d "$_key_dir" ]; then
  KEY_FILE="$(cd -- "$_key_dir" >/dev/null 2>&1 && pwd -P)/${_key_base}"
fi
if [ -L "$KEY_FILE" ] || { [ -e "$KEY_FILE" ] && [ ! -f "$KEY_FILE" ]; }; then
  log_error "Unsafe symlink or non-regular file at private key path: $KEY_FILE"
  exit 1
fi
unset _key_dir _key_base

# Multi-OS OpenSSL resolver aligned with Core (supports PATH openssl, OpenBSD eopenssl,
# Homebrew keg-only openssl@3, and /usr/local/bin/openssl).
_resolve_openssl_bin() {
  local mode="${1:-any}"
  local cand="" path_bin="" eossl_bin="" ver_str="" pkey_help=""
  local saw_libressl=0 saw_legacy=0 saw_exec_err=0 fallback_libressl_rawin=""
  local -a candidates=() seen_cands=()
  local existing="" dup=0

  path_bin="$(type -P openssl 2>/dev/null || true)"
  if [ -n "$path_bin" ]; then candidates+=("$path_bin"); fi

  eossl_bin="$(type -P eopenssl 2>/dev/null || true)"
  if [ -n "$eossl_bin" ]; then candidates+=("$eossl_bin"); fi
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
    if [ "$dup" -eq 1 ]; then continue; fi
    seen_cands+=("$cand")

    if [ "$mode" != "ed25519" ]; then
      printf '%s' "$cand"
      return 0
    fi

    ver_str=""
    if ! ver_str="$("$cand" version 2>/dev/null)" || [ -z "$ver_str" ]; then
      saw_exec_err=1
      continue
    fi
    IFS= read -r ver_str <<< "$ver_str" || true
    ver_str="${ver_str%$'\r'}"
    pkey_help="$("$cand" pkeyutl -help 2>&1 || true)"

    if [[ "$ver_str" == OpenSSL* ]]; then
      if [[ "$pkey_help" == *"-rawin"* ]]; then
        printf '%s' "$cand"
        return 0
      fi
      saw_legacy=1
    elif [[ "$ver_str" == LibreSSL* ]]; then
      if [[ "$pkey_help" == *"-rawin"* ]]; then
        if [ -z "$fallback_libressl_rawin" ]; then fallback_libressl_rawin="$cand"; fi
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

  if [ "$saw_libressl" -eq 1 ]; then return 2; fi
  if [ "$saw_legacy" -eq 1 ]; then return 3; fi
  if [ "$saw_exec_err" -eq 1 ]; then return 4; fi
  return 1
}

_log_ed25519_resolver_error() {
  case "${1:-1}" in
    2) log_error "Only LibreSSL without Ed25519 -rawin support was found. Install OpenSSL 3 (macOS: brew install openssl@3; OpenBSD: pkg_add openssl; FreeBSD/DragonFly: pkg install openssl)." ;;
    3) log_error "Only legacy OpenSSL (< 1.1.1 / without -rawin) was found. Upgrade OpenSSL to 1.1.1+/3+." ;;
    4) log_error "Candidate OpenSSL binary failed execution." ;;
    *) log_error "No Ed25519-capable OpenSSL (>= 1.1.1/3+ with pkeyutl -rawin) found in PATH or official paths." ;;
  esac
}

_compute_sha256() {
  local target="${1:-}" bin="" h=""
  [ -n "$target" ] && [ ! -L "$target" ] && [ -f "$target" ] || return 1
  case "$target" in
    /*|./*) ;;
    *) target="./${target}" ;;
  esac

  if bin="$(type -P sha256sum 2>/dev/null)" && [ -n "$bin" ]; then
    h="$(LC_ALL=C "$bin" -- "$target" 2>/dev/null | LC_ALL=C awk '{print $1}')" || h=""
  elif bin="$(_resolve_openssl_bin "any" 2>/dev/null)" && [ -n "$bin" ]; then
    h="$(LC_ALL=C "$bin" dgst -sha256 -r "$target" 2>/dev/null | LC_ALL=C awk '{print $1}')" || h=""
  elif bin="$(type -P shasum 2>/dev/null)" && [ -n "$bin" ]; then
    h="$(LC_ALL=C "$bin" -a 256 -- "$target" 2>/dev/null | LC_ALL=C awk '{print $1}')" || h=""
  else
    log_error "No SHA-256 utility (sha256sum, openssl, shasum) found in PATH"
    return 1
  fi

  h="${h,,}"
  [[ "$h" =~ ^[0-9a-f]{64}$ ]] || return 1
  printf '%s' "$h"
  return 0
}

PUBKEY_FILE="${EXTRAS_DIR}/official-ed25519.pub"
MANIFEST_FILE="${EXTRAS_DIR}/manifest.sha256"
SIG_FILE="${EXTRAS_DIR}/manifest.sha256.sig"

for _chk_f in "$MANIFEST_FILE" "$SIG_FILE" "$PUBKEY_FILE"; do
  if [ -L "$_chk_f" ] || { [ -e "$_chk_f" ] && [ ! -f "$_chk_f" ]; }; then
    log_error "Unsafe symlink or non-regular file at path: $_chk_f"
    exit 1
  fi
done
unset _chk_f

TMP_MANIFEST=""
TMP_UNSORTED=""
TMP_SIG=""
TMP_PUB=""
TMP_KEY=""

# Trap handler ensuring immediate cleanup of temporary files upon exit/signal
_manifest_cleanup() {
  local _tf=""
  for _tf in "${TMP_MANIFEST:-}" "${TMP_UNSORTED:-}" "${TMP_SIG:-}" "${TMP_PUB:-}" "${TMP_KEY:-}"; do
    if [ -n "$_tf" ] && [ ! -L "$_tf" ] && [ -f "$_tf" ]; then
      rm -f -- "$_tf" 2>/dev/null || true
    fi
  done
}
trap '_manifest_cleanup' EXIT INT TERM

# Key generation if requested and private key does not yet exist
if [ "$GENERATE_KEY" -eq 1 ] && [ ! -f "$KEY_FILE" ]; then
  _ossl_rc=0
  OSSL_ED_BIN="$(_resolve_openssl_bin "ed25519" 2>/dev/null)" || _ossl_rc=$?
  if [ "$_ossl_rc" -ne 0 ] || [ -z "$OSSL_ED_BIN" ]; then
    _log_ed25519_resolver_error "$_ossl_rc"
    exit 1
  fi
  log_info "Generating new Ed25519 key pair using ${OSSL_ED_BIN}..."
  _key_parent="$(dirname -- "$KEY_FILE")"
  if [ -L "$_key_parent" ]; then
    log_error "Private key parent directory must not be a symbolic link: $_key_parent"
    exit 1
  fi
  ( umask 077; mkdir -p -- "$_key_parent" )
  chmod 700 "$_key_parent" 2>/dev/null || true
  TMP_KEY="$( ( umask 077; mktemp "${_key_parent%/}/extras-priv.tmp.XXXXXX" ) )"
  TMP_PUB="$( ( umask 077; mktemp "${EXTRAS_DIR}/.b4l-gm.pub.tmp.XXXXXX" ) )"
  err_out="$("$OSSL_ED_BIN" genpkey -algorithm Ed25519 -out "$TMP_KEY" 2>&1)" || {
    log_error "Failed to generate private key: ${err_out:-unknown error}"
    exit 1
  }
  chmod 600 "$TMP_KEY"
  err_out="$("$OSSL_ED_BIN" pkey -in "$TMP_KEY" -pubout -out "$TMP_PUB" 2>&1)" || {
    log_error "Failed to export public key: ${err_out:-unknown error}"
    exit 1
  }
  chmod 600 "$TMP_PUB"
  if [ -L "$KEY_FILE" ] || [ -L "$PUBKEY_FILE" ]; then
    log_error "Symbolic link detected at key destination path"
    exit 1
  fi
  mv -f -- "$TMP_KEY" "$KEY_FILE"
  TMP_KEY=""
  mv -f -- "$TMP_PUB" "$PUBKEY_FILE"
  TMP_PUB=""
  log_info "Ed25519 Private Key saved to: ${C_CYAN}$KEY_FILE${C_RST}"
  log_info "Ed25519 Public Key saved to: ${C_CYAN}$PUBKEY_FILE${C_RST}"
  unset _key_parent _ossl_rc
fi

log_info "Scanning extras directory: ${C_CYAN}${EXTRAS_DIR}${C_RST}"

# Fail-closed pre-scan aligned with Core --install-extras: reject symlinks and special files
bad_entry=""
if ! bad_entry="$(find "$EXTRAS_DIR" \( -type l -o \( ! -type f -a ! -type d \) \) -print 2>/dev/null)"; then
  log_error "Unable to inspect extras directory: $EXTRAS_DIR"
  exit 1
fi
if [ -n "$bad_entry" ]; then
  bad_entry="$(head -n 1 <<< "$bad_entry")"
  log_error "Unsafe symlink or special file detected in extras directory (rejected by --install-extras): $bad_entry"
  exit 1
fi

TMP_MANIFEST="$( ( umask 077; mktemp "${EXTRAS_DIR}/.b4l-gm.manifest.tmp.XXXXXX" ) )"
TMP_UNSORTED="$( ( umask 077; mktemp "${EXTRAS_DIR}/.b4l-gm.unsorted.tmp.XXXXXX" ) )"

{
  printf '# Bash4LLM Extras Integrity Manifest (SHA-256)\n'
  printf '# Format: <sha256_hash>  <relative_path_from_extras_dir>\n'
  printf '# Official release modules integrity verification table\n\n'
} > "$TMP_MANIFEST"

has_excluded_unlisted=0
excluded_examples=""
while IFS= read -r -d '' f; do
  rel="${f#./}"
  case "$rel" in
    manifest.sha256|manifest.sha256.sig|official-ed25519.pub|.b4l-gm.*)
      continue
      ;;
    .*|*/.*|tools/*|*/tools/*|test/*|*/test/*|*.sig|*.pub|*.pem|*.key|*.tmp*|*.b64|*.swp|*~|*.bak|*.bak.*|*.orig)
      has_excluded_unlisted=1
      if [ -z "$excluded_examples" ]; then excluded_examples="$rel"; fi
      continue
      ;;
  esac
  case "$rel" in
    ""|/*|*//*|*\\*|*[[:cntrl:]]*|*[[:space:]]*)
      log_error "Unsafe path, whitespace, or control character rejected: $rel"
      exit 1
      ;;
  esac
  case "/${rel}/" in
    */./*|*/../*)
      log_error "Unsafe '.' or '..' path segment rejected: $rel"
      exit 1
      ;;
  esac
  if ! hash="$( ( cd -- "$EXTRAS_DIR" && _compute_sha256 "$f" ) )" || [ -z "$hash" ]; then
    log_error "Failed to compute SHA-256 for file: $rel"
    exit 1
  fi
  printf '%s  %s\n' "$hash" "$rel" >> "$TMP_UNSORTED"
done < <(cd -- "$EXTRAS_DIR" && LC_ALL=C find . -type f -print0)

LC_ALL=C sort -k2,2 "$TMP_UNSORTED" >> "$TMP_MANIFEST"
rm -f -- "$TMP_UNSORTED" 2>/dev/null || true
TMP_UNSORTED=""

entry_count="$(grep -vE '^[[:space:]]*#' "$TMP_MANIFEST" | grep -vE '^[[:space:]]*$' | wc -l | tr -d ' ')"

if [ "${entry_count:-0}" -eq 0 ]; then
  log_error "No valid files found to register in manifest (directory is empty or all files are excluded)"
  exit 1
fi

chmod 600 "$TMP_MANIFEST"
if [ -L "$MANIFEST_FILE" ] || { [ -e "$MANIFEST_FILE" ] && [ ! -f "$MANIFEST_FILE" ]; }; then
  log_error "Unsafe symlink or non-regular file at manifest path: $MANIFEST_FILE"
  exit 1
fi
mv -f -- "$TMP_MANIFEST" "$MANIFEST_FILE"
TMP_MANIFEST=""

log_info "Generated manifest.sha256 with ${C_BGREEN}${entry_count}${C_RST} registered entries"

if [ "$has_excluded_unlisted" -eq 1 ]; then
  log_warn "Non-runtime/excluded files present in ${EXTRAS_DIR} (e.g. ${excluded_examples}). Core --install-extras enforces a closed allowlist: exclude tools/tests/keys from SRC_BASE before installing."
fi

# Signature phase
if [ ! -f "$KEY_FILE" ]; then
  if [ "$ALLOW_MISSING_KEY" -eq 1 ]; then
    log_warn "Private key missing at $KEY_FILE. Skipping Ed25519 signature (--no-sign-if-missing-key active)."
    if [ -e "$SIG_FILE" ]; then
      log_warn "Existing signature is now STALE relative to manifest.sha256: $SIG_FILE (re-sign before --install-extras)."
    fi
    exit 0
  else
    log_error "Private key file not found at: $KEY_FILE"
    printf '  Use --generate-key or pass --no-sign-if-missing-key\n' >&2
    exit 1
  fi
fi

_ossl_rc=0
OSSL_ED_BIN="$(_resolve_openssl_bin "ed25519" 2>/dev/null)" || _ossl_rc=$?
if [ "$_ossl_rc" -ne 0 ] || [ -z "$OSSL_ED_BIN" ]; then
  _log_ed25519_resolver_error "$_ossl_rc"
  exit 1
fi

log_info "Signing manifest using Ed25519 private key (${OSSL_ED_BIN})..."
TMP_SIG="$( ( umask 077; mktemp "${EXTRAS_DIR}/.b4l-gm.sig.tmp.XXXXXX" ) )"
err_out="$("$OSSL_ED_BIN" pkeyutl -sign -inkey "$KEY_FILE" -rawin -in "$MANIFEST_FILE" -out "$TMP_SIG" 2>&1)" || {
  log_error "OpenSSL signing failed: ${err_out:-unknown error}"
  exit 1
}
chmod 600 "$TMP_SIG"
if [ -L "$SIG_FILE" ] || { [ -e "$SIG_FILE" ] && [ ! -f "$SIG_FILE" ]; }; then
  log_error "Unsafe symlink or non-regular file at signature path: $SIG_FILE"
  exit 1
fi
mv -f -- "$TMP_SIG" "$SIG_FILE"
TMP_SIG=""

log_info "Generated signature: ${C_CYAN}${SIG_FILE}${C_RST}"

# Ensure official public key is synchronized atomically with active private key
TMP_PUB="$( ( umask 077; mktemp "${EXTRAS_DIR}/.b4l-gm.pub.tmp.XXXXXX" ) )"
err_out="$("$OSSL_ED_BIN" pkey -in "$KEY_FILE" -pubout -out "$TMP_PUB" 2>&1)" || {
  log_error "Failed to synchronize public key: ${err_out:-unknown error}"
  exit 1
}
chmod 600 "$TMP_PUB"
if [ -L "$PUBKEY_FILE" ] || { [ -e "$PUBKEY_FILE" ] && [ ! -f "$PUBKEY_FILE" ]; }; then
  log_error "Unsafe symlink or non-regular file at public key path: $PUBKEY_FILE"
  exit 1
fi
mv -f -- "$TMP_PUB" "$PUBKEY_FILE"
TMP_PUB=""

# Verification self-test check
if err_out="$("$OSSL_ED_BIN" pkeyutl -verify -pubin -inkey "$PUBKEY_FILE" -rawin -in "$MANIFEST_FILE" -sigfile "$SIG_FILE" 2>&1)"; then
  log_info "${C_BGREEN}SUCCESS:${C_RST} Manifest successfully generated and cryptographically verified!"
else
  log_error "${C_BRED}SELF-TEST FAILED:${C_RST} Signature verification check failed!"
  if [ -n "$err_out" ]; then log_error "OpenSSL details: $err_out"; fi
  exit 1
fi

exit 0
