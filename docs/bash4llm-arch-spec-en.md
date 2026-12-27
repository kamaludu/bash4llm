[![Logo 320](img/bash4llm320.png "Logo bash4llm")](../README-en.md)

[![License: GPLv3](https://img.shields.io/badge/License-GPLv3-green.svg)](LICENSE) [![Latest Release](https://img.shields.io/github/v/release/kamaludu/bash4llm?sort=semver&style=flat&color=4EAA25&label=version&labelColor=2B2B2B&logo=gnu-bash&logoColor=white)](https://github.com/kamaludu/bash4llm/releases)

## Bash4LLM⁺ (Core) — Technical and Architectural Specification (`v2.9.0.0`)

- **Component:** Core `bash4llm` (`SCRIPT_NAME="bash4llm"`, `SCRIPT_VERSION="2.9.0.0"`, `SCRIPT_DATE="2026-12-20"`, `BASH4LLM_SUPPORTED_PROVIDER_API=1`)
- **License:** `GPL-3.0-or-later` — Copyright (C) 2026 Cristian Evangelisti
- **Document updated:** `2026-12-27`
- **Languages:** [🇮🇹 Italiano](bash4llm-arch-spec.md) · 🇬🇧 English
- **OS compatibility / packages / multi-platform verification reference:** [COMPATIBILITY.md](../COMPATIBILITY.md) *(not duplicated here)*
- **Scope:** this specification describes exclusively the architecture of the **`bash4llm` Core** in its actual `v2.9.0.0` code state and its **interface contracts** toward optional modules under `extras/` and `local-extras/`. The internals of `openssl-helper.sh`, `session-engine.sh`, `tui-repl.sh`, `gui-py/*`, `sml-gate.sh`, `output-sanitizer.sh`, and external providers are out of scope.

### Technical and Epistemic Qualification Legend

- **`[FACT]`** — Behavior actually implemented and read directly from the `bash4llm` `v2.9.0.0` source code.
- **`[VERIFIED]`** — Behavior exercised live on Termux (`aarch64`, `2026-12-27`): boot checks, fail-closed Ed25519/SHA-256 verification, and `--dry-run` `--version`/`--diagnostics`/`--check-config` only. Per-OS details are in `COMPATIBILITY.md`.
- **`[CONDITIONAL]`** — Code path active only under specific flags, environment variables, platform, or physical presence of optional modules.
- **`[UNKNOWN]`** — Runtime behavior not re-executed/not verified in full execution (e.g., live API, streaming, batch, threads, `flock`, other OSes).
- **`[NOT_VERIFIABLE]`** — External code or artifact not inspected in this context (e.g., internals of `session-engine.sh`, `gui-py/*`, `sml-gate.sh`, vendor providers, `Test Suite v2`).

---

### 1. Core Architectural Invariants

This section separates the Core's **binding architectural properties** from implementation details (covered in Sections 3–6).

| ID | Invariant | What It Guarantees | Status |
| :--- | :--- | :--- | :--- |
| **IA-1** | **Core Autonomy (Zero Mandatory Extras)** | The Core runs with the built-in `groq` provider without installing `extras/`. No optional module is a mandatory dependency: when absent or disabled (`BASH4LLM_VAULT_ENABLED=0`, `BASH4LLM_SESSION_ENGINE=off`, unset `BASH4LLM_HOOK_MODULE`, missing `docs/*`/`chat/*`/`gui-py/*`/`test/*`), native features remain operational (see conditional exception in § 9.1 when `openssl-helper.sh` is present but out of sync with the manifest). | `[FACT]` |
| **IA-2** | **Trust Domain Segregation** | Three distinct, non-overlapping domains: **`builtin`** (`groq` embedded in the Core), **`vendor`** (`BASH4LLM_EXTRAS_DIR`, mandatory Ed25519 + SHA-256 + `validate_path_security`), and **`local`** (`BASH4LLM_LOCAL_EXTRAS_DIR`, `validate_path_security` only, no signature). | `[FACT]` |
| **IA-3** | **Fail-Closed Security (`rc=17`)** | Any violation involving symlinks, non-regular file types, `nlink != 1`, ownership/permissions, missing/invalid Ed25519 signature, SHA-256 mismatch, disallowed URL, WSL 2 Tier-2/unknown mount, Cygwin UNC path, or unverifiable check aborts execution with `BASH4LLM_ERR_SEC=17`. | `[FACT]` |
| **IA-4** | **Zero Secrets in `argv` and Subprocess Isolation** | HTTP calls never place API keys/tokens in `argv`; external calls routed through `_run_clean_env()` enforce an environment allowlist, close FDs `3`/`8`, and remove exported functions. API keys are not exported globally into the shell environment. | `[FACT]` |
| **IA-5** | **Zero-Eval on the Core Path** | No `eval` is used in the Core, including trap restoration (`_restore_trap_no_eval()`). Hook outputs and documentation note files are parsed with allowlisted text parsers without dynamic execution. | `[FACT]` |
| **IA-6** | **Workspace Isolation and Same-Filesystem Atomicity** | No use of `/tmp` or forbidden shared directories; runtime temp files live in `RUN_TMPDIR` under `BASH4LLM_TMPDIR` (contained within `BASH4LLM_DIR`). Atomic writes create a `0600` temp file in the destination directory and apply `chmod 600` before `mv -f`. | `[FACT]` |
| **IA-7** | **Runtime Guard Immutability (Direct Execution)** | When executed directly (`${BASH_SOURCE[0]} = $0`), the Core marks critical security, mediation, filesystem, `stat`, and provider-neutral functions as `readonly -f`, plus the 3 probe variables (`BASH4LLM_STAT_BIN`, `BASH4LLM_STAT_DIALECT`, `BASH4LLM_HEAD_C_BIN`). | `[FACT]` |
| **IA-8** | **Idempotency and Zero Pollution When Sourced** | When loaded via `source`, the Core does not apply `set -euo pipefail`, `IFS`, or `umask 077`, nor overwrite `TMPDIR`; it removes its internal functions via `_cleanup_sourced_env()` (unless `BASH4LLM_SOURCE_ONLY=1` or `BOOTSTRAP_ONLY=1`). | `[FACT]` |

---

### 2. Overview, Execution Flows, and Source Map

#### 2.1 Macro-Sections and File Structure

The `bash4llm` script is organized into **5 Macro-Sections** containing **23 numbered sub-sections** (of which `PRECORE_RUN_MANIFEST` is an empty stub) plus **1 unnumbered `PROVIDER` block** (**24 blocks total**) `[FACT]`:

```text
[PRECORE_BOOT] ──> [PRECORE_RUN] ──> [PROVIDER] ──> [CORE_SETUP] ──> [CORE_PROVIDER]
  (7 sections)       (5 sections,     (1 block:      (7 sections)       (4 sections)
                     1 empty stub)    11 P-NEUTRAL
                                      + groq)
```

#### 2.2 Boot → Dispatch Flow and Exit Branches `[FACT]`

```text
Script start (bash4llm)
 │
 ├─ POSIX-safe gate: BASH_VERSION present & BASH_VERSINFO[0] >= 4 (else rc=15)
 ├─ If $0: set +x +v; set -euo pipefail; IFS=$' \t\n'
 ├─ Env sanitization (unset risky vars), ulimit -c 0, OS detection, rc codes
 ├─ Mandatory probes: printf, 30 binaries, jq --rawfile, sed -E, fold -w 64, mktemp -d, stat (nlink)
 ├─ Optional non-fatal probe: head/ghead -c (BASH4LLM_HEAD_C_BIN)
 ├─ BASH4LLM_DIR / BASH4LLM_TMPDIR validation (+ WSL 2 Tier-1) and dir creation (skip source/DRY_RUN)
 ├─ [CONDITIONAL] If BASH4LLM_VAULT_ENABLED=1 and !--install-extras and openssl-helper.sh exists:
 │      validate_path_security -> staging -> verify_module_integrity -> bash -n -> source (else rc=17)
 ├─ ensure_config_dir ($0 only; skip DRY_RUN), setup TMPDIR=$BASH4LLM_TMPDIR ($0 only)
 ├─ [CONDITIONAL] Early exits (PRECORE_BOOT_CLI_HELPERS, $0 only):
 │      --check-config | --explain-error | --print-config-dir | --print-provider-file | --print-model-file[=*]
 ├─ PRECORE_RUN: history/thread/rate-limit definitions + ensure_run_tmpdir ($0 and !SOURCE_ONLY)
 ├─ PROVIDER: defines 11 _b4l_provider_* helpers + built-in groq wrapper
 ├─ CORE_SETUP_DISPATCH_HELPERS: _lock_security_guards() ($0 only -> 54 funcs + 3 readonly vars)
 ├─ [CONDITIONAL] If sourced (BASH_SOURCE[0] != $0):
 │      SOURCE_ONLY/BOOTSTRAP_ONLY -> return 0 | else: Vault unlock (TTY) + completion -> _cleanup_sourced_env -> return 0
 ├─ CORE_SETUP_CLI_PARSE:
 │      Immediate exits -> --test (exec) | --gui/--webapp (exec) | --version | -h/--help | --man | --man-it
 │      Runtime validations + anti-conflicts (D2, B-07, ADV-3.1, D5, head -c for Mode B)
 │      [CONDITIONAL] --vault -> vault_console -> exit
 │      Anonymize THREAD_ID/DELETE/RENAME -> load_provider_module -> persist config/provider
 ├─ [CONDITIONAL] CORE_SETUP_SESSION_ENGINE: load session-engine.sh (if present and != off)
 ├─ CORE_SETUP_NORM_FLAGS: provider scan (builtin + vendor + local), --list-*-raw
 ├─ CORE_SETUP_ACTIONS: --delete-thread | --rename-thread | --list-providers | --list-models
 │                      --set-default | --install-extras[=*] | --init-thread
 └─ CORE_PROVIDER:
        --provider (interactive) -> write provider-url.groq -> validate_provider_interface
        --show-config | --diagnostics | --refresh-models | auto-refresh -> --bootstrap-only
        resolve_provider_url -> resolve_model -> stdin/JSON_INPUT -> assemble_content
        Final dispatch -> Batch | Chat (exec tui-repl.sh) | Stream (Mode A/B) | Sync
```

#### 2.3 Complete Map of Source Section Markers `[FACT]`

All markers were verified verbatim in `bash4llm`:

| Macro-Section | Exact Marker in Source | Concise Purpose |
| :--- | :--- | :--- |
| **`PRECORE_BOOT`** | `#--1<---[ SECTION: PRECORE_BOOT_SETUP_SHELL ]--->1--` | Bash `>= 4.0` gate, `set -euo pipefail` on `$0` only, unset risky vars, `ulimit -c 0`, OS detection, `BASH4LLM_ERR_*`, ANSI colors. |
| | `#--2<---[ SECTION: PRECORE_BOOT_SETUP_ENV_CMDS ]--->2--` | `printf`, 30-binary, `jq --rawfile`, `head`/`ghead -c`, `sed -E`, `fold -w 64`, `mktemp -d`, and `stat` subsystem probes. |
| | `#--3<---[ SECTION: PRECORE_BOOT_EARLY_UTILITIES ]--->3--` | Canonical paths, `safe_mkdir`, model cache, `is_truthy`, `_extract_notes_section`, logging/JSON diagnostics, CLI pre-parser, color theme. |
| | `#--4<---[ SECTION: PRECORE_BOOT_SECURITY ]--->4--` | `_restore_trap_no_eval`, `read_secure_input`, `validate_file_input`, lstat helpers, `_verify_path_no_symlinks`, `validate_path_security`, `_safe_copy_regular_file`, `_run_clean_env`, `_resolve_openssl_bin`, `verify_module_integrity`, `_verify_manifest_signature`, `ensure_api_key_for_provider`, `enforce_network_policy`. |
| | `#--5<---[ SECTION: PRECORE_BOOT_DIR_PATH ]--->5--` | Forbidden roots, `_get_mount_info`, WSL 2/Cygwin policies, managed dir validation/creation, conditional `openssl-helper.sh` load, provider URL validation/resolution. |
| | `#--6<---[ SECTION: PRECORE_BOOT_STORAGE_LOCKS ]--->6--` | Portable Base64, `file_size`, `stage_b64`, `lock_exec` + `lockdir` stale recovery, `atomic_write`, `extract_text_from_resp`, `ensure_run_tmpdir`, `EXIT`/`INT`/`TERM` cleanup, `ui_state_write`, `--check-config`, `--explain-error`. |
| | `#--7<---[ SECTION: PRECORE_BOOT_CLI_HELPERS ]--->7--` | Early exits `--check-config`/`--explain-error`/`--print-*`, lock constants, `_resolve_provider_module_path`, `load_provider_module`, `_detect_base64_opts`, `_file_mtime`. |
| **`PRECORE_RUN`** | `#--1<---[ SECTION: PRECORE_RUN_HISTORY ]--->1--` | `save_to_history()` and `rotate_history()` (`O(N)` by age, bytes, and file count). |
| | `#--2<---[ SECTION: PRECORE_RUN_MANIFEST ]--->2--` | **Empty stub** (comment noting removal of `manifest_create`/`add_part`/`read`). |
| | `#--3<---[ SECTION: PRECORE_RUN_UTIL_HELPERS ]--->3--` | `anonymize_thread_id`, `_is_valid_b64_rfc4648`, `execute_isolated_hook`, `_get_file_signature*`, `check_local_rate_limit`, `_tmpf`. |
| | `#--4<---[ SECTION: PRECORE_RUN_THREAD_ENGINE ]--->4--` | ID validation, command sanitization, NDJSON thread CRUD, `ui_state` metadata/index, thread concurrency lock, TTL cache. |
| | `#--5<---[ SECTION: PRECORE_RUN_RUNTIME_GLOBALS ]--->5--` | Global defaults, `CURL_BASE_OPTS`, `ensure_run_tmpdir` (`$0`), `_normalize_bool_env`, `_validate_runtime_params`, `_exec_curl_secure`. |
| **`PROVIDER`** | `## SECTION: PROVIDER - BEGIN` ... `END` *(no sub-markers)* | 11 shared `P-NEUTRAL` helpers (`_b4l_provider_*`) + built-in `groq` provider. |
| **`CORE_SETUP`** | `#--1<---[ SECTION: CORE_SETUP_DISPATCH_HELPERS ]--->1--` | Provider interface validation and dispatch, `_with_scoped_provider_key_export`, `_lock_security_guards()`. |
| | `#--2<---[ SECTION: CORE_SETUP_API_CALL ]--->2--` | `resolve_model`, `dry-run` sandbox (`build_payload_from_vars`), `call_api_once`, `call_api_streaming`, `_sanitize_ecma48_utf8`, `_validate_sml_file`, `finalize_and_output`, `perform_request_once`. |
| | `#--3<---[ SECTION: CORE_SETUP_INPUT_HELPERS ]--->3--` | `-f` file collection, model filtering, local config/whitelist, env `THREAD_ID` anonymization, `_display_manual_cli`, `source` guard + `_cleanup_sourced_env`. |
| | `#--4<---[ SECTION: CORE_SETUP_CLI_PARSE ]--->4--` | CLI option loop (incl. `--test`, `--gui`, `--version`, `--help`, `--man*` exits), `_check_stream_output_conflict`, anti-conflict rules, `--vault`, provider load/persist. |
| | `#--5<---[ SECTION: CORE_SETUP_SESSION_ENGINE ]--->5--` | Conditional loading, staging verification, and activation of `extras/session/session-engine.sh`. |
| | `#--6<---[ SECTION: CORE_SETUP_NORM_FLAGS ]--->6--` | `ALLOW_API_CALLS` gate, `SUPPORTED_PROVIDERS` scan, `--list-providers-raw`, `--list-models-raw`. |
| | `#--7<---[ SECTION: CORE_SETUP_ACTIONS ]--->7--` | `--delete-thread`, `--rename-thread`, `--list-providers`, `--list-models`, `--set-default`, `--install-extras`, `--init-thread`. |
| **`CORE_PROVIDER`** | `#--1<---[ SECTION: CORE_PROVIDER_PRO_LOAD ]--->1--` | Interactive provider selection, `config/provider-url.groq` creation if missing, final provider interface verification. |
| | `#--2<---[ SECTION: CORE_PROVIDER_SHOW ]--->2--` | Config/whitelist reload, `--show-config`, `--diagnostics`. |
| | `#--3<---[ SECTION: CORE_PROVIDER_PROMPT_ASSEMBLY ]--->3--` | `--refresh-models`, auto-refresh, `--bootstrap-only`, URL/model resolution, `stdin`/`--json-input` reading, `assemble_content()`, empty-prompt check (`rc=14`). |
| | `#--4<---[ SECTION: CORE_PROVIDER_PIPELINE_EXEC ]--->4--` | Batch helpers (`_batch_exit_rank`, `_batch_update_max_rc`, `_batch_log_error`), `_save_thread_turn`, Batch / Chat / Stream / Sync branches. |

See also: [graph-DFD-en.md](graph-DFD-en.md) (Data Flow Diagram and Flow Analysis)

---

### 3. Isolation Mechanisms and Defensive Barriers

This section describes *how* the Core enforces the invariants in Section 1, organized by **barrier** `[FACT]`.

```text
  [Untrusted Env/CLI] ──> unset + _validate_runtime_params + anti-conflicts
  [External Modules]  ──> _verify_path_no_symlinks -> validate_path_security
                            -> _safe_copy_regular_file (staging)
                            -> .mf-snap (manifest + .sig + .pub) -> Ed25519 + SHA-256
                            -> bash -n -> subshell (_strip_secret_vars, FDs 3/8 closed)
                            -> comm whitelist (provider) / key=value parser (hook)
  [Outbound HTTP]     ──> _validate_provider_url -> hdr_file (0600, -H @file)
                            -> _run_clean_env (env allowlist, FDs 3/8 closed) -> curl -q
  [LLM Output]        ──> _sanitize_ecma48_utf8 -> _validate_sml_file / grep -E -> stdout / atomic_write
```

#### 3.1 Environment, File Descriptor, and Secret Isolation
- **Startup scrubbing:** unsets `BASH_ENV`, `ENV`, `CDPATH`, `GLOBIGNORE`, `BASH4LLM_AUTH_TOKEN`, `PS4`, `BASH_XTRACEFD`, `BASH_LOADABLES_PATH`, and sets `ulimit -c 0`.
- **Protected names (`_is_protected_env_name`):** prevents `PROVIDER_API_ENV_<prov>` or `_strip_secret_vars` from targeting system/runtime variables (`PATH`, `HOME`, `IFS`, `PWD`, `TMPDIR`, `BASH_*`, `LD_*`, `DYLD_*`, `BASH4LLM_DIR`/`TMPDIR`/`EXTRAS_DIR`/`API_KEY`/`API_URL`/`PROVIDER_URL`/`DECRYPTED_VAULT_JSON`/`VAULT_PASS`, `PROVIDER`, `MODEL`, etc.). Invalid or protected name → `rc=17`.
- **Secret scrubbing (`_strip_secret_vars`):** inside isolated subshells (providers, hooks, `dry-run` sandbox), unsets variables matching sensitive patterns (`*_KEY*`, `*_TOKEN*`, `*_SECRET*`, `*_PASS*`, `*_PWD*`, `*_CRED*`, `*_AUTH*`, `*_API_KEY*`, `*ACCESS_KEY*`, `GROQ_*`, `_B4L_RT_CTX`, `BASH4LLM_DECRYPTED_VAULT_JSON`) plus the variable referenced by `PROVIDER_API_ENV_*`.
- **Clean execution (`_run_clean_env`):** removes all exported functions (`declare -Fx`), filters environment variables via a closed allowlist (preserves `PATH`, `HOME`, `TMPDIR`, locale, proxy vars, `SSL_CERT_*`/`CURL_CA_BUNDLE`, `BASH4LLM_DIR`/`TMPDIR`/`RUN_TMPDIR`/`EXTRAS_DIR`/`CONFIG_DIR`/`MODELS_DIR`/`HISTORY_DIR`, `BASH4LLM_PLAT_*`, `DEBUG`/`QUIET`/`DRY_RUN`), closes descriptors `3` and `8` (`3>&- 3<&- 8>&-`), resets `IFS=$' \t\n'`, and forces `TMPDIR="$BASH4LLM_TMPDIR"` (`rc=15` if `TMPDIR` is `readonly`).
- **Scoped key exposure (`_with_scoped_provider_key_export`):** temporarily exports the provider's key variable (and `GROQ_API_KEY` when `prov=groq`) solely around the provider driver call, then immediately removes the export with `export -n`.
- **Log redaction (`_redact_payload_summary`):** when `DEBUG=1`, summarizes JSON payloads without printing `content` or `model` values matching secret prefixes (`gsk_`, `sk-`, `hf_`, `AIza`, `Bearer`).

#### 3.2 HTTP Transport and TTY Input Isolation
- **URL validation (`_validate_provider_url`):** rejects whitespace, control chars, backslashes, userinfo/`%` in authority, and ports `> 65535`. Permits `https://`; permits `http://` **only** to loopback (`127.0.0.1`, `[::1]`, `localhost`) when `BASH4LLM_ALLOW_INSECURE_LOOPBACK` is truthy.
- **Single HTTP channel (`_exec_curl_secure`):**
  - rejects `api_key` containing control chars (`rc=17`);
  - writes headers to `curl_hdr.XXXXXX` (`0600`) inside `RUN_TMPDIR`/`BASH4LLM_TMPDIR` and passes them via `-H @"$hdr_file"` (recognizes `authorization:`, `x-api-key:`, `api-key:`, `x-goog-api-key:` prefixes; otherwise uses `Authorization: Bearer`);
  - enforces `curl -q` as `argv[1]`, `--max-redirs 0 --proto "$proto_opt" --proto-redir '=https' -- "$url"` **after** any caller-supplied extra options;
  - executes via `_run_clean_env` with `< /dev/null` and deletes `hdr_file` immediately (and on exit via `cleanup_run_tmp_on_exit`).
- **Secret TTY input (`read_secure_input`):** disables echo on `/dev/tty` via `stty -echo` **before** displaying the prompt (`rc=15` if `stty` is missing or fails); input is always blind (the 4th parameter `_allow_verify` is ignored); restores `stty` and original `INT`/`TERM` traps via `_restore_trap_no_eval()`. The 5th parameter `_preserve_ws` controls leading/trailing whitespace trimming (always rejects embedded `\r` and empty/whitespace-only input when `1`).

#### 3.3 Filesystem, Path, and Mount Isolation
- **Forbidden temp roots (`_is_forbidden_tmp_root`):** rejects `/`, `/tmp`, `/var/tmp`, `/dev/shm`, `/private/tmp`, `/private/var/tmp`, `/data/local/tmp`, `$PREFIX/tmp` (and subdirectories) for `BASH4LLM_DIR`, `BASH4LLM_TMPDIR`, and the `--install-extras` destination. `BASH4LLM_TMPDIR` must reside strictly inside `BASH4LLM_DIR` (`rc=17`).
- **Segment-by-segment symlink validation (`_verify_path_no_symlinks`):** finite-state machine using `lstat` (`BASH4LLM_STAT_BIN`) without dereferencing. On Cygwin, rejects UNC paths `^//[^/]` (`UNC_DISALLOWED`). On macOS, permits `/var` exclusively when all 5 conditions of `_is_allowed_system_symlink()` pass (exact `readlink` target `private/var` or `/private/var`, link owned by UID `0`, non-symlink target directory owned by UID `0`). Returns `0` (OK), `2` (pure `ENOENT` when `allow_nonexistent=0`), or `1` (valid/dangling symlink, `EACCES`, `EIO`, `ENOTDIR`, `ELOOP`, `..` after missing component, `TOCTOU_STATE_CHANGE`, or unverifiable error), storing details in `_B4L_PATH_ERR_REASON`.
- **POSIX policy on files and parent directories (`validate_path_security`):** enforces numeric owner equal to `id -u`, no `00022` write bits (even when sticky bit `01000` is set on the parent directory), no SUID/SGID on files, no SUID or group-writable SGID on parent directories, no sticky bit on regular files, and **`nlink == 1` on regular files**. **`BASH4LLM_IGNORE_SEC_CHECKS` is intentionally ignored.**
- **Per-mount scoping (`_get_mount_info`):** parses `/proc/mounts` using Longest Prefix Match with deterministic octal unescaping (`\040`, `\011`, `\012`, `\134`), reconstructing options containing embedded spaces (e.g., `aname=drvfs;path=...` with `NF > 6`):
  - **WSL 2 (`_enforce_wsl_tier1_dir`):** allows only `ext4` and `tmpfs` (`tier1`) for all managed directories; blocks `drvfs`, `9p`, `virtiofs` (`tier2`), and `unknown` (`rc=17`). `_should_ignore_sec_for_path()` de-escalates to `WARN` only for `tier2` paths without `metadata`.
  - **Cygwin:** `acl` enforces blocking checks; `noacl` and `fat`/`fat16`/`fat32`/`vfat`/`exfat`/`msdos` filesystems de-escalate owner/write-bit/nlink checks to `WARN`.

#### 3.4 Cryptographic Integrity, Staging, and `extras/` Installation
- **Safe copy (`_safe_copy_regular_file`):** replaces `cp -f -P` (which dereferences symlinks on OpenBSD without `-R`) by validating source and destination via `_verify_path_no_symlinks`, copying bytes only via `cat` into a `0600` temp file on the same filesystem, and running `chmod 600` before `mv -f`.
- **`vendor` module verification (`verify_module_integrity`):**
  1. rejects symlinks and runs `validate_path_security` on the file;
  2. for the `local` domain, returns `0`; for the `vendor` domain, validates `manifest.sha256`, `.sig`, and `official-ed25519.pub` via `validate_path_security`;
  3. copies the 3 metadata files into a `.mf-snap.XXXXXX` snapshot directory (`0700`) under `BASH4LLM_TMPDIR`;
  4. runs `_verify_manifest_signature()` **mandatorily** (`rc=17` if signature or key is missing/fails): prefers OpenSSL with `pkeyutl -rawin` via `_resolve_openssl_bin "ed25519"`, falls back to `ssh-keygen -Y verify -I "bash4llm-manifest" -n "file"` **only** when signature/key use `SSHSIG` format;
  5. looks up a **unique** SHA-256 entry for the relative path (rejects missing/duplicated/malformed entries) and compares against `_core_sha256()`.
- **Atomic installation (`--install-extras`):** enforces destination strictly inside `BASH4LLM_DIR` (Policy 5A) with no collisions against managed directories; stages into `.extras-stage.XXXXXX` inside the destination parent; rejects symlinks/special files/control chars/backslashes; verifies Ed25519 signature, manifest syntax, SHA-256 digests, and a *closed allowlist* (no unlisted extra files); applies `0700` to directories, `0600` to files, and `0700` to `security/output-sanitizer.sh`, `chat/tui-repl.sh`, `gui-py/gui-py.sh`, and `test/*.sh` when present; commits atomically via `.extras-bak.XXXXXX` with automatic rollback on failure.

#### 3.5 Zero-Eval, Provider/Hook Isolation, and `dry-run` Sandbox
- **Trap restoration (`_restore_trap_no_eval`):** parses `trap -p` output using pure parameter expansion, without `eval`.
- **Isolated provider loading (`load_provider_module`):** `_provider_env_snapshot()` → source validation (`-L`, `-f`, `-r`, `validate_path_security`) → staging copy → `verify_module_integrity` → `bash -n` → isolated subshell (`exec 3>&- 3<&- 8>&-`, `_strip_secret_vars`, unset 8 functions, `. "$staged_file"`, diff via `comm -13`, verify `buildpayload_<p>` and `call_api_<p>`, check `BASH4LLM_PROVIDER_API_VERSION <= 1`, whitelist-export up to 8 functions via `declare -f`) → source `$dump_file` (temporarily toggling `set +u` if active) → write `ui_state/provider_capabilities.json` → `_provider_env_restore()`.
- **Hook sandbox (`execute_isolated_hook`):** enabled only explicitly via `BASH4LLM_HOOK_MODULE`; checks path and integrity on a staging copy, executes in a clean subshell, and parses stdout through a `KEY=VALUE` allowlist (only `BASH4LLM_RATE_LIMIT`, `FALLBACK_PAYLOAD`, `TRANSFORMED_PAYLOAD`, with strict RFC 4648 Base64 validation).
- **`dry-run` sandbox (`build_payload_from_vars`):** when `DRY_RUN=1`, creates a `dr_bp.XXXXXX` sandbox directory in `RUN_TMPDIR` (copying `config/` without `*vault*`/`*.enc`/`*.dat`/`*.key`/`*.pem` files and `models/` without symlinks), calls `buildpayload_<p>` in a clean subshell with paths redirected into the sandbox, and validates `PAYLOAD` (path containment) and `MODEL` (regex allowlist) upon return (`rc=15` if `TMPDIR` is `readonly`).

#### 3.6 Runtime Immutability, Atomicity, and Locking
- **Read-only guards (`_lock_security_guards`):** executed on direct execution (`$0`) only; marks **54 functions** `readonly -f` (security, mediation, filesystem, `stat`, `head -c`, mount, OpenSSL, Base64, safe copy, and all 11 `_b4l_provider_*` helpers) and marks the 3 variables `BASH4LLM_STAT_BIN`, `BASH4LLM_STAT_DIALECT`, and `BASH4LLM_HEAD_C_BIN` `readonly`.
- **Atomic write (`atomic_write`):** checks symlink absence, creates `.b4l-atomic.XXXXXX` in the destination directory (or `BASH4LLM_TMPDIR` fallback), writes payload, runs `chmod 600`, re-checks destination, and moves with `mv -f` under `lock_exec`.
- **Dual locking (`lock_exec` and `acquire_thread_lock`):**
  - **Linux / WSL 2 / Cygwin (when `flock` is in `PATH`):** `flock -x -w "$timeout"` on FD `200` (`lock_exec`) or `flock -x -n` on FD `8` (`acquire_thread_lock`).
  - **Termux/Android, macOS, BSD (or when `flock` is absent):** atomic lock directory `<lockfile>.lockdir` (`mkdir` with `umask 077`, `owner.ts`, `owner.pid`). `_lockdir_try_recover_stale()` recovers orphaned locks (dead PID or timestamp older than `15` s) using `dev|ino` signature and pre-/post-`mv` checks before removal.

#### 3.7 Deterministic I/O Validation and Size Limits
- **Text input (`validate_file_input`):** checks existence/readability (`rc=2`), non-empty (`rc=3`), and via `LC_ALL=C tr` + `LC_ALL=C awk` rejects (`rc=4`) NUL bytes, non-text control chars (allows only `\t`, `\r`, `\n`, `0x20–0x7E`), malformed/overlong/surrogate UTF-8, C1 controls, and Bidi controls (`U+061C`, `U+200E–200F`, `U+202A–202E`, `U+2066–2069`).
- **Native sanitizer (`_sanitize_ecma48_utf8`):** AWK state machine stripping ECMA-48 (CSI/OSC/DCS/SOS/PM/APC/ESC), C1, and Bidi sequences while retaining only tab, LF, CR, printable ASCII, and valid UTF-8; `--sse-b64lines` mode additionally enforces strict Base64 decoding and strict UTF-8 validation.
- **Native SML v2.0 validator (`_validate_sml_file`):** verifies byte count is unchanged by sanitization, rejects standalone trailing or mid-line `\r` (normalizes CRLF only), and runs an AWK state machine (`s = 0..9`) over **1 header line `SML_VERSION: 2.0` + 4 mandatory non-empty delimited sections** (`LISTEN_SUMMARY`, `CONVERSATION_OUTCOME`, `PROPOSED_TRANSITION`, `EVIDENCE_TYPE`).

---

### 4. Profiles of the 5 Macro-Sections

#### 4.1 `PRECORE_BOOT` (7 sections)
- **Purpose:** establish a safe Bash environment, verify minimum system capabilities, initialize security/I/O/lock primitives, and handle early diagnostic CLI exits.
- **Key state:** sets `SCRIPT_*`, `BASH4LLM_SUPPORTED_PROVIDER_API`, `BASH4LLM_PLAT_*`, `BASH4LLM_ERR_*`, `BASH4LLM_STAT_BIN`/`DIALECT`, `BASH4LLM_HEAD_C_BIN`, `BASH4LLM_DIR`/`TMPDIR`/`CONFIG_DIR`/`MODELS_DIR`/`TEMPLATES_DIR`/`HISTORY_DIR`/`RUN_DIR`/`LOCKS_DIR`/`RATES_DIR`/`EXTRAS_DIR`/`LOCAL_EXTRAS_DIR`, `PROVIDERS_DIR`, `LOCAL_PROVIDERS_DIR`, `MODELS_FILE`, `PROVIDER_FILE`, `THREAD_DIR`, `B64_DECODE_OPT`, `BASH4LLM_OPENSSL_ACTIVE`.
- **Functions grouped by role:**
  - *Bootstrap and probes:* `_b4l_boot_fatal`, `_b4l_validate_boot_probe_dir`, `_probe_mktemp_dir`, `_normalize_octal_mode`, `_probe_stat_candidate`, `_init_stat_subsystem`, `_probe_head_c_candidate`, `_init_head_subsystem`, `_has_head_c_bin`.
  - *Paths, config, and logging:* `resolve_script_dir`, `safe_mkdir`, `canonical_*`, `sync_models_file_path`, `_normalize_model_name`, `_extract_notes_section`, `emit_json_diagnostics`, `_log_append`, `log_*`, `dbg`.
  - *Security and cryptography:* `_restore_trap_no_eval`, `read_secure_input`, `validate_file_input`, `_get_mode_octal`/`_get_perm_string`/`_get_owner_uid`/`_get_nlink`, `_is_allowed_system_symlink`, `_verify_path_no_symlinks`, `validate_path_security`, `_safe_copy_regular_file`, `_check_config_file_safe`, `_is_protected_env_name`, `_resolve_provider_api_env_var`, `_strip_secret_vars`, `_run_clean_env`, `_resolve_openssl_bin`, `_core_sha256`, `verify_module_integrity`, `_verify_manifest_signature`, `ensure_api_key_for_provider`, `enforce_network_policy`.
  - *Mounts, directories, and URLs:* `_is_forbidden_tmp_root`, `_resolve_path_no_dotdot`, `_get_mount_info`, `_classify_wsl_fstype`, `_enforce_wsl_tier1_dir`, `_should_ignore_sec_for_path`, `ensure_config_dir`, `write_provider_url_if_missing`, `_validate_provider_url`, `resolve_provider_url`.
  - *Storage, locks, and early diagnostics:* `b64encode`/`b64decode`, `file_size`/`_file_mtime`, `stage_b64`, `_lockdir_try_recover_stale`, `lock_exec`, `atomic_write`, `extract_text_from_resp`, `ensure_run_tmpdir`, `cleanup_run_tmp_on_exit`, `ui_state_write`, `run_static_config_check`, `explain_error_code`, `_resolve_provider_module_path`, `load_provider_module`.
- **Primary exit codes:** `0`, `1` (`--explain-error` missing doc), `2` (invalid arguments), `10` (missing API key), `15` (bootstrap/probes/tmp/`readonly TMPDIR`), `17` (security/integrity/WSL/UNC), `124` (`LOCKTIMEOUT`).

#### 4.2 `PRECORE_RUN` (5 sections, including 1 empty stub)
- **Purpose:** handle history persistence, thread anonymization, isolated hooks, rate limiting, NDJSON/cache thread engine, runtime parameter validation, and unified HTTP transport.
- **Key state:** reads/updates `SAFE_THREAD_ID`, `RUN_TMPDIR`/`PAYLOAD`/`RESP`/`ERRF`, `BASH4LLM_RATE_LIMIT`, `FALLBACK_PAYLOAD`, `TRANSFORMED_PAYLOAD`, `CURL_BASE_OPTS`, `THREAD_CACHE_DIR`, `BASH4LLM_ROTATE_HISTORY`.
- **Functions grouped by role:**
  - *History:* `save_to_history()`, `rotate_history()` (age/byte/count cleanup restricted to `*-b4l-output-*.txt`).
  - *Anonymization, signatures, and rate limiting:* `anonymize_thread_id()` (SHA-256 only, fail-closed `rc=17`), `execute_isolated_hook()`, `_get_file_signature_tuple()`/`_get_file_signature()` (`lstat` tuple + SHA-256 when `BASH4LLM_SIG_HASH != 0`), `check_local_rate_limit()` (requires `--thread`, `30` s window under `rate-<tid>.lock`), `_tmpf()` (strictly confined to `BASH4LLM_TMPDIR`/`BASH4LLM_DIR`).
  - *Thread engine and cache:* `thread_validate_id()`, `thread_sanitize_cmd()`, `_thread_state_write_unlocked()`, `_thread_meta_upsert_locked()`, `_thread_meta_and_index_locked()`, `_update_thread_index()`, `thread_delete_core()`, `thread_rename_core()`, `acquire_thread_lock()`/`release_thread_lock()`, `thread_read_window()` (`tail -n` + crash-resilient `jq -s -R`), `thread_append()` (dedup marker `thread-msg-<id>.lockdir` + idempotent append), `_thread_hash()` (`sha256sum` → `openssl` → `shasum -a 256` → `base64 <= 112`), `thread_cache_get()`/`thread_cache_set()`/`thread_cache_invalidate()`.
  - *Runtime and network:* `_normalize_bool_env()`, `_validate_runtime_params()`, `_exec_curl_secure()`.
- **Primary exit codes:** `12` (`CURL`), `13` (`PARSE`/`B64DECODE` hook), `15` (tmp/lock/rate-limit missing thread/invalid params/`readonly TMPDIR`), `16` (`API`), `17` (security/rate-limit exceeded/missing SHA-256).

#### 4.3 `PROVIDER` (1 block: `P-NEUTRAL` + built-in `groq`)
- **Purpose:** provide a reusable shared library for provider drivers (API v1) and implement built-in `groq` as a thin adapter.
- **The 11 shared `P-NEUTRAL` helpers (`readonly -f`):**
  1. `_b4l_provider_resolve_key` — resolves key via `PROVIDER_API_ENV_<prov>` or `<PROV>_API_KEY` (never `BASH4LLM_API_KEY`; `rc=10`/`17`).
  2. `_b4l_provider_collect_messages` — collects/validates `messages` from `JSON_INPUT`, `MESSAGES_JSON`, `BUILD_MESSAGES_FILE`, `CONTENT`, `SYSTEM_PROMPT`; rejects top-level `api_key` (`rc=17`); uses `--rawfile` for large strings.
  3. `_b4l_provider_finalize_payload` — validates JSON, performs optional Base64 staging (`stage_b64`), exports `PAYLOAD`.
  4. `_b4l_provider_build_payload_openai` — builds OpenAI-compatible payload `{model, stream, temperature, max_tokens, messages}`.
  5. `_b4l_provider_call_sync` — POST via `_exec_curl_secure`, decodes `.b64`, applies optional `jq` filter on HTTP `2xx`, atomically writes `RESP`.
  6. `_b4l_provider_call_streaming` — dual **Mode A / Mode B** SSE engine driven by 5 parametric `jq` filters (see § 5.2).
  7. `_b4l_provider_call_streaming_openai` — OpenAI-compatible SSE wrapper over `_b4l_provider_call_streaming`.
  8. `_b4l_provider_fetch_json` — authenticated GET expecting HTTP `2xx` and valid JSON.
  9. `_b4l_provider_save_models` — atomic Base64 staging + write under `MODELS_LOCK`.
  10. `_b4l_provider_validate_key` — diagnostic GET (`--max-time 10`); `rc`: `0` (`HTTP 200`), `1` (other HTTP/arg), `12` (network policy blocked), `17` (security), `28` (`curl` error).
  11. `_b4l_provider_auto_select_model` — picks first supported model from `config/model.<prov>` or `MODELS_FILE`.
- **Built-in `groq` provider:** defines `buildpayload_groq`, `call_api_groq`, `call_api_streaming_groq`, `refresh_models_groq` (via `/openai/v1/models?limit=$MAX_MODELS`), `validate_model_groq`, `validate_key_groq`, `auto_select_model_groq` (plus `_locked_refresh_models_from_b64`). Requires no external file.

#### 4.4 `CORE_SETUP` (7 sections)
- **Purpose:** dispatch provider calls, lock security guards, execute HTTP/validation/output logic, handle `source` mode, parse the 70 CLI options/aliases (+ 3 `=val` forms), optionally load the Session Engine, and run short CLI actions / `--install-extras`.
- **Functions grouped by role:**
  - *Dispatch and guards:* `validate_provider_interface()`, `call_provider()`, `_with_scoped_provider_key_export()`, `validate_provider_key_dispatch()`, `refresh_models_dispatch()`, `validate_model_dispatch()`, `auto_select_model_dispatch()`, `_lock_security_guards()`.
  - *Execution and validation:* `resolve_model()`, `_copy_dir_no_symlinks_no_secrets()`, `build_payload_from_vars()`, `call_api_once()`, `call_api_streaming()`, `extract_api_error()`, `detect_empty_edge_case()`, `_sanitize_ecma48_utf8()`, `_validate_sml_file()`, `_b64lines_decode()`, `_validate_response_syntax_file()`, `finalize_and_output()`, `perform_request_once()`.
  - *Input, config, and manuals:* `collect_input_from_files()`, `expand_args_to_content()`, `is_supported_model()`, `list_models_cli()`, `validate_model_core()`, `load_local_config()`, `load_whitelist()`, `_display_manual_cli()`, `_cleanup_sourced_env()`.
  - *CLI anti-conflict:* `_check_stream_output_conflict()` (re-checked after `load_local_config()` in `CORE_PROVIDER`).
- **Primary exit codes:** `0`, `1` (`--vault` without OpenSSL, empty `--list-providers-raw`), `2` (missing `--list-models-raw` file), `11` (`BAD_MODEL`), `12` (`CURL`), `13` (`PARSE`/`SYNTAX_VAL`), `15` (CLI conflicts, file/tmp, Mode B without `head -c`), `16` (`API`), `17` (integrity/security), `130` (`INT`).

#### 4.5 `CORE_PROVIDER` (4 sections)
- **Purpose:** finalize provider/model selection, handle `--show-config`/`--diagnostics`/`--refresh-models`, assemble prompts from all sources, and dispatch the execution pipeline.
- **Key state:** `FINAL_MODEL`, `MODEL`, `PROVIDER_INTERACTIVE_SELECTED`, `STDIN_CONTENT`, `CONTENT`, `BUILD_MESSAGES_FILE`, `_B4L_LAST_HTTP_CODE`.
- **Functions:** `assemble_content()`, `_batch_exit_rank()`, `_batch_update_max_rc()`, `_batch_log_error()`, `_save_thread_turn()`.
- **Primary exit codes:** `0`, `10` (`NO_API_KEY`), `11` (`BAD_MODEL`), `12` (`CURL`), `13` (`PARSE`), `14` (`NO_PROMPT`), `15` (tmp/thread/batch), `16` (`API`), `17` (security), `130` (`INT`).

---

### 5. Data Pipeline, Streaming, Threads, Batch, and Exit Codes

#### 5.1 Precedence and Request Assembly `[FACT]`

- **Configuration precedence:** CLI (`*_CLI_SET=1`) > environment variables > `config/config` > Core defaults.
- **Provider URL precedence (`resolve_provider_url`):** `BASH4LLM_API_URL` > `BASH4LLM_PROVIDER_URL` > `config/provider-url.<prov>` (1st line, `validate_path_security`) > hardcoded default `https://api.groq.com/openai/v1/chat/completions` (`groq` only).
- **Model precedence (`resolve_model`):** `-m`/`--model` > `config/model.<prov>` > `auto_select_model_dispatch` > `MODELS_FILE` (up to `MAX_MODELS`, with read fallback to `models/models.txt` when `<prov>.txt` is missing/empty and non-symlink) > `config/config` (`MODEL=`) > `ALLOWED_MODELS`.
- **Input source precedence (`assemble_content`):** pre-set `CONTENT` > `JSON_INPUT` (rejects top-level `api_key`, `rc=17`) > `--template <name>` (expands `{{CONTENT}}` from `-f` / `stdin` / positionals, capped at `BASH4LLM_MAX_INPUT_BYTES`) > `-f` (+ positionals) > `stdin` (+ positionals) > positionals. Positional arguments are **never** interpreted as file paths.
- **Fail-closed CLI conflicts (`rc=15`):**
  - `--stream` + `--json` or `--pretty` (from CLI, env, or `config/config` `FORMAT=`).
  - `--json-input` / `JSON_INPUT` + `--thread` / `THREAD_ID`.
  - `--json-input` / `JSON_INPUT` + `--batch` / `BATCH_FILE`.
  - `--dry-run` + `--validate-sml`, `--validate-regex`, persistent commands (`--set-default`, `--init-thread`, `--delete-thread`, `--rename-thread`, `--install-extras`), `--vault`, interactive `--provider`, or `--provider` without a prompt.
  - `--stream` + `--validate-sml`/`--validate-regex` without `head -c` / `ghead -c`.

#### 5.2 Dual Streaming: Mode A vs. Mode B `[FACT]`

```text
Mode A (default with --stream, no --validate-*):
  curl SSE -> AWK raw tee (20 MiB cap -> resp_raw, rc=15 if exceeded)
           -> [SANITIZE_OUTPUT=1] jq @base64 -> _sanitize_ecma48_utf8 --sse-b64lines -> stdout
           -> [SANITIZE_OUTPUT=0] jq -j raw delta -> stdout
           -> (after stream ends) HTTP check + SSE error scan -> synthesize RESP + last_api.json

Mode B (--stream + --validate-sml | --validate-regex; requires head/ghead -c):
  curl SSE -> jq (emits "E <b64>" / "C <b64>") -> AWK demux (err_flag)
           -> [SANITIZE_OUTPUT=1] _sanitize_ecma48_utf8 --sse-b64lines | [0] _b64lines_decode
           -> head/ghead -c (10 MiB + 1) -> stream_buf
           -> check cap (<= 10 MiB) + HTTP 2xx + !err_flag
           -> _validate_response_syntax_file(stream_buf) (else rc=13, NO output emitted)
           -> synthesize RESP -> cat stream_buf -> stdout + last_api.json
```

#### 5.3 Threads, Cache, and Batch `[FACT]`
- **Thread ID:** validated against `^[A-Za-z0-9._-]{1,128}$` (no `.`, `..`, CR/LF), then anonymized into `SAFE_THREAD_ID` via SHA-256 (idempotent if already 64 hex chars). No MD5 fallback: missing SHA-256 tool → `rc=17`.
- **Append and window:** `thread_append()` creates an atomic marker `thread-msg-<id>.lockdir` in `RUN_TMPDIR` + `lock_exec` on `<tid>.ndjson.lock`, then updates metadata/index (`ui_state/threads/`). `thread_read_window()` reads the last `n` lines (default `10`, warns if `> 20`) via `tail -n` and parses with crash-resilient `jq -s -R`.
- **Thread cache (`thread_cache_*`):** files `config/thread_cache/<tid>@<hash>.cache` (1st line = expiration epoch, default TTL `300` s). `_thread_hash()` searches `sha256sum` → `openssl` → `shasum -a 256` → `base64` (`<= 112` chars, `/`→`_`, `+`→`-`, fail-closed if longer).
- **Batch (`--batch`):** verifies symlink/binary safety on the batch file, skips blank and `#` lines, clears `FALLBACK_PAYLOAD`/`TRANSFORMED_PAYLOAD`/`RESP`/`ERRF` per item, continues on per-item errors (stops immediately only on `130`), logs failures to `history/batch-errors.log` (JSONL under `HISTORY_LOCK`, skipped under `DRY_RUN=1`), and exits with the highest-ranked code according to `_batch_exit_rank()`:
  `17 (9) > 15 (8) > 10 (7) > 11 (6) > 16 (5) > 12 (4) > 13 (3) > 14 (2) > others (1) > 0 (0)`.

#### 5.4 Exit Codes Table and JSON Diagnostics `[FACT]`

| Code | Constant / Meaning | Example Triggers |
| :---: | :--- | :--- |
| `0` | Success | Completed run, `--version`, `--help` (even if `help.txt` is missing), `--check-config` (without sec errors). |
| `1` | Generic error | `--explain-error` without `core-notes.sh`, `--vault` with OpenSSL inactive, empty `--list-providers-raw`. |
| `2` | `USAGE` / arguments | `--explain-error` / `--print-model-file` invalid argument, `--list-models-raw` without models file. |
| `10` | `BASH4LLM_ERR_NO_API_KEY` | Missing API key in non-interactive mode or aborted interactive prompt. |
| `11` | `BASH4LLM_ERR_BAD_MODEL` | No selectable model, model not in whitelist, or non-text model (`image`, `audio`, `embed`, etc.). |
| `12` | `BASH4LLM_ERR_CURL_FAILED` | `curl` network error or blocking network policy (`BASH4LLM_ENFORCE_NO_NETWORK_IF_QUIET`). |
| `13` | `BASH4LLM_ERR_PARSE` | Malformed JSON, failed `--validate-sml`/`--validate-regex`, invalid Base64 on payload/hook. |
| `14` | `BASH4LLM_ERR_NO_PROMPT` | Empty prompt without `--batch`/`--chat`/service flags. |
| `15` | `BASH4LLM_ERR_TMP` | Non-Bash/`< 4.0`/MSYS/MinGW, missing boot binaries/probes, CLI conflicts, Mode B without `head -c`, missing `stty`/`comm`, `readonly TMPDIR`, size caps, missing `--man*`, lock/thread error. |
| `16` | `BASH4LLM_ERR_API` | Non-`2xx` HTTP status, JSON/SSE API error, empty completion. |
| `17` | `BASH4LLM_ERR_SEC` | Symlink, `nlink != 1`, invalid perms/owner, failed Ed25519/SHA-256, disallowed URL, WSL 2 Tier-2/unknown, Cygwin UNC, rate limit exceeded, `api_key` in JSON input, protected `PROVIDER_API_ENV_*`, missing PBKDF2 with active Vault. |
| `124` | `LOCKTIMEOUT` | Lock acquisition timeout (`lock_exec`). |
| `130` / `143` | `INT` / `TERM` | User interrupt or termination during streaming/request/probes/`--install-extras`. |

With `--json-diagnostics` (or truthy `JSON_DIAGNOSTICS`), `emit_json_diagnostics()` emits a single JSON line to `stderr`: `{"bash4llm_status":...,"code":...,"reason":...,"message":...,"timestamp":...}`.

#### 5.5 Canonical Size Limits and Timeouts `[FACT]`

| Parameter / Limit | Default Value | Where Enforced |
| :--- | :--- | :--- |
| `MAX_STAGE_BYTES` | `10485760` (`10 MiB`) | `stage_b64()` |
| `BASH4LLM_MAX_INPUT_BYTES` | `10485760` (`10 MiB`) | `-f`, `stdin`, `--json-input`, `--template` expansion |
| `BASH4LLM_MAX_STREAM_RAW_BYTES` | `20971520` (`20 MiB`) | Mode A streaming (raw SSE buffer) |
| `mode_b_limit` (hardcoded local) | `10485760` (`10 MiB`) | Mode B streaming (`head`/`ghead -c`) |
| `THRESHOLD` | `1000` B | Automatic output save to `history/` (`text`/`raw`) |
| `MAX_MODELS` | `200` | Max entries read/displayed from `MODELS_FILE` |
| `MAX_TOKENS` / `TEMPERATURE` / `MAX_RETRIES` | `4096` / `1.0` / `1` | Payload and linear retry on non-API errors |
| `BASH4LLM_HISTORY_MAX_FILES` / `MAX_BYTES` / `KEEP_DAYS` | `100` / `104857600` (`100 MiB`) / `90` | `rotate_history()` (when `BASH4LLM_ROTATE_HISTORY=1`) |
| `BASH4LLM_LOCK_TIMEOUT_TMP` / `MODELS` / `HISTORY` | `10` s | `lock_exec()` |
| `lockdir` stale recovery | `15` s | `_lockdir_try_recover_stale()` |
| Rate-limit window | `30` s | `check_local_rate_limit()` (requires `--thread`) |
| `thread_cache_set` TTL | `300` s | `config/thread_cache/` |
| `curl` timeout | `120` s (`10` s in `validate_key`) | `CURL_BASE_OPTS` / `_b4l_provider_validate_key()` |

---

### 6. Filesystem Layout, Permissions, and Temporary File Lifecycle

Ownership tags:
- **`[CORE]`**: directories or files created/managed directly by the Core.
- **`[EXTRAS-BOUNDARY]`**: `extras/` paths verified or invoked by the Core if installed.
- **`[EXTRA-ONLY]`**: files created exclusively by optional modules when active (not created by the Core).

```text
bash4llm.d/                                    [CORE] 0700 (not in forbidden temp roots)
├── config/                                    [CORE] 0700
│   ├── config                                 [CORE] 0600 (MODEL, TEMPERATURE/TURE, MAX_TOKENS, FORMAT, THRESHOLD)
│   ├── provider                               [CORE] 0600 (persisted active provider)
│   ├── provider-url.<prov>                    [CORE] 0600 (per-provider URL)
│   ├── model.<prov>                           [CORE] 0600 (default model per provider)
│   ├── keys.enc / keys.rec / keys.dat         [EXTRA-ONLY] (managed by openssl-helper.sh)
│   ├── thread_cache/                          [CORE] 0700
│   │   └── <safe_tid>@<hash>.cache            [CORE] 0600
│   ├── providers/                             [CORE] 0700 (extended provider configs)
│   └── ui_state/                              [CORE] 0700
│       ├── last_api.json                      [CORE] 0600
│       ├── last_history.json                  [CORE] 0600
│       ├── provider_capabilities.json         [CORE] 0600
│       └── threads/                           [CORE] 0700
│           ├── index.json                     [CORE] 0600
│           └── <safe_tid>.json                [CORE] 0600
├── models/                                    [CORE] 0700
│   ├── <prov>.txt                             [CORE] 0600 (+ <prov>.txt.b64 during refresh staging)
│   └── models.txt                             [CORE] (read-only compatibility fallback if <prov>.txt missing/empty)
├── templates/                                 [CORE] 0700 (user --template files)
├── history/                                   [CORE] 0700
│   ├── history.lock                           [CORE] 0600 (or .lockdir)
│   ├── *-b4l-output-*.txt                     [CORE] 0600 (auto/--save outputs)
│   ├── batch-errors.log                       [CORE] 0600 (JSONL --batch errors)
│   ├── threads/                               [CORE] 0700
│   │   ├── <safe_tid>.ndjson                  [CORE] 0600
│   │   ├── <safe_tid>.ndjson.lock             [CORE] (append/read lock; or .lockdir)
│   │   └── <safe_tid>.ndjson.concurrency.lock [CORE] (or .lockdir; active session lock)
│   └── sessions/                              [EXTRA-ONLY] (managed by session-engine.sh)
├── var/run/                                   [CORE] 0700
│   └── locks/                                 [CORE] 0700
│       ├── models.lock                        [CORE] (or .lockdir)
│       ├── tmp.lock                           [CORE] (or .lockdir)
│       └── rate-<safe_tid>.lock               [CORE] (or .lockdir)
├── tmp/                                       [CORE] 0700 (= BASH4LLM_TMPDIR; TMPDIR exported on $0 only)
│   ├── rates/<safe_tid>/                      [CORE] 0700 (0600 transaction markers, 30 s window)
│   ├── gui_uploads/                           [EXTRA-ONLY] (managed by gui-py)
│   ├── .mf-snap.XXXXXX/                       [CORE] 0700 ephemeral (manifest/.sig/.pub snapshot)
│   ├── .staged.{ossl,session,comp,man}.XXXXXX [CORE] 0600 ephemeral
│   ├── staged.<prov>.XXXXXX / provdump.*      [CORE] 0600 ephemeral
│   ├── staged.hook.<mod>.XXXXXX               [CORE] 0600 ephemeral
│   └── run.XXXXXX/                            [CORE] 0700 (= RUN_TMPDIR, removed on EXIT/INT/TERM)
│       ├── payload[.b64|.dec]                 [CORE] 0600
│       ├── resp.json / err.log                [CORE] 0600
│       ├── curl_hdr.XXXXXX                    [CORE] 0600 (removed immediately after curl)
│       ├── thread-<safe_tid>-messages.json    [CORE] 0600
│       ├── thread-msg-<id>.lockdir/           [CORE] 0700 (dedup)
│       ├── resp.raw / resp.rawcap / resp.buf / resp.errflag / curl_stream.{hdr,err}
│       └── dr_bp.XXXXXX/                      [CORE] 0700 ephemeral (--dry-run sandbox)
├── local-extras/                              [CORE] 0700 (local: domain)
│   └── providers/<name>.sh                    [CORE] 0600 (no Ed25519 signature; validate_path_security)
└── extras/                                    [EXTRAS-BOUNDARY] 0700 (installed via --install-extras)
    ├── manifest.sha256 / .sig / official-ed25519.pub  0600 (mandatory verification)
    ├── docs/ (help.txt, manual-en/it.txt, core-notes.sh, bash4llm-completion.sh) 0600
    ├── providers/*.sh                         0600
    ├── hooks/<mod>.sh                         0600
    ├── security/openssl-helper.sh             0600
    ├── security/output-sanitizer.sh           0700 (opt-in post-filter; not called by Core)
    ├── session/session-engine.sh              0600
    ├── chat/tui-repl.sh                       0700
    ├── gui-py/gui-py.sh                       0700
    └── test/run-all-tests.sh                  [CONDITIONAL] 0700 (reserved for future Test Suite v2)
```

*`RUN_TMPDIR` lifecycle:* created/reused by `ensure_run_tmpdir()` (verifies strict containment within `BASH4LLM_TMPDIR`, discarding stale inherited paths); cleaned up on exit by `cleanup_run_tmp_on_exit()` (`EXIT`/`INT`/`TERM` traps on `$0` only), which also restores `stty` only when `_B4L_ECHO_DISABLED=1`, releases the thread lock, and removes `thread-msg-*.lockdir` and `curl_hdr.*`. When `DEBUG_PRESERVE=1`, `RUN_TMPDIR` is preserved.

---

### 7. Core Interface Contracts Toward Optional Modules

All internals of optional modules are **`[NOT_VERIFIABLE]`** in this specification; the table documents exclusively the **Core-side** contract `[FACT]`:

| Module / Domain | Activation Condition | Invocation and Verification | Core-Side Dependencies | Behavior If Missing | Behavior on Error / Tampering |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`vendor:` Provider** (`extras/providers/<p>.sh`) | `--provider [vendor:]<p>` or `config/provider` | Staging copy → `verify_module_integrity` (Ed25519 + SHA-256) → `bash -n` → subshell `_strip_secret_vars` → `comm -13` → API v1 allowlist | `comm`, OpenSSL `-rawin` or `ssh-keygen`, SHA-256 | Load rejected (`rc=1`; see § 9.5 for implicit `<p>`) | Fail-closed **`rc=17`**. Missing `buildpayload_<p>` or `call_api_<p>`, or `BASH4LLM_PROVIDER_API_VERSION > 1`: **`rc=17`**. |
| **`local:` Provider** (`local-extras/providers/<p>.sh`) | `--provider [local:]<p>` (or implicit fallback after `vendor`) | Same as above, `local` domain (`validate_path_security` only, **no** Ed25519 signature) | `comm` | Load rejected (`rc=1`) | Fail-closed **`rc=17`**. Non-allowlisted functions are blocked with `WARN`. |
| **Key Vault** (`extras/security/openssl-helper.sh`) | Automatic at boot if file exists, `BASH4LLM_VAULT_ENABLED=1` (default), and `! --install-extras`; console via `--vault` | Staging copy → `verify_module_integrity` → `bash -n` → `source` in Core process. Expects `BASH4LLM_OPENSSL_ACTIVE`, `_BASH4LLM_VAULT_PBKDF2`, `vault_exists`, `vault_load_keys`, `vault_console`, `_secure_hash_sha256`, `diagnose_tls_connection` | OpenSSL `-rawin` or `ssh-keygen`, SHA-256 *(+ PBKDF2 module-side for Vault)* | Silently skipped (`BASH4LLM_OPENSSL_ACTIVE=0`); `--vault` exits **`rc=1`**. | If present and invalid/tampered: **`rc=17`** at boot (even for `--version`/`--diagnostics`/`--check-config`). If `_BASH4LLM_VAULT_PBKDF2 != 1` and Vault exists or `--vault`: **`rc=17`**. If `vault_load_keys` fails: **`rc=17`**. |
| **Session Engine** (`extras/session/session-engine.sh`) | File exists and `BASH4LLM_SESSION_ENGINE != "off"` (default `"on"`) | Staging copy → `verify_module_integrity` → `bash -n` → `source`. Probes `session_engine_enabled`, `session_engine_build_window`, `session_engine_append` | OpenSSL `-rawin` or `ssh-keygen`, SHA-256 | Silently skipped; uses Core `thread_read_window` / `thread_append` | Invalid/tampered file: **`rc=17`**. Missing functions or `enabled!=0`: fallback with `WARN`. Runtime: `rc=17` aborts; other errors fall back to Core. |
| **Opt-in Hook** (`extras/hooks/<m>.sh`) | Only when `BASH4LLM_HOOK_MODULE=<m>` (regex `^[a-zA-Z0-9_-]+$`); **only** inside `perform_request_once()` (not streaming) | Staging copy → `verify_module_integrity` → subshell `_strip_secret_vars` → `pre_execution_hook` / `post_execution_hook` → allowlist parser (`BASH4LLM_RATE_LIMIT`, `FALLBACK_PAYLOAD`, `TRANSFORMED_PAYLOAD`) | OpenSSL `-rawin` or `ssh-keygen`, SHA-256 | Not invoked when env is empty; **`rc=17`** if `BASH4LLM_HOOK_MODULE` is set and file is missing | **`rc=17`** on integrity/path; **`rc=13`** on non-RFC-4648 Base64. Pre-hook `!= 0` aborts propagating its `rc`. Post-hook `17`/`13` abort; other codes do not block success/error handling. |
| **TUI REPL** (`extras/chat/tui-repl.sh`) | `--chat` or `--tui` | `verify_module_integrity` **in-place** → exports `BASH4LLM_CORE_SCRIPT`, `BASH4LLM_ACTIVE_{THREAD,MODEL,TEMPERATURE}` → `exec bash` | OpenSSL `-rawin` or `ssh-keygen`, SHA-256 | `CHAT` error, **`rc=15`** | Symlink/non-regular/unreadable/failed integrity: **`rc=17`**. |
| **WebApp GUI** (`extras/gui-py/gui-py.sh`) | `--gui` or `--webapp` | `verify_module_integrity` **in-place** → `exec bash "$gui_script" "$@"` | OpenSSL `-rawin` or `ssh-keygen`, SHA-256 | `GUI` error, **`rc=15`** | Symlink/non-regular/unreadable/failed integrity: **`rc=17`**. |
| **Test Suite v2** (`extras/test/run-all-tests.sh`) | `--test` *(reserved for Suite v2)* | `verify_module_integrity` **in-place** → forwards `--no-color`/`--dry-run` if active + remaining args → `exec bash` | OpenSSL `-rawin` or `ssh-keygen`, SHA-256 | `TEST` error, **`rc=15`** | Symlink/non-regular/unreadable/failed integrity: **`rc=17`**. |
| **Manuals** (`docs/manual-en.txt`, `manual-it.txt`) | `--man` / `--man-it` | Staging copy → `verify_module_integrity` → `env LESSSECURE=1 less --` (TTY) or `cat` | OpenSSL `-rawin` or `ssh-keygen`, SHA-256; opt. `env`+`less` | `DOCS` error, **`rc=15`** (no cross-language fallback) | Symlink/non-regular/unreadable/failed integrity: **`rc=17`**. |
| **Help and Notes** (`docs/help.txt`, `docs/core-notes.sh`) | `-h`/`--help`, `--check-config`, `--explain-error` | `help.txt`: `validate_path_security` (no Ed25519 signature). `core-notes.sh`: non-executing AWK read (`_extract_notes_section`) | No extra | `help.txt`: stderr msg, **`rc=0`**. `--check-config`: `WARN`, **`rc=0`**. `--explain-error`: **`rc=1`**. | Unsafe/symlink `help.txt`: **`rc=17`**. `core-notes.sh`: skips only symlink/non-regular/unreadable. |
| **Completion** (`docs/bash4llm-completion.sh`) | Interactive `source ./bash4llm` | Staging copy → `verify_module_integrity` → `bash -n` → `source` | OpenSSL `-rawin` or `ssh-keygen`, SHA-256 | Silently skipped | Logs `ERROR SEC`, does not block `_cleanup_sourced_env` (`return 0`). |

*Provider API v1 contract:* required `buildpayload_<p>` and `call_api_<p>`; optional `call_api_streaming_<p>`, `refresh_models_<p>`, `validate_model_<p>`, `validate_key_<p>`, `auto_select_model_<p>`, `normalize_model_<p>`. If declared, `BASH4LLM_PROVIDER_API_VERSION` must be a positive integer `<= 1`.

---

### 8. Appendix: Core Environment Variable Map `[FACT]`

| Category | Key Variables |
| :--- | :--- |
| **Paths and storage** | `BASH4LLM_DIR`, `BASH4LLM_ROOT`, `BASH4LLM_CONFIG_DIR`, `BASH4LLM_MODELS_DIR`, `BASH4LLM_TEMPLATES_DIR`, `BASH4LLM_HISTORY_DIR`, `BASH4LLM_TMPDIR`, `BASH4LLM_RUN_DIR`, `BASH4LLM_LOCKS_DIR`, `BASH4LLM_RATES_DIR`, `BASH4LLM_EXTRAS_DIR`, `PROVIDERS_DIR`, `BASH4LLM_LOCAL_EXTRAS_DIR`, `LOCAL_PROVIDERS_DIR`, `BASH4LLM_LOG`. |
| **Request and runtime** | `PROVIDER`, `MODEL`, `TEMPERATURE`/`TURE`, `MAX_TOKENS`, `MAX_RETRIES`, `MAX_MODELS`, `OUTPUT_MODE`, `THRESHOLD`, `STREAM_MODE` *(strict)*, `SYSTEM_PROMPT`, `CONTENT`, `JSON_INPUT`, `MESSAGES_JSON`, `THREAD_ID`, `THREAD_WINDOW`, `TEMPLATE`, `BATCH_FILE`, `OUT_PATH`, `FORCE_SAVE_MODE`, `VALIDATE_SML`, `VALIDATE_REGEX`, `SANITIZE_OUTPUT`, `JSON_DIAGNOSTICS`, `DEBUG`, `QUIET`, `DRY_RUN`, `NO_COLOR`, `DEBUG_PRESERVE`, `BASH4LLM_MAX_INPUT_BYTES`, `MAX_STAGE_BYTES`, `BASH4LLM_MAX_STREAM_RAW_BYTES`. |
| **Policies, network, and optional toggles** | `ALLOW_API_CALLS`, `BASH4LLM_SKIP_NETWORK`, `BASH4LLM_ENFORCE_NO_NETWORK_IF_QUIET`, `BASH4LLM_ALLOW_INSECURE_LOOPBACK`, `BASH4LLM_API_URL`, `BASH4LLM_PROVIDER_URL`, `PROVIDER_API_ENV_<prov>`, `BASH4LLM_RATE_LIMIT`, `BASH4LLM_VAULT_ENABLED` *(strict `""|1|0`)*, `BASH4LLM_REQUIRE_VAULT`, `BASH4LLM_SESSION_ENGINE`, `BASH4LLM_SESSION_TARGET_BYTES`, `BASH4LLM_HOOK_MODULE`, `BASH4LLM_SIG_HASH`, `BASH4LLM_ROTATE_HISTORY`, `BASH4LLM_HISTORY_MAX_FILES`/`MAX_BYTES`/`KEEP_DAYS`, `BASH4LLM_LOCK_TIMEOUT_TMP`/`MODELS`/`HISTORY`, `BASH4LLM_SOURCE_ONLY`, `BOOTSTRAP_ONLY`. |
| **Internal / read-only state** | `BASH4LLM_STAT_BIN`, `BASH4LLM_STAT_DIALECT`, `BASH4LLM_HEAD_C_BIN`, `BASH4LLM_PLAT_*`, `RUN_TMPDIR`, `PAYLOAD`, `RESP`, `ERRF`, `BUILD_MESSAGES_FILE`, `MODELS_FILE`, `PROVIDER_FILE`, `THREAD_DIR`, `SAFE_THREAD_ID`, `SUPPORTED_PROVIDERS`, `BASH4LLM_OPENSSL_ACTIVE`, `_BASH4LLM_VAULT_PBKDF2`, `_B4L_PATH_ERR_REASON`, `_B4L_LAST_HTTP_CODE`, `BASH4LLM_KEY_MANUAL_PROMPT`, `BASH4LLM_EDGE_*`, `B64_DECODE_OPT`. |
| **Unset at startup / ignored** | Unset: `BASH_ENV`, `ENV`, `CDPATH`, `GLOBIGNORE`, `BASH4LLM_AUTH_TOKEN`, `PS4`, `BASH_XTRACEFD`, `BASH_LOADABLES_PATH`. Ignored as global bypass: `BASH4LLM_IGNORE_SEC_CHECKS`. |

---

### 9. Limits, Observed Discrepancies, and Unverifiable Points

For strict transparency, the following discrepancies observed directly in the `v2.9.0.0` source are recorded here (no modifications proposed, as the Core is frozen):

1. **Autonomy vs. present-but-mismatched `openssl-helper.sh` `[VERIFIED]` / `[FACT]`:** absence of the file or `BASH4LLM_VAULT_ENABLED=0` keeps the Core fully autonomous. When the file exists and mismatches the manifest, the check in `PRECORE_BOOT_DIR_PATH` blocks even `--version`, `--diagnostics`, and `--check-config` with `rc=17` (see `COMPATIBILITY.md`).
2. **In-place verification on `exec` delegations `[FACT]`:** `--test`, `--gui`/`--webapp`, and `--chat`/`--tui` call `verify_module_integrity()` directly on the source path followed by `exec bash`, without a staging copy (unlike `openssl-helper.sh`, `session-engine.sh`, providers, hooks, manuals, and completion). A TOCTOU window therefore remains between verification and execution.
3. **`execute_isolated_hook()` omits `bash -n` `[FACT]`:** unlike providers, the Vault helper, Session Engine, and completion, hooks do not undergo a `bash -n` check before subshell sourcing; moreover, hooks execute only inside `perform_request_once()`, not in `call_api_streaming()`.
4. **Empty `"$@"` in `CORE_PROVIDER_PIPELINE_EXEC` `[FACT]`:** the `while [ $## -gt 0 ]` loop in `CORE_SETUP_CLI_PARSE` consumes all positional arguments into variables and `ARGS[]`, so the final calls `exec bash "$tui_script" "$@"` and `perform_request_once "$@"` receive an empty `"$@"`.
5. **Exit code for unknown implicit provider `[FACT]`:** with explicit `builtin:<name>` (`!= groq`), `_resolve_provider_module_path()` fails immediately (`rc=1`). With implicit `<name>` and no `vendor`/`local` file, it returns `embedded|builtin|<name>` and failure occurs later in `validate_provider_interface()` (`rc=17`).
6. **`BASH4LLM_HEAD_C_BIN` not exported `[FACT]`:** `_init_head_subsystem()` does not call `export` (unlike `BASH4LLM_STAT_BIN`/`BASH4LLM_STAT_DIALECT`); all three are still marked `readonly` in `_lock_security_guards()`.
7. **`--dry-run` behavior with `ensure_run_tmpdir()` and `--chat` `[FACT]`:** under `--dry-run`, the Core skips initial top-level directory creation in `PRECORE_BOOT_DIR_PATH`, yet still runs `ensure_run_tmpdir()` in `PRECORE_RUN_RUNTIME_GLOBALS` (creating and later removing `tmp/run.XXXXXX/`). In addition, the `--dry-run` guard does not block `--dry-run --chat`, which delegates to `tui-repl.sh` if installed.
8. **Non-strict `JSON_DIAGNOSTICS` and `_extract_notes_section()` `[FACT]`:** invalid `JSON_DIAGNOSTICS` values silently default to `0` (unlike `BASH4LLM_VAULT_ENABLED`/`STREAM_MODE`, which exit `rc=15`). `_extract_notes_section()` checks symlink/type/readability on `core-notes.sh` without calling `validate_path_security()` or `verify_module_integrity()`.
9. **Intrinsic pure-Bash limits `[FACT]`:** without `openat2`/`O_NOFOLLOW`/`fstat`/`renameat2`, TOCTOU races remain possible against concurrent same-UID/`root` processes, PID reuse and cross-UID `kill -0` `EPERM` in `lockdir`, top-level-only `source` under `set -u`, and `rc=15` with `readonly TMPDIR` (`_run_clean_env`, `rotate_history`, `dry-run` sandbox). `b64decode()` and multi-call `stat` portability details are documented in `COMPATIBILITY.md`.
10. **Unverifiable items `[NOT_VERIFIABLE]` / `[UNKNOWN]`:** internal implementation of all Extras (including actual compatibility of `gui-py`, `tui-repl.sh`, `session-engine.sh`, and `openssl-helper.sh` on OSes other than Termux), future `Test Suite v2`, and live execution of API calls, Mode A/B streaming, batch, threads, and the `flock` path (see `COMPATIBILITY.md`).

---

### 10. Final Note — Architectural Differences vs. `v2.8.5+`

Concise summary for readers coming from the previous specification:
- **Structure and scope:** internals of extras (`openssl-helper.sh`, `session-engine.sh`) were removed from the Core specification and replaced by the contracts in § 7; the `PROVIDER` block now provides **11 shared `P-NEUTRAL` helpers** (`_b4l_provider_*`).
- **Security:** `_exec_curl_secure()` uses a `0600` temp file (`-H @"$hdr_file"`) instead of `/dev/fd/3`; the last `eval` was removed (`_restore_trap_no_eval()`); Ed25519 signature verification is always mandatory (`BASH4LLM_REQUIRE_MANIFEST_SIG` removed); `BASH4LLM_IGNORE_SEC_CHECKS` is ignored; `BASH4LLM_AUTH_TOKEN` is unset at startup; added `nlink == 1`, anti-TOCTOU staging copies, `.mf-snap.XXXXXX` snapshots, WSL 2 Tier-1/2 enforcement, Cygwin `acl`/`noacl`/UNC scoping, `_validate_provider_url()`, `dry-run` sandboxing, and 54 `readonly -f` guards.
- **Removed / replaced subsystems:** removed `manifest_create/add_part/read`, `jq_safe`, `_is_world_writable`, `_locked_history_save`, `make_tmpdir`, `thread_messages_tmp_path`, `B64_WRAP_OPT`, MD5 fallback, and `--run-all-test(s)` (`--test` reserved for Test Suite v2).
- **New flows:** dual Mode A (`20 MiB`) / Mode B (`10 MiB` + `head`/`ghead -c`) streaming, staged `--man`/`--man-it` with secure paging, per-provider `config/provider-url.<prov>`, `history/batch-errors.log` with exit-code ranking, native SML v2.0 validator (`_validate_sml_file`), and `_sanitize_ecma48_utf8`.

---
