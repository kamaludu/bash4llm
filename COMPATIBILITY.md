[![Logo 320](docs/img/bash4llm320.png "Logo bash4llm")](README.md)

# Bash4LLM COMPATIBILITY

📱 💻 🖥️ 

**[🇮🇹 Italiano](#-sezione-italiana) / [🇬🇧 English](#-english-section)**

---

### 🇮🇹 Sezione Italiana

## Bash4LLM⁺ (Core) — Compatibilità OS, Requisiti e Modalità Operative

- **Componente:** Core `bash4llm` `v2.9.0.0` (`2026-12-20`, API provider `v1`)
- **Licenza:** `GPL-3.0-or-later` — Copyright (C) 2026 Cristian Evangelisti
- **Aggiornamento documento:** `2026-12-30`
- **Perimetro:** questo documento riguarda **solo il Core `bash4llm`**. I moduli opzionali in `extras/` (Vault, TUI, WebApp GUI, Session Engine, provider aggiuntivi, hook) possono richiedere requisiti ulteriori rispetto alla baseline qui descritta.
- **Natura del documento:** guida tecnica per l'utente finale. **Non** costituisce certificazione di conformità o di sicurezza.

---

### 1. Installazione rapida per sistema operativo

Trova il tuo sistema operativo per vedere subito cosa installare per il **Core `bash4llm`**.

| Sistema Operativo | Comando / pacchetti per il Core | Nota essenziale |
| :--- | :--- | :--- |
| **Android (Termux)** *(storage privato app)* | `pkg install bash coreutils findutils gawk sed grep curl jq ca-certificates openssl-tool` | `openssl-tool` serve solo per la verifica firme degli extras opzionali o come fallback SHA-256. Non serve `util-linux` (`flock` non è usato su Termux). |
| **Debian / Ubuntu** (`x86_64`, `aarch64`) | `sudo apt install bash coreutils findutils mawk sed grep curl jq util-linux ca-certificates` | Aggiungere `openssl` se si verificano extras firmati. Su **Ubuntu 26.04**, `coreutils` è un metapacchetto che installa di default `rust-coreutils` (opzionale: `coreutils-from-gnu` per la suite GNU completa). |
| **Fedora** | `sudo dnf install bash coreutils findutils gawk sed grep curl jq util-linux ca-certificates` | Aggiungere `openssl` se si verificano extras firmati. |
| **macOS** *(Apple Silicon / Intel)* | `brew install bash jq curl` | Mettere il `bin` di Homebrew **prima** di `/bin` nel `PATH` (`/bin/bash 3.2` è escluso). Aggiungere `brew install openssl@3` per verificare extras firmati (`-rawin`). |
| **Windows — WSL 2** | Stessi pacchetti `apt` / `dnf` della distro Linux installata | Le directory di lavoro di `bash4llm` **devono** risiedere su `ext4` o `tmpfs` (Tier-1); `drvfs`, `9p` e `virtiofs` sono rifiutati. |
| **Windows — Cygwin** | Da `setup`: `bash`, `coreutils`, `findutils`, `gawk`, `sed`, `grep`, `curl`, `jq`, `util-linux`, `ca-certificates` | Aggiungere `openssl` se si verificano extras firmati. Usare script/file con **fine riga LF (Unix)**. I percorsi UNC `//server/share` sono rifiutati. |
| **OpenBSD `7.9` / `8.0`** (`amd64`) | `pkg_add bash jq curl base64 coreutils openssl` | `coreutils` serve per `ghead -c` (streaming Modalità B); `openssl` fornisce `eopenssl` per firme Ed25519 `-rawin`. |
| **FreeBSD `>= 14`** | `pkg install bash jq curl` | Aggiungere `base64` se assente; aggiungere `openssl` se il base system è `< 1.1.1` o privo di `-rawin`. |
| **NetBSD `>= 10`** | `pkgin install bash jq curl` | Aggiungere `base64` e `mozilla-rootcerts` su installazioni minimali. |
| **DragonFly BSD** | `pkg install bash jq curl` | Aggiungere `base64` se assente e `openssl` se servono firme Ed25519 `-rawin`. |

#### Ambienti esclusi
- Shell non-Bash (`sh`, `dash`, `zsh`, ecc.) → `rc=15`.
- `Bash < 4.0` (incluso `/bin/bash 3.2` di sistema su macOS) → `rc=15`.
- `MSYS2` / `MinGW` / `Git Bash` (`uname -s` contenente `MSYS` o `MINGW`) → `rc=15`.
- `WSL 2` con directory gestite su `drvfs`, `9p`, `virtiofs` o filesystem non classificabile → `rc=17`.
- `Cygwin` con percorsi UNC `//server/share` → `rc=17`.

*Nota: per il grado effettivo di verifica raggiunto su ciascuna piattaforma vedi la **Sezione 5 — Stato di verifica per piattaforma** in fondo al documento.*

---

### 2. Baseline del Core: requisiti e raggruppamento pacchetti

Questa sezione elenca l'esatta **baseline fornita/richiesta dal Core** (utile anche per determinare cosa richieda in più un eventuale modulo opzionale in `extras/`).

#### 2.1 Obbligatori all'avvio (Core standalone)
- **Interprete:** `bash >= 4.0`.
- **Builtin shell:** `printf` (verificato con `command -v printf`).
- **30 eseguibili fisici nel `PATH`** (verificati con `type -P`, rifiuta alias/funzioni/builtin):
  - **23 da `coreutils`:** `mktemp`, `base64`, `tr`, `sort`, `head`, `wc`, `tee`, `date`, `mv`, `chmod`, `cp`, `rm`, `cat`, `basename`, `dirname`, `id`, `mkdir`, `touch`, `sleep`, `uname`, `cut`, `tail`, `fold`.
  - **1 da `findutils`:** `find`.
  - **6 pacchetti singoli:** `bash`, `jq`, `curl`, `awk` (`mawk` o `gawk`), `sed`, `grep`.
- **Utility `stat`** (cercata in ordine `stat` → `gnustat` → `gstat`, dialetto GNU `-c` oppure BSD `-f` con `%p`):
  - Verifica al boot `lstat` su `/` (8 campi numerici, `%F`/`%HT`, permessi simbolici a 10 caratteri `%A`/`%Sp`, owner `%U`/`%Su`, **conteggio hardlink `%h` GNU / `%l` BSD**), messaggio `ENOENT` in `LC_ALL=C` e self-test symlink `lstat` se `ln` è presente nel `PATH`.
  - `BASH4LLM_STAT_BIN` e `BASH4LLM_STAT_DIALECT` non devono essere pre-impostate come `readonly` (`rc=15`).
- **Probe funzionali eseguite al boot:**
  - `jq >= 1.6` con `--rawfile` funzionante (**raccomandato `jq >= 1.8.2`** per `CVE-2026-49839`);
  - `sed -E` (regex estese);
  - `fold -w 64` (usato da `b64decode()`);
  - `mktemp -d` atomico sulle root candidate valide (`TMPDIR`, Termux `$PREFIX/tmp` / `/data/data/com.termux/files/usr/tmp`, macOS `/private/tmp`, `/tmp`).
- **Certificati CA per HTTPS:** `ca-certificates` (`mozilla-rootcerts` su NetBSD) sui sistemi minimali per la verifica TLS di `curl`.

#### 2.2 Raggruppamento per pacchetto / metapacchetto

| Pacchetto / Suite | Comandi obbligatori al boot | Comandi on-demand del Core | Note per OS |
| :--- | :--- | :--- | :--- |
| **`coreutils`** *(GNU / `uutils`)* | **23 binari** (elencati in § 2.1) **+ `stat`** | `comm` *(provider esterni)*, `stty` *(input nascosto su TTY)*, `sha256sum` *(SHA-256)*, `readlink` *(eccezione `/var` macOS)*, `env` *(paginazione `--man`/`--man-it`)*, `ln` *(self-test symlink al boot)* | **Ubuntu 26.04:** `coreutils` è un metapacchetto (`coreutils-from`) che installa di default `rust-coreutils` (con `cp`/`mv`/`rm` GNU); per la suite GNU completa esiste `coreutils-from-gnu` (`gnu-coreutils`). **macOS / BSD:** già nel sistema base, tranne `base64` (pacchetto separato su OpenBSD e ove assente) e `ghead` (`coreutils` su OpenBSD per `-c` in Modalità B). |
| **`findutils`** *(GNU)* | `find` | — | **macOS / BSD:** già nel sistema base. |
| **`util-linux`** | — | `flock` *(solo Linux, WSL 2, Cygwin)* | Non necessario su **Termux, macOS e BSD**, dove il Core usa sempre `lockdir`. |
| **`openssh`** *(Debian/Ubuntu: `openssh-client`; Fedora: `openssh-clients`)* | — | `ssh-keygen` *(alternativa `SSHSIG` per firme `vendor`)* | Su macOS / BSD è normalmente nel sistema base. |
| **`openssl`** *(Termux: `openssl-tool`)* | — | `openssl` *(seconda scelta SHA-256 e verifica Ed25519 `-rawin`)* | Non serve al boot né per `b64encode`/`b64decode` (ripiegano su `base64`). Su **macOS** serve `openssl@3` (Homebrew) per `-rawin`; su **OpenBSD** serve il pacchetto `openssl` (`eopenssl`). |
| **Pacchetti singoli** | `bash`, `jq`, `curl`, `awk` (`mawk`/`gawk`), `sed`, `grep` | `less` *(paginazione sicura `--man`/`--man-it`; fallback `cat`)* | Aggiungere **`ca-certificates`** (`mozilla-rootcerts` su NetBSD) su sistemi/container minimali. |

**Avvertenze pratiche sui pacchetti:**
1. **Prefisso `g` su macOS e OpenBSD:** il pacchetto `coreutils` installa `ghead` e `gstat` senza sostituire i comandi di sistema. Il Core cerca automaticamente `gnustat`/`gstat` e `ghead`; tutti gli altri comandi restano quelli di base nel `PATH`.
2. **SHA-256 su macOS e BSD:** l'ordine cercato dal Core è `sha256sum` (`coreutils`) → `openssl` → `shasum -a 256` *(terzo fallback di sistema se già presente, es. su macOS; non è richiesto installare Perl)*. Il comando BSD `sha256` non viene usato.
3. **`util-linux` su Termux, macOS e BSD:** non è necessario per `bash4llm`, perché il Core disabilita `flock` su quelle piattaforme.

#### 2.3 Comportamento del Core se una dipendenza on-demand manca

| Comando / funzione | Quando viene richiesto | Se assente |
| :--- | :--- | :--- |
| **`head -c` / `ghead -c`** *(flag `-c` su `head` o `ghead` da `coreutils`)* | Streaming **Modalità B** (`--stream` + `--validate-sml` o `--validate-regex`); cap preventivo su `stdin` e `--json-input -` | Boot OK (`BASH4LLM_HEAD_C_BIN` non `readonly`, `rc=15`). Modalità B rifiutata *fail-closed* (`rc=15`). Su `stdin`/`--json-input -` ripiega su `cat -` con controllo dimensione post-lettura. |
| **`stty`** | Input nascosto su TTY reale (`read_secure_input()`) | Abortisce con `rc=15`. |
| **`readlink`** | Eccezione macOS `/var -> private/var` | Eccezione non concessa (*fail-closed*). |
| **`sha256sum` \| `openssl` \| `shasum -a 256`** | Integrità moduli (`_core_sha256()`), anonimizzazione thread (`anonymize_thread_id()`), ID messaggi (`thread_append()`), chiavi cache (`_thread_hash()`) | `anonymize_thread_id()` → `rc=17`; `_core_sha256()` *fail-closed*; `_thread_hash()` ripiega su `base64` (`<= 112` car., `/`→`_`, `+`→`-`). |
| **`flock`** | Locking file su Linux, WSL 2, Cygwin | Ripiega automaticamente su **`lockdir`**. |
| **`comm`** *(solo frontiera provider esterni)* | Caricamento moduli provider `vendor:` / `local:` | Abortisce con `rc=15`. |
| **`openssl` (`pkeyutl -rawin`) \| `ssh-keygen` (`-Y verify`)** *(solo frontiera moduli `vendor`)* | Verifica firma obbligatoria di `manifest.sha256` (`--install-extras`, `--man`/`--man-it`, moduli `vendor` firmati) | Abortisce *fail-closed* (`rc=17`). **Raccomandato OpenSSL `>= 3.0`** (priorità a `OpenSSL*` su `LibreSSL*`); ordine di ricerca: `openssl` (`PATH`) → `eopenssl` (`PATH`) → `/usr/local/bin/eopenssl` → `/usr/local/bin/eopenssl35` → `/opt/homebrew/opt/openssl@3/bin/openssl` → `/usr/local/opt/openssl@3/bin/openssl` → `/usr/local/bin/openssl`. |
| **`env` + `less`** *(solo frontiera manuali)* | Paginazione sicura `env LESSSECURE=1 less -- ...` di `--man` / `--man-it` su TTY | Ripiega automaticamente su `cat`. |
| **`python3 >= 3.10`** *(solo frontiera `--auth` backend `oauth`)* | Invocazione di `extras/auth/oauth_sts.py` (`python3 -I -B`, solo stdlib, zero `pip`) | `status` e `list-backends` di `auth-cli.sh` funzionano comunque; la chiamata al backend `oauth` esce `rc=15`. |

---

### 3. Modalità operative del Core

| Modalità | Attivazione | Requisiti oltre la baseline § 2.1 | Comportamento e limiti principali |
| :--- | :--- | :--- | :--- |
| **Core Standalone** | `./bash4llm ...` | Nessuno | Provider builtin `groq`, 72 opzioni/alias CLI (+ 3 forme `=val`: `--print-model-file=*`, `--install-extras=*`, `--install-extra=*`; `--test` segnaposto neutro `rc=15`), thread, batch (priorità exit code `17>15>10>11>16>12>13>14>0`, log in `history/batch-errors.log`), `--dry-run`, `--sanitize` (filtro nativo ECMA-48 / C0 / C1 / Bidi / UTF-8), **Streaming Modalità A** (cap raw `20 MiB`). |
| **Streaming Modalità B** | `--stream` + `--validate-sml` oppure `--validate-regex` | `head -c` o `ghead -c` | Buffer contingentato a **`10 MiB`** prima dell'emissione. `--validate-sml` valida SML v2.0 nativo in AWK (`SML_VERSION: 2.0` + 4 sezioni delimitate). Incompatibile con `--json`/`--pretty` e `--dry-run` (`rc=15`). |
| **Modalità `source`** | `. ./bash4llm` *(anche `BASH4LLM_SOURCE_ONLY=1`, `BOOTSTRAP_ONLY=1`)* | Bash `>= 4.0`, **`source` solo a top-level** (mai dentro una funzione sotto `set -u`) | Non altera `set -euo pipefail`, `IFS`, `umask` o `TMPDIR` del chiamante; azzera comunque variabili ad alto rischio (inclusa `BASH4LLM_AUTH_TOKEN`) e imposta `ulimit -c 0`. In modalità interattiva tenta lo sblocco sessione Vault (se presente) e il caricamento verificato di `docs/bash4llm-completion.sh`. |
| **Interfaccia verso moduli esterni (`extras/` e `local-extras/`)** | `--install-extras [dir]`, `--provider vendor:\|local:<nome>`, `--man`/`--man-it`, `--chat`, `--gui`, `--vault`, `--auth`/`--authentication` | `openssl -rawin` *o* `ssh-keygen` (`SSHSIG`) + SHA-256; `comm` per provider esterni; opz. `env`+`less` per manuali; opz. `python3 >= 3.10` (stdlib) per `--auth oauth` | `--install-extras` scrive **solo dentro `BASH4LLM_DIR`**; a runtime `BASH4LLM_EXTRAS_DIR` può essere esterno read-only. Tutti i moduli `vendor` richiedono `manifest.sha256` + firma Ed25519 valida su staging copy (*fail-closed* `rc=17`; `--man`/`--man-it` e `--auth` senza hub/backend escono `rc=15`). `--auth` esegue `auth/auth-cli.sh` (`0600`) in subshell isolata con `RUN_TMPDIR` rimossa e `BASH4LLM_REQUIRE_VAULT`/`JSON_DIAGNOSTICS` preservate. I provider `local:` non richiedono firma ma passano `validate_path_security`, staging copy e whitelist API v1. Eventuali requisiti aggiuntivi degli *extras* non fanno parte di questo documento. |

#### Regole comuni di esecuzione
- **Locking:** `flock` (`FD 8`/`FD 200`) su Linux, WSL 2 e Cygwin se disponibile nel `PATH`; **`lockdir`** (`mkdir` + `owner.pid` + `owner.ts`) su Termux/Android, macOS e tutti i BSD (e su Linux/WSL/Cygwin senza `flock`).
- **Directory vietate:** `BASH4LLM_DIR`, `BASH4LLM_TMPDIR` e destinazione di `--install-extras` non possono stare in `/`, `/tmp`, `/var/tmp`, `/dev/shm`, `/private/tmp`, `/private/var/tmp`, `/data/local/tmp` o `$PREFIX/tmp`. `BASH4LLM_TMPDIR` deve stare dentro `BASH4LLM_DIR`.
- **Sicurezza path e hardlink:** `validate_path_security()` impone owner == `id -u`, assenza di bit `00022` (anche con sticky bit sulla directory parent), nessun SUID/SGID sui file, nessun sticky su file regolari e **`nlink == 1` su file regolari** (incompatibile con backup hardlink `cp -l` / `rsync --link-dest`). `BASH4LLM_IGNORE_SEC_CHECKS` è ignorata. Su WSL 2 `tier2` senza `metadata` e Cygwin `noacl`/FAT i controlli owner/write-bit/nlink degradano a `WARN`.
- **`readonly TMPDIR`:** fallimento esplicito `rc=15` in `_run_clean_env()`, `rotate_history()` e `build_payload_from_vars()` con `DRY_RUN=1`.
- **Argomenti posizionali:** mai letti come file; usare `-f <percorso>`.
- **Combinazioni CLI incompatibili (`rc=15`):** `--stream` + `--json`/`--pretty`; `--json-input` + `--thread`; `--json-input` + `--batch`; `--dry-run` + `--validate-*`, comandi persistenti, `--vault`, `--auth`/`--authentication` o `--provider` senza prompt.
- **Variabili booleane strict (`rc=15` su valore non valido):** `BASH4LLM_VAULT_ENABLED` (`""|1|0`), `STREAM_MODE` (`1|true|TRUE|True|yes|YES|Yes` / `""|0|false|FALSE|False|no|NO|No`).
- **Trasporto rete:** header sensibili in file temporaneo `0600` (`-H @"$hdr_file"`, rimosso subito) dentro `_run_clean_env` (FD 3/8 chiusi), `--proto '=https'` e `--max-redirs 0` (`http://` ammesso solo su loopback con `BASH4LLM_ALLOW_INSECURE_LOOPBACK=1`).

---

### 4. Avvisi di sicurezza e limiti tecnici noti del Core

- **`CVE-2026-49839` (`jq < 1.8.2`):** heap out-of-bounds write su `--rawfile`; installare `jq >= 1.8.2`.
- **`USN-9800-1` (`Ubuntu 24.04/26.04`, `rust-coreutils`, `2026-12-14`):** corregge `CVE-2026-35370` (`id` su gruppi reali/effettivi diversi; `0.10.0-1ubuntu2~26.04.2` su 26.04, `0.0.24-2ubuntu0.1~esm1` via Ubuntu Pro su 24.04) e `CVE-2026-35371` (`id` output leggibile, solo 24.04). `bash4llm` usa solo `id -u` numerico.
- **Caricamento al boot di `extras/security/openssl-helper.sh` (se presente):** con `BASH4LLM_VAULT_ENABLED=1` (default), il Core verifica il modulo prima del parsing CLI; un mismatch SHA-256 o firma Ed25519 blocca con `rc=17` anche `--version`, `--diagnostics` e `--check-config`. Per ispezione in sola lettura si può usare `BASH4LLM_VAULT_ENABLED=0`; `--install-extras` salta automaticamente quel controllo.
- **Decodifica Base64 tramite OpenSSL:** quando `openssl` è presente, `b64decode()` esegue `(fold -w 64 + \n) | openssl enc -base64 -d`. Dalle probe CI risulta che su input malformati (`bad_eq`, `bad_chr`, `bad_len1`) tale pipeline restituisce `rc=0` con `0` byte sulle versioni OpenSSL/LibreSSL verificate; `base64 -d` restituisce `rc=1` (tranne FreeBSD su `bad_len1`: `rc=0, 3 B`), emettendo però byte parziali (`3`/`6 B`) su Debian 12, NetBSD 10.1 e OpenBSD 7.9/8.0.
- **Limiti del puro Bash (`TOCTOU` e `lockdir`):** in assenza di `openat2`/`O_NOFOLLOW`/`fstat`/`renameat2`, permangono race TOCTOU contro processi concorrenti same-UID/`root`, riuso PID e `kill -0` `EPERM` cross-UID.
- **Termux `stat` multi-call:** il binario dipende da `argv[0]`; eventuali mock per test vanno realizzati come wrapper script, non come symlink rinominati.

---

### 5. Stato di verifica per piattaforma

**Legenda stati:**
- **`[VERIFIED]`** — Verificato in esecuzione reale su Termux (`aarch64`, `2026-12-27`) con output diretti di comando.
- **`[DIAGNOSTIC-ONLY]`** — Probe automatica CI parziale (senza API key reali, richieste HTTP o installazione `extras/`). **Non** equivale a certificazione runtime completa.
- **`[EVIDENZA EREDITATA]`** — Dato riportato da verifiche precedenti del progetto, non rieseguito qui.
- **`[UNKNOWN]`** — Non verificato in esecuzione completa su `v2.9.0.0`.

| Piattaforma | Stato runtime `v2.9.0.0` | Dettaglio / stato vendor (`2026-12-27`) | Probe CI parziali `[DIAGNOSTIC-ONLY]` |
| :--- | :--- | :--- | :--- |
| **Android: Termux** (`aarch64`) | **`[VERIFIED]`** *(parziale)* | Verificati: `GNU bash 5.3.20(1)`, `jq-1.8.2`, `curl 8.24.0`, `OpenSSL 4.1.1`, `stat (GNU coreutils) 9.12` (incl. `nlink` `%h`), `GNU Awk 5.4.2`, ramo `lockdir`; boot + Ed25519/SHA-256 *fail-closed* + `--dry-run` `--version`/`--diagnostics`/`--check-config`. API live, streaming, batch, thread e `flock`: `[EVIDENZA EREDITATA]`/`[UNKNOWN]`. | — |
| **Linux: Debian / Ubuntu** | **`[UNKNOWN]`** | Ubuntu `24.04`/`26.04` LTS (`USN-9800-1`); Debian `12`/`13`. `nlink` `%h`: `[UNKNOWN]`. | `Ubuntu 24.04/26.04`: `uutils stat/fold/base64 0.10.0`, `gnustat 9.7` e `--dry-run` `PASS`. `Debian 12` (`mawk 1.3.4`): `--dry-run` `PASS`. |
| **Linux: Fedora** | **`[UNKNOWN]`** | Container `Fedora 45`. `nlink`: `[UNKNOWN]`. | `bash -n`, `fold` e `--dry-run` `PASS`. |
| **macOS** (`Apple Silicon` / `Intel`) | **`[UNKNOWN]`** | macOS `15`/`26`. `nlink` `%l`: `[UNKNOWN]`. | `15 ARM64` e `26 Intel` con Bash Homebrew: `--version`, `--check-config`, `--dry-run` `rc=0`; `/bin/bash 3.2.57` rifiutato. `OpenSSL 1.1.1w` privo di `-rawin`; `openssl@3` e `OpenSSL 4.x` OK. |
| **Windows: WSL 2** | **`[UNKNOWN]`** | Kernel `6.18.58.1`, Ubuntu `24.04`. `nlink`: `[UNKNOWN]`. | Tier-1 `ext4` `rc=0`; Tier-2 `drvfs` rifiutato `rc=17`. |
| **Windows: Cygwin** | **`[UNKNOWN]`** | `nlink`: `[UNKNOWN]`. | `bash -n`, `--version`, `--check-config`, `--dry-run` `PASS`; percorso UNC rifiutato `rc=17`. |
| **OpenBSD `7.9` / `8.0`** (`amd64`) | **`[UNKNOWN]`** | `7.9` (supporto fino a `8.1`), `8.0` (supporto fino a `8.2`). Altre arch.: `[UNKNOWN]`. `nlink` `%l`: `[UNKNOWN]`. | `head` base senza `-c` (`ghead` OK con `coreutils`); `cp -f -P` dereferenzia symlink; `LibreSSL 4.3/4.4` senza `-rawin`, `eopenssl` (`3.5.9/3.5.10`) OK. Una probe CI senza `stderr` né commit ha riportato `rc=15` su `--version`/`--dry-run` (causa `[UNKNOWN]`). |
| **FreeBSD `>= 14`** | **`[UNKNOWN]`** | `13` EOL (`2026-04-30`); `14.4` EOL `2026-12-31`; attive `14.5`, `15.1`, `15.2`. `nlink` `%l`: `[UNKNOWN]`. | `14.5`/`15.1`: `head -c`, `stat -f`, `OpenSSL 3.0.21/3.5.6 -rawin`, `--version` e `--dry-run` `rc=0`. |
| **NetBSD `>= 10`** | **`[UNKNOWN]`** | `9` EOL (`2026-08-31`); attive `10.2`, `11.1`. `nlink` `%l`: `[UNKNOWN]`. | `10.1`: `head -c`, `stat -f` (prefisso `lstat:`), `OpenSSL 3.0.12 -rawin`, `--version` e `--dry-run` `rc=0`. |
| **DragonFly BSD** | **`[UNKNOWN]`** | `6.4.2` stabile; `6.6-rc1` taggata `2026-12-18`. | `0` probe eseguite. |
| **Bash `4.0` (compatibilità minima)** | **`[UNKNOWN]`** | Container ufficiale `bash:4.0` (`4.0.44`). | `bash -n`, `declare -A`, `${x,,}`/`${x^^}` e matrice `PIPESTATUS` `PASS`. |

---

### 6. Nota finale — Differenze rispetto alle versioni precedenti

Principali novità di `v2.9.0.0` rilevanti per chi aggiorna da una versione precedente:

- **Integrità `extras/` e installazione:** la firma **Ed25519** (`manifest.sha256.sig` + `official-ed25519.pub`) è ora **obbligatoria** insieme a `manifest.sha256`; `--install-extras` scrive solo dentro `BASH4LLM_DIR`; gli helper interni non utilizzati `manifest_*` sono stati rimossi.
- **Sicurezza path e ambiente:** aggiunto il rifiuto dei file regolari hardlinked (`nlink != 1`) e la verifica `nlink` al boot di `stat`; `BASH4LLM_IGNORE_SEC_CHECKS` non è più onorata come bypass globale; `BASH4LLM_AUTH_TOKEN` viene azzerata all'avvio; `BASH4LLM_VAULT_ENABLED` e `STREAM_MODE` sono validate strettamente (`rc=15` su valori non validi); `_thread_hash()` cerca `shasum -a 256` prima di un fallback `base64` sicuro per i nomi file.
- **CLI e manuali:** aggiunti `--man` e `--man-it` (verificati Ed25519 + SHA-256 con paginazione sicura); i vecchi flag `--run-all-test`, `--run-all-tests` e il gatekeeper `extras/test/` sono stati rimossi (`--test` è ora un segnaposto neutro con `rc=15`; i test del repository risiedono in `tests/`, mentre `tools/generate-manifest.sh` è collocato fuori da `extras/`).
- **Portabilità, sanitizzazione e hook:** `head -c` / `ghead -c` è passato da controllo bloccante al boot a verifica *on-demand* per la sola Modalità B; la sanitizzazione nativa è integrata nel Core (`--sanitize`); gli hook sono eseguiti solo su attivazione esplicita (`BASH4LLM_HOOK_MODULE`).
- **Pre-parser e `dry-run`:** il pre-parser iniziale salta i valori delle opzioni senza falsi positivi; `build_payload_from_vars()` in `--dry-run` gira in sandbox isolata.
- **Compatibilità Vault opzionale:** se si utilizza l'extra opzionale per il Key Vault, il Core supporta esclusivamente il formato `B4LV2`.
- **Hub opzionale `--auth` / `--authentication` (branch di test, verifica `[UNKNOWN]`):** aggiunti `_dispatch_auth_cli()` (totale 55 funzioni `readonly -f`), `break` nei pre-parser e preservazione di `BASH4LLM_REQUIRE_VAULT`/`JSON_DIAGNOSTICS` in `_run_clean_env()` verso `extras/auth/auth-cli.sh` e `oauth_sts.py`. In attesa della nuova suite di test offline.

---

### 🇬🇧 English Section

## Bash4LLM⁺ (Core) — OS Compatibility, Requirements, and Operating Modes

- **Component:** Core `bash4llm` `v2.9.0.0` (`2026-12-20`, provider API `v1`)
- **License:** `GPL-3.0-or-later` — Copyright (C) 2026 Cristian Evangelisti
- **Document updated:** `2026-12-30`
- **Scope:** this document covers **only the `bash4llm` Core**. Optional modules under `extras/` (Vault, TUI, WebApp GUI, Session Engine, additional providers, hooks) may require additional dependencies beyond the baseline described here.
- **Document nature:** technical guide for end users. It does **not** constitute a compliance or security certification.

---

### 1. Quick Installation by Operating System

Find your operating system below to see immediately what to install for the **`bash4llm` Core**.

| Operating System | Command / Packages for the Core | Essential Note |
| :--- | :--- | :--- |
| **Android (Termux)** *(app-private storage)* | `pkg install bash coreutils findutils gawk sed grep curl jq ca-certificates openssl-tool` | `openssl-tool` is only needed to verify optional extras signatures or as a SHA-256 fallback. `util-linux` is not needed (`flock` is not used on Termux). |
| **Debian / Ubuntu** (`x86_64`, `aarch64`) | `sudo apt install bash coreutils findutils mawk sed grep curl jq util-linux ca-certificates` | Add `openssl` if verifying signed extras. On **Ubuntu 26.04**, `coreutils` is a metapackage that installs `rust-coreutils` by default (optional: `coreutils-from-gnu` for the full GNU suite). |
| **Fedora** | `sudo dnf install bash coreutils findutils gawk sed grep curl jq util-linux ca-certificates` | Add `openssl` if verifying signed extras. |
| **macOS** *(Apple Silicon / Intel)* | `brew install bash jq curl` | Place Homebrew's `bin` directory **before** `/bin` in `PATH` (`/bin/bash 3.2` is excluded). Add `brew install openssl@3` to verify signed extras (`-rawin`). |
| **Windows — WSL 2** | Same `apt` / `dnf` packages as the installed Linux distro | `bash4llm` working directories **must** reside on `ext4` or `tmpfs` (Tier-1); `drvfs`, `9p`, and `virtiofs` are rejected. |
| **Windows — Cygwin** | Via `setup`: `bash`, `coreutils`, `findutils`, `gawk`, `sed`, `grep`, `curl`, `jq`, `util-linux`, `ca-certificates` | Add `openssl` if verifying signed extras. Use scripts/files with **LF (Unix) line endings**. UNC paths `//server/share` are rejected. |
| **OpenBSD `7.9` / `8.0`** (`amd64`) | `pkg_add bash jq curl base64 coreutils openssl` | `coreutils` provides `ghead -c` (Mode B streaming); `openssl` provides `eopenssl` for Ed25519 `-rawin` signatures. |
| **FreeBSD `>= 14`** | `pkg install bash jq curl` | Add `base64` if missing; add `openssl` if the base system is `< 1.1.1` or lacks `-rawin`. |
| **NetBSD `>= 10`** | `pkgin install bash jq curl` | Add `base64` and `mozilla-rootcerts` on minimal installations. |
| **DragonFly BSD** | `pkg install bash jq curl` | Add `base64` if missing and `openssl` if Ed25519 `-rawin` signatures are needed. |

#### Excluded Environments
- Non-Bash shells (`sh`, `dash`, `zsh`, etc.) → `rc=15`.
- `Bash < 4.0` (including macOS system `/bin/bash 3.2`) → `rc=15`.
- `MSYS2` / `MinGW` / `Git Bash` (`uname -s` containing `MSYS` or `MINGW`) → `rc=15`.
- `WSL 2` with managed directories on `drvfs`, `9p`, `virtiofs`, or an unclassifiable filesystem → `rc=17`.
- `Cygwin` with UNC paths `//server/share` → `rc=17`.

*Note: for the actual level of verification reached on each platform, see **Section 5 — Verification Status by Platform** at the end of this document.*

---

### 2. Core Baseline: Requirements and Package Grouping

This section lists the exact **baseline provided/required by the Core** (also useful to determine what any optional module under `extras/` requires on top of it).

#### 2.1 Required at Startup (Standalone Core)
- **Interpreter:** `bash >= 4.0`.
- **Shell builtin:** `printf` (verified via `command -v printf`).
- **30 physical executables in `PATH`** (verified via `type -P`; rejects aliases/functions/builtins):
  - **23 from `coreutils`:** `mktemp`, `base64`, `tr`, `sort`, `head`, `wc`, `tee`, `date`, `mv`, `chmod`, `cp`, `rm`, `cat`, `basename`, `dirname`, `id`, `mkdir`, `touch`, `sleep`, `uname`, `cut`, `tail`, `fold`.
  - **1 from `findutils`:** `find`.
  - **6 individual packages:** `bash`, `jq`, `curl`, `awk` (`mawk` or `gawk`), `sed`, `grep`.
- **`stat` utility** (searched in order `stat` → `gnustat` → `gstat`, GNU `-c` or BSD `-f` dialect using `%p`):
  - Boot-time `lstat` probe on `/` (8 numeric fields, `%F`/`%HT`, 10-character symbolic permissions `%A`/`%Sp`, owner `%U`/`%Su`, **hard-link count `%h` GNU / `%l` BSD**), `ENOENT` wording under `LC_ALL=C`, and symlink `lstat` self-test if `ln` is present in `PATH`.
  - `BASH4LLM_STAT_BIN` and `BASH4LLM_STAT_DIALECT` must not be pre-set as `readonly` (`rc=15`).
- **Functional probes executed at boot:**
  - `jq >= 1.6` with working `--rawfile` (**`jq >= 1.8.2` recommended** for `CVE-2026-49839`);
  - `sed -E` (extended regular expressions);
  - `fold -w 64` (used by `b64decode()`);
  - atomic `mktemp -d` on valid candidate roots (`TMPDIR`, Termux `$PREFIX/tmp` / `/data/data/com.termux/files/usr/tmp`, macOS `/private/tmp`, `/tmp`).
- **CA certificates for HTTPS:** `ca-certificates` (`mozilla-rootcerts` on NetBSD) on minimal systems for `curl` TLS verification.

#### 2.2 Grouping by Package / Metapackage

| Package / Suite | Required Boot Commands | Core On-Demand Commands | OS Notes |
| :--- | :--- | :--- | :--- |
| **`coreutils`** *(GNU / `uutils`)* | **23 binaries** (listed in § 2.1) **+ `stat`** | `comm` *(external providers)*, `stty` *(hidden TTY input)*, `sha256sum` *(SHA-256)*, `readlink` *(macOS `/var` exception)*, `env` *(`--man`/`--man-it` paging)*, `ln` *(boot symlink self-test)* | **Ubuntu 26.04:** `coreutils` is a metapackage (`coreutils-from`) installing `rust-coreutils` by default (with GNU `cp`/`mv`/`rm`); `coreutils-from-gnu` (`gnu-coreutils`) installs the full GNU suite. **macOS / BSD:** already in the base system, except `base64` (separate package on OpenBSD and where absent) and `ghead` (`coreutils` on OpenBSD for `-c` in Mode B). |
| **`findutils`** *(GNU)* | `find` | — | **macOS / BSD:** already in the base system. |
| **`util-linux`** | — | `flock` *(Linux, WSL 2, Cygwin only)* | Not needed on **Termux, macOS, and BSD**, where the Core always uses `lockdir`. |
| **`openssh`** *(Debian/Ubuntu: `openssh-client`; Fedora: `openssh-clients`)* | — | `ssh-keygen` *(`SSHSIG` alternative for `vendor` signatures)* | Normally included in the base system on macOS / BSD. |
| **`openssl`** *(Termux: `openssl-tool`)* | — | `openssl` *(second-choice SHA-256 and Ed25519 `-rawin` verification)* | Not required at boot or for `b64encode`/`b64decode` (they fall back to `base64`). On **macOS**, install `openssl@3` (Homebrew) for `-rawin`; on **OpenBSD**, install the `openssl` package (`eopenssl`). |
| **Individual packages** | `bash`, `jq`, `curl`, `awk` (`mawk`/`gawk`), `sed`, `grep` | `less` *(secure `--man`/`--man-it` paging; fallback `cat`)* | Add **`ca-certificates`** (`mozilla-rootcerts` on NetBSD) on minimal systems/containers. |

**Practical package notes:**
1. **`g` prefix on macOS and OpenBSD:** the `coreutils` package installs `ghead` and `gstat` without replacing system binaries. The Core automatically probes `gnustat`/`gstat` and `ghead`; all other commands remain the base-system ones in `PATH`.
2. **SHA-256 on macOS and BSD:** the Core searches `sha256sum` (`coreutils`) → `openssl` → `shasum -a 256` *(third system fallback if already present, e.g., on macOS; installing Perl is not required)*. The BSD `sha256` command is not used.
3. **`util-linux` on Termux, macOS, and BSD:** not needed for `bash4llm`, because the Core disables `flock` on those platforms.

#### 2.3 Core Behavior When an On-Demand Dependency Is Missing

| Command / Feature | When Required | Behavior If Missing |
| :--- | :--- | :--- |
| **`head -c` / `ghead -c`** *(`-c` flag on `head` or `ghead` from `coreutils`)* | **Mode B** streaming (`--stream` + `--validate-sml` or `--validate-regex`); preventive cap on `stdin` and `--json-input -` | Boot succeeds (`BASH4LLM_HEAD_C_BIN` must not be `readonly`, `rc=15`). Mode B is rejected fail-closed (`rc=15`). On `stdin`/`--json-input -`, falls back to `cat -` with post-read size enforcement. |
| **`stty`** | Hidden input on a real TTY (`read_secure_input()`) | Aborts with `rc=15`. |
| **`readlink`** | macOS `/var -> private/var` system symlink exception | Exception denied (*fail-closed*). |
| **`sha256sum` \| `openssl` \| `shasum -a 256`** | Module integrity (`_core_sha256()`), thread anonymization (`anonymize_thread_id()`), message IDs (`thread_append()`), cache keys (`_thread_hash()`) | `anonymize_thread_id()` → `rc=17`; `_core_sha256()` fails closed; `_thread_hash()` falls back to `base64` (`<= 112` chars, `/`→`_`, `+`→`-`). |
| **`flock`** | File locking on Linux, WSL 2, Cygwin | Automatically falls back to **`lockdir`**. |
| **`comm`** *(external provider boundary only)* | Loading `vendor:` / `local:` provider modules | Aborts with `rc=15`. |
| **`openssl` (`pkeyutl -rawin`) \| `ssh-keygen` (`-Y verify`)** *(`vendor` module boundary only)* | Mandatory `manifest.sha256` signature verification (`--install-extras`, `--man`/`--man-it`, signed `vendor` modules) | Aborts fail-closed (`rc=17`). **OpenSSL `>= 3.0` recommended** (`OpenSSL*` prioritized over `LibreSSL*`); search order: `openssl` (`PATH`) → `eopenssl` (`PATH`) → `/usr/local/bin/eopenssl` → `/usr/local/bin/eopenssl35` → `/opt/homebrew/opt/openssl@3/bin/openssl` → `/usr/local/opt/openssl@3/bin/openssl` → `/usr/local/bin/openssl`. |
| **`env` + `less`** *(manual boundary only)* | Secure paging (`env LESSSECURE=1 less -- ...`) for `--man` / `--man-it` on a TTY | Automatically falls back to `cat`. |
| **`python3 >= 3.10`** *(`--auth` `oauth` backend boundary only)* | Running `extras/auth/oauth_sts.py` (`python3 -I -B`, stdlib only, zero `pip`) | `status` and `list-backends` in `auth-cli.sh` remain usable; invoking the `oauth` backend exits `rc=15`. |

---

### 3. Core Operating Modes

| Mode | Activation | Requirements Beyond § 2.1 Baseline | Behavior and Main Limits |
| :--- | :--- | :--- | :--- |
| **Standalone Core** | `./bash4llm ...` | None | Built-in `groq` provider, 72 CLI options/aliases (+ 3 `=val` forms: `--print-model-file=*`, `--install-extras=*`, `--install-extra=*`; `--test` neutral placeholder `rc=15`), threads, batch (exit code priority `17>15>10>11>16>12>13>14>0`, logged to `history/batch-errors.log`), `--dry-run`, `--sanitize` (native ECMA-48 / C0 / C1 / Bidi / UTF-8 filter), **Mode A streaming** (`20 MiB` raw cap). |
| **Mode B Streaming** | `--stream` + `--validate-sml` or `--validate-regex` | `head -c` or `ghead -c` | Buffer capped at **`10 MiB`** before emission. `--validate-sml` validates native SML v2.0 in AWK (`SML_VERSION: 2.0` + 4 delimited sections). Incompatible with `--json`/`--pretty` and `--dry-run` (`rc=15`). |
| **`source` Mode** | `. ./bash4llm` *(also `BASH4LLM_SOURCE_ONLY=1`, `BOOTSTRAP_ONLY=1`)* | Bash `>= 4.0`, **`source` at top-level only** (never inside a function under `set -u`) | Does not mutate caller's `set -euo pipefail`, `IFS`, `umask`, or `TMPDIR`; still unsets high-risk variables (including `BASH4LLM_AUTH_TOKEN`) and sets `ulimit -c 0`. In interactive mode, attempts Vault session unlock (if present) and verified loading of `docs/bash4llm-completion.sh`. |
| **Interface to External Modules (`extras/` and `local-extras/`)** | `--install-extras [dir]`, `--provider vendor:\|local:<name>`, `--man`/`--man-it`, `--chat`, `--gui`, `--vault`, `--auth`/`--authentication` | `openssl -rawin` *or* `ssh-keygen` (`SSHSIG`) + SHA-256; `comm` for external providers; opt. `env`+`less` for manuals; opt. `python3 >= 3.10` (stdlib) for `--auth oauth` | `--install-extras` writes **strictly inside `BASH4LLM_DIR`**; at runtime `BASH4LLM_EXTRAS_DIR` may be external read-only. All `vendor` modules require `manifest.sha256` + valid Ed25519 signature on a staging copy (fail-closed `rc=17`; `--man`/`--man-it` and `--auth` without hub/backend exit `rc=15`). `--auth` runs `auth/auth-cli.sh` (`0600`) in an isolated subshell with `RUN_TMPDIR` unset and `BASH4LLM_REQUIRE_VAULT`/`JSON_DIAGNOSTICS` preserved. `local:` providers do not require a signature, but still enforce `validate_path_security`, staging copy, and API v1 whitelist. Additional requirements of individual *extras* are outside this document. |

#### Common Execution Rules
- **Locking:** `flock` (`FD 8`/`FD 200`) on Linux, WSL 2, and Cygwin when available in `PATH`; **`lockdir`** (`mkdir` + `owner.pid` + `owner.ts`) on Termux/Android, macOS, and all BSDs (and on Linux/WSL/Cygwin without `flock`).
- **Forbidden directories:** `BASH4LLM_DIR`, `BASH4LLM_TMPDIR`, and the `--install-extras` destination must not reside in `/`, `/tmp`, `/var/tmp`, `/dev/shm`, `/private/tmp`, `/private/var/tmp`, `/data/local/tmp`, or `$PREFIX/tmp`. `BASH4LLM_TMPDIR` must reside inside `BASH4LLM_DIR`.
- **Path security and hard links:** `validate_path_security()` requires owner == `id -u`, no `00022` write bits (even on sticky parent directories), no SUID/SGID on files, no sticky bit on regular files, and **`nlink == 1` on regular files** (incompatible with hard-link backups such as `cp -l` / `rsync --link-dest`). `BASH4LLM_IGNORE_SEC_CHECKS` is ignored. On WSL 2 `tier2` without `metadata` and Cygwin `noacl`/FAT, owner/write-bit/nlink checks degrade to `WARN`.
- **`readonly TMPDIR`:** explicit failure (`rc=15`) in `_run_clean_env()`, `rotate_history()`, and `build_payload_from_vars()` under `DRY_RUN=1`.
- **Positional arguments:** never interpreted as file paths; use `-f <path>`.
- **Incompatible CLI combinations (`rc=15`):** `--stream` + `--json`/`--pretty`; `--json-input` + `--thread`; `--json-input` + `--batch`; `--dry-run` + `--validate-*`, persistent commands, `--vault`, `--auth`/`--authentication`, or `--provider` without a prompt.
- **Strict boolean environment variables (`rc=15` on invalid value):** `BASH4LLM_VAULT_ENABLED` (`""|1|0`), `STREAM_MODE` (`1|true|TRUE|True|yes|YES|Yes` / `""|0|false|FALSE|False|no|NO|No`).
- **Network transport:** sensitive headers written to a `0600` temp file (`-H @"$hdr_file"`, removed immediately) inside `_run_clean_env` (FDs 3/8 closed), `--proto '=https'`, and `--max-redirs 0` (`http://` allowed only for loopback with `BASH4LLM_ALLOW_INSECURE_LOOPBACK=1`).

---

### 4. Core Security Advisories and Known Technical Limits

- **`CVE-2026-49839` (`jq < 1.8.2`):** heap out-of-bounds write in `--rawfile`; install `jq >= 1.8.2`.
- **`USN-9800-1` (`Ubuntu 24.04/26.04`, `rust-coreutils`, `2026-12-14`):** fixes `CVE-2026-35370` (`id` when real/effective groups differ; `0.10.0-1ubuntu2~26.04.2` on 26.04, `0.0.24-2ubuntu0.1~esm1` via Ubuntu Pro on 24.04) and `CVE-2026-35371` (`id` human-readable output, 24.04 only). `bash4llm` only calls numeric `id -u`.
- **Boot-time loading of `extras/security/openssl-helper.sh` (if present):** with `BASH4LLM_VAULT_ENABLED=1` (default), the Core verifies this module before CLI parsing; a SHA-256 or Ed25519 signature mismatch blocks even `--version`, `--diagnostics`, and `--check-config` with `rc=17`. For read-only inspection, use `BASH4LLM_VAULT_ENABLED=0`; `--install-extras` automatically skips that check.
- **Base64 decoding via OpenSSL:** when `openssl` is present, `b64decode()` runs `(fold -w 64 + \n) | openssl enc -base64 -d`. CI probes show that on malformed inputs (`bad_eq`, `bad_chr`, `bad_len1`) this pipeline returns `rc=0` with `0` bytes across the tested OpenSSL/LibreSSL versions; `base64 -d` returns `rc=1` (except FreeBSD on `bad_len1`: `rc=0, 3 B`), though it emits partial bytes (`3`/`6 B`) on Debian 12, NetBSD 10.1, and OpenBSD 7.9/8.0.
- **Pure-Bash limits (`TOCTOU` and `lockdir`):** without `openat2`/`O_NOFOLLOW`/`fstat`/`renameat2`, TOCTOU races remain possible against concurrent same-UID/`root` processes, PID reuse, and cross-UID `kill -0` `EPERM`.
- **Termux multi-call `stat`:** the binary depends on `argv[0]`; any mock used in testing must be a wrapper script, not a renamed symlink.

---

### 5. Verification Status by Platform

**Status legend:**
- **`[VERIFIED]`** — Verified live on Termux (`aarch64`, `2026-12-27`) with direct command outputs.
- **`[DIAGNOSTIC-ONLY]`** — Partial automated CI probe (no real API keys, HTTP calls, or `extras/` installation). Does **not** constitute full runtime certification.
- **`[INHERITED EVIDENCE]`** — Data reported by earlier project checks, not re-executed here.
- **`[UNKNOWN]`** — Not verified in full execution on `v2.9.0.0`.

| Platform | Runtime Status `v2.9.0.0` | Details / Vendor Status (`2026-12-27`) | Partial CI Probes `[DIAGNOSTIC-ONLY]` |
| :--- | :--- | :--- | :--- |
| **Android: Termux** (`aarch64`) | **`[VERIFIED]`** *(partial)* | Verified: `GNU bash 5.3.20(1)`, `jq-1.8.2`, `curl 8.24.0`, `OpenSSL 4.1.1`, `stat (GNU coreutils) 9.12` (incl. `nlink` `%h`), `GNU Awk 5.4.2`, `lockdir` path; boot + fail-closed Ed25519/SHA-256 + `--dry-run` `--version`/`--diagnostics`/`--check-config`. Live API, streaming, batch, threads, and `flock`: `[INHERITED EVIDENCE]`/`[UNKNOWN]`. | — |
| **Linux: Debian / Ubuntu** | **`[UNKNOWN]`** | Ubuntu `24.04`/`26.04` LTS (`USN-9800-1`); Debian `12`/`13`. `nlink` `%h`: `[UNKNOWN]`. | `Ubuntu 24.04/26.04`: `uutils stat/fold/base64 0.10.0`, `gnustat 9.7`, and `--dry-run` `PASS`. `Debian 12` (`mawk 1.3.4`): `--dry-run` `PASS`. |
| **Linux: Fedora** | **`[UNKNOWN]`** | `Fedora 45` container. `nlink`: `[UNKNOWN]`. | `bash -n`, `fold`, and `--dry-run` `PASS`. |
| **macOS** (`Apple Silicon` / `Intel`) | **`[UNKNOWN]`** | macOS `15`/`26`. `nlink` `%l`: `[UNKNOWN]`. | `15 ARM64` and `26 Intel` with Homebrew Bash: `--version`, `--check-config`, `--dry-run` `rc=0`; `/bin/bash 3.2.57` rejected. `OpenSSL 1.1.1w` lacks `-rawin`; `openssl@3` and `OpenSSL 4.x` OK. |
| **Windows: WSL 2** | **`[UNKNOWN]`** | Kernel `6.18.58.1`, Ubuntu `24.04`. `nlink`: `[UNKNOWN]`. | Tier-1 `ext4` `rc=0`; Tier-2 `drvfs` rejected `rc=17`. |
| **Windows: Cygwin** | **`[UNKNOWN]`** | `nlink`: `[UNKNOWN]`. | `bash -n`, `--version`, `--check-config`, `--dry-run` `PASS`; UNC path rejected `rc=17`. |
| **OpenBSD `7.9` / `8.0`** (`amd64`) | **`[UNKNOWN]`** | `7.9` (supported until `8.1`), `8.0` (supported until `8.2`). Other arches: `[UNKNOWN]`. `nlink` `%l`: `[UNKNOWN]`. | Base `head` lacks `-c` (`ghead` OK with `coreutils`); `cp -f -P` dereferences symlinks; `LibreSSL 4.3/4.4` lacks `-rawin`, `eopenssl` (`3.5.9/3.5.10`) OK. One CI probe without `stderr` or commit hash reported `rc=15` on `--version`/`--dry-run` (cause `[UNKNOWN]`). |
| **FreeBSD `>= 14`** | **`[UNKNOWN]`** | `13` EOL (`2026-04-30`); `14.4` EOL `2026-12-31`; active `14.5`, `15.1`, `15.2`. `nlink` `%l`: `[UNKNOWN]`. | `14.5`/`15.1`: `head -c`, `stat -f`, `OpenSSL 3.0.21/3.5.6 -rawin`, `--version`, and `--dry-run` `rc=0`. |
| **NetBSD `>= 10`** | **`[UNKNOWN]`** | `9` EOL (`2026-08-31`); active `10.2`, `11.1`. `nlink` `%l`: `[UNKNOWN]`. | `10.1`: `head -c`, `stat -f` (`lstat:` prefix), `OpenSSL 3.0.12 -rawin`, `--version`, and `--dry-run` `rc=0`. |
| **DragonFly BSD** | **`[UNKNOWN]`** | `6.4.2` stable; `6.6-rc1` tagged `2026-12-18`. | `0` probes executed. |
| **Bash `4.0` (minimum compatibility)** | **`[UNKNOWN]`** | Official `bash:4.0` (`4.0.44`) container. | `bash -n`, `declare -A`, `${x,,}`/`${x^^}`, and `PIPESTATUS` matrix `PASS`. |

---

### 6. Final Note — Differences from Previous Versions

Main changes introduced in `v2.9.0.0` relevant when upgrading from earlier versions:

- **`extras/` integrity and installation:** the **Ed25519** signature (`manifest.sha256.sig` + `official-ed25519.pub`) is now **mandatory** alongside `manifest.sha256`; `--install-extras` writes strictly inside `BASH4LLM_DIR`; unused internal `manifest_*` helpers were removed.
- **Path and environment security:** added rejection of hard-linked regular files (`nlink != 1`) and boot-time `stat` `nlink` probing; `BASH4LLM_IGNORE_SEC_CHECKS` is no longer honored as a global bypass; `BASH4LLM_AUTH_TOKEN` is unset at startup; `BASH4LLM_VAULT_ENABLED` and `STREAM_MODE` are strictly validated (`rc=15` on invalid values); `_thread_hash()` checks `shasum -a 256` before falling back to filename-safe `base64`.
- **CLI and manuals:** added `--man` and `--man-it` (Ed25519 + SHA-256 verified with secure paging); legacy `--run-all-test` and `--run-all-tests` flags and the `extras/test/` gatekeeper were removed (`--test` is now a neutral placeholder returning `rc=15`; repository tests reside in `tests/`, and `tools/generate-manifest.sh` lives outside `extras/`).
- **Portability, sanitization, and hooks:** `head -c` / `ghead -c` moved from a fatal boot check to an *on-demand* check for Mode B only; native sanitization is built into the Core (`--sanitize`); hooks execute only when explicitly enabled (`BASH4LLM_HOOK_MODULE`).
- **Pre-parser and `dry-run`:** the early pre-parser now skips option values to avoid false positives; `build_payload_from_vars()` runs in an isolated sandbox under `--dry-run`.
- **Optional Vault compatibility:** when using the optional Key Vault extra, the Core supports only the `B4LV2` format.
- **Optional `--auth` / `--authentication` hub (test branch, verification `[UNKNOWN]`):** added `_dispatch_auth_cli()` (55 `readonly -f` functions total), pre-parser `break` rules, and preservation of `BASH4LLM_REQUIRE_VAULT`/`JSON_DIAGNOSTICS` in `_run_clean_env()` for `extras/auth/auth-cli.sh` and `oauth_sts.py`. Pending execution of the new offline test suite.

---
