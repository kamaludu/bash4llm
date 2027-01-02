[![Logo 320](../docs/img/bash4llm320.png "Logo bash4llm")](../README.md)

# Bash4LLM⁺ Extras

[![Manifest Integrity & Auto-Update](https://github.com/kamaludu/bash4llm/actions/workflows/extras-integrity-manifest.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/extras-integrity-manifest.yml)
[![Latest Release](https://img.shields.io/github/v/release/kamaludu/bash4llm?sort=semver&style=flat&color=4EAA25&label=version&labelColor=2B2B2B&logo=gnu-bash&logoColor=white)](https://github.com/kamaludu/bash4llm/releases)

```text
extras/
├── auth/                     # Optional Multi-Backend Auth Hub & OAuth/STS Backend
│   ├── README.md
│   ├── auth-cli.sh           # Verified Bash hub (chmod 600; sourced by ./bash4llm --auth)
│   └── oauth_sts.py          # OAuth 2.0 / STS backend (Python >= 3.10 stdlib, chmod 600)
├── chat/                     # Text User Interface (TUI) REPL & Translations
│   ├── langs/
│   │   ├── de.properties
│   │   ├── en.properties
│   │   ├── es.properties
│   │   ├── fr.properties
│   │   └── it.properties
│   ├── SPEC-TUI.md
│   └── tui-repl.sh           # Interactive TUI REPL CLI entrypoint (chmod 700)
├── docs/                     # Core Documentation & Reference Notes
│   ├── bash4llm-completion.sh  # Native Shell Autocompletion Module
│   ├── core-notes.sh
│   ├── help.txt
│   ├── manual-en.txt
│   └── manual-it.txt
├── gui-py/
│   ├── gui-py.sh             # Launcher CLI Wrapper (POSIX Bash 4.0+, 0700)
│   ├── main.py               # Entrypoint Adapter Python 3.10+ (FastAPI + Uvicorn)
│   ├── config.py             # Dataclass, Runtime Settings, Temp Validation
│   ├── models.py             # Dataclass Job, State Enum, Termination Cause
│   ├── security.py           # Host/Origin Validation, Cookies, CSRF, Single-Instance Lock
│   ├── ipc.py                # Subprocess Executor, Pipe I/O, UTF-8 Decoder, SSE Dispatcher
│   ├── static/
│   │   ├── index.html        # Progressive Enhancement SPA HTML5
│   │   ├── help.html         # Help file
│   │   ├── error.html        # Error template HTTP 401/403/500 minimal
│   │   ├── style.css         # Design UI responsive zero-framework
│   │   └── app.js            # SSE Streamer, CSRF Fetch, Form Enhancements
│   └── langs/                # Multilingual translations 
│       ├── de.json
│       ├── en.json
│       ├── es.json
│       ├── fr.json
│       └── it.json
├── hooks/                    # Hooks 
│   ├── sml-gate.sh           # Structured Metadata Layout - Semantic Safety Gate
│   └── sml-readme.md 
├── providers/                # Optional LLM Provider Extension Modules
│   ├── gemini.sh
│   ├── huggingface.md
│   ├── huggingface.sh
│   ├── mistral.sh
│   └── openrouter.sh
├── security/                 # Active Security, Encryption & Output Sanitization
│   ├── OPENSSL-HELPER.md
│   ├── openssl-helper.sh     # Encrypted OpenSSL Key Vault Engine (chmod 600, sourced)
│   └── output-sanitizer.sh   # Zero-Eval ANSI Filter & Output Sanitizer (chmod 700)
├── session/                  # Token-Aware Session Engine Extension
│   ├── README.md
│   ├── session-engine.sh
│   └── struttura.md
├── templates/                  
│   └── sml.txt               # Structured Metadata Layout v2.0 prompt template 
├── manifest.sha256           # SHA-256 Cryptographic Module Integrity Manifest
├── manifest.sha256.sig       # Ed25519 Cryptographic Signature
└── official-ed25519.pub      # Official Ed25519 Public Key

```

**Installazione / Installation**

`./bash4llm --install-extras [</path/to/extras/>]` *(opzionale; default `./extras`; supportati anche `--install-extra` e la forma `=<dir>`)*

> **Nota / Note:** Lo strumento di generazione e firma del manifest risiede in `tools/generate-manifest.sh` (fuori dal bundle runtime `extras/`, così `./bash4llm --install-extras ./extras` è direttamente utilizzabile senza staging). L'opzione `./bash4llm --test` è un segnaposto neutro riservato a uso futuro (`rc=15`); i test automatici del repository risiedono in `tests/`.

## [🇮🇹 Italiano](#sezione-italiana) / [🇬🇧 English](#english-section)

---

# Ecosistema e Moduli Estesi (Extras) — Bash4LLM⁺

<a id="sezione-italiana"></a>
### 🇮🇹 Sezione Italiana

La cartella `extras/` ospita l'ecosistema di estensioni modulari e opzionali per **Bash4LLM⁺** (`v2.9.0.0`, dominio di fiducia `vendor`). L'architettura è rigorosamente segregata: il Core `./bash4llm` rimane un componente autonomo basato sulle sole dipendenze di sistema standard (Bash 4.2+, `printf`, `stat`/`gnustat`/`gstat` e 31 utilità POSIX/core quali `jq`, `curl`, `awk`, `sed`, `env`), mentre gli *extras* estendono le capacità operative integrando dipendenze opzionali e circoscritte (*soft dependencies* come OpenSSL >= 1.1.1/3+ con `-rawin`/PBKDF2 o Python >= 3.10). I moduli personalizzati non firmati dall'utente risiedono invece nel dominio separato `bash4llm.d/local-extras/` (`--provider local:<nome>`).

Tutti i componenti in `extras/` operano in conformità a quattro invarianti architetturali primarie:
1. **Zero-Eval**: Nessun uso del comando dinamico `eval` sui flussi di input, payload o risposte generate.
2. **Isolamento Workspace**: Nessuna allocazione nella directory condivisa `/tmp`. I file temporanei risiedono esclusivamente sotto `BASH4LLM_TMPDIR` / `RUN_TMPDIR` con permessi `0700` (`umask 077`).
3. **Principio del Minimo Privilegio**: Dopo la verifica di `--install-extras`, le directory sono impostate a `0700` e i file regolari a `0600`. Il bit di esecuzione (`0700`) è concesso esclusivamente agli entrypoint runtime autorizzati (`chat/tui-repl.sh`, `gui-py/gui-py.sh`, `security/output-sanitizer.sh`).
4. **Modello Manifest-Authorized (Ed25519 + SHA-256)**: Nessun modulo `vendor` viene caricato o eseguito implicitamente; ogni risorsa deve superare `validate_path_security` (`nlink == 1`, assenza di symlink, proprietà UID, permessi non scrivibili da gruppo/altri), essere registrata in `extras/manifest.sha256` (*closed allowlist* durante `--install-extras`) e superare la verifica obbligatoria della firma **Ed25519** (`manifest.sha256.sig` + `official-ed25519.pub`) su copia di staging isolata. Qualsiasi firma mancante/invalida, mismatch SHA-256 o violazione di percorso applica una politica *fail-closed* immediata restituendo `17` (`BASH4LLM_ERR_SEC`).

---

## Mappa Architetturale

```text
extras/
├── auth/          # Helper opzionale OAuth/STS multi-provider (Python >= 3.10 solo stdlib)
├── chat/          # Interfaccia REPL a schermo intero (TUI nativa Bash)
├── docs/          # Autocompletamento shell Bash e documentazione tecnica
├── gui-py/        # WebApp GUI locale basata su FastAPI / Python 3.10+
├── hooks/         # Gate semantici e filtri post-esecuzione (SML Gate)
├── providers/     # Moduli driver per provider LLM OpenAI-compatibili
├── security/      # Key Vault cifrato OpenSSL e sanitizzazione ANSI
└── session/       # Advanced Session Engine (NDJSON segmentato, rotazione e cache)
```

---

## Dettaglio dei Componenti

### 1. Interfacce Utente (`chat/` e `gui-py/`)
* **Interactive TUI REPL (`extras/chat/tui-repl.sh`)**
  * **Invocazione Core:** `bash4llm --chat` oppure `bash4llm --tui`
  * **Caratteristiche:** Terminal User Interface interattiva a schermo intero scritta nativamente in Bash 4.0+ (nessuna dipendenza aggiuntiva oltre a quelle del Core). Offre supporto multilingua tramite file `.properties` (`it`, `en`, `es`, `fr`, `de`), gestione cronologia multi-riga, comandi slash (`/`) e commutazione dinamica di provider, modello e temperatura.
* **WebApp GUI Bridge (`extras/gui-py/`)**
  * **Invocazione Core:** `bash4llm --gui` oppure `bash4llm --webapp`
  * **Requisiti:** Python >= 3.10 con i pacchetti `fastapi`, `uvicorn`, `pydantic` e `python-multipart` installati manualmente dall'utente (policy **Zero-Automatisms**: nessun avvio automatico di `pip`; su Termux e distro PEP 668 usare un virtualenv dedicato, es. `~/.venv`).
  * **Caratteristiche:** Server locale asincrono (FastAPI + Uvicorn) che espone un'interfaccia responsive SPA a zero framework HTML5/CSS/JS (zero `innerHTML` in `app.js`). Implementa streaming SSE, CSP rigorosa (`default-src 'none'`), `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store`, validazione Host/Origin/`Sec-Fetch-Site` e CSRF, lock per istanza singola, rate-limit su `/api/vault/unlock`, upload confinati in `gui_uploads/` (limite `10 MiB`, validazione UTF-8/C0/C1/Bidi, `O_EXCL|O_NOFOLLOW`), blocco option-injection sui parametri CLI, IPC `B4LV2` verso il Core verificato Ed25519 (segreti passati via `stdin` delimitati da NUL) e arresto automatico per inattività dopo **30 minuti (1800 s)**.

### 2. Provider Estesi (`extras/providers/`)
* **Invocazione Core:** `bash4llm --provider [vendor:|local:]<nome>` (es. `--provider gemini` o `--provider vendor:openrouter`; la forma `--provider=` non è supportata).
* **Moduli Inclusi:** `gemini.sh` (Google Gemini), `huggingface.sh` (Hugging Face Inference Endpoints), `mistral.sh` (Mistral AI), `openrouter.sh` (OpenRouter).
* **Contratto Pubblico:** Ciascun provider implementa in modo isolato almeno `buildpayload_<provider>` e `call_api_<provider>` (contratto API v1, `BASH4LLM_SUPPORTED_PROVIDER_API=1`), potendo appoggiarsi agli 11 helper condivisi `P-NEUTRAL` del Core (`_b4l_provider_*`) e al file URL per-provider `config/provider-url.<prov>`. Il caricamento avviene tramite copia di staging in `BASH4LLM_TMPDIR`, verifica `verify_module_integrity` (Ed25519 + SHA-256 per `vendor`, `validate_path_security` per `local`), import in subshell con `_strip_secret_vars`, snapshot/restore dell'ambiente shell e filtro whitelist delle funzioni esportate tramite `comm`.

### 3. Sicurezza, Cifratura e Sanitizzazione (`extras/security/`)
* **OpenSSL Key Vault Helper (`openssl-helper.sh`)**
  * **Invocazione Core:** `bash4llm --vault`
  * **Caratteristiche:** Gestione crittografica locale delle chiavi API in formato **`B4LV2` Encrypt-then-MAC**: chiave master e recovery cifrate in `keys.enc` / `keys.rec` (`pbkdf2-sha512`, `220000` iterazioni) e archivio dati cifrato in `keys.dat` con derivazione separata delle chiavi di cifratura e autenticazione (HMAC-SHA256 RFC 2104) e verifica MAC a lunghezza costante prima della decifratura (`enc -d`). Usa `-pass fd:3` (zero `env:` e zero `argv`), è *fail-closed* con `rc=17` in assenza di supporto PBKDF2 e non adotta fallback PRNG deboli.
* **Output Sanitizer Engine (`output-sanitizer.sh`)**
  * **Invocazione Core vs Opt-In:** Il flag Core `bash4llm --sanitize` attiva il filtro nativo del Core `_sanitize_ecma48_utf8` (ECMA-48, C0/C1, Bidi, UTF-8 RFC 3629) sia in streaming che in modalità sincrona (`--strict-output` non è supportato dal Core). Lo script `extras/security/output-sanitizer.sh` (`chmod 700`) resta disponibile separatamente come post-filtro opt-in Zero-Eval basato su `awk`/`tr`.

### 4. Advanced Session Engine (`extras/session/`)
* **Attivazione:** Automatica se `BASH4LLM_SESSION_ENGINE=on` (default).
* **Caratteristiche:** Progettato per prevenire il degrado prestazionale nelle conversazioni estese:
  * **Segmentazione e Rotazione:** Ruota i file NDJSON in segmenti numerati (`<sid>.NNN.ndjson`) al raggiungimento della soglia configurata (default 1MB, `BASH4LLM_SESSION_SEGMENT_MAX_BYTES`), con supporto alla compressione `.gz`.
  * **Deduplicazione:** Elimina l'accodamento di messaggi identici ravvicinati.
  * **Finestra di Contesto Dinamica:** Ricostruzione deterministica del payload per numero esplicito di messaggi ($N$) o budget di byte (`target_bytes`).
  * **In-Memory Cache:** Cache associativa in memoria con TTL (default 30s) invalidata a ogni nuovo append atomico.

### 5. Semantic Safety Hooks (`extras/hooks/`)
* **SML Safety Gate (`sml-gate.sh`)**
  * **Invocazione Core:** `BASH4LLM_HOOK_MODULE=sml-gate bash4llm --template sml.txt "<prompt>"` *(attivazione esplicita opt-in dell'hook; per la sola validazione nativa SML v2.0 integrata nel Core senza hook esterno usare `--validate-sml`; il flag `-t` non esiste)*
  * **Caratteristiche:** Hook isolato verificato via Ed25519 + SHA-256 (`verify_module_integrity`) e caricato tramite `execute_isolated_hook` in subshell privata con `_strip_secret_vars` e parser whitelist senza `eval`. Convalida formalmente che l'output dell'LLM sia conforme allo standard *Structured Metadata Layout* (SML v2.0): rimuove eventuali fence Markdown esterni tramite AWK, verifica la presenza rigorosa dei blocchi obbligatori (`SML_VERSION: 2.0`, `LISTEN_SUMMARY:`, `CONVERSATION_OUTCOME:`, `PROPOSED_TRANSITION:`, `EVIDENCE_TYPE:`) e convalida la categoria epistemica; in caso di esito positivo emette `TRANSFORMED_PAYLOAD` in Base64 RFC 4648, mentre in caso di violazione schema/sintassi blocca l'esecuzione in modalità *fail-closed* (exit code `13` / `SYNTAX_VAL`).

### 6. Autocompletamento e Documentazione (`extras/docs/`)
* **Shell Completion Module (`bash4llm-completion.sh`)**
  * **Attivazione:** Sourcing diretto (`source extras/docs/bash4llm-completion.sh`) oppure sourcing del Core (`. ./bash4llm`), che carica lo script solo dopo copia di staging in `BASH4LLM_TMPDIR` e verifica obbligatoria Ed25519 + SHA-256.
  * **Caratteristiche:** Autocompletamento contestuale nativo per Bash 4.0+ per le 71 opzioni/alias CLI in `opts=()` del Core (inclusi `--auth` e `--authentication`, escluso `--` e le forme `=`), modelli locali per provider attivo e codici di errore diagnostici *(previo aggiornamento di `bash4llm-completion.sh`)*.
* **Guide e Manuali:**
  * `help.txt` (`./bash4llm -h` / `--help`)
  * `manual-en.txt` (`./bash4llm --man`) e `manual-it.txt` (`./bash4llm --man-it`) — verificati via Ed25519 + SHA-256 su staging copy prima della paginazione (`less` con `LESSSECURE=1` in `_run_clean_env` su TTY, fallback a `cat`; `rc=15` se file assente, nessun fallback tra lingue)
  * `core-notes.sh` (consultato in sola lettura tramite AWK Zero-Eval da `--check-config` ed `--explain-error`)

### 7. Hub e Backend di Autenticazione Opzionali (`extras/auth/`)
* **Invocazione Core:** `./bash4llm --auth` (alias `--authentication`), con `0` argomenti apre il selettore interattivo su TTY.
* **File:** `auth-cli.sh` (hub Bash `chmod 600`, caricato in subshell isolata dal Core) e `oauth_sts.py` (`chmod 600`, Python >= 3.10 solo *stdlib*, zero pacchetti `pip`; invocabile anche standalone con `python3 -I -B`). Entrambi verificati su copia di staging tramite Ed25519 + SHA-256 ad ogni chiamata via `--auth`.
* **Caratteristiche:** Meccanismo aggiuntivo e non sostitutivo di API Key e `B4LV2` (che restano il default prioritario del Core). Supporta `status`, `list-backends`, `wizard`, `defaults {show,clear}` (file `config/auth-defaults.json` `0600` per soli metadati pubblici: `client_id`, `scope`, `redirect_uri`), `--out-auto` (`b4l-cred-*.tmp` in `BASH4LLM_TMPDIR`, persistente dopo l'uscita del Core finché non viene rimosso), `--tmpdir`/`--bash4llm-dir`, `openrouter-pkce` (`static_api_key`), `huggingface-pkce`/`huggingface-device` (BYO `client_id`, `ephemeral-only`), `openrouter-wif`/`huggingface-tp` (`RFC 8693`), profili generici separati `generic-rfc8693`/`generic-rfc7523` (`--allow-custom-endpoint` obbligatorio) e revoca `RFC 7009`. Nessun pinning della chiave pubblica nel Core: verificare `official-ed25519.pub` *out-of-band* (vedi `SECURITY.md` § 4).

---

## Gestione dell'Integrità Crittografica del Manifest

Nel Core `v2.9.0.0`, l'integrità di `extras/` richiede obbligatoriamente **entrambi** i controlli: il manifest `manifest.sha256` (*closed allowlist*) e la firma Ed25519 valida (`manifest.sha256.sig` verificata con `official-ed25519.pub`). L'assenza della firma causa rifiuto *fail-closed* (`rc=17`) sia con `--install-extras` sia a runtime.

```bash
# 1. Generazione di una nuova coppia di chiavi Ed25519 e firma completa (chiave privata fuori dal repository)
./tools/generate-manifest.sh --generate-key --key /percorso/fuori-dal-repo/extras-private-key.pem

# 2. Firma con chiave privata Ed25519 esistente
./tools/generate-manifest.sh --key /percorso/fuori-dal-repo/extras-private-key.pem

# 3. Solo rigenerazione locale dei checksum (NON installabile né caricabile dal Core senza successiva firma .sig)
./tools/generate-manifest.sh --no-sign-if-missing-key
```

> **Avvertenza:** Per aggiungere provider personalizzati non firmati senza rigenerare e rifirmare il manifest ufficiale, collocarli in `bash4llm.d/local-extras/providers/<nome>.sh` e invocarli con `--provider local:<nome>`.

---

# Ecosystem and Extended Modules (Extras) — Bash4LLM⁺

<a id="english-section"></a>
### 🇬🇧 English Section

The `extras/` directory hosts the modular, optional extension ecosystem for **Bash4LLM⁺** (`v2.9.0.0`, `vendor` trust domain). The architecture follows a strict segregation model: the Core `./bash4llm` executable relies strictly on standard system tools (Bash 4.2+, `printf`, `stat`/`gnustat`/`gstat`, and 31 POSIX/core utilities including `jq`, `curl`, `awk`, `sed`, `env`), while the *extras* introduce targeted, opt-in enhancements (*soft dependencies* such as OpenSSL >= 1.1.1/3+ with `-rawin`/PBKDF2 or Python >= 3.10). User-managed unsigned modules belong in the separate `bash4llm.d/local-extras/` domain (`--provider local:<name>`).

All components residing in `extras/` strictly adhere to four primary architectural invariants:
1. **Zero-Eval**: Zero usage of dynamic `eval` commands on inputs, payload construction, or generated outputs.
2. **Isolated Workspace**: Absolute avoidance of the shared system `/tmp` directory. All temporary files reside under `BASH4LLM_TMPDIR` / `RUN_TMPDIR` with restrictive `0700` permissions (`umask 077`).
3. **Principle of Least Privilege**: Upon `--install-extras`, directories are strictly set to `0700` and regular files to `0600`. Executable bits (`0700`) are strictly restricted to the authorized runtime entrypoints (`chat/tui-repl.sh`, `gui-py/gui-py.sh`, `security/output-sanitizer.sh`).
4. **Manifest-Authorized Security Model (Ed25519 + SHA-256)**: No `vendor` module is implicitly executed from disk; every resource must pass `validate_path_security` (`nlink == 1`, no symlinks, UID ownership, non-group/world-writable), be listed in `extras/manifest.sha256` (enforced as a closed allowlist by `--install-extras`), and pass mandatory **Ed25519** signature verification (`manifest.sha256.sig` + `official-ed25519.pub`) via isolated staging copy. Any missing/invalid signature, hash mismatch, or path violation triggers a fail-closed exit with code `17` (`BASH4LLM_ERR_SEC`).

---

## Architectural Map

```text
extras/
├── auth/          # Optional multi-provider OAuth/STS helper (Python >= 3.10 stdlib only)
├── chat/          # Full-screen REPL interface (Native Bash TUI)
├── docs/          # Shell completion and core architectural documentation
├── gui-py/        # Local WebApp GUI powered by FastAPI / Python 3.10+
├── hooks/         # Semantic safety gates and post-execution hooks (SML Gate)
├── providers/     # Modular drivers for OpenAI-compatible LLM providers
├── security/      # Encrypted OpenSSL Key Vault and ANSI sanitizer
└── session/       # Advanced Session Engine (Segmented NDJSON, rotation, caching)
```

---

## Component Reference

### 1. User Interfaces (`chat/` & `gui-py/`)
* **Interactive TUI REPL (`extras/chat/tui-repl.sh`)**
  * **Core Invocation:** `bash4llm --chat` or `bash4llm --tui`
  * **Features:** Full-screen interactive Terminal User Interface written natively in Bash 4.0+ (zero additional dependencies beyond the Core requirements). Features multilingual support via `.properties` files (`en`, `it`, `es`, `fr`, `de`), multi-line input handling, slash commands (`/`), and dynamic provider/model/temperature switching.
* **WebApp GUI Bridge (`extras/gui-py/`)**
  * **Core Invocation:** `bash4llm --gui` or `bash4llm --webapp`
  * **Requirements:** Python >= 3.10 with `fastapi`, `uvicorn`, `pydantic`, and `python-multipart` installed manually by the user (**Zero-Automatisms** policy: no automatic `pip` installation; use an isolated virtualenv such as `~/.venv` on Termux and PEP 668 distributions).
  * **Features:** Asynchronous local server (FastAPI + Uvicorn) delivering a responsive zero-framework HTML5/CSS/JS SPA (zero `innerHTML` in `app.js`). Features SSE streaming, strict CSP (`default-src 'none'`), `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store`, Host/Origin/`Sec-Fetch-Site`/CSRF validation, single-instance lock, `/api/vault/unlock` rate limiting, confined uploads in `gui_uploads/` (`10 MiB` cap, UTF-8/C0/C1/Bidi validation, `O_EXCL|O_NOFOLLOW`), CLI option-injection blocking, `B4LV2` IPC via the Ed25519-verified Core (NUL-delimited `stdin` secrets), and automatic idle shutdown after **30 minutes (1800 s)**.

### 2. Extended Providers (`extras/providers/`)
* **Core Invocation:** `bash4llm --provider [vendor:|local:]<name>` (e.g., `--provider gemini` or `--provider vendor:openrouter`; `--provider=` is not supported).
* **Supported Modules:** `gemini.sh` (Google Gemini), `huggingface.sh` (Hugging Face Inference Endpoints), `mistral.sh` (Mistral AI), `openrouter.sh` (OpenRouter).
* **Provider Contract:** Each module implements isolated `buildpayload_<provider>` and `call_api_<provider>` primitives (API contract v1, `BASH4LLM_SUPPORTED_PROVIDER_API=1`) and may leverage the 11 shared `P-NEUTRAL` Core helpers (`_b4l_provider_*`) and per-provider URL config (`config/provider-url.<prov>`). Modules load via staging copy in `BASH4LLM_TMPDIR`, `verify_module_integrity` (Ed25519 + SHA-256 for `vendor`, `validate_path_security` for `local`), clean subshell import with `_strip_secret_vars`, environment snapshot/restore guards, and `comm`-based function whitelist filtering.

### 3. Security, Encryption & Sanitization (`extras/security/`)
* **OpenSSL Key Vault Helper (`openssl-helper.sh`)**
  * **Core Invocation:** `bash4llm --vault`
  * **Features:** Local cryptographic API key vault using **`B4LV2` Encrypt-then-MAC**: master and recovery key wrapping in `keys.enc` / `keys.rec` (`pbkdf2-sha512`, `220000` iterations) and encrypted payload storage in `keys.dat` with separate encryption/MAC key derivation (RFC 2104 HMAC-SHA256) and constant-time MAC verification prior to decryption (`enc -d`). Passes secrets via `-pass fd:3` (zero `env:` or `argv` exposure), fails closed (`rc=17`) if PBKDF2 is unavailable, and uses zero weak PRNG fallbacks.
* **Output Sanitizer Engine (`output-sanitizer.sh`)**
  * **Core Invocation vs Opt-In:** Core `bash4llm --sanitize` runs the Core's built-in stateful `_sanitize_ecma48_utf8` filter (ECMA-48, C0/C1, Bidi, RFC 3629 UTF-8) in both streaming and sync modes (`--strict-output` is not supported by Core). `extras/security/output-sanitizer.sh` (`chmod 700`) remains available separately as an opt-in Zero-Eval post-filter built on `awk`/`tr`.

### 4. Advanced Session Engine (`extras/session/`)
* **Activation:** Loaded automatically when `BASH4LLM_SESSION_ENGINE=on` (default).
* **Features:** Engineered to eliminate latency and memory degradation across long-running conversational contexts:
  * **Segmentation & Rotation:** Rotates NDJSON log files into indexed segments (`<sid>.NNN.ndjson`) when exceeding the byte threshold (default 1MB, `BASH4LLM_SESSION_SEGMENT_MAX_BYTES`), with optional `.gz` compression.
  * **Message Deduplication:** Prevents duplicate consecutive messages from polluting the context window.
  * **Dynamic Context Window:** Deterministic payload construction using explicit message count ($N$) or byte-budget limits (`target_bytes`).
  * **In-Memory Caching:** Associative in-process context cache with configurable TTL (default 30s), invalidated on every atomic append.

### 5. Semantic Safety Hooks (`extras/hooks/`)
* **SML Safety Gate (`sml-gate.sh`)**
  * **Core Invocation:** `BASH4LLM_HOOK_MODULE=sml-gate bash4llm --template sml.txt "<prompt>"` *(explicit opt-in hook activation; for Core's built-in SML v2.0 syntax check without external hooks, use `--validate-sml`; `-t` is not a valid Core flag)*
  * **Features:** Isolated post-execution hook verified via Ed25519 + SHA-256 (`verify_module_integrity`) and invoked through `execute_isolated_hook` in a subshell with `_strip_secret_vars` and a Zero-Eval whitelist parser. Formally validates LLM output against the *Structured Metadata Layout* (SML v2.0) standard, stripping outer Markdown fences via AWK and verifying the mandatory headers (`SML_VERSION: 2.0`, `LISTEN_SUMMARY:`, `CONVERSATION_OUTCOME:`, `PROPOSED_TRANSITION:`, `EVIDENCE_TYPE:`) and epistemic category values; on success it emits RFC 4648 Base64 `TRANSFORMED_PAYLOAD`, while schema or syntax errors block execution fail-closed (exit code `13` / `SYNTAX_VAL`).

### 6. Autocompletion & Documentation (`extras/docs/`)
* **Native Shell Completion (`bash4llm-completion.sh`)**
  * **Activation:** Direct source (`source extras/docs/bash4llm-completion.sh`) or core sourcing (`. ./bash4llm`), which stages the script into `BASH4LLM_TMPDIR` and verifies its Ed25519 signature and SHA-256 digest before sourcing.
  * **Features:** Contextual autocompletion for Bash 4.0+ covering the 71 Core CLI options/aliases in `opts=()` (including `--auth` and `--authentication`, excluding `--` and `=` forms), cached local provider models, and diagnostic error codes *(after updating `bash4llm-completion.sh`)*.
* **Technical Manuals:**
  * `help.txt` (`./bash4llm -h` / `--help`)
  * `manual-en.txt` (`./bash4llm --man`) and `manual-it.txt` (`./bash4llm --man-it`) — verified via Ed25519 + SHA-256 on a staging copy before display (`less` with `LESSSECURE=1` inside `_run_clean_env` on TTY, fallback to `cat`; explicit `rc=15` if missing, no cross-language fallback)
  * `core-notes.sh` (parsed read-only via Zero-Eval AWK by `--check-config` and `--explain-error`)

### 7. Optional Authentication Hub & Backend (`extras/auth/`)
* **Core Invocation:** `./bash4llm --auth` (alias `--authentication`); with zero arguments opens an interactive selector on a TTY.
* **Files:** `auth-cli.sh` (Bash hub, `chmod 600`, sourced in Core's isolated subshell) and `oauth_sts.py` (`chmod 600`, Python >= 3.10 stdlib only, zero `pip` packages; also runnable standalone via `python3 -I -B`). Both are staged and verified via Ed25519 + SHA-256 on every `--auth` invocation.
* **Features:** Additive, non-replacement complement to API keys and `B4LV2` (which remain the Core default and take priority). Provides `status`, `list-backends`, `wizard`, `defaults {show,clear}` (`config/auth-defaults.json`, mode `0600`, public metadata only: `client_id`, `scope`, `redirect_uri`), `--out-auto` (`b4l-cred-*.tmp` inside `BASH4LLM_TMPDIR`, preserved after Core exit until removed), `--tmpdir`/`--bash4llm-dir`, `openrouter-pkce` (`static_api_key`), `huggingface-pkce`/`huggingface-device` (BYO `client_id`, ephemeral-only), `openrouter-wif`/`huggingface-tp` (`RFC 8693`), separated `generic-rfc8693`/`generic-rfc7523` profiles (`--allow-custom-endpoint` required), and `RFC 7009` revocation. No public key pinning in Core: verify `official-ed25519.pub` out-of-band (see `SECURITY.md` § 4).

---

## Supply Chain Security & Manifest Integrity

In Core `v2.9.0.0`, `extras/` integrity enforces **both** `manifest.sha256` (closed allowlist) and a valid Ed25519 signature (`manifest.sha256.sig` verified against `official-ed25519.pub`). Missing or invalid signatures fail closed (`rc=17`) both during `--install-extras` and at runtime.

```bash
# 1. Generate a new Ed25519 key pair and sign the manifest (keep private key outside repository)
./tools/generate-manifest.sh --generate-key --key /path/outside/repo/extras-private-key.pem

# 2. Sign manifest with an existing Ed25519 private key
./tools/generate-manifest.sh --key /path/outside/repo/extras-private-key.pem

# 3. Regenerate checksums locally without signing (NOT installable or loadable by Core until signed)
./tools/generate-manifest.sh --no-sign-if-missing-key
```

> **Note:** Unsigned user-created providers do not belong in signed `extras/`; place them in `bash4llm.d/local-extras/providers/<name>.sh` and invoke them with `--provider local:<name>`.
