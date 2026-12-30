#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# ========================================
# Bash4LLM⁺ — Bash-first wrapper for the LLM
# File: extras/docs/core-notes.sh
# Extra: Core Notes
# Copyright (C) 2026 Cristian Evangelisti
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# ========================================
# Purpose: Design notes and operational guidance for bash4llm core.
# This file is documentation only. It is safe to source for tests (BASH4LLM_SOURCE_ONLY)
# and must not change runtime behavior when sourced.

: <<'DOC'
bash4llm — Core Notes
========================================

Overview
--------
bash4llm is a Bash-first orchestrator for LLM provider calls with a Groq-first
embedded provider. The core provides secure primitives (atomic writes, locks,
base64 staging), thread and history management, provider discovery and a
provider contract (buildpayload_*, call_api_*). Provider modules live under
runtime extras and are loaded on demand.

Design goals
- Minimal trusted core; provider extensions as runtime extras.
- Strong filesystem invariants: all runtime files under BASH4LLM_DIR.
- Atomicity and locking for all persistent writes.
- No eval, no execution of model-generated content.
- DRY_RUN and centralized network policy to prevent accidental network calls.

----------------------------------------
PRECORE_BOOT (bootstrap primitives)
----------------------------------------
Purpose
Initialize runtime invariants and provide low-level helpers used by all other
sections: path resolution, config dir creation, base64 options detection,
portable tmp helpers, logging and safe provider loading.

Key primitives (documented)
- resolve_script_dir()
  Determine canonical script directory ($SCRIPTDIR) and print path to stdout.
- safe_mkdir(dir, [perm])
  Create directory safely with strict permissions (default 700), verifying that the
  target path is not a symbolic link to prevent path traversal exploits.
- check_required_arg(option, count)
  Validate argument presence for options requiring parameters during CLI parsing.
- canonical_config_dir()
  Normalize and return the canonical config directory path ($BASH4LLM_CONFIG_DIR).
- canonical_provider_file()
  Return the path to the provider persistence file under the canonical config directory.
- canonical_model_file(provider)
  Return the path to the default model file for the specified provider under config.
- canonical_provider_url_file()
  Return the path to the active provider API URL file under config.
- trim_space(string)
  Pure POSIX/Bash space trimmer removing leading/trailing whitespaces and tabs via native parameter expansion.
- _is_readonly_func(fn)
  Check whether a function exists and is marked read-only in the current shell execution space.
- read_secure_input(target_var, [prompt_msg], [min_len], [allow_verify], [preserve_ws])
  Prompt strictly blind on /dev/tty with stty echo suppression (fails rc=15 if stty missing),
  or read stdin when non-interactive. $4 is ignored for backward compatibility.
  $5=0 trims whitespace (default); $5=1 preserves leading/trailing spaces and rejects embedded CR or whitespace-only input.
- sync_models_file_path([provider])
  Sanitize active provider name and synchronize the $MODELS_FILE global path variable.
- validate_file_input(path)
  Validate existence, readability, non-empty state, strict UTF-8 validity, and reject NUL,
  DEL (127), disallowed C0 (except TAB/CR/LF), C1 (U+0080..U+009F), and Bidi control chars
  (U+061C, U+200E..U+200F, U+202A..U+202E, U+2066..U+2069).
- _normalize_model_name(name)
  Normalize model names natively (removing provider prefixes/spaces) and cache results
  in the associative array BASH4LLM_MODEL_CACHE to bypass expensive subshell parsing.
- _get_mode_octal(path) / _get_perm_string(path) / _get_owner_uid(path) / _get_nlink(path)
  Unified lstat helpers (no dereference) via probed stat/gnustat/gstat (GNU or BSD dialect).
- _verify_path_no_symlinks(path, [allow_nonexistent])
  Segment-by-segment lstat symlink validator (macOS /var -> private/var 5-condition exception;
  Cygwin UNC // rejected). Returns 0=ok, 2=ENOENT, 1=symlink/error.
- validate_path_security(target_file)
  Enforce POSIX path security via lstat: no symlinks, numeric EUID owner match, no group/world
  write, no SUID/SGID/Sticky on regular files, no SUID or group-writable SGID on parent dirs,
  and nlink == 1 on regular files (breaks cp -l/hardlink backups). De-escalated to WARN only
  on WSL 2 Tier-2 without metadata or Cygwin noacl/FAT/exFAT mounts.
- _safe_copy_regular_file(src, dst)
  Symlink-safe single-file byte copy creating a 0600 temp file before atomic mv (avoids cp -f -P).
- _resolve_openssl_bin([mode])
  Resolve OpenSSL binary in "any" or "ed25519" (-rawin) mode across PATH and official OpenSSL 3 paths.
- _core_sha256(file)
  Calculate SHA-256 digest portably using native system binaries (sha256sum, openssl, or shasum).
- verify_module_integrity(target_file, [domain], [logical_rel_path])
  Enforce path security for all domains. For "vendor" domain (fail-closed, rc=17): snapshot
  manifest.sha256, .sig, and official-ed25519.pub in BASH4LLM_TMPDIR, verify mandatory Ed25519
  signature, and verify unique SHA-256 entry. For "local" domain: path security only.
- _verify_manifest_signature(manifest_file)
  Verify mandatory detached Ed25519 signature via OpenSSL pkeyutl -rawin (or ssh-keygen -Y verify
  for SSHSIG). Fail-closed: returns BASH4LLM_ERR_SEC (17) if signature, key, or verifier is missing/invalid.
- _provider_env_snapshot() / _provider_env_restore()
  Snapshot and restore global shell environment variables (PATH, IFS, PWD, CDPATH, LANG, LC_ALL)
  to protect global execution context from ambient pollution by provider modules.
- ensure_api_key_for_provider(provider)
  Retrieve API key from Vault (PBKDF2 mandatory, fail-closed rc=17) or environment (unless
  BASH4LLM_REQUIRE_VAULT=1). Keeps loaded keys non-exported (export -n); scoped exports happen
  only inside _with_scoped_provider_key_export. Sets manual prompt flag for print_persistence_reminder.
- print_persistence_reminder()
  Print a friendly guide on how to persist manually entered API keys after a successful transaction
  (active only if the key was entered manually during this run).
- enforce_network_policy()
  Central policy check: returns 0 if network allowed; non-zero if blocked.
  Respects DRY_RUN, BASH4LLM_SKIP_NETWORK, BASH4LLM_ENFORCE_NO_NETWORK_IF_QUIET, QUIET.
- _extract_notes_section(header)
  Extract a documentation block from core-notes.sh matching the specified header literally.
- emit_json_diagnostics(status_type, err_code, reason_code, msg)
  Emit structured JSON error diagnostic to stderr when JSON_DIAGNOSTICS=1 is active.
- log_prefix()
  Return unified log header prefix: bash4llm:.
- log_info(code, msg), log_warn(code, msg), log_error(code, msg)
  Structured logging helpers writing to stderr (if DEBUG active) and appending to BASH4LLM_LOG.
  SECURITY logs are automatically rendered in bold magenta for visual separation.
- log_info_user(code, msg)
  Structured logging for the user that respects the QUIET mode setting.
- dbg(...)
  Print fast diagnostic messages to stderr when DEBUG is enabled.
- ensure_config_dir()
  Create config dir with permissions 700, test write access, and fail-fast if unable or if it is a symlink.
- write_provider_url_if_missing(provider, url)
  Atomically and transactionally write provider API URL to the canonical URL file; set permissions 600.
- resolve_provider_url(provider)
  Determine active API URL: prioritize ENV (BASH4LLM_API_URL/BASH4LLM_PROVIDER_URL), then provider-url file,
  falling back to Groq native default. Exports BASH4LLM_PROVIDER_URL.
- provider_api_env_var_name(provider)
  Normalize provider name to uppercase, replace non-alphanumeric chars with "_" and append "_API_KEY".
- is_valid_json_string(string)
  Validate if input string is syntactically correct JSON using jq.
- b64encode() / b64decode()
  Base64 stream encoding and decoding utilizing platform-portable options.
- is_truthy(val)
  Return 0 (true) if value matches 1, true, TRUE, True, yes, YES, Yes; 1 otherwise.
- file_size(path)
  Determine precise file size in bytes using portable stat flags.
- is_valid_json_file(path)
  Validate if file exists, contains data, and is valid JSON.
- stage_b64([src,] dst)
  Securely encode source (file or stdin) to Base64 under size limits ($MAX_STAGE_BYTES), writing atomically to dst with permissions 600.
- lock_exec(lockfile, timeout -- command ...)
  Acquire exclusive lock using flock (FD 200) on Linux/WSL2/Cygwin, or atomic lockdir (mkdir +
  owner.pid/owner.ts + dev|ino stale recovery) on Termux/Android, macOS, and BSD; rc=124 on timeout.
- _mktemp_in_dir(root_dir, [prefix])
  Create unique temp file inside the designated root directory.
- show_payload_head(path, [lines])
  Log a redacted JSON payload summary (_redact_payload_summary) when DEBUG=1; never dumps raw prompts or secrets.
- atomic_write(dest, [timeout])
  Write stdin to temp file inside dest's parent folder, apply mode 600, lock parent, and mv atomically to dest.
- extract_text_from_resp()
  Resilient extraction of assistant text from RESP JSON. Supports OpenAI delta/message content, plain text,
  custom outputs, and recursive fallback; logs warnings via log_warn ("EXTRACT") and returns 1 or 2.
- ensure_run_tmpdir([--print])
  Create per-run isolated RUN_TMPDIR (mode 700) under BASH4LLM_TMPDIR; export PAYLOAD/RESP/ERRF (mode 600);
  install EXIT/INT/TERM cleanup trap.
- cleanup_run_tmp_on_exit()
  Restore terminal state (echo), release active thread locks, clear transaction metadata markers,
  and recursively remove RUN_TMPDIR directory when safe.
- b64_atomic_write(dest, [timeout])
  Encode stdin to Base64 and write atomically to dest under lock with permissions 600.
- b64_atomic_read(path)
  Perform safe, atomic read and real-time Base64 decoding of a file.
- ui_state_write(filename, json_content)
  Atomically write state files to the UI state directory under lock with permissions 600.
- _resolve_provider_module_path(raw_prov)
  Resolve raw provider string into physical path, trust domain (builtin, vendor, local), and canonical name.
- load_provider_module(provider)
  Validate source via validate_path_security, stage a private copy via _safe_copy_regular_file,
  verify trust domain (vendor requires Ed25519 manifest + SHA-256), check bash -n, import only
  whitelisted functions from an isolated secret-stripped subshell, check API version contract,
  and write provider_capabilities.json. Failures return BASH4LLM_ERR_SEC (17).
- _detect_base64_opts()
  Detect system base64 decode flag (-d/-D) dynamically for GNU and macOS/BSD.
- _file_mtime(file)
  Get file modification time as a Unix timestamp via unified lstat subsystem.
- run_static_config_check()
  Verify configuration file via validate_path_security and lint configuration keys against core-notes.sh.
- explain_error_code(code_or_alias)
  Explain numerical error codes or string aliases using core-notes.sh documented definitions.
- _exec_curl_secure(method, url, api_key, payload_file, out_file, err_file, is_streaming, [extra_opts])
  Authoritative single code path for all HTTP calls. Validates URL (HTTPS mandatory; HTTP loopback
  only with BASH4LLM_ALLOW_INSECURE_LOOPBACK=1), writes auth headers to a 0600 temp file in RUN_TMPDIR
  (curl -q ... -H @"$hdr_file", zero secrets in argv), enforces --max-redirs 0 and --proto/--proto-redir,
  executes inside _run_clean_env, and deletes the header file immediately.
- _run_clean_env(cmd...) / _strip_secret_vars()
  Execute external binaries with exported functions and secret/ambient env variables stripped
  (preserves non-secret policy/format flags BASH4LLM_REQUIRE_VAULT and JSON_DIAGNOSTICS).
- _lock_security_guards()
  Mark 55 critical security, stat, mount, copy, provider-neutral, mediation, and dispatch functions
  (including _dispatch_auth_cli, plus BASH4LLM_STAT_BIN, BASH4LLM_STAT_DIALECT, BASH4LLM_HEAD_C_BIN)
  as read-only before request dispatch.

Blocks of Code / Flows
- PRECORE_BOOT_SETUP_SHELL: Set restrictive options (`set -euo pipefail`) only when executed directly.
- PRECORE_BOOT_SETUP_ENV_CMDS: Validate presence of mandatory core commands.
- PRECORE_BOOT_EARLY_UTILITIES: Load safe_mkdir, check_required_arg, logging, and resolution routines.
- PRECORE_BOOT_SECURITY: TTY input, UTF-8/path/symlink security, manifest Ed25519 verification, and Vault key retrieval.
- PRECORE_BOOT_DIR_PATH: Resolve BASH4LLM_DIR structures, mount classification, and directories.
- PRECORE_BOOT_STORAGE_LOCKS: Expose Base64, staging, locking, atomic writes, and static linting checkers.
- PRECORE_BOOT_CLI_HELPERS: Parse early metadata queries, print path directories, and trigger config check.

----------------------------------------
PRECORE_RUN (runtime primitives: history, manifest, thread, cache)
----------------------------------------
Purpose
Provide atomic, lock-protected runtime primitives for history rotation,
thread NDJSON handling, and thread cache.

Key primitives (documented)
- rotate_history([timeout])
  Rotate history under HISTORY_LOCK using BASH4LLM_HISTORY_MAX_FILES, MAX_BYTES, and KEEP_DAYS.
- save_to_history(text)
  Atomically append/save history entry, update last_history.json via ui_state_write, call rotate_history.
- (Legacy manifest_create / manifest_add_part / manifest_read helpers were removed.)
- anonymize_thread_id(raw_id)
  Validate raw ID via thread_validate_id first, then hash to 64-hex SHA-256 ($SAFE_THREAD_ID;
  idempotent if already 64-hex; SHA-256 only, no MD5 fallback).
- execute_isolated_hook(hook_type, module_name, ...)
  Explicit opt-in via BASH4LLM_HOOK_MODULE on perform_request_once only. Stages hook via
  _safe_copy_regular_file, verifies Ed25519 manifest + SHA-256, runs in a secret-stripped subshell,
  and imports only whitelisted keys (BASH4LLM_RATE_LIMIT, RFC 4648 FALLBACK_PAYLOAD/TRANSFORMED_PAYLOAD).
- check_local_rate_limit()
  Enforce 30-second sliding-window rate limiting per thread ID under lock (requires --thread).
- getfile_signature(path)
  Single-lstat metadata tuple (dev|ino|size|ctime|mtime|uid|gid|oct_perm) plus SHA-256 hash
  when BASH4LLM_SIG_HASH != 0.
- _tmpf(mode, base_dir, [prefix])
  Strict temp file (600) or directory (700) generator verifying containment inside BASH4LLM_DIR/BASH4LLM_TMPDIR.
- thread_validate_id(tid)
  Validate thread ID ([A-Za-z0-9._-]{1,128}, rejecting empty, ".", "..", CR, and LF).
- thread_now_ts()
  Return current time as an ISO 8601 UTC timestamp.
- thread_sanitize_cmd(cmd)
  Mask sensitive env variables, credentials, and API keys with [REDACTED], truncating strings to 256 characters.
- _update_thread_index(thread_id)
  Safely register thread ID inside the global index JSON file under lock.
- thread_delete_core(thread_id)
  Wipe active thread files, locks, metadata files, and remove the ID from the index under lock.
- thread_rename_core(thread_id, title)
  Securely update the user-facing title inside the thread metadata JSON file under lock, creating target directories if missing.
- acquire_thread_lock()
  Attempt to acquire an exclusive lock on the active thread file to prevent concurrent access conflicts.
- release_thread_lock()
  Release the acquired exclusive lock on the active thread file.
- thread_read_window(thread_id, [window_size], out_file)
  Extract last N thread lines from NDJSON file, build normalized messages array JSON, and update UI state.
- thread_append(thread_id, role, content, meta_json)
  Idempotent append: generate unique message_id, manage block marker (.lockdir), lock thread file,
  append NDJSON line, update index, and write thread metadata via ui_state_write.
- _thread_hash(string)
  Generate SHA-256 hash (or URL-safe Base64 if hashing tools are absent; fails closed if > 112 chars).
- thread_cache_key(tid, params)
  Generate cache key matching tid and SHA-256 of parameters.
- thread_cache_get(tid, params, [out_file])
  Retrieve cached response; delete and return 1 if expired based on Unix epoch TTL first-line header.
- thread_cache_set(tid, params, [ttl], [src_file])
  Write cache atomically with TTL expiration Unix timestamp as first line under thread_cache (perms 600).
- thread_cache_invalidate(tid, [params])
  Selectively or completely purge cache files for a given thread.
- _normalize_bool_env()
  Convert boolean environment flags (ALLOW_API_CALLS, DRY_RUN, DEBUG) to normalized 0 or 1 integers.

Blocks of Code / Flows
- PRECORE_RUN_HISTORY: Handles rotating history, array mapping, and saving files.
- PRECORE_RUN_MANIFEST: Empty placeholder (legacy manifest_create/add_part/read helpers removed).
- PRECORE_RUN_UTIL_HELPERS: Perms, owner, temp files, hook isolation, rate limit, and signature utilities.
- PRECORE_RUN_THREAD_ENGINE: Core thread mechanics, indexing, locks, appends, and thread cache.
- PRECORE_RUN_RUNTIME_GLOBALS: Initialize non-destructive default values and normalize global environment flags.

----------------------------------------
SECURITY EXTENSION (openssl-helper.sh)
----------------------------------------
Purpose
Provide Master-Key wrapped symmetric file encryption for provider API keys,
emergency disaster recovery, offline recovery keys, session caching, and
cryptographic host diagnostics.

Key primitives (documented)
- _vault_read_password(var_name, [prompt], [min_len], [allow_verify], [preserve_ws])
  Wrapper over read_secure_input defaulting to preserve_ws=1 (strictly blind, $4 ignored).
- _vault_set_opts([mode], [role])
  Configure B4LV2 parameters (zero env:, no legacy CBC fallback, -pass fd:3):
  enc/rec use aes-256-cbc -md sha512 -pbkdf2 -iter 220000; dat uses -md sha256 -pbkdf2 -iter 1.
- _vault_encrypt_to_file(payload, dest, key, [role])
  Write single-line B4LV2 Encrypt-then-MAC record (8 pipe fields: B4LV2|role|cipher|kdf|iter|salt_mac|b64|hmac_sha256)
  atomically (0600 pre-mv; zero credentials in argv/env). dat derives K_mac/K_enc via RFC 2104 HMAC-SHA256.
- _vault_decrypt_file(src, key, [expected_role])
  Verify path/symlink, size cap, B4LV2 header, and constant-length 64-hex HMAC-SHA256 BEFORE any enc -d.
- vault_exists()
  Return 0 if keys.enc and keys.dat exist OR if a symlink occupies either path (prevents silent bypass).
- vault_init()
  Refuse partial vault files, prompt blind Master Password (>= 11 chars), generate CSPRNG 32-hex Recovery Key
  and 64-hex Vault Key (fail-closed, no weak fallback), and write keys.enc/keys.rec/keys.dat with rollback.
- vault_load_keys()
  Decrypt and validate keys.dat JSON object via B4LV2. Prioritizes session context _B4L_RT_CTX.
- vault_change_password()
  Re-wrap Vault Key with new Master Password and Recovery Key using same-filesystem backup rollback.
- vault_destroy()
  Best-effort wipe via shred/dd (no symlinks) and clear session vars. Note: physical block erasure
  cannot be guaranteed on COW, journaling, or flash/SSD/F2FS storage.
- vault_recover()
  Recover vault access using offline 32-hex Recovery Key (B4LV2 role rec).
- vault_manage_keys()
  Interactive manager for keys.dat; stages API key via 0600 _tmpf + jq --rawfile (zero key in argv).
- vault_get_provider_key(provider, password)
  Query single provider key from keys.dat (strict provider regex, B4LV2 verified).
- vault_console()
  Primary interactive CLI console entrypoint.
- _secure_hash_sha256(path)
  Symlink-safe, leading-dash-safe SHA-256 via resolved OpenSSL binary.
- diagnose_tls_connection(url)
  Verify strict https:// TLS handshake with custom port, IPv4/IPv6, -verify_return_error, and hostname/IP verification.

----------------------------------------
OPTIONAL AUTHENTICATION HUB (auth-cli.sh / oauth_sts.py)
----------------------------------------
Purpose
Provide an additive, verified multi-backend authentication entrypoint (--auth / --authentication)
while keeping API Key (B4LV2 Vault > env > blind TTY prompt) as Core's default.

Key components (documented)
- extras/auth/auth-cli.sh (mode 0600, sourced strictly inside Core's isolated subshell)
  Closed vendor backend registry exposing status, list-backends, oauth <cmd>, interactive TTY menu,
  and shortcuts (wizard, defaults, login, exchange, revoke, list-profiles, describe, self-check).
  Reuses Core verify_module_integrity() and _safe_copy_regular_file() on a nested subshell trap.
  Works for status/list-backends even when python3 is absent.
- extras/auth/oauth_sts.py (mode 0600, Python >= 3.10 stdlib only, invoked via python3 -I -B)
  OAuth 2.0 PKCE S256 / Device (RFC 8628) and separated STS RFC 8693 / RFC 7523 flows, RFC 7009
  revocation, --out-auto (b4l-cred-*.tmp kept outside RE_STALE_TMP), --tmpdir/--bash4llm-dir,
  guided wizard, pre-flight validation, and public-only config/auth-defaults.json (0600, dir_fd +
  O_NOFOLLOW + os.replace). Ephemeral tokens are excluded from B4LV2; refresh_token is always discarded.
  Core unsets RUN_TMPDIR before invoking the hub so output files in BASH4LLM_TMPDIR persist on exit.

----------------------------------------
PROVIDER (embedded: groq)
----------------------------------------
Purpose
Provider-specific implementation for Groq-compatible API: payload builder,
non-streaming and streaming calls, models refresh and validation.

Key functions (documented)
Builtin groq delegates to the 11 shared provider-neutral (P-NEUTRAL) Core helpers:
  _b4l_provider_resolve_key, _b4l_provider_collect_messages, _b4l_provider_finalize_payload,
  _b4l_provider_build_payload_openai, _b4l_provider_call_sync, _b4l_provider_call_streaming,
  _b4l_provider_call_streaming_openai, _b4l_provider_fetch_json, _b4l_provider_save_models,
  _b4l_provider_validate_key, _b4l_provider_auto_select_model.
- buildpayload_groq()
  Thin wrapper over _b4l_provider_build_payload_openai (JSON_INPUT, MESSAGES_JSON, BUILD_MESSAGES_FILE,
  CONTENT via --rawfile; rejects top-level api_key; Base64 staging).
- call_api_groq()
  Delegates to _b4l_provider_call_sync using _exec_curl_secure (0600 temp header file; no argv secrets).
- call_api_streaming_groq()
  Delegates to _b4l_provider_call_streaming_openai (Mode A bounded 20 MiB raw cap; Mode B bounded
  10 MiB buffer + head/ghead -c for --validate-sml/--validate-regex; returns rc=12 on network failure).
- refresh_models_groq()
  Fetches /openai/v1/models via _b4l_provider_fetch_json, normalizes names, enforces MAX_MODELS,
  and persists atomically via _b4l_provider_save_models under MODELS_LOCK.
- validate_model_groq(model)
  Validate requested model against local MODELS_FILE and is_supported_model().
- validate_key_groq(key)
  Delegates to _b4l_provider_validate_key (GET /v1/models with 10s timeout via _exec_curl_secure).
- auto_select_model_groq()
  Delegates to _b4l_provider_auto_select_model (checks config/model.groq then MODELS_FILE).

----------------------------------------
CORE_SETUP (CLI, model resolution, request orchestration)
----------------------------------------
Purpose
Normalize CLI and env flags, resolve FINAL_MODEL, dispatch to provider functions,
handle retries, extract text from RESP, detect edge cases, and finalize output.

Key flows and functions (documented)
- validate_provider_interface(provider)
  Verify that the loaded provider module defines the mandatory buildpayload_<p> and call_api_<p> functions; exits with BASH4LLM_ERR_SEC (17) on failure.
- call_provider(function_name, ...)
  Execute dynamic provider-specific function; returns status 127 if function is not loaded.
- validate_provider_key_dispatch(key)
  Dispatch API key validation to provider-specific validate_key_<provider> function.
- refresh_models_dispatch([models_file])
  Dispatch model refresh routine to active provider, with fallback for backward-compatible signatures.
- validate_model_dispatch(model)
  Dispatch model validation; fall back to a permissive warning if provider validation is not implemented.
- auto_select_model_dispatch()
  Dispatch auto-selection of default model to provider-specific auto_select_model_<provider> function.
- resolve_model()
  Determine FINAL_MODEL by resolving priorities (highest to lowest):
    1) CLI -m/--model
    2) Persisted default model file: bash4llm.d/config/model.<provider>
    3) Provider auto-select (auto_select_model_<provider>())
    4) First supported model in local MODELS_FILE
    5) MODEL variable in bash4llm.d/config
    6) First supported entry in global ALLOWED_MODELS
  Returns non-zero on total resolution failure.
- build_payload_from_vars()
  Ensure RUN_TMPDIR is active, delegate to buildpayload_<PROVIDER>, and set payload variables.
- call_api_once() / call_api_streaming()
  Wrapper that respects DRY_RUN and delegates to call_api_<PROVIDER> or call_api_streaming_<PROVIDER>.
- extract_api_error()
  Inspect RESP JSON to parse formal error messages or extract plain error fragments.
- detect_empty_edge_case()
  Check RESP for empty text completions with status 200 (stop signal, zero tokens generated). Set BASH4LLM_EDGE_EMPTY=1
  and export request diagnostics.
- finalize_and_output(mode, text)
  Format output (json/pretty/raw/text). Automatically save results via save_to_history if content exceeds character
  THRESHOLD or if FORCE_SAVE_MODE is active.
- _validate_response_syntax_file(file) / _validate_sml_file(file)
  Validate response file against Core SML v2.0 structural FSM (VALIDATE_SML; 5 mandatory sections,
  non-empty bodies, CRLF normalized, lone/mid-line CR rejected, rc=13) or POSIX ERE (VALIDATE_REGEX).
  Epistemic enum and blocking-transition checks live in opt-in extras/hooks/sml-gate.sh.
- _sanitize_ecma48_utf8([--sse-b64lines])
  Native stateful ECMA-48/C0/C1/UTF-8/Bidi output sanitizer (enabled via --sanitize / SANITIZE_OUTPUT=1).
- perform_request_once()
  Execute call_api_once with linear backoff retry loops (up to MAX_RETRIES). Extract text, detect empty completions,
  parse errors, update last_api.json, and finalize outputs. Runs VALIDATE_SML/VALIDATE_REGEX before the DRY_RUN/BASH4LLM_SKIP_NETWORK early return 0 (note: CLI rejects --dry-run combined with --validate-*, rc=15).
- collect_input_from_files(file_list...)
  Concatenate source files with visual delimiters separating structures; validates inputs and exits with 17 on binary files.
- expand_args_to_content(args...)
  Concatenate positional arguments literally (separated by blank lines); never reads files (use -f).
- file_readable(path)
  Confirm file is regular and readable.
- trim_space(string)
  Remove leading and trailing whitespaces and tabs via native parameter expansion.
- is_supported_model(model)
  Filter out non-textual model formats (vision, audio, whisper, tts, embedding, multimodal) to prevent errors.
- list_models_cli()
  Print local models to stdout (empty-catalog notice goes to stderr), highlighting unsupported non-textual models.
- validate_model_core(model)
  Central validation routine: normalize names, verify against local files, and check is_supported_model.
- load_local_config()
  Parse the user configuration file (bash4llm.d/config/config) and populate operational variables.
- load_whitelist()
  Load allowed models into the global whitelist string $ALLOWED_MODELS.
- is_tty_out()
  Check if stdout is a real interactive terminal (TTY).
- _display_manual_cli(lang)
  Stage and verify docs/manual-<lang>.txt via verify_module_integrity (Ed25519 + SHA-256),
  then display with less (LESSSECURE=1 inside _run_clean_env on TTY) or cat fallback.
- _dispatch_auth_cli(args...)
  Reject --dry-run (rc=15), stage extras/auth/auth-cli.sh (0600) in BASH4LLM_TMPDIR, verify
  Ed25519 + SHA-256 and bash -n, strip secrets in a subshell, unset RUN_TMPDIR, export
  BASH4LLM_DIR/CONFIG_DIR/TMPDIR and non-secret flags (BASH4LLM_REQUIRE_VAULT, JSON_DIAGNOSTICS,
  B4L_IS_TERMUX, B4L_IS_SSH, B4L_VAULT_STATE), source the hub, and invoke _b4l_acli_main.
  Internal variables avoid "_AUTH_" to prevent stripping by _strip_secret_vars().
- _cleanup_sourced_env()
  Unset internal core helper functions when script is sourced in interactive shell sessions to prevent namespace pollution.

Blocks of Code / Flows
- CORE_SETUP_DISPATCH_HELPERS: Module interface validators and dynamic provider callers.
- CORE_SETUP_API_CALL: Handles resolving models, compiling payloads, retries, and formatting outputs.
- CORE_SETUP_INPUT_HELPERS: Trim space, config loaders, whitelist filters, and sourcing guards.
- CORE_SETUP_CLI_PARSE: Evaluation of arguments and parameter mapping (early dispatch for --auth|--authentication before provider/model/Mode B checks; both pre-parsers break on --auth|--authentication).
- CORE_SETUP_SESSION_ENGINE: Pre-checks syntax and sources the external session-engine script.
- CORE_SETUP_NORM_FLAGS: Validates API callers, normalizes flag booleans, and dynamically populates provider lists.
- CORE_SETUP_ACTIONS: Static/raw listings, --install-extras (writes strictly inside BASH4LLM_DIR,
  verifies Ed25519 manifest + closed allowlist, applies 700 dirs / 600 files / 700 on output-sanitizer.sh,
  tui-repl.sh, gui-py/gui-py.sh, atomic swap with rollback), --test (neutral reserved placeholder;
  rc=15), --man/--man-it (Ed25519-verified manual pager), --gui/--webapp delegation, and thread ops.

----------------------------------------
CORE_PROVIDER (discovery, selection, persistence)
----------------------------------------
Purpose
Discover available providers (builtin + extras), persist provider choice, resolve provider URL and API key, and validate provider interface.

Key behaviors (documented)
- validate_provider_interface(provider)
  Verify that the loaded provider module defines the mandatory buildpayload_<p> and call_api_<p> functions; returns 1 on failure (callers exit with BASH4LLM_ERR_SEC / 17).
- assemble_content()
  Build the prompt $CONTENT with strict priorities:
    1) Clear content if JSON_INPUT is defined.
    2) Apply TEMPLATE placeholders (replacing {{CONTENT}} with FILE_INPUTS/stdin/args).
    3) Concatenate files from FILE_INPUTS and append positional args (propagating exit codes like 17).
    4) Use captured standard input ($STDIN_CONTENT) and append positional args.
    5) Fall back to expanding $ARGS.

Blocks of Code / Flows
- CORE_PROVIDER_PRO_LOAD: Interactive selectors, provider validations, and key integrations.
- CORE_PROVIDER_SHOW: Diagnostics checks, path queries, and TLS connection tests.
- CORE_PROVIDER_PROMPT_ASSEMBLY: Model refresh, bootstrap-only gate, stdin/JSON validation, and prompt assembly.
- CORE_PROVIDER_PIPELINE_EXEC: Batch, TUI delegation, streaming, and standard request loops.

----------------------------------------
THREAD CACHE (explicit)
----------------------------------------
Purpose
Reduce repeated work by caching thread-derived payloads/responses.

Key points
- thread_cache_key(tid, params) => tid@sha256(params_string).
- Cache file format: first line expiry_epoch; subsequent lines payload JSON.
- thread_cache_get removes expired files and returns 0 on hit; thread_cache_set writes atomically.
- Cache stored under ${BASH4LLM_CONFIG_DIR%/}/thread_cache with perms 600.
- TTL enforced by expiry_epoch; invalidation via thread_cache_invalidate() when thread changes.

----------------------------------------
HISTORY (explicit)
----------------------------------------
Purpose
Persist conversation history safely under lock.

Key points
- save_to_history() writes entries atomically (0600) and updates last_history.json via ui_state_write.
- rotate_history() enforces BASH4LLM_HISTORY_MAX_FILES, BASH4LLM_HISTORY_MAX_BYTES, BASH4LLM_HISTORY_KEEP_DAYS under HISTORY_LOCK.
- Unused multimodal manifest_create/manifest_add_part/manifest_read helpers were removed.

----------------------------------------
NETWORK POLICY (centralized)
----------------------------------------
Purpose
Centralize decision to allow or block network calls.

Key points
- enforce_network_policy() is the single gate for network access.
- Inputs: DRY_RUN, BASH4LLM_SKIP_NETWORK, BASH4LLM_ENFORCE_NO_NETWORK_IF_QUIET, QUIET, DEBUG.
- Behavior:
  - If DRY_RUN => block real network calls (simulate successfully with exit status 0).
  - If BASH4LLM_SKIP_NETWORK=1 => block network (simulate successfully with exit status 0).
  - If QUIET and BASH4LLM_ENFORCE_NO_NETWORK_IF_QUIET=1 => block network.
  - When blocked by policy violation, _b4l_provider_call_sync/_b4l_provider_call_streaming logs a NETWORK error and returns exit status 12.
- All provider call sites must call enforce_network_policy() before curl.

----------------------------------------
STREAMING (explicit)
----------------------------------------
Purpose
Conservative SSE parsing and incremental output.

Key points
- call_api_streaming_* writes raw stream to RUN_TMPDIR/resp.raw.
- Parser extracts lines prefixed with "data:"; handles [DONE] sentinel.
- Minimal unescape applied; JSON fragments validated before aggregation.
- Mode A caps raw SSE stream at BASH4LLM_MAX_STREAM_RAW_BYTES (default 20 MiB) and builds resp.chunks.json;
  Mode B (--validate-sml/--validate-regex) buffers up to 10 MiB via head/ghead -c and synthesizes RESP atomically.
- Streaming emits incremental text to stdout but never executes content.
- Network connection failures cleanly return canonical BASH4LLM_ERR_CURL_FAILED (12).

----------------------------------------
EDGE CASES AND DIAGNOSTICS
----------------------------------------
Purpose
Detect empty completions and other anomalies; provide structured diagnostics.

Key points
- extract_text_from_resp() attempts multiple heuristics; returns rc codes:
  - 0: text extracted
  - 1: no text
  - 2: diagnostic-only (malformed JSON)
- detect_empty_edge_case() sets BASH4LLM_EDGE_EMPTY and related BASH4LLM_EDGE_* variables.
- perform_request_once() uses these signals to decide retry vs fail and logs a single structured diagnostic entry.

----------------------------------------
UI STATE AND DIAGNOSTIC FILES
----------------------------------------
Purpose
Expose provider capabilities and last API call state for UI/automation.

Key points
- ui_state_write(relpath, json) writes under $BASH4LLM_CONFIG_DIR/ui_state with perms 600.
- provider_capabilities.json written by load_provider_module() describing provider features.
- last_api.json written as fallback by CORE_SETUP when RESP exists; used by UI and automation.
- save_to_history() and finalize_and_output() update ui_state best-effort.

----------------------------------------
CANONICAL VARIABLES (reference)
----------------------------------------
Important names (use exact names):
BASH4LLM_LANG, BASH4LLM_DIR, BASH4LLM_EXTRAS_DIR, PROVIDERS_DIR, BASH4LLM_LOCAL_EXTRAS_DIR,
LOCAL_PROVIDERS_DIR, CANONICAL_LOCAL_EXTRAS_DIR, BASH4LLM_CONFIG_DIR, MODELS_FILE, MODELS_LOCK,
PROVIDER_FILE, RUN_TMPDIR, BASH4LLM_TMP_PAYLOAD, PAYLOAD, RESP, ERRF, STREAM_MODE, DRY_RUN, DEBUG,
QUIET, THREAD_ID, SAFE_THREAD_ID, THREAD_WINDOW, OUTPUT_MODE, FORCE_SAVE_MODE, THRESHOLD, MAX_RETRIES,
BASH4LLM_TMPDIR, BASH4LLM_HISTORY_DIR, BASH4LLM_RUN_DIR, BASH4LLM_LOCKS_DIR, BASH4LLM_RATES_DIR,
BASH4LLM_RATE_LIMIT, FALLBACK_PAYLOAD, BASH4LLM_AUTH_TOKEN, BASH4LLM_LOCK_TIMEOUT_*, BASH4LLM_ROTATE_HISTORY,
BASH4LLM_HISTORY_MAX_FILES, BASH4LLM_HISTORY_MAX_BYTES, BASH4LLM_HISTORY_KEEP_DAYS, ALLOWED_MODELS, MAX_MODELS,
CURL_BASE_OPTS, FORMAT, BASH4LLM_API_KEY, BASH4LLM_API_URL, BASH4LLM_PROVIDER_URL,
B64_DECODE_OPT, GROQ_API_KEY, PROVIDER_API_ENV_groq, SCRIPT_NAME, SCRIPT_VERSION, SCRIPT_DATE, SCRIPTDIR,
BASH4LLM_CORE_SCRIPT, CANONICAL_EXTRAS_DIR, LEGACY_EXTRAS_DIR, BASH4LLM_MODELS_DIR, BASH4LLM_TEMPLATES_DIR,
THREAD_DIR, HISTORY_LOCK, TMP_LOCK, BASH4LLM_LOCK_TIMEOUT_TMP, BASH4LLM_LOCK_TIMEOUT_MODELS, BASH4LLM_LOCK_TIMEOUT_HISTORY,
LAST_CHECK_LINES, BOOTSTRAP_ONLY, _engine_path, _engine_available, BASH4LLM_SESSION_ENGINE,
BASH4LLM_SESSION_TARGET_BYTES, BASH4LLM_ROOT, BASH4LLM_SKIP_NETWORK, BASH4LLM_ENFORCE_NO_NETWORK_IF_QUIET,
ALLOW_API_CALLS, BASH4LLM_LOG, BASH4LLM_IGNORE_SEC_CHECKS, BASH4LLM_SIG_HASH, BASH4LLM_REQUIRE_MANIFEST_SIG,
BASH4LLM_SUPPORTED_PROVIDER_API, BASH4LLM_PROVIDER_API_VERSION, BASH4LLM_SOURCE_ONLY, BASH4LLM_PLAT_ANDROID,
BASH4LLM_PLAT_MACOS, BASH4LLM_PLAT_WSL, BASH4LLM_PLAT_CYGWIN, BASH4LLM_PLAT_BSD, BASH4LLM_PLAT_LINUX,
BASH4LLM_EDGE_EMPTY, BASH4LLM_EDGE_REQ_ID, BASH4LLM_EDGE_FINISH_REASON, BASH4LLM_EDGE_COMPLETION_TOKENS,
PROVIDER_CLI, PROVIDER_INTERACTIVE, PROVIDER_INTERACTIVE_SELECTED, PROVIDER_MODULE_LOADED,
PROVIDER_MODULE_PATH, LOADED_PROVIDER_NAME, FINAL_MODEL, CONTENT, JSON_INPUT, MESSAGES_JSON,
BUILD_MESSAGES_FILE, BATCH_FILE, CHAT_MODE, SET_DEFAULT_MODEL, REFRESH_MODELS, LIST_MODELS,
LIST_PROVIDERS, LIST_PROVIDERS_RAW, LIST_MODELS_RAW, SHOW_CONFIG, DIAGNOSTICS, OUT_PATH, SYSTEM_PROMPT,
MAX_TOKENS, MODEL, AUTO_POLICY, SUPPORTED_PROVIDERS, PROVIDER, TURE (temperature alias),
TEMPERATURE (recommended alias), BASH4LLM_VAULT_ENABLED, BASH4LLM_REQUIRE_VAULT, _B4L_RT_CTX,
BASH4LLM_OPENSSL_ACTIVE, BASH4LLM_VAULT_PASS, BASH4LLM_DECRYPTED_VAULT_JSON, C_BOLD, C_NOBOLD,
C_UNDERLINE, C_NOUNDERLINE, BASH4LLM_KEY_MANUAL_PROMPT, DELETE_THREAD, DELETE_THREAD_ID, RENAME_THREAD,
RENAME_THREAD_ID, RENAME_TITLE, INIT_THREAD, VALIDATE_SML, VALIDATE_REGEX, SANITIZE_OUTPUT,
JSON_DIAGNOSTICS, TRANSFORMED_PAYLOAD, BASH4LLM_STAT_BIN, BASH4LLM_STAT_DIALECT, BASH4LLM_HEAD_C_BIN,
BASH4LLM_HOOK_MODULE, BASH4LLM_MAX_INPUT_BYTES, BASH4LLM_MAX_STREAM_RAW_BYTES,
BASH4LLM_ALLOW_INSECURE_LOOPBACK, LOADED_PROVIDER_DOMAIN.

Error Code Constants & Direct Alias Mappings:
- BASH4LLM_ERR_NO_API_KEY (10) / BASH4LLMERR_NO_API_KEY
- BASH4LLM_ERR_BAD_MODEL (11) / BASH4LLMERR_BAD_MODEL
- BASH4LLM_ERR_CURL_FAILED (12) / BASH4LLMERR_CURL_FAILED
- BASH4LLM_ERR_PARSE (13) / BASH4LLMERR_PARSE
- BASH4LLM_ERR_NO_PROMPT (14) / BASH4LLMERR_NO_PROMPT
- BASH4LLM_ERR_TMP (15) / BASH4LLMERR_TMP
- BASH4LLM_ERR_API (16) / BASH4LLMERR_API
- BASH4LLM_ERR_SEC (17) / BASH4LLMERR_SEC

Notes
- TURE is retained for backward compatibility; document TEMPERATURE as alias in user-facing docs.
- CURL_BASE_OPTS default: --silent --show-error --no-buffer --max-time 120.

----------------------------------------
OPERATIONAL TIPS (concise)
----------------------------------------
- To add a provider: install bash4llm.d/extras/providers/<prov>.sh implementing buildpayload_<prov> and call_api_<prov>.
- To refresh models: bash4llm --refresh-models (dispatches to refresh_models_<prov>).
- Automated test suite: run tests/smoke.sh and tests/regression_tests.sh (--test is a reserved placeholder returning rc=15).
- To launch the Python WebApp GUI: bash4llm --gui or --webapp (requires Python >= 3.10 + fastapi, uvicorn, pydantic, python-multipart; on Termux/PEP 668 activate a venv, e.g. PATH="$HOME/.venv/bin:$PATH" ./bash4llm --gui).
- To debug model selection: check bash4llm.d/config/model.<provider>, bash4llm.d/models/<provider>.txt (legacy fallback: models.txt), and MODEL env.
- Preflight checklist before release: verify perms (700/600), ensure _tmpf rejects /tmp, run static checks (--check-config), test enforce_network_policy with DRY_RUN.
- To resolve BASH4LLM_ERR_SEC (17), secure your configuration files by running: chmod 600 bash4llm.d/config/config && chmod 700 bash4llm.d

----------------------------------------
CHANGE NOTES (summary)
----------------------------------------
This document provides the reference core notes aligned to:
- bash4llm (v2.9.0.0, 2026-12-20) — hardened Core (--man/--man-it with Ed25519 verification; legacy test aliases and extras/test gatekeeper removed; --test reserved placeholder rc=15; --auth/--authentication dispatcher _dispatch_auth_cli with BASH4LLM_REQUIRE_VAULT/JSON_DIAGNOSTICS preserved in _run_clean_env and extras/auth/auth-cli.sh + oauth_sts.py), 11 P-NEUTRAL helpers, mandatory Ed25519 manifest snapshot, B4LV2 Encrypt-then-MAC Vault, hardened WebApp GUI (extras/gui-py/).
- Tested runtime: Termux aarch64 (bash 5.3.20, OpenSSL 4.1.1, lockdir); other OSes/versions remain [UNKNOWN].
All critical primitives, structures, aliases, and invariants from the SPEC are documented above.

----------------------------------------
END
DOC
