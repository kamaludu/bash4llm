## Bash4LLM⁺ (Core) — Data Flow Diagram (DFD) and Flow Analysis (`v2.9.0.0`)

- **Component:** Core `bash4llm` `v2.9.0.0` (`2026-12-20`, provider API `v1`)
- **License:** `GPL-3.0-or-later` — Copyright (C) 2026 Cristian Evangelisti
- **Document updated:** `2026-12-27`
- **Languages:** [🇮🇹 Italiano](graph-DFD.md) · 🇬🇧 English
- **Related documents:** [bash4llm-arch-spec-en.md](bash4llm-arch-spec-en.md) (architecture, markers, and contracts) · [COMPATIBILITY.md](../COMPATIBILITY.md) (OS compatibility, packages, platform verification)
- **Scope:** this document models exclusively the actual data flows of the **`bash4llm` Core `v2.9.0.0`**. Modules in `extras/` and `local-extras/` are represented at the external boundary `E5`; their internal details remain out of scope (`[NOT_VERIFIABLE]`).

### Epistemic Legend and Data Classification

- **`[FACT]`** — Flow, path, or control verified directly in the `bash4llm` `v2.9.0.0` source code.
- **`[VERIFIED]`** — Executed live on Termux (`aarch64`, `2026-12-27`): boot checks, fail-closed Ed25519/SHA-256 verification, and `--dry-run` `--version`/`--diagnostics`/`--check-config`.
- **`[EXTRA-ONLY]`** — Data or file managed exclusively by optional external modules when active (neither created nor read directly by the Core).
- **`[NOT_VERIFIABLE]`** — Internal behavior of external modules or runtime execution not verified in this context.

**Data classes handled (used in the thematic views):**
1. **Credentials** *(API keys, Vault session token, HTTP header file)*
2. **User content** *(CLI prompt, `-f`, `stdin`, `--template`, `--batch`, `JSON_INPUT`, `SYSTEM_PROMPT`, `PAYLOAD`)*
3. **Responses** *(`RESP`, SSE chunks, extracted/sanitized/validated text, `stdout` / `--out` output)*
4. **History** *(NDJSON threads, outputs saved under `history/`, thread window cache)*
5. **Metadata** *(configuration, provider, URLs, models, `ui_state`, `SAFE_THREAD_ID`, redacted summaries, manifest/signatures)*
6. **Diagnostics** *(`err.log`, `curl_stream.*`, `batch-errors.log`, `$BASH4LLM_LOG`, JSON diagnostics, `stderr`)*

### Index

1. **Catalog of Entities, Stores, Memory State, Processes, and Trust Boundaries**
2. **Level 0 DFD** (Context Diagram and Primary Flows)
3. **Thematic Views (Level 1)**
4. **Reader / Writer Matrix** (`Data Store × Process` and `Volatile State × Process`)
5. **How to Use This Document**

---

### 1. Catalog of Entities, Stores, Memory State, Processes, and Trust Boundaries

#### 1.1 External Entities (`E1`–`E5`) `[FACT]`

| ID | External Entity | Actual Role Toward the Core |
| :--- | :--- | :--- |
| **E1** | **User / Terminal** (`CLI`, `stdin`, `/dev/tty`, `stdout`, `stderr`) | Supplies CLI arguments, prompt via `stdin` (text or `--json-input -`), API keys via `/dev/tty` (`stty -echo`), and interactive selections. Receives responses, SSE streaming, manuals (`less LESSSECURE=1` / `cat`), diagnostics, and logs on `stderr`. |
| **E2** | **Operating System & Environment** (`PATH`, env, `/proc/mounts`, utilities) | Provides system utilities, `id -u`, `uname`, `date`, `stat`/`gnustat`/`gstat`, `/proc/mounts` (WSL 2/Cygwin), and environment variables (`*_API_KEY`, `BASH4LLM_*`, `CONTENT`, `MODEL`, `PROVIDER`, `THREAD_ID`, `NO_COLOR`, `TMPDIR`, etc.). |
| **E3** | **Remote LLM Provider APIs** (`BASH4LLM_PROVIDER_URL`) | Receives HTTPS requests (`POST` chat/streaming, `GET` models/key validation; `--max-redirs 0`, `--proto '=https'` except loopback with `BASH4LLM_ALLOW_INSECURE_LOOPBACK=1`) and returns JSON, SSE streams, or HTTP errors. |
| **E4** | **External User Files** | Files read via `-f`, `--batch`, extras source directory for `--install-extras`, and destination written by `--out` (positional `ARGS` are always treated as plain text). |
| **E5** | **Optional Modules & Extensions** (`extras/`, `local-extras/`) | External `vendor:`/`local:` providers, `openssl-helper.sh` (Vault + `diagnose_tls_connection`), `session-engine.sh`, opt-in hooks `hooks/<m>.sh`, and `exec`-delegated scripts (`tui-repl.sh`, `gui-py.sh`, `run-all-tests.sh`). *(Internals `[NOT_VERIFIABLE]`; `[EXTRA-ONLY]` files such as `keys.{enc,rec,dat}`, `history/sessions/`, `tmp/gui_uploads/` remain behind `E5`.)* |

#### 1.2 On-Disk Stores: Separation by Persistence and Trust `[FACT]`

On-disk stores are separated by lifecycle, persistence, and trust guarantees into **8 persistent stores (`DS1`–`DS8`)** and **2 on-disk temporary stores (`TS1`–`TS2`)**:

| ID | Type | Path | Trust / Integrity | Stored Data |
| :--- | :--- | :--- | :--- | :--- |
| **DS1** | Persistent | `$BASH4LLM_CONFIG_DIR/` (`config`, `provider`, `provider-url.<prov>`, `model.<prov>`, `providers/`) | `[CORE]` `validate_path_security` | Configuration metadata, active provider, per-provider URL, default model per provider. |
| **DS2** | Persistent | `$BASH4LLM_MODELS_DIR/` (`<prov>.txt`, `models.txt` read fallback, transient `<prov>.txt.b64`) | `[CORE]` symlink/non-regular blocked | Provider model catalog metadata. |
| **DS3** | Persistent | `$BASH4LLM_CONFIG_DIR/ui_state/` (`last_api.json`, `last_history.json`, `provider_capabilities.json`, `threads/index.json`, `threads/<safe_tid>.json`) | `[CORE]` atomic write, symlink blocked | API/history/provider telemetry metadata and thread index/titles *(first 35 chars of 1st user message if untitled)*. |
| **DS4** | Persistent | `$BASH4LLM_HISTORY_DIR/` (`*-b4l-output-*.txt`, `batch-errors.log`, `threads/<safe_tid>.ndjson`) | `[CORE]` `lock_exec`, symlink blocked | Saved response history, NDJSON thread user/assistant contents, JSONL batch error diagnostics. |
| **DS5** | Persistent | `$BASH4LLM_CONFIG_DIR/thread_cache/<safe_tid>@<hash>.cache` | `[CORE]` atomic `mv`, TTL (`300 s` default) | Precomputed thread window history in cache with epoch expiration. |
| **DS6** | Persistent | `$BASH4LLM_TEMPLATES_DIR/<TEMPLATE>` | `[CORE]` local trust (`validate_path_security`, **no** Ed25519 signature) | User template contents with `{{CONTENT}}` placeholder. |
| **DS7** | Persistent (Runtime read-only) | `$BASH4LLM_EXTRAS_DIR/` (`manifest.sha256`, `.sig`, `official-ed25519.pub`, `docs/{help.txt, manual-en/it.txt, core-notes.sh, bash4llm-completion.sh}`) | `[EXTRAS-BOUNDARY]` mandatory Ed25519 + SHA-256 on `manual-*` and `completion`; `validate_path_security` on `help.txt`; read-only AWK on `core-notes.sh` | Cryptographic metadata (`manifest` + signature + public key) and support documentation. Modified only by `--install-extras`. |
| **DS8** | Persistent (Optional) | `$BASH4LLM_LOG` | `[CORE]` symlink/non-regular check, control-char stripping | Persistent diagnostics (`INFO`, `INFO_USER`, `WARN`, `ERROR`, `SECURITY`). |
| **TS1** | Cross-run temporary (`30 s`) | `$BASH4LLM_RATES_DIR/<safe_tid>/` (`<epoch>.XXXXXX`) | `[CORE]` under `rate-<tid>.lock`, `0600` | Rate-limiting metadata (persists across runs; purged after `30 s`). |
| **TS2** | Intra-run / staging temporary | `$RUN_TMPDIR/` (`payload*`, `resp.*`, `err.log`, `curl_hdr.*`, `thread-*-messages.json`, `thread-msg-*.lockdir/`, `dr_bp.XXXXXX/`) + staging in `$BASH4LLM_TMPDIR/` (`.mf-snap.*`, `.staged.*`, `staged.*`, `provdump.*`) + `.extras-{stage,bak}.*` | `[CORE]` `umask 077`, `0700`/`0600` | Ephemeral credentials (`curl_hdr.*`), user content (`payload*`), responses (`resp.*`), staging metadata, and diagnostics (`err.log`, `curl_stream.*`). Removed by `cleanup_run_tmp_on_exit()` (unless `DEBUG_PRESERVE=1`, except `curl_hdr.*`). |

*Coordination resources (non-application data stores):* lock files/directories (`var/run/locks/{models,tmp,rate-<tid>}.lock`, `history/history.lock`, `history/threads/<tid>.ndjson.{lock,concurrency.lock}` or corresponding `.lockdir/`) manage mutual exclusion (`flock` / `mkdir` + `owner.pid`/`owner.ts`) and carry no application payload.

#### 1.3 Volatile State in RAM (`MS1`–`MS3`) `[FACT]`

| ID | RAM State Class | Key Variables | Lifecycle |
| :--- | :--- | :--- | :--- |
| **MS1** | **Credentials and Vault context** | `<PROV>_API_KEY`, `GROQ_API_KEY` *(not exported globally, `export -n`; exported only around driver)*, `BASH4LLM_DECRYPTED_VAULT_JSON`, `_B4L_RT_CTX` | Core-process RAM only; cleared in subshells by `_strip_secret_vars` and filtered by `_run_clean_env`. |
| **MS2** | **Config, request & model cache state** | `PROVIDER`, `FINAL_MODEL`/`MODEL`, `TEMPERATURE`/`TURE`, `MAX_TOKENS`, `OUTPUT_MODE`, `THRESHOLD`, `STREAM_MODE`, `CONTENT`, `STDIN_CONTENT`, `JSON_INPUT`, `BUILD_MESSAGES_FILE`, `SAFE_THREAD_ID`, `ALLOWED_MODELS`, `BASH4LLM_MODEL_CACHE`, `SUPPORTED_PROVIDERS`, `BASH4LLM_PROVIDER_URL`, `BASH4LLM_STAT_*`, `BASH4LLM_HEAD_C_BIN`, `BASH4LLM_PLAT_*` | Initialized at startup / resolved per execution (or per item in `--batch`). |
| **MS3** | **Transaction, hook & diagnostic state** | `_B4L_LAST_HTTP_CODE`, `BASH4LLM_EDGE_*`, `BASH4LLM_KEY_MANUAL_PROMPT`, `BASH4LLM_OPENSSL_ACTIVE`, `_engine_available`, `BASH4LLM_RATE_LIMIT`, `FALLBACK_PAYLOAD`, `TRANSFORMED_PAYLOAD`, `_B4L_PATH_ERR_REASON` | Updated per request / check; `FALLBACK_PAYLOAD` and `TRANSFORMED_PAYLOAD` reset on each batch item. |

#### 1.4 Level 0 Logical Processes (`P1`–`P9`) `[FACT]`

| ID | Process | Actual Core Responsibilities |
| :--- | :--- | :--- |
| **P1** | **Bootstrap, OS Probes & Early Exits** | Bash `>= 4.0` gate, unset risky env vars, `ulimit -c 0`, boot probes (`stat` `nlink`, `jq --rawfile`, `head -c`, `sed -E`, `fold`, `mktemp -d`), `readonly` guard lock, `source` mode, early exits (`--check-config`, `--explain-error`, `--print-*`, `--version`, `--help`, `--man`/`--man-it`). |
| **P2** | **Logging, Telemetry & Diagnostics** | `log_*`, `dbg`, `emit_json_diagnostics`, `_log_append`, `--show-config`, `--diagnostics`. |
| **P3** | **Path, Mount, Integrity & Credential Security** | `_verify_path_no_symlinks`, `validate_path_security`, `_get_mount_info`/WSL 2/Cygwin, `_safe_copy_regular_file`, `_verify_manifest_signature` (Ed25519/SSHSIG), `verify_module_integrity`, `validate_file_input`, `read_secure_input`, `ensure_api_key_for_provider`, `anonymize_thread_id` (SHA-256), `check_local_rate_limit`, `_run_clean_env`, `_strip_secret_vars`. |
| **P4** | **Providers, Configuration & Models** | `_resolve_provider_module_path`, `load_provider_module` (`comm` allowlist), `load_local_config`, `load_whitelist`, `resolve_provider_url`, `resolve_model`, `refresh_models_dispatch`/`groq`, `validate_key_dispatch`/`groq`, `list_models_cli`. |
| **P5** | **Thread Engine, Cache & History** | `thread_read_window`, `thread_append`, `thread_delete_core`, `thread_rename_core`, `acquire_thread_lock`/`release_thread_lock`, `thread_cache_*`, `save_to_history`, `rotate_history`, `ui_state_write`, `_save_thread_turn`, `_batch_log_error`. |
| **P6** | **Input Collection, Templates & Payload** | `stdin`/`--json-input` reading (`api_key` blocked), `collect_input_from_files`, `expand_args_to_content`, `assemble_content`, `build_payload_from_vars` (`live` and `dr_bp` sandbox), `_b4l_provider_collect_messages`, `_b4l_provider_build_payload_openai`, `stage_b64`. |
| **P7** | **HTTP Transport, Streaming & Isolated Hooks** | `enforce_network_policy`, `perform_request_once`, `execute_isolated_hook` (`pre`/`post`), `call_api_once` / `_b4l_provider_call_sync`, `call_api_streaming` / `_b4l_provider_call_streaming*`, `_exec_curl_secure`, `b64encode`/`b64decode`. |
| **P8** | **Extraction, Validation, Sanitization & Output** | `extract_text_from_resp`, `extract_api_error`, `detect_empty_edge_case`, `_sanitize_ecma48_utf8`, `_validate_sml_file`, `_validate_response_syntax_file`, `finalize_and_output`, `print_persistence_reminder`. |
| **P9** | **Batch Pipeline, Installer & `exec` Delegations** | `--batch` loop (`_batch_exit_rank`), `--install-extras` (Policy 5A + rollback), `--init-thread`, `--set-default`, `--vault` dispatch, `exec` delegations (`--chat`/`--tui`, `--gui`/`--webapp`, `--test`). |

#### 1.5 Trust Boundaries `[FACT]`

- **`TB-1` (User / OS / Env ↔ Core):** untrusted inputs (`CLI`, `stdin`, env); parameter validation, anti-conflict gates, `api_key` rejection in JSON/stdin, env and text input sanitization.
- **`TB-2` (User Files & `local:` ↔ Core):** `-f`, `--batch`, `--out`, `DS6` templates, `local-extras/`, and `--install-extras` source; symlink FSM check, `id -u` ownership, `00022`, `nlink == 1`, UTF-8/C0/C1/Bidi filtering.
- **`TB-3` (`vendor` Modules & Trust Root `DS7` ↔ Core):** mandatory Ed25519 + SHA-256 verification via `.mf-snap` snapshot + staging copy (except in-place checks for `exec` delegations, § 9 `bash4llm-arch-spec-en.md`), `_strip_secret_vars` subshell, and allowlisting.
- **`TB-4` (Core ↔ HTTPS Network `E3`):** URL validation (`https://`), `0600` header file (`-H @file`), `_run_clean_env` (FDs 3/8 closed), Mode A (`20 MiB`) / Mode B (`10 MiB`) buffer caps, ECMA-48/UTF-8 sanitization, and SML/regex validation.
- **`TB-5` (Core ↔ `exec` Delegations `E5`):** process handoff via `exec bash` to `tui-repl.sh`, `gui-py.sh`, or `run-all-tests.sh` after integrity verification.

---

### 2. Level 0 DFD (Context Diagram and Primary Flows) `[FACT]`

```text
+--------------------+  CLI, stdin, /dev/tty   +----------------------------------+
| E1: User / TTY     | ----------------------> |                                  |
| (CLI, stdin,       | <---------------------- |  P1 Boot/CLI    P2 Log/Diag      |
|  stdout, stderr)   |  stdout, stderr, man    |  P3 Security    P4 Provider/Cfg  |
+--------------------+                         |                                  |
                                               |      BASH4LLM+ CORE (v2.9.0.0)   |
+--------------------+  env, OS, /proc/mounts  |                                  |
| E2: OS & Env       | ----------------------> |  P5 Thread/Hist P6 Input/Payload |
+--------------------+                         |  P7 HTTP/Hook   P8 San/Valid/Out |
                                               |  P9 Batch / Installer / exec     |
+--------------------+  -f, --batch, --install +----------------------------------+
| E4: User Files     | ---------------------->  |   ^        ^      ^          |
| (ARGS text-only)   | <----------------------  |   |        |      |          |
+--------------------+  --out (via dest_dir)    |   |        |      |          |
                                                |   v        v      v          |
+--------------------+  HTTPS POST/GET (TB-4)   | [DS1..8] [TS1..2] [MS1..3]   |
| E3: Remote LLM     | <======================> |                                  |
| Provider APIs      |  JSON / SSE / /models    |                                  |
+--------------------+                          +----------------------------------+
                                                  ^     |
                  staging / verify (TB-3) /       |     | exec bash (TB-5) /
                  [EXTRA-ONLY] keys/sessions/gui  |     v
                                               +--------------------+
                                               | E5: External Mods  |
                                               | extras/ & local/   |
                                               +--------------------+
```

#### Level 0 Summary Table (`DF-01`–`DF-14`) `[FACT]`

| ID | From | Primary Data Flow | Processes | To | Data Class |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **DF-01** | **E1**, **E2** | CLI flags, `stdin` (text / `--json-input -`), env vars, `/proc/mounts` | **P1, P3, P6** | **MS2**, **TS2** (`stdin_raw`, `json_*`) | User content, Metadata |
| **DF-02** | **E4**, **DS6** | `-f` files, `--batch`, `{{CONTENT}}` templates (positional arguments text-only) | **P3, P6** | **MS2** (`CONTENT`), **TS2** | User content |
| **DF-03** | **DS1**, **DS2** | Config, active provider, `provider-url.<prov>`, `model.<prov>`, model whitelist | **P4** | **MS2**, **DS1**, **DS2** | Metadata |
| **DF-04** | **E5**, **DS7** | External modules (`vendor:`/`local:`/`vault`/`session`), manifest `.sha256`+`.sig`+`.pub` | **P1, P3, P4** | **TS2** (`.mf-snap`, `.staged`, `provdump`), **MS1..3** | Metadata *(trusted code)* |
| **DF-05** | **E5** (`Vault`), **E2**, **E1** (`/dev/tty`) | API key (Vault `vault_load_keys`, env, or `stty -echo` prompt) | **P3** | **MS1** (not exported globally) | Credentials |
| **DF-06** | **MS2** (`THREAD_ID`), **DS4**, **DS5**, **E5** (`session-engine`) | Thread ID → SHA-256 (`SAFE_THREAD_ID`); window read (`tail`/cache/`session-engine`) | **P3, P5** | **TS2** (`BUILD_MESSAGES_FILE`), **DS5** (`thread_cache`) | Metadata, History |
| **DF-07** | **MS2**, **DS1**, **DS2**, **DS6**, **TS2** | Request JSON construction (live or `dry-run` sandbox `dr_bp.XXXXXX`) | **P6** | **TS2** (`payload[.json|.b64]`) | User content, Metadata |
| **DF-08** | **TS2**, **MS1**, **TS1**, **E5** (`hooks`) | `TS1` rate-limit check, pre-hook, `0600` header file (`curl_hdr.*`), POST/GET via `_run_clean_env` | **P3, P7** | **E3**, **TS1**, **TS2** | Credentials, User content, Metadata |
| **DF-09** | **E3** | JSON response, SSE chunks (`data:`), `/models` list, HTTP status & `curl` errors | **P4, P7** | **TS2** (`resp.*`, `err.log`, `curl_stream.*`), **E1** (`stdout` in Mode A), **DS2** | Responses, Metadata, Diagnostics |
| **DF-10** | **TS2** (`resp.*`), **E5** (`hooks` post) | Text extraction, `_sanitize_ecma48_utf8`, `_validate_sml_file`/regex, post-hook | **P8, P7** | **E1** (`stdout`), **DS4** (`*-b4l-output-*.txt`), **E4** (`--out` via `tmp_save`) | Responses, History |
| **DF-11** | **MS2** (`CONTENT`), **P8** (`atxt`), **E5** (`session-engine`) | `user` + `assistant` turns (on success only, never under `DRY_RUN`) + thread metadata | **P5** | **DS4** (`threads/*.ndjson`), **DS3** (`ui_state/threads/*`), **TS2** (`.lockdir`) | User content, Responses, History, Metadata |
| **DF-12** | **P4, P5, P7, P8** | Telemetry (`last_api`, `last_history`, `provider_capabilities`); `--show-config`, `--diagnostics`, `--man*` output | **P1, P2, P4, P5** | **DS3**, **E1** (`stdout`) | Metadata, Diagnostics |
| **DF-13** | **P1–P9** | Application logs, JSON diagnostics, batch errors (`batch-errors.log`), key persistence reminder | **P2, P5, P8** | **E1** (`stderr`), **DS8** (`$BASH4LLM_LOG`), **DS4** (`batch-errors.log`) | Diagnostics |
| **DF-14** | **E4**, **E1** | `--install-extras` source → staging/verify → `DS7`/`E5`; `exec bash` delegation (`--chat`, `--gui`, `--test`) | **P9** | **DS7**, **E5** | Metadata *(install/exec)* |

---

### 3. Thematic Views (Level 1)

#### 3.1 View A — Credential Lifecycle, Secrets, and Exposure Channels `[FACT]`

**Data handled:** **Credentials** (primary), **User content**, **Metadata**, **Diagnostics**.

```mermaid
flowchart LR
  subgraph TB1["TB-1: Secret Origins"]
    E1_TTY["E1: /dev/tty (stty -echo)"]
    E2_ENV["E2: env *_API_KEY"]
    E1_JSON["E1/MS2: stdin / JSON_INPUT"]
  end

  subgraph TB3["TB-3: Modules & Sandbox"]
    E5_VAULT["E5: openssl-helper.sh\n(vault_load_keys) [EXTRA-ONLY]"]
    E5_MOD["E5/TS2: hook / provider import /\nbuildpayload (dry-run sandbox)"]
  end

  subgraph CORE_SEC["Core: Credential Handling (P3 / P7)"]
    P3_KEY["P3: ensure_api_key_for_provider\n(check _BASH4LLM_VAULT_PBKDF2)"]
    MS1["MS1: <PROV>_API_KEY (export -n)\nBASH4LLM_DECRYPTED_VAULT_JSON"]
    BLK_API["BLOCK rc=17: api_key in JSON\nunset BASH4LLM_AUTH_TOKEN"]
    P4_SCOPE["P4: _with_scoped_provider_key_export\n(temp export -> export -n)"]
    P7_CURL["P7: _exec_curl_secure\n(-H @hdr_file + _run_clean_env)"]
    TS2_HDR["TS2: curl_hdr.XXXXXX (0600)\nremoved post-curl"]
  end

  subgraph TB4["TB-4: Network & Output Channels"]
    E3["E3: HTTPS API (POST/GET)"]
    TS2_ERR["TS2: $ERRF / err.tmp / $RESP"]
    LOG_OUT["E1: stderr / DS8: BASH4LLM_LOG\nDS4: history/threads"]
  end

  E5_VAULT -->|"Credentials [EXTRA-ONLY]"| P3_KEY
  E2_ENV -->|"Credentials (if !REQUIRE_VAULT)"| P3_KEY
  E1_TTY -->|"Credentials (blind)"| P3_KEY
  E1_JSON -->|"top-level api_key"| BLK_API

  P3_KEY -->|"Credentials"| MS1
  MS1 -->|"Credentials (scoping)"| P4_SCOPE
  P4_SCOPE -->|"Credentials + temp env"| P7_CURL
  P7_CURL -->|"Credentials (0600 write)"| TS2_HDR
  TS2_HDR -->|"HTTP Header (curl -H @file)"| E3

  P3_KEY -.->|"_strip_secret_vars / FDs 3,8 closed"| E5_MOD
  P7_CURL -.->|"curl stderr (on rc!=0)"| TS2_ERR
  TS2_ERR -.->|"DEBUG=1: head $RESP/$errf\n(if E3 echoes/errors)"| LOG_OUT
```

##### Verified Protections and Residual Exposure Channels (No Optimistic Assumptions) `[FACT]`
- **Verified active protections:**
  1. `curl` never receives API keys in `argv` (`-H @"$hdr_file"` `0600`, deleted immediately after `_run_clean_env()` and in the `EXIT`/`INT`/`TERM` trap even when `DEBUG_PRESERVE=1`).
  2. `BASH4LLM_AUTH_TOKEN` is unset at startup; top-level `api_key` in `stdin` JSON or `--json-input` is rejected with `rc=17`; `PROVIDER_API_ENV_<prov>` is validated against `_is_protected_env_name()` (`rc=17`).
  3. `_strip_secret_vars()` clears sensitive variables inside the subshells for provider import (`load_provider_module`), hooks (`execute_isolated_hook`), and the `dry-run` sandbox (`build_payload_from_vars`, which also filters `*vault*`/`*.enc`/`*.dat`/`*.key`/`*.pem` files out of `dr_bp.XXXXXX`).
  4. `_run_clean_env()` filters the environment via a closed allowlist, closes FDs `3` and `8`, and strips exported functions.
  5. `_redact_payload_summary()` under `DEBUG=1` redacts `content` and secret-like `model` prefixes (`gsk_`, `sk-`, `hf_`, `AIza`, `Bearer`); `print_persistence_reminder()` prints only `<YOUR_API_KEY>` to `stderr` without any characters from the key.
- **Verified residual exposure channels in the code (to account for in threat modeling):**
  1. **`TS2` during the call (or under `SIGKILL`):** `curl_hdr.XXXXXX` (`0600`) sits on disk while `curl` executes; `SIGKILL` (`kill -9`) prevents both the inline `rm -f` and `cleanup_run_tmp_on_exit()`.
  2. **`stderr` / `$ERRF` on errors or `DEBUG=1`:** `_b4l_provider_call_sync()` and `_b4l_provider_call_streaming()` append `tmp_err`/`curl_err_log` to `$ERRF`; under `DEBUG=1`, `_b4l_provider_fetch_json()` prints `head -n 200 "$errf"` and `perform_request_once()` prints `head -n 50 "$RESP"` (or `20` lines in `--json-diagnostics`). If `E3` or `curl` includes sensitive data in an error body or error output, it reaches `stderr` / `$ERRF`.
  3. **User-supplied secrets inside content (`CONTENT` / `ARGS`):** secrets placed by the user in prompts or `-f` files flow into `PAYLOAD` (`TS2`), `DS4` threads (`threads/*.ndjson`), the first 35 chars of auto-generated `DS3` titles, and — if passed in positional `ARGS` without `token`/`key`/`secret` keywords — into `meta.cmd` (truncated to 256 chars by `thread_sanitize_cmd()`).
  4. **`B4L_*` prefix in `_run_clean_env()`:** `B4L_*` is in `_run_clean_env()`'s allowlist (whereas `_B4L_RT_CTX` starts with `_B4L_` and is excluded). Any custom `B4L_*` variables pass into clean subprocesses.
  5. **Trusted provider functions at runtime:** during `call_api_<p>`/`refresh_models_<p>`/`validate_key_<p>`, the loaded provider module runs inside the Core process with `_with_scoped_provider_key_export` active (required to authenticate HTTP calls).
  6. **`DEBUG=1` with atypical `model`:** `_redact_payload_summary()` does not redact a `model` value within 128 chars matching `[a-zA-Z0-9._/:+@=-]` without the 5 known prefixes.

---

#### 3.2 View B — External Modules: Installation, Verification, Loading, and `exec` Delegations `[FACT]`

**Data handled:** **Metadata** (`manifest.sha256`, `.sig`, `.pub`), executable/sourced modules (`E5`), runtime parameters (`MS1`–`MS3`). The four actual paths are represented separately:

```mermaid
flowchart TB
  subgraph PATH1["1. Installation (--install-extras)"]
    E4_SRC["E4: SRC_DIR"] -->|"find no-symlink/ctrl"| STG_IE["TS2: .extras-stage.XXXXXX\n(in dirname DEST)"]
    STG_IE -->|"Ed25519 + SHA-256 +\nclosed allowlist"| CHM_IE["chmod 700/600 +\nswap .extras-bak"]
    CHM_IE -->|"Success"| DS7_NEW["DS7 + E5 updated"]
    CHM_IE -.->|"Error/Tamper (rc=17)"| RB_IE["Backup rollback + abort"]
  end

  subgraph PATH2["2. In-process loading with staging"]
    E5_MOD["E5: openssl-helper / session-engine /\nprovider / hook / completion / man"] -->|"validate_path_security\n+_safe_copy_regular_file"| TS2_STG["TS2: .staged.* + .mf-snap.*"]
    TS2_STG -->|"verify_module_integrity\n(vendor: Ed25519+SHA-256;\nlocal: path only)"| BASH_N["bash -n\n(.sh modules only; skipped for hooks and .txt manuals)"]
    BASH_N -->|"provider: comm allowlist\nhook: 3-key parser\nvault/sess/comp: source\nman: less/cat"| CORE_RUN["Active Core (MS2/MS3)"]
    TS2_STG -.->|"Missing / BASH4LLM_VAULT_ENABLED=0\n/ BASH4LLM_SESSION_ENGINE=off"| FB["Core fallback or skip\n(rc=15 if --man* missing)"]
    TS2_STG -.->|"Tamper/Symlink/PBKDF2=0"| ERR17_2["Fail-closed rc=17"]
  end

  subgraph PATH3["3. exec delegation (--chat / --gui / --test)"]
    E5_EXEC["E5: tui-repl.sh / gui-py.sh /\nrun-all-tests.sh"] -->|"verify_module_integrity\nIN-PLACE (no staging)"| EXEC_B["exec bash (TB-5)"]
    E5_EXEC -.->|"File missing"| ERR15_3["Error rc=15"]
    E5_EXEC -.->|"Symlink/Integrity failed"| ERR17_3["Fail-closed rc=17"]
  end

  subgraph PATH4["4. Unsigned doc/template reads"]
    R_DOCS["DS7: help.txt / core-notes.sh\nDS6: templates/"] -->|"help & templates: validate_path_security\ncore-notes: non-exec awk"| CORE_DOC["Output/Text or fallback\n(missing help/check-config: rc=0; explain: rc=1; sec: rc=17)"]
  end
```

*Key path notes:*
- **Installation vs. runtime:** `--install-extras` requires the destination to be strictly inside `BASH4LLM_DIR` (Policy 5A); at runtime `BASH4LLM_EXTRAS_DIR` may reside elsewhere read-only.
- **`openssl-helper.sh` mismatch at boot:** if present with `BASH4LLM_VAULT_ENABLED=1` and out of sync with the manifest, it blocks with `rc=17` before CLI parsing (including `--version`/`--diagnostics`/`--check-config`; bypassable for inspection with `BASH4LLM_VAULT_ENABLED=0`).
- **Session Engine:** if absent or `off`, the Core uses `thread_read_window()`/`thread_append()`; if called at runtime and returning `rc=17`, the Core does **not** fall back and aborts (`rc=17`).
- **Implicit provider:** `--provider <p>` checks `vendor`, then `local`, then `builtin` (`rc=17` if `<p>` does not exist; `builtin:<p>` with `<p> != groq` fails immediately with `rc=1`).

---

#### 3.3 View C — Request / Response Pipeline (Sync, Stream A, Stream B, Batch, `dry-run`) `[FACT]`

**Data handled:** **User content**, **Responses**, **Metadata**, **Credentials** (via `_exec_curl_secure`), **Diagnostics**, **History**.

```mermaid
flowchart TB
  START["P6/P9: Anti-conflict checks (rc=15)\n+ assemble_content (E1/E4/DS6)"] --> ROUTE{"--batch ?"}

  ROUTE -->|"Yes (E4: BATCH_FILE)"| B_LOOP["P9: Per-line loop (reset state + thread window DS4)\nbuild_payload_from_vars (live or dr_bp sandbox)"]
  B_LOOP -->|"--stream"| ST_CHK
  B_LOOP -->|"Sync"| SYNC_P
  B_LOOP -.->|"item error (!=130)"| B_ERR["P5: DS4 batch-errors.log\n+ _batch_exit_rank"]

  ROUTE -->|"No (Single request)"| S_TH["Thread window (if THREAD_ID): DS4/E5 -> TS2"]
  S_TH --> BP{"DRY_RUN=1 ?"}
  BP -->|"Yes"| DR_SB["P6: TS2 dr_bp.XXXXXX sandbox\n(no *vault*/*.enc/*.dat)"]
  BP -->|"No"| LIVE_P["P6: TS2 payload.json -> .b64"]
  DR_SB --> DISP{"--stream ?"}
  LIVE_P --> DISP

  DISP -->|"No: Sync"| SYNC_P["P7: pre-hook -> TS1 rate-limit -> lock\n_exec_curl_secure -> E3 (retry MAX_RETRIES)\nextract_text -> _validate_response_syntax_file\npost-hook -> P8 finalize_and_output"]
  DISP -->|"Yes"| ST_CHK{"--validate-sml or\n--validate-regex ?"}

  ST_CHK -->|"No: Mode A"| ST_A["P7: lock + TS1 rate-limit -> _exec_curl_secure (E3)\nAWK raw tee <= 20 MiB (TS2 resp.raw; rc=15 if over)\njq realtime (+ _sanitize_ecma48_utf8 if on)\n-> E1 stdout -> HTTP/SSE check -> RESP + DS3"]
  ST_CHK -->|"Yes: Mode B\n(no --dry-run; head/ghead -c, else rc=15)"| ST_B["P7: lock + TS1 rate-limit -> _exec_curl_secure (E3)\njq E/C + AWK demux (err_flag)\nhead/ghead -c (10 MiB+1) -> TS2 stream_buf\ncheck <= 10 MiB + HTTP 2xx + !err_flag + _validate_sml/regex\n-> OK: RESP + E1 stdout + DS3 (KO: rc=13/15/16, 0 output)"]

  SYNC_P -->|"rc=0 (single or batch)"| SAVE_T["P5: _save_thread_turn\n(DS4 + DS3; skipped in DRY_RUN and on error)"]
  ST_A -->|"rc=0 (single or batch)"| SAVE_T
  ST_B -->|"rc=0 (single or batch)"| SAVE_T

  SYNC_P -->|"P8: text/raw > THRESHOLD or --save/--out"| SAVE_OUT["DS4 *-b4l-output-*.txt\nor E4 --out (tmp_save in dest_dir)"]
```

*Source-verified peculiarities:*
- **Hooks in Sync only:** `execute_isolated_hook()` runs only inside `perform_request_once()`, never in `call_api_streaming()`.
- **Buffered Mode B:** unlike Mode A (which streams tokens in real time to `stdout`), Mode B prints zero bytes to `stdout` until the entire stream (`<= 10 MiB`) passes HTTP `2xx`, `!err_flag`, `_sanitize_ecma48_utf8` (if enabled), and `_validate_response_syntax_file()`.
- **Batch vs. Sync errors:** in Batch, errors on an individual item are recorded in `DS4` (`batch-errors.log`) and do not abort subsequent lines (except `INT`/`130`); in Sync, a `perform_request_once()` failure exits directly without calling `_save_thread_turn()`.

---

#### 3.4 View D — Thread, Cache, History, and Lock Lifecycle `[FACT]`

**Data handled:** **History**, **User content**, **Responses**, **Metadata**, **Diagnostics** (`batch-errors.log`).

```mermaid
flowchart LR
  TID["E1/E2: THREAD_ID"] -->|"thread_validate_id\n+ anonymize_thread_id (SHA-256 only)"| STID["MS2: SAFE_THREAD_ID\n(rc=17 if no SHA-256)"]

  STID -->|"--init-thread / --rename / --delete"| CRUD["P5: Thread CRUD\n(HISTORY_LOCK + concurrency.lock)"]
  STID -->|"Active request"| LOCK_T["acquire_thread_lock\n(flock FD 8 or .concurrency.lockdir)"]

  LOCK_T --> SE_CHK{"E5 session-engine\nactive ?"}
  SE_CHK -->|"Yes"| E5_SE["E5: session-engine.sh\n(rc=17 -> abort; other -> fallback)"]
  SE_CHK -->|"No / fallback"| TRW["P5: thread_read_window\n(tail -n + resilient jq -s -R)"]

  TRW <-->|"lock .ndjson.lock"| DS4_TH["DS4: threads/<tid>.ndjson"]
  TRW -->|"writes"| TS2_MSG["TS2: thread-<tid>-messages.json"]
  TRW -->|"updates"| DS3_TH["DS3: ui_state/threads/<tid>.json"]

  APP["P5: thread_append / _save_thread_turn\n(rc=0 and DRY_RUN=0 only)"] -->|"atomic mkdir dedup"| TS2_DED["TS2: thread-msg-<id>.lockdir"]
  APP -->|"append under lock"| DS4_TH
  APP -->|"upsert meta + index.json"| DS3_TH

  STID <-->|"thread_cache_get / set / invalidate\n(P5 API; Core calls invalidate on delete)"| DS5_C["DS5: config/thread_cache/\n(TTL 300s; fallback b64<=112)"]
  P8_SAVE["P8/P5: save_to_history"] -->|"HISTORY_LOCK + rotate_history"| DS4_OUT["DS4: *-b4l-output-*.txt\n+ DS3 last_history.json"]
```

*Note on `DS5`:* `thread_cache_get()` and `thread_cache_set()` are library primitives provided by `P5` and available to scripts/callers sourcing the Core; in the Core's own execution path, `thread_read_window()` and `thread_append()` do not read or populate `DS5`, whereas `thread_delete_core()` invokes `thread_cache_invalidate()`.

---

#### 3.5 View E — Logging, Diagnostics, and Documentation `[FACT]`

**Data handled:** **Diagnostics**, **Metadata**.

```mermaid
flowchart TB
  EV["P1..P9: log_* / dbg events"] -->|"JSON_DIAGNOSTICS=1"| JDIAG["P2: emit_json_diagnostics -> E1 stderr"]
  EV -->|"JSON_DIAGNOSTICS=0"| TDIAG["P2: formatted text -> E1 stderr\n(filtered by DEBUG/QUIET)"]
  EV -->|"if BASH4LLM_LOG non-empty"| LAPP["P2: _log_append\n(no symlink, strip ctrl -> DS8)"]

  CLI_D["E1: --show-config / --diagnostics /\n--check-config / --explain-error"] -->|"--show-config"| SC["P4+P2: dump MS2 -> E1 stdout"]
  CLI_D -->|"--diagnostics"| DG["P2: paths + DS7 manifest count +\nE5 diagnose_tls_connection(E3) -> E1 stdout"]
  CLI_D -->|"--check-config"| CC["P1: validate_path_security(DS1 config)\n+ DS7 core-notes.sh AWK -> E1 stdout/stderr"]
  CLI_D -->|"--explain-error"| EE["P1: DS7 core-notes.sh AWK -> E1 stdout/stderr"]

  CLI_M["E1: -h/--help | --man / --man-it"] -->|"-h/--help"| HLP["P1: validate_path_security(DS7 help.txt)\n-> sed color / cat -> E1 stdout"]
  CLI_M -->|"--man / --man-it"| MAN["P1: _safe_copy -> TS2 .staged.man\n-> verify_module_integrity ->\nenv LESSSECURE=1 less / cat -> E1 stdout"]
```

---

### 4. Reader / Writer Matrix (`Data Store × Process` and `Volatile State × Process`) `[FACT]`

**Operation legend:**
- **`R`** = Read (including integrity/content verification)
- **`W`** = Write / in-place update or append
- **`R/W`** = Both read and write within the same process
- **`C/D`** = Physical file or directory creation and/or deletion
- **`—`** = No direct access from the Core process *(internal `E5` accesses are `[EXTRA-ONLY]` / `[NOT_VERIFIABLE]`)*

#### 4.1 On-Disk Stores (`DS1`–`DS8`, `TS1`–`TS2`) × Processes (`P1`–`P9`)

| On-Disk Store | P1 Boot/CLI | P2 Log/Diag | P3 Security | P4 Provider/Cfg | P5 Thread/Hist | P6 Input/Payload | P7 HTTP/Hook | P8 San/Out | P9 Batch/Inst/`exec` |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **DS1** `config/` *(config, provider, url, model)* | `C/D, R` | — | `R` *(meta/path)* | `R/W` | — | `R` *(`dry-run` copy)* | — | — | `W` *(`--set-default`)* |
| **DS2** `models/` *(`<prov>.txt`, `models.txt`)* | `C/D` | — | `R` *(meta/path)* | `C/D, R/W` | — | `R` *(`dry-run` copy)* | — | — | — |
| **DS3** `config/ui_state/` *(telemetry, thread meta)* | — | — | `R` *(meta/path)* | `W` | `C/D, R/W` | — | `W` | `R/W` | `W` *(via P5)* |
| **DS4** `history/` *(`*-b4l-output-*`, `batch-errors`, `threads/`)* | `C/D` | — | `R` *(meta/path)* | — | `C/D, R/W` | — | — | `W` *(via P5)* | `C/D, W` *(via P5)* |
| **DS5** `config/thread_cache/` *(TTL cache)* | — | — | `R` *(meta/path)* | — | `C/D, R/W` | — | — | — | — |
| **DS6** `templates/` *(user templates)* | `C/D` | — | `R` *(meta/path)* | — | — | `R` | — | — | — |
| **DS7** `extras/` *(manifest, `.sig`, `.pub`, `docs/`)* | `C/D, R` | `R` | `R` | — | — | — | — | — | `C/D, R/W` *(`--install-extras`)* |
| **DS8** `$BASH4LLM_LOG` *(optional log file)* | — | `C, W` | `R` *(meta/path)* | — | — | — | — | — | — |
| **TS1** `tmp/rates/` *(30 s rate-limit)* | `C/D` | — | `C/D, R/W` | — | — | — | — | — | — |
| **TS2** `RUN_TMPDIR` + staging + `.extras-stage/bak` | `C/D, R/W` | — | `C/D, R/W` | `C/D, R/W` | `C/D, R/W` | `C/D, R/W` | `C/D, R/W` | `C/D, R/W` | `C/D` |

#### 4.2 Volatile State in RAM (`MS1`–`MS3`) × Processes (`P1`–`P9`)

| RAM State | P1 Boot/CLI | P2 Log/Diag | P3 Security | P4 Provider/Cfg | P5 Thread/Hist | P6 Input/Payload | P7 HTTP/Hook | P8 San/Out | P9 Batch/Inst/`exec` |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **MS1** Credentials & Vault context | `C/D, R/W` *(unset + `source`)* | — | `C/D, R/W` | `R` *(scoped export)* | — | — | `R` *(key lookup)* | — | — |
| **MS2** Config, request & cache state | `R/W` | `R` | `R/W` *(`SAFE_THREAD_ID`)* | `R/W` | `R` | `R/W` | `R/W` | `R` | `R/W` |
| **MS3** Transaction, hook & diag. state | `R/W` | `R` | `R/W` | `W` *(`_B4L_LAST_HTTP_CODE`)* | — | — | `R/W` | `R/W` | `C/D, R/W` |

*Note on `P3 R (meta/path)` cells in Matrix 4.1:* these represent inode/path metadata checks (`lstat`, symlink and permission verification via `_verify_path_no_symlinks()` or `validate_path_security()`), not reading the application payload inside those files.

---

### 5. How to Use This Document

This document is designed as a **queryable map of the `v2.9.0.0` Core** to consult by thematic view or matrix, avoiding having to read the entire script.

| Goal / Context | What to Consult | What It Delivers |
| :--- | :--- | :--- |
| **Quickly understand how `bash4llm` works** | **§ 2 (Level 0)** → then **View C** (requests) and **View D** (threads/history) | End-to-end picture of inputs, processing, and outputs; for implementation details and exact line/section markers in the source, follow up in `bash4llm-arch-spec-en.md`. |
| **Security audit & Threat Modeling (e.g., STRIDE)** | **§ 1.5 (`TB-1..TB-5`)** → **View A** + **View B** + **Matrix 4.2 (`MS1`)** | Traces where credentials and untrusted inputs enter (`TB-1`, `TB-2`), which blocks fail closed (`rc=17`), where residual channels remain (`curl_hdr.*`, `DEBUG=1`, `B4L_*`, in-place `exec` checks), and which processes (`P1`, `P3`, `P4`, `P7`) touch `MS1`. |
| **Change Impact Analysis before modifying formats, paths, or variables** | Locate resource in **§ 1.2–1.3** → **Matrices 4.1 / 4.2** → matching thematic view | By picking the store (`DS*`, `TS*`) or state (`MS*`) to change, the matrix row identifies every process (`P1..P9`) that reads (`R`), writes (`W`, `R/W`), or creates/deletes (`C/D`) it. Example: changing `ui_state` (`DS3`) impacts `P4`, `P5`, `P7`, `P8`, `P9`; changing threads (`DS4`) impacts `P1`, `P5`, `P8`, `P9`, and `E5`. |
| **Failure diagnosis & error triage (`rc=13`, `15`, `16`, `17`)** | **View B** (modules/boot/perms), **View C** (HTTP/streaming/SML), **View D** (locks/threads), **View E** (logs/diagnostics) | Maps an exit code or temporary file (`TS2`) back to the exact stage where the flow aborted (e.g., `P5`/`E5` fallback, Mode B validation failure before `stdout`, `DS7` mismatch). |
| **Integration review for optional modules (`extras/` / `local-extras/`)** | **§ 1.1 (`E5`)**, **View B**, **View D (`E5`)**, and `E5` column in **§ 2** | Isolates every touchpoint between the Core and external extras (staging, `comm` allowlist, 3-key hook parser, `session-engine`, `openssl-helper`, `exec` delegations), complementing the interface contract table in `bash4llm-arch-spec-en.md`. |

---
