[![Logo 320](docs/img/bash4llm320.png "Logo bash4llm")](README.md)

**[🇮🇹 Italiano](#politica-di-sicurezza-per-bash4llm-) / [🇬🇧 English](#security-policy-for-bash4llm-)**

# Politica di Sicurezza per Bash4LLM 🇮🇹

Questo documento descrive il modello di minaccia, le assunzioni del filesystem, le mitigazioni di sicurezza integrate, le limitazioni note e le procedure per la segnalazione di vulnerabilità.

---

## 1. Versioni supportate

La manutenzione e il rilascio di patch di sicurezza vengono forniti esclusivamente per l'ultima versione stabile presente sul ramo `main` del repository (attualmente Core **`v2.9.0.0`**).

---

## 2. Modello di minaccia (Threat Model)

Bash4LLM⁺ è progettato per operare in contesti **single-user** controllati:
* Computer desktop e laptop personali (Linux, macOS con Homebrew Bash >= 4.2, FreeBSD/OpenBSD/NetBSD/DragonFly BSD).
* Server dedicati, nodi di calcolo privati o container a singolo proprietario.
* Terminali locali sandboxed come Termux su dispositivi Android personali *(unico ambiente finora testato empiricamente su `aarch64` / Bash 5.3.20 / `lockdir`; altri OS target `[UNKNOWN]`)*.
* Ambienti **WSL 2** su filesystem **Tier-1 (`ext4`/`tmpfs`)** o **Cygwin** (`acl`/`noacl`, senza percorsi UNC `//`).

Bash4LLM⁺ **non è progettato** per (e rifiuta esplicitamente):
* Ambienti server multi-tenant condivisi con utenti concorrenti dotati di accesso in scrittura alla directory di lavoro.
* Esecuzione da parte di `root` in contesti di rete esposti.
* **MSYS2 / MinGW / Git Bash** (`rc=15`), **Bash < 4.2** (incluso `/bin/bash 3.2` su macOS) o shell non-Bash (`rc=15`).
* Directory gestite (`BASH4LLM_DIR`, ecc.) su mount **WSL 2 Tier-2 (`drvfs`/`9p`/`virtiofs`)**, rifiutati *fail-closed* (`rc=17`).

### Assunzioni di sicurezza del filesystem
Il runtime presuppone che:
1. L'utente che esegue lo script sia l'esclusivo proprietario (UID numerico coincidente) della directory `bash4llm.d/` e dei relativi file, privi di permessi di scrittura per gruppo/altri, privi di symlink (unica eccezione macOS `/var -> private/var` con proprietà UID 0) e con **`nlink == 1` su ogni file regolare** (incompatibile con copie/backup basati su hardlink come `cp -l`).
2. I moduli esterni `vendor` in `extras/` provengano da fonti verificate, siano elencati in `extras/manifest.sha256` (*closed allowlist* durante `--install-extras`) e superino obbligatoriamente la firma **Ed25519** (`manifest.sha256.sig` + `official-ed25519.pub`). I moduli utente non firmati risiedono nel dominio separato `local-extras/` (`--provider local:<nome>`), verificati tramite `validate_path_security`.
3. Lo spazio di memoria RAM del processo utente non sia accessibile a utenze locali non privilegiate.

---

## 3. Mitigazioni di sicurezza integrate

### Redazione credenziali (`argv`), ambiente pulito (`_run_clean_env`) e HTTPS rigoroso
Tutte le chiamate HTTP sono convogliate in `_exec_curl_secure()`. Le chiavi API e gli header autorizzativi vengono scritti esclusivamente in un file temporaneo privato `0600` (`hdr_file` dentro `RUN_TMPDIR`/`BASH4LLM_TMPDIR`), passati a `curl` via `-H @"$hdr_file"` tramite `_run_clean_env` (che esegue il binario risolto via POSIX `env -i` costruito *on-call* — senza `env -S` — azzerando variabili non whitelisted e funzioni esportate `BASH_FUNC_*` e chiudendo i file descriptor `3` e `8`), ed eliminati subito dopo la richiesta; le credenziali **non compaiono mai in `argv`** (`ps aux` / `/proc/<pid>/cmdline`). Gli URL vengono validati da `_validate_provider_url()` imponendo `--max-redirs 0` e `--proto '=https'` (HTTP è consentito solo su loopback con `BASH4LLM_ALLOW_INSECURE_LOOPBACK=1`). All'avvio `BASH4LLM_AUTH_TOKEN` e le variabili ad alto rischio (`BASH_ENV`, `ENV`, `CDPATH`, `GLOBIGNORE`, `PS4`, ecc.) vengono rimosse tramite `unset`, e le variabili di chiave/vault non vengono esportate (`export -n`).

### Prevenzione della Remote Code Execution (RCE)
Bash4LLM⁺ non valuta né esegue mai l'output testuale restituito dai modelli all'interno della shell. Nei moduli esterni l'uso della WebApp GUI applica inoltre `Content-Security-Policy: default-src 'none'`, `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store`, validazione Host/Origin/`Sec-Fetch-Site`/CSRF, zero `innerHTML` in `app.js`, blocco dell'option-injection sui parametri CLI e passaggio dei segreti al Core su `stdin` delimitati da NUL.

### Zero-Eval Integrale (`_restore_trap_no_eval`)
In conformità all'architettura del sistema ([Specifica Architetturale](docs/timeless/timeless-arc-spec.md)), il Core non contiene alcun costrutto `eval`: anche il ripristino dei signal handler avviene senza `eval` tramite `_restore_trap_no_eval()`. Il caricamento degli hook (`execute_isolated_hook`) e dei documenti (`_extract_notes_section`) impiega parser deterministici basati su whitelist e AWK.

### Isolamento dei file temporanei e divieto di runtime in `/tmp`
Tutti i dati applicativi, payload, header e risposte risiedono esclusivamente sotto `BASH4LLM_TMPDIR` / `RUN_TMPDIR` dentro `bash4llm.d/tmp/` (`0700` per directory, `0600` per file, `umask 077`); `_tmpf` e la validazione di avvio vietano `/tmp`, `/var/tmp`, `/dev/shm`, `/private/tmp`, `/data/local/tmp` e `$PREFIX/tmp` tramite `_is_forbidden_tmp_root()`. *(A livello di boot iniziale prima dell'uso applicativo, le sole probe stateless `_probe_mktemp_dir`/`_probe_stat_candidate` possono verificare la capacità di `mktemp -d` e `stat` creando ed eliminando subito una directory vuota `0700`)*.

### Caricamento isolato, snapshot Ed25519 obbligatorio e whitelist (Fail-Closed)
Tutti gli artefatti `vendor` in `extras/` vengono verificati da `verify_module_integrity()`: i moduli caricati/letti (provider, hook, `openssl-helper.sh`, `session-engine.sh`, `bash4llm-completion.sh`, `manual-*.txt`, `auth/auth-cli.sh`, `auth/oauth_sts.py`) vengono prima copiati in staging senza seguire symlink tramite `_safe_copy_regular_file()`, mentre gli entrypoint delegati via `exec bash` (`gui-py.sh`, `tui-repl.sh`) vengono verificati *in-place* prima di `exec`:
1. Controllo `validate_path_security()` su percorso, UID, permessi, symlink e `nlink == 1`.
2. Snapshot di `manifest.sha256`, `manifest.sha256.sig` e `official-ed25519.pub` in `BASH4LLM_TMPDIR`, verifica **sempre obbligatoria** della firma **Ed25519** (`_verify_manifest_signature` con OpenSSL `pkeyutl -rawin` o `ssh-keygen -Y verify`) e confronto SHA-256 univoco.
3. Per i provider esterni: controllo del contratto API (`BASH4LLM_SUPPORTED_PROVIDER_API=1`), rimozione delle variabili segrete (`_strip_secret_vars`) in subshell isolato e filtro whitelist delle funzioni esportate tramite `comm -13` (prevenzione *function hijacking*).

Qualsiasi firma assente/invalida, manomissione o violazione arresta l'esecuzione in modalità *fail-closed* con codice `17` (`BASH4LLM_ERR_SEC`).

### Protezione delle funzioni di guardia a runtime (`readonly -f`)
Al termine dell'inizializzazione del Core, `_lock_security_guards()` marca come `readonly -f` **54** funzioni critiche (tra cui `_exec_curl_secure`, `verify_module_integrity`, `_verify_path_no_symlinks`, `validate_path_security`, `atomic_write`, `check_local_rate_limit`, `read_secure_input`, `enforce_network_policy`, `execute_isolated_hook`, `_safe_copy_regular_file`, `_run_clean_env`, `_strip_secret_vars`, `_restore_trap_no_eval`, `_persist_output_file`, `_dispatch_auth_cli`, i helper mount/WSL2/Cygwin/lstat e gli 11 helper condivisi `_b4l_provider_*`), oltre alle variabili `BASH4LLM_STAT_BIN`, `BASH4LLM_STAT_DIALECT`, `BASH4LLM_HEAD_C_BIN` e `BASH4LLM_ENV_BIN`.

### Cifratura locale delle chiavi API (`B4LV2` Encrypt-then-MAC) ed enforcement Vault
Il modulo opzionale OpenSSL (`--vault`) protegge le chiavi API nello schema **`B4LV2` Encrypt-then-MAC**: chiave master e chiave di recupero cifrate in `keys.enc` / `keys.rec` (`pbkdf2-sha512`, `220000` iterazioni) e archivio dati cifrato in `keys.dat` con chiavi distinte derivate tramite HMAC-SHA256 (RFC 2104) e verifica MAC a lunghezza costante prima di `enc -d`. Le passphrase sono trasmesse via `-pass fd:3` (zero `env:`/`argv`), senza fallback PRNG deboli e con arresto *fail-closed* (`rc=17`) in assenza di PBKDF2. È supportato lo sblocco in RAM per sessione (`. ./bash4llm` con `_B4L_RT_CTX`) e l'obbligo rigoroso tramite `BASH4LLM_REQUIRE_VAULT=1`. Nella WebApp GUI le richieste di sblocco `/api/vault/unlock` sono protette da rate limiting e IPC `B4LV2` verso il Core verificato Ed25519; la GUI si arresta automaticamente dopo 30 minuti (`1800s`) di inattività.

### Anonimizzazione PII degli ID Thread (solo SHA-256)
Prima di qualsiasi operazione su disco, `anonymize_thread_id` valida l'identificativo (`thread_validate_id`, charset `[A-Za-z0-9._-]{1,128}`, esclusi `.` e `..`) e lo converte esclusivamente tramite **SHA-256** (`sha256sum`, `openssl` o `shasum`; il vecchio fallback MD5 è stato rimosso e l'assenza di un digest valido restituisce `rc=17`).

### Rate Limiting locale a finestra scorrevole
`check_local_rate_limit` applica un limite configurabile (`BASH4LLM_RATE_LIMIT`, finestra di 30 secondi per thread sotto `tmp/rates/` protetto da `lock_exec`). Se impostato a un intero positivo richiede `--thread` (`rc=15` se mancante) e blocca il superamento della soglia con `rc=17` (`BASH4LLM_AUTH_TOKEN` viene eliminata all'avvio e non aggira mai il limite).

### Validazione dell'input file e filtro byte binari / UTF-8
Prima di elaborare file letti tramite `-f`, `--batch` o flussi JSON/stdin (entro `BASH4LLM_MAX_INPUT_BYTES`, default 10 MiB), `validate_file_input` verifica che i dati non contengano byte NUL, caratteri di controllo C0/C1, Bidi override o sequenze UTF-8 malformate, bloccando le anomalie (`rc=17`). Gli argomenti posizionali da riga di comando non vengono mai interpretati come percorsi di file.

### Sanitizzazione Output, Streaming Mode A/B ed Estensioni Deterministiche
Il flag `--sanitize` esegue il filtro nativo stateful del Core `_sanitize_ecma48_utf8` (ECMA-48, C0/C1, Bidi e UTF-8 RFC 3629), mentre `extras/security/output-sanitizer.sh` è disponibile separatamente come post-filtro opt-in. Il Core supporta inoltre `--validate-sml` (SML v2.0), `--validate-regex`, streaming Mode A (`20 MiB`) e Mode B (`10 MiB` con `head`/`ghead -c`), hook esplicito opt-in `BASH4LLM_HOOK_MODULE=sml-gate` e `--json-diagnostics`.

### Gestione sicura dell'input interattivo su TTY
L'inserimento manuale delle chiavi API avviene su `/dev/tty` tramite `read_secure_input` con eco disabilitato (`stty -echo` ripristinato su `EXIT`/`INT`/`TERM`). La chiave acquisita resta non esportata (`export -n`) nella sola memoria del processo attivo (esportata solo temporaneamente nei wrapper provider in `_with_scoped_provider_key_export`, mai propagata a `_run_clean_env`) e non viene mai scritta in file di cronologia della shell.

### Locking portabile (`flock` vs `lockdir`)
Su Linux, WSL 2 e Cygwin la concorrenza è gestita con `flock`; su Termux (Android), macOS e BSD viene usato il meccanismo atomico basato su directory (`mkdir` `.lockdir`) con recupero dei lock stantii verificato per PID e identità del file.

---

## 4. Limitazioni note

* **Finestra di gara su filesystem POSIX (TOCTOU) e limiti pure-Bash:** In pure Bash non sono disponibili primitive atomiche kernel-level come `openat2`/`O_NOFOLLOW`/`fstat` o `renameat2`; una finestra teorica TOCTOU rimane pertanto aperta contro processi concorrenti dello stesso UID o `root`, così come limiti residui in `.lockdir` (riuso PID o `kill -0` cross-UID `EPERM`) e sui placeholder NTFS cloud-only su Windows (`[NOT_VERIFIABLE]`). Il rischio è mitigato tramite directory `0700`, verifiche `dev|ino`, `_safe_copy_regular_file` e snapshot su copia di staging `0600`.
* **Incompatibilità con hardlink (`nlink != 1`):** `validate_path_security` rifiuta file regolari con `nlink != 1` (interrompendo eventuali backup o deduplicazioni basate su `cp -l` / `rsync --link-dest` nelle cartelle gestite).
* **Debug e conservazione di `RUN_TMPDIR`:** `--debug` (`DEBUG=1`) applica comunque la redazione dei payload (`_redact_payload_summary`) e ripulisce `RUN_TMPDIR` all'uscita; la conservazione dei temporanei avviene **solo** impostando esplicitamente `DEBUG_PRESERVE=1` (da evitare in produzione).
* **Copertura di test multipiattaforma:** Ad oggi il comportamento è stato verificato su **Termux `aarch64` (Bash 5.3.20 / `lockdir`)**; l'esecuzione su Linux, macOS, WSL 2, Cygwin e BSD è classificata `[UNKNOWN]`.
* **Modello di fiducia Ed25519 senza pinning (`official-ed25519.pub`):** Il Core **non** incorpora una chiave pubblica *pinned* (in uno script Bash modificabile localmente creerebbe falsa sicurezza). La verifica SHA-256 + Ed25519 tutela l'**integrità interna** del bundle rispetto alla chiave pubblica installata, **non** la provenienza contro chi possa sostituire congiuntamente `bash4llm`, oppure `manifest.sha256` + `.sig` + `official-ed25519.pub`. Verifica sempre il fingerprint SHA-256 della chiave pubblica *out-of-band* su un canale ufficiale indipendente (il fingerprint stampato da `--install-extras` è attendibile solo su un Core integro) e applica le protezioni OS della Sezione 6. In caso di rotazione della chiave, confronta vecchio e nuovo fingerprint nella release ufficiale.
* **Limiti dell'hub di autenticazione e dei token effimeri (`./bash4llm --auth`, `extras/auth/auth-cli.sh`, `extras/auth/oauth_sts.py`):** L'invocazione via `./bash4llm --auth` verifica `auth-cli.sh` e `oauth_sts.py` su copia di staging (Ed25519 + SHA-256, senza pinning nel Core) e preserva `BASH4LLM_REQUIRE_VAULT=1` tramite `_run_clean_env()`. I token effimeri non sono salvati nel Vault `B4LV2` (che accetta solo chiavi statiche e ha priorità sulle env var) e gli eventuali `refresh_token` sono sempre scartati. `config/auth-defaults.json` (`0600`) memorizza esclusivamente metadati pubblici opt-in (`client_id`, `scope`, `redirect_uri`), mai segreti. Rischi residui: esposizione in `/proc/<pid>/environ` del processo `bash4llm` chiamante (stesso UID/`root`) finché non sarà attivo il canale IPC `B4LA1` su FD/pipe, file temporaneo `hdr_file` (`0600`) scritto da `_exec_curl_secure()` durante `curl`, possibile DNS rebinding tra validazione `getaddrinfo()` e richiesta `urllib` sugli endpoint personalizzati `generic-*`, immutabilità di `str`/`bytes` nell'heap CPython, assenza di pulizia dopo `SIGKILL`/OOM e impossibilità di garantire cancellazione fisica su storage flash/F2FS/COW/swap.

---

## 5. Raccomandazioni per la configurazione sicura

1. **Installazione in directory utente riservata (su WSL 2 rigorosamente su partizione `ext4`/`tmpfs`):**
   ```sh
   mkdir -p "$HOME/.local/bin"
   cp bash4llm "$HOME/.local/bin/"
   chmod 700 "$HOME/.local/bin/bash4llm"
   ```
2. **Permessi restrittivi sulla cartella di dati:**
   ```sh
   chmod 700 "$HOME/bash4llm.d" "$HOME/bash4llm.d/config"
   chmod 600 "$HOME/bash4llm.d/config/config"
   ```
3. **Attivazione delle policy di sicurezza consigliate:**
   ```sh
   export BASH4LLM_REQUIRE_VAULT=1  # Forza l'uso esclusivo del Vault cifrato B4LV2
   export BASH4LLM_RATE_LIMIT=10    # Limita a 10 richieste ogni 30s (richiede --thread)
   ```
   *(La firma Ed25519 del manifesto `extras/` è sempre obbligatoria nel Core `v2.9.0.0`, senza necessità di variabili aggiuntive).*
4. **Verifica periodica di configurazione e diagnostica TLS/sistema:**
   ```sh
   ./bash4llm --check-config
   ./bash4llm --diagnostics
   ```

---

## 6. Protezione dell'eseguibile principale

Per prevenire modifiche non autorizzate allo script principale da parte di processi non privilegiati nel sistema, è possibile applicare i seguenti permessi e controlli di immutabilità:

### Linux (GNU/Linux)
```bash
sudo chown root:root /path/to/bash4llm
sudo chmod 755 /path/to/bash4llm
sudo chattr +i /path/to/bash4llm
```

### macOS / BSD
```bash
sudo chown root:wheel /path/to/bash4llm
sudo chmod 755 /path/to/bash4llm
sudo chflags schg /path/to/bash4llm
```

### Termux (Android)
```bash
chmod 500 ~/bash4llm
```

### WSL 2 / Cygwin
```bash
setfacl -b /path/to/bash4llm 2>/dev/null
chmod 755 /path/to/bash4llm
```
* Su **WSL 2**, tutte le directory gestite (`BASH4LLM_DIR`, ecc.) devono risiedere su filesystem Tier-1 (`ext4` o `tmpfs`, es. `~`); i mount `drvfs`/`9p`/`virtiofs` vengono rifiutati (`rc=17`). Su **Cygwin**, i path UNC (`//`) sono respinti e `BASH4LLM_IGNORE_SEC_CHECKS` non è onorata (la de-escalation a `WARN` si applica solo automaticamente a mount non-POSIX ammessi come WSL 2 Tier-2 senza `metadata` o Cygwin `noacl`/FAT).

---

## 7. Segnalazione di vulnerabilità (Responsible Disclosure)

In caso di individuazione di potenziali vulnerabilità di sicurezza nel Core o nei moduli estesi, si prega di inviare una segnalazione riservata.

* **Email:** `opensource@cevangel.anonaddy.me`
* **Oggetto:** `[Bash4LLM Security Report]`

Informazioni richieste nella segnalazione:
1. Descrizione tecnica della vulnerabilità.
2. Procedura di riproduzione o Proof of Concept (PoC).
3. Valutazione dell'impatto ed eventuali proposte di correzione.

L'analisi iniziale verrà avviata entro 72 ore dalla ricezione della segnalazione, coordinando il rilascio della patch prima di qualsiasi divulgazione pubblica.

---

# Security Policy for Bash4LLM 🇬🇧

This document describes the threat model, filesystem assumptions, built-in security mitigations, known limitations, and procedures for vulnerability reporting.

---

## 1. Supported versions

Maintenance and security patch releases are provided exclusively for the latest stable version on the `main` branch of the repository (currently Core **`v2.9.0.0`**).

---

## 2. Threat Model

Bash4LLM⁺ is designed to operate in controlled **single-user** contexts:
* Personal desktop computers and laptops (Linux, macOS with Homebrew Bash >= 4.2, FreeBSD/OpenBSD/NetBSD/DragonFly BSD).
* Dedicated servers, private compute nodes, or single-owner containers.
* Sandboxed local terminals such as Termux on personal Android devices *(the only environment empirically tested so far on `aarch64` / Bash 5.3.20 / `lockdir`; other target OSes `[UNKNOWN]`)*.
* **WSL 2** environments on **Tier-1 (`ext4`/`tmpfs`)** filesystems or **Cygwin** (`acl`/`noacl`, without UNC `//` paths).

Bash4LLM⁺ is **not designed** for (and explicitly rejects):
* Shared multi-tenant server environments where concurrent users have write access to the working directory.
* Execution by `root` in exposed network contexts.
* **MSYS2 / MinGW / Git Bash** (`rc=15`), **Bash < 4.2** (including macOS `/bin/bash 3.2`), or non-Bash shells (`rc=15`).
* Managed directories (`BASH4LLM_DIR`, etc.) on **WSL 2 Tier-2 (`drvfs`/`9p`/`virtiofs`)** mounts, rejected fail-closed (`rc=17`).

### Filesystem security assumptions
The runtime assumes that:
1. The user executing the script is the exclusive owner (matching numeric UID) of `bash4llm.d/` and its files, with no group/world write permissions, no symlinks (sole controlled exception on macOS for `/var -> private/var` owned by UID 0), and **`nlink == 1` on every regular file** (incompatible with hardlink-based copies/backups such as `cp -l`).
2. External `vendor` modules in `extras/` originate from verified sources, appear in `extras/manifest.sha256` (closed allowlist during `--install-extras`), and pass mandatory **Ed25519** signature verification (`manifest.sha256.sig` + `official-ed25519.pub`). Unsigned user modules reside in the separate `local-extras/` domain (`--provider local:<name>`), verified via `validate_path_security`.
3. The RAM memory space of the user process is not accessible to unprivileged local users.

---

## 3. Built-in security mitigations

### Credential redaction (`argv`), clean environment (`_run_clean_env`), and strict HTTPS
All HTTP calls are routed through `_exec_curl_secure()`. API keys and authorization headers are written exclusively to a private `0600` temp file (`hdr_file` inside `RUN_TMPDIR`/`BASH4LLM_TMPDIR`), passed to `curl` via `-H @"$hdr_file"` through `_run_clean_env` (which runs the resolved binary via POSIX `env -i` built on-call—without `env -S`—dropping non-whitelisted variables and exported `BASH_FUNC_*` functions and closing file descriptors `3` and `8`), and removed immediately after the request; credentials **never appear in `argv`** (`ps aux` / `/proc/<pid>/cmdline`). URLs are validated by `_validate_provider_url()` enforcing `--max-redirs 0` and `--proto '=https'` (HTTP is permitted on loopback only when `BASH4LLM_ALLOW_INSECURE_LOOPBACK=1`). At startup, `BASH4LLM_AUTH_TOKEN` and high-risk variables (`BASH_ENV`, `ENV`, `CDPATH`, `GLOBIGNORE`, `PS4`, etc.) are removed via `unset`, and key/vault variables remain unexported (`export -n`).

### Prevention of Remote Code Execution (RCE)
Bash4LLM⁺ never evaluates or executes model text output inside the shell. When using the optional WebApp GUI module, security headers further enforce `Content-Security-Policy: default-src 'none'`, `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store`, Host/Origin/`Sec-Fetch-Site`/CSRF validation, zero `innerHTML` usage in `app.js`, CLI option-injection blocking, and NUL-delimited `stdin` secret passing to the Core.

### Full Zero-Eval Design (`_restore_trap_no_eval`)
In accordance with the system architecture ([Architecture Specification](docs/timeless/timeless-arc-spec.md)), the Core contains zero `eval` constructs: signal trap restoration also operates without `eval` via `_restore_trap_no_eval()`. Hook execution (`execute_isolated_hook`) and documentation parsing (`_extract_notes_section`) rely on deterministic whitelist and AWK parsers.

### Temporary file isolation and runtime prohibition on `/tmp`
All application data, payloads, headers, and responses reside strictly under `BASH4LLM_TMPDIR` / `RUN_TMPDIR` inside `bash4llm.d/tmp/` (`0700` directories, `0600` files, `umask 077`); `_tmpf` and startup checks forbid `/tmp`, `/var/tmp`, `/dev/shm`, `/private/tmp`, `/data/local/tmp`, and `$PREFIX/tmp` via `_is_forbidden_tmp_root()`. *(During initial startup before runtime use, only the stateless boot probes `_probe_mktemp_dir`/`_probe_stat_candidate` test `mktemp -d` and `stat` capability by creating and immediately removing an empty `0700` directory).*

### Isolated module loading, mandatory Ed25519 snapshot, and whitelist (Fail-Closed)
All `vendor` artifacts in `extras/` are verified by `verify_module_integrity()`: sourced/read modules (providers, hooks, `openssl-helper.sh`, `session-engine.sh`, `bash4llm-completion.sh`, `manual-*.txt`, `auth/auth-cli.sh`, `auth/oauth_sts.py`) are copied to staging first without following symlinks via `_safe_copy_regular_file()`, whereas `exec bash`-delegated entrypoints (`gui-py.sh`, `tui-repl.sh`) are verified in-place prior to `exec`:
1. `validate_path_security()` check on path, UID, permissions, symlinks, and `nlink == 1`.
2. Snapshot of `manifest.sha256`, `manifest.sha256.sig`, and `official-ed25519.pub` inside `BASH4LLM_TMPDIR`, **always mandatory** **Ed25519** signature verification (`_verify_manifest_signature` via OpenSSL `pkeyutl -rawin` or `ssh-keygen -Y verify`), and unique SHA-256 verification.
3. For external providers: API contract check (`BASH4LLM_SUPPORTED_PROVIDER_API=1`), secret stripping (`_strip_secret_vars`) in an isolated subshell, and function whitelist filtering via `comm -13` (preventing function hijacking).

Any missing/invalid signature, tampering, or policy violation halts execution fail-closed with exit code `17` (`BASH4LLM_ERR_SEC`).

### Protection of runtime guard functions (`readonly -f`)
At the end of Core initialization, `_lock_security_guards()` marks **54** critical functions as `readonly -f` (including `_exec_curl_secure`, `verify_module_integrity`, `_verify_path_no_symlinks`, `validate_path_security`, `atomic_write`, `check_local_rate_limit`, `read_secure_input`, `enforce_network_policy`, `execute_isolated_hook`, `_safe_copy_regular_file`, `_run_clean_env`, `_strip_secret_vars`, `_restore_trap_no_eval`, `_persist_output_file`, `_dispatch_auth_cli`, mount/WSL2/Cygwin/lstat helpers, and the 11 shared `_b4l_provider_*` helpers), along with `BASH4LLM_STAT_BIN`, `BASH4LLM_STAT_DIALECT`, `BASH4LLM_HEAD_C_BIN`, and `BASH4LLM_ENV_BIN`.

### Local API key encryption (`B4LV2` Encrypt-then-MAC) and Vault enforcement
The optional OpenSSL module (`--vault`) protects API keys under a **`B4LV2` Encrypt-then-MAC** scheme: master and recovery keys encrypted in `keys.enc` / `keys.rec` (`pbkdf2-sha512`, `220000` iterations) and encrypted data store in `keys.dat` with separate keys derived via HMAC-SHA256 (RFC 2104) and constant-time MAC verification prior to `enc -d`. Passphrases are passed via `-pass fd:3` (zero `env:`/`argv`), with zero weak PRNG fallbacks and fail-closed exit (`rc=17`) if PBKDF2 is unavailable. Supports in-RAM session unlock (`. ./bash4llm` with `_B4L_RT_CTX`) and strict enforcement via `BASH4LLM_REQUIRE_VAULT=1`. In the WebApp GUI, `/api/vault/unlock` is rate-limited and runs `B4LV2` IPC via the Ed25519-verified Core; the GUI shuts down automatically after 30 minutes (`1800s`) of inactivity.

### PII anonymization of Thread IDs (SHA-256 only)
Before any disk operation, `anonymize_thread_id` validates the identifier (`thread_validate_id`, charset `[A-Za-z0-9._-]{1,128}`, excluding `.` and `..`) and converts it strictly via **SHA-256** (`sha256sum`, `openssl`, or `shasum`; the legacy MD5 fallback has been removed and missing SHA-256 tooling returns `rc=17`).

### Local sliding-window Rate Limiting
`check_local_rate_limit` enforces a configurable limit (`BASH4LLM_RATE_LIMIT`, 30-second window per thread under `tmp/rates/` protected by `lock_exec`). When set to a positive integer, `--thread` is required (`rc=15` if missing) and exceeding the threshold blocks execution with `rc=17` (`BASH4LLM_AUTH_TOKEN` is unset at startup and never bypasses rate limits).

### File input validation and binary / UTF-8 filtering
Before processing files read via `-f`, `--batch`, or JSON/stdin inputs (bounded by `BASH4LLM_MAX_INPUT_BYTES`, default 10 MiB), `validate_file_input` checks that the input contains no NUL bytes, C0/C1 control characters, Bidi overrides, or malformed UTF-8 sequences, blocking anomalies (`rc=17`). Positional CLI arguments are never treated as file paths.

### Output Sanitization, Mode A/B Streaming, and Deterministic Extensions
The `--sanitize` flag runs the Core's built-in stateful `_sanitize_ecma48_utf8` filter (ECMA-48, C0/C1, Bidi, and RFC 3629 UTF-8), while `extras/security/output-sanitizer.sh` is available separately as an opt-in post-filter. The Core also supports `--validate-sml` (SML v2.0), `--validate-regex`, Mode A (`20 MiB`) and Mode B (`10 MiB` with `head`/`ghead -c`) streaming, explicit opt-in hook `BASH4LLM_HOOK_MODULE=sml-gate`, and `--json-diagnostics`.

### Secure interactive input handling on TTY
Manual API key entry occurs on `/dev/tty` via `read_secure_input` with terminal echo disabled (`stty -echo` restored on `EXIT`/`INT`/`TERM`). The captured key remains unexported (`export -n`) in the active process memory only (temporarily exported solely around provider calls in `_with_scoped_provider_key_export`, never propagated to `_run_clean_env`) and is never written to shell history files.

### Portable locking (`flock` vs `lockdir`)
On Linux, WSL 2, and Cygwin, concurrency uses `flock`; on Termux (Android), macOS, and BSD, an atomic directory-based mechanism (`mkdir` `.lockdir`) is used with PID and file-identity-verified stale lock recovery.

---

## 4. Known limitations

* **POSIX filesystem race window (TOCTOU) and pure-Bash limits:** Pure Bash lacks kernel-level atomic primitives such as `openat2`/`O_NOFOLLOW`/`fstat` or `renameat2`; a theoretical TOCTOU window therefore remains open against concurrent same-UID or `root` processes, alongside residual limits in `.lockdir` (PID reuse or cross-UID `kill -0` `EPERM`) and cloud-only dehydrated NTFS placeholders on Windows (`[NOT_VERIFIABLE]`). Risk is mitigated via `0700` directories, `dev|ino` checks, `_safe_copy_regular_file`, and `0600` staging snapshots.
* **Hardlink incompatibility (`nlink != 1`):** `validate_path_security` rejects regular files with `nlink != 1` (breaking backups or deduplication using `cp -l` / `rsync --link-dest` inside managed folders).
* **Debug mode and `RUN_TMPDIR` preservation:** `--debug` (`DEBUG=1`) still redacts payload summaries (`_redact_payload_summary`) and cleans up `RUN_TMPDIR` on exit; temporary files are preserved **only** when `DEBUG_PRESERVE=1` is explicitly set (avoid in production).
* **Cross-platform test coverage:** Runtime behavior has so far been verified on **Termux `aarch64` (Bash 5.3.20 / `lockdir`)**; execution on Linux, macOS, WSL 2, Cygwin, and BSD is classified `[UNKNOWN]`.
* **Ed25519 trust model without pinning (`official-ed25519.pub`):** The Core does **not** embed a pinned public key (pinning inside a locally editable Bash script would create a false sense of security). SHA-256 + Ed25519 verification protects **internal bundle integrity** against the installed public key, **not** origin provenance against an attacker able to jointly replace `bash4llm` or `manifest.sha256` + `.sig` + `official-ed25519.pub`. Always verify the public key SHA-256 fingerprint out-of-band against an independent official channel (the fingerprint printed by `--install-extras` is trustworthy only on an unmodified Core) and apply the OS protections in Section 6. During key rotation, verify both old and new fingerprints in the official release.
* **Authentication hub and ephemeral token limits (`./bash4llm --auth`, `extras/auth/auth-cli.sh`, `extras/auth/oauth_sts.py`):** Invocation via `./bash4llm --auth` verifies `auth-cli.sh` and `oauth_sts.py` on a staging copy (Ed25519 + SHA-256, without pinning in the Core) and preserves `BASH4LLM_REQUIRE_VAULT=1` through `_run_clean_env()`. Ephemeral tokens are not stored in the `B4LV2` Vault (which accepts static keys only and takes priority over env vars), and any `refresh_token` is always discarded. `config/auth-defaults.json` (`0600`) stores opt-in public metadata only (`client_id`, `scope`, `redirect_uri`), never secrets. Residual risks: exposure in `/proc/<pid>/environ` of the calling `bash4llm` process (same UID/`root`) until the `B4LA1` FD/pipe IPC channel is active, `hdr_file` (`0600`) temporary file written by `_exec_curl_secure()` during `curl`, potential DNS rebinding between `getaddrinfo()` validation and the `urllib` request on custom `generic-*` endpoints, immutability of `str`/`bytes` on the CPython heap, lack of cleanup on `SIGKILL`/OOM, and inability to guarantee physical block erasure on flash/F2FS/COW/swap storage.

---

## 5. Recommendations for secure configuration

1. **Installation in reserved user directory (strictly on an `ext4`/`tmpfs` partition on WSL 2):**
   ```sh
   mkdir -p "$HOME/.local/bin"
   cp bash4llm "$HOME/.local/bin/"
   chmod 700 "$HOME/.local/bin/bash4llm"
   ```
2. **Restrictive permissions on data folder:**
   ```sh
   chmod 700 "$HOME/bash4llm.d" "$HOME/bash4llm.d/config"
   chmod 600 "$HOME/bash4llm.d/config/config"
   ```
3. **Activation of recommended security policies:**
   ```sh
   export BASH4LLM_REQUIRE_VAULT=1  # Forces exclusive use of the B4LV2 encrypted Vault
   export BASH4LLM_RATE_LIMIT=10    # Limits to 10 requests per 30s (requires --thread)
   ```
   *(Ed25519 signature verification of the `extras/` manifest is always mandatory in Core `v2.9.0.0`, requiring no extra toggle).*
4. **Periodic configuration check and system/TLS diagnostics:**
   ```sh
   ./bash4llm --check-config
   ./bash4llm --diagnostics
   ```

---

## 6. Protection of main executable

To prevent unauthorized modifications to the main script by unprivileged processes in the system, appropriate permissions and immutability controls can be applied:

### Linux (GNU/Linux)
```bash
sudo chown root:root /path/to/bash4llm
sudo chmod 755 /path/to/bash4llm
sudo chattr +i /path/to/bash4llm
```

### macOS / BSD
```bash
sudo chown root:wheel /path/to/bash4llm
sudo chmod 755 /path/to/bash4llm
sudo chflags schg /path/to/bash4llm
```

### Termux (Android)
```bash
chmod 500 ~/bash4llm
```

### WSL 2 / Cygwin
```bash
setfacl -b /path/to/bash4llm 2>/dev/null
chmod 755 /path/to/bash4llm
```
* On **WSL 2**, all managed directories (`BASH4LLM_DIR`, etc.) must reside on a Tier-1 filesystem (`ext4` or `tmpfs`, e.g., under `~`); `drvfs`/`9p`/`virtiofs` mounts are rejected (`rc=17`). On **Cygwin**, UNC paths (`//`) are rejected and `BASH4LLM_IGNORE_SEC_CHECKS` is ignored (de-escalation to `WARN` applies automatically only on permitted non-POSIX mounts such as WSL 2 Tier-2 without `metadata` or Cygwin `noacl`/FAT).

---

## 7. Vulnerability reporting (Responsible Disclosure)

In case of discovering potential security vulnerabilities in the Core or extended modules, please send a confidential report.

* **Email:** `opensource@cevangel.anonaddy.me`
* **Subject:** `[Bash4LLM Security Report]`

Information required in the report:
1. Technical description of the vulnerability.
2. Reproduction procedure or Proof of Concept (PoC).
3. Impact assessment and any proposed remediation.

Initial analysis will be initiated within 72 hours of receiving the report, coordinating patch release prior to any public disclosure.
