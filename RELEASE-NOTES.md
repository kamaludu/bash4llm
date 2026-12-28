[![Logo 320](docs/img/bash4llm320.png "Logo bash4llm")](README.md)

[![Latest Release](https://img.shields.io/github/v/release/kamaludu/bash4llm?style=flat&color=4EAA25&label=version&labelColor=2B2B2B&logo=gnu-bash&logoColor=white)](https://github.com/kamaludu/bash4llm/releases)  

# Bash4LLM⁺ v2.9.0 — Release Notes  [🇮🇹](#-sezione-italiana) [🇬🇧](#-english-section)

**Data / Date:** 2026-12-20  
**Stato / Status:** Stable – Hardened Core, WebApp GUI, B4LV2 Encrypt-then-MAC Vault, Ed25519 Offline Docs & Provider API v1 Release (Upgrade from v2.8.5)

---

## 🇮🇹 Sezione Italiana

### Novità Principali & Hardening di Sicurezza del Core
* **Zero-Eval Integrale nel Core (`_restore_trap_no_eval`)**: Rimosso anche l'ultimo costrutto `eval` residuo per il ripristino delle trap dei segnali (`INT` e `TERM`). Il Core `./bash4llm` è ora certificato **100% Zero-Eval**.
* **Trasporto di Rete e Secret Redaction (`_exec_curl_secure`)**: Eliminata l'esposizione di token o chiavi via `/dev/fd/3`; le credenziali vengono scritte in un file temporaneo privato `0600` (`-H @"$hdr_file"`), rimosso subito dopo la richiesta. La chiamata viene eseguita all'interno di `_run_clean_env` (che chiude i file descriptor `3` e `8` e azzera le variabili non whitelisted). Validazione HTTPS rigorosa (`_validate_provider_url`, `--max-redirs 0`, `--proto '=https'`).
* **Sanificazione Ambiente all'Avvio**: Rimozione automatica tramite `unset` della variabile `BASH4LLM_AUTH_TOKEN` (che non bypassa più il rate limit) e delle variabili ad alto rischio (`BASH_ENV`, `ENV`, `CDPATH`, `GLOBIGNORE`, `PS4`, `BASH_XTRACEFD`, `BASH_LOADABLES_PATH`).
* **Hardening Filesystem e Rifiuto Hardlink (`validate_path_security`)**: Introduzione del vincolo vincolante **`nlink == 1` su tutti i file regolari** per prevenire evasioni anti-tamper (incompatibile con copie hardlink `cp -l`). Le directory gestite su **WSL 2** devono risiedere rigorosamente su filesystem Tier-1 (`ext4`/`tmpfs`), rifiutando *fail-closed* i mount Tier-2 (`drvfs`/`9p`/`virtiofs`). Su **Cygwin** vengono respinti i percorsi UNC (`//`). La variabile `BASH4LLM_IGNORE_SEC_CHECKS` viene ignorata.
* **Verifica Crittografica Ed25519 Obbligatoria**: La firma Ed25519 (`manifest.sha256.sig` verificata con `official-ed25519.pub` su snapshot in staging) e il controllo SHA-256 a *closed allowlist* sono ora **sempre vincolanti e fail-closed (`rc=17`)** per tutti i moduli `vendor` e durante `--install-extras` (rimossa la precedente variabile `BASH4LLM_REQUIRE_MANIFEST_SIG`).
* **Anonimizzazione Thread ID (Solo SHA-256)**: Eliminato il fallback legacy MD5 in `anonymize_thread_id`: gli identificatori vengono preventivamente validati (`thread_validate_id`, charset `[A-Za-z0-9._-]{1,128}`) e convertiti esclusivamente tramite hash SHA-256 (`rc=17` in assenza di digest valido).
* **Estensione delle Guardie di Memoria (`readonly -f`)**: Sigillate in memoria **54** funzioni critiche del Core (inclusi tutti gli helper `P-NEUTRAL`, i parser mount/lstat e i filtri di sanitizzazione) e bloccate le variabili `BASH4LLM_STAT_BIN`, `BASH4LLM_STAT_DIALECT` e `BASH4LLM_HEAD_C_BIN`.
* **Risoluzione Argomenti Rigorosa**: Gli argomenti posizionali non vengono mai interpretati come file (richiesto esplicitamente il flag `-f`).

### Crittografia & Key Vault `B4LV2` (Encrypt-then-MAC)
* **Nuovo Standard `B4LV2`**: Cifratura simmetrica AES-256-CBC con KDF `pbkdf2-sha512` portata a **220.000 iterazioni** per `keys.enc` (Master Key) e `keys.rec` (Recovery Key). Il database `keys.dat` adotta derivazione separata delle chiavi crittografiche e di autenticazione tramite HMAC-SHA256 (RFC 2104) con verifica MAC a lunghezza costante prima di ogni decifratura (`enc -d`).
* **Nessuna Esposizione in `argv` o `env:`**: La passphrase viene passata esclusivamente su File Descriptor dedicato (`-pass fd:3`), con arresto *fail-closed* (`rc=17`) se manca il supporto PBKDF2 in OpenSSL e divieto assoluto di generatori pseudocasuali deboli.

### Nuove Interfacce e Documentazione Offline
* **WebApp GUI Locale (`extras/gui-py/`)**: Nuova interfaccia grafica su browser invocabile via `--gui` o `--webapp` in Python >= 3.10 (FastAPI + Uvicorn) e frontend HTML5/CSS/Vanilla JS (zero CDN, zero `innerHTML` in `app.js`). Implementa streaming SSE, CSP restrittiva (`default-src 'none'`), `nosniff`, `DENY`, `no-referrer`, `Cache-Control: no-store`, validazione Host/Origin/`Sec-Fetch-Site`/CSRF, upload confinati in `gui_uploads/` (`10 MiB` cap, validazione UTF-8/C0/C1/Bidi, `O_EXCL|O_NOFOLLOW`), blocco option-injection CLI, IPC `B4LV2` verso il Core verificato Ed25519 (segreti passati su `stdin` delimitati da NUL) e arresto automatico per inattività dopo **30 minuti (1800 s)**.
* **Manuali Utente Offline Verificati Ed25519 (`--man`, `--man-it`)**: Nuove opzioni CLI per consultare i manuali in lingua inglese (`manual-en.txt`) e italiana (`manual-it.txt`), verificati crittograficamente su staging copy e paginati con `less` (`LESSSECURE=1` in `_run_clean_env` su TTY) o `cat`. Se il manuale è assente, il Core fallisce esplicitamente con `rc=15` senza fallback silenziosi tra lingue.
* **Autocompletamento Bash Nativo**: Script `extras/docs/bash4llm-completion.sh` aggiornato per supportare tutte le 70 opzioni e alias della CLI v2.9.0.0.

### Architettura Provider e 11 Helper `P-NEUTRAL`
* **11 Helper Condivisi `_b4l_provider_*`**: Il Core centralizza la logica di parsing e mediazione HTTP mettendo a disposizione dei provider helper riutilizzabili e protetti da `readonly -f` per: risoluzione chiavi (`_b4l_provider_resolve_key`), raccolta messaggi multi-sorgente con `jq --rawfile` (`_b4l_provider_collect_messages`), finalizzazione e staging Base64 (`_b4l_provider_finalize_payload`), payload builder OpenAI (`_b4l_provider_build_payload_openai`), chiamate sincrone (`_b4l_provider_call_sync`), streaming Mode A/B (`_b4l_provider_call_streaming` e `_b4l_provider_call_streaming_openai`), fetch JSON catalogo (`_b4l_provider_fetch_json`), salvataggio modelli con lock (`_b4l_provider_save_models`), diagnostica chiave (`_b4l_provider_validate_key`) e auto-selezione modello (`_b4l_provider_auto_select_model`).
* **Nuovo Provider OpenRouter (`openrouter.sh`)**: Aggiunto modulo driver ufficiale `vendor` per l'interfacciamento con gli endpoint OpenRouter.
* **File URL Dedicato per Provider**: Persistenza canonica in `config/provider-url.<prov>` con validazione formale HTTPS.

### Streaming Mode A vs Mode B e Validazione Semantica
* **Mode A (Fast Direct Streaming)**: Streaming SSE con raw tee limitato a 20 MiB (`BASH4LLM_MAX_STREAM_RAW_BYTES`) e supporto a `--sanitize` (`_sanitize_ecma48_utf8 --sse-b64lines`).
* **Mode B (Validated Bounded Streaming)**: Attivata automaticamente quando `--stream` è combinato con `--validate-sml` o `--validate-regex`. Il flusso viene accumulato in un buffer contingentato a **10 MiB** tramite `$BASH4LLM_HEAD_C_BIN -c`; l'output viene rilasciato al terminale solo dopo aver superato con successo la validazione sintattica/semantica, bloccando l'esecuzione con `rc=13` in caso di violazione.
* **Validatore SML v2.0 Nativo**: Il Core integra il controllo sintattico EBNF SML v2.0 in AWK puro (`_validate_sml_file`), verificando la conformità byte pre/post sanitizzazione e la corretta transizione degli stati per i 5 blocchi obbligatori. L'hook opzionale `sml-gate.sh` (`BASH4LLM_HOOK_MODULE=sml-gate`) effettua lo stripping dei fence Markdown e la convalida semantica dell'enum `EVIDENCE_TYPE`.

### Invarianti di Non-Interferenza CLI & Esecuzione Batch
* **Anti-Conflict Gates (Fail-Closed `rc=15`)**: Rifiuto all'avvio di combinazioni di opzioni incompatibili: `--stream` con `--json`/`--pretty` (D2); `--json-input` con `--thread` (B-07) o con `--batch` (ADV-3.1); `--dry-run` con validatori sintattici, comandi persistenti o `--vault` (D5).
* **Ranking dei Codici d'Uscita in Modalità Batch (`_batch_exit_rank`)**: Se durante l'esecuzione di `--batch` si verificano errori eterogenei, il Core restituisce deterministicamente il codice a gravità maggiore ($17 > 15 > 10 > 11 > 16 > 12 > 13 > 14 > 0$) e registra ogni fallimento atomico in `history/batch-errors.log`.
* **Sandboxing Isolato per `--dry-run`**: La simulazione di `buildpayload_*` viene isolata in una sandbox temporanea effimera ripulita da chiavi e certificati (`*vault*`, `*.enc`, `*.dat`, `*.key`), con verifica del perimetro prima di promuovere il payload.

### Riorganizzazione Test Suite e Tooling
* **Rimozione gatekeeper `extras/test/` e suite del repository (`tests/`)**: Rimossi i vecchi flag CLI `--run-all-test` / `--run-all-tests` (C-07) e il gatekeeper verso `extras/test/run-all-tests.sh` (`post-C4`). Il flag **`--test`** resta un segnaposto neutro riservato a uso futuro (`rc=15`); i test automatici offline del repository risiedono in `tests/smoke.sh` e `tests/regression_tests.sh`.
* **Ricollocazione generatore manifest (`tools/generate-manifest.sh`)**: Spostato fuori da `extras/` in `tools/` così `extras/` resta un bundle runtime puro direttamente installabile con `./bash4llm --install-extras ./extras` senza staging.

---

## 🇬🇧 English Section

### Key Features & Core Security Hardening
* **Full Zero-Eval Core Architecture (`_restore_trap_no_eval`)**: Completely eliminated the last remaining dynamic `eval` construct previously used for signal trap restoration (`INT` and `TERM`). The `./bash4llm` Core is now certified **100% Zero-Eval**.
* **Hardened Network Transport & Secret Redaction (`_exec_curl_secure`)**: Eliminated token passing via `/dev/fd/3`; authorization credentials are now written to a private `0600` temporary file (`-H @"$hdr_file"`), unlinked immediately after request completion. Invocations execute inside `_run_clean_env` (which closes file descriptors `3` and `8` and strips non-whitelisted environment variables). Enforced strict HTTPS validation (`_validate_provider_url`, `--max-redirs 0`, `--proto '=https'`).
* **Startup Environment Sanitization**: Automatic unsetting of `BASH4LLM_AUTH_TOKEN` (no longer bypasses rate limits) and high-risk environment variables (`BASH_ENV`, `ENV`, `CDPATH`, `GLOBIGNORE`, `PS4`, `BASH_XTRACEFD`, `BASH_LOADABLES_PATH`).
* **Filesystem Hardening & Hardlink Rejection (`validate_path_security`)**: Mandatory enforcement of **`nlink == 1` on all regular files** to prevent anti-tamper evasions (incompatible with hardlink backups like `cp -l`). On **WSL 2**, managed directories are strictly confined to Tier-1 filesystems (`ext4`/`tmpfs`), rejecting Tier-2 mounts (`drvfs`/`9p`/`virtiofs`) fail-closed. On **Cygwin**, UNC paths (`//`) are rejected. `BASH4LLM_IGNORE_SEC_CHECKS` is ignored.
* **Mandatory Ed25519 Cryptographic Verification**: Ed25519 signature validation (`manifest.sha256.sig` verified against `official-ed25519.pub` on an isolated staging snapshot) and closed-allowlist SHA-256 checks are now **always mandatory and fail-closed (`rc=17`)** for all `vendor` modules and during `--install-extras` (the legacy `BASH4LLM_REQUIRE_MANIFEST_SIG` variable has been deprecated).
* **Thread Anonymization (SHA-256 Only)**: Deprecated and removed legacy MD5 fallbacks in `anonymize_thread_id`: thread identifiers are syntactically validated (`thread_validate_id`, charset `[A-Za-z0-9._-]{1,128}`) and hashed strictly via SHA-256 (`rc=17` if no valid digest is produced).
* **Expanded Read-Only Function Seals (`readonly -f`)**: Memory-sealed **54** critical Core functions (including all `P-NEUTRAL` helpers, mount/lstat validators, and sanitizers) and locked `BASH4LLM_STAT_BIN`, `BASH4LLM_STAT_DIALECT`, and `BASH4LLM_HEAD_C_BIN`.
* **Strict Argument Parsing**: Positional CLI arguments are never interpreted as file paths (the `-f` flag is strictly required).

### Cryptography & Key Vault `B4LV2` (Encrypt-then-MAC)
* **New `B4LV2` Standard**: Symmetric AES-256-CBC encryption with `pbkdf2-sha512` key derivation increased to **220,000 iterations** for `keys.enc` (Master Key) and `keys.rec` (Recovery Key). Secret database `keys.dat` implements separate encryption and authentication key derivation via HMAC-SHA256 (RFC 2104) with constant-time MAC verification prior to decryption (`enc -d`).
* **Zero Secret Leaking in `argv` or `env:`**: Passphrases pass exclusively over dedicated file descriptors (`-pass fd:3`), failing closed (`rc=17`) if OpenSSL lacks PBKDF2 support, with weak PRNG fallbacks completely eliminated.

### New User Interfaces & Offline Documentation
* **Local WebApp GUI (`extras/gui-py/`)**: New browser interface launched via `--gui` or `--webapp`, built on Python >= 3.10 (FastAPI + Uvicorn) and zero-framework HTML5/CSS/Vanilla JS (zero CDN, zero `innerHTML` in `app.js`). Features SSE streaming, strict CSP (`default-src 'none'`), `nosniff`, `DENY`, `no-referrer`, `Cache-Control: no-store`, Host/Origin/`Sec-Fetch-Site`/CSRF validation, isolated uploads in `gui_uploads/` (`10 MiB` cap, UTF-8/C0/C1/Bidi validation, `O_EXCL|O_NOFOLLOW`), CLI option-injection protection, `B4LV2` IPC via Ed25519-verified Core (NUL-delimited `stdin` secrets), and automatic idle shutdown after **30 minutes (1800 s)**.
* **Offline Ed25519-Verified User Manuals (`--man`, `--man-it`)**: New CLI flags to inspect offline English (`manual-en.txt`) and Italian (`manual-it.txt`) user manuals, cryptographically verified on a staging copy and paged via `less` (`LESSSECURE=1` in `_run_clean_env` on TTY) or `cat`. If a manual is missing, Core fails explicitly with `rc=15` without cross-language fallbacks.
* **Native Bash Completion**: Script `extras/docs/bash4llm-completion.sh` updated to support all 70 CLI options and aliases of v2.9.0.0.

### Extended Provider Architecture & 11 `P-NEUTRAL` Helpers
* **11 Shared `_b4l_provider_*` Helpers**: Centralized HTTP transport and parsing logic providing reusable, `readonly -f` sealed helpers for: key resolution (`_b4l_provider_resolve_key`), multi-source message collection with `jq --rawfile` (`_b4l_provider_collect_messages`), payload staging (`_b4l_provider_finalize_payload`), OpenAI payload building (`_b4l_provider_build_payload_openai`), sync dispatch (`_b4l_provider_call_sync`), Mode A/B streaming (`_b4l_provider_call_streaming` and `_b4l_provider_call_streaming_openai`), catalog JSON fetching (`_b4l_provider_fetch_json`), locked model saving (`_b4l_provider_save_models`), key validation (`_b4l_provider_validate_key`), and auto-model selection (`_b4l_provider_auto_select_model`).
* **New OpenRouter Provider (`openrouter.sh`)**: Added official `vendor` driver module for OpenRouter endpoints.
* **Per-Provider Dedicated URL Files**: Canonical persistence in `config/provider-url.<prov>` with strict HTTPS validation.

### Streaming Mode A vs Mode B & Semantic Validation
* **Mode A (Fast Direct Streaming)**: SSE streaming with raw tee bounded to 20 MiB (`BASH4LLM_MAX_STREAM_RAW_BYTES`) and `--sanitize` support (`_sanitize_ecma48_utf8 --sse-b64lines`).
* **Mode B (Validated Bounded Streaming)**: Automatically activated when `--stream` is combined with `--validate-sml` or `--validate-regex`. Stream output accumulates into a strict **10 MiB** buffer via `$BASH4LLM_HEAD_C_BIN -c`; output is released to the terminal only after passing syntactic/semantic checks, aborting with `rc=13` on violation.
* **Native SML v2.0 Validator**: Core integrates native EBNF SML v2.0 validation in pure AWK (`_validate_sml_file`), verifying pre/post sanitization byte identity and state transitions across all 5 mandatory sections. The opt-in `sml-gate.sh` hook (`BASH4LLM_HOOK_MODULE=sml-gate`) handles Markdown fence stripping and `EVIDENCE_TYPE` enum validation.

### CLI Anti-Conflict Invariants & Batch Execution
* **Anti-Conflict Gates (Fail-Closed `rc=15`)**: Early rejection of conflicting option combinations: `--stream` with `--json`/`--pretty` (D2); `--json-input` with `--thread` (B-07) or with `--batch` (ADV-3.1); `--dry-run` with syntax validators, persistent commands, or `--vault` (D5).
* **Batch Exit Code Ranking (`_batch_exit_rank`)**: When `--batch` encounters heterogeneous failures, Core deterministically returns the highest-severity exit code ($17 > 15 > 10 > 11 > 16 > 12 > 13 > 14 > 0$) and appends structured error entries to `history/batch-errors.log`.
* **Isolated Sandboxing for `--dry-run`**: Execution of `buildpayload_*` is sandboxed within a temporary mock directory stripped of secret files (`*vault*`, `*.enc`, `*.dat`, `*.key`), validating path containment prior to payload promotion.

### Test Suite & Tooling Reorganization
* **Removal of `extras/test/` gatekeeper and repository suite (`tests/`)**: Removed legacy CLI flags `--run-all-test` / `--run-all-tests` (C-07) and the gatekeeper delegating to `extras/test/run-all-tests.sh` (`post-C4`). The **`--test`** flag remains a neutral placeholder reserved for future use (`rc=15`); automated offline repository tests reside in `tests/smoke.sh` and `tests/regression_tests.sh`.
* **Manifest generator relocation (`tools/generate-manifest.sh`)**: Moved outside `extras/` into `tools/` so `extras/` stays a pure runtime bundle directly installable via `./bash4llm --install-extras ./extras` without staging.

---

*This release notes document corresponds to release <a href='https://github.com/kamaludu/bash4llm/releases/tag/v2.9.0'>Bash4LLM⁺ v2.9.0</a>.*
