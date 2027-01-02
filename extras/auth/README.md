[![Logo 320](../../docs/img/bash4llm320.png "Logo bash4llm")](../../README.md)

## Bash4LLM⁺ Optional Authentication Hub & OAuth 2.0 / STS Backend (`extras/auth/`)

[![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-green.svg)](../../LICENSE)

```text
extras/auth/
├── README.md       # This documentation (mode 0600)
├── auth-cli.sh     # Verified multi-backend Bash hub (mode 0600; sourced by ./bash4llm --auth)
└── oauth_sts.py    # OAuth 2.0 PKCE/Device & STS RFC 8693/7523 backend (Python >= 3.10 stdlib, mode 0600)
```

> **Note:** `auth-cli.sh` + `oauth_sts.py` replace the earlier draft `auth_helper.py` (removed). Remove any leftover `auth_helper.py` before regenerating and signing `extras/manifest.sha256`.

### [🇮🇹 Italiano](#sezione-italiana) / [🇬🇧 English](#english-section)

---

<a id="sezione-italiana"></a>
### 🇮🇹 Sezione Italiana

### 1. Scopo e principi invarianti

`extras/auth/` fornisce metodi di autenticazione **aggiuntivi e non sostitutivi** rispetto alle API Key tradizionali. L'autenticazione predefinita del Core **`bash4llm`** resta invariata:

**Vault cifrato `B4LV2` (`./bash4llm --vault`) → variabile d'ambiente → prompt TTY cieco.**

Vincoli progettuali:
* **Approccio rispettoso verso i provider:** nessun aggiramento di policy OAuth, nessun uso di `client_secret` statici distribuiti, nessuna estrazione di cookie/token da browser o CLI first-party.
* **Zero dipendenze `pip`:** `oauth_sts.py` usa esclusivamente la *stdlib* di Python `>= 3.10` (`-I -B`, zero `.pyc`).
* **Verifica crittografica a runtime:** `./bash4llm --auth` mette in staging (`0600` in `BASH4LLM_TMPDIR`) e verifica firma **Ed25519** + SHA-256 sia su `auth-cli.sh` sia su `oauth_sts.py` ad ogni invocazione *(senza pinning della chiave pubblica nel Core: verificare il fingerprint SHA-256 di `official-ed25519.pub` out-of-band)*.
* **Solo token effimeri non persistiti:** i token `ephemeral_access_token` sono esclusi dal Vault `B4LV2` (con `NOTICE` esplicita), gli eventuali `refresh_token` sono sempre scartati e **`BASH4LLM_REQUIRE_VAULT=1`** blocca qualsiasi token effimero (`rc=17`, nessun bypass tramite env).
* **Zero `/tmp` e zero `eval`:** tutte le operazioni su file avvengono via `dir_fd` + `O_NOFOLLOW` + `fstat` dentro directory private utente (`0700`/`0600`). Quando invocato via Core `--auth`, `RUN_TMPDIR` viene rimossa nel subshell così eventuali file `--out-file`/`--out-auto` scritti in `BASH4LLM_TMPDIR` **sopravvivono** all'uscita del Core finché l'utente non li rimuove.

### 2. Comandi principali (via Core — consigliato)

```bash
# Menu interattivo (mostra stato API Key / Vault e lancia il wizard)
./bash4llm --auth
# Alias lungo: ./bash4llm --authentication

# Stato di default API Key, presenza Vault (zero decrypt) e backend disponibili
./bash4llm --auth status
./bash4llm --auth list-backends [--json]

# Wizard guidato interattivo (suggerisce Device Flow su Termux/SSH, loopback su desktop)
./bash4llm --auth wizard

# Elenco e dettaglio profili
./bash4llm --auth list-profiles --verbose   # oppure --json / TSV predefinito
./bash4llm --auth describe <profile> [--json]

# Auto-verifica locale non distruttiva (stdlib, dir_fd, TLS, tmpdir, browser, defaults)
./bash4llm --auth self-check [--json]

# Invocazione esplicita per backend (pronta per futuri backend aggiuntivi)
./bash4llm --auth oauth <cmd> [opzioni...]

# Gestione metadati pubblici non segreti (config/auth-defaults.json, 0600)
./bash4llm --auth defaults show [--json]
./bash4llm --auth defaults clear [--profile <profile>]
```

*Nota:* `--dry-run` non è combinabile con `--auth` / `--authentication` (`rc=15`). Con `auth-cli.sh` il Core funziona in `status` e `list-backends` anche se `python3` non è installato.

### 3. Profili supportati (`oauth_sts.py`)

| Profilo | Flusso | Classe credenziale | Requisiti e note |
| :--- | :--- | :--- | :--- |
| `openrouter-pkce` | `headless` *(default)* / `loopback` | **`static_api_key`** | Genera una **API key persistente** `sk-or-v1-...` (mai effimera). Preferire `--flow loopback` su browser locale (abilita controllo CSRF `state`; `headless` ne è privo). Consigliati `--limit-usd` e `--expiration`. Importarla in `B4LV2`. |
| `huggingface-pkce` | `loopback` (`127.0.0.1` o `localhost` dual-stack) | `ephemeral_access_token` | Richiede `--client-id` pubblico **BYO** (scope default `inference-api`). `refresh_token` scartato. |
| `huggingface-device` | `device` (`RFC 8628`) | `ephemeral_access_token` | Consigliato su **Termux / SSH**. Richiede `--client-id` pubblico **BYO**. `refresh_token` scartato. |
| `openrouter-wif` | `RFC 8693` (`token-exchange`) | `ephemeral_access_token` | Piani Business/Enterprise. TTL massimo accettato `900s` (15 min ES256). |
| `huggingface-tp` | `RFC 8693` (`token-exchange`) | `ephemeral_access_token` | Trusted Publishers (OIDC `id_token` CI → token breve, no `refresh_token`). |
| `generic-rfc8693` | `RFC 8693` (`subject_token` + `subject_token_type`) | `ephemeral_access_token` | Richiede `--token-url` HTTPS + `--allow-custom-endpoint` (o host in `config/auth-allowed-hosts`). Rigetta `assertion`. |
| `generic-rfc7523` | `RFC 7523` (`assertion`) | `ephemeral_access_token` | Richiede `--token-url` HTTPS + `--allow-custom-endpoint` (o host in `config/auth-allowed-hosts`). Rigetta `--subject-token-type` e `--resource`. Supporta `--audience` e `--strict-aud`. |

### 4. Flussi operativi rapidi

#### A. OpenRouter PKCE → importazione nel Vault `B4LV2`
```bash
# 1. Acquisisce la chiave in un file unico 0600 (b4l-cred-openrouter-pkce-<hex>.tmp)
./bash4llm --auth login --profile openrouter-pkce --flow loopback \
  --limit-usd 5.00 --expiration 30-days --out-auto

# 2. Importa la chiave nel Vault (scelta 1 -> 2 -> openrouter)
./bash4llm --vault

# 3. Elimina subito il file temporaneo indicato nei "Next steps"
rm -f -- '<percorso-b4l-cred>'
```
*(Compatibile con `BASH4LLM_REQUIRE_VAULT=1` e con `openrouter.sh` invariato.)*

#### B. Hugging Face Device Flow (Termux / SSH) — token effimero
Solo con `BASH4LLM_REQUIRE_VAULT=0` e **senza** chiave `huggingface` salvata in `B4LV2` (altrimenti il Core dà priorità al Vault):
```bash
# Crea prima una public OAuth app su Hugging Face (Settings -> Connected Applications, scope: inference-api)
./bash4llm --auth login --profile huggingface-device \
  --client-id <YOUR_CLIENT_ID> --save-defaults --out-auto

# Consumo one-shot con rimozione immediata del file (esempio stampato nei "Next steps"):
( HUGGINGFACE_API_KEY="$(cat -- '<percorso-b4l-cred>')" && rm -f -- '<percorso-b4l-cred>' && ./bash4llm --provider huggingface "Hello" )
```

#### C. Scambio `RFC 8693` vs `RFC 7523` e revoca `RFC 7009`
```bash
# RFC 8693 (token-exchange)
./bash4llm --auth exchange --profile openrouter-wif \
  --subject-token-file "$HOME/bash4llm.d/tmp/oidc.jwt" --out-auto

# RFC 7523 (jwt-bearer, endpoint personalizzato + strict audience)
./bash4llm --auth exchange --profile generic-rfc7523 \
  --token-url https://sts.example.com/oauth/token --allow-custom-endpoint \
  --subject-token-file "$HOME/bash4llm.d/tmp/assertion.jwt" \
  --audience https://sts.example.com/oauth/token --strict-aud --out-auto

# Revoca best-effort (su Hugging Face HTTP 200 non è discriminante)
./bash4llm --auth revoke --profile huggingface-device \
  --token-file "$HOME/bash4llm.d/tmp/hf-token.tmp"
```

### 5. File di configurazione opzionali (`0600`, mai segreti)

* **`bash4llm.d/config/auth-defaults.json`** (opt-in tramite `--save-defaults` o `wizard`, schema chiuso `schema_version: 1`): memorizza **solo** `client_id`, `scope` e `redirect_uri` (per profili `loopback`). Rifiuta chiavi sconosciute, duplicate, symlink, `nlink != 1` o permessi scrivibili da gruppo/altri (`rc=17`).
* **`bash4llm.d/config/auth-allowed-hosts`**: elenco testuale (un hostname RFC 1123 per riga, commenti `#`) di endpoint HTTPS personalizzati pre-autorizzati per `generic-*` senza `--allow-custom-endpoint`. Stessi vincoli di sicurezza (`0600`, `nlink == 1`, no FIFO/symlink, `rc=17`).

### 6. Uso standalone (senza Core)

```bash
python3 -I -B "$HOME/bash4llm.d/extras/auth/oauth_sts.py" self-check \
  --bash4llm-dir "$HOME/bash4llm.d"
```
*(L'invocazione standalone non riesegue `verify_module_integrity()` Ed25519 a runtime; preferire sempre `./bash4llm --auth`.)*

### 7. Codici di uscita

| Codice | Significato |
| :---: | :--- |
| `0` | Operazione completata (o annullata volontariamente prima della rete) |
| `2` | Uso CLI non valido |
| `10` | Credenziale mancante |
| `12` | Errore di rete, timeout o TLS |
| `13` | Risposta JSON/OAuth malformata, `expires_in`/`token_type` non validi, payload `> 256 KiB` o frame `B4LA1` invalido |
| `15` | Runtime Python `< 3.10`, `dir_fd` assente, argomenti/profilo/flusso errati, `TMPDIR_UNAVAILABLE`, `FILE_NOT_FOUND`, `DIR_NOT_FOUND`, `OUT_FILE_EXISTS`, TTY mancante, `stdout-raw`/`stdout-nul` su TTY, `--dry-run` con `--auth` |
| `16` | Errore OAuth/API (`access_denied`, `expired_token`, `invalid_grant`, `invalid_client`, `invalid_scope`, timeout polling) |
| `17` | Violazione sicurezza (`REQUIRE_VAULT_BLOCKED`, symlink/permessi/hardlink, firma Ed25519/SHA-256 invalida, redirect `3xx` bloccato, IP privato/CGNAT/metadata bloccato, `AUDIENCE_MISMATCH`, byte di controllo) |
| `130` / `143` | Interruzione `SIGINT` / `SIGTERM` |

### 8. Limiti residui e stato di verifica

* **Token effimeri:** passaggio via env espone `/proc/<pid>/environ` del processo `bash4llm` (stesso UID/`root`) finché non sarà implementato il consumo IPC `B4LA1` su FD/pipe; il Core scrive `hdr_file` (`0600`) durante `curl`; stringhe/byte in CPython non sono azzerabili in modo deterministico; `SIGKILL`/OOM salta la pulizia; flash/F2FS/COW/swap non garantiscono cancellazione fisica.
* **Endpoint personalizzati `generic-*`:** la `urllib` stdlib esegue la propria risoluzione DNS dopo `getaddrinfo()`, quindi il DNS rebinding non è eliminabile del tutto in pure stdlib.
* **File `--out-auto`:** usano il prefisso `b4l-cred-<profile>-<hex>.tmp` (intenzionalmente **escluso** dalla pulizia automatica degli orfani `b4l-auth-*.tmp` affinché sopravvivano fino al consumo); eliminarli sempre con `rm -f`.
* **Stato test e piattaforme:** i soli test mock offline **non** certificano il comportamento reale dei provider live (`openrouter`, `huggingface`, `generic-*`). La compatibilità con `extras/gui-py/ipc.py` e su OS diversi da Termux `aarch64` resta `[UNKNOWN]`.
* **Rinviati a Fase 2:** `cloudflare-pkce`, OAuth BYO su `gemini.sh`, `DPoP` (`RFC 9449`), `botocore`/Bedrock, `vault_set_provider_key()` con `lock_exec` e canale nativo `B4LA1` su FD/pipe nel Core.

---

<a id="english-section"></a>
### 🇬🇧 English Section

### 1. Purpose & Core Invariants

`extras/auth/` provides **additive, non-replacement** authentication workflows alongside API keys. Default authentication in **`bash4llm`** Core remains unchanged:

**Encrypted `B4LV2` Vault (`./bash4llm --vault`) → environment variable → blind TTY prompt.**

Design invariants:
* **Strictly respectful approach toward providers:** no policy bypasses, no bundled static `client_secret`, no scraping/extraction of tokens from browsers or first-party CLIs.
* **Zero `pip` dependencies:** `oauth_sts.py` relies strictly on Python `>= 3.10` stdlib (`-I -B`, zero `.pyc`).
* **Runtime cryptographic verification:** `./bash4llm --auth` stages (`0600` inside `BASH4LLM_TMPDIR`) and verifies mandatory **Ed25519** + SHA-256 signatures on both `auth-cli.sh` and `oauth_sts.py` on every call *(no public key pinning in Core: verify `official-ed25519.pub`'s SHA-256 fingerprint out-of-band)*.
* **Ephemeral-only non-vault tokens:** `ephemeral_access_token` credentials are excluded from `B4LV2` (with an explicit `NOTICE`), any `refresh_token` is discarded, and **`BASH4LLM_REQUIRE_VAULT=1`** blocks ephemeral tokens (`rc=17`, no env bypass).
* **No `/tmp`, no `eval`:** all file operations use `dir_fd` + `O_NOFOLLOW` + `fstat` under private user directories (`0700`/`0600`). When invoked via Core `--auth`, `RUN_TMPDIR` is unset in the subshell so `--out-file`/`--out-auto` files written inside `BASH4LLM_TMPDIR` **persist** after Core exits until removed.

### 2. Primary Commands (via Core — recommended)

```bash
# Interactive selector (default API Key/Vault status + wizard launcher)
./bash4llm --auth
# Long alias: ./bash4llm --authentication

# Default API Key status, Vault presence (no decrypt), and registered backends
./bash4llm --auth status
./bash4llm --auth list-backends [--json]

# Guided interactive wizard (suggests Device Flow on Termux/SSH, loopback on desktop)
./bash4llm --auth wizard

# Profile listing & details
./bash4llm --auth list-profiles --verbose   # or --json / default TSV
./bash4llm --auth describe <profile> [--json]

# Non-destructive local check (stdlib, dir_fd, TLS, tmpdir, browser, defaults)
./bash4llm --auth self-check [--json]

# Explicit backend invocation (extensible for future backends)
./bash4llm --auth oauth <cmd> [options...]

# Manage non-secret public defaults (config/auth-defaults.json, mode 0600)
./bash4llm --auth defaults show [--json]
./bash4llm --auth defaults clear [--profile <profile>]
```

*Note:* `--dry-run` cannot be combined with `--auth` / `--authentication` (`rc=15`). `status` and `list-backends` work even if `python3` is not installed.

### 3. Supported Profiles (`oauth_sts.py`)

| Profile | Flow | Credential class | Requirements & notes |
| :--- | :--- | :--- | :--- |
| `openrouter-pkce` | `headless` *(default)* / `loopback` | **`static_api_key`** | Issues a **persistent** `sk-or-v1-...` API key (never ephemeral). Prefer `--flow loopback` with a local browser (enables CSRF `state` check; `headless` lacks `state`). Use `--limit-usd` and `--expiration`. Store in `B4LV2`. |
| `huggingface-pkce` | `loopback` (`127.0.0.1` or dual-stack `localhost`) | `ephemeral_access_token` | Requires BYO public `--client-id` (default scope `inference-api`). `refresh_token` discarded. |
| `huggingface-device` | `device` (`RFC 8628`) | `ephemeral_access_token` | Recommended on **Termux / SSH**. Requires BYO public `--client-id`. `refresh_token` discarded. |
| `openrouter-wif` | `RFC 8693` (`token-exchange`) | `ephemeral_access_token` | Business/Enterprise plans. Max accepted TTL `900s` (15 min ES256). |
| `huggingface-tp` | `RFC 8693` (`token-exchange`) | `ephemeral_access_token` | Trusted Publishers (CI OIDC `id_token` → short-lived token, no `refresh_token`). |
| `generic-rfc8693` | `RFC 8693` (`subject_token` + `subject_token_type`) | `ephemeral_access_token` | Requires HTTPS `--token-url` + `--allow-custom-endpoint` (or host in `config/auth-allowed-hosts`). Rejects `assertion`. |
| `generic-rfc7523` | `RFC 7523` (`assertion`) | `ephemeral_access_token` | Requires HTTPS `--token-url` + `--allow-custom-endpoint` (or host in `config/auth-allowed-hosts`). Rejects `--subject-token-type` and `--resource`. Supports `--audience` and `--strict-aud`. |

### 4. Quick Workflows

#### A. OpenRouter PKCE → `B4LV2` Vault handover
```bash
# 1. Obtain key into a unique 0600 file (b4l-cred-openrouter-pkce-<hex>.tmp)
./bash4llm --auth login --profile openrouter-pkce --flow loopback \
  --limit-usd 5.00 --expiration 30-days --out-auto

# 2. Import into B4LV2 Vault (menu 1 -> 2 -> openrouter)
./bash4llm --vault

# 3. Delete the temporary file printed under "Next steps" immediately
rm -f -- '<b4l-cred-path>'
```
*(Compatible with `BASH4LLM_REQUIRE_VAULT=1` and unmodified `openrouter.sh`.)*

#### B. Hugging Face Device Flow (Termux / SSH) — ephemeral token
Only when `BASH4LLM_REQUIRE_VAULT=0` and **no** `huggingface` key is stored in `B4LV2` (Vault always takes priority over env vars):
```bash
# Create a public OAuth app on Hugging Face (Settings -> Connected Applications, scope: inference-api)
./bash4llm --auth login --profile huggingface-device \
  --client-id <YOUR_CLIENT_ID> --save-defaults --out-auto

# Single-use consumption with immediate cleanup (printed under "Next steps"):
( HUGGINGFACE_API_KEY="$(cat -- '<b4l-cred-path>')" && rm -f -- '<b4l-cred-path>' && ./bash4llm --provider huggingface "Hello" )
```

#### C. `RFC 8693` vs `RFC 7523` exchange & `RFC 7009` revocation
```bash
# RFC 8693 (token-exchange)
./bash4llm --auth exchange --profile openrouter-wif \
  --subject-token-file "$HOME/bash4llm.d/tmp/oidc.jwt" --out-auto

# RFC 7523 (jwt-bearer, custom endpoint + strict audience)
./bash4llm --auth exchange --profile generic-rfc7523 \
  --token-url https://sts.example.com/oauth/token --allow-custom-endpoint \
  --subject-token-file "$HOME/bash4llm.d/tmp/assertion.jwt" \
  --audience https://sts.example.com/oauth/token --strict-aud --out-auto

# Best-effort revocation (HTTP 200 on Hugging Face is non-discriminating)
./bash4llm --auth revoke --profile huggingface-device \
  --token-file "$HOME/bash4llm.d/tmp/hf-token.tmp"
```

### 5. Optional Configuration Files (`0600`, never secrets)

* **`bash4llm.d/config/auth-defaults.json`** (opt-in via `--save-defaults` or `wizard`, closed `schema_version: 1`): stores **only** `client_id`, `scope`, and `redirect_uri` (for `loopback` profiles). Rejects unknown/duplicate keys, symlinks, `nlink != 1`, or group/world-writable modes (`rc=17`).
* **`bash4llm.d/config/auth-allowed-hosts`**: newline-delimited RFC 1123 HTTPS hostnames (`#` comments allowed) pre-authorized for `generic-*` without `--allow-custom-endpoint`. Enforces `0600`, `nlink == 1`, no symlink/FIFO (`rc=17`).

### 6. Standalone Usage (without Core)

```bash
python3 -I -B "$HOME/bash4llm.d/extras/auth/oauth_sts.py" self-check \
  --bash4llm-dir "$HOME/bash4llm.d"
```
*(Standalone execution skips runtime Ed25519 verification via `verify_module_integrity()`; prefer `./bash4llm --auth`.)*

### 7. Exit Codes

| Code | Meaning |
| :---: | :--- |
| `0` | Success (or user cancelled before starting network auth) |
| `2` | Invalid CLI usage |
| `10` | Missing credential |
| `12` | Network, timeout, or TLS error |
| `13` | Malformed JSON/OAuth response, invalid `expires_in`/`token_type`, response `> 256 KiB`, or invalid `B4LA1` frame |
| `15` | Python `< 3.10`, missing `dir_fd`, invalid args/profile/flow, `TMPDIR_UNAVAILABLE`, `FILE_NOT_FOUND`, `DIR_NOT_FOUND`, `OUT_FILE_EXISTS`, TTY required, `stdout-raw`/`stdout-nul` on TTY, `--dry-run` with `--auth` |
| `16` | OAuth/API error (`access_denied`, `expired_token`, `invalid_grant`, `invalid_client`, `invalid_scope`, poll timeout) |
| `17` | Security violation (`REQUIRE_VAULT_BLOCKED`, symlink/perms/hardlink, Ed25519/SHA-256 failure, blocked `3xx` redirect, blocked private/CGNAT/metadata IP, `AUDIENCE_MISMATCH`, control chars) |
| `130` / `143` | `SIGINT` / `SIGTERM` |

### 8. Residual Limits & Verification Status

* **Ephemeral tokens:** passing via env exposes `/proc/<pid>/environ` of the `bash4llm` process (same-UID/`root`) until in-Core `B4LA1` pipe/FD consumption lands; Core writes a mode-`0600` `hdr_file` during `curl`; CPython `str`/`bytes` cannot be reliably zeroed; `SIGKILL`/OOM skips cleanup; flash/F2FS/COW/swap cannot guarantee physical erasure.
* **Custom `generic-*` endpoints:** stdlib `urllib` performs its own DNS lookup after `getaddrinfo()`, so DNS rebinding cannot be fully prevented in pure stdlib.
* **`--out-auto` files:** use prefix `b4l-cred-<profile>-<hex>.tmp` (intentionally excluded from `b4l-auth-*.tmp` stale cleanup so they persist until used); always delete them with `rm -f`.
* **Testing & platform status:** offline mocks do **not** certify live provider endpoints (`openrouter`, `huggingface`, `generic-*`). Compatibility with `extras/gui-py/ipc.py` and OSes other than Termux `aarch64` remains `[UNKNOWN]`.
* **Deferred to Phase 2:** `cloudflare-pkce`, BYO OAuth in `gemini.sh`, `DPoP` (`RFC 9449`), `botocore`/Bedrock, `vault_set_provider_key()` with `lock_exec`, and native in-Core `B4LA1` FD/pipe handling.

---
