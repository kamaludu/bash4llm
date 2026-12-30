[![Logo 320](docs/img/bash4llm320.png "Logo bash4llm")](README.md)

[![License: GPLv3](https://img.shields.io/badge/License-GPLv3-green.svg)](LICENSE) [![Latest Release](https://img.shields.io/github/v/release/kamaludu/bash4llm?sort=semver&style=flat&color=4EAA25&label=version&labelColor=2B2B2B&logo=gnu-bash&logoColor=white)](https://github.com/kamaludu/bash4llm/releases) [![CLI](https://img.shields.io/badge/CLI-green?&logo=gnu-bash&logoColor=grey)](#) [![Bash](https://img.shields.io/badge/TUI-Bash4LLM-4EAA25?style=flat-square&logo=gnu-bash&logoColor=white)](extras/chat/SPEC-TUI.md) [![WebApp](https://img.shields.io/badge/GUI--WebApp-Python--3.10+-007acc?style=flat-square&logo=python&logoColor=white)](extras/README.md#english-section)
  

<!-- Release & General CI Badges -->
[![ShellCheck](https://github.com/kamaludu/bash4llm/actions/workflows/shellcheck.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/shellcheck.yml)
[![Smoke Tests](https://github.com/kamaludu/bash4llm/actions/workflows/smoke.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/smoke.yml)
[![Cross-Platform Tests](https://github.com/kamaludu/bash4llm/actions/workflows/cross-platform.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/cross-platform.yml)
[![Bash Compatibility](https://github.com/kamaludu/bash4llm/actions/workflows/bash-compatibility.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/bash-compatibility.yml)  

<!-- Core Hardening & Security Audits (Strictly targeting bash4llm executable) -->
[![API Chaos & Resilience Mock Suite](https://github.com/kamaludu/bash4llm/actions/workflows/api-mock-chaos.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/api-mock-chaos.yml)
[![Extras SHA-256 Manifest Integrity](https://github.com/kamaludu/bash4llm/actions/workflows/extras-integrity-manifest.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/extras-integrity-manifest.yml)
[![Security & Process List Leak Audit](https://github.com/kamaludu/bash4llm/actions/workflows/security-hardening.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/security-hardening.yml)
[![Sourcing Isolation & Namespace Audit](https://github.com/kamaludu/bash4llm/actions/workflows/sourcing-isolation.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/sourcing-isolation.yml)
[![Section Marker Integrity Audit](https://github.com/kamaludu/bash4llm/actions/workflows/section-integrity.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/section-integrity.yml)  
> 🛡️ **Core Verification Note:** The bottom row of security, sourcing isolation, section integrity, and API chaos badges executes **strictly and exclusively** on the `./bash4llm` executable core file to guarantee Zero-Leakage, Flat Architecture compliance, and Superior Resilience.

# Bash4LLM⁺ [🇮🇹](README.md) 🇬🇧

A Bash wrapper (`v2.9.0.0`) for secure interfacing with LLM APIs. It includes a built-in default provider (`groq`, OpenAI-compatible) and is extensible to additional providers via add-on modules (`gemini`, `huggingface`, `mistral`, `openrouter`, plus local modules `local:<name>`). It offers three interaction modes: direct command-line execution (**CLI**) and a fullscreen interactive terminal (**TUI REPL**) — both native in Bash 4.0+ —, as well as a local browser-based graphical interface (**WebApp GUI**) provided as an optional extension (requires Python >= 3.10).

The project Core (`./bash4llm`) is a single standalone Bash script relying solely on standard system dependencies (Bash >= 4.0, `printf`, `stat`/`gnustat`/`gstat`, `curl`, `jq >= 1.6`, POSIX/core utilities), requiring no compilation or Python/Node runtime for CLI and TUI.

Target compatibility: Linux (Debian/Ubuntu/Fedora), macOS (Homebrew Bash >= 4.0; `/bin/bash 3.2` excluded), WSL 2 (Tier-1 `ext4`/`tmpfs` filesystems only for managed directories), Cygwin (`acl`/`noacl`; UNC `//` paths rejected), Termux (Android), OpenBSD 7.9/8.0 `amd64`, FreeBSD >= 14, NetBSD >= 10, DragonFly BSD. Excluded: Bash < 4.0, non-Bash shells, MSYS2/MinGW/Git Bash (`rc=15`).
> **Verification note:** Core `v2.9.0.0` empirically verified on **Termux `aarch64` (Bash 5.3.20 / `lockdir`)**; execution on all other target operating systems/architectures is currently classified as `[UNKNOWN]`.

---

## Quick installation

### 1. Single-file `bash4llm` setup (no extras required)

Best if you want to start immediately with CLI, streaming, batch, threads, and the default `groq` provider:

```sh
# 1. Download the single executable and enable execution
curl -fsSL https://raw.githubusercontent.com/kamaludu/bash4llm/main/bin/bash4llm -o bash4llm
chmod +x bash4llm

# 2. (Optional) Export your API key, otherwise you will be prompted securely on TTY
export GROQ_API_KEY="your_api_key"

# 3. Run your first prompt (models are refreshed automatically on first run)
./bash4llm "Explain what SSH is in 3 lines"
```

*(Requires `bash >= 4.0`, `stat`, `jq >= 1.6`, `curl`, and standard POSIX tools; for macOS Homebrew, WSL 2 `ext4`, Cygwin, Termux, and BSD notes see [COMPATIBILITY.md](COMPATIBILITY.md).)*

### 2. Full installation (`bash4llm` + Extras)

Includes extra providers, encrypted Vault, shell completion, offline manuals, and extended modules *(requires OpenSSL with `pkeyutl -rawin` to verify extras signatures)*:

```sh
# 1. Clone the repository and prepare a working folder
git clone --depth 1 --branch main https://github.com/kamaludu/bash4llm.git repo-bash4llm
mkdir -p bash4llm
cp repo-bash4llm/bin/bash4llm bash4llm/
chmod +x bash4llm/bash4llm

# 2. Enter the folder and install verified extras (Ed25519 + SHA-256)
cd bash4llm
./bash4llm --install-extras ../repo-bash4llm/extras/

# 3. Refresh models and run your first prompt
./bash4llm --refresh-models
./bash4llm "Explain what SSH is in 3 lines"
```

### 3. Optional CLI extras: activation and usage

* **Bash autocompletion (`bash4llm-completion.sh`)**: enables `Tab` completion for options, providers, and cached models. Does not activate automatically; load it into the active shell with:
  ```sh
  source bash4llm.d/extras/docs/bash4llm-completion.sh
  ```
  *(To enable it in every terminal, add that line with an absolute path to `~/.bashrc`. Alternatively, `. ./bash4llm` enables completion in the current session and unlocks the Key Vault in RAM if initialized—do not add `. ./bash4llm` to `~/.bashrc` if you use a Vault.)*
* **Encrypted SSL Key Vault (`openssl-helper.sh`)**: stores API keys encrypted at rest (`AES-256-CBC` + `PBKDF2-SHA512` + `HMAC-SHA256`; requires OpenSSL with `-pbkdf2`). Initialize and manage keys via:
  ```sh
  ./bash4llm --vault
  ```
  To avoid re-entering your master password on each command, unlock the session once in RAM with `. ./bash4llm`. Optional policies: `export BASH4LLM_REQUIRE_VAULT=1` (forbids cleartext env/prompt keys and non-vault ephemeral `--auth` tokens) or `BASH4LLM_VAULT_ENABLED=0` (disables Vault loading).
* **SML semantic safety gate (`sml-gate.sh`)**: *unlike Core `--validate-sml` (which verifies `SML_VERSION: 2.0`, the 4 `END_*`-delimited sections with non-empty bodies, no lone CR, and no ANSI/Bidi/invalid UTF-8)*, this hook enforces semantic and security checks: validates `EVIDENCE_TYPE`, blocks halt/escalation directives (`NO-GO`, `ABORT`, `HALT`, `BLOCK`, `ESCALATE`, `UNKNOWN_UNDER_SPECIFIED`) in `PROPOSED_TRANSITION`, rejects leaked secrets or invisible Unicode in responses, and can unwrap Markdown fences (`BASH4LLM_SML_UNWRAP_FENCES=1`). Useful for enforcing verifiable structured outputs in synchronous scripts or automation (not active with `--stream`). Does not activate automatically; enable it with `BASH4LLM_HOOK_MODULE=sml-gate`:
  ```sh
  BASH4LLM_TEMPLATES_DIR=./bash4llm.d/extras/templates \
  BASH4LLM_HOOK_MODULE=sml-gate \
  ./bash4llm --template sml.txt --validate-sml "Analyze pros and cons of this setup"
  ```
  *(Alternatively to `BASH4LLM_TEMPLATES_DIR`, copy `bash4llm.d/extras/templates/sml.txt` into `bash4llm.d/templates/` with `0600` permissions.)*
* **Advanced output sanitizer (`output-sanitizer.sh`)**: *unlike Core `--sanitize` (which strips ECMA-48/ANSI escapes, C0/C1 controls, Bidi overrides, and invalid UTF-8)*, this external post-filter also strips invisible/smuggling Unicode, normalizes stray CR and line separators (`U+2028`/`U+2029`), and deterministically redacts credentials, Bearer/JWT tokens, and PEM private keys (`[REDACTED:...]`). Useful before printing, logging, or sharing model outputs. Does not activate automatically; pipe output through it:
  ```sh
  ./bash4llm "Generate a sample config" | ./bash4llm.d/extras/security/output-sanitizer.sh
  # Strict mode exiting with code 17 if findings or secrets are detected:
  ./bash4llm "..." | ./bash4llm.d/extras/security/output-sanitizer.sh --strict --fail-on-finding
  ```
* **Advanced session engine (`session-engine.sh`)**: **activates automatically** when extras are installed and `--thread <id>` is used (disable with `BASH4LLM_SESSION_ENGINE=off`). Compared to the Core's basic thread handler, it adds automatic NDJSON segment rotation over 1 MB (with optional `.gz` compression when segments exceed `BASH4LLM_SESSION_SEGMENT_MAX_FILES`, default `100`, via `BASH4LLM_SESSION_COMPRESSION_ENABLED=1`), duplicate detection across the last `20` messages (marked `ignored:true`), in-memory window caching (`30 s` TTL), and UTF-8 byte-budgeted context windows instead of fixed message counts (using `--thread-window 0` with `BASH4LLM_SESSION_TARGET_BYTES=<bytes>`, default `32768`).
* **Optional authentication hub (`auth-cli.sh` / `oauth_sts.py`)**: additive, non-replacement complement to API keys and the `B4LV2` Vault (which remain the Core default). Requires Python `>= 3.10` (**stdlib only**, zero `pip`) for the `oauth` backend (OAuth 2.0 PKCE/Device and STS `RFC 8693`/`RFC 7523`, `openrouter-pkce` static key handover to Vault, ephemeral-only tokens with `refresh_token` discarded, `config/auth-defaults.json` for public metadata only). Launch via:
  ```sh
  ./bash4llm --auth
  ./bash4llm --auth wizard
  ./bash4llm --auth status
  ```
  *(See [extras/auth/README.md](extras/auth/README.md) for profiles, `--out-auto`, and residual limits.)*

*Continue reading below for technical features, permissions, interactive interfaces, and the full CLI reference.*

---

## Technical features

* **Dynamic model management and per-provider URLs**  
  Dynamic querying of provider endpoints (`GET .../models`) to update `models/<provider>.txt` without hardcoded identifiers in the Core, with dedicated per-provider URL files (`config/provider-url.<prov>`) and strict HTTPS validation (HTTP allowed on loopback only with `BASH4LLM_ALLOW_INSECURE_LOOPBACK=1`).
* **Filesystem-level isolation and anti-leakage**  
  Temporary files are confined under `BASH4LLM_TMPDIR` / `RUN_TMPDIR` (`0700`, `umask 077`, never in shared `/tmp`). Network transport (`_exec_curl_secure`) isolates authorization headers in a `0600` temp file (`-H @"$hdr_file"`, removed immediately afterward) inside a cleaned environment (`_run_clean_env`), with zero secrets in `argv` or `/dev/fd`.
* **API key encryption (`--vault`, `B4LV2` format)**  
  Optional OpenSSL extension using an **Encrypt-then-MAC (`B4LV2`)** scheme: master and recovery keys encrypted in `keys.enc` / `keys.rec` (`pbkdf2-sha512`, `220000` iterations) and encrypted payload in `keys.dat` with separate HMAC-SHA256 key derivation (RFC 2104) and constant-time MAC verification prior to `enc -d`. Uses `-pass fd:3` (zero `env:`/`argv`), fails closed (`rc=17`) without PBKDF2, and supports `_B4L_RT_CTX` (via `source ./bash4llm`) and the `BASH4LLM_REQUIRE_VAULT` policy.
* **Optional authentication hub (`--auth`, `--authentication`)**  
  Verified dispatcher (`_dispatch_auth_cli`) staging `extras/auth/auth-cli.sh` and `extras/auth/oauth_sts.py` (mode `0600`, mandatory Ed25519 + SHA-256) in an isolated subshell with `RUN_TMPDIR` unset so output files created in `BASH4LLM_TMPDIR` persist until removed. Preserves `BASH4LLM_REQUIRE_VAULT` and `JSON_DIAGNOSTICS` across `_run_clean_env()`; API Key / `B4LV2` Vault remains the default.
* **Portable locking (Linux/WSL2/Cygwin vs Termux/macOS/BSD)**  
  Uses `flock` on Linux, WSL 2, and Cygwin; on Termux, macOS, and BSD uses atomic directory locks (`mkdir` `.lockdir`) with PID/identity-verified stale lock recovery.
* **State data integration (`ui_state`)**  
  Atomic writing of JSON files containing runtime operational metadata into `bash4llm.d/config/ui_state/`.
* **Thread management, history, and PII protection**  
  Multi-turn context stored in `history/threads/` (NDJSON) with SHA-256 anonymization of thread IDs (`anonymize_thread_id`, no MD5 fallback). The optional `session-engine.sh` module (Ed25519 + SHA-256 verified on a staging copy) enables segment rotation/compression, byte-budgeting, and TTL caching.
* **Extensible modules, 11 shared `P-NEUTRAL` helpers, and Ed25519 signature**  
  Loads driver modules (`builtin:groq`, `vendor:<p>`, `local:<p>`) backed by the shared Core helpers `_b4l_provider_*` (API v1), via staging copy (`_safe_copy_regular_file`), manifest snapshot + mandatory **Ed25519** signature (`manifest.sha256.sig` + `official-ed25519.pub`) + SHA-256 hash + `validate_path_security` (`nlink == 1`, zero symlinks), and `comm`-based function whitelist filtering.
* **Deterministic validation and Mode A / Mode B streaming**  
  Native support for `--validate-sml` (SML v2.0), `--validate-regex`, **Mode A** streaming (raw buffer up to 20 MiB) and **Mode B** streaming (`10 MiB` buffer with `head`/`ghead -c` for SML/regex validation), native ECMA-48/C0/C1/Bidi/UTF-8 filter (`--sanitize`), opt-in `BASH4LLM_HOOK_MODULE`, `--json-diagnostics`, `readonly -f` on 55 critical guards/helpers (including `_dispatch_auth_cli`), startup `unset BASH4LLM_AUTH_TOKEN`, and per-thread sliding-window rate limiting (30s).
* **Local WebApp GUI interface (`--gui`, `--webapp`):**  
  Responsive WebApp based on Python >= 3.10 (FastAPI + Uvicorn) and HTML5/CSS/Vanilla JS frontend (zero CDN, zero `innerHTML` in `app.js`), SSE streaming, exclusive loopback binding (`127.0.0.1`), One-Time URL, `HttpOnly` / `SameSite=Strict` cookies, strict CSP `default-src 'none'`, `nosniff`, `DENY`, `no-referrer`, `Cache-Control: no-store`, Host/Origin/`Sec-Fetch-Site`/CSRF validation, confined uploads in `gui_uploads/` (`10 MiB` cap, UTF-8/C0/C1/Bidi validation, `O_EXCL|O_NOFOLLOW`), `/api/vault/unlock` rate-limiting, CLI option-injection blocking, `B4LV2` IPC via the Ed25519-verified Core (NUL-delimited `stdin` secrets), and automatic idle shutdown after **30 minutes (1800 s)**.

📘 **Architectural Documentation**: For a detailed analysis of macro-sections, isolation mechanisms and memory layout, see the **[TECHNICAL SPECIFICATION OF THE BASH4LLM⁺ SYSTEM](docs/bash4llm-arch-spec-en.md)**.

---

## System requirements

* **Mandatory Core:** `bash >= 4.0`, builtin `printf`, `stat` (`gnustat`/`gstat` fallback, GNU/BSD dialect with `nlink` `%h`/`%l`), and **30 executables in `PATH`**: `bash`, `jq` (`>= 1.6` with `--rawfile`; **`>= 1.8.2` recommended** for `CVE-2026-49839`), `curl`, `mktemp` (`-d`), `base64`, `find`, `awk`, `sed` (`-E`), `grep`, `tr`, `sort`, `head`, `wc`, `tee`, `date`, `mv`, `chmod`, `cp`, `rm`, `cat`, `basename`, `dirname`, `id`, `mkdir`, `touch`, `sleep`, `uname`, `cut`, `tail`, `fold` (`-w 64`).
* **On-demand:** `head`/`ghead -c` (Mode B streaming with `--validate-*` only; requires `coreutils` on OpenBSD), `stty` (hidden TTY prompt), `comm` (external providers), `readlink` (macOS `/var` exception), `sha256sum` / `openssl` / `shasum` (SHA-256), `ssh-keygen` (SSHSIG), `flock` (Linux/WSL2/Cygwin), **OpenSSL** with `pkeyutl -rawin` (Ed25519 for signed extras; e.g., `openssl@3` on macOS Homebrew, `openssl`/`eopenssl` on OpenBSD, `openssl` on DragonFly BSD) or `enc -aes-256-cbc -pbkdf2` (Key Vault), and `python3 >= 3.10` stdlib only (optional `--auth` OAuth 2.0 / STS backend `oauth_sts.py`).
* **Explicitly excluded:** Bash `< 4.0` (e.g., macOS `/bin/bash 3.2`), non-Bash shells, MSYS2/MinGW/Git Bash (`rc=15`).

*Optional requirements for the GUI WebApp (`--gui`, `--webapp`):*
* **Python >= 3.10** and packages **`fastapi`**, **`uvicorn`**, **`pydantic`**, **`python-multipart`**.
* Under the **Zero-Automatisms** policy, no packages are automatically installed via `pip`. On Termux and PEP 668 distributions, use an isolated virtualenv:
```sh
python3 -m venv ~/.venv
~/.venv/bin/python3 -m pip install fastapi uvicorn pydantic python-multipart
PATH="$HOME/.venv/bin:$PATH" ./bash4llm --gui
```
*(CLI and TUI mode usage remains 100% native Bash with no Python dependencies. For per-OS package commands, including the Ubuntu 26.04 `coreutils-from-gnu` note, see [INSTALL-en.md](INSTALL-en.md)).*

---

For full installation details, generated paths, and troubleshooting, see **[INSTALL-en.md](INSTALL-en.md)**.

---

## Usage examples

Command-line prompt:
```sh
./bash4llm "Provide an explanation of the SSH protocol."
```

Input from standard input (pipe):
```sh
cat script.sh | ./bash4llm "Analyze this script"
```

Selection of a specific model:
```sh
./bash4llm -m llama-3.3-70b-versatile "Explain the Fermi paradox."
```

Test execution without network calls (Dry-Run):
```sh
./bash4llm --dry-run "Payload generation test"
```

Use of a secondary provider:
```sh
./bash4llm --provider gemini "Translate the text into Italian"
```

---

## Extended Modules (*Extras*)

While the Core `./bash4llm` executable relies solely on standard system dependencies (Bash >= 4.0, `jq`, `curl`, `stat`, POSIX/core utilities), the `extras/` directory extends the runtime with optional modules and targeted soft dependencies. All modules adhere to **Zero-Eval**, workspace isolation (`BASH4LLM_TMPDIR` / `RUN_TMPDIR`, zero `/tmp` usage), and the Principle of Least Privilege (`0700` for directories and runtime entrypoints `chat/tui-repl.sh`, `gui-py/gui-py.sh`, `security/output-sanitizer.sh`; `0600` for remaining regular files).

* **Advanced User Interfaces**:
  * **TUI REPL (`extras/chat/tui-repl.sh`)**: Native full-screen interactive Bash 4.0+ Terminal UI with multilingual support (`--chat`, `--tui`).
  * **WebApp GUI (`extras/gui-py/`)**: Browser-based GUI in Python >= 3.10 (`fastapi`, `uvicorn`, `pydantic`, `python-multipart` in an isolated `venv`) with SSE streaming, strict CSP, `10 MiB` upload cap, `B4LV2` IPC, and 30-minute / `1800s` idle timeout (`--gui`, `--webapp`).
* **Extended LLM Providers (`extras/providers/`)**: Subshell-isolated drivers using the 11 shared `P-NEUTRAL` helpers (`_b4l_provider_*`) for `gemini`, `huggingface`, `mistral`, and `openrouter` (`--provider [builtin:|vendor:|local:]<name>`).
* **Security, Encryption & Sanitization (`extras/security/`)**:
  * **OpenSSL Key Vault (`openssl-helper.sh`)**: Local API key encryption in **`B4LV2` Encrypt-then-MAC** format (`keys.enc` / `keys.rec` with `pbkdf2-sha512` `220000` iterations + `keys.dat` RFC 2104 HMAC-SHA256, `-pass fd:3`, `rc=17` fail-closed without PBKDF2) (`--vault`).
  * **Output Sanitizer (`output-sanitizer.sh`)**: Opt-in Zero-Eval post-filter built on `awk`/`tr`. The Core `--sanitize` flag uses the Core's built-in stateful filter (`_sanitize_ecma48_utf8`).
* **Optional Authentication Hub (`extras/auth/`)**: Verified Bash hub (`auth-cli.sh`, mode `0600`) and Python `>= 3.10` stdlib-only OAuth 2.0 / STS backend (`oauth_sts.py`, mode `0600`) invoked via `--auth` / `--authentication` (`status`, `list-backends`, `wizard`, `defaults`, `login`, `exchange`, `revoke`). API keys and `B4LV2` remain the Core default. See [extras/auth/README.md](extras/auth/README.md).
* **Advanced Session Engine (`extras/session/session-engine.sh`)**: Loaded via staging copy and Ed25519 + SHA-256 verification (`BASH4LLM_SESSION_ENGINE=on` default), providing NDJSON segmentation, rotation (`.gz`), deduplication, byte-budgeting, and TTL caching.
* **Semantic Safety Hooks (`extras/hooks/sml-gate.sh`)**: Isolated hook enabled explicitly via opt-in `BASH4LLM_HOOK_MODULE=sml-gate` (`--validate-sml` runs the Core's built-in SML v2.0 validator).
* **Shell Autocompletion & Offline Documentation (`extras/docs/`)**: `bash4llm-completion.sh` (sourced on `. ./bash4llm` only after Ed25519 + SHA-256 verification), `help.txt`, `core-notes.sh`, `manual-en.txt` (`--man`), and `manual-it.txt` (`--man-it`).
* **Repository Automated Tests (`tests/`)**: `tests/smoke.sh` and `tests/regression_tests.sh` verify the Core offline without network calls. The `--test` flag remains a neutral placeholder reserved for future use (`rc=15`); legacy `--run-all-test` / `--run-all-tests` flags and the `extras/test/` gatekeeper have been removed.

### Supply Chain Integrity & Manifest
Loading `vendor` modules enforces a fail-closed **Manifest-Authorized** model (`rc=17`): every component must pass `validate_path_security` (`nlink == 1`), appear in the `extras/manifest.sha256` closed allowlist, and be authenticated by a mandatory **Ed25519** signature (`manifest.sha256.sig` + `official-ed25519.pub`). Unsigned user-created modules belong in `bash4llm.d/local-extras/providers/` (`--provider local:<name>`).

```bash
# Generate Ed25519 key pair and sign manifest (keep private key outside repository)
./tools/generate-manifest.sh --generate-key --key /path/outside/repo/extras-private-key.pem
# Or sign using an existing private key:
./tools/generate-manifest.sh --key /path/outside/repo/extras-private-key.pem
```
*(Note: `--no-sign-if-missing-key` regenerates local checksums only, producing a manifest rejected by Core `v2.9.0.0` until signed with `.sig`).*

> 📖 For comprehensive technical documentation on every module, refer to the [Extras Architecture Guide](extras/README.md).

---

## Security and filesystem permissions 🚨

To protect the `bash4llm` script from unauthorized modifications in shared environments, appropriate read/execution permissions can be set for the operating system in use:

* **Linux (GNU/Linux):**
  ```bash
  sudo chown root:root /path/to/bash4llm && sudo chmod 755 /path/to/bash4llm
  sudo chattr +i /path/to/bash4llm
  ```
* **macOS / BSD:**
  ```bash
  sudo chown root:wheel /path/to/bash4llm && sudo chmod 755 /path/to/bash4llm
  sudo chflags schg /path/to/bash4llm
  ```
* **Termux (Android):**
  ```bash
  chmod 500 ~/bash4llm
  ```
* **WSL 2 / Cygwin:**
  ```bash
  setfacl -b /path/to/bash4llm 2>/dev/null
  chmod 755 /path/to/bash4llm
  ```
  * **Mount & link policy:** On **WSL 2**, all managed directories (`BASH4LLM_DIR`, etc.) must reside on a Tier-1 filesystem (`ext4` or `tmpfs`, e.g., under `~`); `drvfs`/`9p`/`virtiofs` mounts are rejected. On **Cygwin**, UNC paths (`//server/share`) are rejected. `BASH4LLM_IGNORE_SEC_CHECKS` is ignored (de-escalation to `WARN` happens only on permitted non-POSIX mounts such as WSL 2 Tier-2 without `metadata` or Cygwin `noacl`/FAT). `validate_path_security` requires `nlink == 1` on regular files (incompatible with `cp -l` hardlink backups) and `BASH4LLM_AUTH_TOKEN` is unset on startup.

For detailed information on security policies, consult **[SECURITY](SECURITY-en.md)**.

---

## Security checks and automated tests 🛡️

The `./bash4llm` executable integrates continuous checks on code and execution environment:

1. **[Section marking check](.github/workflows/section-integrity.yml)**: Check of section anchors and delimiters structure of the main file.
2. **[Sourcing environment isolation](.github/workflows/sourcing-isolation.yml)**: Test of the `_cleanup_sourced_env` function to verify that inclusion via `source` leaves no residual functions in the calling shell.
3. **[Secret leak check in `argv`](.github/workflows/security-hardening.yml)**: Verification of the absence of API keys and Bearer tokens in the operating system process table during `curl` execution. Check of POSIX `0700` and `0600` permissions.
4. **[API resilience test](.github/workflows/api-mock-chaos.yml)**: Simulation of HTTP error responses, rate limits, and edge cases via mock server.
5. **[`extras` manifest integrity](.github/workflows/extras-integrity-manifest.yml)**: Check of SHA-256 hashes and Ed25519 cryptographic signature (`manifest.sha256.sig`) of optional modules against the `extras/manifest.sha256` file.

---

## Command and option reference

### Models and providers
| Flag | Argument | Description |
|------|-----------|-------------|
| `--refresh-models`, `--refresh-model` | No | Synchronizes the model list of the active provider. |
| `--list-models`, `--list-model` | No | Lists available models for the active provider. |
| `--list-models-raw`, `--list-model-raw` | No | Prints the model list in raw text format. |
| `--list-providers`, `--list-provider` | No | Lists available providers (builtin, vendor, local). |
| `--list-providers-raw`, `--list-provider-raw` | No | Prints the provider list in raw text format. |
| `--set-default <model>` | Yes | Sets default model for active provider. |
| `-m <model>`, `--model <model>` | Yes | Specifies model for current execution. |
| `--provider <name>`, `--providers <name>` | Yes | Selects and persists provider (`[builtin:\|vendor:\|local:]<name>`; `--provider=` not supported). |
| `--provider`, `--providers` | No | Opens interactive provider selection menu. |

### Input
| Flag | Argument | Description |
|------|-----------|-------------|
| `-f <file>` | Yes | Adds file content to input prompt (positional arguments are never read as files). |
| `--json-input <json\|->` | Yes | Sends direct JSON structure or reads from `stdin` (`-`); cannot be combined with `--thread` or `--batch`. |
| `--template <name>` | Yes | Applies a template file from `bash4llm.d/templates/`. |
| `--batch <file>` | Yes | Executes a series of prompts from file (one prompt per line). |
| `--` | No | Ends option parsing; subsequent arguments are treated as literal prompt text. |

### Thread and context management
| Flag | Argument | Description |
|------|-----------|-------------|
| `--thread <id>` | Yes | Activates conversational context for specified ID (anonymized via SHA-256). |
| `--thread-window [n]` | Optional | Sets maximum number of historical messages to include (default: 10). |
| `--init-thread` | No | Initializes context files for a new thread and exits. |
| `--delete-thread <id>` | Yes | Atomically deletes thread history and metadata. |
| `--rename-thread <id>` | Yes | Renames metadata title for specified thread. |
| `--title <title>` | Yes | Specifies new title in combination with `--rename-thread`. |

### Generation parameters
| Flag | Argument | Description |
|------|-----------|-------------|
| `--system <text>` | Yes | Sets system prompt for execution. |
| `--ture <n>`, `--temperature <n>` | Yes | Sets temperature value (non-negative number). |
| `--max <n>` | Yes | Sets maximum response token limit (default: 4096). |

### Output and saving
| Flag | Argument | Description |
|------|-----------|-------------|
| `--save` | No | Forces saving response in history. |
| `--nosave` | No | Disables saving response in history. |
| `--out <path>` | Yes | Saves output in specified file or directory. |
| `--threshold <n>` | Yes | Minimum byte threshold for automatic saving (default: 1000). |
| `--json` | No | Returns complete API JSON payload (cannot be combined with `--stream`). |
| `--pretty` | No | Returns formatted JSON payload (cannot be combined with `--stream`). |
| `--text` | No | Returns text-only response (default). |
| `--raw` | No | Returns raw text without trailing newline. |
| `--sanitize` | No | Filters ECMA-48/ANSI sequences, C0/C1 control characters, Bidi, and malformed UTF-8 via Core's native filter. |

### Operating modes
| Flag | Argument | Description |
|------|-----------|-------------|
| `--dry-run` | No | Simulates execution without network calls (cannot be combined with `--validate-*`, persistent commands, `--vault`, or `--auth`/`--authentication`). |
| `--quiet` | No | Omits non-essential informational messages on `stderr`. |
| `--no-color` | No | Disables ANSI terminal colors and formatting. |
| `--stream` | No | Enables SSE streaming (Mode A up to 20 MiB; Mode B 10 MiB with `head`/`ghead -c` when paired with `--validate-*`). |
| `--no-stream` | No | Disables streaming for current request. |
| `--chat`, `--tui` | No | Launches interactive TUI/REPL interface. |
| `--gui`, `--webapp` | No | Launches local browser WebApp GUI. |
| `--bootstrap-only` | No | Executes startup phase and filesystem checks, then exits. |
| `--test` | No | Neutral placeholder reserved for future use (`rc=15`). Repository tests reside in `tests/`. |

### Configuration, maintenance, and documentation
| Flag | Argument | Description |
|------|-----------|-------------|
| `--debug` | No | Enables detailed diagnostic logging on `stderr` (with payload redaction). |
| `--check-config` | No | Performs permission checks and configuration linter. |
| `--explain-error <code>` | Yes | Shows definition and mitigations for entered error code or constant. |
| `--show-config` | No | Prints active configuration variables. |
| `--diagnostics`, `--diagnostic` | No | Executes system diagnostic tests and TLS verification. |
| `--vault` | No | Launches encrypted Key Vault management console (`B4LV2`). |
| `--auth [cmd]`, `--authentication [cmd]` | Optional | Launches verified optional auth hub (`extras/auth/auth-cli.sh`) for non-API-key backends (`oauth_sts.py`, stdlib only); API Key / `B4LV2` remains default. Cannot be combined with `--dry-run`. |
| `--validate-sml` | No | Validates LLM response against SML v2.0 syntax standard (Core built-in validator). |
| `--validate-regex <regex>` | Yes | Validates response against provided POSIX ERE regular expression. |
| `--json-diagnostics` | No | Emits logs and system/network errors in structured JSON format on `stderr`. |
| `--print-config-dir` | No | Prints canonical path of configuration directory. |
| `--print-provider-file` | No | Prints path of active provider persistence file. |
| `--print-model-file <provider>`, `--print-model-file=<provider>` | Yes | Prints path of model file for `<provider>` (`config/model.<provider>`). |
| `--version` | No | Shows script version (`2.9.0.0`). |
| `--install-extras [dir]`, `--install-extra [dir]`, `--install-extras=<dir>`, `--install-extra=<dir>` | Optional | Installs extras into `bash4llm.d/extras/` with Ed25519 and closed-allowlist verification (default: `./extras`). |
| `-h`, `--help` | No | Shows inline help (`help.txt`). |
| `--man` | No | Displays English user manual (`manual-en.txt`) after Ed25519 verification (`less` `LESSSECURE=1` on TTY or `cat`). |
| `--man-it` | No | Displays Italian user manual (`manual-it.txt`) after Ed25519 verification (no cross-language fallback if missing). |

---

## UI state structure (`ui_state`)

The runtime atomically updates state metadata in the directory:

`bash4llm.d/config/ui_state/`

Generated files:
* `threads/<thread_id>.json`: Active thread state and metadata.
* `threads/index.json`: Index of saved threads.
* `last_api.json`: Metadata of last API call (HTTP status, request ID, time).
* `last_history.json`: Information on last file written in history.
* `provider_capabilities.json`: Features supported by active provider.

---

## Exit codes

| Code | Constant | Description |
|:---:|:---|:---|
| **0** | - | Execution completed successfully. |
| **10** | `BASH4LLM_ERR_NO_API_KEY` | API key not found for active provider. |
| **11** | `BASH4LLM_ERR_BAD_MODEL` | Invalid model or unsupported format. |
| **12** | `BASH4LLM_ERR_CURL_FAILED` | Error executing HTTP request (`curl`). |
| **13** | `BASH4LLM_ERR_PARSE` | JSON parsing error, or response syntax/SML/REGEX validation failure. |
| **14** | `BASH4LLM_ERR_NO_PROMPT` | Empty prompt or input payload. |
| **15** | `BASH4LLM_ERR_TMP` | Filesystem, temporary allocation, or lock error. |
| **16** | `BASH4LLM_ERR_API` | Error returned by API or empty completion. |
| **17** | `BASH4LLM_ERR_SEC` | Security policy violation or module hash/signature mismatch. |

*(Auxiliary exit codes: `2` for early CLI usage errors or empty raw catalog; `124` on lock acquisition timeout; `130` on user `SIGINT` interrupt).*

---

## License and Contacts

* **License:** GNU General Public License v3.0 ([LICENSE](LICENSE))
* **Author:** Cristian Evangelisti  
* **Email:** `opensource@cevangel.anonaddy.me`  
* **Repository:** [GitHub kamaludu/bash4llm](https://github.com/kamaludu/bash4llm)

### Use of Artificial Intelligence tools in development

Bash4LLM is a work developed by the author with **extensive use of generative Artificial Intelligence (LLM)** tools for design, implementation, analysis, debugging, review, and documentation.

LLMs were used as **development tools**, not as autonomous generators of the project. The author defined the architecture, requirements, and design choices, orchestrating the work across different models and sessions and using the LLMs themselves to examine, question, and critique work produced by other models.

The code and documentation are therefore the result of an **iterative and supervised process**, in which proposals generated by LLMs were evaluated, compared, modified, or discarded by the author. The final decisions and overall project result belong to the author.

The use of LLMs offers significant advantages in terms of productivity, analysis, and review, but also introduces risks: **no verification process can guarantee that every error or omission is identified**. This notice is intended to make transparent both the extent of LLM usage and their actual role in the development process.
