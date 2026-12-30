[![Logo 320](docs/img/bash4llm320.png "Logo bash4llm")](README.md)

# INSTALLAZIONE DELLO SCRIPT BASH4LLM⁺ 🇮🇹 [🇬🇧](INSTALL-en.md)

Bash4LLM⁺ (`v2.9.0.0`) è un wrapper in ambiente Bash per l'interfacciamento sicuro con API LLM. Offre modalità **CLI** e **TUI REPL** native in Bash >= 4.0 (senza runtime Python o Node.js), oltre a una **WebApp GUI** locale opzionale basata su Python >= 3.10.

---

## 1. Requisiti di Sistema

### 1.1 Dipendenze del Core (`./bash4llm`)

All'avvio il Core verifica tramite `type -P` / probe funzionali che siano disponibili:

- **Interprete e builtin:** `bash >= 4.0` (array associativi; `/bin/bash 3.2` su macOS escluso), builtin `printf`
- **`stat` unificato:** `stat` (con fallback `gnustat` / `gstat`) in dialetto GNU o BSD con supporto al conteggio hardlink `nlink` (`%h` / `%l`)
- **30 eseguibili nel `PATH`:** `bash`, `jq`, `curl`, `mktemp`, `base64`, `find`, `awk`, `sed`, `grep`, `tr`, `sort`, `head`, `wc`, `tee`, `date`, `mv`, `chmod`, `cp`, `rm`, `cat`, `basename`, `dirname`, `id`, `mkdir`, `touch`, `sleep`, `uname`, `cut`, `tail`, `fold`
- **Probe di avvio obbligatori:** `jq >= 1.6` con `--rawfile` (**`>= 1.8.2` raccomandato** per `CVE-2026-49839`), `sed -E`, `fold -w 64`, `mktemp -d`
- **Utilità on-demand:**
  - `head` / `ghead -c` (richiesto **solo** per streaming Mode B `--stream` con `--validate-sml`/`--validate-regex`; su OpenBSD installare `coreutils`)
  - `stty` (input segreti nascosto su TTY), `comm` (caricamento provider esterni), `readlink` (verifica eccezione `/var` su macOS)
  - `sha256sum` | `openssl` | `shasum` (digest SHA-256), `ssh-keygen` (verifica alternativa firme `SSHSIG`)
  - `flock` (usato su Linux/WSL 2/Cygwin; Termux, macOS e BSD usano lock atomici su directory `.lockdir`)
  - `python3 >= 3.10` (solo stdlib; richiesto **solo** dal backend opzionale `--auth` OAuth 2.0 / STS `extras/auth/oauth_sts.py`)
- **OpenSSL (per Extras firmati e Key Vault):**
  - I moduli `vendor` firmati richiedono `openssl` (o `eopenssl`) con `pkeyutl -rawin` (Ed25519 via `_resolve_openssl_bin`)
  - Il Key Vault (`extras/security/openssl-helper.sh`) usa `enc -aes-256-cbc -pbkdf2` (con `pbkdf2-sha512`, `220000` iterazioni) e `dgst -sha256 -hmac` (`B4LV2`)

### 1.2 Dipendenze opzionali per la WebApp GUI (`--gui` / `--webapp`)

- **Python >= 3.10** con i pacchetti **`fastapi`**, **`uvicorn`**, **`pydantic`** e **`python-multipart`** (policy **Zero-Automatisms**: nessun `pip install` automatico; su Termux e sistemi PEP 668 usare un virtualenv isolato).

### 1.3 Pacchetti consigliati per Sistema Operativo

- **Debian / Ubuntu (anche WSL 2):** `sudo apt install bash coreutils findutils mawk sed grep curl jq util-linux openssl ca-certificates` *(nota Ubuntu 26.04: `USN-9800-1` / `coreutils-from-gnu`)*
- **Fedora (anche WSL 2):** `sudo dnf install bash coreutils findutils gawk sed grep curl jq util-linux openssl ca-certificates`
- **macOS (Homebrew):** `brew install bash jq curl` *(precedenza nel `PATH` prima di `/bin`)* e `brew install openssl@3` *(per `-rawin`/Vault)*
- **Cygwin (`setup`):** `bash coreutils findutils gawk sed grep curl jq util-linux openssl ca-certificates`
- **Termux (Android):** `pkg install bash coreutils findutils gawk sed grep curl jq util-linux openssl-tool ca-certificates`
- **OpenBSD 7.9/8.0 (`amd64`):** `pkg_add bash jq curl base64 coreutils openssl` *(`ghead` da `coreutils` per Mode B; `eopenssl` da `openssl` per `-rawin`)*
- **FreeBSD `>= 14`:** `pkg install bash jq curl` *(`+ base64` se `< 14`; `+ openssl` se `< 1.1.1`)*
- **NetBSD `>= 10`:** `pkgin install bash jq curl` *(`+ base64`, `mozilla-rootcerts` se installazione minimale)*
- **DragonFly BSD:** `pkg install bash jq curl` *(`+ base64` se assente; `+ openssl` per `-rawin`/Vault)*

### 1.4 Compatibilità Piattaforme e Stato di Verifica

- **Testato e verificato:** **Termux (`aarch64` / Bash 5.3.20 / `lockdir`)**.
- **Target supportati non ancora testati (`[UNKNOWN]`):** Linux (Debian/Ubuntu/Fedora), macOS (Homebrew Bash >= 4.0), WSL 2 (solo directory gestite su filesystem Tier-1 `ext4`/`tmpfs`; `drvfs`/`9p`/`virtiofs` vietati), Cygwin (`acl`/`noacl`; path UNC `//` rifiutati), OpenBSD 7.9/8.0 `amd64` (altre architetture `[UNKNOWN]`), FreeBSD >= 14 (13 EOL), NetBSD >= 10 (9 EOL), DragonFly BSD.
- **Esclusi esplicitamente:** Bash `< 4.0` (es. `/bin/bash 3.2` su macOS), shell non-Bash, **MSYS2 / MinGW / Git Bash** (`rc=15`).

**Vedi anche: [Bash4LLM COMPATIBILITY
](COMPATIBILITY.md)**

---

## 2. Procedura di Installazione

### 2.1 Esecuzione Rapida da Repository

Per scaricare e configurare l'eseguibile principale da terminale:

```sh
# 1. Clona il repository (download limitato all'ultimo commit)
git clone --depth 1 --branch main https://github.com/kamaludu/bash4llm.git repo-bash4llm

# 2. Crea la directory di lavoro e copia l'eseguibile Core
mkdir -p bash4llm
cp repo-bash4llm/bin/bash4llm bash4llm/
chmod +x bash4llm/bash4llm

# 3. Accedi alla cartella e sincronizza i modelli
cd bash4llm
./bash4llm --refresh-models
```

Se non è presente una chiave API nel Vault o nelle variabili d'ambiente, lo script richiederà l'inserimento interattivo mascherato su TTY:
`Enter API key for provider groq (env GROQ_API_KEY) [input hidden]:`

Per mantenere la chiave attiva nella sessione corrente del terminale (oppure archiviarla cifrata con `--vault`):
```sh
export GROQ_API_KEY="gsk_xxxxxxxxxxxxxxxxx"
```

---

### 2.2 Installazione degli Extras Opzionali (`--install-extras`)

I moduli aggiuntivi (provider `gemini`, `huggingface`, `mistral`, `openrouter`, hub opzionale `--auth` con backend OAuth 2.0 / STS, chat interattiva TUI, WebApp GUI, Key Vault `B4LV2`, session engine e manuali offline `--man` / `--man-it`) si installano in `bash4llm.d/extras/` tramite:

```sh
./bash4llm --install-extras ../repo-bash4llm/extras/
```
*(Sono supportati anche l'alias `--install-extra`, la forma `=<dir>` e l'omissione del percorso con fallback a `./extras`).*

#### Meccanismi di Sicurezza dell'Installer:
1. **Verifica Firma Ed25519, SHA-256 e Closed Allowlist**: L'installer copia in una directory di staging dentro `bash4llm.d/` ed esige firma **Ed25519** valida (`manifest.sha256.sig` + `official-ed25519.pub`), corrispondenza SHA-256 per ogni modulo e assenza di file non elencati in `extras/manifest.sha256` (*closed allowlist*). Ogni violazione arresta l'installazione in modo atomico (`rc=17`, `BASH4LLM_ERR_SEC`) prima di sostituire la destinazione.
2. **Principio del Minimo Privilegio e Permessi del Filesystem**: Solo dopo la verifica crittografica, le directory ricevono `0700` e i file regolari `0600`. Il bit eseguibile (`0700`) viene applicato esclusivamente a `security/output-sanitizer.sh`, `chat/tui-repl.sh` e `gui-py/gui-py.sh`.
3. **Rifiuto Symlink, File Speciali e Hardlink**: L'installer rifiuta symlink, file non regolari, caratteri di controllo/`\` nei path e metadati con `nlink != 1`; la destinazione deve risiedere strettamente dentro `BASH4LLM_DIR` senza collidere con altre sottocartelle gestite.

---

### 2.3 Preparazione Opzionale della WebApp GUI (`--gui` / `--webapp`)

La WebApp GUI non esegue installazioni automatiche (`pip`). Creare manualmente un virtualenv isolato (raccomandato su Termux e distribuzioni PEP 668):

```sh
python3 -m venv ~/.venv
~/.venv/bin/python3 -m pip install fastapi uvicorn pydantic python-multipart
PATH="$HOME/.venv/bin:$PATH" ./bash4llm --gui
```
*(In alternativa attivare prima `source ~/.venv/bin/activate && ./bash4llm --gui`. Il server resta in ascolto solo su `127.0.0.1` e si arresta automaticamente dopo 30 minuti / `1800s` di inattività).*

---

## 3. Struttura delle Directory di Runtime

Alla prima esecuzione, lo script crea la directory di lavoro isolata `bash4llm.d/` applicando i permessi POSIX `0700` (directory) e `0600` (file):

```text
bash4llm.d/
├── config/                                # Configurazione e persistenza provider (700)
│   ├── config                             # Variabili e parametri globali utente (600)
│   ├── provider                           # Nome del provider attivo (600)
│   ├── provider-url.<provider>            # URL dell'API per singolo provider (600)
│   ├── model.<provider>                   # Modello predefinito per il provider (600)
│   ├── auth-defaults.json                 # Default pubblici OAuth opt-in (600; mai segreti)
│   ├── auth-allowed-hosts                 # Allowlist opzionale host HTTPS custom per generic-* (600)
│   ├── keys.enc                           # Chiave master cifrata Vault B4LV2 (600)
│   ├── keys.rec                           # Chiave di ripristino cifrata Vault B4LV2 (600)
│   ├── keys.dat                           # Payload chiavi API Encrypt-then-MAC (600)
│   ├── thread_cache/                      # Cache isolata con TTL per finestre dei thread (700)
│   ├── providers/                         # Configurazioni dedicate per-provider (700)
│   └── ui_state/                          # File JSON di stato per GUI ed automazioni (700)
│       ├── last_api.json                  # Stato dell'ultima chiamata API (600)
│       ├── last_history.json              # Stato dell'ultimo output salvato (600)
│       ├── provider_capabilities.json     # Capacità del provider attivo (600)
│       └── threads/                       # Metadati ed indici dei thread (700)
│           ├── index.json                 # Elenco dei thread registrati (600)
│           └── <safe_thread_id>.json      # Metadati di stato del thread (SHA-256)
├── models/                                # Cache locale dei modelli per provider (700)
│   └── <provider>.txt                     # Elenco modelli approvati (600)
├── templates/                             # Prompt template riutilizzabili (700)
├── history/                               # Cronologia delle risposte salvate (700)
│   ├── history.lock                       # Lock (o history.lock.lockdir) per cronologia/batch/thread meta
│   ├── batch-errors.log                   # Registro errori delle esecuzioni --batch (600)
│   └── threads/                           # Storico conversazionale (.ndjson) (700)
│       └── <safe_thread_id>.ndjson        # Registro conversazione in NDJSON (600)
├── var/                                   # Processi e file di runtime isolati (700)
│   └── run/                               # Directory di runtime (0700)
│       └── locks/                         # Lock di concorrenza modelli/tmp/rate (0700)
│           ├── models.lock                # Lock per l'aggiornamento dei modelli
│           ├── tmp.lock                   # Lock per allocazione file temporanei
│           └── rate-<safe_thread_id>.lock # Lock del rate limiter per thread
├── tmp/                                   # Cartella temporanea sicura e isolata (0700)
│   ├── run.<XXXXXX>/                      # RUN_TMPDIR per-processo (payload, resp.json, err.log, gui_uploads/)
│   ├── b4l-cred-<profile>-<hex>.tmp       # File handover opt-in da --auth --out-auto (600; rimuovere dopo l'uso)
│   └── rates/                             # Tracciamento transazioni rate limiting (0700)
│       └── <safe_thread_id>/              # Timestamp per finestra scorrevole (30s)
├── local-extras/                          # Estensioni utente non gestite dal manifest (700)
│   └── providers/                         # Moduli provider locali utente (domain local:<name>) (700)
└── extras/                                # Componenti ed estensioni opzionali Vendor (700)
    ├── manifest.sha256                    # Manifesto dell'integrità crittografica (600)
    ├── manifest.sha256.sig                # Firma crittografica Ed25519 del manifesto (600)
    ├── official-ed25519.pub               # Chiave pubblica ufficiale per verifica firma (600)
    ├── auth/                              # Hub auth opzionale (auth-cli.sh 600, oauth_sts.py 600, README.md 600)
    ├── chat/                              # Interfaccia REPL TUI (tui-repl.sh 700, SPEC-TUI.md, langs/)
    ├── gui-py/                            # WebApp GUI Python 3.10+ (gui-py.sh 700, *.py, static/, langs/)
    ├── hooks/                             # Moduli hook opt-in (sml-gate.sh, sml-readme.md)
    ├── security/                          # Sicurezza OpenSSL (openssl-helper.sh 600, output-sanitizer.sh 700)
    ├── docs/                              # Documentazione (core-notes.sh, help.txt, manual-en.txt, manual-it.txt, bash4llm-completion.sh)
    ├── providers/                         # Provider Vendor (gemini.sh, huggingface.sh, mistral.sh, openrouter.sh)
    ├── session/                           # Gestore di sessione avanzato (session-engine.sh)
    └── templates/                         # Template inclusi (sml.txt)
```

---

## 4. Gestione Cifrata delle Credenziali (Security Vault `B4LV2`)

Se la cartella `extras/` è installata ed è presente `openssl` con supporto PBKDF2 (`enc -aes-256-cbc -pbkdf2`), è possibile archiviare le chiavi API in forma cifrata tramite il Vault integrato:

```sh
./bash4llm --vault
```

### Caratteristiche del Vault:
* **Cifratura `B4LV2` Encrypt-then-MAC**: Le chiavi master e di ripristino vengono protette in `keys.enc` e `keys.rec` mediante `pbkdf2-sha512` (`220000` iterazioni); il database segreti in `keys.dat` adotta derivazione separata delle chiavi via HMAC-SHA256 (RFC 2104) e verifica MAC a lunghezza costante prima di decifrare (`enc -d`). La passphrase viene passata su `-pass fd:3` (zero `env:` e zero `argv`), senza fallback PRNG deboli e con arresto *fail-closed* (`rc=17`) se manca PBKDF2.
* **Sblocco di sessione in RAM**: È possibile sbloccare il Vault per la sessione corrente della shell tramite sourcing a top-level:
  ```sh
  . ./bash4llm
  ```
  L'operazione esporta `_B4L_RT_CTX` nella shell corrente (caricando inoltre `bash4llm-completion.sh` su copia di staging verificata Ed25519) ed esegue la pulizia automatica delle funzioni interne via `_cleanup_sourced_env`.
* **Politiche di Sicurezza Avanzate**:
  * Per disattivare il caricamento dell'helper Vault, impostare `BASH4LLM_VAULT_ENABLED=0` (accetta esclusivamente `0` o `1`; altri valori causano `rc=15`).
  * Per rendere il Vault **obbligatorio** (vietando l'uso di chiavi da variabili d'ambiente non cifrate, prompt e token effimeri non-Vault da `--auth`), impostare `export BASH4LLM_REQUIRE_VAULT=1`.

---

## 5. Risoluzione dei Problemi (Troubleshooting)

Per ispezionare rapidamente errori di configurazione o codici di uscita, utilizzare `./bash4llm --check-config` ed `./bash4llm --explain-error <codice>`.

### Violazione delle Politiche di Sicurezza (Exit Code 17 - BASH4LLM_ERR_SEC)
Se lo script termina con codice di uscita `17`, è stata rilevata una violazione di sicurezza:
* **Permessi non restrittivi o proprietario errato**: File di configurazione o directory scrivibili da gruppo/altri o con UID diverso dall'utente corrente (`BASH4LLM_IGNORE_SEC_CHECKS` non viene onorata).
* **Symlink o Hardlink rilevato (`nlink != 1`)**: Presenza di symlink non ammessi (su macOS è consentito solo `/var -> private/var` con UID 0) oppure di file regolari con `nlink != 1` (ad es. copie create con `cp -l` o backup con hardlink).
* **Mount non conforme (WSL 2 / Cygwin)**: Su WSL 2 le directory gestite (`BASH4LLM_DIR`, ecc.) devono trovarsi su `ext4` o `tmpfs` (non su `drvfs`/`9p`/`virtiofs`); su Cygwin i percorsi UNC (`//`) vengono rifiutati.
* **Mancata corrispondenza Hash/Firma Ed25519 o OpenSSL senza `-rawin`**: File alterati in `extras/`, `manifest.sha256.sig` mancante/invalida, oppure assenza di OpenSSL con `-rawin` (es. su macOS installare `openssl@3`, su OpenBSD `pkg_add openssl`, su DragonFly `pkg install openssl`).
* **Violazione Policy Vault**: `BASH4LLM_REQUIRE_VAULT=1` attiva senza chiave nel Vault, richiesta di token effimero non-Vault tramite `--auth`, autenticazione fallita, oppure OpenSSL privo di supporto PBKDF2 (`B4LV2`).

Ripristino dei permessi POSIX standard sulla configurazione:
```sh
chmod 700 bash4llm.d bash4llm.d/config
chmod 600 bash4llm.d/config/config
```

### Blocco del Rate Limiter (`BASH4LLM_RATE_LIMIT`)
Quando `BASH4LLM_RATE_LIMIT` è impostato a un intero positivo, richiede `--thread <id>` (`rc=15` se omesso) e blocca le richieste oltre la soglia nella finestra di 30 secondi con `rc=17` (nota: `BASH4LLM_AUTH_TOKEN` viene rimossa con `unset` all'avvio e non aggira il limite). Per configurarlo:
```sh
export BASH4LLM_RATE_LIMIT=10  # Consente 10 richieste ogni 30 secondi per thread (richiede --thread)
```

### Errori di Runtime, Lock, `TMPDIR` readonly e Mode B (Exit Code 15 - BASH4LLM_ERR_TMP)
* **Timeout sui lock:** estendere i timeout con `BASH4LLM_LOCK_TIMEOUT_HISTORY=30`, `BASH4LLM_LOCK_TIMEOUT_MODELS=30`, `BASH4LLM_LOCK_TIMEOUT_TMP=30`.
* **`TMPDIR` marcata `readonly`:** non impostare `readonly TMPDIR` nella shell chiamante (provoca `rc=15`).
* **Streaming Mode B su OpenBSD:** `--stream` combinato con `--validate-sml` o `--validate-regex` richiede `head -c` / `ghead -c` (installare `coreutils` su OpenBSD).
* **Errori dell'hub opzionale `--auth`:** `--auth` non è combinabile con `--dry-run` (`rc=15`); il backend `oauth` (`oauth_sts.py`) richiede `python3 >= 3.10` (solo stdlib). `status` e `list-backends` restano utilizzabili anche se `python3` è assente.

---

## 6. Disinstallazione

Per rimuovere completamente il runtime, gli extras e l'eventuale virtualenv creato per la GUI, eliminare l'eseguibile e le directory dedicate:

```sh
rm -rf bash4llm.d
rm bash4llm
# Se creato un virtualenv isolato per --gui:
rm -rf ~/.venv
```

---

## 7. Licenza

Bash4LLM⁺ è rilasciato sotto licenza [**GNU GPL v3.0**](LICENSE).
