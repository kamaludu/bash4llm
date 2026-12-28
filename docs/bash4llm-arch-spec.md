[![Logo 320](img/bash4llm320.png "Logo bash4llm")](../README.md)

[![License: GPLv3](https://img.shields.io/badge/License-GPLv3-green.svg)](LICENSE) [![Latest Release](https://img.shields.io/github/v/release/kamaludu/bash4llm?sort=semver&style=flat&color=4EAA25&label=version&labelColor=2B2B2B&logo=gnu-bash&logoColor=white)](https://github.com/kamaludu/bash4llm/releases)

## Bash4LLM⁺ (Core) — Specifica Tecnica e Architetturale (`v2.9.0.0`)

- **Componente:** Core `bash4llm` (`SCRIPT_NAME="bash4llm"`, `SCRIPT_VERSION="2.9.0.0"`, `SCRIPT_DATE="2026-12-20"`, `BASH4LLM_SUPPORTED_PROVIDER_API=1`)
- **Licenza:** `GPL-3.0-or-later` — Copyright (C) 2026 Cristian Evangelisti
- **Aggiornamento documento:** `2026-12-27`
- **Lingue:** 🇮🇹 Italiano · [🇬🇧 English](bash4llm-arch-spec-en.md)
- **Riferimento compatibilità OS / pacchetti / verifica multipiattaforma:** [COMPATIBILITY.md](../COMPATIBILITY.md) *(non duplicato in questo documento)*
- **Perimetro:** questa specifica descrive esclusivamente l'architettura del **Core `bash4llm`** nello stato effettivo del codice `v2.9.0.0` e i suoi **contratti d'interfaccia** verso i moduli opzionali in `extras/` e `local-extras/`. Gli interni di `openssl-helper.sh`, `session-engine.sh`, `tui-repl.sh`, `gui-py/*`, `sml-gate.sh`, `output-sanitizer.sh` e dei provider esterni sono fuori perimetro.

### Legenda qualificazione tecnica ed epistemica

- **`[FACT]`** — Comportamento effettivamente implementato e letto direttamente nel sorgente `bash4llm` `v2.9.0.0`.
- **`[VERIFIED]`** — Comportamento esercitato dal vivo su Termux (`aarch64`, `2026-12-27`): solo boot, verifica firma Ed25519/SHA-256 *fail-closed*, `--dry-run` `--version`/`--diagnostics`/`--check-config`. Dettagli per OS in `COMPATIBILITY.md`.
- **`[CONDITIONAL]`** — Percorso attivo solo al verificarsi di specifiche flag, variabili d'ambiente, piattaforma o presenza fisica di moduli opzionali.
- **`[UNKNOWN]`** — Comportamento runtime non rieseguito/non verificato in esecuzione completa (es. API live, streaming, batch, thread, `flock`, altri OS).
- **`[NOT_VERIFIABLE]`** — Codice o artefatto esterno non ispezionato in questo contesto (es. interni di `session-engine.sh`, `gui-py/*`, `sml-gate.sh`, provider vendor, `Test Suite v2`).

---

### 1. Invarianti architetturali del Core

Questa sezione separa le **proprietà architetturali vincolanti** del Core dai dettagli implementativi (trattati nelle sezioni 3–6).

| ID | Invariante | Cosa garantisce | Stato |
| :--- | :--- | :--- | :--- |
| **IA-1** | **Autonomia del Core (Zero Extras obbligatori)** | Il Core funziona con il provider builtin `groq` senza installare `extras/`. Nessun modulo opzionale è dipendenza obbligatoria: se assente o disabilitato (`BASH4LLM_VAULT_ENABLED=0`, `BASH4LLM_SESSION_ENGINE=off`, assenza di `BASH4LLM_HOOK_MODULE`, assenza di `docs/*`/`chat/*`/`gui-py/*`/`test/*`), le funzionalità native restano operative (vedi eccezione condizionata § 9.1 quando `openssl-helper.sh` è presente ma non allineato al manifest). | `[FACT]` |
| **IA-2** | **Segregazione dei domini di fiducia** | Tre domini distinti e non mescolabili: **`builtin`** (`groq` embedded nel Core), **`vendor`** (`BASH4LLM_EXTRAS_DIR`, verifica obbligatoria Ed25519 + SHA-256 + `validate_path_security`) e **`local`** (`BASH4LLM_LOCAL_EXTRAS_DIR`, sola `validate_path_security`, senza firma). | `[FACT]` |
| **IA-3** | **Fail-closed sulla sicurezza (`rc=17`)** | Ogni violazione di symlink, tipo file non regolare, `nlink != 1`, ownership/permessi, firma Ed25519 mancante/invalida, mismatch SHA-256, URL vietato, mount WSL 2 Tier-2/unknown, percorso UNC Cygwin o controllo non verificabile arresta l'operazione con `BASH4LLM_ERR_SEC=17`. | `[FACT]` |
| **IA-4** | **Zero segreti in `argv` e isolamento dei sottoprocessi** | Le chiamate HTTP non mettono API key/token in `argv`; le chiamate esterne eseguite via `_run_clean_env()` passano da allowlist d'ambiente, chiusura FD `3`/`8` e rimozione funzioni esportate. Le chiavi API non sono esportate globalmente nell'ambiente shell. | `[FACT]` |
| **IA-5** | **Zero-Eval sul percorso Core** | Nessun uso di `eval` nel Core, compreso il ripristino delle trap (`_restore_trap_no_eval()`). Gli output di hook e i file di note vengono analizzati con parser testuali whitelist senza esecuzione dinamica. | `[FACT]` |
| **IA-6** | **Isolamento del workspace e atomicità sullo stesso filesystem** | Nessun uso di `/tmp` o directory condivise vietate; i file temporanei di runtime vivono in `RUN_TMPDIR` sotto `BASH4LLM_TMPDIR` (contenuto in `BASH4LLM_DIR`). Le scritture atomiche creano il file temporaneo `0600` nella stessa directory della destinazione e applicano `chmod 600` prima di `mv -f`. | `[FACT]` |
| **IA-7** | **Immutabilità runtime delle guardie (esecuzione diretta)** | Quando eseguito direttamente (`${BASH_SOURCE[0]} = $0`), il Core blocca come `readonly -f` le funzioni critiche di sicurezza, mediazione, filesystem, `stat` e provider-neutral, più le 3 variabili di probe (`BASH4LLM_STAT_BIN`, `BASH4LLM_STAT_DIALECT`, `BASH4LLM_HEAD_C_BIN`). | `[FACT]` |
| **IA-8** | **Idempotenza e assenza di inquinamento in `source`** | Quando caricato con `source`, il Core non applica `set -euo pipefail`, `IFS`, `umask 077` né sovrascrive `TMPDIR`; rimuove le proprie funzioni interne tramite `_cleanup_sourced_env()` (salvo `BASH4LLM_SOURCE_ONLY=1` o `BOOTSTRAP_ONLY=1`). | `[FACT]` |

---

### 2. Vista d'insieme, flussi di esecuzione e mappa del sorgente

#### 2.1 Macro-sezioni e struttura del file

Lo script `bash4llm` è organizzato in **5 Macro-Sezioni** contenenti **23 sotto-sezioni numerate** (di cui `PRECORE_RUN_MANIFEST` è uno stub vuoto) più **1 blocco `PROVIDER` non numerato** (**24 blocchi totali**) `[FACT]`:

```text
[PRECORE_BOOT] ──> [PRECORE_RUN] ──> [PROVIDER] ──> [CORE_SETUP] ──> [CORE_PROVIDER]
  (7 sezioni)        (5 sezioni,      (1 blocco:     (7 sezioni)       (4 sezioni)
                     1 stub vuoto)    11 P-NEUTRAL
                                      + groq)
```

#### 2.2 Flusso Boot → Dispatch e ramificazioni di uscita `[FACT]`

```text
Avvio script (bash4llm)
 │
 ├─ Gate POSIX-safe: BASH_VERSION present & BASH_VERSINFO[0] >= 4 (else rc=15)
 ├─ Se $0: set +x +v; set -euo pipefail; IFS=$' \t\n'
 ├─ Sanificazione env (unset variabili rischiose), ulimit -c 0, detect OS, codici rc
 ├─ Probe obbligatorie: printf, 30 binari, jq --rawfile, sed -E, fold -w 64, mktemp -d, stat (nlink)
 ├─ Probe opzionale non fatale: head/ghead -c (BASH4LLM_HEAD_C_BIN)
 ├─ Validazione BASH4LLM_DIR / BASH4LLM_TMPDIR (+ WSL 2 Tier-1) e creazione dir (salvo source/DRY_RUN)
 ├─ [CONDITIONAL] Se BASH4LLM_VAULT_ENABLED=1 e !--install-extras e openssl-helper.sh esiste:
 │      validate_path_security -> staging -> verify_module_integrity -> bash -n -> source (else rc=17)
 ├─ ensure_config_dir (solo $0; skip DRY_RUN), setup TMPDIR=$BASH4LLM_TMPDIR (solo $0)
 ├─ [CONDITIONAL] Uscite anticipate (PRECORE_BOOT_CLI_HELPERS, solo $0):
 │      --check-config | --explain-error | --print-config-dir | --print-provider-file | --print-model-file[=*]
 ├─ PRECORE_RUN: definizioni history/thread/rate-limit + ensure_run_tmpdir (solo $0 e !SOURCE_ONLY)
 ├─ PROVIDER: definisce 11 helper _b4l_provider_* + wrapper builtin groq
 ├─ CORE_SETUP_DISPATCH_HELPERS: _lock_security_guards() (solo $0 -> 54 func + 3 var readonly)
 ├─ [CONDITIONAL] Se sourced (BASH_SOURCE[0] != $0):
 │      SOURCE_ONLY/BOOTSTRAP_ONLY -> return 0 | else: unlock Vault (TTY) + completion -> _cleanup_sourced_env -> return 0
 ├─ CORE_SETUP_CLI_PARSE:
 │      Uscite immediate -> --test (exec) | --gui/--webapp (exec) | --version | -h/--help | --man | --man-it
 │      Validazioni runtime + anti-conflitti (D2, B-07, ADV-3.1, D5, head -c per Mode B)
 │      [CONDITIONAL] --vault -> vault_console -> exit
 │      Anonimizzazione THREAD_ID/DELETE/RENAME -> load_provider_module -> persist config/provider
 ├─ [CONDITIONAL] CORE_SETUP_SESSION_ENGINE: carica session-engine.sh (se presente e != off)
 ├─ CORE_SETUP_NORM_FLAGS: scansione provider (builtin + vendor + local), --list-*-raw
 ├─ CORE_SETUP_ACTIONS: --delete-thread | --rename-thread | --list-providers | --list-models
 │                      --set-default | --install-extras[=*] | --init-thread
 └─ CORE_PROVIDER:
        --provider (interattivo) -> write provider-url.groq -> validate_provider_interface
        --show-config | --diagnostics | --refresh-models | auto-refresh -> --bootstrap-only
        resolve_provider_url -> resolve_model -> stdin/JSON_INPUT -> assemble_content
        Smistamento finale -> Batch | Chat (exec tui-repl.sh) | Stream (Mode A/B) | Sync
```

#### 2.3 Mappa completa dei marker di sezione nel sorgente `[FACT]`

Tutti i marker sono stati verificati verbatim in `bash4llm`:

| Macro-sezione | Marker esatto nel codice | Scopo sintetico |
| :--- | :--- | :--- |
| **`PRECORE_BOOT`** | `#--1<---[ SECTION: PRECORE_BOOT_SETUP_SHELL ]--->1--` | Gate Bash `>= 4.0`, `set -euo pipefail` solo `$0`, unset variabili, `ulimit -c 0`, detect OS, `BASH4LLM_ERR_*`, colori ANSI. |
| | `#--2<---[ SECTION: PRECORE_BOOT_SETUP_ENV_CMDS ]--->2--` | Probe `printf`, 30 binari, `jq --rawfile`, `head`/`ghead -c`, `sed -E`, `fold -w 64`, `mktemp -d`, sottosistema `stat`. |
| | `#--3<---[ SECTION: PRECORE_BOOT_EARLY_UTILITIES ]--->3--` | Path canonici, `safe_mkdir`, cache modelli, `is_truthy`, `_extract_notes_section`, logging/JSON diagnostics, pre-parser CLI e tema colori. |
| | `#--4<---[ SECTION: PRECORE_BOOT_SECURITY ]--->4--` | `_restore_trap_no_eval`, `read_secure_input`, `validate_file_input`, lstat helpers, `_verify_path_no_symlinks`, `validate_path_security`, `_safe_copy_regular_file`, `_run_clean_env`, `_resolve_openssl_bin`, `verify_module_integrity`, `_verify_manifest_signature`, `ensure_api_key_for_provider`, `enforce_network_policy`. |
| | `#--5<---[ SECTION: PRECORE_BOOT_DIR_PATH ]--->5--` | Root vietate, `_get_mount_info`, policy WSL 2/Cygwin, validazione e creazione directory gestite, caricamento condizionato `openssl-helper.sh`, validazione/risoluzione URL provider. |
| | `#--6<---[ SECTION: PRECORE_BOOT_STORAGE_LOCKS ]--->6--` | Base64 portabile, `file_size`, `stage_b64`, `lock_exec` + stale recovery `lockdir`, `atomic_write`, `extract_text_from_resp`, `ensure_run_tmpdir`, cleanup `EXIT`/`INT`/`TERM`, `ui_state_write`, `--check-config`, `--explain-error`. |
| | `#--7<---[ SECTION: PRECORE_BOOT_CLI_HELPERS ]--->7--` | Uscite precoci `--check-config`/`--explain-error`/`--print-*`, costanti lock, `_resolve_provider_module_path`, `load_provider_module`, `_detect_base64_opts`, `_file_mtime`. |
| **`PRECORE_RUN`** | `#--1<---[ SECTION: PRECORE_RUN_HISTORY ]--->1--` | `save_to_history()` e `rotate_history()` (`O(N)` per giorni, byte e numero file). |
| | `#--2<---[ SECTION: PRECORE_RUN_MANIFEST ]--->2--` | **Stub vuoto** (commento che registra la rimozione di `manifest_create`/`add_part`/`read`). |
| | `#--3<---[ SECTION: PRECORE_RUN_UTIL_HELPERS ]--->3--` | `anonymize_thread_id`, `_is_valid_b64_rfc4648`, `execute_isolated_hook`, `_get_file_signature*`, `check_local_rate_limit`, `_tmpf`. |
| | `#--4<---[ SECTION: PRECORE_RUN_THREAD_ENGINE ]--->4--` | Validazione ID, sanitizzazione comando, CRUD thread NDJSON, metadati/indice `ui_state`, lock concorrenza thread, cache con TTL. |
| | `#--5<---[ SECTION: PRECORE_RUN_RUNTIME_GLOBALS ]--->5--` | Default globali, `CURL_BASE_OPTS`, `ensure_run_tmpdir` (`$0`), `_normalize_bool_env`, `_validate_runtime_params`, `_exec_curl_secure`. |
| **`PROVIDER`** | `## SECTION: PROVIDER - BEGIN` ... `END` *(senza sotto-marker)* | 11 helper condivisi `P-NEUTRAL` (`_b4l_provider_*`) + provider builtin `groq`. |
| **`CORE_SETUP`** | `#--1<---[ SECTION: CORE_SETUP_DISPATCH_HELPERS ]--->1--` | Validazione interfaccia e dispatch provider, `_with_scoped_provider_key_export`, `_lock_security_guards()`. |
| | `#--2<---[ SECTION: CORE_SETUP_API_CALL ]--->2--` | `resolve_model`, sandbox `dry-run` (`build_payload_from_vars`), `call_api_once`, `call_api_streaming`, `_sanitize_ecma48_utf8`, `_validate_sml_file`, `finalize_and_output`, `perform_request_once`. |
| | `#--3<---[ SECTION: CORE_SETUP_INPUT_HELPERS ]--->3--` | Lettura file `-f`, filtro modelli, config/whitelist locale, anonymize env `THREAD_ID`, `_display_manual_cli`, guardia `source` + `_cleanup_sourced_env`. |
| | `#--4<---[ SECTION: CORE_SETUP_CLI_PARSE ]--->4--` | Loop opzioni CLI (incl. uscite `--test`, `--gui`, `--version`, `--help`, `--man*`), `_check_stream_output_conflict`, regole anti-conflitto, `--vault`, load/persist provider. |
| | `#--5<---[ SECTION: CORE_SETUP_SESSION_ENGINE ]--->5--` | Caricamento condizionato, verifica staging ed attivazione di `extras/session/session-engine.sh`. |
| | `#--6<---[ SECTION: CORE_SETUP_NORM_FLAGS ]--->6--` | `ALLOW_API_CALLS` gate, scansione `SUPPORTED_PROVIDERS`, `--list-providers-raw`, `--list-models-raw`. |
| | `#--7<---[ SECTION: CORE_SETUP_ACTIONS ]--->7--` | `--delete-thread`, `--rename-thread`, `--list-providers`, `--list-models`, `--set-default`, `--install-extras`, `--init-thread`. |
| **`CORE_PROVIDER`** | `#--1<---[ SECTION: CORE_PROVIDER_PRO_LOAD ]--->1--` | Selezione interattiva provider, creazione `config/provider-url.groq` se assente, verifica finale interfaccia provider. |
| | `#--2<---[ SECTION: CORE_PROVIDER_SHOW ]--->2--` | Ricarico config/whitelist, `--show-config`, `--diagnostics`. |
| | `#--3<---[ SECTION: CORE_PROVIDER_PROMPT_ASSEMBLY ]--->3--` | `--refresh-models`, auto-refresh, `--bootstrap-only`, risoluzione URL/modello, lettura `stdin`/`--json-input`, `assemble_content()`, controllo prompt vuoto (`rc=14`). |
| | `#--4<---[ SECTION: CORE_PROVIDER_PIPELINE_EXEC ]--->4--` | Helper batch (`_batch_exit_rank`, `_batch_update_max_rc`, `_batch_log_error`), `_save_thread_turn`, rami Batch / Chat / Stream / Sync. |

Vedi anche: [graph-DFD.md](graph-DFD.md) (Data Flow Diagram e Analisi dei Flussi)

---

### 3. Meccanismi di isolamento e barriere difensive

Questa sezione descrive *come* il Core realizza gli invarianti della Sezione 1, organizzando le difese per **barriera** `[FACT]`.

```text
  [Untrusted Env/CLI] ──> unset + _validate_runtime_params + anti-conflitti
  [External Modules]  ──> _verify_path_no_symlinks -> validate_path_security
                            -> _safe_copy_regular_file (staging)
                            -> .mf-snap (manifest + .sig + .pub) -> Ed25519 + SHA-256
                            -> bash -n -> subshell (_strip_secret_vars, FD 3/8 chiusi)
                            -> comm whitelist (provider) / parser chiave=valore (hook)
  [Outbound HTTP]     ──> _validate_provider_url -> hdr_file (0600, -H @file)
                            -> _run_clean_env (allowlist env, FD 3/8 chiusi) -> curl -q
  [LLM Output]        ──> _sanitize_ecma48_utf8 -> _validate_sml_file / grep -E -> stdout / atomic_write
```

#### 3.1 Isolamento di ambiente, file descriptor e segreti
- **Bonifica all'avvio:** rimuove `BASH_ENV`, `ENV`, `CDPATH`, `GLOBIGNORE`, `BASH4LLM_AUTH_TOKEN`, `PS4`, `BASH_XTRACEFD`, `BASH_LOADABLES_PATH` e azzera `ulimit -c 0`.
- **Nomi protetti (`_is_protected_env_name`):** impedisce che `PROVIDER_API_ENV_<prov>` o `_strip_secret_vars` puntino a variabili di sistema/runtime (`PATH`, `HOME`, `IFS`, `PWD`, `TMPDIR`, `BASH_*`, `LD_*`, `DYLD_*`, `BASH4LLM_DIR`/`TMPDIR`/`EXTRAS_DIR`/`API_KEY`/`API_URL`/`PROVIDER_URL`/`DECRYPTED_VAULT_JSON`/`VAULT_PASS`, `PROVIDER`, `MODEL`, ecc.). Nome non valido o protetto → `rc=17`.
- **Scrubbing segreti (`_strip_secret_vars`):** in subshell isolate (provider, hook, sandbox `dry-run`), azzera variabili con pattern sensibili (`*_KEY*`, `*_TOKEN*`, `*_SECRET*`, `*_PASS*`, `*_PWD*`, `*_CRED*`, `*_AUTH*`, `*_API_KEY*`, `*ACCESS_KEY*`, `GROQ_*`, `_B4L_RT_CTX`, `BASH4LLM_DECRYPTED_VAULT_JSON`) e la variabile referenziata da `PROVIDER_API_ENV_*`.
- **Esecuzione pulita (`_run_clean_env`):** elimina tutte le funzioni esportate (`declare -Fx`), filtra le variabili d'ambiente tramite allowlist chiusa (conserta `PATH`, `HOME`, `TMPDIR`, locale, proxy, `SSL_CERT_*`/`CURL_CA_BUNDLE`, `BASH4LLM_DIR`/`TMPDIR`/`RUN_TMPDIR`/`EXTRAS_DIR`/`CONFIG_DIR`/`MODELS_DIR`/`HISTORY_DIR`, `BASH4LLM_PLAT_*`, `DEBUG`/`QUIET`/`DRY_RUN`), chiude i descrittori `3` e `8` (`3>&- 3<&- 8>&-`), ripristina `IFS=$' \t\n'` e forza `TMPDIR="$BASH4LLM_TMPDIR"` (`rc=15` se `TMPDIR` è `readonly`).
- **Esposizione circoscritta delle chiavi (`_with_scoped_provider_key_export`):** esporta temporaneamente la variabile chiave del provider (e `GROQ_API_KEY` se `prov=groq`) solo attorno alla chiamata del driver provider, revocando subito l'export con `export -n`.
- **Redazione log (`_redact_payload_summary`):** in modalità `DEBUG=1`, riassume i payload JSON senza stampare `content` né valori `model` simili a prefissi segreti (`gsk_`, `sk-`, `hf_`, `AIza`, `Bearer`).

#### 3.2 Isolamento del trasporto HTTP e dell'input TTY
- **Validazione URL (`_validate_provider_url`):** rifiuta whitespace, caratteri di controllo, backslash, userinfo/`%` nell'authority e porte `> 65535`. Accetta `https://`; accetta `http://` **solo** verso loopback (`127.0.0.1`, `[::1]`, `localhost`) con `BASH4LLM_ALLOW_INSECURE_LOOPBACK` truthy.
- **Unico canale HTTP (`_exec_curl_secure`):**
  - rifiuta `api_key` con caratteri di controllo (`rc=17`);
  - scrive gli header in `curl_hdr.XXXXXX` (`0600`) in `RUN_TMPDIR`/`BASH4LLM_TMPDIR` e li passa via `-H @"$hdr_file"` (riconosce prefissi `authorization:`, `x-api-key:`, `api-key:`, `x-goog-api-key:`, altrimenti usa `Authorization: Bearer`);
  - forza `curl -q` come `argv[1]`, `--max-redirs 0 --proto "$proto_opt" --proto-redir '=https' -- "$url"` **dopo** eventuali opzioni extra del chiamante;
  - esegue tramite `_run_clean_env` con `< /dev/null` e rimuove immediatamente `hdr_file` (e in uscita via `cleanup_run_tmp_on_exit`).
- **Input segreto da TTY (`read_secure_input`):** disabilita l'eco su `/dev/tty` tramite `stty -echo` **prima** di stampare il prompt (`rc=15` se `stty` manca o fallisce); input sempre cieco (il 4° parametro `_allow_verify` è ignorato); ripristina `stty` e le trap originali `INT`/`TERM` via `_restore_trap_no_eval()`. Il 5° parametro `_preserve_ws` controlla il trimming degli spazi laterali (rifiuta sempre `\r` incorporato e stringhe vuote se `1`).

#### 3.3 Isolamento di filesystem, path e mount
- **Root temporanee vietate (`_is_forbidden_tmp_root`):** rifiuta `/`, `/tmp`, `/var/tmp`, `/dev/shm`, `/private/tmp`, `/private/var/tmp`, `/data/local/tmp`, `$PREFIX/tmp` (e sottodirectory) per `BASH4LLM_DIR`, `BASH4LLM_TMPDIR` e destinazione di `--install-extras`. `BASH4LLM_TMPDIR` deve essere strettamente contenuto in `BASH4LLM_DIR` (`rc=17`).
- **Validazione symlink segmento per segmento (`_verify_path_no_symlinks`):** automa a stati finiti basato su `lstat` (`BASH4LLM_STAT_BIN`), senza dereferenziare. Su Cygwin rifiuta percorsi UNC `^//[^/]` (`UNC_DISALLOWED`). Su macOS consente esclusivamente `/var` se supera tutte e 5 le condizioni di `_is_allowed_system_symlink()` (`readlink` esatto `private/var` o `/private/var`, link di proprietà UID `0`, target directory non-symlink di proprietà UID `0`). Restituisce `0` (OK), `2` (puro `ENOENT` se `allow_nonexistent=0`) oppure `1` (symlink valido/dangling, `EACCES`, `EIO`, `ENOTDIR`, `ELOOP`, `..` dopo componente mancante, `TOCTOU_STATE_CHANGE`, o errore non verificabile), con dettaglio in `_B4L_PATH_ERR_REASON`.
- **Policy POSIX su file e directory parent (`validate_path_security`):** impone owner numerico uguale a `id -u`, assenza di bit `00022` (anche se sulla directory parent è presente lo sticky bit `01000`), divieto di SUID/SGID su file, divieto di SUID e di SGID scrivibile da gruppo su directory parent, divieto di sticky bit su file regolari e **`nlink == 1` su file regolari**. **`BASH4LLM_IGNORE_SEC_CHECKS` è intenzionalmente ignorata.**
- **Scoping per-mount (`_get_mount_info`):** legge `/proc/mounts` con Longest Prefix Match e unescaping ottale deterministico (`\040`, `\011`, `\012`, `\134`), ricostruendo opzioni con spazi interni (es. `aname=drvfs;path=...` con `NF > 6`):
  - **WSL 2 (`_enforce_wsl_tier1_dir`):** ammette solo `ext4` e `tmpfs` (`tier1`) per tutte le directory gestite; blocca `drvfs`, `9p`, `virtiofs` (`tier2`) e `unknown` (`rc=17`). `_should_ignore_sec_for_path()` declassa a `WARN` solo percorsi su `tier2` privi di `metadata`.
  - **Cygwin:** `acl` impone controlli bloccanti; `noacl` e filesystem `fat`/`fat16`/`fat32`/`vfat`/`exfat`/`msdos` declassano owner/write-bit/nlink a `WARN`.

#### 3.4 Integrità crittografica, staging e installazione `extras/`
- **Copia sicura (`_safe_copy_regular_file`):** sostituisce `cp -f -P` (che su OpenBSD dereferenzia i symlink senza `-R`) verificando sorgente e destinazione via `_verify_path_no_symlinks`, copiando soli byte tramite `cat` in un file temporaneo `0600` sullo stesso filesystem, applicando `chmod 600` prima di `mv -f`.
- **Verifica moduli `vendor` (`verify_module_integrity`):**
  1. rifiuta symlink e verifica `validate_path_security` sul file;
  2. per dominio `local`, termina con `0`; per dominio `vendor`, valida `manifest.sha256`, `.sig` e `official-ed25519.pub` con `validate_path_security`;
  3. copia i 3 file di metadati in una directory snapshot `.mf-snap.XXXXXX` (`0700`) sotto `BASH4LLM_TMPDIR`;
  4. esegue `_verify_manifest_signature()` **obbligatoriamente** (`rc=17` se firma o chiave mancano/falliscono): priorità a OpenSSL con `pkeyutl -rawin` via `_resolve_openssl_bin "ed25519"`, fallback a `ssh-keygen -Y verify -I "bash4llm-manifest" -n "file"` **solo** se firma/chiave sono in formato `SSHSIG`;
  5. cerca una voce SHA-256 **unica** per il percorso relativo (rifiuta mancanti/duplicate/malformate) e confronta l'hash calcolato da `_core_sha256()`.
- **Installazione atomica (`--install-extras`):** impone destinazione strettamente dentro `BASH4LLM_DIR` (Policy 5A) senza collisioni con le directory gestite; copia in staging `.extras-stage.XXXXXX` nella stessa directory parent; rifiuta symlink/file speciali/control char/backslash; verifica firma Ed25519, sintassi manifest, SHA-256 e *closed allowlist* (nessun file extra non elencato); applica permessi `0700` dir, `0600` file, `0700` a `security/output-sanitizer.sh`, `chat/tui-repl.sh`, `gui-py/gui-py.sh` e `test/*.sh` se presenti; effettua swap atomico tramite backup `.extras-bak.XXXXXX` con rollback automatico su errore.

#### 3.5 Zero-Eval, isolamento provider/hook e sandbox `dry-run`
- **Ripristino trap (`_restore_trap_no_eval`):** parsa l'output di `trap -p` tramite parameter expansion pura, senza `eval`.
- **Caricamento isolato provider (`load_provider_module`):** `_provider_env_snapshot()` → validazione sorgente (`-L`, `-f`, `-r`, `validate_path_security`) → staging copy → `verify_module_integrity` → `bash -n` → subshell isolata (`exec 3>&- 3<&- 8>&-`, `_strip_secret_vars`, unset 8 funzioni, `. "$staged_file"`, diff con `comm -13`, verifica presenza `buildpayload_<p>` e `call_api_<p>`, controllo `BASH4LLM_PROVIDER_API_VERSION <= 1`, esportazione whitelist di max 8 funzioni via `declare -f`) → sourcing `$dump_file` (gestendo temporaneamente `set +u` se attivo) → scrittura `ui_state/provider_capabilities.json` → `_provider_env_restore()`.
- **Sandbox hook (`execute_isolated_hook`):** attivabile solo esplicitamente tramite `BASH4LLM_HOOK_MODULE`; verifica percorso e integrità su staging copy, esegue in subshell pulita e legge stdout tramite parser whitelist `KEY=VALUE` (solo `BASH4LLM_RATE_LIMIT`, `FALLBACK_PAYLOAD`, `TRANSFORMED_PAYLOAD`, con validazione stretta RFC 4648 Base64).
- **Sandbox `dry-run` (`build_payload_from_vars`):** quando `DRY_RUN=1`, crea una copia sandbox `dr_bp.XXXXXX` in `RUN_TMPDIR` (copiando `config/` senza file `*vault*`/`*.enc`/`*.dat`/`*.key`/`*.pem` e `models/` senza symlink), invoca `buildpayload_<p>` in subshell pulita con percorsi reindirizzati alla sandbox e valida `PAYLOAD` (contenimento path) e `MODEL` (regex whitelist) al rientro (`rc=15` se `TMPDIR` è `readonly`).

#### 3.6 Immutabilità runtime, atomicità e locking
- **Guardie `readonly` (`_lock_security_guards`):** eseguita solo in esecuzione diretta (`$0`), marca `readonly -f` **54 funzioni** (sicurezza, mediazione, filesystem, `stat`, `head -c`, mount, OpenSSL, Base64, copia sicura e tutti gli 11 helper `_b4l_provider_*`) e `readonly` le 3 variabili `BASH4LLM_STAT_BIN`, `BASH4LLM_STAT_DIALECT`, `BASH4LLM_HEAD_C_BIN`.
- **Scrittura atomica (`atomic_write`):** valida assenza di symlink, crea `.b4l-atomic.XXXXXX` nella directory di destinazione (o fallback `BASH4LLM_TMPDIR`), scrive, applica `chmod 600`, ricontrolla la destinazione e sposta con `mv -f` sotto `lock_exec`.
- **Locking duale (`lock_exec` e `acquire_thread_lock`):**
  - **Linux / WSL 2 / Cygwin (se `flock` è nel `PATH`):** `flock -x -w "$timeout"` su FD `200` (`lock_exec`) o `flock -x -n` su FD `8` (`acquire_thread_lock`).
  - **Termux/Android, macOS, BSD (o assenza di `flock`):** directory lock atomica `<lockfile>.lockdir` (`mkdir` con `umask 077`, `owner.ts`, `owner.pid`). `_lockdir_try_recover_stale()` recupera lock orfani (PID morto oppure timestamp oltre `15` s) usando firma `dev|ino` e verifica pre-/post-`mv` prima di eliminare.

#### 3.7 Validazione I/O deterministica e limiti dimensionali
- **Input testuale (`validate_file_input`):** verifica esistenza/leggibilità (`rc=2`), non vuoto (`rc=3`), e tramite `LC_ALL=C tr` + `LC_ALL=C awk` rifiuta (`rc=4`) byte nulli, caratteri di controllo non-testo (ammessi solo `\t`, `\r`, `\n`, `0x20–0x7E`), UTF-8 malformato/overlong/surrogati, controlli C1 e controlli Bidi (`U+061C`, `U+200E–200F`, `U+202A–202E`, `U+2066–2069`).
- **Sanitizzatore nativo (`_sanitize_ecma48_utf8`):** automa a stati in AWK che rimuove sequenze ECMA-48 (CSI/OSC/DCS/SOS/PM/APC/ESC), C1 e Bidi mantenendo solo tab, LF, CR, ASCII stampabile e UTF-8 valido; in modalità `--sse-b64lines` applica anche decodifica Base64 e validazione UTF-8 **strict**.
- **Validatore SML v2.0 nativo (`_validate_sml_file`):** verifica che la sanitizzazione non alteri il conteggio byte, rifiuta `\r` isolato finale o infra-riga (normalizza solo CRLF) ed esegue un automa AWK (`s = 0..9`) su **1 riga header `SML_VERSION: 2.0` + 4 sezioni delimitate obbligatorie non vuote** (`LISTEN_SUMMARY`, `CONVERSATION_OUTCOME`, `PROPOSED_TRANSITION`, `EVIDENCE_TYPE`).

---

### 4. Schede delle 5 macro-sezioni

#### 4.1 `PRECORE_BOOT` (7 sezioni)
- **Scopo:** stabilire un ambiente Bash sicuro, verificare le capacità minime del sistema, predisporre i primitivi di sicurezza/I/O/lock e gestire le uscite CLI di diagnostica precoce.
- **Stato chiave:** scrive `SCRIPT_*`, `BASH4LLM_SUPPORTED_PROVIDER_API`, `BASH4LLM_PLAT_*`, `BASH4LLM_ERR_*`, `BASH4LLM_STAT_BIN`/`DIALECT`, `BASH4LLM_HEAD_C_BIN`, `BASH4LLM_DIR`/`TMPDIR`/`CONFIG_DIR`/`MODELS_DIR`/`TEMPLATES_DIR`/`HISTORY_DIR`/`RUN_DIR`/`LOCKS_DIR`/`RATES_DIR`/`EXTRAS_DIR`/`LOCAL_EXTRAS_DIR`, `PROVIDERS_DIR`, `LOCAL_PROVIDERS_DIR`, `MODELS_FILE`, `PROVIDER_FILE`, `THREAD_DIR`, `B64_DECODE_OPT`, `BASH4LLM_OPENSSL_ACTIVE`.
- **Funzioni raggruppate per ruolo:**
  - *Bootstrap e probe:* `_b4l_boot_fatal`, `_b4l_validate_boot_probe_dir`, `_probe_mktemp_dir`, `_normalize_octal_mode`, `_probe_stat_candidate`, `_init_stat_subsystem`, `_probe_head_c_candidate`, `_init_head_subsystem`, `_has_head_c_bin`.
  - *Percorsi, config e logging:* `resolve_script_dir`, `safe_mkdir`, `canonical_*`, `sync_models_file_path`, `_normalize_model_name`, `_extract_notes_section`, `emit_json_diagnostics`, `_log_append`, `log_*`, `dbg`.
  - *Sicurezza e crittografia:* `_restore_trap_no_eval`, `read_secure_input`, `validate_file_input`, `_get_mode_octal`/`_perm_string`/`_owner_uid`/`_nlink`, `_is_allowed_system_symlink`, `_verify_path_no_symlinks`, `validate_path_security`, `_safe_copy_regular_file`, `_check_config_file_safe`, `_is_protected_env_name`, `_resolve_provider_api_env_var`, `_strip_secret_vars`, `_run_clean_env`, `_resolve_openssl_bin`, `_core_sha256`, `verify_module_integrity`, `_verify_manifest_signature`, `ensure_api_key_for_provider`, `enforce_network_policy`.
  - *Mount, directory e URL:* `_is_forbidden_tmp_root`, `_resolve_path_no_dotdot`, `_get_mount_info`, `_classify_wsl_fstype`, `_enforce_wsl_tier1_dir`, `_should_ignore_sec_for_path`, `ensure_config_dir`, `write_provider_url_if_missing`, `_validate_provider_url`, `resolve_provider_url`.
  - *Storage, lock e diagnostica precoce:* `b64encode`/`b64decode`, `file_size`/`_file_mtime`, `stage_b64`, `_lockdir_try_recover_stale`, `lock_exec`, `atomic_write`, `extract_text_from_resp`, `ensure_run_tmpdir`, `cleanup_run_tmp_on_exit`, `ui_state_write`, `run_static_config_check`, `explain_error_code`, `_resolve_provider_module_path`, `load_provider_module`.
- **Codici di uscita principali:** `0`, `1` (`--explain-error` senza doc), `2` (argomenti invalidi), `10` (chiave API assente), `15` (bootstrap/probe/tmp/`readonly TMPDIR`), `17` (sicurezza/integrità/WSL/UNC), `124` (`LOCKTIMEOUT`).

#### 4.2 `PRECORE_RUN` (5 sezioni, di cui 1 stub vuoto)
- **Scopo:** gestire persistenza storica, anonimizzazione thread, hook isolati, rate limiting, motore NDJSON/cache dei thread, validazione parametri runtime e trasporto HTTP unificato.
- **Stato chiave:** legge/aggiorna `SAFE_THREAD_ID`, `RUN_TMPDIR`/`PAYLOAD`/`RESP`/`ERRF`, `BASH4LLM_RATE_LIMIT`, `FALLBACK_PAYLOAD`, `TRANSFORMED_PAYLOAD`, `CURL_BASE_OPTS`, `THREAD_CACHE_DIR`, `BASH4LLM_ROTATE_HISTORY`.
- **Funzioni raggruppate per ruolo:**
  - *Storico:* `save_to_history()`, `rotate_history()` (esegue pulizia per giorni, byte e numero file sui soli `*-b4l-output-*.txt`).
  - *Anonimizzazione, firme e rate limit:* `anonymize_thread_id()` (solo SHA-256, fail-closed `rc=17`), `execute_isolated_hook()`, `_get_file_signature_tuple()`/`_get_file_signature()` (tupla `lstat` + SHA-256 se `BASH4LLM_SIG_HASH != 0`), `check_local_rate_limit()` (richiede `--thread`, finestra `30` s sotto `rate-<tid>.lock`), `_tmpf()` (confinamento stretto in `BASH4LLM_TMPDIR`/`BASH4LLM_DIR`).
  - *Motore thread e cache:* `thread_validate_id()`, `thread_sanitize_cmd()`, `_thread_state_write_unlocked()`, `_thread_meta_upsert_locked()`, `_thread_meta_and_index_locked()`, `_update_thread_index()`, `thread_delete_core()`, `thread_rename_core()`, `acquire_thread_lock()`/`release_thread_lock()`, `thread_read_window()` (lettura `tail -n` + `jq -s -R` resiliente), `thread_append()` (marker dedup `thread-msg-<id>.lockdir` + append idempotente), `_thread_hash()` (`sha256sum` → `openssl` → `shasum -a 256` → `base64 <= 112`), `thread_cache_get()`/`set()`/`invalidate()`.
  - *Runtime e rete:* `_normalize_bool_env()`, `_validate_runtime_params()`, `_exec_curl_secure()`.
- **Codici di uscita principali:** `12` (`CURL`), `13` (`PARSE`/`B64DECODE` hook), `15` (tmp/lock/rate-limit senza thread/parametri invalidi/`readonly TMPDIR`), `16` (`API`), `17` (sicurezza/rate-limit superato/SHA-256 assente).

#### 4.3 `PROVIDER` (1 blocco: `P-NEUTRAL` + builtin `groq`)
- **Scopo:** fornire una libreria condivisa riutilizzabile dai driver provider (API v1) e l'implementazione builtin `groq` come sottile adattatore.
- **Gli 11 helper condivisi `P-NEUTRAL` (`readonly -f`):**
  1. `_b4l_provider_resolve_key` — risolve chiave via `PROVIDER_API_ENV_<prov>` o `<PROV>_API_KEY` (mai `BASH4LLM_API_KEY`; `rc=10`/`17`).
  2. `_b4l_provider_collect_messages` — raccoglie/valida `messages` da `JSON_INPUT`, `MESSAGES_JSON`, `BUILD_MESSAGES_FILE`, `CONTENT`, `SYSTEM_PROMPT`; rifiuta campo top-level `api_key` (`rc=17`); usa `--rawfile` per stringhe grandi.
  3. `_b4l_provider_finalize_payload` — convalida JSON, esegue staging Base64 opzionale (`stage_b64`), esporta `PAYLOAD`.
  4. `_b4l_provider_build_payload_openai` — costruisce payload OpenAI-compatible `{model, stream, temperature, max_tokens, messages}`.
  5. `_b4l_provider_call_sync` — POST via `_exec_curl_secure`, decodifica `.b64`, applica filtro `jq` opzionale alla risposta HTTP `2xx`, scrive atomico in `RESP`.
  6. `_b4l_provider_call_streaming` — motore SSE duale **Mode A / Mode B** con 5 filtri `jq` parametrici (vedi § 5.2).
  7. `_b4l_provider_call_streaming_openai` — wrapper SSE OpenAI-compatible sopra `_b4l_provider_call_streaming`.
  8. `_b4l_provider_fetch_json` — GET autenticato HTTP `2xx` con validazione JSON.
  9. `_b4l_provider_save_models` — staging Base64 atomico + scrittura sotto `MODELS_LOCK`.
  10. `_b4l_provider_validate_key` — GET diagnostico (`--max-time 10`); `rc`: `0` (`HTTP 200`), `1` (altro HTTP/arg), `12` (rete bloccata), `17` (sicurezza), `28` (errore `curl`).
  11. `_b4l_provider_auto_select_model` — prima voce valida in `config/model.<prov>` o `MODELS_FILE`.
- **Provider builtin `groq`:** definisce `buildpayload_groq`, `call_api_groq`, `call_api_streaming_groq`, `refresh_models_groq` (via `/openai/v1/models?limit=$MAX_MODELS`), `validate_model_groq`, `validate_key_groq`, `auto_select_model_groq` (più `_locked_refresh_models_from_b64`). Nessun file esterno richiesto.

#### 4.4 `CORE_SETUP` (7 sezioni)
- **Scopo:** applicare il dispatch dei provider, congelare le guardie, gestire la richiesta HTTP/validazione/output, supportare `source`, parsare i 70 flag/alias CLI (+ 3 forme `=val`), caricare il Session Engine opzionale ed eseguire le azioni brevi / `--install-extras`.
- **Funzioni raggruppate per ruolo:**
  - *Dispatch e guardie:* `validate_provider_interface()`, `call_provider()`, `_with_scoped_provider_key_export()`, `validate_provider_key_dispatch()`, `refresh_models_dispatch()`, `validate_model_dispatch()`, `auto_select_model_dispatch()`, `_lock_security_guards()`.
  - *Esecuzione e validazione:* `resolve_model()`, `_copy_dir_no_symlinks_no_secrets()`, `build_payload_from_vars()`, `call_api_once()`, `call_api_streaming()`, `extract_api_error()`, `detect_empty_edge_case()`, `_sanitize_ecma48_utf8()`, `_validate_sml_file()`, `_b64lines_decode()`, `_validate_response_syntax_file()`, `finalize_and_output()`, `perform_request_once()`.
  - *Input, config e manuali:* `collect_input_from_files()`, `expand_args_to_content()`, `is_supported_model()`, `list_models_cli()`, `validate_model_core()`, `load_local_config()`, `load_whitelist()`, `_display_manual_cli()`, `_cleanup_sourced_env()`.
  - *Anti-conflitto CLI:* `_check_stream_output_conflict()` (ripetuta anche dopo `load_local_config()` in `CORE_PROVIDER`).
- **Codici di uscita principali:** `0`, `1` (`--vault` senza OpenSSL, `--list-providers-raw` vuoto), `2` (`--list-models-raw` assente), `11` (`BAD_MODEL`), `12` (`CURL`), `13` (`PARSE`/`SYNTAX_VAL`), `15` (conflitti CLI, file/tmp, Mode B senza `head -c`), `16` (`API`), `17` (integrità/sicurezza), `130` (`INT`).

#### 4.5 `CORE_PROVIDER` (4 sezioni)
- **Scopo:** completare la selezione provider/modello, servire `--show-config`/`--diagnostics`/`--refresh-models`, assemblare il prompt da tutte le sorgenti e smistare la pipeline finale.
- **Stato chiave:** `FINAL_MODEL`, `MODEL`, `PROVIDER_INTERACTIVE_SELECTED`, `STDIN_CONTENT`, `CONTENT`, `BUILD_MESSAGES_FILE`, `_B4L_LAST_HTTP_CODE`.
- **Funzioni:** `assemble_content()`, `_batch_exit_rank()`, `_batch_update_max_rc()`, `_batch_log_error()`, `_save_thread_turn()`.
- **Codici di uscita principali:** `0`, `10` (`NO_API_KEY`), `11` (`BAD_MODEL`), `12` (`CURL`), `13` (`PARSE`), `14` (`NO_PROMPT`), `15` (tmp/thread/batch), `16` (`API`), `17` (sicurezza), `130` (`INT`).

---

### 5. Pipeline dati, streaming, thread, batch e codici di uscita

#### 5.1 Precedenza e assemblaggio della richiesta `[FACT]`

- **Precedenza configurazione:** CLI (`*_CLI_SET=1`) > variabili d'ambiente > `config/config` > default del Core.
- **Precedenza URL provider (`resolve_provider_url`):** `BASH4LLM_API_URL` > `BASH4LLM_PROVIDER_URL` > `config/provider-url.<prov>` (1ª riga, `validate_path_security`) > default hardcoded `https://api.groq.com/openai/v1/chat/completions` (solo `groq`).
- **Precedenza modello (`resolve_model`):** `-m`/`--model` > `config/model.<prov>` > `auto_select_model_dispatch` > `MODELS_FILE` (fino a `MAX_MODELS`, con fallback di lettura `models/models.txt` se `<prov>.txt` manca/è vuoto e non symlink) > `config/config` (`MODEL=`) > `ALLOWED_MODELS`.
- **Precedenza sorgente input (`assemble_content`):** `CONTENT` già valorizzato > `JSON_INPUT` (blocca campo top-level `api_key`, `rc=17`) > `--template <nome>` (espande `{{CONTENT}}` da `-f` / `stdin` / posizionali, cap `BASH4LLM_MAX_INPUT_BYTES`) > `-f` (+ posizionali) > `stdin` (+ posizionali) > posizionali. Gli argomenti posizionali **non** sono mai interpretati come path file.
- **Conflitti CLI fail-closed (`rc=15`):**
  - `--stream` + `--json` o `--pretty` (da CLI, env o `config/config` `FORMAT=`).
  - `--json-input` / `JSON_INPUT` + `--thread` / `THREAD_ID`.
  - `--json-input` / `JSON_INPUT` + `--batch` / `BATCH_FILE`.
  - `--dry-run` + `--validate-sml`, `--validate-regex`, comandi persistenti (`--set-default`, `--init-thread`, `--delete-thread`, `--rename-thread`, `--install-extras`), `--vault`, `--provider` interattivo o `--provider` privo di prompt.
  - `--stream` + `--validate-sml`/`--validate-regex` senza `head -c` / `ghead -c`.

#### 5.2 Streaming duale: Mode A vs Mode B `[FACT]`

```text
Mode A (default con --stream, senza --validate-*):
  curl SSE -> AWK tee raw (cap 20 MiB -> resp_raw, rc=15 se oltre)
           -> [SANITIZE_OUTPUT=1] jq @base64 -> _sanitize_ecma48_utf8 --sse-b64lines -> stdout
           -> [SANITIZE_OUTPUT=0] jq -j raw delta -> stdout
           -> (a fine stream) check HTTP + scan errori SSE -> sintesi RESP + last_api.json

Mode B (--stream + --validate-sml | --validate-regex; richiede head/ghead -c):
  curl SSE -> jq (emette "E <b64>" / "C <b64>") -> AWK demux (err_flag)
           -> [SANITIZE_OUTPUT=1] _sanitize_ecma48_utf8 --sse-b64lines | [0] _b64lines_decode
           -> head/ghead -c (10 MiB + 1) -> stream_buf
           -> verifica cap (<= 10 MiB) + HTTP 2xx + !err_flag
           -> _validate_response_syntax_file(stream_buf) (else rc=13, NESSUN output emesso)
           -> sintesi RESP -> cat stream_buf -> stdout + last_api.json
```

#### 5.3 Thread, cache e batch `[FACT]`
- **Thread ID:** validato da `^[A-Za-z0-9._-]{1,128}$` (no `.`, `..`, CR/LF), poi anonimizzato in `SAFE_THREAD_ID` via SHA-256 (idempotente se già 64 hex). Nessun fallback MD5: se manca un tool SHA-256 → `rc=17`.
- **Append e finestra:** `thread_append()` usa marker atomico `thread-msg-<id>.lockdir` in `RUN_TMPDIR` + `lock_exec` su `<tid>.ndjson.lock`, poi aggiorna metadati/indice (`ui_state/threads/`). `thread_read_window()` estrae le ultime `n` righe (default `10`, avvisa se `> 20`) via `tail -n` e parsa con `jq -s -R` resiliente a righe corrotte.
- **Cache thread (`thread_cache_*`):** file `config/thread_cache/<tid>@<hash>.cache` (1ª riga = epoch scadenza, default TTL `300` s). `_thread_hash()` usa `sha256sum` → `openssl` → `shasum -a 256` → `base64` (`<= 112` car., `/`→`_`, `+`→`-`, fail-closed se oltre).
- **Batch (`--batch`):** valida assenza di symlink/binari sul file batch, salta righe vuote e `#`, resetta `FALLBACK_PAYLOAD`/`TRANSFORMED_PAYLOAD`/`RESP`/`ERRF` per ogni riga, continua sugli errori di singola riga (interrompe subito solo su `130`), registra gli errori in `history/batch-errors.log` (JSONL sotto `HISTORY_LOCK`, saltato in `DRY_RUN=1`) e restituisce il codice a priorità massima secondo `_batch_exit_rank()`:
  `17 (9) > 15 (8) > 10 (7) > 11 (6) > 16 (5) > 12 (4) > 13 (3) > 14 (2) > altri (1) > 0 (0)`.

#### 5.4 Tabella dei codici di uscita e diagnostica JSON `[FACT]`

| Codice | Costante / Significato | Esempi di attivazione |
| :---: | :--- | :--- |
| `0` | Successo | Esecuzione completata, `--version`, `--help` (anche se `help.txt` manca), `--check-config` (senza errori sec). |
| `1` | Errore generico | `--explain-error` senza `core-notes.sh`, `--vault` con OpenSSL inattivo, `--list-providers-raw` vuoto. |
| `2` | `USAGE` / argomenti | `--explain-error` / `--print-model-file` con argomento invalido, `--list-models-raw` senza file modelli. |
| `10` | `BASH4LLM_ERR_NO_API_KEY` | Chiave API mancante in modalità non interattiva o prompt interattivo annullato. |
| `11` | `BASH4LLM_ERR_BAD_MODEL` | Nessun modello selezionabile, modello non in whitelist o non testuale (`image`, `audio`, `embed`, ecc.). |
| `12` | `BASH4LLM_ERR_CURL_FAILED` | Errore rete `curl` o policy di rete bloccante (`BASH4LLM_ENFORCE_NO_NETWORK_IF_QUIET`). |
| `13` | `BASH4LLM_ERR_PARSE` | JSON malformato, fallimento `--validate-sml`/`--validate-regex`, Base64 non valido su payload/hook. |
| `14` | `BASH4LLM_ERR_NO_PROMPT` | Prompt vuoto senza `--batch`/`--chat`/comandi di servizio. |
| `15` | `BASH4LLM_ERR_TMP` | Shell non-Bash/`< 4.0`/MSYS/MinGW, binari o probe boot mancanti, conflitti CLI, Mode B senza `head -c`, `stty`/`comm` assenti, `readonly TMPDIR`, cap dimensionali, `--man*` assente, errore lock/thread. |
| `16` | `BASH4LLM_ERR_API` | Stato HTTP non `2xx`, errore API JSON/SSE, completion vuota. |
| `17` | `BASH4LLM_ERR_SEC` | Symlink, `nlink != 1`, permessi/owner invalidi, firma Ed25519/SHA-256 fallita, URL vietato, WSL 2 Tier-2/unknown, Cygwin UNC, rate limit superato, `api_key` in JSON input, `PROVIDER_API_ENV_*` protetta, PBKDF2 assente con Vault attivo. |
| `124` | `LOCKTIMEOUT` | Timeout acquisizione lock (`lock_exec`). |
| `130` / `143` | `INT` / `TERM` | Interruzione utente o terminazione durante streaming/richiesta/probe/`--install-extras`. |

Con `--json-diagnostics` (o `JSON_DIAGNOSTICS` truthy), `emit_json_diagnostics()` emette su `stderr` una riga JSON `{"bash4llm_status":...,"code":...,"reason":...,"message":...,"timestamp":...}`.

#### 5.5 Limiti dimensionali e timeout canonici `[FACT]`

| Parametro / Limite | Valore default | Dove viene applicato |
| :--- | :--- | :--- |
| `MAX_STAGE_BYTES` | `10485760` (`10 MiB`) | `stage_b64()` |
| `BASH4LLM_MAX_INPUT_BYTES` | `10485760` (`10 MiB`) | `-f`, `stdin`, `--json-input`, espansione `--template` |
| `BASH4LLM_MAX_STREAM_RAW_BYTES` | `20971520` (`20 MiB`) | Streaming Mode A (buffer raw SSE) |
| `mode_b_limit` (locale fisso) | `10485760` (`10 MiB`) | Streaming Mode B (`head`/`ghead -c`) |
| `THRESHOLD` | `1000` B | Salvataggio automatico output in `history/` (`text`/`raw`) |
| `MAX_MODELS` | `200` | Limite voci lette/mostrate in `MODELS_FILE` |
| `MAX_TOKENS` / `TEMPERATURE` / `MAX_RETRIES` | `4096` / `1.0` / `1` | Payload e retry lineari su errori non-API |
| `BASH4LLM_HISTORY_MAX_FILES` / `MAX_BYTES` / `KEEP_DAYS` | `100` / `104857600` (`100 MiB`) / `90` | `rotate_history()` (se `BASH4LLM_ROTATE_HISTORY=1`) |
| `BASH4LLM_LOCK_TIMEOUT_TMP` / `MODELS` / `HISTORY` | `10` s | `lock_exec()` |
| Stale recovery `lockdir` | `15` s | `_lockdir_try_recover_stale()` |
| Rate limit window | `30` s | `check_local_rate_limit()` (richiede `--thread`) |
| TTL `thread_cache_set` | `300` s | `config/thread_cache/` |
| Timeout `curl` | `120` s (`10` s in `validate_key`) | `CURL_BASE_OPTS` / `_b4l_provider_validate_key()` |

---

### 6. Layout del filesystem, permessi e ciclo di vita dei temporanei

Tag di proprietà:
- **`[CORE]`**: directory o file creati/gestiti direttamente dal Core.
- **`[EXTRAS-BOUNDARY]`**: percorsi di `extras/` che il Core verifica o invoca se installati.
- **`[EXTRA-ONLY]`**: file creati esclusivamente da moduli opzionali quando attivi (non creati dal Core).

```text
bash4llm.d/                                    [CORE] 0700 (non in root temp vietate)
├── config/                                    [CORE] 0700
│   ├── config                                 [CORE] 0600 (MODEL, TEMPERATURE/TURE, MAX_TOKENS, FORMAT, THRESHOLD)
│   ├── provider                               [CORE] 0600 (provider attivo persistito)
│   ├── provider-url.<prov>                    [CORE] 0600 (URL per singolo provider)
│   ├── model.<prov>                           [CORE] 0600 (modello predefinito per provider)
│   ├── keys.enc / keys.rec / keys.dat         [EXTRA-ONLY] (gestiti da openssl-helper.sh)
│   ├── thread_cache/                          [CORE] 0700
│   │   └── <safe_tid>@<hash>.cache            [CORE] 0600
│   ├── providers/                             [CORE] 0700 (configurazioni estese provider)
│   └── ui_state/                              [CORE] 0700
│       ├── last_api.json                      [CORE] 0600
│       ├── last_history.json                  [CORE] 0600
│       ├── provider_capabilities.json         [CORE] 0600
│       └── threads/                           [CORE] 0700
│           ├── index.json                     [CORE] 0600
│           └── <safe_tid>.json                [CORE] 0600
├── models/                                    [CORE] 0700
│   ├── <prov>.txt                             [CORE] 0600 (+ <prov>.txt.b64 in staging refresh)
│   └── models.txt                             [CORE] (fallback compatibilità solo lettura se <prov>.txt manca/vuoto)
├── templates/                                 [CORE] 0700 (template utente --template)
├── history/                                   [CORE] 0700
│   ├── history.lock                           [CORE] 0600 (o .lockdir)
│   ├── *-b4l-output-*.txt                     [CORE] 0600 (salvataggi automatici/save)
│   ├── batch-errors.log                       [CORE] 0600 (JSONL errori --batch)
│   ├── threads/                               [CORE] 0700
│   │   ├── <safe_tid>.ndjson                  [CORE] 0600
│   │   ├── <safe_tid>.ndjson.lock             [CORE] (lock append/read; o .lockdir)
│   │   └── <safe_tid>.ndjson.concurrency.lock [CORE] (o .lockdir; lock sessione attiva)
│   └── sessions/                              [EXTRA-ONLY] (gestiti da session-engine.sh)
├── var/run/                                   [CORE] 0700
│   └── locks/                                 [CORE] 0700
│       ├── models.lock                        [CORE] (o .lockdir)
│       ├── tmp.lock                           [CORE] (o .lockdir)
│       └── rate-<safe_tid>.lock               [CORE] (o .lockdir)
├── tmp/                                       [CORE] 0700 (= BASH4LLM_TMPDIR; TMPDIR export solo $0)
│   ├── rates/<safe_tid>/                      [CORE] 0700 (marker transazioni 0600, finestra 30 s)
│   ├── gui_uploads/                           [EXTRA-ONLY] (gestita da gui-py)
│   ├── .mf-snap.XXXXXX/                       [CORE] 0700 effimera (snapshot manifest/.sig/.pub)
│   ├── .staged.{ossl,session,comp,man}.XXXXXX [CORE] 0600 effimera
│   ├── staged.<prov>.XXXXXX / provdump.*      [CORE] 0600 effimera
│   ├── staged.hook.<mod>.XXXXXX               [CORE] 0600 effimera
│   └── run.XXXXXX/                            [CORE] 0700 (= RUN_TMPDIR, rimossa su EXIT/INT/TERM)
│       ├── payload[.b64|.dec]                 [CORE] 0600
│       ├── resp.json / err.log                [CORE] 0600
│       ├── curl_hdr.XXXXXX                    [CORE] 0600 (rimosso subito dopo curl)
│       ├── thread-<safe_tid>-messages.json    [CORE] 0600
│       ├── thread-msg-<id>.lockdir/           [CORE] 0700 (dedup)
│       ├── resp.raw / resp.rawcap / resp.buf / resp.errflag / curl_stream.{hdr,err}
│       └── dr_bp.XXXXXX/                      [CORE] 0700 effimera (sandbox --dry-run)
├── local-extras/                              [CORE] 0700 (dominio local:)
│   └── providers/<nome>.sh                    [CORE] 0600 (no firma Ed25519; validate_path_security)
└── extras/                                    [EXTRAS-BOUNDARY] 0700 (installato con --install-extras)
    ├── manifest.sha256 / .sig / official-ed25519.pub  0600 (verifica obbligatoria)
    ├── docs/ (help.txt, manual-en/it.txt, core-notes.sh, bash4llm-completion.sh) 0600
    ├── providers/*.sh                         0600
    ├── hooks/<mod>.sh                         0600
    ├── security/openssl-helper.sh             0600
    ├── security/output-sanitizer.sh           0700 (post-filtro opt-in; non invocato dal Core)
    ├── session/session-engine.sh              0600
    ├── chat/tui-repl.sh                       0700
    ├── gui-py/gui-py.sh                       0700
    └── test/run-all-tests.sh                  [CONDITIONAL] 0700 (riservato alla futura Test Suite v2)
```

*Ciclo di vita `RUN_TMPDIR`:* creato/riutilizzato da `ensure_run_tmpdir()` (valida che stia strettamente dentro `BASH4LLM_TMPDIR`, sovrascrivendo eventuali path obsoleti ereditati); rimosso al termine da `cleanup_run_tmp_on_exit()` (trap `EXIT`/`INT`/`TERM` solo in `$0`), che ripristina anche `stty` solo se `_B4L_ECHO_DISABLED=1`, rilascia il lock thread e pulisce `thread-msg-*.lockdir` e `curl_hdr.*`. Se `DEBUG_PRESERVE=1`, `RUN_TMPDIR` viene conservata.

---

### 7. Contratti d'interfaccia del Core verso i moduli opzionali

Tutti gli interni dei moduli opzionali sono **`[NOT_VERIFIABLE]`** in questa specifica; la tabella documenta esclusivamente il contratto lato **Core** `[FACT]`:

| Modulo / Dominio | Condizione di attivazione | Modalità di invocazione e verifica | Dipendenze lato Core | Comportamento se assente | Comportamento su errore / manomissione |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Provider `vendor:`** (`extras/providers/<p>.sh`) | `--provider [vendor:]<p>` o `config/provider` | Staging copy → `verify_module_integrity` (Ed25519 + SHA-256) → `bash -n` → subshell `_strip_secret_vars` → `comm -13` → whitelist API v1 | `comm`, OpenSSL `-rawin` o `ssh-keygen`, SHA-256 | Rifiuto caricamento (`rc=1`; vedi nota § 9.5 su `<p>` implicito) | Fail-closed **`rc=17`**. Se manca `buildpayload_<p>` o `call_api_<p>` o `BASH4LLM_PROVIDER_API_VERSION > 1`: **`rc=17`**. |
| **Provider `local:`** (`local-extras/providers/<p>.sh`) | `--provider [local:]<p>` (o fallback implicito dopo `vendor`) | Come sopra, dominio `local` (solo `validate_path_security`, **no** firma Ed25519) | `comm` | Rifiuto caricamento (`rc=1`) | Fail-closed **`rc=17`**. Funzioni fuori whitelist vengono bloccate con `WARN`. |
| **Key Vault** (`extras/security/openssl-helper.sh`) | Boot automatico se file esiste, `BASH4LLM_VAULT_ENABLED=1` (default) e `! --install-extras`; console con `--vault` | Staging copy → `verify_module_integrity` → `bash -n` → `source` nel processo Core. Attende `BASH4LLM_OPENSSL_ACTIVE`, `_BASH4LLM_VAULT_PBKDF2`, `vault_exists`, `vault_load_keys`, `vault_console`, `_secure_hash_sha256`, `diagnose_tls_connection` | OpenSSL `-rawin` o `ssh-keygen`, SHA-256 *(+ PBKDF2 lato modulo per Vault)* | Skip silenzioso (`BASH4LLM_OPENSSL_ACTIVE=0`); `--vault` esce **`rc=1`**. | Se presente e invalido/manomesso: **`rc=17`** al boot (anche su `--version`/`--diagnostics`/`--check-config`). Se `_BASH4LLM_VAULT_PBKDF2 != 1` e Vault esiste o `--vault`: **`rc=17`**. Se `vault_load_keys` fallisce: **`rc=17`**. |
| **Session Engine** (`extras/session/session-engine.sh`) | File esiste e `BASH4LLM_SESSION_ENGINE != "off"` (default `"on"`) | Staging copy → `verify_module_integrity` → `bash -n` → `source`. Rileva `session_engine_enabled`, `session_engine_build_window`, `session_engine_append` | OpenSSL `-rawin` o `ssh-keygen`, SHA-256 | Skip silenzioso; usa `thread_read_window` / `thread_append` del Core | File invalido/manomesso: **`rc=17`**. Funzioni mancanti o `enabled!=0`: fallback con `WARN`. A runtime: `rc=17` blocca; altri errori fanno fallback al Core. |
| **Hook opt-in** (`extras/hooks/<m>.sh`) | Solo se `BASH4LLM_HOOK_MODULE=<m>` (regex `^[a-zA-Z0-9_-]+$`); **solo** in `perform_request_once()` (no streaming) | Staging copy → `verify_module_integrity` → subshell `_strip_secret_vars` → `pre_execution_hook` / `post_execution_hook` → parser whitelist (`BASH4LLM_RATE_LIMIT`, `FALLBACK_PAYLOAD`, `TRANSFORMED_PAYLOAD`) | OpenSSL `-rawin` o `ssh-keygen`, SHA-256 | Non chiamato se env vuota; **`rc=17`** se `BASH4LLM_HOOK_MODULE` è impostata ma il file manca | **`rc=17`** su integrità/path; **`rc=13`** su Base64 non RFC 4648. Pre-hook `!= 0` arresta propagando il proprio `rc`. Post-hook `17`/`13` arrestano; altri codici non bloccano l'uscita di successo/errore. |
| **TUI REPL** (`extras/chat/tui-repl.sh`) | `--chat` o `--tui` | `verify_module_integrity` **in-place** → esporta `BASH4LLM_CORE_SCRIPT`, `BASH4LLM_ACTIVE_{THREAD,MODEL,TEMPERATURE}` → `exec bash` | OpenSSL `-rawin` o `ssh-keygen`, SHA-256 | Errore `CHAT`, **`rc=15`** | Symlink/non-regolare/illeggibile/integrità fallita: **`rc=17`**. |
| **WebApp GUI** (`extras/gui-py/gui-py.sh`) | `--gui` o `--webapp` | `verify_module_integrity` **in-place** → `exec bash "$gui_script" "$@"` | OpenSSL `-rawin` o `ssh-keygen`, SHA-256 | Errore `GUI`, **`rc=15`** | Symlink/non-regolare/illeggibile/integrità fallita: **`rc=17`**. |
| **Test Suite v2** (`extras/test/run-all-tests.sh`) | `--test` *(riservato a Suite v2)* | `verify_module_integrity` **in-place** → inoltra `--no-color`/`--dry-run` se attivi + argomenti residui → `exec bash` | OpenSSL `-rawin` o `ssh-keygen`, SHA-256 | Errore `TEST`, **`rc=15`** | Symlink/non-regolare/illeggibile/integrità fallita: **`rc=17`**. |
| **Manuali** (`docs/manual-en.txt`, `manual-it.txt`) | `--man` / `--man-it` | Staging copy → `verify_module_integrity` → `env LESSSECURE=1 less --` (TTY) oppure `cat` | OpenSSL `-rawin` o `ssh-keygen`, SHA-256; opz. `env`+`less` | Errore `DOCS`, **`rc=15`** (nessun fallback tra lingue) | Symlink/non-regolare/illeggibile/integrità fallita: **`rc=17`**. |
| **Help e Note** (`docs/help.txt`, `docs/core-notes.sh`) | `-h`/`--help`, `--check-config`, `--explain-error` | `help.txt`: `validate_path_security` (no firma Ed25519). `core-notes.sh`: lettura AWK non esecutiva (`_extract_notes_section`) | Nessuna extra | `help.txt`: msg stderr, **`rc=0`**. `--check-config`: `WARN`, **`rc=0`**. `--explain-error`: **`rc=1`**. | `help.txt` symlink/insicuro: **`rc=17`**. `core-notes.sh`: salta solo symlink/non-regolare/illeggibile. |
| **Completion** (`docs/bash4llm-completion.sh`) | `source ./bash4llm` interattivo | Staging copy → `verify_module_integrity` → `bash -n` → `source` | OpenSSL `-rawin` o `ssh-keygen`, SHA-256 | Skip silenzioso | Log `ERROR SEC`, non blocca `_cleanup_sourced_env` (`return 0`). |

*Contratto provider API v1:* obbligatorie `buildpayload_<p>` e `call_api_<p>`; opzionali `call_api_streaming_<p>`, `refresh_models_<p>`, `validate_model_<p>`, `validate_key_<p>`, `auto_select_model_<p>`, `normalize_model_<p>`. Eventuale `BASH4LLM_PROVIDER_API_VERSION` dichiarata dal modulo deve essere un intero positivo `<= 1`.

---

### 8. Appendice: mappa delle variabili d'ambiente del Core `[FACT]`

| Categoria | Variabili principali |
| :--- | :--- |
| **Percorsi e storage** | `BASH4LLM_DIR`, `BASH4LLM_ROOT`, `BASH4LLM_CONFIG_DIR`, `BASH4LLM_MODELS_DIR`, `BASH4LLM_TEMPLATES_DIR`, `BASH4LLM_HISTORY_DIR`, `BASH4LLM_TMPDIR`, `BASH4LLM_RUN_DIR`, `BASH4LLM_LOCKS_DIR`, `BASH4LLM_RATES_DIR`, `BASH4LLM_EXTRAS_DIR`, `PROVIDERS_DIR`, `BASH4LLM_LOCAL_EXTRAS_DIR`, `LOCAL_PROVIDERS_DIR`, `BASH4LLM_LOG`. |
| **Richiesta e runtime** | `PROVIDER`, `MODEL`, `TEMPERATURE`/`TURE`, `MAX_TOKENS`, `MAX_RETRIES`, `MAX_MODELS`, `OUTPUT_MODE`, `THRESHOLD`, `STREAM_MODE` *(strict)*, `SYSTEM_PROMPT`, `CONTENT`, `JSON_INPUT`, `MESSAGES_JSON`, `THREAD_ID`, `THREAD_WINDOW`, `TEMPLATE`, `BATCH_FILE`, `OUT_PATH`, `FORCE_SAVE_MODE`, `VALIDATE_SML`, `VALIDATE_REGEX`, `SANITIZE_OUTPUT`, `JSON_DIAGNOSTICS`, `DEBUG`, `QUIET`, `DRY_RUN`, `NO_COLOR`, `DEBUG_PRESERVE`, `BASH4LLM_MAX_INPUT_BYTES`, `MAX_STAGE_BYTES`, `BASH4LLM_MAX_STREAM_RAW_BYTES`. |
| **Policy, rete e toggle opzionali** | `ALLOW_API_CALLS`, `BASH4LLM_SKIP_NETWORK`, `BASH4LLM_ENFORCE_NO_NETWORK_IF_QUIET`, `BASH4LLM_ALLOW_INSECURE_LOOPBACK`, `BASH4LLM_API_URL`, `BASH4LLM_PROVIDER_URL`, `PROVIDER_API_ENV_<prov>`, `BASH4LLM_RATE_LIMIT`, `BASH4LLM_VAULT_ENABLED` *(strict `""|1|0`)*, `BASH4LLM_REQUIRE_VAULT`, `BASH4LLM_SESSION_ENGINE`, `BASH4LLM_SESSION_TARGET_BYTES`, `BASH4LLM_HOOK_MODULE`, `BASH4LLM_SIG_HASH`, `BASH4LLM_ROTATE_HISTORY`, `BASH4LLM_HISTORY_MAX_FILES`/`MAX_BYTES`/`KEEP_DAYS`, `BASH4LLM_LOCK_TIMEOUT_TMP`/`MODELS`/`HISTORY`, `BASH4LLM_SOURCE_ONLY`, `BOOTSTRAP_ONLY`. |
| **Stato interno / sola lettura** | `BASH4LLM_STAT_BIN`, `BASH4LLM_STAT_DIALECT`, `BASH4LLM_HEAD_C_BIN`, `BASH4LLM_PLAT_*`, `RUN_TMPDIR`, `PAYLOAD`, `RESP`, `ERRF`, `BUILD_MESSAGES_FILE`, `MODELS_FILE`, `PROVIDER_FILE`, `THREAD_DIR`, `SAFE_THREAD_ID`, `SUPPORTED_PROVIDERS`, `BASH4LLM_OPENSSL_ACTIVE`, `_BASH4LLM_VAULT_PBKDF2`, `_B4L_PATH_ERR_REASON`, `_B4L_LAST_HTTP_CODE`, `BASH4LLM_KEY_MANUAL_PROMPT`, `BASH4LLM_EDGE_*`, `B64_DECODE_OPT`. |
| **Azzerate all'avvio / ignorate** | Azzerate: `BASH_ENV`, `ENV`, `CDPATH`, `GLOBIGNORE`, `BASH4LLM_AUTH_TOKEN`, `PS4`, `BASH_XTRACEFD`, `BASH_LOADABLES_PATH`. Ignorata come bypass globale: `BASH4LLM_IGNORE_SEC_CHECKS`. |

---

### 9. Limiti, discrepanze riscontrate e punti non verificabili

In ottica di trasparenza rigorosa, si segnalano le discrepanze effettivamente rilevate leggendo il sorgente `v2.9.0.0` (senza proporre modifiche, poiché il Core è congelato):

1. **Autonomia vs `openssl-helper.sh` presente ma disallineato `[VERIFIED]` / `[FACT]`:** l'assenza del file o `BASH4LLM_VAULT_ENABLED=0` lascia il Core completamente autonomo. Se invece il file esiste ed è disallineato dal manifest, il controllo in `PRECORE_BOOT_DIR_PATH` blocca con `rc=17` anche `--version`, `--diagnostics` e `--check-config` (vedi `COMPATIBILITY.md`).
2. **Verifica *in-place* nelle deleghe `exec` `[FACT]`:** `--test`, `--gui`/`--webapp` e `--chat`/`--tui` eseguono `verify_module_integrity()` direttamente sul percorso sorgente seguito da `exec bash`, senza staging copy (a differenza di `openssl-helper.sh`, `session-engine.sh`, provider, hook, manuali e completion). Resta quindi una finestra TOCTOU tra verifica ed esecuzione.
3. **`execute_isolated_hook()` senza `bash -n` `[FACT]`:** a differenza di provider, Vault helper, Session Engine e completion, gli hook non passano un controllo `bash -n` preventivo prima del sourcing in subshell; inoltre gli hook vengono eseguiti solo in `perform_request_once()`, non in `call_api_streaming()`.
4. **`"$@"` vuoto in `CORE_PROVIDER_PIPELINE_EXEC` `[FACT]`:** il ciclo `while [ $## -gt 0 ]` di `CORE_SETUP_CLI_PARSE` consuma tutti gli argomenti posizionali in variabili e `ARGS[]`, quindi le chiamate finali `exec bash "$tui_script" "$@"` e `perform_request_once "$@"` ricevono un `"$@"` vuoto.
5. **Exit code per provider implicito inesistente `[FACT]`:** con sintassi esplicita `builtin:<nome>` (`!= groq`), `_resolve_provider_module_path()` fallisce subito (`rc=1`). Con sintassi implicita `<nome>` senza file `vendor`/`local`, restituisce `embedded|builtin|<nome>` e il fallimento avviene successivamente in `validate_provider_interface()` (`rc=17`).
6. **`BASH4LLM_HEAD_C_BIN` non esportata `[FACT]`:** `_init_head_subsystem()` non chiama `export` (a differenza di `BASH4LLM_STAT_BIN`/`BASH4LLM_STAT_DIALECT`); tutte e tre diventano comunque `readonly` in `_lock_security_guards()`.
7. **Comportamento di `--dry-run` con `ensure_run_tmpdir()` e `--chat` `[FACT]`:** in `--dry-run`, il Core salta la creazione iniziale delle directory di primo livello in `PRECORE_BOOT_DIR_PATH`, ma esegue comunque `ensure_run_tmpdir()` in `PRECORE_RUN_RUNTIME_GLOBALS` (creando e poi rimuovendo `tmp/run.XXXXXX/`). Inoltre la guardia `--dry-run` non blocca `--dry-run --chat`, che delega a `tui-repl.sh` se presente.
8. **`JSON_DIAGNOSTICS` non strict e `_extract_notes_section()` `[FACT]`:** valori non validi in `JSON_DIAGNOSTICS` ripiegano silenziosamente su `0` (diversamente da `BASH4LLM_VAULT_ENABLED`/`STREAM_MODE`, che escono `rc=15`). `_extract_notes_section()` controlla symlink/tipo/leggibilità su `core-notes.sh`, senza eseguire `validate_path_security()` né `verify_module_integrity()`.
9. **Limiti intrinseci del puro Bash `[FACT]`:** senza `openat2`/`O_NOFOLLOW`/`fstat`/`renameat2`, permangono race TOCTOU contro processi concorrenti same-UID/`root`, riuso PID e `kill -0` `EPERM` cross-UID in `lockdir`, obbligo di `source` solo a top-level sotto `set -u`, e `rc=15` con `TMPDIR` `readonly` (`_run_clean_env`, `rotate_history`, `dry-run` sandbox). Dettagli di portabilità `b64decode()` e `stat` multi-call sono in `COMPATIBILITY.md`.
10. **Punti non verificabili in questa sede `[NOT_VERIFIABLE]` / `[UNKNOWN]`:** implementazione interna di tutti gli Extras (inclusa compatibilità reale di `gui-py`, `tui-repl.sh`, `session-engine.sh`, `openssl-helper.sh` su OS diversi da Termux), futura `Test Suite v2`, nonché l'esecuzione live di API, streaming Mode A/B, batch, thread e ramo `flock` (vedi `COMPATIBILITY.md`).

---

### 10. Nota finale — Differenze architetturali rispetto a `v2.8.5+`

Riepilogo sintetico per chi proviene dalla specifica precedente:
- **Struttura e perimetro:** le interne degli extras (`openssl-helper.sh`, `session-engine.sh`) sono state rimosse dalla specifica del Core e sostituite dai contratti di § 7; il blocco `PROVIDER` ora include **11 helper condivisi `P-NEUTRAL`** (`_b4l_provider_*`).
- **Sicurezza:** `_exec_curl_secure()` usa file temporaneo `0600` (`-H @"$hdr_file"`) invece di `/dev/fd/3`; eliminato l'ultimo `eval` (`_restore_trap_no_eval()`); firma Ed25519 sempre obbligatoria (`BASH4LLM_REQUIRE_MANIFEST_SIG` rimossa); `BASH4LLM_IGNORE_SEC_CHECKS` ignorata; `BASH4LLM_AUTH_TOKEN` azzerata all'avvio; aggiunti `nlink == 1`, staging copy anti-TOCTOU, snapshot `.mf-snap.XXXXXX`, WSL 2 Tier-1/2, Cygwin `acl`/`noacl`/UNC, `_validate_provider_url()`, sandbox `dry-run` e 54 funzioni `readonly -f`.
- **Sottosistemi rimossi / sostituiti:** rimossi `manifest_create/add_part/read`, `jq_safe`, `_is_world_writable`, `_locked_history_save`, `make_tmpdir`, `thread_messages_tmp_path`, `B64_WRAP_OPT`, fallback MD5 e `--run-all-test(s)` (`--test` riservato a Test Suite v2).
- **Nuovi flussi:** streaming duale Mode A (`20 MiB`) / Mode B (`10 MiB` + `head`/`ghead -c`), `--man`/`--man-it` con staging e paginazione sicura, `config/provider-url.<prov>` per-provider, `history/batch-errors.log` con ranking codici d'uscita, validatore SML v2.0 nativo (`_validate_sml_file`) e sanitizzatore `_sanitize_ecma48_utf8`.

---
