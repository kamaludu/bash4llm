## Bash4LLM⁺ (Core) — Data Flow Diagram (DFD) e Analisi dei Flussi (`v2.9.0.0`)

- **Componente:** Core `bash4llm` `v2.9.0.0` (`2026-12-20`, API provider `v1`)
- **Licenza:** `GPL-3.0-or-later` — Copyright (C) 2026 Cristian Evangelisti
- **Aggiornamento documento:** `2026-12-27`
- **Lingue:** 🇮🇹 Italiano · [🇬🇧 English](graph-DFD-en.md)
- **Documenti collegati:** [bash4llm-arch-spec.md](bash4llm-arch-spec.md) (architettura, marker e contratti) · [COMPATIBILITY.md](../COMPATIBILITY.md) (compatibilità OS, pacchetti, verifica piattaforme)
- **Perimetro:** il documento modella esclusivamente i flussi di dati effettivi del **Core `bash4llm` `v2.9.0.0`**. I moduli in `extras/` e `local-extras/` sono rappresentati al confine esterno `E5`; i relativi dettagli interni restano fuori perimetro (`[NOT_VERIFIABLE]`).

### Legenda epistemica e classificazione dei dati

- **`[FACT]`** — Flusso, percorso o controllo verificato direttamente nel sorgente `bash4llm` `v2.9.0.0`.
- **`[VERIFIED]`** — Eseguito dal vivo su Termux (`aarch64`, `2026-12-27`): boot, firma Ed25519/SHA-256 *fail-closed*, `--dry-run` `--version`/`--diagnostics`/`--check-config`.
- **`[EXTRA-ONLY]`** — Dato o file gestito solo da moduli opzionali esterni quando attivi (non creato né letto direttamente dal Core).
- **`[NOT_VERIFIABLE]`** — Comportamento interno di moduli esterni o esecuzione runtime non verificata in questa sede.

**Classi di dati trattati (usate nelle viste tematiche):**
1. **Credenziali** *(API key, token sessione Vault, file header HTTP)*
2. **Contenuti utente** *(prompt CLI, `-f`, `stdin`, `--template`, `--batch`, `JSON_INPUT`, `SYSTEM_PROMPT`, `PAYLOAD`)*
3. **Risposte** *(`RESP`, chunk SSE, testo estratto/sanitizzato/validato, output `stdout` / `--out`)*
4. **Storico** *(thread NDJSON, output salvati in `history/`, cache finestre thread)*
5. **Metadati** *(configurazione, provider, URL, modelli, `ui_state`, `SAFE_THREAD_ID`, sommari redatti, manifest/firme)*
6. **Diagnostica** *(`err.log`, `curl_stream.*`, `batch-errors.log`, `$BASH4LLM_LOG`, JSON diagnostics, `stderr`)*

### Indice

1. **Catalogo di entità, store, memoria, processi e confini di fiducia**
2. **DFD di Livello 0** (Diagramma di contesto e flussi principali)
3. **Viste tematiche (Livello 1)**
4. **Matrice Lettori / Scrittori** (`Data Store × Processo` e `Stato volatile × Processo`)
5. **Come usare questo documento**

---

### 1. Catalogo di entità, store, memoria, processi e confini di fiducia

#### 1.1 Entità esterne (`E1`–`E5`) `[FACT]`

| ID | Entità esterna | Ruolo effettivo verso il Core |
| :--- | :--- | :--- |
| **E1** | **Utente / Terminale** (`CLI`, `stdin`, `/dev/tty`, `stdout`, `stderr`) | Invia argomenti CLI, prompt via `stdin` (testo o `--json-input -`), API key via `/dev/tty` (`stty -echo`) e selezioni interattive. Riceve risposte, streaming SSE, manuali (`less LESSSECURE=1` / `cat`), diagnostica e log su `stderr`. |
| **E2** | **Sistema Operativo & Ambiente** (`PATH`, env, `/proc/mounts`, utility) | Fornisce utility di sistema, `id -u`, `uname`, `date`, `stat`/`gnustat`/`gstat`, `/proc/mounts` (WSL 2/Cygwin) e variabili d'ambiente (`*_API_KEY`, `BASH4LLM_*`, `CONTENT`, `MODEL`, `PROVIDER`, `THREAD_ID`, `NO_COLOR`, `TMPDIR`, ecc.). |
| **E3** | **API Provider LLM Remoti** (`BASH4LLM_PROVIDER_URL`) | Riceve richieste HTTPS (`POST` chat/streaming, `GET` modelli/validazione chiave; `--max-redirs 0`, `--proto '=https'` salvo loopback con `BASH4LLM_ALLOW_INSECURE_LOOPBACK=1`) e restituisce JSON, stream SSE o errori HTTP. |
| **E4** | **File Utente Esterni** | File letti tramite `-f`, `--batch`, sorgente extras per `--install-extras` e destinazione scritta da `--out` (gli argomenti posizionali `ARGS` sono trattati sempre come testo). |
| **E5** | **Moduli Opzionali & Estensioni** (`extras/`, `local-extras/`) | Provider esterni `vendor:`/`local:`, `openssl-helper.sh` (Vault + `diagnose_tls_connection`), `session-engine.sh`, hook opt-in `hooks/<m>.sh`, script delegati via `exec` (`tui-repl.sh`, `gui-py.sh`, `run-all-tests.sh`). *(Interni `[NOT_VERIFIABLE]`; file `[EXTRA-ONLY]` come `keys.{enc,rec,dat}`, `history/sessions/`, `tmp/gui_uploads/` restano dietro `E5`.)* |

#### 1.2 Archivi su disco: separazione per persistenza e fiducia `[FACT]`

Gli archivi su disco sono distinti per ciclo di vita, persistenza e garanzie di fiducia in **8 archivi persistenti (`DS1`–`DS8`)** e **2 archivi temporanei su disco (`TS1`–`TS2`)**:

| ID | Tipo | Percorso | Fiducia / integrità | Dati contenuti |
| :--- | :--- | :--- | :--- | :--- |
| **DS1** | Persistente | `$BASH4LLM_CONFIG_DIR/` (`config`, `provider`, `provider-url.<prov>`, `model.<prov>`, `providers/`) | `[CORE]` `validate_path_security` | Metadati di configurazione, provider attivo, URL per provider, modello predefinito per provider. |
| **DS2** | Persistente | `$BASH4LLM_MODELS_DIR/` (`<prov>.txt`, `models.txt` fallback lettura, `<prov>.txt.b64` transitorio) | `[CORE]` blocco symlink/non-regolare | Metadati catalogo modelli per provider. |
| **DS3** | Persistente | `$BASH4LLM_CONFIG_DIR/ui_state/` (`last_api.json`, `last_history.json`, `provider_capabilities.json`, `threads/index.json`, `threads/<safe_tid>.json`) | `[CORE]` atomic write, blocco symlink | Metadati telemetria API/history/provider e indice/titoli thread *(primi 35 caratteri del 1° messaggio utente se senza titolo)*. |
| **DS4** | Persistente | `$BASH4LLM_HISTORY_DIR/` (`*-b4l-output-*.txt`, `batch-errors.log`, `threads/<safe_tid>.ndjson`) | `[CORE]` `lock_exec`, blocco symlink | Storico risposte salvate, contenuti utente/risposte dei thread NDJSON, diagnostica errori batch JSONL. |
| **DS5** | Persistente | `$BASH4LLM_CONFIG_DIR/thread_cache/<safe_tid>@<hash>.cache` | `[CORE]` atomic `mv`, TTL (`300 s` default) | Storico/finestre thread precalcolate in cache con scadenza epoch. |
| **DS6** | Persistente | `$BASH4LLM_TEMPLATES_DIR/<TEMPLATE>` | `[CORE]` fiducia locale (`validate_path_security`, **no** firma Ed25519) | Contenuti template utente con segnaposto `{{CONTENT}}`. |
| **DS7** | Persistente (Sola lettura runtime) | `$BASH4LLM_EXTRAS_DIR/` (`manifest.sha256`, `.sig`, `official-ed25519.pub`, `docs/{help.txt, manual-en/it.txt, core-notes.sh, bash4llm-completion.sh}`) | `[EXTRAS-BOUNDARY]` Ed25519 + SHA-256 obbligatori su `manual-*` e `completion`; `validate_path_security` su `help.txt`; AWK read-only su `core-notes.sh` | Metadati crittografici (`manifest` + firma + chiave pubblica) e documentazione di supporto. Modificato solo da `--install-extras`. |
| **DS8** | Persistente (Opzionale) | `$BASH4LLM_LOG` | `[CORE]` controllo symlink/non-regolare, strip caratteri di controllo | Diagnostica persistente (`INFO`, `INFO_USER`, `WARN`, `ERROR`, `SECURITY`). |
| **TS1** | Temporaneo cross-run (`30 s`) | `$BASH4LLM_RATES_DIR/<safe_tid>/` (`<epoch>.XXXXXX`) | `[CORE]` sotto `rate-<tid>.lock`, `0600` | Metadati di rate-limiting (sopravvive tra esecuzioni; rimosso dopo `30 s`). |
| **TS2** | Temporaneo intra-run / staging | `$RUN_TMPDIR/` (`payload*`, `resp.*`, `err.log`, `curl_hdr.*`, `thread-*-messages.json`, `thread-msg-*.lockdir/`, `dr_bp.XXXXXX/`) + staging in `$BASH4LLM_TMPDIR/` (`.mf-snap.*`, `.staged.*`, `staged.*`, `provdump.*`) + `.extras-{stage,bak}.*` | `[CORE]` `umask 077`, `0700`/`0600` | Credenziali effimere (`curl_hdr.*`), contenuti utente (`payload*`), risposte (`resp.*`), metadati staging e diagnostica (`err.log`, `curl_stream.*`). Rimosso da `cleanup_run_tmp_on_exit()` (salvo `DEBUG_PRESERVE=1`, tranne `curl_hdr.*`). |

*Risorse di coordinamento (non data store applicativi):* i file/directory di lock (`var/run/locks/{models,tmp,rate-<tid>}.lock`, `history/history.lock`, `history/threads/<tid>.ndjson.{lock,concurrency.lock}` o rispettivi `.lockdir/`) gestiscono la mutua esclusione (`flock` / `mkdir` + `owner.pid`/`owner.ts`) e non trasportano payload applicativi.

#### 1.3 Stato volatile in RAM (`MS1`–`MS3`) `[FACT]`

| ID | Classe stato RAM | Variabili principali | Ciclo di vita |
| :--- | :--- | :--- | :--- |
| **MS1** | **Credenziali e contesto Vault** | `<PROV>_API_KEY`, `GROQ_API_KEY` *(non esportate globalmente, `export -n`; esportate solo intorno al driver)*, `BASH4LLM_DECRYPTED_VAULT_JSON`, `_B4L_RT_CTX` | Solo in RAM del processo Core; azzerate nelle subshell da `_strip_secret_vars` e filtrate da `_run_clean_env`. |
| **MS2** | **Configurazione, richiesta & cache modelli** | `PROVIDER`, `FINAL_MODEL`/`MODEL`, `TEMPERATURE`/`TURE`, `MAX_TOKENS`, `OUTPUT_MODE`, `THRESHOLD`, `STREAM_MODE`, `CONTENT`, `STDIN_CONTENT`, `JSON_INPUT`, `BUILD_MESSAGES_FILE`, `SAFE_THREAD_ID`, `ALLOWED_MODELS`, `BASH4LLM_MODEL_CACHE`, `SUPPORTED_PROVIDERS`, `BASH4LLM_PROVIDER_URL`, `BASH4LLM_STAT_*`, `BASH4LLM_HEAD_C_BIN`, `BASH4LLM_PLAT_*` | Inizializzate all'avvio / risolte per singola esecuzione (o item in `--batch`). |
| **MS3** | **Stato transazione, hook & diagnostica** | `_B4L_LAST_HTTP_CODE`, `BASH4LLM_EDGE_*`, `BASH4LLM_KEY_MANUAL_PROMPT`, `BASH4LLM_OPENSSL_ACTIVE`, `_engine_available`, `BASH4LLM_RATE_LIMIT`, `FALLBACK_PAYLOAD`, `TRANSFORMED_PAYLOAD`, `_B4L_PATH_ERR_REASON` | Aggiornate per richiesta / verifica; `FALLBACK_PAYLOAD` e `TRANSFORMED_PAYLOAD` resettate a ogni item batch. |

#### 1.4 Processi logici di Livello 0 (`P1`–`P9`) `[FACT]`

| ID | Processo | Responsabilità effettive nel Core |
| :--- | :--- | :--- |
| **P1** | **Bootstrap, Probe OS & Uscite Precoci** | Gate Bash `>= 4.0`, unset env rischiose, `ulimit -c 0`, probe boot (`stat` `nlink`, `jq --rawfile`, `head -c`, `sed -E`, `fold`, `mktemp -d`), lock guardie `readonly`, modo `source`, uscite anticipate (`--check-config`, `--explain-error`, `--print-*`, `--version`, `--help`, `--man`/`--man-it`). |
| **P2** | **Logging, Telemetria & Diagnostica** | `log_*`, `dbg`, `emit_json_diagnostics`, `_log_append`, `--show-config`, `--diagnostics`. |
| **P3** | **Sicurezza Path, Mount, Integrità & Credenziali** | `_verify_path_no_symlinks`, `validate_path_security`, `_get_mount_info`/WSL 2/Cygwin, `_safe_copy_regular_file`, `_verify_manifest_signature` (Ed25519/SSHSIG), `verify_module_integrity`, `validate_file_input`, `read_secure_input`, `ensure_api_key_for_provider`, `anonymize_thread_id` (SHA-256), `check_local_rate_limit`, `_run_clean_env`, `_strip_secret_vars`. |
| **P4** | **Provider, Configurazione & Modelli** | `_resolve_provider_module_path`, `load_provider_module` (`comm` whitelist), `load_local_config`, `load_whitelist`, `resolve_provider_url`, `resolve_model`, `refresh_models_dispatch`/`groq`, `validate_key_dispatch`/`groq`, `list_models_cli`. |
| **P5** | **Motore Thread, Cache & Storico** | `thread_read_window`, `thread_append`, `thread_delete_core`, `thread_rename_core`, `acquire_thread_lock`/`release_thread_lock`, `thread_cache_*`, `save_to_history`, `rotate_history`, `ui_state_write`, `_save_thread_turn`, `_batch_log_error`. |
| **P6** | **Raccolta Input, Template & Payload** | Lettura `stdin`/`--json-input` (blocco `api_key`), `collect_input_from_files`, `expand_args_to_content`, `assemble_content`, `build_payload_from_vars` (`live` e `dr_bp` sandbox), `_b4l_provider_collect_messages`, `_b4l_provider_build_payload_openai`, `stage_b64`. |
| **P7** | **Trasporto HTTP, Streaming & Hook Isolati** | `enforce_network_policy`, `perform_request_once`, `execute_isolated_hook` (`pre`/`post`), `call_api_once` / `_b4l_provider_call_sync`, `call_api_streaming` / `_b4l_provider_call_streaming*`, `_exec_curl_secure`, `b64encode`/`b64decode`. |
| **P8** | **Estrazione, Validazione, Sanitizzazione & Output** | `extract_text_from_resp`, `extract_api_error`, `detect_empty_edge_case`, `_sanitize_ecma48_utf8`, `_validate_sml_file`, `_validate_response_syntax_file`, `finalize_and_output`, `print_persistence_reminder`. |
| **P9** | **Pipeline Batch, Installer & Deleghe `exec`** | Ciclo `--batch` (`_batch_exit_rank`), `--install-extras` (Policy 5A + rollback), `--init-thread`, `--set-default`, dispatch `--vault`, deleghe `exec` (`--chat`/`--tui`, `--gui`/`--webapp`, `--test`). |

#### 1.5 Confini di fiducia (`Trust Boundaries`) `[FACT]`

- **`TB-1` (Utente / OS / Env ↔ Core):** ingressi non fidati (`CLI`, `stdin`, env); validazione parametri, blocchi anti-conflitto, blocco `api_key` in JSON/stdin, sanitizzazione env e input testuali.
- **`TB-2` (File Utente & `local:` ↔ Core):** file `-f`, `--batch`, `--out`, `DS6` template, `local-extras/` e sorgente `--install-extras`; controllo symlink FSM, ownership `id -u`, `00022`, `nlink == 1`, UTF-8/C0/C1/Bidi.
- **`TB-3` (Moduli `vendor` & Radice `DS7` ↔ Core):** controllo obbligatorio Ed25519 + SHA-256 su snapshot `.mf-snap` + staging copy (eccetto verifiche *in-place* delle deleghe `exec`, § 9 `bash4llm-arch-spec.md`), subshell `_strip_secret_vars` e whitelist.
- **`TB-4` (Core ↔ Rete HTTPS `E3`):** validazione URL (`https://`), file header `0600` (`-H @file`), `_run_clean_env` (FD 3/8 chiusi), cap buffer Mode A (`20 MiB`) / Mode B (`10 MiB`), sanitizzazione ECMA-48/UTF-8 e validazione SML/regex.
- **`TB-5` (Core ↔ Deleghe `exec` `E5`):** passaggio processo `exec bash` verso `tui-repl.sh`, `gui-py.sh` o `run-all-tests.sh` previa verifica integrità.

---

### 2. DFD di Livello 0 (Diagramma di contesto e flussi principali) `[FACT]`

```text
+--------------------+  CLI, stdin, /dev/tty   +----------------------------------+
| E1: Utente / TTY   | ----------------------> |                                  |
| (CLI, stdin,       | <---------------------- |  P1 Boot/CLI    P2 Log/Diag      |
|  stdout, stderr)   |  stdout, stderr, man    |  P3 Sicurezza   P4 Provider/Cfg  |
+--------------------+                         |                                  |
                                               |      BASH4LLM+ CORE (v2.9.0.0)   |
+--------------------+  env, OS, /proc/mounts  |                                  |
| E2: OS & Ambiente  | ----------------------> |  P5 Thread/Hist P6 Input/Payload |
+--------------------+                         |  P7 HTTP/Hook   P8 San/Valid/Out |
                                               |  P9 Batch / Installer / exec     |
+--------------------+  -f, --batch, --install +----------------------------------+
| E4: File Utente    | ---------------------->  |   ^        ^      ^          |
| (no ARGS as file)  | <----------------------  |   |        |      |          |
+--------------------+  --out (via dest_dir)    |   |        |      |          |
                                                |   v        v      v          |
+--------------------+  HTTPS POST/GET (TB-4)   | [DS1..8] [TS1..2] [MS1..3]   |
| E3: API Provider   | <======================> |                                  |
| LLM Remoti         |  JSON / SSE / /models    |                                  |
+--------------------+                          +----------------------------------+
                                                  ^     |
                  staging / verify (TB-3) /       |     | exec bash (TB-5) /
                  [EXTRA-ONLY] keys/sessions/gui  |     v
                                               +--------------------+
                                               | E5: Moduli Esterni |
                                               | extras/ & local/   |
                                               +--------------------+
```

#### Tabella riepilogativa di Livello 0 (`DF-01`–`DF-14`) `[FACT]`

| ID | Da | Flusso principale | Processi | A | Classe dati |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **DF-01** | **E1**, **E2** | Flag CLI, `stdin` (testo / `--json-input -`), variabili env, `/proc/mounts` | **P1, P3, P6** | **MS2**, **TS2** (`stdin_raw`, `json_*`) | Contenuti utente, Metadati |
| **DF-02** | **E4**, **DS6** | File `-f`, `--batch`, template `{{CONTENT}}` (argomenti posizionali solo testuali) | **P3, P6** | **MS2** (`CONTENT`), **TS2** | Contenuti utente |
| **DF-03** | **DS1**, **DS2** | Config, provider attivo, `provider-url.<prov>`, `model.<prov>`, whitelist modelli | **P4** | **MS2**, **DS1**, **DS2** | Metadati |
| **DF-04** | **E5**, **DS7** | Moduli esterni `vendor:`/`local:`/`vault`/`session`, manifest `.sha256`+`.sig`+`.pub` | **P1, P3, P4** | **TS2** (`.mf-snap`, `.staged`, `provdump`), **MS1..3** | Metadati *(codice fidato)* |
| **DF-05** | **E5** (`Vault`), **E2**, **E1** (`/dev/tty`) | API key (Vault `vault_load_keys`, env o prompt `stty -echo`) | **P3** | **MS1** (non esportata globalmente) | Credenziali |
| **DF-06** | **MS2** (`THREAD_ID`), **DS4**, **DS5**, **E5** (`session-engine`) | ID thread → SHA-256 (`SAFE_THREAD_ID`); lettura finestra (`tail`/cache/`session-engine`) | **P3, P5** | **TS2** (`BUILD_MESSAGES_FILE`), **DS5** (`thread_cache`) | Metadati, Storico |
| **DF-07** | **MS2**, **DS1**, **DS2**, **DS6**, **TS2** | Costruzione JSON richiesta (live o sandbox `dry-run` `dr_bp.XXXXXX`) | **P6** | **TS2** (`payload[.json|.b64]`) | Contenuti utente, Metadati |
| **DF-08** | **TS2**, **MS1**, **TS1**, **E5** (`hooks`) | Controllo rate-limit `TS1`, pre-hook, header `0600` (`curl_hdr.*`), POST/GET via `_run_clean_env` | **P3, P7** | **E3**, **TS1**, **TS2** | Credenziali, Contenuti utente, Metadati |
| **DF-09** | **E3** | Risposta JSON, chunk SSE (`data:`), lista `/models`, HTTP status ed errori `curl` | **P4, P7** | **TS2** (`resp.*`, `err.log`, `curl_stream.*`), **E1** (`stdout` in Mode A), **DS2** | Risposte, Metadati, Diagnostica |
| **DF-10** | **TS2** (`resp.*`), **E5** (`hooks` post) | Estrazione testo, `_sanitize_ecma48_utf8`, `_validate_sml_file`/regex, post-hook | **P8, P7** | **E1** (`stdout`), **DS4** (`*-b4l-output-*.txt`), **E4** (`--out` via `tmp_save`) | Risposte, Storico |
| **DF-11** | **MS2** (`CONTENT`), **P8** (`atxt`), **E5** (`session-engine`) | Turni `user` + `assistant` (solo a richiesta riuscita, mai in `DRY_RUN`) + metadati thread | **P5** | **DS4** (`threads/*.ndjson`), **DS3** (`ui_state/threads/*`), **TS2** (`.lockdir`) | Contenuti utente, Risposte, Storico, Metadati |
| **DF-12** | **P4, P5, P7, P8** | Telemetria `last_api`, `last_history`, `provider_capabilities`; output `--show-config`, `--diagnostics`, `--man*` | **P1, P2, P4, P5** | **DS3**, **E1** (`stdout`) | Metadati, Diagnostica |
| **DF-13** | **P1–P9** | Log applicativi, diagnostica JSON, errori batch (`batch-errors.log`), reminder persistenza chiave | **P2, P5, P8** | **E1** (`stderr`), **DS8** (`$BASH4LLM_LOG`), **DS4** (`batch-errors.log`) | Diagnostica |
| **DF-14** | **E4**, **E1** | Sorgente `--install-extras` → staging/verifica → `DS7`/`E5`; delega `exec bash` (`--chat`, `--gui`, `--test`) | **P9** | **DS7**, **E5** | Metadati *(install/exec)* |

---

### 3. Viste tematiche (Livello 1)

#### 3.1 Vista A — Ciclo di vita dei segreti, isolamenti e canali di esposizione `[FACT]`

**Dati trattati:** **Credenziali** (primario), **Contenuti utente**, **Metadati**, **Diagnostica**.

```mermaid
flowchart LR
  subgraph TB1["TB-1: Origine segreti"]
    E1_TTY["E1: /dev/tty (stty -echo)"]
    E2_ENV["E2: env *_API_KEY"]
    E1_JSON["E1/MS2: stdin / JSON_INPUT"]
  end

  subgraph TB3["TB-3: Moduli & Sandbox"]
    E5_VAULT["E5: openssl-helper.sh\n(vault_load_keys) [EXTRA-ONLY]"]
    E5_MOD["E5/TS2: hook / provider import /\nbuildpayload (sandbox dry-run)"]
  end

  subgraph CORE_SEC["Core: Gestione Credenziali (P3 / P7)"]
    P3_KEY["P3: ensure_api_key_for_provider\n(check _BASH4LLM_VAULT_PBKDF2)"]
    MS1["MS1: <PROV>_API_KEY (export -n)\nBASH4LLM_DECRYPTED_VAULT_JSON"]
    BLK_API["BLOCCO rc=17: api_key in JSON\nunset BASH4LLM_AUTH_TOKEN"]
    P4_SCOPE["P4: _with_scoped_provider_key_export\n(export temporaneo -> export -n)"]
    P7_CURL["P7: _exec_curl_secure\n(-H @hdr_file + _run_clean_env)"]
    TS2_HDR["TS2: curl_hdr.XXXXXX (0600)\nrimosso post-curl"]
  end

  subgraph TB4["TB-4: Rete & Canali Uscita"]
    E3["E3: API HTTPS (POST/GET)"]
    TS2_ERR["TS2: $ERRF / err.tmp / $RESP"]
    LOG_OUT["E1: stderr / DS8: BASH4LLM_LOG\nDS4: history/threads"]
  end

  E5_VAULT -->|"Credenziali [EXTRA-ONLY]"| P3_KEY
  E2_ENV -->|"Credenziali (se !REQUIRE_VAULT)"| P3_KEY
  E1_TTY -->|"Credenziali (cieco)"| P3_KEY
  E1_JSON -->|"api_key top-level"| BLK_API

  P3_KEY -->|"Credenziali"| MS1
  MS1 -->|"Credenziali (scoping)"| P4_SCOPE
  P4_SCOPE -->|"Credenziali + env temporanea"| P7_CURL
  P7_CURL -->|"Credenziali (scrittura 0600)"| TS2_HDR
  TS2_HDR -->|"Header HTTP (curl -H @file)"| E3

  P3_KEY -.->|"_strip_secret_vars / FDs 3,8 chiusi"| E5_MOD
  P7_CURL -.->|"stderr curl (su rc!=0)"| TS2_ERR
  TS2_ERR -.->|"DEBUG=1: head $RESP/$errf\n(se E3 eco/errore)"| LOG_OUT
```

##### Percorsi verificati e canali residui (nessuna assunzione ottimistica) `[FACT]`
- **Protezioni attive verificate:**
  1. `curl` non riceve mai API key in `argv` (`-H @"$hdr_file"` `0600`, rimosso subito dopo `_run_clean_env()` e anche nella trap di uscita su `EXIT`/`INT`/`TERM` perfino se `DEBUG_PRESERVE=1`).
  2. `BASH4LLM_AUTH_TOKEN` viene azzerata all'avvio; `api_key` top-level in `stdin` JSON o `--json-input` è rifiutata con `rc=17`; `PROVIDER_API_ENV_<prov>` è validata contro `_is_protected_env_name()` (`rc=17`).
  3. `_strip_secret_vars()` azzera le variabili sensibili nelle subshell di import provider (`load_provider_module`), hook (`execute_isolated_hook`) e sandbox `dry-run` (`build_payload_from_vars`).
  4. `_run_clean_env()` filtra l'ambiente tramite allowlist chiusa, chiude FD `3` e `8` e rimuove funzioni esportate.
  5. `_redact_payload_summary()` in `DEBUG=1` redige `content` e prefissi segreti (`gsk_`, `sk-`, `hf_`, `AIza`, `Bearer`) su `model`; `print_persistence_reminder()` stampa solo `<YOUR_API_KEY>` su `stderr` senza caratteri della chiave.
- **Canali di esposizione residui verificati nel codice (da considerare in threat modeling):**
  1. **`TS2` durante la chiamata (o su `SIGKILL`):** `curl_hdr.XXXXXX` (`0600`) risiede su disco durante l'esecuzione di `curl`; un `SIGKILL` (`kill -9`) impedisce l'esecuzione sia della `rm -f` finale sia di `cleanup_run_tmp_on_exit()`.
  2. **`stderr` / `$ERRF` su errori o `DEBUG=1`:** `_b4l_provider_call_sync()` e `_b4l_provider_call_streaming()` copiano `tmp_err`/`curl_err_log` in `$ERRF`; in `DEBUG=1`, `_b4l_provider_fetch_json()` stampa `head -n 200 "$errf"` e `perform_request_once()` stampa `head -n 50 "$RESP"` (o `20` righe in `--json-diagnostics`). Se il server `E3` o `curl` includesse dati sensibili nel body d'errore o nell'errore `curl`, questi raggiungerebbero `stderr` / `$ERRF`.
  3. **Segreti inseriti dall'utente nei contenuti (`CONTENT` / `ARGS`):** eventuali segreti messi dall'utente nel prompt o nei file `-f` transitano in `PAYLOAD` (`TS2`), nei messaggi thread `DS4` (`threads/*.ndjson`), nei primi 35 caratteri del titolo automatico `DS3`, e — se passati in `ARGS` posizionali senza parole chiave `token`/`key`/`secret` — in `meta.cmd` (troncato a 256 char da `thread_sanitize_cmd()`).
  4. **Prefisso `B4L_*` in `_run_clean_env()`:** `B4L_*` è nell'allowlist di `_run_clean_env()` (mentre `_B4L_RT_CTX` inizia con `_B4L_`, quindi viene esclusa). Variabili personalizzate chiamate `B4L_*` attraversano i sottoprocessi puliti.
  5. **Funzioni provider fidate a runtime:** durante `call_api_<p>`/`refresh_models_<p>`/`validate_key_<p>`, il modulo provider già caricato opera nel processo Core con `_with_scoped_provider_key_export` attivo (necessario per autenticare le chiamate HTTP).
  6. **`DEBUG=1` con `model` atipico:** `_redact_payload_summary()` non redige un valore `model` entro 128 caratteri `[a-zA-Z0-9._/:+@=-]` privo dei 5 prefissi noti.

---

#### 3.2 Vista B — Moduli esterni: installazione, verifica, caricamento e deleghe `exec` `[FACT]`

**Dati trattati:** **Metadati** (`manifest.sha256`, `.sig`, `.pub`), moduli eseguibili/sourced (`E5`), parametri di runtime (`MS1`–`MS3`). I quattro percorsi effettivi sono rappresentati separatamente:

```mermaid
flowchart TB
  subgraph PATH1["1. Installazione (--install-extras)"]
    E4_SRC["E4: SRC_DIR"] -->|"find no-symlink/ctrl"| STG_IE["TS2: .extras-stage.XXXXXX\n(in dirname DEST)"]
    STG_IE -->|"Ed25519 + SHA-256 +\nclosed allowlist"| CHM_IE["chmod 700/600 +\nswap .extras-bak"]
    CHM_IE -->|"Successo"| DS7_NEW["DS7 + E5 aggiornati"]
    CHM_IE -.->|"Errore/Tamper (rc=17)"| RB_IE["Rollback backup + abort"]
  end

  subgraph PATH2["2. Caricamento in-process con staging"]
    E5_MOD["E5: openssl-helper / session-engine /\nprovider / hook / completion / man"] -->|"validate_path_security\n+_safe_copy_regular_file"| TS2_STG["TS2: .staged.* + .mf-snap.*"]
    TS2_STG -->|"verify_module_integrity\n(vendor: Ed25519+SHA-256;\nlocal: path only)"| BASH_N["bash -n\n(solo moduli .sh; omesso per hook e manuali .txt)"]
    BASH_N -->|"provider: comm whitelist\nhook: parser 3 chiavi\nvault/sess/comp: source\nman: less/cat"| CORE_RUN["Core attivo (MS2/MS3)"]
    TS2_STG -.->|"Assente / BASH4LLM_VAULT_ENABLED=0\n/ BASH4LLM_SESSION_ENGINE=off"| FB["Fallback Core o skip\n(rc=15 per --man* assente)"]
    TS2_STG -.->|"Tamper/Symlink/PBKDF2=0"| ERR17_2["Fail-closed rc=17"]
  end

  subgraph PATH3["3. Delega exec (--chat / --gui / --test)"]
    E5_EXEC["E5: tui-repl.sh / gui-py.sh /\nrun-all-tests.sh"] -->|"verify_module_integrity\nIN-PLACE (no staging)"| EXEC_B["exec bash (TB-5)"]
    E5_EXEC -.->|"File assente"| ERR15_3["Errore rc=15"]
    E5_EXEC -.->|"Symlink/Integrità fallita"| ERR17_3["Fail-closed rc=17"]
  end

  subgraph PATH4["4. Letture documentali/template senza firma"]
    R_DOCS["DS7: help.txt / core-notes.sh\nDS6: templates/"] -->|"help & templates: validate_path_security\ncore-notes: awk non-exec"| CORE_DOC["Output/Testo o fallback\n(help/check-config assente: rc=0; explain: rc=1; sec: rc=17)"]
  end
```

*Note chiave sui percorsi:*
- **Installazione vs runtime:** `--install-extras` richiede destinazione strettamente dentro `BASH4LLM_DIR` (Policy 5A); a runtime `BASH4LLM_EXTRAS_DIR` può risiedere anche altrove in sola lettura.
- **Disallineamento `openssl-helper.sh` al boot:** se presente con `BASH4LLM_VAULT_ENABLED=1` e non allineato al manifest, blocca con `rc=17` prima del parsing CLI (`--version`/`--diagnostics`/`--check-config` inclusi; aggirabile in ispezione con `BASH4LLM_VAULT_ENABLED=0`).
- **Session Engine:** se assente o `off`, il Core usa `thread_read_window()`/`thread_append()`; se chiamato a runtime e restituisce `rc=17`, il Core **non** fa fallback e abortisce (`rc=17`).
- **Provider implicito:** `--provider <p>` controlla prima `vendor`, poi `local`, poi `builtin` (`rc=17` se `<p>` non esiste; `builtin:<p>` con `<p> != groq` esce subito `rc=1`).

---

#### 3.3 Vista C — Pipeline Richiesta / Risposta (Sync, Stream A, Stream B, Batch, `dry-run`) `[FACT]`

**Dati trattati:** **Contenuti utente**, **Risposte**, **Metadati**, **Credenziali** (tramite `_exec_curl_secure`), **Diagnostica**, **Storico**.

```mermaid
flowchart TB
  START["P6/P9: Controlli anti-conflitto (rc=15)\n+ assemble_content (E1/E4/DS6)"] --> ROUTE{"--batch ?"}

  ROUTE -->|"Sì (E4: BATCH_FILE)"| B_LOOP["P9: Loop per riga (reset stato + thread window DS4)\nbuild_payload_from_vars (live o sandbox dr_bp)"]
  B_LOOP -->|"--stream"| ST_CHK
  B_LOOP -->|"Sync"| SYNC_P
  B_LOOP -.->|"errore item (!=130)"| B_ERR["P5: DS4 batch-errors.log\n+ _batch_exit_rank"]

  ROUTE -->|"No (Richiesta singola)"| S_TH["Thread window (se THREAD_ID): DS4/E5 -> TS2"]
  S_TH --> BP{"DRY_RUN=1 ?"}
  BP -->|"Sì"| DR_SB["P6: TS2 dr_bp.XXXXXX sandbox\n(no *vault*/*.enc/*.dat)"]
  BP -->|"No"| LIVE_P["P6: TS2 payload.json -> .b64"]
  DR_SB --> DISP{"--stream ?"}
  LIVE_P --> DISP

  DISP -->|"No: Sync"| SYNC_P["P7: pre-hook -> TS1 rate-limit -> lock\n_exec_curl_secure -> E3 (retry MAX_RETRIES)\nextract_text -> _validate_response_syntax_file\npost-hook -> P8 finalize_and_output"]
  DISP -->|"Sì"| ST_CHK{"--validate-sml o\n--validate-regex ?"}

  ST_CHK -->|"No: Mode A"| ST_A["P7: lock + TS1 rate-limit -> _exec_curl_secure (E3)\nAWK tee raw <= 20 MiB (TS2 resp.raw; rc=15 se oltre)\njq realtime (+ _sanitize_ecma48_utf8 se attivo)\n-> E1 stdout -> check HTTP/SSE -> RESP + DS3"]
  ST_CHK -->|"Sì: Mode B\n(no --dry-run; head/ghead -c, else rc=15)"| ST_B["P7: lock + TS1 rate-limit -> _exec_curl_secure (E3)\njq E/C + AWK demux (err_flag)\nhead/ghead -c (10 MiB+1) -> TS2 stream_buf\ncheck <= 10 MiB + HTTP 2xx + !err_flag + _validate_sml/regex\n-> OK: RESP + E1 stdout + DS3 (KO: rc=13/15/16, 0 output)"]

  SYNC_P -->|"rc=0 (singolo o batch)"| SAVE_T["P5: _save_thread_turn\n(DS4 + DS3; saltato in DRY_RUN e su errore)"]
  ST_A -->|"rc=0 (singolo o batch)"| SAVE_T
  ST_B -->|"rc=0 (singolo o batch)"| SAVE_T

  SYNC_P -->|"P8: text/raw > THRESHOLD o --save/--out"| SAVE_OUT["DS4 *-b4l-output-*.txt\no E4 --out (tmp_save in dest_dir)"]
```

*Peculiarità verificate sul sorgente:*
- **Hook solo in Sync:** `execute_isolated_hook()` gira solo dentro `perform_request_once()`, mai in `call_api_streaming()`.
- **Mode B bufferizzato:** a differenza di Mode A (che invia i token in tempo reale a `stdout`), Mode B non stampa alcun byte su `stdout` finché l'intero stream (`<= 10 MiB`) non ha superato status HTTP `2xx`, `!err_flag`, `_sanitize_ecma48_utf8` (se attivo) e `_validate_response_syntax_file()`.
- **Errori Batch vs Sync:** in Batch gli errori di un singolo item vengono registrati in `DS4` (`batch-errors.log`) e non bloccano le righe successive (salvo `INT`/`130`); in Sync un errore di `perform_request_once()` esce direttamente senza chiamare `_save_thread_turn()`.

---

#### 3.4 Vista D — Ciclo di vita Thread, Cache, Storico & Lock `[FACT]`

**Dati trattati:** **Storico**, **Contenuti utente**, **Risposte**, **Metadati**, **Diagnostica** (`batch-errors.log`).

```mermaid
flowchart LR
  TID["E1/E2: THREAD_ID"] -->|"thread_validate_id\n+ anonymize_thread_id (SHA-256 only)"| STID["MS2: SAFE_THREAD_ID\n(rc=17 se no SHA-256)"]

  STID -->|"--init-thread / --rename / --delete"| CRUD["P5: CRUD thread\n(HISTORY_LOCK + concurrency.lock)"]
  STID -->|"Richiesta attiva"| LOCK_T["acquire_thread_lock\n(flock FD 8 o .concurrency.lockdir)"]

  LOCK_T --> SE_CHK{"E5 session-engine\nattivo ?"}
  SE_CHK -->|"Sì"| E5_SE["E5: session-engine.sh\n(rc=17 -> abort; altro -> fallback)"]
  SE_CHK -->|"No / fallback"| TRW["P5: thread_read_window\n(tail -n + jq -s -R resiliente)"]

  TRW <-->|"lock .ndjson.lock"| DS4_TH["DS4: threads/<tid>.ndjson"]
  TRW -->|"scrive"| TS2_MSG["TS2: thread-<tid>-messages.json"]
  TRW -->|"aggiorna"| DS3_TH["DS3: ui_state/threads/<tid>.json"]

  APP["P5: thread_append / _save_thread_turn\n(solo rc=0 e DRY_RUN=0)"] -->|"dedup atomic mkdir"| TS2_DED["TS2: thread-msg-<id>.lockdir"]
  APP -->|"append sotto lock"| DS4_TH
  APP -->|"upsert meta + index.json"| DS3_TH

  STID <-->|"thread_cache_get / set / invalidate\n(API P5; nel Core: invalidate su delete)"| DS5_C["DS5: config/thread_cache/\n(TTL 300s; fallback b64<=112)"]
  P8_SAVE["P8/P5: save_to_history"] -->|"HISTORY_LOCK + rotate_history"| DS4_OUT["DS4: *-b4l-output-*.txt\n+ DS3 last_history.json"]
```

---

*Nota su `DS5`:* `thread_cache_get()` e `thread_cache_set()` sono primitive di libreria fornite da `P5` e disponibili agli script/caller che caricano il Core; nel flusso interno del Core, `thread_read_window()` e `thread_append()` non popolano né leggono `DS5`, mentre `thread_delete_core()` chiama `thread_cache_invalidate()`.

---

#### 3.5 Vista E — Logging, Diagnostica & Documentazione `[FACT]`

**Dati trattati:** **Diagnostica**, **Metadati**.

```mermaid
flowchart TB
  EV["P1..P9: eventi log_* / dbg"] -->|"JSON_DIAGNOSTICS=1"| JDIAG["P2: emit_json_diagnostics -> E1 stderr"]
  EV -->|"JSON_DIAGNOSTICS=0"| TDIAG["P2: testo formattato -> E1 stderr\n(filtrato da DEBUG/QUIET)"]
  EV -->|"se BASH4LLM_LOG non vuota"| LAPP["P2: _log_append\n(no symlink, strip ctrl -> DS8)"]

  CLI_D["E1: --show-config / --diagnostics /\n--check-config / --explain-error"] -->|"--show-config"| SC["P4+P2: dump MS2 -> E1 stdout"]
  CLI_D -->|"--diagnostics"| DG["P2: percorsi + DS7 manifest count +\nE5 diagnose_tls_connection(E3) -> E1 stdout"]
  CLI_D -->|"--check-config"| CC["P1: validate_path_security(DS1 config)\n+ DS7 core-notes.sh AWK -> E1 stdout/stderr"]
  CLI_D -->|"--explain-error"| EE["P1: DS7 core-notes.sh AWK -> E1 stdout/stderr"]

  CLI_M["E1: -h/--help | --man / --man-it"] -->|"-h/--help"| HLP["P1: validate_path_security(DS7 help.txt)\n-> sed color / cat -> E1 stdout"]
  CLI_M -->|"--man / --man-it"| MAN["P1: _safe_copy -> TS2 .staged.man\n-> verify_module_integrity ->\nenv LESSSECURE=1 less / cat -> E1 stdout"]
```

---

### 4. Matrice Lettori / Scrittori (`Data Store × Processo` e `Stato volatile × Processo`) `[FACT]`

**Legenda operazioni:**
- **`R`** = Lettura (inclusa verifica integrità/contenuto)
- **`W`** = Scrittura / aggiornamento in-place o append
- **`R/W`** = Lettura e scrittura nello stesso processo
- **`C/D`** = Creazione e/o eliminazione fisica di file o directory
- **`—`** = Nessun accesso diretto dal processo Core *(le chiamate interne di `E5` sono `[EXTRA-ONLY]` / `[NOT_VERIFIABLE]`)*

#### 4.1 Matrice Archivi su Disco (`DS1`–`DS8`, `TS1`–`TS2`) × Processi (`P1`–`P9`)

| Store (Disco) | P1 Boot/CLI | P2 Log/Diag | P3 Sicurezza | P4 Provider/Cfg | P5 Thread/Hist | P6 Input/Payload | P7 HTTP/Hook | P8 San/Out | P9 Batch/Inst/`exec` |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **DS1** `config/` *(config, provider, url, model)* | `C/D, R` | — | `R` *(meta/path)* | `R/W` | — | `R` *(copia `dry-run`)* | — | — | `W` *(`--set-default`)* |
| **DS2** `models/` *(`<prov>.txt`, `models.txt`)* | `C/D` | — | `R` *(meta/path)* | `C/D, R/W` | — | `R` *(copia `dry-run`)* | — | — | — |
| **DS3** `config/ui_state/` *(telemetria, meta thread)* | — | — | `R` *(meta/path)* | `W` | `C/D, R/W` | — | `W` | `R/W` | `W` *(via P5)* |
| **DS4** `history/` *(`*-b4l-output-*`, `batch-errors`, `threads/`)* | `C/D` | — | `R` *(meta/path)* | — | `C/D, R/W` | — | — | `W` *(via P5)* | `C/D, W` *(via P5)* |
| **DS5** `config/thread_cache/` *(cache TTL)* | — | — | `R` *(meta/path)* | — | `C/D, R/W` | — | — | — | — |
| **DS6** `templates/` *(template utente)* | `C/D` | — | `R` *(meta/path)* | — | — | `R` | — | — | — |
| **DS7** `extras/` *(manifest, `.sig`, `.pub`, `docs/`)* | `C/D, R` | `R` | `R` | — | — | — | — | — | `C/D, R/W` *(`--install-extras`)* |
| **DS8** `$BASH4LLM_LOG` *(log file opzionale)* | — | `C, W` | `R` *(meta/path)* | — | — | — | — | — | — |
| **TS1** `tmp/rates/` *(rate-limit 30 s)* | `C/D` | — | `C/D, R/W` | — | — | — | — | — | — |
| **TS2** `RUN_TMPDIR` + staging + `.extras-stage/bak` | `C/D, R/W` | — | `C/D, R/W` | `C/D, R/W` | `C/D, R/W` | `C/D, R/W` | `C/D, R/W` | `C/D, R/W` | `C/D` |

#### 4.2 Matrice Stato Volatile in RAM (`MS1`–`MS3`) × Processi (`P1`–`P9`)

| Stato RAM | P1 Boot/CLI | P2 Log/Diag | P3 Sicurezza | P4 Provider/Cfg | P5 Thread/Hist | P6 Input/Payload | P7 HTTP/Hook | P8 San/Out | P9 Batch/Inst/`exec` |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **MS1** Credenziali & contesto Vault | `C/D, R/W` *(unset + `source`)* | — | `C/D, R/W` | `R` *(scoped export)* | — | — | `R` *(key lookup)* | — | — |
| **MS2** Stato config, richiesta & cache | `R/W` | `R` | `R/W` *(`SAFE_THREAD_ID`)* | `R/W` | `R` | `R/W` | `R/W` | `R` | `R/W` |
| **MS3** Stato transazione, hook & diag. | `R/W` | `R` | `R/W` | `W` *(`_B4L_LAST_HTTP_CODE`)* | — | — | `R/W` | `R/W` | `C/D, R/W` |

*Nota sulle celle `P3 R (meta/path)` nella Matrice 4.1:* indicano controlli di metadati inode/percorso (`lstat`, verifica symlink e permessi tramite `_verify_path_no_symlinks()` o `validate_path_security()`), non la lettura dei contenuti applicativi di quei file.

---

### 5. Come usare questo documento

Questo documento è progettato come **mappa interrogabile del Core `v2.9.0.0`** da consultare per vista tematica o matrice, evitando di dover leggere l'intero script.

| Obiettivo / Contesto | Cosa consultare | Cosa permette di ottenere |
| :--- | :--- | :--- |
| **Capire rapidamente come funziona `bash4llm`** | **§ 2 (Livello 0)** → poi **Vista C** (richieste) e **Vista D** (thread/storico) | Visione end-to-end di ingressi, elaborazione e uscite; per i dettagli di implementazione e i marker esatti di riga nel codice si prosegue su `bash4llm-arch-spec.md`. |
| **Audit di sicurezza e Threat Modeling (es. STRIDE)** | **§ 1.5 (`TB-1..TB-5`)** → **Vista A** + **Vista B** + **Matrice 4.2 (`MS1`)** | Traccia dove entrano credenziali e input non fidati (`TB-1`, `TB-2`), quali blocchi vengono applicati (`rc=17`), dove restano canali residui (`curl_hdr.*`, `DEBUG=1`, `B4L_*`, verifiche *in-place* su `exec`) e quali processi (`P1`, `P3`, `P4`, `P7`) toccano `MS1`. |
| **Change Impact Analysis prima di una modifica** | **§ 1.2–1.3** → **Matrici 4.1 / 4.2** → vista tematica corrispondente | Individuando lo store (`DS*`, `TS*`) o lo stato (`MS*`) da cambiare, la riga della matrice mostra tutti i processi (`P1..P9`) che leggono (`R`), scrivono (`W`, `R/W`) o creano/eliminano (`C/D`) quella risorsa. Esempi: cambiare `ui_state` (`DS3`) impatta `P4`, `P5`, `P7`, `P8`, `P9`; cambiare i thread (`DS4`) impatta `P1`, `P5`, `P8`, `P9` e `E5`. |
| **Diagnosi guasti ed errori (`rc=13`, `15`, `16`, `17`)** | **Vista B** (moduli/boot/permessi), **Vista C** (HTTP/streaming/SML), **Vista D** (lock/thread), **Vista E** (log/diagnostica) | Permette di risalire dal codice di uscita o dal file temporaneo coinvolto (`TS2`) allo stadio esatto in cui il flusso si è interrotto (es. fallback di `P5`/`E5`, fallimento Mode B prima dell'output su `stdout`, mismatch `DS7`). |
| **Analisi d'integrazione per moduli opzionali (`extras/` / `local-extras/`)** | **§ 1.1 (`E5`)**, **Vista B**, **Vista D (`E5`)** e colonna `E5` in **§ 2** | Isola i soli punti di contatto tra il Core e gli extras esterni (staging, whitelist `comm`, parser hook a 3 chiavi, `session-engine`, `openssl-helper`, deleghe `exec`), integrando i contratti tabellari di `bash4llm-arch-spec.md`. |

---
