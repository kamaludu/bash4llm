# Structured Metadata Layout (SML v2.0) [🇮🇹](#-sezione-italiana) [🇬🇧](#-english-section)

```text
                  +---------------------------------------+
                  |             USER INVOCATION           |
                  |   --template sml.txt --validate-sml   |
                  | GUI: [x] Validate SML + sml.txt       |
                  +---------------------------------------+
                                      |
                                      v
                  +---------------------------------------+
                  |       CORE: assemble_content()        |
                  |    Injects extras/templates/sml.txt   |
                  +---------------------------------------+
                                      |
                                      v
                  +---------------------------------------+
                  |     CORE: build_payload_from_vars()   |
                  |   Compiles JSON payload ($PAYLOAD)    |
                  +---------------------------------------+
                                      |
                                      v
                  +---------------------------------------+
                  |           LLM API INFERENCE           |
                  |    (Groq, Gemini, Mistral, etc.)      |
                  +---------------------------------------+
                                      |
                                      v
                  +---------------------------------------+
                  |     CORE: perform_request_once()      |
                  |  Extracts text ($RESP -> $text)       |
                  +---------------------------------------+
                                      |
                                      v
              +-----------------------------------------------+
              |    CORE: _validate_response_syntax_file()     |
              +-----------------------------------------------+
                     |                                 |
           [FAIL]    |                       [PASS]    |
                     v                                 v
  +------------------------------------+  +-------------------------+
  | * log_error "SYNTAX_VAL"           |  | execute_isolated_hook   |
  | * emit_json_diagnostics (code 13)  |  | "post" "$_hook_mod"     |
  | * release_thread_lock              |  +-------------------------+
  | * return 13 (BASH4LLM_ERR_PARSE)   |               |
  +------------------------------------+               v
                                         +--------------------------+
                                         | extras/hooks/sml-gate.sh |
                                         | * Enum/secrets/END_* gate|
                                         | * Optional fence unwrap  |
                                         | * Emit b64 payload       |
                                         +--------------------------+
                                                       |
                                                       v
                                         +--------------------------+
                                         | CORE: finalize_and_      |
                                         |        output()          |
                                         | (Stdout / GUI / NDJSON)  |
                                         +--------------------------+

```

## Architettura, Core Engine & Specifica del Safety Gate

## 🇮🇹 Sezione Italiana

## 1. Panoramica del Sistema & Flusso Topologico

Il sottosistema **Structured Metadata Layout (SML v2.0)** in **Bash4LLM⁺ (v2.9.0.0)** è una pipeline end-to-end di validazione semantica, sanitizzazione e sagomatura dell'output (output-shaping). Si estende su tre livelli architetturali:

1. **Core Layer (`bash4llm`):** Fornisce flag di runtime (`--validate-sml`), variabili di stato globali, validazione strutturale fail-closed (`_validate_response_syntax_file` / `_validate_sml_file`), mappatura degli errori (`SYNTAX_VAL` / codice `13`) e l'esecutore isolato degli hook opt-in (`execute_isolated_hook`, attivato solo tramite `BASH4LLM_HOOK_MODULE`).
2. **Template Layer (`extras/templates/sml.txt`):** Esegue il condizionamento a monte del prompt utilizzando la macro `{{CONTENT}}` per istruire l'LLM sull'esatto layout a 5 header.
3. **Boundary Hook Layer (`extras/hooks/sml-gate.sh`):** Opera all'interno di una subshell sandboxata come hook post-esecuzione semantico e di sicurezza, validando `EVIDENCE_TYPE`, bloccando transizioni critiche in `PROPOSED_TRANSITION`, rifiutando segreti o caratteri Unicode invisibili, e rimuovendo opzionalmente i fence Markdown (`BASH4LLM_SML_UNWRAP_FENCES=1`) prima di emettere `TRANSFORMED_PAYLOAD` in Base64.

---

## 2. Implementazione Core in `bash4llm`

Lo script core `bash4llm` integra nativamente la validazione SML e la gestione dello stato attraverso variabili dedicate, costanti di errore, opzioni CLI e fasi di esecuzione della pipeline.

### 2.1 Variabili Globali & Costanti
Definite in `SECTION: PRECORE_BOOT_SETUP_SHELL`:

* `VALIDATE_SML` *(Integer, Default: `0`)*: Toggle principale per la validazione sintattica SML v2.0. Impostato a `1` quando viene passato `--validate-sml`.
* `VALIDATE_REGEX` *(String, Default: `""`)*: Pattern POSIX Extended Regular Expression (ERE) passato tramite `--validate-regex`. Valutato concorrentemente con la validazione SML.
* `BASH4LLM_ERR_PARSE` *(Integer, Constant: `13`)*: Codice di uscita POSIX canonico per violazioni di sintassi e parser (`BASH4LLMERR_PARSE=13`).

### 2.2 Gatekeeper di Parsing CLI
Analizzati in `SECTION: CORE_SETUP_CLI_PARSE`:

```bash
--validate-sml)
  VALIDATE_SML=1
  shift
  ;;
--validate-regex)
  check_required_arg "--validate-regex" "$#"
  VALIDATE_REGEX="$2"
  VALIDATE_REGEX_CLI_SET=1
  shift 2
  ;;
--json-diagnostics)
  JSON_DIAGNOSTICS=1
  shift
  ;;
```

### 2.3 Funzione di Validazione della Sintassi: `_validate_response_syntax_file()`
Posizionata in `SECTION: CORE_SETUP_API_CALL`: invoca `_validate_sml_file()` (FSM strutturale SML v2.0 sulle 5 sezioni obbligatorie con corpo non vuoto, normalizzazione CRLF, rifiuto CR isolati/a metà riga e verifica ECMA-48/UTF-8) e, se impostato, `grep -qE -- "${VALIDATE_REGEX}"`. La verifica semantica dell'enum `EVIDENCE_TYPE` è demandata all'hook opt-in `extras/hooks/sml-gate.sh`.

### 2.4 Ciclo di Vita di Esecuzione Autorevole in `perform_request_once()`
In `SECTION: CORE_SETUP_API_CALL`, la validazione SML è collocata in un checkpoint autorevole:

1. **Preparazione Buffer:** il Core scrive in `$val_raw` `.choices[0].message.content` da `$RESP` (fallback a `extract_text_from_resp`, oppure `$CONTENT` solo se `DRY_RUN=1` e `$RESP` è vuoto) e, se `SANITIZE_OUTPUT=1`, applica `_sanitize_ecma48_utf8` in `$val_buf`.
2. **Controllo Gatekeeper Fail-Closed:**
   ```bash
   if ! _validate_response_syntax_file "$val_buf"; then
     rm -f "$val_buf" 2>/dev/null || true
     log_error "SYNTAX_VAL" "Response failed syntax validation."
     release_thread_lock
     return "${BASH4LLM_ERR_PARSE:-13}"
   fi
   ```
   *Nota:* il controllo precede l'uscita anticipata `DRY_RUN`/`BASH4LLM_SKIP_NETWORK`, ma il parser CLI del Core `v2.9.0.0` rifiuta `--dry-run` combinato con `--validate-sml`/`--validate-regex` (`rc=15`). Per il test offline usare `BASH4LLM_SKIP_NETWORK=1` (cfr. Sez. 6.1–6.2).
3. **Invocazione Opt-In dell'Hook & Isolamento in Subshell:**
   Eseguita solo se `BASH4LLM_HOOK_MODULE` è valorizzato esplicitamente (es. `sml-gate`):
   ```bash
   execute_isolated_hook "post" "$_hook_mod" "SUCCESS" "$rc" "$_hook_http"
   ```
4. **Sostituzione del Payload Zero-Eval:**
   Se `TRANSFORMED_PAYLOAD` viene emesso dall'hook opt-in, il Core valida la conformità RFC 4648 (`_is_valid_b64_rfc4648`), decodifica con `b64decode` e sovrascrive `$text` prima di inviarlo a `finalize_and_output` (`rc=13` se invalido o vuoto).

### 2.5 Parser della Whitelist di Sicurezza in `execute_isolated_hook()`
In `SECTION: PRECORE_RUN_UTIL_HELPERS`, l'esecutore dell'hook rimuove i segreti dall'ambiente tramite `_strip_secret_vars` (in subshell isolata, dopo copia in staging e verifica Ed25519 + SHA-256) e importa solo chiavi in whitelist (Zero-Eval): `BASH4LLM_RATE_LIMIT`, `FALLBACK_PAYLOAD` e `TRANSFORMED_PAYLOAD` (validati rigidamente tramite `_is_valid_b64_rfc4648`; payload invalidi restituiscono `rc=13` / `B64DECODE`).

---

## 3. Specifica Formale SML v2.0

### 3.1 Contratto dei Marcatori Obbligatori
La risposta deve iniziare alla riga 1 con `SML_VERSION: 2.0` e contenere in ordine esatto tutte e **4 le sezioni delimitate da `END_*`** (ciascun marcatore di apertura e chiusura da solo su una propria riga, con almeno una riga non vuota nel corpo):

| Blocco / Delimitatori | Regola | Descrizione |
| :--- | :--- | :--- |
| `SML_VERSION: 2.0` | **Mandatory** | Riga 1 esatta; dichiara la conformità alla versione `2.0`. |
| `LISTEN_SUMMARY:` … `END_LISTEN_SUMMARY` | **Mandatory** | Sintesi di ascolto attivo (1–2 frasi che riassumono l'intento dell'utente). |
| `CONVERSATION_OUTCOME:` … `END_CONVERSATION_OUTCOME` | **Mandatory** | Payload primario della risposta (spiegazione dettagliata, codice, soluzione). |
| `PROPOSED_TRANSITION:` … `END_PROPOSED_TRANSITION` | **Mandatory** | Passaggio operativo successivo, follow-up o chiusura conversazionale. |
| `EVIDENCE_TYPE:` … `END_EVIDENCE_TYPE` | **Mandatory** | Riga singola con il token della categoria epistemica (enum controllato da `sml-gate.sh`). |

### 3.2 Valori Enum Consentiti per `EVIDENCE_TYPE`
Il valore di `EVIDENCE_TYPE:` deve corrispondere rigorosamente a uno dei seguenti token:
* `FACTUAL`: Conoscenza oggettivamente verificata, citazioni della documentazione.
* `ANALYTICAL`: Ragionamento comparativo, valutazione dell'architettura, analisi tecnica.
* `PROCEDURAL`: Istruzioni passo-passo, implementazioni di codice, guide eseguibili.
* `CONVERSATIONAL`: Chiarimenti diretti, risposte informali, dialogo.
* `SYNTHETIC`: Ipotesi teoriche, simulazioni, generazione creativa.

### 3.3 Grammatica EBNF Formale
```ebnf
SML_Document       ::= "SML_VERSION: 2.0" NL
                       "LISTEN_SUMMARY:" NL Text_Block NL "END_LISTEN_SUMMARY" NL
                       "CONVERSATION_OUTCOME:" NL Text_Block NL "END_CONVERSATION_OUTCOME" NL
                       "PROPOSED_TRANSITION:" NL Text_Block NL "END_PROPOSED_TRANSITION" NL
                       "EVIDENCE_TYPE:" NL Evidence_Token NL "END_EVIDENCE_TYPE" ;

Evidence_Token     ::= [ \t]* ("FACTUAL" | "ANALYTICAL" | "PROCEDURAL" | "CONVERSATIONAL" | "SYNTHETIC") [ \t]* ;
Text_Block         ::= Line (NL Line)* ; (* almeno una riga non vuota; nessuna riga riservata dei delimitatori SML *)
NL                 ::= "\n" | "\r\n" ;
```

---

## 4. Moduli del Sottosistema Extras

### 4.1 Template di Input: `extras/templates/sml.txt`
* **Percorso del File:** `extras/templates/sml.txt`
* **Permessi:** `0600` (Lettura/Scrittura solo proprietario)
* **Macro:** Utilizza `{{CONTENT}}` per l'iniezione dinamica del prompt dell'utente.

```text
[SYSTEM INSTRUCTION: STRICT STRUCTURED METADATA LAYOUT (SML v2.0) ENFORCEMENT]
You are an AI assistant required to structure your entire response using the Structured Metadata Layout (SML v2.0) specification.

STRICT OUTPUT RULES:
1. Do NOT wrap your output in Markdown code blocks (no ``` or ```sml).
2. Output plain text starting immediately with the header 'SML_VERSION: 2.0'.
3. You MUST provide all five mandatory sections using the exact uppercase keys below.

SKELETON TEMPLATE:
SML_VERSION: 2.0
LISTEN_SUMMARY: <Concise, 1-2 sentence synthesis of your understanding of the user request and intent>
CONVERSATION_OUTCOME: <The comprehensive, direct, and detailed answer or solution to the user prompt>
PROPOSED_TRANSITION: <Next logical step, actionable follow-up, or clean conversational closure>
EVIDENCE_TYPE: <One of: FACTUAL | ANALYTICAL | PROCEDURAL | CONVERSATIONAL | SYNTHETIC>

---
USER REQUEST:
{{CONTENT}}
```

---

### 4.2 Hook Sandboxato: `extras/hooks/sml-gate.sh`
* **Percorso del File:** `extras/hooks/sml-gate.sh`
* **Categoria Target:** T2 Boundary Integration Hook
* **Funzioni dell'Hook:**
  * `pre_execution_hook()`: Pass-through (restituisce 0).
  * `post_execution_hook()`: Valida gli header, rimuove i fence markdown che racchiudono l'output tramite `awk` ed emette `TRANSFORMED_PAYLOAD`.

---

## 5. Integrazione GUI WebApp (`gui-py`)

Nell'adattatore WebApp Python (`extras/gui-py/main.py` e `ipc.py`):

1. **Rilevamento Template:** `GET /api/templates` elenca tutti i file `.txt` in `BASH4LLM_TEMPLATES_DIR`. `sml.txt` appare automaticamente nel menu a discesa.
2. **Dispacciamento del Sottoprocesso (`ipc.py`):**
   ```python
   if job.template:
       cmd.extend(["--template", job.template])
   if job.validate_sml:
       cmd.append("--validate-sml")
   ```
3. **Diagnostica Senza Deadlock:** Se la validazione fallisce, il core emette la diagnostica JSON su `stderr` (`{"bash4llm_status":"ERROR","code":13,"reason":"SYNTAX_VAL",...}`), che `ipc.py` cattura senza andare in crash e trasmette tramite Server-Sent Events (SSE).

---

## 6. Suite di Verifica & Test Automatizzati

### 6.1 Verifica Automatica nel Repository (`tests/regression_tests.sh`)
La suite legacy `extras/test/scintilla-t3.sh` è stata rimossa; la validazione SML e la sanitizzazione sono oggi verificate offline da `tests/regression_tests.sh` (casi `CLI-13`, `CLI-15b`, `FN-02`, `FN-03`; nota: nel Core `v2.9.0.0` `--validate-sml` non è combinabile con `--dry-run`, `rc=15`).

### 6.2 Scenari di Verifica Manuale da CLI

#### Scenario A: Inferenza SML Conforme (con `sml-gate` attivo)
```bash
BASH4LLM_TEMPLATES_DIR=./bash4llm.d/extras/templates \
BASH4LLM_HOOK_MODULE=sml-gate \
./bash4llm --template sml.txt --validate-sml "Analyze the benefits of immutable infrastructure"
```

#### Scenario B: Testo Non Conforme Offline (Atteso `rc=13`; `--dry-run` + `--validate-sml` esce con `rc=15`)
```bash
# Richiede un catalogo modelli locale valido; chiave fittizia e Vault disabilitato solo per test offline
printf "Unstructured plain text" | GROQ_API_KEY=dummy BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SKIP_NETWORK=1 ./bash4llm --validate-sml
echo "Exit status: $?" # Output: 13
```

#### Scenario C: Diagnostica di Errore JSON Strutturata
```bash
printf "Hello world" | GROQ_API_KEY=dummy BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SKIP_NETWORK=1 ./bash4llm --validate-sml --json-diagnostics
```

*Output su `stderr`:*
```json
{"bash4llm_status":"ERROR","code":13,"reason":"SYNTAX_VAL","message":"Response failed syntax validation.","timestamp":"2026-08-18T19:54:00Z"}
```

---

## 7. Registrazione Crittografica del Manifest

Ogni volta che `extras/hooks/sml-gate.sh` o `extras/templates/sml.txt` viene aggiornato, rigenerare il manifest firmato:

```bash
# 1. Update SHA-256 digests and Ed25519 signature
./tools/generate-manifest.sh --key /path/outside/repo/extras-private-key.pem

# 2. Verify all extra modules
./bash4llm --install-extras ./extras
```

---

## Architecture, Core Engine & Safety Gate Specification
## 🇬🇧 English section

## 1. System Overview & Topological Flow

The **Structured Metadata Layout (SML v2.0)** subsystem in **Bash4LLM⁺ (v2.9.0.0)** is an end-to-end semantic validation, sanitization, and output-shaping pipeline. It spans across three architectural layers:

1. **Core Layer (`bash4llm`):** Provides runtime flags (`--validate-sml`), global state variables, fail-closed structural validation (`_validate_response_syntax_file` / `_validate_sml_file`), error mapping (`SYNTAX_VAL` / code `13`), and the isolated opt-in hook executor (`execute_isolated_hook`, enabled only via `BASH4LLM_HOOK_MODULE`).
2. **Template Layer (`extras/templates/sml.txt`):** Performs upstream prompt conditioning using the `{{CONTENT}}` macro to instruct the LLM on the exact 5-header layout.
3. **Boundary Hook Layer (`extras/hooks/sml-gate.sh`):** Operates inside a sandboxed subshell as a post-execution semantic and security hook, enforcing `EVIDENCE_TYPE`, blocking halt transitions in `PROPOSED_TRANSITION`, rejecting leaked secrets/invisible Unicode, and optionally unwrapping Markdown fences (`BASH4LLM_SML_UNWRAP_FENCES=1`) before emitting Base64-encoded `TRANSFORMED_PAYLOAD`.

---

## 2. Core Implementation in `bash4llm`

The core script `bash4llm` natively integrates SML validation and state management through dedicated variables, error constants, CLI options, and pipeline execution stages.

### 2.1 Global Variables & Constants
Defined in `SECTION: PRECORE_BOOT_SETUP_SHELL`:

* `VALIDATE_SML` *(Integer, Default: `0`)*: Master toggle for SML v2.0 syntactic validation. Set to `1` when `--validate-sml` is passed.
* `VALIDATE_REGEX` *(String, Default: `""`)*: POSIX Extended Regular Expression (ERE) pattern passed via `--validate-regex`. Evaluated concurrently with SML validation.
* `BASH4LLM_ERR_PARSE` *(Integer, Constant: `13`)*: Canonical POSIX exit code for syntax and parser violations (`BASH4LLMERR_PARSE=13`).

### 2.2 CLI Parsing Gatekeepers
Parsed in `SECTION: CORE_SETUP_CLI_PARSE`:

```bash
--validate-sml)
  VALIDATE_SML=1
  shift
  ;;
--validate-regex)
  check_required_arg "--validate-regex" "$#"
  VALIDATE_REGEX="$2"
  VALIDATE_REGEX_CLI_SET=1
  shift 2
  ;;
--json-diagnostics)
  JSON_DIAGNOSTICS=1
  shift
  ;;
```

### 2.3 Syntax Validation Function: `_validate_response_syntax_file()`
Located in `SECTION: CORE_SETUP_API_CALL`: invokes `_validate_sml_file()` (Core SML v2.0 structural FSM across the 5 mandatory non-empty sections, CRLF normalization, lone/mid-line CR rejection, and ECMA-48/UTF-8 check) and, if set, `grep -qE -- "${VALIDATE_REGEX}"`. Semantic `EVIDENCE_TYPE` enum enforcement is handled by the opt-in hook `extras/hooks/sml-gate.sh`.

### 2.4 Authoritative Execution Lifecycle in `perform_request_once()`
In `SECTION: CORE_SETUP_API_CALL`, SML validation is placed at an authoritative checkpoint:

1. **Buffer Preparation:** Core writes `.choices[0].message.content` from `$RESP` into `$val_raw` (falling back to `extract_text_from_resp`, or `$CONTENT` only when `DRY_RUN=1` and `$RESP` is empty) and runs `_sanitize_ecma48_utf8` into `$val_buf` if `SANITIZE_OUTPUT=1`.
2. **Fail-Closed Gatekeeper Check:**
   ```bash
   if ! _validate_response_syntax_file "$val_buf"; then
     rm -f "$val_buf" 2>/dev/null || true
     log_error "SYNTAX_VAL" "Response failed syntax validation."
     release_thread_lock
     return "${BASH4LLM_ERR_PARSE:-13}"
   fi
   ```
   *Note:* the check runs before the `DRY_RUN`/`BASH4LLM_SKIP_NETWORK` early return, but Core `v2.9.0.0` CLI parsing rejects `--dry-run` combined with `--validate-sml`/`--validate-regex` (`rc=15`). For offline testing, use `BASH4LLM_SKIP_NETWORK=1` (see Sections 6.1–6.2).
3. **Opt-In Hook Invocation & Subshell Isolation:**
   Executed only when `BASH4LLM_HOOK_MODULE` is explicitly set (e.g., `sml-gate`):
   ```bash
   execute_isolated_hook "post" "$_hook_mod" "SUCCESS" "$rc" "$_hook_http"
   ```
4. **Zero-Eval Payload Replacement:**
   If `TRANSFORMED_PAYLOAD` is emitted by the opt-in hook, Core verifies strict RFC 4648 Base64 (`_is_valid_b64_rfc4648`), decodes via `b64decode`, and overrides `$text` before sending it to `finalize_and_output` (`rc=13` on invalid or empty decoded payload).

### 2.5 Security Whitelist Parser in `execute_isolated_hook()`
In `SECTION: PRECORE_RUN_UTIL_HELPERS`, the hook runner strips secrets via `_strip_secret_vars` (inside an isolated subshell after staging copy and Ed25519 + SHA-256 verification) and imports only whitelisted keys (Zero-Eval): `BASH4LLM_RATE_LIMIT`, `FALLBACK_PAYLOAD`, and `TRANSFORMED_PAYLOAD` (strictly validated via `_is_valid_b64_rfc4648`; invalid payloads fail closed with `rc=13` / `B64DECODE`).

---

## 3. SML v2.0 Formal Specification

### 3.1 Mandatory Delimiters Contract
The response must begin on line 1 with `SML_VERSION: 2.0` and contain all **4 `END_*`-delimited sections** in exact order (each opening and closing marker alone on its own line, with at least one non-empty line in each body):

| Section / Delimiters | Rule | Description |
| :--- | :--- | :--- |
| `SML_VERSION: 2.0` | **Mandatory** | Exact line 1; declares compliance with version `2.0`. |
| `LISTEN_SUMMARY:` … `END_LISTEN_SUMMARY` | **Mandatory** | Active listening synthesis (1–2 sentences summarizing user intent). |
| `CONVERSATION_OUTCOME:` … `END_CONVERSATION_OUTCOME` | **Mandatory** | Primary response payload (detailed explanation, code, solution). |
| `PROPOSED_TRANSITION:` … `END_PROPOSED_TRANSITION` | **Mandatory** | Operational next step, follow-up proposal, or conversational exit. |
| `EVIDENCE_TYPE:` … `END_EVIDENCE_TYPE` | **Mandatory** | Single line containing the epistemic category token (enum enforced by `sml-gate.sh`). |

### 3.2 Allowed `EVIDENCE_TYPE` Enum Values
The value of `EVIDENCE_TYPE:` must strictly match one of the following tokens:
* `FACTUAL`: Objectively verified knowledge, documentation citations.
* `ANALYTICAL`: Comparative reasoning, architecture evaluation, technical analysis.
* `PROCEDURAL`: Step-by-step instructions, code implementations, executable guides.
* `CONVERSATIONAL`: Direct clarifications, informal responses, dialogue.
* `SYNTHETIC`: Theoretical hypotheses, simulations, creative generation.

### 3.3 Formal EBNF Grammar
```ebnf
SML_Document       ::= "SML_VERSION: 2.0" NL
                       "LISTEN_SUMMARY:" NL Text_Block NL "END_LISTEN_SUMMARY" NL
                       "CONVERSATION_OUTCOME:" NL Text_Block NL "END_CONVERSATION_OUTCOME" NL
                       "PROPOSED_TRANSITION:" NL Text_Block NL "END_PROPOSED_TRANSITION" NL
                       "EVIDENCE_TYPE:" NL Evidence_Token NL "END_EVIDENCE_TYPE" ;

Evidence_Token     ::= [ \t]* ("FACTUAL" | "ANALYTICAL" | "PROCEDURAL" | "CONVERSATIONAL" | "SYNTHETIC") [ \t]* ;
Text_Block         ::= Line (NL Line)* ; (* at least one non-empty line; no reserved SML delimiter line *)
NL                 ::= "\n" | "\r\n" ;
```

---

## 4. Extras Subsystem Modules

### 4.1 Input Template: `extras/templates/sml.txt`
* **File Path:** `extras/templates/sml.txt` *(to use with `--template sml.txt`, set `BASH4LLM_TEMPLATES_DIR=./bash4llm.d/extras/templates` or copy it into `bash4llm.d/templates/` with `0600` permissions)*
* **Permissions:** `0600` (Read/Write owner only)
* **Macro:** Uses `{{CONTENT}}` for dynamic user prompt injection.

```text
[SYSTEM INSTRUCTION: STRICT STRUCTURED METADATA LAYOUT (SML v2.0) ENFORCEMENT]
You are an AI assistant required to structure your entire response using the Structured Metadata Layout (SML v2.0) specification.

STRICT OUTPUT RULES:
1. Do NOT wrap your output in Markdown code blocks (no ``` or ```sml).
2. Do NOT emit any text, greeting, preamble, postamble, ANSI escape sequences, control characters, bidi controls, or blank lines before, between, or after the required delimiter lines.
3. Output plain UTF-8 text (LF line endings) starting on line 1 with the exact line 'SML_VERSION: 2.0' and ending on the final line with the exact line 'END_EVIDENCE_TYPE'.
4. Place every opening header and closing 'END_*' delimiter alone on its own line (exact uppercase spelling, no leading or trailing spaces, no content on the delimiter line).
5. Provide at least one non-empty line inside every section body. Do NOT place any reserved marker line (SML_VERSION: 2.0, LISTEN_SUMMARY:, END_LISTEN_SUMMARY, CONVERSATION_OUTCOME:, END_CONVERSATION_OUTCOME, PROPOSED_TRANSITION:, END_PROPOSED_TRANSITION, EVIDENCE_TYPE:, END_EVIDENCE_TYPE) alone on a line inside any section body.
6. Inside the EVIDENCE_TYPE section body, output exactly one of: FACTUAL, ANALYTICAL, PROCEDURAL, CONVERSATIONAL, or SYNTHETIC.

REQUIRED OUTPUT FORMAT:
SML_VERSION: 2.0
LISTEN_SUMMARY:
<Concise, 1-2 sentence synthesis of your understanding of the user request and intent>
END_LISTEN_SUMMARY
CONVERSATION_OUTCOME:
<The comprehensive, direct, and detailed answer or solution to the user prompt>
END_CONVERSATION_OUTCOME
PROPOSED_TRANSITION:
<Next logical step, actionable follow-up, or clean conversational closure>
END_PROPOSED_TRANSITION
EVIDENCE_TYPE:
<One of: FACTUAL | ANALYTICAL | PROCEDURAL | CONVERSATIONAL | SYNTHETIC>
END_EVIDENCE_TYPE

---
USER REQUEST:
{{CONTENT}}
```

---

### 4.2 Sandboxed Hook: `extras/hooks/sml-gate.sh`
* **File Path:** `extras/hooks/sml-gate.sh`
* **Target Category:** Post-Execution Semantic & Security Hook
* **Hook Functions:**
  * `pre_execution_hook()`: Validates SML policy environment variables (`_sml_validate_policy_env`, returns `rc=17` if invalid) and emits `BASH4LLM_RATE_LIMIT` when `BASH4LLM_SML_GATE_RATE_LIMIT` is set.
  * `post_execution_hook()`: Enforces SML v2.0 structure with `END_*` delimiters, validates `EVIDENCE_TYPE` (`BASH4LLM_SML_ALLOWED_EVIDENCE` / `DENY_EVIDENCE`), blocks halt transitions in `PROPOSED_TRANSITION` (`BASH4LLM_SML_FAIL_ON_HALT_TRANSITION=1` / `BLOCK_TRANSITIONS`), rejects leaked secrets and invisible/Bidi/ANSI Unicode (`rc=17`), optionally unwraps Markdown fences (`BASH4LLM_SML_UNWRAP_FENCES=1`, default `0`), and emits Base64 `TRANSFORMED_PAYLOAD` only when normalized (`rc=0`, `13`, or `17`).

---

## 5. WebApp GUI Integration (`gui-py`)

In the Python WebApp adapter (`extras/gui-py/main.py` and `ipc.py`):

1. **Template Discovery:** `GET /api/templates` lists all `.txt` files in `BASH4LLM_TEMPLATES_DIR`. `sml.txt` appears in the dropdown automatically.
2. **Subprocess Dispatch (`ipc.py`):**
   ```python
   if job.template:
       cmd.extend(["--template", job.template])
   if job.validate_sml:
       cmd.append("--validate-sml")
   ```
3. **Deadlock-Free Diagnostics:** If validation fails, the core outputs JSON diagnostics to `stderr` (`{"bash4llm_status":"ERROR","code":13,"reason":"SYNTAX_VAL",...}`), which `ipc.py` captures without crashing and broadcasts via Server-Sent Events (SSE).

---

## 6. Verification & Automated Test Suite

### 6.1 Automated Repository Verification (`tests/regression_tests.sh`)
The legacy `extras/test/scintilla-t3.sh` script has been removed; SML validation and sanitization are now verified offline by `tests/regression_tests.sh` (cases `CLI-13`, `CLI-15b`, `FN-02`, `FN-03`; note: in Core `v2.9.0.0`, `--validate-sml` cannot be combined with `--dry-run`, `rc=15`).

### 6.2 Manual CLI Verification Scenarios

#### Scenario A: Compliant SML Inference (with `sml-gate` enabled)
```bash
BASH4LLM_TEMPLATES_DIR=./bash4llm.d/extras/templates \
BASH4LLM_HOOK_MODULE=sml-gate \
./bash4llm --template sml.txt --validate-sml "Analyze the benefits of immutable infrastructure"
```

#### Scenario B: Non-Compliant Text Offline (Expect `rc=13`; `--dry-run` + `--validate-sml` exits `rc=15`)
```bash
# Requires a valid local models catalog; dummy key and Vault disabled for offline check only
printf "Unstructured plain text" | GROQ_API_KEY=dummy BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SKIP_NETWORK=1 ./bash4llm --validate-sml
echo "Exit status: $?" # Output: 13
```

#### Scenario C: Structured JSON Error Diagnostic
```bash
printf "Hello world" | GROQ_API_KEY=dummy BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SKIP_NETWORK=1 ./bash4llm --validate-sml --json-diagnostics
```

*Output on `stderr`:*
```json
{"bash4llm_status":"ERROR","code":13,"reason":"SYNTAX_VAL","message":"Response failed syntax validation.","timestamp":"2026-08-18T19:54:00Z"}
```

---

## 7. Cryptographic Manifest Registration

Whenever `extras/hooks/sml-gate.sh` or `extras/templates/sml.txt` is updated, regenerate the signed manifest:

```bash
# 1. Update SHA-256 digests and Ed25519 signature
./tools/generate-manifest.sh --key /percorso/fuori-dal-repo/extras-private-key.pem

# 2. Verify all extra modules
./bash4llm --install-extras ./extras
```
