## Bash4LLM⁺ — Core Architecture & Security Specification

**Document Role:** Normative Architecture & Security Baseline  
**Supersedes:** *Bash4LLM Architecture Specification (Timeless Edition 2026.1)*  
**Current Reference Baseline:** Core `bash4llm` `v2.9.0.0` (`2026-12-20`, Provider API `v1`)  
**Scope:** Core Runtime (`bash4llm`) and Core-Side Boundary Contracts Toward Optional Extensions  
**Related Concrete Release Documents:**
- Architecture, section markers & extension contracts → [../bash4llm-arch-spec-en.md](../bash4llm-arch-spec-en.md)
- Data flows, trust boundaries & R/W matrices → [../graph-DFD-en.md](../graph-DFD-en.md)
- OS compatibility, packages & verification evidence → [../../COMPATIBILITY.md](../../COMPATIBILITY.md)

---

### 1. Scope, Hierarchy of Authority & Divergence Governance

#### 1.1 Hierarchy of Authority
1. **Normative Specification (this document)** defines the permanent architectural invariants, public contracts, trust boundaries, and compliance criteria that the Core MUST satisfy, except where an explicit temporary deviation is tracked in **Section 8**.
2. **Core Source Code (`bash4llm`)** is the authoritative factual source for what is actually implemented at runtime.
3. **Concrete Release Documents** (`bash4llm-arch-spec-en.md`, `graph-DFD-en.md`, `COMPATIBILITY-en.md`) describe and index the implemented release state and observed verification evidence; they MUST align with the source code.
4. **Implementation Plans & Operational Protocols** MUST yield to (1) and accurately reflect (2) and (3).

#### 1.2 Divergence & Epistemic Rules
- Every discrepancy between a normative requirement in this specification and actual code behavior MUST be identified and classified as either a **temporary exception** (tracked with mitigation and closure criteria) or an **accepted structural limit** (e.g., an inherent constraint of pure Bash or host OS semantics).
- Recording a divergence in Section 8 does **not** constitute compliance. Temporary exceptions SHALL NOT become permanent silently merely by existing in documentation; they remain open until fixed, mitigated to an accepted boundary, or formally reclassified.
- **Epistemic Truthfulness (`Inability to Verify != PASS`):** No release or compliance gate may assert functionality, security enforcement, or platform support without recorded verification evidence. Missing tests, uninspected external modules (`NOT_VERIFIABLE`), and untested platforms MUST remain explicitly reported as `UNKNOWN`.

---

### 2. Normative Compatibility Policy & Public Contracts

#### 2.1 Capability Policy & Platform Boundaries
*(Exact per-OS packages, utility counts, and verification status are maintained in `COMPATIBILITY.md`.)*
- **Shell Target:** GNU Bash `>= 4.0`. Non-Bash shells and Bash `< 4.0` MUST fail closed at bootstrap (`rc=15`).
- **Capability-Driven Bootstrap:** Required core commands MUST be resolved as physical executables via `type -P` (bypassing shell aliases, functions, and builtins), paired with functional capability probes at boot (e.g., `lstat`-capable `stat` with hard-link count support, JSON raw-file reading, extended regex, fixed-width folding, atomic temp directory creation) and fail-closed on-demand checks for optional-feature binaries.
- **Platform Inclusion / Exclusion Policy:** Designed for POSIX-capable environments (Linux, macOS with Homebrew Bash `>= 4.0`, BSDs, Termux/Android, WSL 2 on Tier-1 `ext4`/`tmpfs`, and Cygwin under per-mount `acl`/`noacl` scoping). `MSYS2`, `MinGW`, and `Git Bash` are explicitly **excluded** (`rc=15`). Managed directories on WSL 2 Tier-2/unknown mounts and Cygwin UNC paths (`//server/share`) MUST fail closed (`rc=17`). Passing probes or runtime tests on one platform NEVER certifies compatibility on another.

#### 2.2 Stable Public Contracts
1. **CLI & Input Semantics:** Positional arguments SHALL always be interpreted strictly as plain text (file input requires `-f`). Incompatible flag combinations and invalid strict boolean policies MUST fail closed (`rc=15`).
2. **Canonical Exit Codes:** `0` Success · `1` Generic error · `2` Usage / invalid diagnostic arg · `10` No API Key · `11` Bad Model · `12` Network / HTTP transport failure · `13` Parse / Validation / Base64 error · `14` No Prompt · `15` System / Temp / CLI conflict / Missing required on-demand tool · `16` API / HTTP error · `17` Security / Integrity violation · `124` Lock timeout · `130`/`143` Signal termination (`INT`/`TERM`). In batch mode, non-zero item failures resolve deterministically by security/system severity precedence (`17 > 15 > 10 > 11 > 16 > 12 > 13 > 14 > other > 0`).
3. **Output Formats:** `text`, `raw`, `json`, `pretty`, plus single-line JSONL error/diagnostic records via `--json-diagnostics`.
4. **Provider & Extension Interface (API v1):** `BASH4LLM_SUPPORTED_PROVIDER_API=1`, strict separation of `builtin`, `vendor`, and `local` trust domains, explicit opt-in hook activation, and integrity-checked `exec` handoffs.
5. **Private Directory Layout:** All Core-managed state resides under `BASH4LLM_DIR` (`config/`, `models/`, `templates/`, `history/`, `tmp/`, `var/run/`, `local-extras/`, and optional `extras/`).

---

### 3. Core Architectural & Security Invariants

1. **`[INV-1]` Core Autonomy & Failure Isolation:**
   The Core MUST operate autonomously using its embedded `builtin` provider without requiring any module in `extras/` or `local-extras/`. Absence or explicit disabling of an optional module SHALL NOT impair native Core functionality, and any failure of an active optional module MUST remain isolated to the dependent feature—except when a security or integrity violation (`rc=17`) mandates fail-closed termination. *(Baseline exception: `EXC-01`.)*

2. **`[INV-2]` Trust Domain Segregation & Fail-Closed Integrity (`rc=17`):**
   `builtin` (embedded), `vendor` (`BASH4LLM_EXTRAS_DIR`), and `local` (`BASH4LLM_LOCAL_EXTRAS_DIR`) domains SHALL remain strictly segregated.
   - `vendor` modules MUST be uniquely registered in `manifest.sha256`, match their SHA-256 digest, and pass mandatory **Ed25519** signature verification (or explicit SSHSIG) over an isolated manifest snapshot and staging copy before loading.
   - `local` modules require path-security validation without vendor signatures.
   - Installer operations (`--install-extras`) MUST target strictly inside `BASH4LLM_DIR`, enforce a closed allowlist against the signed manifest, apply least-privilege permissions, and commit via atomic swap with rollback. *(Baseline exceptions: `EXC-02`, `EXC-03`.)*

3. **`[INV-3]` Credential Protection & Bounded Exposure Surfaces:**
   Managed credentials (API keys, bearer tokens, Vault keys/passphrases) SHALL NOT be passed in `curl` `argv` (written to `0600` temp header files passed by file reference and deleted immediately after use and on interceptable exits), SHALL NOT be globally exported into the shell environment, and SHALL be scrubbed from isolated subshells alongside closure of sensitive file descriptors (`3`, `8`). Startup MUST clear high-risk shell variables (including `BASH4LLM_AUTH_TOKEN`) and disable core dumps. Top-level `api_key` fields in `stdin`/`--json-input` JSON (and disallowed fields inside `.messages[]`) and protected `PROVIDER_API_ENV_*` overrides MUST fail closed (`rc=17`). Debug payload summaries MUST redact message contents and secret prefixes.
   - *Explicit residual boundaries:* nested JSON objects outside `.messages[]` are not recursively scanned for `api_key`; user-supplied secrets inside prompt text flow into payloads, thread history, and `jq --arg` arguments (`EXC-04`); `DEBUG=1` may emit response/error excerpts to `stderr`; `B4L_*` env names cross clean subprocess allowlists (`EXC-06`); `SIGKILL` bypasses trap cleanup of in-flight temp header files.

4. **`[INV-4]` Isolated Storage & Shared-Temp Prohibition:**
   Operational Core data, credentials, payloads, network headers, and module staging/snapshots MUST NOT be written to `/tmp` or shared system temp directories. `BASH4LLM_DIR`, `BASH4LLM_TMPDIR`, and `--install-extras` destinations MUST reject forbidden shared temp roots, and `BASH4LLM_TMPDIR` MUST reside within `BASH4LLM_DIR`. Storage isolation distinguishes: (a) persistent Core stores under `BASH4LLM_DIR`, (b) intra-run runtime/staging directories (`RUN_TMPDIR`, `BASH4LLM_TMPDIR`), (c) same-filesystem atomic commit staging inside target parent directories (including user `--out` destinations), and (d) empty `0700` trap-cleaned bootstrap capability probes executed before `BASH4LLM_DIR` is established.

5. **`[INV-5]` Prohibition of Arbitrary Dynamic Code Evaluation (Zero-Eval):**
   `eval` is **strictly prohibited** in the Core (including signal trap restoration) and normatively prohibited in official `vendor` modules (uninspected Extras remain `[NOT_VERIFIABLE]`). This prohibition does not forbid: (a) controlled `source` on integrity-verified or path-validated modules, (b) controlled `exec` via clean-env subprocesses or verified delegations, (c) physical binary execution resolved via `type -P`, or (d) non-executing data parsing (`jq`, `awk`, Bash parameter expansion). Config and documentation note files MUST NOT be sourced dynamically.

6. **`[INV-6]` Path Security, Hard-Link Scope & Mount Scoping:**
   Security-checked Core paths (configuration files, templates, external modules, trust manifests, help/manual/completion assets) MUST pass segment-by-segment `lstat` symlink verification, numeric UID ownership matching (`id -u`), absence of group/world write bits (even when a parent directory has the sticky bit), SUID/SGID/sticky restrictions, and **`nlink == 1` on regular files**. User input files (`-f`, `--batch`), `--out` outputs, model catalogs, history/thread files, `core-notes.sh`, `$BASH4LLM_LOG`, and runtime temp files undergo symlink/type checks rather than `nlink == 1`. Global bypass variables (`BASH4LLM_IGNORE_SEC_CHECKS`) SHALL NOT be honored; de-escalation is restricted solely to `/proc/mounts`-classified non-POSIX mounts and the verified macOS `/var -> private/var` system symlink exception.

7. **`[INV-7]` Atomic Rename Persistence, Lock Serialization & Durability Limits:**
   Persistent Core state writes MUST stage `0600` temp files, apply `chmod 600` before `mv -f` on the destination filesystem, and serialize under exclusive locks (`flock` on Linux/WSL 2/Cygwin when available; atomic `lockdir` with PID/timestamp/`dev|ino` stale recovery on Termux/macOS/BSD or absent `flock`, with no dynamic runtime fallback from `flock` to `lockdir`). These guarantees cover **POSIX rename atomicity and writer serialization**, NOT crash/power-loss `fsync` durability. *(Baseline exception: `EXC-05`.)*

8. **`[INV-8]` Security Primitive Immutability & Clean Sourcing:**
   Core security, transport, path-validation, mount, staging, probe-init, and provider-neutral primitives—alongside resolved probe binary paths—MUST be locked against runtime overriding (`readonly -f` / `readonly`) after bootstrap initialization during direct execution (`$0`), prior to parsing untrusted CLI input or loading external provider/session/hook modules. Under `source`, caller shell options (`set -euo pipefail`, `IFS`, `umask`, `TMPDIR`) SHALL be preserved while security env clearing and `ulimit -c 0` still apply, top-level sourcing is required under `set -u`, and internal Core functions are cleaned on interactive return. *(Note: trusted `openssl-helper.sh` loads during boot prior to `readonly -f` locking.)*

9. **`[INV-9]` Deterministic Thread Pseudonymization (SHA-256 Only):**
   Thread identifiers MUST pass format validation and undergo deterministic, unsalted **SHA-256 pseudonymization** before disk persistence or rate-limit tracking (idempotent on 64-hex digests; weak hash fallbacks such as MD5 are prohibited; missing SHA-256 support MUST fail closed `rc=17`). This provides filename safety and avoids cleartext identifiers on disk, **not** irreversible anonymization: identifiers remain deterministically correlatable across thread logs, `ui_state`, cache, rate-limit markers, and batch error logs, and low-entropy IDs remain vulnerable to dictionary enumeration.

10. **`[INV-10]` Mandatory vs. Conditional Transport, Validation & Sanitization:**
    - *Mandatory:* HTTPS-only transport (`--proto '=https'`, `--proto-redir '=https'`, `--max-redirs 0`, loopback `http://` opt-in only), binary/UTF-8/C0/C1/Bidi input validation on `-f`/`--batch`/`stdin`/`--json-input`, size bounds across inputs/templates/streams, and fail-closed Vault enforcement (`BASH4LLM_REQUIRE_VAULT=1` -> `rc=17` when missing/disabled/uninitialized/lacking PBKDF2 on live key-requiring flows).
    - *Conditional:* `--sanitize` is **opt-in in Core CLI (`default=0`)** and enables stateful ECMA-48/C0/C1/Bidi/UTF-8 output filtering; `--validate-sml` (`SML v2.0`, including byte invariance under sanitization) and `--validate-regex` enforce structural/lexical rules and trigger **Mode B** buffered validation (`<= 10 MiB` before `stdout` emission) when combined with `--stream`. Structural validation does not guarantee semantic correctness or protection against prompt-injection payloads. `DRY_RUN=1` exempts network, API key/Vault checks, and rate limiting.

---

### 4. Core Design Principles & Boundary Contracts for Extras

- **Authoritative Primitives per Domain:** HTTP transport (`_exec_curl_secure` + `_run_clean_env`), module/path trust (`verify_module_integrity` + `_verify_path_no_symlinks`), OpenAI-compatible provider logic (`P-NEUTRAL` helpers), and same-FS `0600` atomic persistence under lock serve as single authoritative paths.
- **Runtime Command Resilience & Scope of `type -P`:** Boot-time `type -P` verifies that a command resolves to a physical executable rather than an alias, function, or builtin; it does **not** verify binary checksums/signatures or prevent `PATH` poisoning prior to process launch. Post-init resilience relies on locked probe paths and `_run_clean_env()` (`exec` bypassing shell functions/aliases with a sanitized environment).
- **Decoupled Validation vs. Hooks:** Native syntax validation and sanitization live in Core; semantic safety hooks are strictly explicit opt-in (`BASH4LLM_HOOK_MODULE`) and communicate only through non-evaluated allowlisted variables.
- **Core-Side Boundary Contract for Optional Extensions:**
  1. No Core code path may make any Extra a mandatory runtime dependency.
  2. No Extra may activate implicitly without explicit configuration/CLI request or manifest verification (`vendor`).
  3. No Extra may overwrite Core-reserved primitives or bypass Core trust-domain checks.
  4. Extras MUST honor Core input/output, signal, and exit-code contracts (`rc=17` security violations always propagate fail-closed).
  5. Extra failures MUST be isolated so equivalent native Core features remain unaffected when the Extra is absent or disabled.
  *(Broader lifecycle/product governance for Extras—such as functional value-add justification, dependency manifests, internal persistence schemas, and deprecation of duplicates—is out of scope here and belongs in a dedicated Extras governance document.)*

---

### 5. Concrete Baseline Mapping (`v2.9.0.0` Reference Index)

| Normative Area | Baseline Implementation in Core `v2.9.0.0` | Detailed Reference |
| :--- | :--- | :--- |
| **System & Capabilities** | Bash `>= 4.0` gate, 30 physical binaries + `printf`, `stat`/`gnustat`/`gstat` (`nlink`), `jq`/`sed`/`fold`/`mktemp` boot probes, on-demand `head -c`/`stty`/`comm`/`readlink`/`flock`/SHA-256/`ssh-keygen`, OS exclusions. | `COMPATIBILITY.md` §§ 1–2; `bash4llm-arch-spec-en.md` §§ 2.2, 4.1 |
| **Autonomy & Modules (`INV-1`, `INV-2`)** | Built-in `groq` + 11 `P-NEUTRAL` helpers; `vendor`/`local` domains; `.mf-snap` + Ed25519/SSHSIG + SHA-256; Policy 5A `--install-extras`. | `bash4llm-arch-spec-en.md` §§ 3.4, 4.3, 7; `graph-DFD-en.md` § 3.2 |
| **Secrets & Zero-Eval (`INV-3`, `INV-5`)** | `_exec_curl_secure` (`0600` `-H @file`), `_run_clean_env`, `_strip_secret_vars`, `_restore_trap_no_eval`, top-level `api_key` block, `comm`/3-key parsers. | `bash4llm-arch-spec-en.md` §§ 3.1, 3.2, 3.5; `graph-DFD-en.md` § 3.1 |
| **Storage, Paths & Locks (`INV-4`, `INV-6`, `INV-7`)** | Forbidden temp roots, `_verify_path_no_symlinks` FSM, `validate_path_security` (`nlink == 1`), `/proc/mounts` WSL/Cygwin scoping, `atomic_write`, `flock` vs `lockdir`. | `bash4llm-arch-spec-en.md` §§ 3.3, 3.6, 6; `graph-DFD-en.md` §§ 1.2, 3.4 |
| **Guards & Threads (`INV-8`, `INV-9`)** | `_lock_security_guards()` on `$0`, `_cleanup_sourced_env()`, `thread_validate_id` + SHA-256 `anonymize_thread_id`. | `bash4llm-arch-spec-en.md` §§ 3.6, 4.2, 4.4; `graph-DFD-en.md` § 3.4 |
| **Transport & Validation (`INV-10`)** | HTTPS strict + loopback opt-in, `validate_file_input`, `--sanitize` (`_sanitize_ecma48_utf8`), Mode A (`20 MiB`) / Mode B (`10 MiB` + `head -c`), `_validate_sml_file` (`SML v2.0`), Vault Core policy (`B4LV2` details in `OPENSSL-HELPER.md`). | `bash4llm-arch-spec-en.md` §§ 3.2, 3.7, 5, 7; `graph-DFD-en.md` § 3.3 |

---

### 6. Threat Model, Trust Assumptions & Pure-Bash Structural Limits

#### 6.1 Threat Scope
- **In Scope:** Secret leaks via `argv`, exported env vars, or inherited FDs; post-boot alias/function/command hijacking; symlink/hard-link/tampered module substitution; pre-load TOCTOU reduced via staging; terminal escape / C1 / Bidi injection; JSON `api_key` and `PROVIDER_API_ENV_*` smuggling; WSL Tier-2 and Cygwin UNC exposure; cleartext thread PII in filenames; local request flooding (`--thread` + `BASH4LLM_RATE_LIMIT`).
- **Out of Scope:** Malicious `root` or concurrent same-UID attacker; process memory / `ptrace` inspection; compromised kernel, `libc`, or `bash` binary; semantic LLM prompt injection bypassing syntactic/schema validation; shared network filesystems lacking atomic lock semantics.

#### 6.2 Trust Assumptions
- Host OS kernels enforce `0600`/`0700` DAC permissions on POSIX mounts (and WSL Tier-1 / Cygwin `acl` mounts); `/proc/mounts` accurately reflects mount type and options.
- Bash `>= 4.0` and verified core/cryptographic utilities behave per specification.

#### 6.3 Accepted Pure-Bash Structural Limits
1. **TOCTOU without kernel dirfd primitives:** Lack of `openat2`/`O_NOFOLLOW`/`fstat`/`renameat2` leaves residual same-UID/`root` race windows prior to staging copy, during `--install-extras` commit, and on `lockdir` recovery.
2. **`lockdir` OS ambiguity:** Subject to PID reuse and cross-UID `kill -0` `EPERM`.
3. **Uncatchable signals (`SIGKILL`):** `kill -9` bypasses `EXIT`/`INT`/`TERM` traps, potentially leaving `curl_hdr.*` or `RUN_TMPDIR` on disk.
4. **No `fsync` / physical erasure:** Pure Bash cannot force hardware durability on crash or guarantee block erasure on COW/journaling/flash (`F2FS`) storage.
5. **Shell sourcing constraint & `readonly TMPDIR`:** Under `set -u`, `source` works at top-level only (`declare -A` scoping); `readonly TMPDIR` fails closed (`rc=15`) when subprocess isolation must override `TMPDIR`.

---

### 7. Definition of Done (DoD) & Verification Matrix

Compliance for any release is evaluated across seven distinct gates; passing one gate or one platform NEVER implies passing another (`Inability to Verify != PASS`):

1. **Normative Compliance:** All `INV-1`..`INV-10` invariants and Section 4 boundary contracts hold, with any deviation formally logged in Section 8.
2. **Static Verification:** `bash -n` passes on Bash `>= 4.0`; `ShellCheck` adds zero unmitigated warnings over baseline; Zero-Eval scan confirms zero `eval` calls in Core.
3. **Functional Verification:** CLI parsing, anti-conflict gates, `dry-run` sandbox, Sync/Mode A/Mode B streaming, Batch ranking, and thread/history persistence pass without regression against the repository suite (`tests/smoke.sh` and `tests/regression_tests.sh`; live API, streaming, `flock`, and untested-OS flows remain `UNKNOWN` until exercised on each target host).
4. **Security Verification:** Demonstrated absence of managed credentials in `curl` `argv`/env/FDs/`DEBUG` summaries/logs; fail-closed `rc=17` on missing/invalid Ed25519 signature, SHA-256 mismatch, symlinks, `nlink != 1`, disallowed URLs, WSL Tier-2, Cygwin UNC, JSON `api_key`, and protected env overrides.
5. **Platform Verification:** Each target OS/architecture is evaluated independently against `COMPATIBILITY.md`; any OS lacking full end-to-end runtime verification remains `UNKNOWN`.
6. **Documentation Verification:** Normative specification, concrete architecture (`bash4llm-arch-spec-en.md`), DFD (`graph-DFD-en.md`), and `COMPATIBILITY.md` align verbatim with the source code and preserve epistemic qualifiers.
7. **Exception Governance:** Every open exception in Section 8 has a documented rationale, active mitigation, and verifiable closure criterion.

---

### 8. Known Temporary Architectural Exceptions (`v2.9.0.0` Baseline)

#### 8.1 Temporary Exceptions & Asymmetries

| ID | Affected Req. | Actual `v2.9.0.0` Behavior | Nature | Motivated Risk | Current Mitigation | Closure Criterion | Status |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **EXC-01** | `INV-1` | If `extras/security/openssl-helper.sh` is present on disk with `BASH4LLM_VAULT_ENABLED=1` and out of sync with `manifest.sha256`, boot fails (`rc=17`) before `--version`, `--diagnostics`, `--check-config`, or Vault-less runs. | Architectural asymmetry / operational friction | Blocks read-only CLI inspection and native non-Vault runs when an optional Vault file is stale/corrupted, though it prevents running with a tampered module on disk. | `BASH4LLM_VAULT_ENABLED=0` disables loading for inspection; `--install-extras` skips Vault loading automatically. | Load `openssl-helper.sh` lazily after non-Vault early CLI exits and only when Vault is actually invoked or unlocked. | Open |
| **EXC-02** | `INV-2` | `--chat`/`--tui` and `--gui`/`--webapp` run `verify_module_integrity()` in-place on the target script before `exec bash`, without a staging copy. | Hardening asymmetry | Leaves a narrow same-UID/`root` TOCTOU window between verification and `exec bash`; however, a same-UID/`root` attacker could already alter the Core script itself. | Full `validate_path_security` + Ed25519 + SHA-256 verification before `exec`; required because scripts resolve sibling assets (`langs/`, `main.py`) via physical directory. | Stage entire verified module directory or decouple asset directory env passing so staged entrypoint copies resolve siblings safely. | Open |
| **EXC-03** | `INV-2`, `INV-10` | `execute_isolated_hook()` omits `bash -n` prior to subshell sourcing, and hooks execute only in `perform_request_once()`, not in `call_api_streaming()`. | Diagnostic / functional asymmetry | Syntax errors in hooks fail silently in subshell (`2>/dev/null`) rather than via `bash -n`; streaming users with `BASH4LLM_HOOK_MODULE` set do not trigger hooks. | Hooks are explicit opt-in, Ed25519/SHA-256 verified via staging copy, scrubbed of secrets, and bounded by a 3-key non-eval parser; streaming enforces syntax via `--validate-sml`/`--validate-regex`. | Add `bash -n` check in `execute_isolated_hook()` and either support hooks in streaming or explicitly reject hook + `--stream` (`rc=15`). | Open |
| **EXC-04** | `INV-3` | `thread_append()` and `_thread_meta_upsert_locked()` pass `$content` / `$title` (first 35 chars) via `jq --arg` (`argv`), unlike payload builders (`--rawfile`). | Secret-isolation asymmetry | User-entered secrets placed inside prompt content briefly appear in `jq` `argv` during thread persistence (in addition to on-disk thread NDJSON). | API credentials are never stored in `$content`; `thread_sanitize_cmd()` strips env assignments and `token`/`key`/`secret` words in `meta.cmd`; `jq` executes under `_run_clean_env`. | Switch `thread_append()` and `_thread_meta_upsert_locked()` to `--rawfile` temp files inside `RUN_TMPDIR`. | Open |
| **EXC-05** | `INV-7` | `atomic_write()` falls back to `mktemp` in `$BASH4LLM_TMPDIR` if creating a temp file in `$destdir` fails, and pure Bash provides no `fsync`. | Persistence asymmetry | If `$destdir` resides on a different mount than `BASH4LLM_TMPDIR`, `mv -f` degrades from atomic rename to cross-FS copy; power loss lacks `fsync`. | Standard Core state (`config/`, `models/`, `ui_state/`) shares `BASH4LLM_DIR` filesystem; `lock_exec` serializes writers; `--out` uses `$dest_dir` directly in `finalize_and_output()`. | Remove cross-FS fallback in `atomic_write()` (fail closed `rc=15` if `$destdir` is not writable for same-FS `mktemp`). | Mitigated |
| **EXC-06** | `§ 2.2`, `INV-3`, `INV-6` | Minor guard asymmetries: `JSON_DIAGNOSTICS` defaults silently to `0` on invalid values; `_extract_notes_section()` skips `validate_path_security`/Ed25519 on `core-notes.sh`; `--dry-run --chat` is not blocked; implicit unknown `--provider` exits `rc=17` instead of `rc=1`; `B4L_*` prefix passes `_run_clean_env()` allowlist; `perform_request_once "$@"` / `exec bash "$tui_script" "$@"` receive empty `"$@"`; `BASH4LLM_HEAD_C_BIN` is `readonly` without `export`. | Minor asymmetries / technical debt | Low security impact (`core-notes.sh` is never sourced/executed; Vault context uses `_B4L_RT_CTX` which is excluded from `B4L_*`; implicit unknown provider still fails closed). | Non-executing AWK read on `core-notes.sh`; `_B4L_*` naming convention for secret runtime context; fail-closed behavior preserved. | Normalize strict env parsing, reject `--dry-run --chat` (`rc=15`), fail unknown implicit provider at resolution (`rc=1`), tighten `B4L_*` allowlist, and apply `validate_path_security` to `core-notes.sh`. | Open |

#### 8.2 Distinction from Accepted Structural Limits
Inherent constraints of pure Bash and host OS semantics (TOCTOU prior to staging, `lockdir` PID reuse/`EPERM`, `SIGKILL` trap bypass, absence of hardware `fsync`/flash block erasure, top-level-only `source` under `set -u`, and `readonly TMPDIR -> rc=15`) are **not** temporary exceptions; they are documented permanently in **Section 6.3**.
