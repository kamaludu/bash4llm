[![Logo 320](docs/img/bash4llm320.png "Logo bash4llm")](README-en.md)

# Security Policy for Bash4LLM⁺ [🇮🇹](SECURITY.md) 🇬🇧

This document describes the threat model, filesystem assumptions, built-in security mitigations, known limitations, and procedures for vulnerability reporting.

---

## 1. Supported versions

Maintenance and security patch releases are provided exclusively for the latest stable version on the `main` branch of the repository (currently Core **`v2.9.0.0`**).

---

## 2. Threat Model

Bash4LLM⁺ is designed to operate in controlled **single-user** contexts:
* Personal desktop computers and laptops (Linux, macOS with Homebrew Bash >= 4.0, FreeBSD/OpenBSD/NetBSD/DragonFly BSD).
* Dedicated servers, private compute nodes, or single-owner containers.
* Sandboxed local terminals such as Termux on personal Android devices *(the only environment empirically tested so far on `aarch64` / Bash 5.3.20 / `lockdir`; other target OSes `[UNKNOWN]`)*.
* **WSL 2** environments on **Tier-1 (`ext4`/`tmpfs`)** filesystems or **Cygwin** (`acl`/`noacl`, without UNC `//` paths).

Bash4LLM⁺ is **not designed** for (and explicitly rejects):
* Shared multi-tenant server environments where concurrent users have write access to the working directory.
* Execution by `root` in exposed network contexts.
* **MSYS2 / MinGW / Git Bash** (`rc=15`), **Bash < 4.0** (including macOS `/bin/bash 3.2`), or non-Bash shells (`rc=15`).
* Managed directories (`BASH4LLM_DIR`, etc.) on **WSL 2 Tier-2 (`drvfs`/`9p`/`virtiofs`)** mounts, rejected fail-closed (`rc=17`).

### Filesystem security assumptions
The runtime assumes that:
1. The user executing the script is the exclusive owner (matching numeric UID) of `bash4llm.d/` and its files, with no group/world write permissions, no symlinks (sole controlled exception on macOS for `/var -> private/var` owned by UID 0), and **`nlink == 1` on every regular file** (incompatible with hardlink-based copies/backups such as `cp -l`).
2. External `vendor` modules in `extras/` originate from verified sources, appear in `extras/manifest.sha256` (closed allowlist during `--install-extras`), and pass mandatory **Ed25519** signature verification (`manifest.sha256.sig` + `official-ed25519.pub`). Unsigned user modules reside in the separate `local-extras/` domain (`--provider local:<name>`), verified via `validate_path_security`.
3. The RAM memory space of the user process is not accessible to unprivileged local users.

---

## 3. Built-in security mitigations

### Credential redaction (`argv`), clean environment (`_run_clean_env`), and strict HTTPS
All HTTP calls are routed through `_exec_curl_secure()`. API keys and authorization headers are written exclusively to a private `0600` temp file (`hdr_file` inside `RUN_TMPDIR`/`BASH4LLM_TMPDIR`), passed to `curl` via `-H @"$hdr_file"` inside a sanitized subshell (`_run_clean_env`, which strips non-whitelisted variables and closes file descriptors `3` and `8`), and removed immediately after the request; credentials **never appear in `argv`** (`ps aux` / `/proc/<pid>/cmdline`). URLs are validated by `_validate_provider_url()` enforcing `--max-redirs 0` and `--proto '=https'` (HTTP is permitted on loopback only when `BASH4LLM_ALLOW_INSECURE_LOOPBACK=1`). At startup, `BASH4LLM_AUTH_TOKEN` and high-risk variables (`BASH_ENV`, `ENV`, `CDPATH`, `GLOBIGNORE`, `PS4`, etc.) are removed via `unset`, and key/vault variables remain unexported (`export -n`).

### Prevention of Remote Code Execution (RCE)
Bash4LLM⁺ never evaluates or executes model text output inside the shell. When using the optional WebApp GUI module, security headers further enforce `Content-Security-Policy: default-src 'none'`, `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store`, Host/Origin/`Sec-Fetch-Site`/CSRF validation, zero `innerHTML` usage in `app.js`, CLI option-injection blocking, and NUL-delimited `stdin` secret passing to the Core.

### Full Zero-Eval Design (`_restore_trap_no_eval`)
In accordance with the system architecture ([Architecture Specification](docs/timeless/timeless-arc-spec.md)), the Core contains zero `eval` constructs: signal trap restoration also operates without `eval` via `_restore_trap_no_eval()`. Hook execution (`execute_isolated_hook`) and documentation parsing (`_extract_notes_section`) rely on deterministic whitelist and AWK parsers.

### Temporary file isolation and runtime prohibition on `/tmp`
All application data, payloads, headers, and responses reside strictly under `BASH4LLM_TMPDIR` / `RUN_TMPDIR` inside `bash4llm.d/tmp/` (`0700` directories, `0600` files, `umask 077`); `_tmpf` and startup checks forbid `/tmp`, `/var/tmp`, `/dev/shm`, `/private/tmp`, `/data/local/tmp`, and `$PREFIX/tmp` via `_is_forbidden_tmp_root()`. *(During initial startup before runtime use, only the stateless boot probes `_probe_mktemp_dir`/`_probe_stat_candidate` test `mktemp -d` and `stat` capability by creating and immediately removing an empty `0700` directory).*

### Isolated module loading, mandatory Ed25519 snapshot, and whitelist (Fail-Closed)
All `vendor` artifacts in `extras/` are verified by `verify_module_integrity()`: sourced/read modules (providers, hooks, `openssl-helper.sh`, `session-engine.sh`, `bash4llm-completion.sh`, `manual-*.txt`) are copied to staging first without following symlinks via `_safe_copy_regular_file()`, whereas `exec bash`-delegated entrypoints (`gui-py.sh`, `tui-repl.sh`) are verified in-place prior to `exec`:
1. `validate_path_security()` check on path, UID, permissions, symlinks, and `nlink == 1`.
2. Snapshot of `manifest.sha256`, `manifest.sha256.sig`, and `official-ed25519.pub` inside `BASH4LLM_TMPDIR`, **always mandatory** **Ed25519** signature verification (`_verify_manifest_signature` via OpenSSL `pkeyutl -rawin` or `ssh-keygen -Y verify`), and unique SHA-256 verification.
3. For external providers: API contract check (`BASH4LLM_SUPPORTED_PROVIDER_API=1`), secret stripping (`_strip_secret_vars`) in an isolated subshell, and function whitelist filtering via `comm -13` (preventing function hijacking).

Any missing/invalid signature, tampering, or policy violation halts execution fail-closed with exit code `17` (`BASH4LLM_ERR_SEC`).

### Protection of runtime guard functions (`readonly -f`)
At the end of Core initialization, `_lock_security_guards()` marks **54** critical functions as `readonly -f` (including `_exec_curl_secure`, `verify_module_integrity`, `_verify_path_no_symlinks`, `validate_path_security`, `atomic_write`, `check_local_rate_limit`, `read_secure_input`, `enforce_network_policy`, `execute_isolated_hook`, `_safe_copy_regular_file`, `_run_clean_env`, `_strip_secret_vars`, `_restore_trap_no_eval`, mount/WSL2/Cygwin/lstat helpers, and the 11 shared `_b4l_provider_*` helpers), along with `BASH4LLM_STAT_BIN`, `BASH4LLM_STAT_DIALECT`, and `BASH4LLM_HEAD_C_BIN`.

### Local API key encryption (`B4LV2` Encrypt-then-MAC) and Vault enforcement
The optional OpenSSL module (`--vault`) protects API keys under a **`B4LV2` Encrypt-then-MAC** scheme: master and recovery keys encrypted in `keys.enc` / `keys.rec` (`pbkdf2-sha512`, `220000` iterations) and encrypted data store in `keys.dat` with separate keys derived via HMAC-SHA256 (RFC 2104) and constant-time MAC verification prior to `enc -d`. Passphrases are passed via `-pass fd:3` (zero `env:`/`argv`), with zero weak PRNG fallbacks and fail-closed exit (`rc=17`) if PBKDF2 is unavailable. Supports in-RAM session unlock (`. ./bash4llm` with `_B4L_RT_CTX`) and strict enforcement via `BASH4LLM_REQUIRE_VAULT=1`. In the WebApp GUI, `/api/vault/unlock` is rate-limited and runs `B4LV2` IPC via the Ed25519-verified Core; the GUI shuts down automatically after 30 minutes (`1800s`) of inactivity.

### PII anonymization of Thread IDs (SHA-256 only)
Before any disk operation, `anonymize_thread_id` validates the identifier (`thread_validate_id`, charset `[A-Za-z0-9._-]{1,128}`, excluding `.` and `..`) and converts it strictly via **SHA-256** (`sha256sum`, `openssl`, or `shasum`; the legacy MD5 fallback has been removed and missing SHA-256 tooling returns `rc=17`).

### Local sliding-window Rate Limiting
`check_local_rate_limit` enforces a configurable limit (`BASH4LLM_RATE_LIMIT`, 30-second window per thread under `tmp/rates/` protected by `lock_exec`). When set to a positive integer, `--thread` is required (`rc=15` if missing) and exceeding the threshold blocks execution with `rc=17` (`BASH4LLM_AUTH_TOKEN` is unset at startup and never bypasses rate limits).

### File input validation and binary / UTF-8 filtering
Before processing files read via `-f`, `--batch`, or JSON/stdin inputs (bounded by `BASH4LLM_MAX_INPUT_BYTES`, default 10 MiB), `validate_file_input` checks that the input contains no NUL bytes, C0/C1 control characters, Bidi overrides, or malformed UTF-8 sequences, blocking anomalies (`rc=17`). Positional CLI arguments are never treated as file paths.

### Output Sanitization, Mode A/B Streaming, and Deterministic Extensions
The `--sanitize` flag runs the Core's built-in stateful `_sanitize_ecma48_utf8` filter (ECMA-48, C0/C1, Bidi, and RFC 3629 UTF-8), while `extras/security/output-sanitizer.sh` is available separately as an opt-in post-filter. The Core also supports `--validate-sml` (SML v2.0), `--validate-regex`, Mode A (`20 MiB`) and Mode B (`10 MiB` with `head`/`ghead -c`) streaming, explicit opt-in hook `BASH4LLM_HOOK_MODULE=sml-gate`, and `--json-diagnostics`.

### Secure interactive input handling on TTY
Manual API key entry occurs on `/dev/tty` via `read_secure_input` with terminal echo disabled (`stty -echo` restored on `EXIT`/`INT`/`TERM`). The captured key remains unexported (`export -n`) in the active process memory only (temporarily exported solely around provider calls in `_with_scoped_provider_key_export`, never propagated to `_run_clean_env`) and is never written to shell history files.

### Portable locking (`flock` vs `lockdir`)
On Linux, WSL 2, and Cygwin, concurrency uses `flock`; on Termux (Android), macOS, and BSD, an atomic directory-based mechanism (`mkdir` `.lockdir`) is used with PID and file-identity-verified stale lock recovery.

---

## 4. Known limitations

* **POSIX filesystem race window (TOCTOU) and pure-Bash limits:** Pure Bash lacks kernel-level atomic primitives such as `openat2`/`O_NOFOLLOW`/`fstat` or `renameat2`; a theoretical TOCTOU window therefore remains open against concurrent same-UID or `root` processes, alongside residual limits in `.lockdir` (PID reuse or cross-UID `kill -0` `EPERM`) and cloud-only dehydrated NTFS placeholders on Windows (`[NOT_VERIFIABLE]`). Risk is mitigated via `0700` directories, `dev|ino` checks, `_safe_copy_regular_file`, and `0600` staging snapshots.
* **Hardlink incompatibility (`nlink != 1`):** `validate_path_security` rejects regular files with `nlink != 1` (breaking backups or deduplication using `cp -l` / `rsync --link-dest` inside managed folders).
* **Debug mode and `RUN_TMPDIR` preservation:** `--debug` (`DEBUG=1`) still redacts payload summaries (`_redact_payload_summary`) and cleans up `RUN_TMPDIR` on exit; temporary files are preserved **only** when `DEBUG_PRESERVE=1` is explicitly set (avoid in production).
* **Cross-platform test coverage:** Runtime behavior has so far been verified on **Termux `aarch64` (Bash 5.3.20 / `lockdir`)**; execution on Linux, macOS, WSL 2, Cygwin, and BSD is classified `[UNKNOWN]`.
* **Ed25519 trust model without pinning (`official-ed25519.pub`):** The Core does **not** embed a pinned public key (pinning inside a locally editable Bash script would create a false sense of security). SHA-256 + Ed25519 verification protects **internal bundle integrity** against the installed public key, **not** origin provenance against an attacker able to jointly replace `bash4llm` or `manifest.sha256` + `.sig` + `official-ed25519.pub`. Always verify the public key SHA-256 fingerprint out-of-band against an independent official channel (the fingerprint printed by `--install-extras` is trustworthy only on an unmodified Core) and apply the OS protections in Section 6. During key rotation, verify both old and new fingerprints in the official release.
* **Ephemeral token limits (`extras/auth/auth_helper.py`, Phase 1a):** Ephemeral access tokens are not stored in the `B4LV2` Vault, and `BASH4LLM_REQUIRE_VAULT=1` blocks them with no environment-variable bypass (`rc=17`). Any `refresh_token` is always discarded. Residual risks: exposure in `/proc/<pid>/environ` of the calling `bash4llm` process (same UID/`root`) in Phase 1a, `hdr_file` (`0600`) temporary file written by `_exec_curl_secure()` during `curl`, immutability of `str`/`bytes` on the CPython heap, lack of cleanup on `SIGKILL`/OOM, and inability to guarantee physical block erasure on flash/F2FS/COW/swap storage.

---

## 5. Recommendations for secure configuration

1. **Installation in reserved user directory (strictly on an `ext4`/`tmpfs` partition on WSL 2):**
   ```sh
   mkdir -p "$HOME/.local/bin"
   cp bash4llm "$HOME/.local/bin/"
   chmod 700 "$HOME/.local/bin/bash4llm"
   ```
2. **Restrictive permissions on data folder:**
   ```sh
   chmod 700 "$HOME/bash4llm.d" "$HOME/bash4llm.d/config"
   chmod 600 "$HOME/bash4llm.d/config/config"
   ```
3. **Activation of recommended security policies:**
   ```sh
   export BASH4LLM_REQUIRE_VAULT=1  # Forces exclusive use of the B4LV2 encrypted Vault
   export BASH4LLM_RATE_LIMIT=10    # Limits to 10 requests per 30s (requires --thread)
   ```
   *(Ed25519 signature verification of the `extras/` manifest is always mandatory in Core `v2.9.0.0`, requiring no extra toggle).*
4. **Periodic configuration check and system/TLS diagnostics:**
   ```sh
   ./bash4llm --check-config
   ./bash4llm --diagnostics
   ```

---

## 6. Protection of main executable

To prevent unauthorized modifications to the main script by unprivileged processes in the system, appropriate permissions and immutability controls can be applied:

### Linux (GNU/Linux)
```bash
sudo chown root:root /path/to/bash4llm
sudo chmod 755 /path/to/bash4llm
sudo chattr +i /path/to/bash4llm
```

### macOS / BSD
```bash
sudo chown root:wheel /path/to/bash4llm
sudo chmod 755 /path/to/bash4llm
sudo chflags schg /path/to/bash4llm
```

### Termux (Android)
```bash
chmod 500 ~/bash4llm
```

### WSL 2 / Cygwin
```bash
setfacl -b /path/to/bash4llm 2>/dev/null
chmod 755 /path/to/bash4llm
```
* On **WSL 2**, all managed directories (`BASH4LLM_DIR`, etc.) must reside on a Tier-1 filesystem (`ext4` or `tmpfs`, e.g., under `~`); `drvfs`/`9p`/`virtiofs` mounts are rejected (`rc=17`). On **Cygwin**, UNC paths (`//`) are rejected and `BASH4LLM_IGNORE_SEC_CHECKS` is ignored (de-escalation to `WARN` applies automatically only on permitted non-POSIX mounts such as WSL 2 Tier-2 without `metadata` or Cygwin `noacl`/FAT).

---

## 7. Vulnerability reporting (Responsible Disclosure)

In case of discovering potential security vulnerabilities in the Core or extended modules, please send a confidential report.

* **Email:** `opensource@cevangel.anonaddy.me`
* **Subject:** `[Bash4LLM Security Report]`

Information required in the report:
1. Technical description of the vulnerability.
2. Reproduction procedure or Proof of Concept (PoC).
3. Impact assessment and any proposed remediation.

Initial analysis will be initiated within 72 hours of receiving the report, coordinating patch release prior to any public disclosure.
