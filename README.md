[![Logo 320](docs/img/bash4llm320.png "Logo bash4llm")](README.md)

[![License: GPLv3](https://img.shields.io/badge/License-GPLv3-green.svg)](LICENSE) [![Latest Release](https://img.shields.io/github/v/release/kamaludu/bash4llm?sort=semver&style=flat&color=4EAA25&label=version&labelColor=2B2B2B&logo=gnu-bash&logoColor=white)](https://github.com/kamaludu/bash4llm/releases) [![CLI](https://img.shields.io/badge/CLI-green?&logo=gnu-bash&logoColor=grey)](#) [![Bash](https://img.shields.io/badge/TUI-Bash4LLM-4EAA25?style=flat-square&logo=gnu-bash&logoColor=white)](extras/chat/SPEC-TUI.md) [![WebApp](https://img.shields.io/badge/GUI--WebApp-Python--3.10+-007acc?style=flat-square&logo=python&logoColor=white)](extras/README.md#1-interfacce-utente-chat-e-gui-py)


<!-- Release & Badges CI Generali -->
[![ShellCheck](https://github.com/kamaludu/bash4llm/actions/workflows/shellcheck.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/shellcheck.yml)
[![Smoke Tests](https://github.com/kamaludu/bash4llm/actions/workflows/smoke.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/smoke.yml)
[![Cross-Platform Tests](https://github.com/kamaludu/bash4llm/actions/workflows/cross-platform.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/cross-platform.yml)
[![Bash Compatibility](https://github.com/kamaludu/bash4llm/actions/workflows/bash-compatibility.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/bash-compatibility.yml)

<!-- Hardening del Core e Audit di sicurezza (mirati esclusivamente al Core bash4llm) -->
[![API Chaos & Resilience Mock Suite](https://github.com/kamaludu/bash4llm/actions/workflows/api-mock-chaos.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/api-mock-chaos.yml)
[![Extras SHA-256 Manifest Integrity](https://github.com/kamaludu/bash4llm/actions/workflows/extras-integrity-manifest.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/extras-integrity-manifest.yml)
[![Security & Process List Leak Audit](https://github.com/kamaludu/bash4llm/actions/workflows/security-hardening.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/security-hardening.yml)
[![Sourcing Isolation & Namespace Audit](https://github.com/kamaludu/bash4llm/actions/workflows/sourcing-isolation.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/sourcing-isolation.yml)
[![Section Marker Integrity Audit](https://github.com/kamaludu/bash4llm/actions/workflows/section-integrity.yml/badge.svg)](https://github.com/kamaludu/bash4llm/actions/workflows/section-integrity.yml)  
> 🛡️ **Nota sulla Verifica del Core:** La riga inferiore dei badge dedicati a sicurezza, isolamento dello sourcing, integrità delle sezioni e chaos test API viene eseguita **rigorosamente ed esclusivamente** sul file eseguibile core `./bash4llm` per garantire Zero-Leakage, conformità all'Architettura Piatta e una resilienza superiore.

# Bash4LLM⁺ 🇮🇹 [🇬🇧](README-en.md)

Wrapper in ambiente Bash (`v2.9.0.0`) per l'interfacciamento sicuro con API LLM. Integra un provider predefinito (`groq`, OpenAI-compatibile) ed è estendibile ad altri provider tramite moduli aggiuntivi (`gemini`, `huggingface`, `mistral`, `openrouter`, oltre a moduli locali `local:<nome>`). Offre tre modalità di interazione: linea di comando diretta (**CLI**) e terminale interattivo a schermo intero (**TUI REPL**) — entrambi nativi in Bash 4.0+ —, oltre a un'interfaccia grafica locale su browser (**WebApp GUI**) fornita come estensione opzionale (richiede Python >= 3.10).

Il Core del progetto (`./bash4llm`) è un singolo script Bash autonomo basato sulle sole dipendenze di sistema standard (Bash >= 4.0, `printf`, `stat`/`gnustat`/`gstat`, `curl`, `jq >= 1.6`, utilità POSIX/core), senza necessità di compilazione o runtime Python/Node per CLI e TUI.

Compatibilità target: Linux (Debian/Ubuntu/Fedora), macOS (Homebrew Bash >= 4.0; `/bin/bash 3.2` escluso), WSL 2 (solo filesystem Tier-1 `ext4`/`tmpfs` per le directory gestite), Cygwin (`acl`/`noacl`; path UNC `//` rifiutati), Termux (Android), OpenBSD 7.9/8.0 `amd64`, FreeBSD >= 14, NetBSD >= 10, DragonFly BSD. Esclusi: Bash < 4.0, shell non-Bash, MSYS2/MinGW/Git Bash (`rc=15`).
> **Nota di verifica:** Core `v2.9.0.0` verificato empiricamente su **Termux `aarch64` (Bash 5.3.20 / `lockdir`)**; l'esecuzione sugli altri sistemi operativi/architetture target è attualmente qualificata come `[UNKNOWN]`.

---

## Installazione rapida

### 1. Uso del solo file `bash4llm` (nessun extra richiesto)

Ideale per iniziare subito con CLI, streaming, batch, thread e il provider predefinito (`groq`):

```sh
# 1. Scarica l'eseguibile singolo e abilita l'esecuzione
curl -fsSL https://raw.githubusercontent.com/kamaludu/bash4llm/main/bin/bash4llm -o bash4llm
chmod +x bash4llm

# 2. (Facoltativo) Imposta la chiave API, altrimenti verrà chiesta a schermo in modo nascosto
export GROQ_API_KEY="la_tua_chiave_api"

# 3. Primo comando (al primo avvio scarica automaticamente l'elenco modelli)
./bash4llm "Spiegami cos'è SSH in 3 righe"
```

*(Richiede `bash >= 4.0`, `stat`, `jq >= 1.6`, `curl` e utilità POSIX di base; per note su macOS Homebrew, WSL 2 `ext4`, Cygwin, Termux e BSD vedi [COMPATIBILITY.md](COMPATIBILITY.md).)*

### 2. Installazione completa (`bash4llm` + Extras)

Per avere anche provider extra, Vault cifrato, autocompletamento, manuali offline e moduli avanzati *(richiede OpenSSL con `pkeyutl -rawin` per verificare le firme degli extras)*:

```sh
# 1. Clona il repository e prepara la cartella di lavoro
git clone --depth 1 --branch main https://github.com/kamaludu/bash4llm.git repo-bash4llm
mkdir -p bash4llm
cp repo-bash4llm/bin/bash4llm bash4llm/
chmod +x bash4llm/bash4llm

# 2. Entra nella cartella e installa gli extras verificati (Ed25519 + SHA-256)
cd bash4llm
./bash4llm --install-extras ../repo-bash4llm/extras/

# 3. Aggiorna i modelli ed esegui la prima richiesta
./bash4llm --refresh-models
./bash4llm "Spiegami cos'è SSH in 3 righe"
```

### 3. Extra opzionali CLI: attivazione e uso

* **Autocompletamento shell (`bash4llm-completion.sh`)**: abilita il completamento con `Tab` per opzioni, provider e modelli locali. Non si attiva da solo; caricalo nella shell attiva con:
  ```sh
  source bash4llm.d/extras/docs/bash4llm-completion.sh
  ```
  *(Per averlo in ogni terminale, aggiungi questa riga a `~/.bashrc` con percorso assoluto. Se invece esegui `. ./bash4llm`, attivi l'autocompletamento nella sessione corrente e sblocchi l'eventuale Vault in RAM: non inserire `. ./bash4llm` in `~/.bashrc` se usi il Vault.)*
* **Key Vault SSL cifrato (`openssl-helper.sh`)**: archivia e protegge le chiavi API in formato cifrato (`AES-256-CBC` + `PBKDF2-SHA512` + `HMAC-SHA256`; richiede OpenSSL con `-pbkdf2`). Inizializza e gestisci le chiavi con:
  ```sh
  ./bash4llm --vault
  ```
  Per non digitare la master password a ogni richiesta, sblocca la sessione corrente in RAM con `. ./bash4llm`. Puoi imporre l'uso esclusivo del Vault con `export BASH4LLM_REQUIRE_VAULT=1` (vieta anche i token effimeri non-Vault da `--auth`) o disattivarlo con `BASH4LLM_VAULT_ENABLED=0`.
* **Gate semantico SML (`sml-gate.sh`)**: a differenza di `--validate-sml` del Core (che verifica `SML_VERSION: 2.0`, i 4 blocchi delimitati da `END_*` con corpi non vuoti, l'assenza di CR isolati e di sequenze ANSI/Bidi/UTF-8 invalido), questo hook applica un controllo semantico e di sicurezza: valida il valore di `EVIDENCE_TYPE`, blocca transizioni di arresto (`NO-GO`, `ABORT`, `HALT`, `BLOCK`, `ESCALATE`, `UNKNOWN_UNDER_SPECIFIED`) in `PROPOSED_TRANSITION`, rifiuta segreti o caratteri Unicode invisibili nella risposta e può rimuovere eventuali fence Markdown (`BASH4LLM_SML_UNWRAP_FENCES=1`). Serve a imporre output strutturati verificabili in script e automazioni sincrone (non attivo in `--stream`). Non si attiva da solo; abilitalo con `BASH4LLM_HOOK_MODULE=sml-gate`:
  ```sh
  BASH4LLM_TEMPLATES_DIR=./bash4llm.d/extras/templates \
  BASH4LLM_HOOK_MODULE=sml-gate \
  ./bash4llm --template sml.txt --validate-sml "Analizza pro e contro di questa configurazione"
  ```
  *(In alternativa a `BASH4LLM_TEMPLATES_DIR`, copia `bash4llm.d/extras/templates/sml.txt` dentro `bash4llm.d/templates/` con permessi `0600`.)*
* **Sanitizzatore avanzato (`output-sanitizer.sh`)**: a differenza di `--sanitize` del Core (che filtra sequenze ANSI/ECMA-48, controlli C0/C1, Bidi e UTF-8 malformato), questo post-filtro esterno rimuove anche caratteri Unicode invisibili/di smuggling, normalizza ritorni a capo anomali e separatori di riga (`U+2028`/`U+2029`) e oscura automaticamente credenziali, token Bearer/JWT e chiavi private PEM (`[REDACTED:...]`). Serve a mettere in sicurezza output destinati a terminale, log o file condivisi. Non si attiva da solo; applicalo in pipe all'output:
  ```sh
  ./bash4llm "Genera un esempio di configurazione" | ./bash4llm.d/extras/security/output-sanitizer.sh
  # Modalità rigorosa con uscita d'errore (rc=17) se vengono rilevati problemi o segreti:
  ./bash4llm "..." | ./bash4llm.d/extras/security/output-sanitizer.sh --strict --fail-on-finding
  ```
* **Motore di sessione avanzato (`session-engine.sh`)**: **si attiva automaticamente** quando gli extras sono installati e usi `--thread <id>` (disattivabile con `BASH4LLM_SESSION_ENGINE=off`). Rispetto alla gestione thread base del Core aggiunge: rotazione automatica dei file thread oltre 1 MB (con compressione `.gz` opzionale dei segmenti oltre `BASH4LLM_SESSION_SEGMENT_MAX_FILES`, predefinito `100`, impostando `BASH4LLM_SESSION_COMPRESSION_ENABLED=1`), deduplicazione dei messaggi identici negli ultimi `20` messaggi (marcati `ignored:true`), cache in memoria della finestra (TTL `30 s`) e finestra basata su budget di byte UTF-8 anziché numero fisso di messaggi (usando `--thread-window 0` con `BASH4LLM_SESSION_TARGET_BYTES=<byte>`, predefinito `32768`).
* **Hub opzionale di autenticazione (`auth-cli.sh` / `oauth_sts.py`)**: complemento aggiuntivo e non sostitutivo rispetto alle API Key e al Vault `B4LV2` (che restano il default del Core). Richiede Python `>= 3.10` (**solo *stdlib***, zero `pip`) per il backend `oauth` (OAuth 2.0 PKCE/Device e STS `RFC 8693`/`RFC 7523`, handover chiave statica `openrouter-pkce` verso il Vault, token effimeri esclusi dal Vault con `refresh_token` sempre scartati, `config/auth-defaults.json` solo metadati pubblici). Avvio:
  ```sh
  ./bash4llm --auth
  ./bash4llm --auth wizard
  ./bash4llm --auth status
  ```
  *(Vedi [extras/auth/README.md](extras/auth/README.md) per profili, `--out-auto` e limiti residui.)*

*Prosegui la lettura qui sotto per caratteristiche tecniche, permessi, opzioni CLI ed estensioni.*

---

## Caratteristiche tecniche

* **Gestione dinamica dei modelli e URL per-provider**  
  Interrogazione dinamica degli endpoint del provider (`GET .../models`) per aggiornare `models/<provider>.txt` senza identificatori hardcoded nel Core, con file URL dedicati per provider (`config/provider-url.<prov>`) e validazione HTTPS rigorosa (HTTP ammesso solo su loopback con `BASH4LLM_ALLOW_INSECURE_LOOPBACK=1`).
* **Isolamento a livello di filesystem e anti-leakage**  
  I file temporanei sono confinati sotto `BASH4LLM_TMPDIR` / `RUN_TMPDIR` (`0700`, `umask 077`, mai in `/tmp` condivisa). Il trasporto di rete (`_exec_curl_secure`) isola l'header di autorizzazione in un file `0600` (`-H @"$hdr_file"`, rimosso subito dopo) dentro ambiente ripulito (`_run_clean_env`), senza segreti in `argv` né su `/dev/fd`.
* **Cifratura delle chiavi API (`--vault`, formato `B4LV2`)**  
  Estensione opzionale OpenSSL in schema **Encrypt-then-MAC (`B4LV2`)**: chiave master e chiave di recupero cifrate in `keys.enc` / `keys.rec` (`pbkdf2-sha512`, `220000` iterazioni) e dati cifrati in `keys.dat` con chiavi derivate via HMAC-SHA256 (RFC 2104) e verifica MAC a lunghezza costante prima di `enc -d`. Usa `-pass fd:3` (zero `env:`/`argv`), fallisce *fail-closed* (`rc=17`) senza PBKDF2, supporta `_B4L_RT_CTX` (via `source ./bash4llm`) e la policy `BASH4LLM_REQUIRE_VAULT`.
* **Hub opzionale di autenticazione (`--auth`, `--authentication`)**  
  Dispatcher verificato (`_dispatch_auth_cli`) che mette in staging e verifica (Ed25519 + SHA-256 obbligatoria) `extras/auth/auth-cli.sh` e `extras/auth/oauth_sts.py` (modo `0600`) in una subshell isolata con `RUN_TMPDIR` rimossa, così eventuali file generati in `BASH4LLM_TMPDIR` persistono fino alla rimozione. Preserva `BASH4LLM_REQUIRE_VAULT` e `JSON_DIAGNOSTICS` in `_run_clean_env()`; API Key / Vault `B4LV2` resta il default.
* **Locking portabile (Linux/WSL2/Cygwin vs Termux/macOS/BSD)**  
  Usa `flock` su Linux, WSL 2 e Cygwin; su Termux, macOS e BSD utilizza directory lock atomici (`mkdir` `.lockdir`) con recupero dei lock stantii verificato per PID/identità.
* **Integrazione dati di stato (`ui_state`)**  
  Scrittura atomica di file JSON con i metadati operativi del runtime in `bash4llm.d/config/ui_state/`.
* **Gestione thread, cronologia e protezione PII**  
  Contesto multi-turno salvato in `history/threads/` (NDJSON) con anonimizzazione SHA-256 degli ID thread (`anonymize_thread_id`, nessun fallback MD5). Il modulo opzionale `session-engine.sh` (verificato Ed25519 + SHA-256 su copia di staging) abilita rotazione/compressione dei segmenti, byte-budgeting e cache con TTL.
* **Moduli estendibili, 11 helper condivisi `P-NEUTRAL` e firma Ed25519**  
  Caricamento dei driver (`builtin:groq`, `vendor:<p>`, `local:<p>`) appoggiati agli helper Core `_b4l_provider_*` (API v1), tramite copia di staging (`_safe_copy_regular_file`), snapshot del manifest + firma **Ed25519** obbligatoria (`manifest.sha256.sig` + `official-ed25519.pub`) + hash SHA-256 + `validate_path_security` (`nlink == 1`, zero symlink), e filtro whitelist via `comm`.
* **Validazione deterministica e streaming Mode A / Mode B**  
  Supporto nativo per `--validate-sml` (SML v2.0), `--validate-regex`, streaming **Mode A** (buffer raw fino a 20 MiB) e **Mode B** (buffer `10 MiB` con `head`/`ghead -c` per validazione SML/regex), filtro nativo ECMA-48/C0/C1/Bidi/UTF-8 (`--sanitize`), `BASH4LLM_HOOK_MODULE` opt-in, `--json-diagnostics`, `readonly -f` su 55 guardie/helper critici (inclusa `_dispatch_auth_cli`), `unset BASH4LLM_AUTH_TOKEN` all'avvio e rate limiting locale per thread (30s).
* **Interfaccia WebApp GUI locale (`--gui`, `--webapp`):**  
  WebApp responsive in Python >= 3.10 (FastAPI + Uvicorn) con frontend HTML5/CSS/Vanilla JS (zero CDN, zero `innerHTML` in `app.js`), streaming SSE, binding esclusivo su loopback (`127.0.0.1`), One-Time URL, cookie `HttpOnly` / `SameSite=Strict`, CSP `default-src 'none'`, `nosniff`, `DENY`, `no-referrer`, `Cache-Control: no-store`, validazione Host/Origin/`Sec-Fetch-Site`/CSRF, upload confinati in `gui_uploads/` (cap `10 MiB`, validazione UTF-8/C0/C1/Bidi, `O_EXCL|O_NOFOLLOW`), rate-limit `/api/vault/unlock`, blocco option-injection CLI, IPC `B4LV2` via Core verificato Ed25519 (segreti via `stdin` delimitati da NUL) e arresto automatico per inattività dopo **30 minuti (1800 s)**.

📘 **Documentazione Architetturale**: Per l'analisi dettagliata delle macro-sezioni, dei meccanismi di isolamento e del layout di memoria, consulta la **[Specifica Tecnica del Sistema Bash4LLM⁺](docs/bash4llm-arch-spec.md)**.

---

## Requisiti di sistema

* **Core obbligatori:** `bash >= 4.0`, builtin `printf`, `stat` (`gnustat`/`gstat` fallback, dialetto GNU/BSD con `nlink` `%h`/`%l`) e **30 eseguibili nel `PATH`**: `bash`, `jq` (`>= 1.6` con `--rawfile`; **`>= 1.8.2` raccomandato** per `CVE-2026-49839`), `curl`, `mktemp` (`-d`), `base64`, `find`, `awk`, `sed` (`-E`), `grep`, `tr`, `sort`, `head`, `wc`, `tee`, `date`, `mv`, `chmod`, `cp`, `rm`, `cat`, `basename`, `dirname`, `id`, `mkdir`, `touch`, `sleep`, `uname`, `cut`, `tail`, `fold` (`-w 64`).
* **On-demand:** `head`/`ghead -c` (solo streaming Mode B con `--validate-*`; su OpenBSD richiede `coreutils`), `stty` (prompt TTY nascosto), `comm` (provider esterni), `readlink` (eccezione `/var` su macOS), `sha256sum` / `openssl` / `shasum` (SHA-256), `ssh-keygen` (SSHSIG), `flock` (Linux/WSL2/Cygwin), **OpenSSL** con `pkeyutl -rawin` (Ed25519 su extras firmati; es. `openssl@3` su macOS Homebrew, `openssl`/`eopenssl` su OpenBSD, `openssl` su DragonFly BSD) o `enc -aes-256-cbc -pbkdf2` (Key Vault), e `python3 >= 3.10` solo *stdlib* (backend opzionale `--auth` OAuth 2.0 / STS `oauth_sts.py`).
* **Esclusi esplicitamente:** Bash `< 4.0` (es. `/bin/bash 3.2` macOS), shell non-Bash, MSYS2/MinGW/Git Bash (`rc=15`).

*Requisiti opzionali per la WebApp GUI (`--gui`, `--webapp`):*
* **Python >= 3.10** e pacchetti **`fastapi`**, **`uvicorn`**, **`pydantic`**, **`python-multipart`**.
* Per policy **Zero-Automatisms**, nessun pacchetto viene installato automaticamente con `pip`. Su Termux e distribuzioni conformi a PEP 668 utilizzare un virtualenv isolato:
```sh
python3 -m venv ~/.venv
~/.venv/bin/python3 -m pip install fastapi uvicorn pydantic python-multipart
PATH="$HOME/.venv/bin:$PATH" ./bash4llm --gui
```
*(L'uso in modalità CLI e TUI rimane al 100% nativo Bash senza dipendenze Python. Per i comandi pacchetto per ogni OS, inclusa la nota Ubuntu 26.04 `coreutils-from-gnu`, vedere [INSTALL.md](INSTALL.md)).*

---

Per la guida completa all'installazione, ai percorsi generati e alla risoluzione dei problemi vedi **[INSTALL.md](INSTALL.md)**.

---

## Esempi d'uso

Prompt da linea di comando:
```sh
./bash4llm "Fornisci una spiegazione del protocollo SSH."
```

Input da standard input (pipe):
```sh
cat codice.sh | ./bash4llm "Analizza questo script"
```

Selezione di un modello specifico:
```sh
./bash4llm -m llama-3.3-70b-versatile "Spiega il paradosso di Fermi."
```

Esecuzione di prova senza chiamate di rete (Dry-Run):
```sh
./bash4llm --dry-run "Test di generazione payload"
```

Uso di un provider secondario:
```sh
./bash4llm --provider gemini "Traduci il testo in inglese"
```

---

## Moduli Aggiuntivi (*Extras*)

Mentre il Core `./bash4llm` usa solo dipendenze di sistema standard (Bash >= 4.0, `jq`, `curl`, `stat`, utilità POSIX/core), la cartella `extras/` estende il runtime con moduli opzionali e *soft dependencies* mirate. Tutti i moduli aderiscono a **Zero-Eval**, isolamento workspace (`BASH4LLM_TMPDIR` / `RUN_TMPDIR`, no `/tmp`) e minimo privilegio (`0700` per directory ed entrypoint runtime `chat/tui-repl.sh`, `gui-py/gui-py.sh`, `security/output-sanitizer.sh`; `0600` per i restanti file regolari).

* **Interfacce Utente Avanzate**:
  * **TUI REPL (`extras/chat/tui-repl.sh`)**: Interfaccia interattiva a schermo intero nativa in Bash 4.0+ con supporto multilingua (`--chat`, `--tui`).
  * **WebApp GUI (`extras/gui-py/`)**: Interfaccia grafica su browser in Python >= 3.10 (`fastapi`, `uvicorn`, `pydantic`, `python-multipart` in `venv` isolato) con streaming SSE, CSP rigorosa, upload cap `10 MiB`, IPC `B4LV2` e timeout idle di 30 minuti / `1800s` (`--gui`, `--webapp`).
* **Provider LLM Estesi (`extras/providers/`)**: Driver isolati in subshell tramite gli 11 helper `P-NEUTRAL` (`_b4l_provider_*`) per `gemini`, `huggingface`, `mistral` e `openrouter` (`--provider [builtin:|vendor:|local:]<nome>`).
* **Sicurezza, Cifratura e Sanitizzazione (`extras/security/`)**:
  * **OpenSSL Key Vault (`openssl-helper.sh`)**: Cifratura locale delle chiavi API in formato **`B4LV2` Encrypt-then-MAC** (`keys.enc` / `keys.rec` con `pbkdf2-sha512` `220000` iterazioni + `keys.dat` HMAC-SHA256 RFC 2104, `-pass fd:3`, `rc=17` fail-closed senza PBKDF2) (`--vault`).
  * **Output Sanitizer (`output-sanitizer.sh`)**: Post-filtro opt-in Zero-Eval basato su `awk`/`tr`. Il flag Core `--sanitize` utilizza invece il filtro nativo stateful del Core (`_sanitize_ecma48_utf8`).
* **Hub e Backend di Autenticazione Opzionali (`extras/auth/`)**: Hub Bash verificato (`auth-cli.sh`, modo `0600`) e backend Python `>= 3.10` solo *stdlib* OAuth 2.0 / STS (`oauth_sts.py`, modo `0600`) invocati tramite `--auth` / `--authentication` (`status`, `list-backends`, `wizard`, `defaults`, `login`, `exchange`, `revoke`). API Key e `B4LV2` restano il default del Core. Vedi [extras/auth/README.md](extras/auth/README.md).
* **Session Engine Avanzato (`extras/session/session-engine.sh`)**: Caricato dopo staging copy e verifica Ed25519 + SHA-256 (`BASH4LLM_SESSION_ENGINE=on` default) con segmentazione NDJSON, rotazione (`.gz`), deduplicazione, byte-budgeting e cache con TTL.
* **Hooks e Validazione Semantica (`extras/hooks/sml-gate.sh`)**: Hook isolato attivabile esplicitamente tramite opt-in `BASH4LLM_HOOK_MODULE=sml-gate` (`--validate-sml` attiva la validazione SML v2.0 nativa integrata nel Core).
* **Autocompletamento Shell e Documentazione Offline (`extras/docs/`)**: `bash4llm-completion.sh` (caricato su `. ./bash4llm` solo dopo verifica Ed25519 + SHA-256), `help.txt`, `core-notes.sh`, `manual-en.txt` (`--man`) e `manual-it.txt` (`--man-it`).
* **Test automatici del repository (`tests/`)**: `tests/smoke.sh` e `tests/regression_tests.sh` verificano il Core offline senza rete. Il flag `--test` resta un segnaposto neutro riservato a uso futuro (`rc=15`); i vecchi flag `--run-all-test` / `--run-all-tests` e il gatekeeper `extras/test/` sono stati rimossi.

### Integrità della Supply Chain & Manifest
Il caricamento dei moduli `vendor` segue il modello **Manifest-Authorized** *fail-closed* (`rc=17`): ogni componente deve superare `validate_path_security` (`nlink == 1`), risultare nella *closed allowlist* `extras/manifest.sha256` ed essere autenticato dalla firma **Ed25519** obbligatoria (`manifest.sha256.sig` + `official-ed25519.pub`). I moduli non firmati dall'utente appartengono al dominio `bash4llm.d/local-extras/providers/` (`--provider local:<nome>`).

```bash
# Generazione chiave Ed25519 e firma manifest (chiave privata fuori dal repository)
./tools/generate-manifest.sh --generate-key --key /percorso/fuori-dal-repo/extras-private-key.pem
# Oppure firma con chiave privata esistente:
./tools/generate-manifest.sh --key /percorso/fuori-dal-repo/extras-private-key.pem
```
*(Nota: l'opzione `--no-sign-if-missing-key` rigenera i soli checksum locali ma produce un manifest non utilizzabile dal Core `v2.9.0.0` finché non viene firmato con `.sig`).*

> 📖 Per la documentazione tecnica completa di ogni componente, consulta la [Guida agli Extras](extras/README.md).

---

## Sicurezza e permessi del filesystem 🚨

Per proteggere lo script `bash4llm` da modifiche non autorizzate in ambienti condivisi, è possibile impostare i permessi di sola lettura/esecuzione appropriati per il sistema operativo in uso:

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
  * **Policy mount & link:** Su **WSL 2**, tutte le directory gestite (`BASH4LLM_DIR`, ecc.) devono risiedere su filesystem Tier-1 (`ext4` o `tmpfs`, es. sotto `~`); i mount `drvfs`/`9p`/`virtiofs` sono rifiutati. Su **Cygwin**, i percorsi UNC (`//server/share`) sono rifiutati. `BASH4LLM_IGNORE_SEC_CHECKS` non viene onorata (eventuale de-escalation a `WARN` avviene solo su mount non-POSIX ammessi come WSL 2 Tier-2 senza `metadata` o Cygwin `noacl`/FAT). `validate_path_security` richiede `nlink == 1` sui file regolari (incompatibile con backup hardlink `cp -l`) e `BASH4LLM_AUTH_TOKEN` viene rimossa con `unset` all'avvio.

Per informazioni dettagliate sulle politiche di sicurezza, consultare **[SECURITY.md](SECURITY.md)**.

---

## Verifiche di sicurezza e test automatizzati 🛡️

L'eseguibile `./bash4llm` integra verifiche continue sul codice e sull'ambiente di esecuzione:

1. **[Verifica marcatura sezioni](.github/workflows/section-integrity.yml)**: Controllo della struttura ad ancoraggi e delimitatori di sezione del file principale.
2. **[Isolamento ambiente di sourcing](.github/workflows/sourcing-isolation.yml)**: Test della funzione `_cleanup_sourced_env` per verificare che l'inclusione via `source` non lasci funzioni residue nella shell chiamante.
3. **[Verifica secret leak in `argv`](.github/workflows/security-hardening.yml)**: Verifica della mancata presenza di chiavi API e token Bearer nella tabella dei processi del sistema operativo durante l'esecuzione di `curl`. Controllo permessi POSIX `0700` e `0600`.
4. **[Test di resilienza API](.github/workflows/api-mock-chaos.yml)**: Simulazione di risposte di errore HTTP, rate limit e casi limite tramite server mock.
5. **[Integrità del manifest `extras`](.github/workflows/extras-integrity-manifest.yml)**: Controllo degli hash SHA-256 e della firma crittografica Ed25519 (`manifest.sha256.sig`) dei moduli opzionali rispetto al file `extras/manifest.sha256`.

---

## Riferimento comandi e opzioni

### Modelli e provider
| Flag | Argomento | Descrizione |
|------|-----------|-------------|
| `--refresh-models`, `--refresh-model` | No | Sincronizza l'elenco dei modelli del provider attivo. |
| `--list-models`, `--list-model` | No | Elenca i modelli disponibili per il provider attivo. |
| `--list-models-raw`, `--list-model-raw` | No | Stampa l'elenco dei modelli in formato testo grezzo. |
| `--list-providers`, `--list-provider` | No | Elenca i provider disponibili (builtin, vendor, local). |
| `--list-providers-raw`, `--list-provider-raw` | No | Stampa l'elenco dei provider in formato testo grezzo. |
| `--set-default <modello>` | Sì | Imposta il modello predefinito per il provider attivo. |
| `-m <modello>`, `--model <modello>` | Sì | Specifica il modello per l'esecuzione corrente. |
| `--provider <nome>`, `--providers <nome>` | Sì | Seleziona e persiste il provider (`[builtin:\|vendor:\|local:]<nome>`; `--provider=` non supportato). |
| `--provider`, `--providers` | No | Apre il menu interattivo di selezione del provider. |

### Input
| Flag | Argomento | Descrizione |
|------|-----------|-------------|
| `-f <file>` | Sì | Aggiunge il contenuto del file al prompt di input (gli argomenti posizionali non vengono mai letti come file). |
| `--json-input <json\|->` | Sì | Invia una struttura JSON diretta o da `stdin` (`-`); non combinabile con `--thread` o `--batch`. |
| `--template <nome>` | Sì | Applica un file di modello da `bash4llm.d/templates/`. |
| `--batch <file>` | Sì | Esegue una serie di prompt da file (un prompt per riga). |
| `--` | No | Termina il parsing delle opzioni; gli argomenti successivi sono trattati come prompt letterale. |

### Gestione thread e contesto
| Flag | Argomento | Descrizione |
|------|-----------|-------------|
| `--thread <id>` | Sì | Attiva il contesto conversazionale per l'ID specificato (anonimizzato via SHA-256). |
| `--thread-window [n]` | Opzionale | Imposta il numero massimo di messaggi storici da includere (default: 10). |
| `--init-thread` | No | Inizializza i file di contesto per un nuovo thread ed esce. |
| `--delete-thread <id>` | Sì | Elimina in modo atomico lo storico e i metadati del thread. |
| `--rename-thread <id>` | Sì | Rinombra il titolo dei metadati per il thread specificato. |
| `--title <titolo>` | Sì | Specifica il nuovo titolo in combinazione con `--rename-thread`. |

### Parametri di generazione
| Flag | Argomento | Descrizione |
|------|-----------|-------------|
| `--system <testo>` | Sì | Imposta il prompt di sistema per l'esecuzione. |
| `--ture <n>`, `--temperature <n>` | Sì | Imposta il valore di temperatura (numero non negativo). |
| `--max <n>` | Sì | Imposta il limite massimo dei token della risposta (default: 4096). |

### Output e salvataggio
| Flag | Argomento | Descrizione |
|------|-----------|-------------|
| `--save` | No | Forza il salvataggio della risposta nella cronologia. |
| `--nosave` | No | Disabilita il salvataggio della risposta nella cronologia. |
| `--out <percorso>` | Sì | Salva l'output nel file o nella directory specificata. |
| `--threshold <n>` | Sì | Soglia minima in byte per il salvataggio automatico (default: 1000). |
| `--json` | No | Restituisce il payload JSON completo dell'API (non combinabile con `--stream`). |
| `--pretty` | No | Restituisce il payload JSON formattato (non combinabile con `--stream`). |
| `--text` | No | Restituisce il solo testo della risposta (predefinito). |
| `--raw` | No | Restituisce il testo grezzo senza a capo finale. |
| `--sanitize` | No | Filtra sequenze ECMA-48/ANSI, caratteri di controllo C0/C1, Bidi e UTF-8 malformato tramite filtro nativo Core. |

### Modalità operative
| Flag | Argomento | Descrizione |
|------|-----------|-------------|
| `--dry-run` | No | Simula l'esecuzione senza chiamate di rete (non combinabile con `--validate-*`, comandi persistenti, `--vault` o `--auth`/`--authentication`). |
| `--quiet` | No | Omette i messaggi informativi non essenziali su `stderr`. |
| `--no-color` | No | Disabilita colori e formattazione ANSI su terminale. |
| `--stream` | No | Abilita lo streaming SSE (Mode A fino a 20 MiB; Mode B 10 MiB con `head`/`ghead -c` se usato con `--validate-*`). |
| `--no-stream` | No | Disabilita lo streaming per la richiesta corrente. |
| `--chat`, `--tui` | No | Avvia l'interfaccia interattiva TUI/REPL. |
| `--gui`, `--webapp` | No | Avvia l'interfaccia grafica WebApp locale su browser. |
| `--bootstrap-only` | No | Esegue la fase di avvio e verifiche filesystem, poi termina. |
| `--test` | No | Segnaposto neutro riservato a uso futuro (`rc=15`). I test del repository risiedono in `tests/`. |

### Configurazione, manutenzione e documentazione
| Flag | Argomento | Descrizione |
|------|-----------|-------------|
| `--debug` | No | Abilita logging diagnostico dettagliato su `stderr` (con redazione dei payload). |
| `--check-config` | No | Esegue la verifica dei permessi e il linter della configurazione. |
| `--explain-error <codice>` | Sì | Mostra la definizione e le mitigazioni per il codice d'errore o costante inserito. |
| `--show-config` | No | Stampa le variabili di configurazione attive. |
| `--diagnostics`, `--diagnostic` | No | Esegue i test diagnostici di sistema e la verifica TLS. |
| `--vault` | No | Avvia la console di gestione del Key Vault cifrato (`B4LV2`). |
| `--auth [cmd]`, `--authentication [cmd]` | Opzionale | Avvia l'hub opzionale verificato (`extras/auth/auth-cli.sh`) per backend oltre alle API Key (`oauth_sts.py`, solo *stdlib*); API Key / `B4LV2` resta il default. Non combinabile con `--dry-run`. |
| `--validate-sml` | No | Valida la risposta dell'LLM rispetto allo standard sintattico SML v2.0 (validatore nativo Core). |
| `--validate-regex <regex>` | Sì | Valida la risposta rispetto all'espressione regolare POSIX ERE fornita. |
| `--json-diagnostics` | No | Emette i log e gli errori di sistema/rete in formato JSON strutturato su `stderr`. |
| `--print-config-dir` | No | Stampa il percorso canonico della directory di configurazione. |
| `--print-provider-file` | No | Stampa il percorso del file di persistenza del provider attivo. |
| `--print-model-file <provider>`, `--print-model-file=<provider>` | Sì | Stampa il percorso del file di modello per `<provider>` (`config/model.<provider>`). |
| `--version` | No | Mostra la versione dello script (`2.9.0.0`). |
| `--install-extras [dir]`, `--install-extra [dir]`, `--install-extras=<dir>`, `--install-extra=<dir>` | Opzionale | Installa gli extras in `bash4llm.d/extras/` con verifica Ed25519 e closed allowlist (default: `./extras`). |
| `-h`, `--help` | No | Mostra l'aiuto in linea (`help.txt`). |
| `--man` | No | Mostra il manuale utente inglese (`manual-en.txt`) previa verifica Ed25519 (paginato con `less` `LESSSECURE=1` su TTY o `cat`). |
| `--man-it` | No | Mostra il manuale utente italiano (`manual-it.txt`) previa verifica Ed25519 (nessun fallback tra lingue se assente). |

---

## Struttura dello stato UI (`ui_state`)

Il runtime aggiorna in modo atomico i metadati di stato nella directory:

`bash4llm.d/config/ui_state/`

File generati:
* `threads/<thread_id>.json`: Stato e metadati del thread attivo.
* `threads/index.json`: Indice dei thread salvati.
* `last_api.json`: Metadati dell'ultima chiamata API (stato HTTP, ID richiesta, tempo).
* `last_history.json`: Informazioni sull'ultimo file scritto in cronologia.
* `provider_capabilities.json`: Funzionalità supportate dal provider attivo.

---

## Codici di uscita (Exit Codes)

| Codice | Costante | Descrizione |
|:---:|:---|:---|
| **0** | - | Esecuzione completata con successo. |
| **10** | `BASH4LLM_ERR_NO_API_KEY` | Chiave API non trovata per il provider attivo. |
| **11** | `BASH4LLM_ERR_BAD_MODEL` | Modello non valido o formato non supportato. |
| **12** | `BASH4LLM_ERR_CURL_FAILED` | Errore durante l'esecuzione della richiesta HTTP (`curl`). |
| **13** | `BASH4LLM_ERR_PARSE` | Errore di parsing JSON, o fallimento della validazione sintattica/SML/REGEX della risposta. |
| **14** | `BASH4LLM_ERR_NO_PROMPT` | Prompt o payload di input vuoto. |
| **15** | `BASH4LLM_ERR_TMP` | Errore di filesystem, allocazione temporanea o lock. |
| **16** | `BASH4LLM_ERR_API` | Errore restituito dall'API o completamento vuoto. |
| **17** | `BASH4LLM_ERR_SEC` | Violazione della politica di sicurezza o mancata corrispondenza dell'hash/firma del modulo. |

*(Codici di uscita ausiliari: `2` per errori d'uso CLI anticipati o catalogo raw assente; `124` per timeout nell'acquisizione lock; `130` per interruzione da utente `SIGINT`).*

---

## Licenza e Contatti

* **Licenza:** GNU General Public License v3.0 ([LICENSE](LICENSE))
* **Autore:** Cristian Evangelisti  
* **Email:** `opensource@cevangel.anonaddy.me`  
* **Repository:** [GitHub kamaludu/bash4llm](https://github.com/kamaludu/bash4llm)

### Uso di strumenti di Intelligenza Artificiale nello sviluppo

Bash4LLM è un'opera sviluppata dall'autore con un **uso esteso di strumenti di Intelligenza Artificiale generativa (LLM)** per progettazione, implementazione, analisi, debugging, revisione e documentazione.

Gli LLM sono stati utilizzati come **strumenti di sviluppo**, non come generatori autonomi del progetto. L'autore ha definito l'architettura, i requisiti e le scelte progettuali, orchestrando il lavoro attraverso modelli e sessioni differenti e utilizzando gli stessi LLM anche per esaminare, mettere in discussione e criticare il lavoro prodotto da altri modelli.

Il codice e la documentazione sono quindi il risultato di un **processo iterativo e supervisionato**, nel quale le proposte generate dagli LLM sono state valutate, confrontate, modificate o scartate dall'autore. Le decisioni finali e il risultato complessivo del progetto sono dell'autore.

L'uso degli LLM offre significativi vantaggi in termini di produttività, analisi e revisione, ma introduce anche rischi: **nessun processo di verifica può garantire che ogni errore o omissione venga individuato**. Questa informativa intende rendere trasparente sia l'ampiezza dell'utilizzo degli LLM sia il loro ruolo effettivo nel processo di sviluppo.
