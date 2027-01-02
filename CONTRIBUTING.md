[![Bash4LLM](https://img.shields.io/badge/_Bash4LLM_-00aa55?style=for-the-badge&label=%E2%9E%9C&labelColor=004d00)](README.md)
[![Discussions](https://img.shields.io/badge/Bash4LLM-Discussions-green?logo=github)](https://github.com/kamaludu/bash4llm/discussions/126)

# CONTRIBUTING.md

## 🇮🇹 Sezione Italiana — Come contribuire a Bash4LLM

Bash4LLM è un progetto personale, sviluppato e mantenuto nel tempo libero.  
Per questo motivo:

- **le pull request pubbliche non sono accettate**
- **le issue sono benvenute**
- **il supporto non può essere garantito in modo continuativo**

Grazie per il tuo interesse verso Bash4LLM.

---

## 🎯 Obiettivi del progetto

Bash4LLM è progettato come:

- uno script Bash singolo  
- sicuro e facilmente verificabile  
- compatibile con ambienti POSIX‑like  
- privo di comportamenti nascosti o impliciti  

Principi fondamentali:

- nessun `eval`  
- nessuna esecuzione dell’output del modello  
- nessun uso di `/tmp` per i temporanei interni a runtime *(consentite solo probe stateless vuote a boot)*  
- provider caricati solo da directory sicure  
- quoting rigoroso e parsing robusto  
- nessun comportamento implicito o ambiguo  
- nessun fallback nascosto

---

## 🐞 Segnalazioni e suggerimenti

Se vuoi:

- segnalare un comportamento inatteso  
- proporre un miglioramento  
- condividere un caso d’uso o un’idea  

puoi aprire una issue su GitHub.  
Le issue vengono lette con attenzione e valutate quando possibile.

---

## 🔐 Sicurezza e Responsible Disclosure

⚠ **Non aprire issue pubbliche per vulnerabilità di sicurezza.**

Segnala eventuali problemi **in modo privato**:

- Email: **opensource​@​cevangel.​anonaddy.​me**  
- Oggetto: **[Bash4LLM Security Report]**

Includi:

- descrizione del problema  
- passi per riprodurlo  
- ambiente (OS, Bash, Termux/macOS/WSL, ecc.)  
- impatto potenziale  

---

## 🚫 Pull Request

Le pull request pubbliche **non sono accettate**.  
Tutte le modifiche vengono gestite direttamente dal maintainer.

Se hai un’idea, apri una issue per discuterla.

---

## 🧩 Stile del codice

Gli snippet condivisi nelle issue dovrebbero seguire lo stile del progetto:

- quoting rigoroso  
- nessun `eval`  
- parsing sicuro  
- compatibilità POSIX‑like  
- nessun comportamento implicito  
- nessun uso di `/tmp` a runtime  
- nessuna dipendenza non necessaria  
- nessuna modifica allo stato globale non documentata

---

## 🤖 Uso di strumenti di IA

Strumenti di IA possono essere utilizzati per:

- generare bozze  
- suggerire refactoring  
- proporre alternative  

Tutto il codice viene comunque rivisto manualmente per garantire:

- sicurezza  
- qualità  
- coerenza  
- aderenza ai principi del progetto

---

## 📜 Licenza

Qualsiasi idea o suggerimento condiviso tramite issue potrà essere integrato nel progetto sotto [licenza **GPL-3.0-or-later**](LICENSE).

Grazie per la comprensione e per l’interesse verso Bash4LLM.

---

## 🇬🇧 English Section — Contributing to Bash4LLM

Bash4LLM is a personal project, developed and maintained in free time.  
For this reason:

- **public pull requests are not accepted**
- **issues are welcome**
- **continuous support cannot be guaranteed**

Thank you for your interest in Bash4LLM.

---

## 🎯 Project Scope

Bash4LLM is designed as:

- a single Bash script  
- secure and easy to audit  
- compatible with POSIX‑like environments  
- free of hidden or implicit behaviors  

Core principles:

- no `eval`  
- no execution of model output  
- no use of `/tmp` for internal runtime temporary files *(stateless empty boot probes only)*  
- providers loaded only from safe directories  
- strict quoting and robust parsing  
- no hidden fallbacks  
- no ambiguous behavior

---

## 🐞 Issues and Suggestions

If you want to:

- report unexpected behavior  
- propose an improvement  
- share a use case or idea  

you may open an issue on GitHub.  
Issues are reviewed carefully when possible.

---

## 🔐 Security and Responsible Disclosure

⚠ **Do not open public issues for security vulnerabilities.**

Report security issues **privately**:

- Email: **opensource​@​cevangel.​anonaddy.​me**  
- Subject: **[Bash4LLM Security Report]**

Please include:

- description of the issue  
- steps to reproduce  
- environment (OS, Bash, Termux/macOS/WSL, etc.)  
- potential impact  

---

## 🚫 Pull Requests

Public pull requests **are not accepted**.  
All changes are handled internally by the maintainer.

If you have an idea, open an issue to discuss it.

---

## 🧩 Code Style

Snippets shared in issues should follow the project’s style:

- strict quoting  
- no `eval`  
- safe parsing  
- POSIX‑like compatibility  
- no implicit behavior  
- no runtime `/tmp` usage  
- no unnecessary dependencies  
- no undocumented global state changes

---

## 🤖 Use of AI Tools

AI tools may be used for:

- drafts  
- refactoring suggestions  
- alternative approaches  

All code is manually reviewed to ensure:

- security  
- quality  
- consistency  
- adherence to project principles

---

## 📜 License

Any idea or suggestion shared through issues may be integrated into the project under the [**GPL-3.0-or-later** license](LICENSE).

Thank you for your understanding and interest in Bash4LLM.
