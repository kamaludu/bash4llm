[![Logo 320](docs/img/bash4llm320.png "Logo bash4llm")](README.md)

# Changelog

## [Unreleased]

## [2.9.0] – 2026‑12‑28 - RELEASE NOTES
### Added
 * **Ricollocazione strumento manifest (`tools/generate-manifest.sh`)**: Spostato lo script di generazione e firma fuori dal bundle runtime `extras/` in `tools/`, rendendo `extras/` direttamente installabile 1:1 con `./bash4llm --install-extras ./extras` senza passaggi di staging manuali.
 * **Protezione checkout multipiattaforma (`.gitattributes`)**: Normalizzazione fine riga `eol=lf` per script e metadati e preservazione binaria (`*.sig binary`) per firme crittografiche.
### Added
 * **Documentazione Offline Verificata Ed25519 (`--man`, `--man-it`)**: Aggiunte le opzioni CLI per consultare i manuali utente (`extras/docs/manual-en.txt` e `extras/docs/manual-it.txt`), verificati tramite copia di staging, firma Ed25519 e SHA-256 (`_display_manual_cli`), con paginazione sicura (`less` con `LESSSECURE=1` in `_run_clean_env` su TTY o fallback a `cat`, fallimento esplicito `rc=15` se assente).
 * **Architettura WebApp GUI (`extras/gui-py/`)**: Nuova interfaccia grafica locale per browser (`--gui`, `--webapp`) in Python >= 3.10 (FastAPI + Uvicorn) e frontend HTML5/CSS/Vanilla JS (zero CDN, zero `innerHTML`). Implementa streaming SSE, CSP restrittiva (`default-src 'none'`), `nosniff`, `DENY`, `no-referrer`, `Cache-Control: no-store`, validazione Host/Origin/`Sec-Fetch-Site`/CSRF, upload confinati in `gui_uploads/` (cap 10 MiB, validazione UTF-8/C0/C1/Bidi, `O_EXCL|O_NOFOLLOW`), protezione option-injection CLI, IPC `B4LV2` verso il Core verificato Ed25519 e arresto automatico per inattività dopo 30 minuti (1800 s).
 * **Nuovo Provider OpenRouter (`openrouter.sh`)**: Aggiunto modulo provider vendor per OpenRouter (`--provider openrouter` / `--provider vendor:openrouter`) con supporto a chat sync e streaming SSE.
 * **11 Helper Condivisi Core `P-NEUTRAL`**: Esportazione e blocco `readonly -f` degli helper `_b4l_provider_*` per standardizzare costruzione payload OpenAI, raccolta messaggi multi-sorgente con `jq --rawfile`, chiamate sync/streaming, fetch catalogo, salvataggio modelli sotto `MODELS_LOCK`, validazione chiavi e auto-selezione modello.
 * **File URL Dedicati per Provider (`config/provider-url.<prov>`)**: Persistenza atomica dell'URL endpoint specifico per ciascun provider, validato tramite `_validate_provider_url` (HTTPS obbligatorio; HTTP consentito solo su loopback con `BASH4LLM_ALLOW_INSECURE_LOOPBACK=1`).
 * **Nuova Modalità Streaming Mode B con Validazione Bounded**: Aggiunto buffer contingentato (10 MiB) per streaming SSE con validazione sintattica/semantica (`--validate-sml` e `--validate-regex`), controllato da `head`/`ghead -c` (Mode A raw tee limitato a 20 MiB).
 * **Esecuzione Batch Resiliente e Ranking Codici d'Uscita (`_batch_exit_rank`)**: Introduzione della gerarchia deterministica dei codici di uscita in modalità `--batch` ($17 > 15 > 10 > 11 > 16 > 12 > 13 > 14 > 0$) e tracciamento strutturato dei fallimenti atomici nel log di audit `history/batch-errors.log`.
 * **Sandboxing Isolato per `--dry-run`**: Esecuzione simulata di `buildpayload_<provider>` all'interno di una sandbox temporanea effimera ripulita da qualsiasi chiave o file cifrato (`*vault*`, `*.enc`, `*.dat`, `*.key`), con verifica del perimetro e confinamento del file `$PAYLOAD`.
### Changed
 * **Invarianti di Non-Interferenza CLI (Anti-Conflict Gates)**: Introdotti controlli di mutua esclusione immediati *fail-closed* (`rc=15`) che impediscono combinazioni incoerenti: `--stream` con `--json`/`--pretty`; `--json-input` con `--thread` o con `--batch`; `--dry-run` con validatori sintattici, comandi persistenti o `--vault`.
 * **Evoluzione Vault a `B4LV2` Encrypt-then-MAC**: Riprogettato il Key Vault OpenSSL (`extras/security/openssl-helper.sh`) con cifratura simmetrica AES-256-CBC e KDF `pbkdf2-sha512` a 220.000 iterazioni per `keys.enc` e `keys.rec`, archivio `keys.dat` protetto da chiavi separate derivate via RFC 2104 HMAC-SHA256 e verifica MAC a lunghezza costante prima di decifrare (`enc -d`). Passphrase passata via `-pass fd:3` (zero `env:`/`argv`), arresto fail-closed (`rc=17`) in assenza di PBKDF2 e rimozione di qualsiasi fallback PRNG debole.
 * **Zero-Eval Integrale nel Core (`_restore_trap_no_eval`)**: Rimosso anche l'ultimo costrutto `eval` residuo per il ripristino delle trap dei segnali, rendendo il Core 100% Zero-Eval.
 * **Firma Ed25519 Obbligatoria per Moduli Vendor**: Rimossa la variabile opzionale `BASH4LLM_REQUIRE_MANIFEST_SIG`; la presenza e validità della firma Ed25519 (`manifest.sha256.sig` con `official-ed25519.pub`) e il controllo SHA-256 con closed allowlist sono ora sempre vincolanti e fail-closed (`rc=17`) sia per `--install-extras` che per il caricamento a runtime.
 * **Hardening Filesystem (`validate_path_security`)**: Aggiunto controllo obbligatorio `nlink == 1` su file regolari (rifiuto di hardlink per prevenire evasioni anti-tamper), divieto di directory gestite su filesystem WSL 2 Tier-2 (`drvfs`/`9p`/`virtiofs`, consentito solo Tier-1 `ext4`/`tmpfs`), rifiuto percorsi UNC `//` su Cygwin e non onoranza di `BASH4LLM_IGNORE_SEC_CHECKS`.
 * **Rimozione Fallback Deboli su Thread Anonymization**: Rimosso il fallback legacy MD5 in `anonymize_thread_id`: la conversione dei thread ID avviene esclusivamente tramite SHA-256, con previa validazione sintattica dell'identificativo (`thread_validate_id`).
 * **Rimozione Flag di Test Legacy e Gatekeeper `extras/test/` (`--run-all-test`/`--run-all-tests`)**: Eliminati i vecchi flag CLI e il gatekeeper verso `extras/test/run-all-tests.sh`; `--test` resta un segnaposto neutro riservato a uso futuro (`rc=15`), mentre i test automatici del repository risiedono in `tests/` (`smoke.sh`, `regression_tests.sh`).
 * **Estensione Guardie Read-Only (`_lock_security_guards`)**: Esteso `readonly -f` a 54 funzioni critiche e bloccate le variabili `BASH4LLM_STAT_BIN`, `BASH4LLM_STAT_DIALECT` e `BASH4LLM_HEAD_C_BIN`.
 * **Sanificazione Ambiente e Rimozione Token all'Avvio**: `BASH4LLM_AUTH_TOKEN` viene eliminata con `unset` all'avvio del Core e non consente più il bypass del rate limiter locale.
 * **Allineamento Complessivo Opzioni CLI**: Riorganizzato il parser CLI su 70 opzioni/alias base e 3 forme `=val` (`--print-model-file=<p>`, `--install-extras=<dir>`, `--install-extra=<dir>`).
### Fixed
 * Risolta la vulnerabilità di esposizione delle credenziali in `_exec_curl_secure`: eliminato il passaggio su `/dev/fd/3` in favore di file temporaneo privato `0600` (`-H @"$hdr_file"`) gestito e rimosso immediatamente all'interno di `_run_clean_env` (che chiude FD 3 e 8).
 * Risolto il rischio di injection da argomenti posizionali: il Core non interpreta mai argomenti CLI posizionali come percorsi di file (obbligatorio l'uso di `-f`).
 * Risolto il rischio di bypass delle trap in `lock_exec` e `read_secure_input` tramite ripristino sicuro no-eval delle trap genitrici.
 * Risolti i deadlock e memory leak nelle sessioni lunghe del session engine tramite deduplicazione crittografica e rotazione segmenti NDJSON.

## [2.8.5] – 2026‑08‑07 - RELEASE NOTES
### Added
 * **Firma Crittografica Ed25519 del Manifesto (`_verify_manifest_signature`)**: Convalida nativa della firma d'autore su `extras/manifest.sha256.sig` tramite la chiave pubblica `official-ed25519.pub` (gestita via OpenSSL o `ssh-keygen`), con supporto alla variabile di policy `BASH4LLM_REQUIRE_MANIFEST_SIG`.
 * **Isolamento Anti-TOCTOU tramite Staging Copy**: Copia temporanea isolata in `$RUN_TMPDIR` (permessi `0600`) per l'analisi sintattica e la verifica di integrità dei moduli esterni prima dell'importazione.
 * **Anonimizzazione Crittografica PII degli ID Thread (`anonymize_thread_id`)**: Hashing SHA-256/MD5 degli identificatori di conversazione (`SAFE_THREAD_ID`) per impedire la scrittura di dati personali o percorsi riservati nei log, file NDJSON e lock.
 * **Estensioni Deterministiche**: Validazione sintattica della risposta (`--validate-sml` per SML v2.0 e `--validate-regex <expr>`), sanitizzazione ANSI zero-eval (`--sanitize`), diagnostica JSON strutturata (`--json-diagnostics`) e nuova costante d'errore canonica `13` (`BASH4LLM_ERR_PARSE`).
 * **Architettura Provider a Domini di Fiducia & Contratto API**: Supporto esplicito per i domini `builtin:`, `vendor:` e `local:` (directory `local-extras/providers/`), e verifica della versione dell'interfaccia provider (`BASH4LLM_SUPPORTED_PROVIDER_API=1` vs `BASH4LLM_PROVIDER_API_VERSION`).
 * **Comandi CLI per Gestione Thread e Ispezione Percorsi**: Nuove flag `--init-thread`, `--delete-thread <id>`, `--rename-thread <id> --title <titolo>`, opzioni di query per i percorsi canonici (`--print-config-dir`, `--print-provider-file`, `--print-model-file`) e output grezzo (`--list-providers-raw`, `--list-models-raw`).
 * **Caching locale dei Thread & Autocompletamento Shell**: Sistema di cache isolata con TTL in `config/thread_cache/` e modulo di completamento automatico per Bash (`extras/docs/bash4llm-completion.sh`).
 * **Modulo SCINTILLA Core T3 (`scintilla-t3.sh`)**: Inserita la nuova suite di test automatizzata nell'orchestratore Master (`--run-all-tests`) per la validazione delle flag deterministiche.
### Changed
 * **Filtro Whitelist sulle Funzioni Esportate dai Provider (`comm -13`)**: Restrizione del caricamento dinamico dei moduli tramite `load_provider_module` per esportare nel processo principale esclusivamente le 8 funzioni dell'interfaccia autorizzata, bloccando qualsiasi iniezione di codice.
 * **Inasprimento delle Guardie Read-Only (`_lock_security_guards`)**: Esteso il blocco `readonly -f` a 8 funzioni critiche di sicurezza, rete e filesystem (`_exec_curl_secure`, `verify_module_integrity`, `validate_path_security`, `atomic_write`, `check_local_rate_limit`, `read_secure_input`, `enforce_network_policy`, `execute_isolated_hook`).
 * **Enforcement della Policy Vault Obbligatorio (`BASH4LLM_REQUIRE_VAULT=1`)**: Inasprito il controllo delle credenziali che vieta il fallback su variabili d'ambiente in chiaro se la policy è attiva.
 * **Allineamento della Documentazione e delle Specifiche Timeless**: Aggiornamento integrale della documentazione ufficiale (`docs/bash4llm-arch-spec.md`, `README`, `INSTALL`, `SECURITY`, `PROVIDERS`, `llms.txt` e specifiche Timeless) alla versione **v2.8.5**.
### Fixed
 * Risolto il rischio di vulnerabilità TOCTOU durante l'importazione dei moduli provider eseguendo l'analisi sintattica e la verifica di integrità su una copia di staging temporanea `0600` in `$RUN_TMPDIR` e non sul file sorgente.
 * Eliminato il rischio di persistenza di dati sensibili o PII nei nomi dei file storici e lock mediante anonimizzazione SHA-256/MD5 forzata dell'identificatore del thread.
 * Rafforzata la sanificazione dei file di input in `validate_file_input`, bloccando immediatamente l'esecuzione in presenza di byte nulli (`\x00`) o caratteri di controllo binari.

## [2.8.0] – 2026‑07‑26 - RELEASE NOTES
### Added
 * **Authoritative Secure Network Engine (`_exec_curl_secure`)**: Funzione centrale di mediazione HTTP per la gestione unificata di tutte le chiamate di rete (sincrone, streaming, refresh dei modelli e validazione chiavi) per tutti i provider (Groq, Gemini, Hugging Face, Mistral).
 * **Guardie di Inizializzazione Read-Only (`_lock_security_guards`)**: Blocco in memoria delle funzioni di sicurezza, mediazione e gestione del filesystem mediante `readonly -f` al termine della fase di bootstrap del Core per prevenire qualsiasi hijacking post-inizializzazione.
 * **Integrazione Specifiche Normative Timeless**: Introduzione delle specifiche formali di architettura e test in `docs/timeless/` (`timeless-arc-spec.md` e `timeless-test-spec.md`).
 * **Interfaccia TUI REPL e Localizzazione Multilingua**: Chat interattiva da terminale (`extras/chat/tui-repl.sh`) con supporto i18n via `BASH4LLM_LANG` (`en`, `it`, `de`, `es`, `fr`).
 * **Estensione della Master Test Suite (Modulo Hardening & Security)**: Integrazione di asserzioni di test avversarie per convalidare automaticamente il blocco delle funzioni `readonly`, il comportamento fail-closed in presenza di moduli manomessi e la verifica dell'isolamento dei segreti.
### Changed
 * **Secret Redaction in `argv`**: Azzerata completamente l'esposizione delle chiavi API e dei token Bearer nei vettori d'argomento del processo (`ps aux` / `/proc/<pid>/cmdline`). Gli header di autenticazione vengono scritti esclusivamente in file temporanei isolati (`0600`) in `$RUN_TMPDIR` e passati a `curl` tramite reindirizzamento di File Descriptor (`/dev/fd/3`).
 * **Bonifica dell'Ambiente di Esecuzione all'Avvio**: Rimozione automatica all'avvio delle variabili d'ambiente ad alto rischio (`unset BASH_ENV ENV CDPATH GLOBIGNORE`) nella sezione iniziale di boot del Core.
 * **Integrità Crittografica Moduli Fail-Closed**: Trasformazione della funzione `verify_module_integrity()` in un modello strictly *fail-closed*, con blocco immediato ed errore canonico `17` (`BASH4LLM_ERR_SEC`) qualora il calcolo dell'hash SHA-256 fallisca o differisca dal manifesto `extras/manifest.sha256`.
 * **Migrazione dei Provider Secondari (`gemini.sh`, `huggingface.sh`, `mistral.sh`)**: Refactoring completo delle chiamate HTTP dei provider opzionali sulla funzione centrale `_exec_curl_secure()`. Per Gemini e Hugging Face, le chiavi API sono state completamente rimosse dai parametri dell'URL (`?key=...`).
 * **Allineamento della Documentazione e dell'Indice LLM**: Aggiornamento integrale della documentazione ufficiale (`README`, `SECURITY`, `INSTALL`, `llms.txt`, `manual-it.txt`, `manual-en.txt` e `core-notes.sh`) alla versione **v2.8.0** in conformità con l'**Architecture Specification (Edition 2026.1)**.
### Fixed
 * Eliminato il secret leak delle chiavi API negli argomenti del comando `curl` durante l'esecuzione di `refresh_models_groq()`, `validate_key_groq()`, `refresh_models_gemini()` e `validate_key_gemini()`.
 * Risolta la vulnerabilità *fail-open* in `verify_module_integrity()` che consentiva l'esecuzione dei moduli qualora il calcolo dell'hash SHA-256 restituisse una stringa vuota.

## [2.7.0] – 2026‑07‑24 - RELEASE NOTES
### Added
 * Nuova opzione CLI `--run-all-tests` (e alias `--run-all-test`) per l'esecuzione automatizzata e verificata della suite di test unificata con controllo preventivo d'integrità crittografica SHA-256.
 * Algoritmo di rilevamento dinamico della concorrenza (`detect_safe_concurrency`) nel Modulo 7 della suite di test per adattare automaticamente il numero di worker paralleli alla piattaforma in uso (`10` su Termux/Android e Cygwin, `20` su WSL, fino a `50` su Linux/macOS multi-core), con supporto all'override manuale tramite `BASH4LLM_TEST_CONCURRENCY`.
 * Report diagnostico dettagliato per test falliti (`DETAILED FAILURE DIAGNOSTICS`) e test saltati (`SKIPPED TESTS DIAGNOSTICS`) con motivazioni, codici di stato attesi/ricevuti e suggerimenti operativi di mitigazione.
 * Chiusura visiva della suite di test con cornice e banner finale `===` perfettamente coordinato all'intestazione.
### Changed
 * Riprogettata l'inizializzazione dei colori ANSI nella suite di test (`run-all-tests.sh`) tramite la funzione `init_colors`, allineando la palette crollata ai colori **Bold** ufficiali di `Bash4LLM⁺` (`C_BGREEN`, `C_BRED`, `C_BYELLOW`, `C_BCYAN`) e garantendo il ripristino delle variabili cromatiche prima del sommario finale.
 * Inoltro e propagazione trasparente delle flag di contesto `--no-color` e `--dry-run` dal wrapper `bash4llm` alla suite di test durante l'invocazione via CLI.
 * Inasprimento dei permessi applicati dall'installer `--install-extras` secondo il principio del minimo privilegio (directory `700`, file di dati `600`, binari ed entrypoint CLI `700`).
### Fixed
 * Risolto il bug di risoluzione del percorso del binario eseguibile (`TARGET_BIN`) in `run-all-tests.sh` quando invocato dalla collocazione installata canonica `bash4llm.d/extras/test/`.
 * Corretto l'errore di sintassi e l'inversione degli argomenti nel comando `printf` dell'intestazione del Modulo 7 (`printf: : invalid number`).
 * Eliminati i crash improvvisi con `Signal 9 (SIGKILL)` generati dal Phantom Process Killer / OOM Killer di Android/Termux durante i test di stress sui file di lock concorrenti.
 * Risolto l'azzeramento involontario delle variabili di colore causato dal caricamento in memoria (`. ./bash4llm >/dev/null 2>&1`) effettuato con output reindirizzato.

## [2.6.0] – 2026‑07‑22 - RELEASE NOTES
### Added
 * Verifica dell'integrità crittografica dei moduli (`verify_module_integrity`) tramite file manifesto SHA-256 (`extras/manifest.sha256`) per tutti i provider esterni, estensioni ed hook.
 * Anonimizzazione automatica PII dei Thread ID (`anonymize_thread_id`) tramite hashing SHA-256 (`SAFE_THREAD_ID`), impedendo la scrittura di dati personali (es. email o nomi utente) in chiaro sul filesystem (.ndjson, .json, lock e rate-limit).
 * Motore locale di rate-limiting a finestra scorrevole su base 30s (`check_local_rate_limit`) per prevenire richieste eccessive o attacchi DOS per thread (`BASH4LLM_RATE_LIMIT`), con supporto per token di autorizzazione di bypass (`BASH4LLM_AUTH_TOKEN`).
 * Esecuzione isolata degli hook pre/post esecuzione (`execute_isolated_hook`) in subshell pulite con stripping delle chiavi API in memoria e parsing Zero-Eval delle variabili dinamiche (`FALLBACK_PAYLOAD`).
 * Nuovi comandi CLI per la gestione completa dei thread: `--delete-thread <id>` (rimozione atomica con purga di log e indici), `--rename-thread <id> --title <testo>` (rinomina del titolo utente) e `--init-thread` (pre-registrazione della struttura senza chiamate di rete).
 * Nuove opzioni CLI per la query immediata dei percorsi di sistema canonici: `--print-config-dir`, `--print-provider-file` e `--print-model-file <provider>`.
 * Supporto al sblocco della sessione Vault in memoria RAM tramite sourcing (`. ./bash4llm`) gestito dal token di contesto `_B4L_RT_CTX`.
 * Isolamento strutturale delle directory di runtime e di sincronizzazione con la creazione della cartella dedicata `bash4llm.d/var/run/locks/` (permessi 700).
### Changed
 * Riprogettata la funzione `read_secure_input` per supportare un comportamento duale: nasconde l'input via TTY (`stty -echo`) in modalità interattiva (`[ -t 0 ]`) e legge direttamente dallo `stdin` in caso di esecuzione automatizzata via pipe (`! [ -t 0 ]`), azzerando i blocchi di processo.
 * Spostata la collocazione dei file di blocco (`models.lock`, `tmp.lock`) dalla cartella temporanea alla directory isolata di runtime `var/run/locks/`.
 * Aggiornato il linter statico della configurazione (`--check-config`) e la spiegazione degli errori (`--explain-error`) per supportare le nuove variabili canoniche e la costante `BASH4LLM_ERR_SEC` (17).
### Fixed
 * Risolto un deadlock d'I/O (hang indefinito) durante l'inizializzazione non interattiva del Vault e l'invio di password o segreti via pipe (`printf | vault_init`).
 * Eliminata una vulnerabilità nel runner degli hook che eseguiva gli script di estensione senza verificare preventivamente la corrispondenza dell'hash SHA-256 contro il file manifesto.
 * Rafforzata la validazione dei file di input in `validate_file_input` per escludere universalmente byte nulli (`\x00`) e caratteri di controllo non stampabili prima di qualsiasi valutazione di comando.

## [2.5.0] – 2026‑07‑18 - RELEASE NOTES
### Added
 * Estensione Security Vault (openssl-helper.sh) per la gestione e cifratura at-rest delle chiavi API (AES-256-CBC, PBKDF2 con 100.000 iterazioni), supporto al token di sessione in memoria _B4L_RT_CTX e distruzione fisica anti-forensic dei dati tramite shred/dd.
 * Estensione Session Engine (session-engine.sh) con segmentazione automatica dei log NDJSON al superamento di 1MB, compressione nativa gzip dei segmenti obsoleti e algoritmo di calcolo della finestra dinamico basato su byte-budget (modalità N=0).
 * Meccanismo di caching associativo in-process (BASH4LLM_MODEL_CACHE) per la normalizzazione dei modelli, azzerando l'overhead di fork causato dall'apertura di sotto-shell ricorsive.
 * Rilevamento automatico dell'ambiente mobile Android/Termux (via TERMUX_VERSION) con deviazione trasparente e sicura dei lock concorrenti su directory atomiche (mkdir).
 * Parser documentale "Zero-Eval" scritto in awk conforme POSIX per l'estrazione statica delle definizioni da core-notes.sh senza esecuzione di codice.
 * Gestione integrata dei manifesti multimediali per payload strutturati (JSON accoppiato a una versione specchio .b64) per lo staging transazionale degli asset.
 * Nuove opzioni diagnostiche CLI ad intercettazione precoce: --check-config (linter statico dei permessi e delle chiavi) e --explain-error (risoluzione e mitigazione dei codici di stato).
 * Indice globale centralizzato dei thread conversazionali all'interno del gestore di stato dell'interfaccia utente (ui_state/threads/index.json).
 * Nuova costante canonica d'errore dedicata per violazioni del file-system e delle policy di sicurezza: BASH4LLM_ERR_SEC (Valore 17).
### Changed
 * Ridotto il numero di binari obbligatori nel PATH da 24 a 23, rimuovendo il controllo bloccante sull'utility flock per massimizzare la portabilità cross-piattaforma.
 * Hardening del caricatore dei moduli esterni (load_provider_module): rifiuto tassativo di symlink, file group/world-writable o appartenenti a utenti diversi dall'esecutore, affiancato da una doppia verifica di integrità crittografica SHA-256 pre/post sourcing.
 * Vincolata l'invariante di atomicità delle scritture sul file-system, imponendo che la generazione dei file temporanei avvenga nella stessa partizione fisica/inode del file di destinazione per garantire l'atomicità della chiamata di sistema mv.
### Fixed
 * Mitigati potenziali attacchi di tipo Directory Traversal e Privilege Escalation stringendo le regole di verifica dei percorsi interni nell'allocazione risorse via _tmpf.
 * Corretti i comportamenti di validazione dei file di input all'interno di validate_file_input, garantendo l'esclusione universale e indipendente dal locale di byte nulli o caratteri di controllo C0.
 * Risolti i problemi di ridondanza e loop nei log conversazionali implementando un controllo di deduplicazione crittografica via hash SHA-256 basato su una finestra scorrevole (BASH4LLM_SESSION_DEDUP_WINDOW).

## [2.0.0] – 2026‑06‑20 - RELEASE NOTES
### Added
 * Rebranding completo da *GroqBash* a *Bash4LLM* (v2.0.0) con aggiornamento della struttura del repository.
 * Supporto per Session Engine modulare con integrazione opzionale del modulo esterno session-engine.sh.
 * Gestore di sessione MVP nativo (session_append, session_read_window) con deduplicazione dei messaggi cross-processo basata su marcatori.
 * Sistema integrato di cache delle risposte (session_cache_get, session_cache_set) con TTL configurabile per ridurre le chiamate API ripetute.
 * Gestore di stato centralizzato per le interfacce grafiche (ui_state_write) con salvataggio atomico di file JSON in ui_state/.
 * Nuove opzioni CLI per output automatizzato e machine-readable: --list-providers-raw e --list-models-raw.
 * Nuova opzione --bootstrap-only per consentire l'inizializzazione strutturale dello shell senza effetti collaterali a runtime.
 * Standardizzazione dei codici di errore tramite l'uso di costanti canoniche (BASH4LLM_ERR_*).
### Changed
 * Riorganizzazione del layout di runtime, consolidando tutte le risorse e configurazioni all'interno della directory bash4llm.d/ (migrando extras, config, history e tmp).
 * Riprogettazione della scrittura temporanea tramite l'helper sicuro _tmpf, vincolando tutte le operazioni all'interno del perimetro validato di BASH4LLM_TMPDIR.
 * Unificazione dell'elaborazione Base64 multi-piattaforma tramite wrapper interni (b64encode/b64decode).
 * Isolamento del caricamento dei moduli provider esterni tramite cattura in subshell e importazione controllata delle funzioni.
 * Potenziamento di lock_exec con l'introduzione di un fallback atomico basato su directory per sistemi macOS/Darwin privi di flock.
 * Ottimizzazione della pipeline di streaming SSE con la rimozione del comando tee per azzerare i ritardi di buffering e garantire una risposta immediata.
### Fixed
 * Rafforzate le barriere di sicurezza vietando esplicitamente l'uso di /tmp o delle sue sotto-cartelle per BASH4LLM_TMPDIR.
 * Risolti i crash dovuti al dynamic linker su ambienti Termux (Android) rimuovendo stdbuf dalla pipeline di streaming.
 * Risolti potenziali errori di variabile non definita sotto set -u (es. inizializzazione di http_code durante il fallback dello stream).
 * Corretto il comportamento di normalizzazione dei prefissi durante la validazione e l'auto-selezione dei modelli con namespace personalizzati.
 * Impedita la scrittura di messaggi vuoti dell'utente all'interno dei file di cronologia.

## [1.0.0] – 2026‑01‑23 - RELEASE NOTES
Announcements
### Added
 * Full security-hardened release
 * Dynamic model whitelist using Groq Models API (/openai/v1/models)
 * External help system (extras/docs/help.txt)
 * Provider module system (extras/providers/)
 * Optional advanced tools:
   * extras/security/verify.sh (provider integrity checks)
   * extras/security/validate-env.sh (environment validation)
   * extras/test/json-sse-suite.sh (JSON/SSE parsing tests)
 * --install-extras installer (idempotent, safe)
 * Interactive provider selection (--provider without argument)
 * Secure temporary directory handling (no /tmp, strict permissions)
 * Automatic output saving with configurable threshold
 * Streaming and non‑streaming response handling
 * Debug mode with preserved temp files
 * Complete documentation set: README, README‑it, INSTALL, SECURITY, CHANGELOG
### Changed
 * Major hardening of provider loading:
   * directory permission checks
   * file‑level owner/permission/symlink checks
   * minimal TOCTOU mitigation
   * before/after integrity check now uses getfile_signature() (stat/find) instead of ls -ld
 * Improved JSON escaping and SSE parsing robustness
 * Unified banner and header across all scripts
 * More consistent CLI behavior and error messages
 * CURL options unified via array (CURLBASEOPTS[@]) to eliminate SC2086
 * Centralized DRY‑RUN behavior with single payload preview point
 * Improved streaming parsing using jq -R -c 'fromjson?'
 * Consistent tmpdir initialization via ensureruntmpdir()
### Fixed
 * Removed unsafe fallback temp paths
 * Eliminated legacy parsing logic and deprecated model fallbacks
 * Corrected edge cases in model auto‑selection policy
 * Replaced fragile A && B || C logic with explicit if block (SC2015)
 * Removed all remaining ls -ld fallbacks (SC2012)
 * Quoting fixes for exit codes (SC2086)
 * Resolved unbound‑variable edge cases under set -euo pipefail

## [0.12.0] – 2026‑01‑19
### Added
 * Core CLI options: --refresh-models, --list-models, --dry-run, --debug
 * Automatic output saving beyond threshold
 * Documentation: README, INSTALL, CHANGELOG, CONTRIBUTING

## [0.11.1] – 2026‑01‑18
### Added
 * First public version with Groq API model whitelist support

## [Initial]
 * Minimal repository structure
 * First prototype of bash4llm with basic model refresh
 * Essential documentation

*Note: Some sections of the codebase were drafted or refined with the assistance of AI tools.
Architecture, design, and final decisions remain manually curated.*
