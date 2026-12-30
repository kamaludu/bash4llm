[![Logo 320](docs/img/bash4llm320.png "Logo bash4llm")](README-en.md)

# INSTALLATION GUIDE FOR BASH4LLM⁺ [🇮🇹](INSTALL.md) 🇬🇧

Bash4LLM⁺ (`v2.9.0.0`) is a Bash wrapper for secure interfacing with LLM APIs. It provides native **CLI** and **TUI REPL** modes in Bash >= 4.0 (without Python or Node.js runtimes), plus an optional local **WebApp GUI** powered by Python >= 3.10.

---

## 1. System Requirements

### 1.1 Core Dependencies (`./bash4llm`)

At startup, the Core verifies via `type -P` and functional probes that the following are available:

- **Interpreter and builtin:** `bash >= 4.0` (associative arrays; macOS `/bin/bash 3.2` excluded), builtin `printf`
- **Unified `stat`:** `stat` (with `gnustat` / `gstat` fallback) in GNU or BSD dialect supporting hardlink count `nlink` (`%h` / `%l`)
- **30 `PATH` executables:** `bash`, `jq`, `curl`, `mktemp`, `base64`, `find`, `awk`, `sed`, `grep`, `tr`, `sort`, `head`, `wc`, `tee`, `date`, `mv`, `chmod`, `cp`, `rm`, `cat`, `basename`, `dirname`, `id`, `mkdir`, `touch`, `sleep`, `uname`, `cut`, `tail`, `fold`
- **Mandatory startup probes:** `jq >= 1.6` with `--rawfile` (**`>= 1.8.2` recommended** for `CVE-2026-49839`), `sed -E`, `fold -w 64`, `mktemp -d`
- **On-demand utilities:**
  - `head` / `ghead -c` (required **only** for Mode B streaming `--stream` with `--validate-sml`/`--validate-regex`; install `coreutils` on OpenBSD)
  - `stty` (hidden TTY secret input), `comm` (loading external provider modules), `readlink` (macOS `/var` exception check)
  - `sha256sum` | `openssl` | `shasum` (SHA-256 digests), `ssh-keygen` (alternative `SSHSIG` verification)
  - `flock` (used on Linux/WSL 2/Cygwin; Termux, macOS, and BSD use atomic directory locks `.lockdir`)
  - `python3 >= 3.10` (stdlib only; required **only** for the optional `--auth` OAuth 2.0 / STS backend `extras/auth/oauth_sts.py`)
- **OpenSSL (for signed Extras and Key Vault):**
  - Signed `vendor` modules require `openssl` (or `eopenssl`) with `pkeyutl -rawin` (Ed25519 via `_resolve_openssl_bin`)
  - Key Vault (`extras/security/openssl-helper.sh`) uses `enc -aes-256-cbc -pbkdf2` (`pbkdf2-sha512`, `220000` iterations) and `dgst -sha256 -hmac` (`B4LV2`)

### 1.2 Optional WebApp GUI Dependencies (`--gui` / `--webapp`)

- **Python >= 3.10** with **`fastapi`**, **`uvicorn`**, **`pydantic`**, and **`python-multipart`** (**Zero-Automatisms** policy: no automatic `pip install`; on Termux and PEP 668 systems use an isolated virtualenv).

### 1.3 Recommended Packages per Operating System

- **Debian / Ubuntu (including WSL 2):** `sudo apt install bash coreutils findutils mawk sed grep curl jq util-linux openssl ca-certificates` *(Ubuntu 26.04 note: `USN-9800-1` / `coreutils-from-gnu`)*
- **Fedora (including WSL 2):** `sudo dnf install bash coreutils findutils gawk sed grep curl jq util-linux openssl ca-certificates`
- **macOS (Homebrew):** `brew install bash jq curl` *(ensure Homebrew `bin` precedes `/bin` in `PATH`)* and `brew install openssl@3` *(for `-rawin`/Vault)*
- **Cygwin (`setup`):** `bash coreutils findutils gawk sed grep curl jq util-linux openssl ca-certificates`
- **Termux (Android):** `pkg install bash coreutils findutils gawk sed grep curl jq util-linux openssl-tool ca-certificates`
- **OpenBSD 7.9/8.0 (`amd64`):** `pkg_add bash jq curl base64 coreutils openssl` *(`ghead` from `coreutils` for Mode B streaming; `eopenssl` from `openssl` for `-rawin`)*
- **FreeBSD `>= 14`:** `pkg install bash jq curl` *(`+ base64` if `< 14`; `+ openssl` if `< 1.1.1`)*
- **NetBSD `>= 10`:** `pkgin install bash jq curl` *(`+ base64`, `mozilla-rootcerts` if minimal install)*
- **DragonFly BSD:** `pkg install bash jq curl` *(`+ base64` if missing; `+ openssl` for `-rawin`/Vault)*

### 1.4 Platform Compatibility and Verification Status

- **Tested and verified:** **Termux (`aarch64` / Bash 5.3.20 / `lockdir`)**.
- **Supported targets not yet tested (`[UNKNOWN]`):** Linux (Debian/Ubuntu/Fedora), macOS (Homebrew Bash >= 4.0), WSL 2 (managed directories on Tier-1 `ext4`/`tmpfs` only; `drvfs`/`9p`/`virtiofs` forbidden), Cygwin (`acl`/`noacl`; UNC `//` paths rejected), OpenBSD 7.9/8.0 `amd64` (other arches `[UNKNOWN]`), FreeBSD >= 14 (13 EOL), NetBSD >= 10 (9 EOL), DragonFly BSD.
- **Explicitly excluded:** Bash `< 4.0` (e.g., macOS `/bin/bash 3.2`), non-Bash shells, **MSYS2 / MinGW / Git Bash** (`rc=15`).

**See also: [Bash4LLM COMPATIBILITY
](COMPATIBILITY.md)**

---

## 2. Installation Procedure

### 2.1 Quick Execution from Repository

To download and configure the main executable from terminal:

```sh
# 1. Clone the repository (download limited to last commit)
git clone --depth 1 --branch main https://github.com/kamaludu/bash4llm.git repo-bash4llm

# 2. Create working directory and copy Core executable
mkdir -p bash4llm
cp repo-bash4llm/bin/bash4llm bash4llm/
chmod +x bash4llm/bash4llm

# 3. Enter folder and synchronize models
cd bash4llm
./bash4llm --refresh-models
```

If an API key is not present in the Vault or environment variables, the script will prompt for masked interactive entry on TTY:
`Enter API key for provider groq (env GROQ_API_KEY) [input hidden]:`

To keep the key active in the current terminal session (or store it encrypted via `--vault`):
```sh
export GROQ_API_KEY="gsk_xxxxxxxxxxxxxxxxx"
```

---

### 2.2 Optional Extras Installation (`--install-extras`)

Additional modules (`gemini`, `huggingface`, `mistral`, `openrouter` providers, optional `--auth` hub and OAuth 2.0 / STS backend, interactive TUI chat, WebApp GUI, `B4LV2` Vault console, session engine, and offline manuals `--man` / `--man-it`) are installed into `bash4llm.d/extras/` via:

```sh
./bash4llm --install-extras ../repo-bash4llm/extras/
```
*(The `--install-extra` alias, `=<dir>` syntax, and omitting the path to default to `./extras` are also supported).*

#### Installer Security Mechanisms:
1. **Ed25519 Signature, SHA-256, and Closed Allowlist Verification**: The installer copies into a staging directory inside `bash4llm.d/` and enforces a valid **Ed25519** signature (`manifest.sha256.sig` + `official-ed25519.pub`), SHA-256 match for every module, and zero unlisted files relative to `extras/manifest.sha256` (closed allowlist). Any violation halts installation atomically (`rc=17`, `BASH4LLM_ERR_SEC`) before swapping the destination.
2. **Principle of Least Privilege and Filesystem Permissions**: Strictly after cryptographic verification succeeds, directories receive `0700` and regular files receive `0600`. The executable bit (`0700`) is granted exclusively to `security/output-sanitizer.sh`, `chat/tui-repl.sh`, and `gui-py/gui-py.sh`.
3. **Symlink, Special-File, and Hardlink Rejection**: The installer rejects symlinks, non-regular files, control characters/`\` in paths, and metadata with `nlink != 1`; the destination must reside strictly inside `BASH4LLM_DIR` without colliding with other managed subdirectories.

---

### 2.3 Optional WebApp GUI Preparation (`--gui` / `--webapp`)

The WebApp GUI performs no automatic `pip` installations. Manually create an isolated virtualenv (recommended on Termux and PEP 668 distributions):

```sh
python3 -m venv ~/.venv
~/.venv/bin/python3 -m pip install fastapi uvicorn pydantic python-multipart
PATH="$HOME/.venv/bin:$PATH" ./bash4llm --gui
```
*(Alternatively run `source ~/.venv/bin/activate && ./bash4llm --gui`. The server binds exclusively to `127.0.0.1` and automatically shuts down after 30 minutes / `1800s` of inactivity).*

---

## 3. Runtime Directory Structure

At first launch, the script creates the isolated working directory `bash4llm.d/` applying POSIX permissions `0700` (directories) and `0600` (files):

```text
bash4llm.d/
├── config/                                # Configuration and provider persistence (700)
│   ├── config                             # User global variables and parameters (600)
│   ├── provider                           # Active provider name (600)
│   ├── provider-url.<provider>            # Per-provider API URL file (600)
│   ├── model.<provider>                   # Default model for the provider (600)
│   ├── auth-defaults.json                 # Opt-in public-only OAuth defaults (600; never secrets)
│   ├── auth-allowed-hosts                 # Opt-in custom HTTPS host allowlist for generic-* (600)
│   ├── keys.enc                           # Encrypted Master key Vault B4LV2 (600)
│   ├── keys.rec                           # Encrypted recovery key Vault B4LV2 (600)
│   ├── keys.dat                           # Encrypt-then-MAC API key payload (600)
│   ├── thread_cache/                      # Isolated cache with TTL for thread windows (700)
│   ├── providers/                         # Per-provider dedicated configurations (700)
│   └── ui_state/                          # JSON state files for GUI and automations (700)
│       ├── last_api.json                  # State of last API call (600)
│       ├── last_history.json              # State of last saved output (600)
│       ├── provider_capabilities.json     # Active provider capabilities (600)
│       └── threads/                       # Thread metadata and indexes (700)
│           ├── index.json                 # List of registered threads (600)
│           └── <safe_thread_id>.json      # Thread state metadata (SHA-256)
├── models/                                # Local model cache per provider (700)
│   └── <provider>.txt                     # Approved models list (600)
├── templates/                             # Reusable prompt templates (700)
├── history/                               # History of saved responses (700)
│   ├── history.lock                       # Lock (or history.lock.lockdir) for history/batch/thread metadata
│   ├── batch-errors.log                   # Error log for --batch runs (600)
│   └── threads/                           # Conversational history (.ndjson) (700)
│       └── <safe_thread_id>.ndjson        # Conversation log in NDJSON (600)
├── var/                                   # Process and isolated runtime files (700)
│   └── run/                               # Runtime directory (0700)
│       └── locks/                         # Models/tmp/rate concurrency locks (0700)
│           ├── models.lock                # Lock for model updates
│           ├── tmp.lock                   # Lock for temporary file allocation
│           └── rate-<safe_thread_id>.lock # Per-thread rate limiter lock
├── tmp/                                   # Secure and isolated temporary folder (0700)
│   ├── run.<XXXXXX>/                      # Per-process RUN_TMPDIR (payload, resp.json, err.log, gui_uploads/)
│   ├── b4l-cred-<profile>-<hex>.tmp       # Opt-in --auth --out-auto handover file (600; delete after use)
│   └── rates/                             # Rate limiting transaction tracking (0700)
│       └── <safe_thread_id>/              # Sliding-window timestamps (30s)
├── local-extras/                          # User extensions not governed by manifest (700)
│   └── providers/                         # User local provider modules (domain local:<name>) (700)
└── extras/                                # Optional Vendor components and extensions (700)
    ├── manifest.sha256                    # Cryptographic integrity manifest (600)
    ├── manifest.sha256.sig                # Ed25519 cryptographic signature of manifest (600)
    ├── official-ed25519.pub               # Official public key for signature verification (600)
    ├── auth/                              # Optional auth hub (auth-cli.sh 600, oauth_sts.py 600, README.md 600)
    ├── chat/                              # TUI REPL interface (tui-repl.sh 700, SPEC-TUI.md, langs/)
    ├── gui-py/                            # Python 3.10+ WebApp GUI (gui-py.sh 700, *.py, static/, langs/)
    ├── hooks/                             # Opt-in hook modules (sml-gate.sh, sml-readme.md)
    ├── security/                          # OpenSSL security helpers (openssl-helper.sh 600, output-sanitizer.sh 700)
    ├── docs/                              # Documentation (core-notes.sh, help.txt, manual-en.txt, manual-it.txt, bash4llm-completion.sh)
    ├── providers/                         # Vendor providers (gemini.sh, huggingface.sh, mistral.sh, openrouter.sh)
    ├── session/                           # Advanced session manager (session-engine.sh)
    └── templates/                         # Bundled templates (sml.txt)
```

---

## 4. Encrypted Credential Management (Security Vault `B4LV2`)

If the `extras/` folder is installed and `openssl` supports PBKDF2 (`enc -aes-256-cbc -pbkdf2`), API keys can be stored in encrypted form via the integrated Vault:

```sh
./bash4llm --vault
```

### Vault Features:
* **`B4LV2` Encrypt-then-MAC encryption**: Master and recovery keys are protected in `keys.enc` and `keys.rec` via `pbkdf2-sha512` (`220000` iterations); the secret database in `keys.dat` uses separate encryption/MAC key derivation via HMAC-SHA256 (RFC 2104) and constant-time MAC verification before decrypting (`enc -d`). The passphrase is passed via `-pass fd:3` (zero `env:` or `argv` exposure), with zero weak PRNG fallbacks and fail-closed exit (`rc=17`) if PBKDF2 is missing.
* **In-RAM session unlock**: The Vault can be unlocked for the current shell session via top-level sourcing:
  ```sh
  . ./bash4llm
  ```
  This exports `_B4L_RT_CTX` in the current shell (also loading `bash4llm-completion.sh` via an Ed25519-verified staging copy) and automatically cleans up internal functions via `_cleanup_sourced_env`.
* **Advanced Security Policies**:
  * To disable loading the Vault helper, set `BASH4LLM_VAULT_ENABLED=0` (accepts strictly `0` or `1`; other values fail with `rc=15`).
  * To make the Vault **mandatory** (forbidding unencrypted environment variables, prompts, and non-vault ephemeral tokens from `--auth`), set `export BASH4LLM_REQUIRE_VAULT=1`.

---

## 5. Troubleshooting

To quickly inspect configuration issues or exit codes, run `./bash4llm --check-config` and `./bash4llm --explain-error <code>`.

### Security Policy Violation (Exit Code 17 - BASH4LLM_ERR_SEC)
If the script terminates with exit code `17`, a security policy violation was detected:
* **Non-restrictive permissions or owner mismatch**: Configuration files or directories writable by group/others or owned by a different UID (`BASH4LLM_IGNORE_SEC_CHECKS` is ignored).
* **Symlink or Hardlink detected (`nlink != 1`)**: Presence of disallowed symlinks (on macOS only `/var -> private/var` owned by UID 0 has a controlled exception) or regular files with `nlink != 1` (such as `cp -l` / hardlink backups).
* **Non-compliant mount (WSL 2 / Cygwin)**: On WSL 2, managed directories (`BASH4LLM_DIR`, etc.) must reside on `ext4` or `tmpfs` (never `drvfs`/`9p`/`virtiofs`); on Cygwin, UNC paths (`//`) are rejected.
* **Hash/Ed25519 Signature mismatch or OpenSSL missing `-rawin`**: Altered files in `extras/`, missing/invalid `manifest.sha256.sig`, or OpenSSL lacking `-rawin` (e.g., on macOS install `openssl@3`, on OpenBSD `pkg_add openssl`, on DragonFly `pkg install openssl`).
* **Vault Policy Violation**: `BASH4LLM_REQUIRE_VAULT=1` is active without a key in the Vault, an ephemeral non-vault token was requested via `--auth`, authentication failed, or OpenSSL lacks PBKDF2 support (`B4LV2`).

Restoring standard POSIX permissions on configuration:
```sh
chmod 700 bash4llm.d bash4llm.d/config
chmod 600 bash4llm.d/config/config
```

### Rate Limiter Block (`BASH4LLM_RATE_LIMIT`)
When `BASH4LLM_RATE_LIMIT` is set to a positive integer, `--thread <id>` is required (`rc=15` if omitted) and requests exceeding the 30-second window threshold are blocked with `rc=17` (note: `BASH4LLM_AUTH_TOKEN` is unset at startup and never bypasses the rate limit). Example:
```sh
export BASH4LLM_RATE_LIMIT=10  # Allows 10 requests every 30 seconds per thread (requires --thread)
```

### Runtime, Lock, `readonly TMPDIR`, and Mode B Errors (Exit Code 15 - BASH4LLM_ERR_TMP)
* **Lock timeouts:** extend wait limits via `BASH4LLM_LOCK_TIMEOUT_HISTORY=30`, `BASH4LLM_LOCK_TIMEOUT_MODELS=30`, `BASH4LLM_LOCK_TIMEOUT_TMP=30`.
* **`readonly TMPDIR`:** do not mark `TMPDIR` as `readonly` in the calling shell (triggers `rc=15`).
* **Mode B streaming on OpenBSD:** `--stream` combined with `--validate-sml` or `--validate-regex` requires `head -c` / `ghead -c` (install `coreutils` on OpenBSD).
* **Optional `--auth` backend errors:** `--auth` cannot be combined with `--dry-run` (`rc=15`); the `oauth` backend (`oauth_sts.py`) requires `python3 >= 3.10` (stdlib only). `status` and `list-backends` still work if `python3` is absent.

---

## 6. Uninstallation

To completely remove runtime files, extras, and any optional virtualenv created for the GUI, delete the executable and dedicated directories:

```sh
rm -rf bash4llm.d
rm bash4llm
# If an isolated virtualenv was created for --gui:
rm -rf ~/.venv
```

---

## 7. License

Bash4LLM⁺ is released under [**GNU GPL v3.0**](LICENSE) license.
