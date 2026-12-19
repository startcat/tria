# Lyncat Tria — engine and CLI

**Drop it in the inbox. Tria reads it, names it and files it where it belongs.**

![tria in a terminal: brew install startcat/tap/tria, then tria sort reads six badly named PDFs in the inbox, a full-screen review lists a new name and folder for each with the reason, all six are approved and moved, tria undo --last puts them back, tria log shows the batch, and tria sort --dry-run --json piped to jq prints each proposal's confidence and destination](docs/demo.gif)

Tria sorts your documents with AI, following rules you write in plain language (`TRIA.md`). You drop documents in an
inbox; Tria reads each one, proposes a clear name and a folder, and you decide. It never deletes or overwrites
anything, and everything can be undone.

This repository holds the engine (`TriaKit`) and the `tria` command-line tool for macOS. The CLI works with your own
Anthropic or OpenAI API key, or with a local model through Ollama. The [Mac app](https://tria.lyn.cat) uses the same
engine.

## What it looks like

Six documents with useless names in the inbox of a made-up Spanish company (`tria sort --dry-run`, with
`TRIA_LANG=en`; the reasons come in the language of the documents):

```text
$ tria sort --dry-run
Tria · Empresa · Anthropic claude-sonnet-5-5
Looking for documents in 99-Pendiente…
✓ 6 documents read in 6 s
 2/6  descarga (2).pdf
      → 7-Facturas/Emitidas/2025/3T/Factura Emitida 2025-031 Distribuciones Norte - 2025-08-12.pdf
      ● Confidence high · Factura emitida por EMPRESA EJEMPLO SL a Distribuciones Norte con fecha 12/08/2025, por tanto 3T de 2025.
 4/6  Escaneo 14-10-2026.pdf
      → 8-Nominas/Nominas - 2025-09.pdf
      ● Confidence high · Resumen de nóminas de septiembre 2025 de la propia sociedad, va a la carpeta de nóminas con el formato Nominas - AAAA-MM.
 6/6  Scan_20261011_0012.pdf
      → 7-Facturas/Recibidas/2025/1T/Factura Imprenta Litoral - 2025-02-21.pdf
      ● Confidence high · Factura emitida por Imprenta Litoral SL a la sociedad, por tanto recibida, con fecha de febrero de 2025 (1T).
…
6 ready
Tokens: 1363 input · 932 output · 9544 cached · approximate cost: 0.0617 USD
```

Without `--dry-run`, `tria sort` opens a full-screen review where you approve, change or skip each proposal before
anything moves. To measure it on your own archive, see `tria eval` below; `tria eval --synthetic` runs it on a
bundled made-up archive.

## Principles

1. **It always reads the content.** It never sorts by file name.
2. **It never deletes or overwrites.** The Trash, only if you ask for it.
3. **When in doubt, it asks.** Doubtful documents stay in the inbox, with their question.
4. **Everything is logged and can be undone** (`tria undo`).
5. **With your own key, your documents never go through Start.cat.** Text is extracted on your Mac and sent straight
   to your AI provider. With Ollama, nothing leaves the Mac.

## Install

```bash
brew install startcat/tap/tria
```

Requires macOS 14 or later.

## Getting started

```bash
tria config --provider anthropic --set-key   # stored in the macOS Keychain; or --provider openai
cd ~/Documents/Business
tria init --template sl --lang es            # creates TRIA.md and PERFIL.md · or: autonomo, hogar · or --learn
# drop documents in 99-Pendiente/
tria sort                                    # proposes; you review and apply
tria undo --last                             # if something isn't right
```

The templates are for Spain: `autonomo` (freelancer), `sl` (company) and `hogar` (home), in Spanish (`--lang es`) or
Catalan (`--lang ca`). With `--learn`, Tria learns the rules from how your folder is already organized.

### Local models with Ollama (experimental)

Tria can read your documents with a model running on your own Mac through [Ollama](https://ollama.com), with no API
key and nothing leaving the Mac:

```bash
ollama pull gemma4:12b                       # once, about 8 GB; other models with a 16K+ context work too
tria config --provider ollama                # gemma4:12b by default; or --model <name>
tria sort
```

The [Mac app](https://tria.lyn.cat) does the same since version 1.2: in Settings › AI Source, choose "On This Mac".

Tria talks to Ollama at `http://127.0.0.1:11434`, or at `OLLAMA_HOST` if you set it. It sizes the model's context to
what the documents need (up to 65,536 tokens, or less if the model takes less), only raising it during a run so the
model isn't reloaded, and never sends a prompt that would be cut. It reads
one document at a time, and prepares page images only for models that can see them; the rest use the text recognized
on the Mac. Readings made with Ollama are never reused by a cloud provider. Local models are less accurate than the
cloud ones: on a sample of 100 real business documents, `gemma4:12b` chose the right folder for 55% of them and Claude
Sonnet 5.5 for 61%, and its file names were less exact. Measure yours with `tria eval`.

Ollama also offers "cloud" models (tags `cloud` or ending in `-cloud`, such as `gpt-oss:120b-cloud`): they are asked
of your local Ollama, but ollama.com runs them. Tria refuses them, since your documents would leave the Mac; choose a
local model such as `gemma4:12b`.

## Commands

| Command | What it does |
|---|---|
| `tria init` | Creates a workspace: `TRIA.md`, `PERFIL.md`, the inbox and the duplicates folder |
| `tria sort [--auto] [--dry-run] [--json] [--show-prompt] [--no-cache]` | Processes the inbox. In a terminal, with a full-screen review; `--auto` applies only high-confidence proposals and exact duplicates |
| `tria status` | Shows the inbox and the status of each document, without calling the AI |
| `tria undo [--last \| <batch>]` | Undoes the last batch or a specific one |
| `tria log [<batch>]` | History of batches and moves |
| `tria rules check \| learn \| suggestions \| ask "…"` | Validates `TRIA.md`, drafts rules from the folder, manages the rules suggested by your corrections, or asks Tria for a change in one sentence (shown before it's applied) |
| `tria config` | Provider, model and API key |
| `tria eval <folder>` | Measures accuracy against an already sorted archive, working on copies |

`tria help <command>` explains each one. `tria sort` exits with 0 when nothing is left pending, 1 when something is,
2 on error and 130 when interrupted with Ctrl-C. Ctrl-C never moves anything that hasn't been applied.

Each workspace keeps a log (`.tria/journal.jsonl`) of where every document went, with the confidence, the reason and
the model that read it.

## `TRIA.md`

The header sets what always applies; the body, in plain language, explains your folders and your naming.

```markdown
---
inbox: 99-Pendiente
duplicates: 98-Duplicados
protected:
  - "7-Facturas/20*/"          # Tria never moves anything into or out of these
new_folders: subfolders_only   # never | subfolders_only | anywhere
---
# Organización de documentos
## Carpetas
## Nomenclatura
## Casos especiales
```

`PERFIL.md` says who owns the archive (name, tax ID, partners, clients, banks…), so Tria can tell what you issue from
what you receive. `tria rules check` validates both.

## Writing your rules with Claude

Good rules are what makes Tria accurate, and the hardest part to write. With the plugin for
[Claude Code](https://code.claude.com), you explain how you file things and Claude writes them: it looks at your
folders, asks what isn't clear, shows you the change and, once you say yes, saves it and validates it. The previous
version stays in `.tria/rules-history/`.

```
/plugin marketplace add startcat/claude-plugins
```

```
/plugin install tria@startcat
```

Then open Claude Code in your documents folder and ask in your own words, in any language:

- "Help me write the rules for this folder."
- "Electricity bills should go to Utilities, one subfolder per year."
- "Tria says my `TRIA.md` is not valid."

It works for the Mac app too, which reads the same `TRIA.md`. It never moves, renames or deletes a document: at most,
and only if you agree, it runs `tria sort --dry-run` to show you what the new rules would do.

## Privacy

- What goes to your provider: your rules, your profile (`PERFIL.md`), the folder tree with a few example names, the
  document's original name and dates, and an excerpt (the first 3 pages, at most 12,000 characters). Page images are
  sent only when there is no readable text.
- `tria rules ask` sends your request, `TRIA.md`, the folder tree and `PERFIL.md`; no documents.
- `tria sort --dry-run --show-prompt` prints exactly what is sent, before sending it, and moves nothing.
- No telemetry. Keys live only in the Keychain or in `ANTHROPIC_API_KEY` / `OPENAI_API_KEY`. OpenAI is called with
  `store: false`.
- With Ollama, nothing leaves your Mac, unless `OLLAMA_HOST` points to another machine (`tria config` warns you).
- With the [Claude Code plugin](#writing-your-rules-with-claude), Claude sees the names of your folders and files,
  `TRIA.md` and `PERFIL.md`, also when Tria itself reads with Ollama. It doesn't open your documents unless you ask. If
  you agree to a test, it also sees its result: the proposed names and the reasons, which sum up what each document says.
- The CLI never uses Tria AI, the Mac app's optional paid AI. Its client contract is in `Sources/TriaCore/TriaAPI/`,
  so you can see what the app sends when you choose it; the [privacy policy](https://tria.lyn.cat/en/privacy)
  explains what is stored and for how long.

## Languages

The CLI speaks Catalan, Spanish and English, following your system language. To choose one, set `TRIA_LANG=ca`,
`es` or `en`.

## Building from source

Requires Xcode 16 or later (Swift 6).

```bash
swift build -c release   # the binary is in .build/release/tria
swift test
```

`scripts/build-release.sh` builds the universal binary (arm64 and x86_64) in `dist/tria`.

The Claude Code plugin is in `claude-plugin/`. `swift test` checks that every command, option and example in its skill
is real. Its behavior is checked with evals, which cost money and are run by hand before changing the skill. The short
`PATH` hides the `tria` you have installed, for the cases that work without it:

```bash
swift build -c release --product tria --scratch-path .build/evals
PATH=/usr/bin:/bin:/usr/sbin:/sbin "$(command -v claude)" plugin eval claude-plugin \
  --scaffold --runs 1 --ablation none --no-publish \
  --max-cost-usd 4 --allow-tools Write Edit Bash
```

## Documentation

The full documentation is at [tria.lyn.cat/en/docs](https://tria.lyn.cat/en/docs), also in
[Catalan](https://tria.lyn.cat/ca/docs) and [Spanish](https://tria.lyn.cat/es/docs).

## License

Apache-2.0.

---

**A [Start.cat](https://start.cat) product** · Lyncat Tria
