[![Logo 320](docs/img/bash4llm320.png "Logo bash4llm")](README.md)

# Providers  
**[🇮🇹 Italiano](#-sezione-italiana) / [🇬🇧 English](#-english-section)**

Bash4LLM⁺ `v2.9.0.0` (`BASH4LLM_SUPPORTED_PROVIDER_API=1`)

---

## 🇮🇹 Sezione Italiana

# Contratto Provider per Bash4LLM⁺

Questo documento definisce il **contratto ufficiale** (API v1, `BASH4LLM_SUPPORTED_PROVIDER_API=1`) per la creazione o l'integrazione di provider esterni compatibili con Bash4LLM⁺ (`v2.9.0.0`, `post-C3`).  
Un *provider* è un modulo Bash che implementa un adattatore per un'API LLM specifica (es. `gemini`, `huggingface`, `mistral`, `openrouter`, oltre al provider integrato `groq`).

I provider vengono caricati in modalità isolata e risolti in base ai domini di fiducia:
- **Builtin**: Provider integrati nel Core (`groq`; forzabile con `--provider builtin:groq`).
- **Vendor**: `bash4llm.d/extras/providers/<nome>.sh` (moduli opzionali distribuiti e firmati obbligatoriamente).
- **Local**: `bash4llm.d/local-extras/providers/<nome>.sh` (moduli locali gestiti dall'utente).

---

## 1. Caricamento, Isolamento (Staging Anti-TOCTOU) e Contratto API

La funzione del Core `load_provider_module()` carica i moduli esterni attraverso i seguenti passaggi *fail-closed*:

1. **Snapshot ambiente e verifica pre-staging:** `_provider_env_snapshot` salva `PATH`, `PWD`, `IFS`, `CDPATH`, `LANG` e `LC_ALL` (ripristinati a fine operazione da `_provider_env_restore`). Il file sorgente viene controllato subito tramite `validate_path_security`.
2. **Copia di staging (`_safe_copy_regular_file`):** Il file del provider viene copiato senza seguire symlink in una copia temporanea `0600` dentro **`$BASH4LLM_TMPDIR`** (`staged.<provider>.XXXXXX`).
3. **Verifica integrità (`verify_module_integrity`) e sintassi (`bash -n`):** Sulla copia di staging vengono eseguite le verifiche di dominio (Ed25519 + SHA-256 per `vendor`, `validate_path_security` per `local`) e la convalida sintattica `bash -n`.
4. **Import in sotto-shell isolata e Whitelist (`comm`):** Il caricamento usa una subshell con FD `3`/`8` chiusi, pulizia segreti `_strip_secret_vars`, verifica dei due entrypoint obbligatori (`buildpayload_<provider>` e `call_api_<provider>`) e filtro `comm -13` che importa tramite `declare -f` **esclusivamente le 8 funzioni autorizzate dell'interfaccia** (bloccando ed elidendo eventuali altre funzioni). Richiede la presenza di `comm` nel `PATH` (`rc=15` se assente).
5. **Contratto di Versione API:** Il provider può dichiarare `BASH4LLM_PROVIDER_API_VERSION` (intero positivo). Se il valore è invalido o supera `BASH4LLM_SUPPORTED_PROVIDER_API` (`1`), l'import fallisce e il Core arresta il caricamento con codice di errore **`17` (`BASH4LLM_ERR_SEC`)**.
6. **Nessuna persistenza di codice globale:** Variabili globali o codice eseguito al di fuori delle 8 funzioni autorizzate non vengono esportati nel runtime principale; al termine il Core registra `ui_state/provider_capabilities.json` e aggiorna `MODELS_FILE` (`sync_models_file_path`).

---

## 2. Requisiti di Sicurezza del File e Firma Ed25519

Ogni modulo del dominio **Vendor** deve superare `validate_path_security()`, la verifica obbligatoria della **firma crittografica Ed25519** (`manifest.sha256.sig` con `official-ed25519.pub` su snapshot isolato in `$BASH4LLM_TMPDIR`) e il controllo univoco dell'hash SHA-256 in `extras/manifest.sha256`. I moduli del dominio **Local** devono superare `validate_path_security()` soddisfacendo tutti i seguenti requisiti:

- Essere un file regolare (`-f`), non SUID/SGID/Sticky, e con **conteggio hardlink `nlink == 1`** (file con `nlink != 1`, es. `cp -l`, vengono rifiutati).
- Non essere né attraversare alcun symlink (`_verify_path_no_symlinks`; unica eccezione controllata su macOS `/var -> private/var` con proprietario UID 0).
- Avere proprietario (UID numerico) coincidente con l'utente corrente, sia sul file sia sulla directory padre.
- Non avere permessi di scrittura per gruppo o altri (`0700` per directory, `0600` per il modulo).
- Su WSL 2 risiedere su filesystem Tier-1 (`ext4`/`tmpfs`, mai `drvfs`/`9p`/`virtiofs`); su Cygwin non usare percorsi UNC `//`. (`BASH4LLM_IGNORE_SEC_CHECKS` non viene onorata).

Il nome del provider deve rispettare `^[a-zA-Z0-9_-]+$` ed è derivato dal filename senza `.sh`. Da CLI si usa `--provider <nome>` oppure esplicitamente `--provider builtin:groq`, `--provider vendor:<nome>`, `--provider local:<nome>` (`--provider=` con `=` non è supportato). In risoluzione implicita vige la precedenza `vendor` → `local` → `builtin` con avviso di shadowing.

---

## 3. Interfaccia del Provider e Helper Condivisi (`P-NEUTRAL`)

Il Core di Bash4LLM⁺ interagisce con i provider tramite al massimo **8 funzioni whitelisted**. Per essere valido, un provider **deve implementare le 2 funzioni obbligatorie** (`buildpayload_<provider>` e `call_api_<provider>`); le altre 6 sono opzionali.

Per evitare duplicazione di codice critico per la sicurezza, il Core esporta (e protegge come `readonly -f`) **11 helper condivisi `P-NEUTRAL`**:
- `_b4l_provider_resolve_key <prov> <out_var>`
- `_b4l_provider_collect_messages <out_msgs_file>`
- `_b4l_provider_finalize_payload <tmp_payload> [use_stage=1]`
- `_b4l_provider_build_payload_openai [use_stage=1]`
- `_b4l_provider_call_sync <url> <auth> [resp_transform_jq] [-- <extra_curl_opts...>]`
- `_b4l_provider_call_streaming <url> <auth> <jq_mode_b> <jq_san_a> <jq_raw_a> <jq_err_scan> <jq_synth> [-- <extra_curl_opts...>]`
- `_b4l_provider_call_streaming_openai <url> <auth> [-- <extra_curl_opts...>]`
- `_b4l_provider_fetch_json <url> <auth> <out_file> <err_file> [-- <extra_curl_opts...>]`
- `_b4l_provider_save_models <src_file> <dest_file>`
- `_b4l_provider_validate_key <url> <auth> [-- <extra_curl_opts...>]`
- `_b4l_provider_auto_select_model <prov> <models_file>`

---

### 3.1. Funzioni Obbligatorie (Core Interface)

#### ✔️ `buildpayload_<provider>()`

**Responsabilità:**
- Costruire il payload JSON compatibile con lo schema dell'API di destinazione, usando preferibilmente `_b4l_provider_build_payload_openai 1` (per API OpenAI-compatibili) oppure `_b4l_provider_collect_messages` + `_b4l_provider_finalize_payload` (per schemi custom).
- Rispettare la precedenza degli input gestita dal Core (`JSON_INPUT` / `MESSAGES_JSON` / `BUILD_MESSAGES_FILE` / `CONTENT` + `SYSTEM_PROMPT`, validando i messaggi e usando `jq --rawfile` per evitare limiti `argv`).
- Leggere `MODEL`, `TEMPERATURE`/`TURE`, `MAX_TOKENS`, `STREAM_MODE`.
- Scrivere e validare il payload finale esportando `$PAYLOAD` (JSON o `.b64` tramite `stage_b64` / `_b4l_provider_finalize_payload`), senza produrre output su `stdout`.
- In caso di errore restituire `"${BASH4LLM_ERR_TMP:-15}"` o `"${BASH4LLM_ERR_PARSE:-13}"`.
- **Nota `--dry-run`:** Quando `DRY_RUN=1`, il Core esegue `buildpayload_<provider>` in una **subshell sandbox isolata** priva di variabili segrete e verifica integrità e contenimento di `MODEL` e `$PAYLOAD`.

---

#### ✔️ `call_api_<provider>()` (Non-streaming)

**Responsabilità:**
- Rispettare `enforce_network_policy` (no rete con `DRY_RUN=1` o `BASH4LLM_SKIP_NETWORK=1`) e decodificare `$PAYLOAD` se termina con `.b64`.
- Utilizzare preferibilmente `_b4l_provider_call_sync "$url" "$auth" [resp_transform_jq]`, oppure instradare la richiesta esclusivamente tramite `_exec_curl_secure()` (`-H @"$hdr_file"` `0600` dentro `_run_clean_env`). **È vietato** passare token in `argv` (`-H "Authorization: ..."` o `?key=...`) o su `/dev/fd`.
- Se l'API usa un header diverso da `Authorization: Bearer <token>`, `_exec_curl_secure` accetta come argomento `<api_key>` una riga di header nel formato `authorization:`, `x-api-key:`, `api-key:` o `x-goog-api-key:` (priva di caratteri di controllo, pena `rc=17`).
- Salvare (o normalizzare tramite `resp_transform_jq`) la risposta JSON in `$RESP` secondo lo schema atteso da `extract_text_from_resp()` (`choices[].message.content`).
- Restituire `0` in caso di successo, altrimenti `"${BASH4LLM_ERR_API:-16}"`, `"${BASH4LLM_ERR_CURL_FAILED:-12}"` o `"${BASH4LLM_ERR_SEC:-17}"`.

---

### 3.2. Funzioni Opzionali (Extended Interface)

#### ➕ `call_api_streaming_<provider>()`

**Responsabilità:**
- Utilizzare **`_b4l_provider_call_streaming_openai`** (API OpenAI-compatibili) oppure **`_b4l_provider_call_streaming`** (API SSE personalizzate con 5 filtri `jq`), evitando pipeline manuali prive di decodifica `.b64` o controlli di soglia.
- Garantire il supporto completo a **Mode A** (raw tee limitato a `20 MiB`, con supporto a `SANITIZE_OUTPUT=1` / `_sanitize_ecma48_utf8 --sse-b64lines`) e **Mode B** (buffer `10 MiB` con `$BASH4LLM_HEAD_C_BIN -c` quando sono attivi `--validate-sml` o `--validate-regex`), controllo codice HTTP (`-D`), scansione errori SSE, sintesi di `$RESP` e aggiornamento di `ui_state/last_api.json`.
- Restituire `0` in caso di successo, o il codice errore appropriato in caso di fallimento.

---

#### ➕ `refresh_models_<provider>([dest_file])`

**Responsabilità:**
- Ricevere opzionalmente `$1` (fallback `${MODELS_FILE}`) e interrogare l'endpoint dei modelli usando `_b4l_provider_fetch_json` (via `_exec_curl_secure` e `enforce_network_policy`).
- Normalizzare e salvare il catalogo nel file isolato per provider (`models/<provider>.txt`) tramite **`_b4l_provider_save_models`** (`b64_atomic_write` + `lock_exec "$MODELS_LOCK"`).
- Eventuale URL di default del provider va persistito in `canonical_provider_url_file` tramite `write_provider_url_if_missing` (validato da `_validate_provider_url`).
- Restituire `0` in caso di successo.

---

#### ➕ `validate_key_<provider>([key])`

**Responsabilità:**
- Verificare la validità della chiave tramite richiesta `GET` leggera usando **`_b4l_provider_validate_key`** (`_exec_curl_secure` con `--max-time 10`).
- Rispettare il contratto dei codici di ritorno: `0` = valida (HTTP 200), `1` = HTTP diverso da 200 / argomento mancante, `12` = bloccata da `enforce_network_policy`, `17` = violazione policy sicurezza, `28` = errore/timeout di rete (`curl`).

---

#### ➕ `validate_model_<provider>(model)`

**Responsabilità:**
- Verificare se l'identificativo di modello passato in `$1` è valido e supportato dal provider (es. delegando a `validate_model_core "$1"` più eventuali vincoli specifici).
- Restituire `0` se valido, non-zero (o `17` su errori di sicurezza) se non valido.

---

#### ➕ `auto_select_model_<provider>()`

**Responsabilità:**
- Ispezionare `config/model.<provider>` e il catalogo locale `$MODELS_FILE` (preferibilmente via **`_b4l_provider_auto_select_model "$provider" "$MODELS_FILE"`**) e stampare su `stdout` il primo modello valido normalizzato.
- Restituire `0` in caso di successo, `1` se non è disponibile alcun modello valido (o `17` su violazione sicurezza).

---

### 3.3. `normalize_model_<provider>(raw_name)` (Opzionale)
* **Responsabilità:** Riceve in `$1` il nome grezzo del modello e stampa su `stdout` il nome normalizzato.
* **Isolamento:** Eseguita da `_normalize_model_name()` in sotto-shell isolata con filtraggio finale whitelist `[a-zA-Z0-9._/:+@=-]` e memorizzazione in `BASH4LLM_MODEL_CACHE`.

---

## 4. Variabili garantite dal CORE

Il CORE rende disponibili per il provider le seguenti variabili e stati:

- `PROVIDER`, `MODEL`, `CONTENT`, `TEMPERATURE`, `TURE`, `MAX_TOKENS`, `STREAM_MODE`, `DRY_RUN`
- `JSON_INPUT`, `MESSAGES_JSON`, `BUILD_MESSAGES_FILE`, `SYSTEM_PROMPT`
- `PAYLOAD`, `RESP`, `ERRF`, `RUN_TMPDIR`, `BASH4LLM_TMPDIR`, `MODELS_FILE`, `MAX_MODELS`, `CURL_BASE_OPTS`
- `BASH4LLM_PROVIDER_URL`, `BASH4LLM_SUPPORTED_PROVIDER_API`
- `VALIDATE_SML`, `VALIDATE_REGEX`, `SANITIZE_OUTPUT`, `BASH4LLM_HEAD_C_BIN`

Il provider non deve sovrascrivere le variabili di configurazione/percorso protette nello scope globale del Core (eccetto `PAYLOAD` in `buildpayload_*` e `MODEL` quando estratto da `BUILD_MESSAGES_FILE`). **`BASH4LLM_API_KEY` è riservata/disabilitata (`_is_protected_env_name`) e non viene né fornita né letta dal Core.**

---

### 4.1. Risoluzione dell'API Key e Policy Vault (`B4LV2`)

La chiave di autenticazione viene acquisita prima delle chiamate di rete da `ensure_api_key_for_provider()`:

1. **Vault Cifrato OpenSSL (`B4LV2`):** Se `BASH4LLM_OPENSSL_ACTIVE=1` e il Vault esiste, decifra in RAM (`BASH4LLM_DECRYPTED_VAULT_JSON`, non esportata) la chiave del provider con verifica PBKDF2 / Encrypt-then-MAC (`rc=17` *fail-closed* in caso di errore o assenza PBKDF2).
2. **`PROVIDER_API_ENV_<prov_id>`:** Variabile personalizzata, validata contro `_is_protected_env_name()` (nomi riservati come `PATH`, `BASH4LLM_API_KEY`, `LD_*`, ecc. causano **`rc=17`**).
3. **Variabile canonica specifica del provider:** `<PROV_UPPER>_API_KEY` (es. `GEMINI_API_KEY`, `MISTRAL_API_KEY`, `HUGGINGFACE_API_KEY`, `OPENROUTER_API_KEY`).
4. **Prompt interattivo nascosto (`read_secure_input`):** Solo se `[ -t 0 ]` e `BASH4LLM_REQUIRE_VAULT != 1`.

Se `BASH4LLM_REQUIRE_VAULT=1`, il recupero da variabili d'ambiente o prompt è vietato (`rc=17`). Durante le chiamate provider, il Core utilizza `_with_scoped_provider_key_export` per rendere disponibile temporaneamente la sola variabile risolta; all'interno del provider è sufficiente usare **`_b4l_provider_resolve_key "<provider>" api_key`** (`rc=0`, `10` se assente, `17` se variabile proibita), senza mai leggere `BASH4LLM_API_KEY`.

---

## 5. Invarianti e Regole di Sicurezza

🚫 **Il provider NON deve:**
- Modificare la directory di lavoro (`cd`) né l'ambiente globale (`PATH`, `IFS`, `LANG`, `LC_ALL`).
- Definire funzioni al di fuori delle 8 autorizzate dall'interfaccia (verrebbero bloccate dal filtro `comm`).
- Scrivere file temporanei in `/tmp` o percorsi condivisi (usare sempre `_tmpf` / `_mktemp_in_dir` dentro `RUN_TMPDIR`/`BASH4LLM_TMPDIR` con `0600`/`0700`).
- Passare chiavi API o token in `argv` di `curl` né chiamare `curl` direttamente al di fuori di `_exec_curl_secure`.
- Utilizzare `eval` o leggere `BASH4LLM_API_KEY`.
- Chiamare direttamente `flock` o `cp -f -P` per copie singole (usare `atomic_write`, `lock_exec`, `_safe_copy_regular_file`).

⚠️ **Il provider DEVE:**
- Rispettare il contratto `BASH4LLM_PROVIDER_API_VERSION=1`.
- Produrre payload e `$RESP` JSON sintatticamente validi, usando `jq --rawfile` / `--slurpfile` per dati potenzialmente grandi.
- Rispettare `enforce_network_policy` / `DRY_RUN=1` evitando qualsiasi chiamata di rete in dry-run o con `BASH4LLM_SKIP_NETWORK=1`.

---

## 6. Esempio Minimo di Struttura Compatibile (con Helper `P-NEUTRAL`)

```sh
# Declare Provider API Version Contract (v1)
BASH4LLM_PROVIDER_API_VERSION=1

# -------------------------
# buildpayload_example
# -------------------------
buildpayload_example() {
  # Uses Core P-NEUTRAL OpenAI payload builder (handles JSON_INPUT, MESSAGES_JSON,
  # BUILD_MESSAGES_FILE, SYSTEM_PROMPT, --rawfile, validation, and stage_b64)
  _b4l_provider_build_payload_openai 1
}

# -------------------------
# call_api_example
# -------------------------
call_api_example() {
  local api_key="" _rk_rc=0 url=""
  url="${BASH4LLM_PROVIDER_URL:-https://api.example.com/v1/chat/completions}"

  if ! enforce_network_policy >/dev/null 2>&1; then
    _b4l_provider_call_sync "$url" "" ""
    return $?
  fi

  _b4l_provider_resolve_key "example" api_key || _rk_rc=$?
  if [ "$_rk_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_rk_rc" -ne 0 ] || [ -z "$api_key" ]; then
    return "${BASH4LLM_ERR_NO_API_KEY:-10}"
  fi

  # Routes POST via _exec_curl_secure (-H @hdr_file 0600, _run_clean_env, .b64 decode, HTTP check)
  _b4l_provider_call_sync "$url" "$api_key" ""
}

# -------------------------
# call_api_streaming_example (optional)
# -------------------------
call_api_streaming_example() {
  local api_key="" _rk_rc=0 url=""
  url="${BASH4LLM_PROVIDER_URL:-https://api.example.com/v1/chat/completions}"

  if ! enforce_network_policy >/dev/null 2>&1; then
    _b4l_provider_call_streaming_openai "$url" ""
    return $?
  fi

  _b4l_provider_resolve_key "example" api_key || _rk_rc=$?
  [ "$_rk_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ] && return "${BASH4LLM_ERR_SEC:-17}"
  [ "$_rk_rc" -ne 0 ] || [ -z "$api_key" ] && return "${BASH4LLM_ERR_NO_API_KEY:-10}"

  _b4l_provider_call_streaming_openai "$url" "$api_key"
}
```

---

## 🇬🇧 English Section

# Provider Contract for Bash4LLM⁺

This document defines the **official contract** (API v1, `BASH4LLM_SUPPORTED_PROVIDER_API=1`) for creating or integrating external providers compatible with Bash4LLM⁺ (`v2.9.0.0`, `post-C3`).  
A *provider* is a Bash module implementing an adapter for a specific LLM API (e.g., `gemini`, `huggingface`, `mistral`, `openrouter`, alongside built-in `groq`).

Providers are loaded in an isolated sandbox and resolved based on trust domains:
- **Builtin**: Providers embedded directly in Core (`groq`; explicitly selectable via `--provider builtin:groq`).
- **Vendor**: `bash4llm.d/extras/providers/<name>.sh` (optional distributed and mandatorily signed modules).
- **Local**: `bash4llm.d/local-extras/providers/<name>.sh` (local user-managed modules).

---

## 1. Loading, Isolation (Anti-TOCTOU Staging), and API Contract

The Core function `load_provider_module()` loads external modules through the following fail-closed steps:

1. **Environment snapshot and pre-staging validation:** `_provider_env_snapshot` saves `PATH`, `PWD`, `IFS`, `CDPATH`, `LANG`, and `LC_ALL` (restored afterward by `_provider_env_restore`). The source path is immediately checked via `validate_path_security`.
2. **Staging copy (`_safe_copy_regular_file`):** The provider file is copied without following symlinks into an isolated `0600` temp file inside **`$BASH4LLM_TMPDIR`** (`staged.<provider>.XXXXXX`).
3. **Integrity verification (`verify_module_integrity`) and syntax check (`bash -n`):** The staging copy undergoes domain verification (mandatory Ed25519 + SHA-256 for `vendor`, `validate_path_security` for `local`) and `bash -n` syntax validation.
4. **Isolated subshell import and Whitelist (`comm`):** Loading executes in a subshell with FDs `3`/`8` closed, secret variable stripping via `_strip_secret_vars`, verification of the two mandatory entrypoints (`buildpayload_<provider>` and `call_api_<provider>`), and `comm -13` filtering that exports via `declare -f` **strictly the 8 authorized interface functions** (blocking and discarding any other function). Requires `comm` in `PATH` (`rc=15` if absent).
5. **API Version Contract:** A provider may declare `BASH4LLM_PROVIDER_API_VERSION` (positive integer). If invalid or greater than `BASH4LLM_SUPPORTED_PROVIDER_API` (`1`), import fails and Core aborts loading with exit code **`17` (`BASH4LLM_ERR_SEC`)**.
6. **Zero global code persistence:** Global variables or top-level statements outside the 8 authorized functions do not persist in the main runtime; afterward Core writes `ui_state/provider_capabilities.json` and updates `MODELS_FILE` (`sync_models_file_path`).

---

## 2. File Security Requirements and Ed25519 Signature

Every module in the **Vendor** domain must pass `validate_path_security()`, mandatory **Ed25519 cryptographic signature** verification (`manifest.sha256.sig` with `official-ed25519.pub` on an isolated snapshot in `$BASH4LLM_TMPDIR`), and unique SHA-256 matching against `extras/manifest.sha256`. Modules in the **Local** domain must pass `validate_path_security()` satisfying all of the following:

- Be a regular file (`-f`), without SUID/SGID/Sticky bits, and have **hardlink count `nlink == 1`** (files with `nlink != 1`, e.g., `cp -l`, are rejected).
- Neither be nor traverse any symlink (`_verify_path_no_symlinks`; sole controlled macOS exception `/var -> private/var` owned by UID 0).
- Be owned (matching numeric UID) by the current user, for both the file and its parent directory.
- Have zero group or world write permissions (`0700` for directories, `0600` for module files).
- On WSL 2, reside on a Tier-1 filesystem (`ext4`/`tmpfs`, never `drvfs`/`9p`/`virtiofs`); on Cygwin, never use UNC `//` paths. (`BASH4LLM_IGNORE_SEC_CHECKS` is ignored).

The provider name must match `^[a-zA-Z0-9_-]+$` and is derived from the filename without `.sh`. CLI selection uses `--provider <name>` or explicit `--provider builtin:groq`, `--provider vendor:<name>`, `--provider local:<name>` (`--provider=` with `=` is not supported). Implicit resolution uses `vendor` → `local` → `builtin` precedence with shadowing warnings.

---

## 3. Provider Interface and Shared Helpers (`P-NEUTRAL`)

The Bash4LLM⁺ Core interacts with providers via up to **8 whitelisted functions**. To be valid, a provider **must implement the 2 mandatory functions** (`buildpayload_<provider>` and `call_api_<provider>`); the remaining 6 are optional.

To avoid duplicating security-critical boilerplate, Core exposes (and locks as `readonly -f`) **11 shared `P-NEUTRAL` helpers**:
- `_b4l_provider_resolve_key <prov> <out_var>`
- `_b4l_provider_collect_messages <out_msgs_file>`
- `_b4l_provider_finalize_payload <tmp_payload> [use_stage=1]`
- `_b4l_provider_build_payload_openai [use_stage=1]`
- `_b4l_provider_call_sync <url> <auth> [resp_transform_jq] [-- <extra_curl_opts...>]`
- `_b4l_provider_call_streaming <url> <auth> <jq_mode_b> <jq_san_a> <jq_raw_a> <jq_err_scan> <jq_synth> [-- <extra_curl_opts...>]`
- `_b4l_provider_call_streaming_openai <url> <auth> [-- <extra_curl_opts...>]`
- `_b4l_provider_fetch_json <url> <auth> <out_file> <err_file> [-- <extra_curl_opts...>]`
- `_b4l_provider_save_models <src_file> <dest_file>`
- `_b4l_provider_validate_key <url> <auth> [-- <extra_curl_opts...>]`
- `_b4l_provider_auto_select_model <prov> <models_file>`

---

### 3.1. Mandatory Functions (Core Interface)

#### ✔️ `buildpayload_<provider>()`

**Responsibilities:**
- Construct a JSON payload matching the target API schema, preferably via `_b4l_provider_build_payload_openai 1` (for OpenAI-compatible APIs) or `_b4l_provider_collect_messages` + `_b4l_provider_finalize_payload` (for custom schemas).
- Respect Core's input precedence (`JSON_INPUT` / `MESSAGES_JSON` / `BUILD_MESSAGES_FILE` / `CONTENT` + `SYSTEM_PROMPT`, with message schema validation and `jq --rawfile` to avoid `argv` limits).
- Read `MODEL`, `TEMPERATURE`/`TURE`, `MAX_TOKENS`, `STREAM_MODE`.
- Write and validate final payload, exporting `$PAYLOAD` (plain JSON or `.b64` via `stage_b64` / `_b4l_provider_finalize_payload`), with no `stdout` output.
- Return `"${BASH4LLM_ERR_TMP:-15}"` or `"${BASH4LLM_ERR_PARSE:-13}"` on error.
- **`--dry-run` note:** When `DRY_RUN=1`, Core runs `buildpayload_<provider>` inside an **isolated sandbox subshell** stripped of secret variables and verifies `MODEL` and `$PAYLOAD` containment.

---

#### ✔️ `call_api_<provider>()` (Non-streaming)

**Responsibilities:**
- Respect `enforce_network_policy` (no network calls under `DRY_RUN=1` or `BASH4LLM_SKIP_NETWORK=1`) and decode `$PAYLOAD` if ending in `.b64`.
- Preferably use `_b4l_provider_call_sync "$url" "$auth" [resp_transform_jq]`, or route exclusively through `_exec_curl_secure()` (`0600` `-H @"$hdr_file"` inside `_run_clean_env`). **Never** pass tokens in `argv` (`-H "Authorization: ..."` or `?key=...`) or `/dev/fd`.
- For APIs requiring a custom header instead of `Authorization: Bearer <token>`, `_exec_curl_secure` accepts a header line in `<api_key>` matching `authorization:`, `x-api-key:`, `api-key:`, or `x-goog-api-key:` (rejecting control characters with `rc=17`).
- Save (or normalize via `resp_transform_jq`) the JSON response to `$RESP` following the schema expected by `extract_text_from_resp()` (`choices[].message.content`).
- Return `0` on success, otherwise `"${BASH4LLM_ERR_API:-16}"`, `"${BASH4LLM_ERR_CURL_FAILED:-12}"`, or `"${BASH4LLM_ERR_SEC:-17}"`.

---

### 3.2. Optional Functions (Extended Interface)

#### ➕ `call_api_streaming_<provider>()`

**Responsibilities:**
- Use **`_b4l_provider_call_streaming_openai`** (OpenAI-compatible SSE) or **`_b4l_provider_call_streaming`** (custom SSE formats via 5 `jq` filters), avoiding ad-hoc pipelines lacking `.b64` decoding or buffer bounds.
- Support both **Mode A** (`20 MiB` bounded raw tee, honoring `SANITIZE_OUTPUT=1` / `_sanitize_ecma48_utf8 --sse-b64lines`) and **Mode B** (`10 MiB` bounded buffer with `$BASH4LLM_HEAD_C_BIN -c` when `--validate-sml` or `--validate-regex` is active), HTTP header status check (`-D`), SSE error scanning, `$RESP` synthesis, and `ui_state/last_api.json` updates.
- Return `0` on success or the appropriate failure code.

---

#### ➕ `refresh_models_<provider>([dest_file])`

**Responsibilities:**
- Accept optional `$1` (fallback `${MODELS_FILE}`) and query the provider models endpoint via `_b4l_provider_fetch_json` (using `_exec_curl_secure` and `enforce_network_policy`).
- Normalize and persist the catalog into the per-provider file (`models/<provider>.txt`) via **`_b4l_provider_save_models`** (`b64_atomic_write` + `lock_exec "$MODELS_LOCK"`).
- Persist any default provider URL via `write_provider_url_if_missing` into `canonical_provider_url_file` (validated by `_validate_provider_url`).
- Return `0` on success.

---

#### ➕ `validate_key_<provider>([key])`

**Responsibilities:**
- Verify API key validity via lightweight `GET` using **`_b4l_provider_validate_key`** (`_exec_curl_secure` with `--max-time 10`).
- Follow the return code contract: `0` = valid (HTTP 200), `1` = non-200 HTTP / missing arg, `12` = blocked by `enforce_network_policy`, `17` = security policy violation, `28` = network/`curl` failure or timeout.

---

#### ➕ `validate_model_<provider>(model)`

**Responsibilities:**
- Verify whether the model identifier passed in `$1` is valid and supported by the provider (e.g., delegating to `validate_model_core "$1"` plus provider-specific rules).
- Return `0` if valid, non-zero (or `17` on security error) if invalid.

---

#### ➕ `auto_select_model_<provider>()`

**Responsibilities:**
- Inspect `config/model.<provider>` and local `$MODELS_FILE` (preferably via **`_b4l_provider_auto_select_model "$provider" "$MODELS_FILE"`**) and print the first valid normalized model name to `stdout`.
- Return `0` on success, `1` if no valid model is available (or `17` on security violation).

---

### 3.3. `normalize_model_<provider>(raw_name)` (Optional)
* **Responsibilities:** Receives raw model string in `$1` and prints the normalized model name to `stdout`.
* **Isolation:** Executed by `_normalize_model_name()` inside an isolated subshell with output whitelist filtering `[a-zA-Z0-9._/:+@=-]` and caching in `BASH4LLM_MODEL_CACHE`.

---

## 4. Variables Guaranteed by CORE

CORE provides the following runtime variables and flags:

- `PROVIDER`, `MODEL`, `CONTENT`, `TEMPERATURE`, `TURE`, `MAX_TOKENS`, `STREAM_MODE`, `DRY_RUN`
- `JSON_INPUT`, `MESSAGES_JSON`, `BUILD_MESSAGES_FILE`, `SYSTEM_PROMPT`
- `PAYLOAD`, `RESP`, `ERRF`, `RUN_TMPDIR`, `BASH4LLM_TMPDIR`, `MODELS_FILE`, `MAX_MODELS`, `CURL_BASE_OPTS`
- `BASH4LLM_PROVIDER_URL`, `BASH4LLM_SUPPORTED_PROVIDER_API`
- `VALIDATE_SML`, `VALIDATE_REGEX`, `SANITIZE_OUTPUT`, `BASH4LLM_HEAD_C_BIN`

Providers must not overwrite protected Core config/path globals (except `PAYLOAD` in `buildpayload_*` and `MODEL` when read from `BUILD_MESSAGES_FILE`). **`BASH4LLM_API_KEY` is protected/disabled (`_is_protected_env_name`) and is neither supplied nor read by Core.**

---

### 4.1. API Key Resolution and Vault Policy (`B4LV2`)

Authentication keys are resolved prior to network calls by `ensure_api_key_for_provider()`:

1. **Encrypted OpenSSL Vault (`B4LV2`):** When `BASH4LLM_OPENSSL_ACTIVE=1` and the Vault exists, decrypts the provider key into RAM (`BASH4LLM_DECRYPTED_VAULT_JSON`, unexported) using PBKDF2 / Encrypt-then-MAC verification (`rc=17` fail-closed on failure or missing PBKDF2).
2. **`PROVIDER_API_ENV_<prov_id>`:** Custom variable name, validated against `_is_protected_env_name()` (protected names like `PATH`, `BASH4LLM_API_KEY`, `LD_*`, etc. fail with **`rc=17`**).
3. **Canonical per-provider variable:** `<PROV_UPPER>_API_KEY` (e.g., `GEMINI_API_KEY`, `MISTRAL_API_KEY`, `HUGGINGFACE_API_KEY`, `OPENROUTER_API_KEY`).
4. **Hidden interactive TTY prompt (`read_secure_input`):** Only if `[ -t 0 ]` and `BASH4LLM_REQUIRE_VAULT != 1`.

When `BASH4LLM_REQUIRE_VAULT=1`, reading from environment variables or interactive prompts is forbidden (`rc=17`). Around provider calls, Core uses `_with_scoped_provider_key_export` to temporarily expose only the resolved key variable; inside the provider simply call **`_b4l_provider_resolve_key "<provider>" api_key`** (`rc=0`, `10` if missing, `17` if protected variable), never `BASH4LLM_API_KEY`.

---

## 5. Security Rules and Invariants

🚫 **The provider MUST NOT:**
- Change working directory (`cd`) or mutate global shell state (`PATH`, `IFS`, `LANG`, `LC_ALL`).
- Define functions outside the 8 whitelisted interface names (blocked by `comm` filtering).
- Write temporary files to `/tmp` or shared paths (always use `_tmpf` / `_mktemp_in_dir` inside `RUN_TMPDIR`/`BASH4LLM_TMPDIR` with `0600`/`0700`).
- Pass API keys or Bearer tokens in `curl` `argv`, or invoke `curl` outside `_exec_curl_secure`.
- Use `eval` or read `BASH4LLM_API_KEY`.
- Invoke `flock` directly or `cp -f -P` for single-file staging (use `atomic_write`, `lock_exec`, `_safe_copy_regular_file`).

⚠️ **The provider MUST:**
- Comply with `BASH4LLM_PROVIDER_API_VERSION=1`.
- Produce valid JSON payloads and `$RESP` objects, using `jq --rawfile` / `--slurpfile` for large inputs.
- Honor `enforce_network_policy` / `DRY_RUN=1` without making network calls in dry-run or when `BASH4LLM_SKIP_NETWORK=1`.

---

## 6. Minimal Compatible Template (Using `P-NEUTRAL` Helpers)

```sh
# Declare Provider API Version Contract (v1)
BASH4LLM_PROVIDER_API_VERSION=1

# -------------------------
# buildpayload_example
# -------------------------
buildpayload_example() {
  # Uses Core P-NEUTRAL OpenAI payload builder (handles JSON_INPUT, MESSAGES_JSON,
  # BUILD_MESSAGES_FILE, SYSTEM_PROMPT, --rawfile, validation, and stage_b64)
  _b4l_provider_build_payload_openai 1
}

# -------------------------
# call_api_example
# -------------------------
call_api_example() {
  local api_key="" _rk_rc=0 url=""
  url="${BASH4LLM_PROVIDER_URL:-https://api.example.com/v1/chat/completions}"

  if ! enforce_network_policy >/dev/null 2>&1; then
    _b4l_provider_call_sync "$url" "" ""
    return $?
  fi

  _b4l_provider_resolve_key "example" api_key || _rk_rc=$?
  if [ "$_rk_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ]; then
    return "${BASH4LLM_ERR_SEC:-17}"
  elif [ "$_rk_rc" -ne 0 ] || [ -z "$api_key" ]; then
    return "${BASH4LLM_ERR_NO_API_KEY:-10}"
  fi

  # Routes POST via _exec_curl_secure (-H @hdr_file 0600, _run_clean_env, .b64 decode, HTTP check)
  _b4l_provider_call_sync "$url" "$api_key" ""
}

# -------------------------
# call_api_streaming_example (optional)
# -------------------------
call_api_streaming_example() {
  local api_key="" _rk_rc=0 url=""
  url="${BASH4LLM_PROVIDER_URL:-https://api.example.com/v1/chat/completions}"

  if ! enforce_network_policy >/dev/null 2>&1; then
    _b4l_provider_call_streaming_openai "$url" ""
    return $?
  fi

  _b4l_provider_resolve_key "example" api_key || _rk_rc=$?
  [ "$_rk_rc" -eq "${BASH4LLM_ERR_SEC:-17}" ] && return "${BASH4LLM_ERR_SEC:-17}"
  [ "$_rk_rc" -ne 0 ] || [ -z "$api_key" ] && return "${BASH4LLM_ERR_NO_API_KEY:-10}"

  _b4l_provider_call_streaming_openai "$url" "$api_key"
}
```
