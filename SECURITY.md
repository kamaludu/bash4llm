[![Logo 320](docs/img/bash4llm320.png "Logo bash4llm")](README.md)

# Politica di Sicurezza per Bash4LLM⁺  🇮🇹 [🇬🇧](SECURITY-en.md)

Questo documento descrive il modello di minaccia, le assunzioni del filesystem, le mitigazioni di sicurezza integrate, le limitazioni note e le procedure per la segnalazione di vulnerabilità.

---

## 1. Versioni supportate

La manutenzione e il rilascio di patch di sicurezza vengono forniti esclusivamente per l'ultima versione stabile presente sul ramo `main` del repository (attualmente Core **`v2.9.0.0`**).

---

## 2. Modello di minaccia (Threat Model)

Bash4LLM⁺ è progettato per operare in contesti **single-user** controllati:
* Computer desktop e laptop personali (Linux, macOS con Homebrew Bash >= 4.0, FreeBSD/OpenBSD/NetBSD/DragonFly BSD).
* Server dedicati, nodi di calcolo privati o container a singolo proprietario.
* Terminali locali sandboxed come Termux su dispositivi Android personali *(unico ambiente finora testato empiricamente su `aarch64` / Bash 5.3.20 / `lockdir`; altri OS target `[UNKNOWN]`)*.
* Ambienti **WSL 2** su filesystem **Tier-1 (`ext4`/`tmpfs`)** o **Cygwin** (`acl`/`noacl`, senza percorsi UNC `//`).

Bash4LLM⁺ **non è progettato** per (e rifiuta esplicitamente):
* Ambienti server multi-tenant condivisi con utenti concorrenti dotati di accesso in scrittura alla directory di lavoro.
* Esecuzione da parte di `root` in contesti di rete esposti.
* **MSYS2 / MinGW / Git Bash** (`rc=15`), **Bash < 4.0** (incluso `/bin/bash 3.2` su macOS) o shell non-Bash (`rc=15`).
* Directory gestite (`BASH4LLM_DIR`, ecc.) su mount **WSL 2 Tier-2 (`drvfs`/`9p`/`virtiofs`)**, rifiutati *fail-closed* (`rc=17`).

### Assunzioni di sicurezza del filesystem
Il runtime presuppone che:
1. L'utente che esegue lo script sia l'esclusivo proprietario (UID numerico coincidente) della directory `bash4llm.d/` e dei relativi file, privi di permessi di scrittura per gruppo/altri, privi di symlink (unica eccezione macOS `/var -> private/var` con proprietà UID 0) e con **`nlink == 1` su ogni file regolare** (incompatibile con copie/backup basati su hardlink come `cp -l`).
2. I moduli esterni `vendor` in `extras/` provengano da fonti verificate, siano elencati in `extras/manifest.sha256` (*closed allowlist* durante `--install-extras`) e superino obbligatoriamente la firma **Ed25519** (`manifest.sha256.sig` + `official-ed25519.pub`). I moduli utente non firmati risiedono nel dominio separato `local-extras/` (`--provider local:<nome>`), verificati tramite `validate_path_security`.
3. Lo spazio di memoria RAM del processo utente non sia accessibile a utenze locali non privilegiate.

---

## 3. Mitigazioni di sicurezza integrate

### Redazione credenziali (`argv`), ambiente pulito (`_run_clean_env`) e HTTPS rigoroso
Tutte le chiamate HTTP sono convogliate in `_exec_curl_secure()`. Le chiavi API e gli header autorizzativi vengono scritti esclusivamente in un file temporaneo privato `0600` (`hdr_file` dentro `RUN_TMPDIR`/`BASH4LLM_TMPDIR`), passati a `curl` via `-H @"$hdr_file"` dentro un subshell ripulito (`_run_clean_env`, che rimuove le variabili non whitelisted e chiude i file descriptor `3` e `8`), ed eliminati subito dopo la richiesta; le credenziali **non compaiono mai in `argv`** (`ps aux` / `/proc/<pid>/cmdline`). Gli URL vengono validati da `_validate_provider_url()` imponendo `--max-redirs 0` e `--proto '=https'` (HTTP è consentito solo su loopback con `BASH4LLM_ALLOW_INSECURE_LOOPBACK=1`). All'avvio `BASH4LLM_AUTH_TOKEN` e le variabili ad alto rischio (`BASH_ENV`, `ENV`, `CDPATH`, `GLOBIGNORE`, `PS4`, ecc.) vengono rimosse tramite `unset`, e le variabili di chiave/vault non vengono esportate (`export -n`).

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
Al termine dell'inizializzazione del Core, `_lock_security_guards()` marca come `readonly -f` **55** funzioni critiche (tra cui `_exec_curl_secure`, `verify_module_integrity`, `_verify_path_no_symlinks`, `validate_path_security`, `atomic_write`, `check_local_rate_limit`, `read_secure_input`, `enforce_network_policy`, `execute_isolated_hook`, `_safe_copy_regular_file`, `_run_clean_env`, `_strip_secret_vars`, `_restore_trap_no_eval`, `_dispatch_auth_cli`, i helper mount/WSL2/Cygwin/lstat e gli 11 helper condivisi `_b4l_provider_*`), oltre alle variabili `BASH4LLM_STAT_BIN`, `BASH4LLM_STAT_DIALECT` e `BASH4LLM_HEAD_C_BIN`.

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
