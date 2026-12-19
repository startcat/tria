---
name: rules
description: Use when someone wants to create, change or fix the rules Lyncat Tria files their documents by (TRIA.md), or its profile (PERFIL.md). For example "help me set up Tria", "write the rules for this folder", "electricity bills should go to Utilities", "Tria keeps putting payslips in the wrong place", "name the invoices by supplier", "tria says my TRIA.md is not valid". Use it as well when someone asks you to sort or file documents with Tria ("sort my inbox", "run tria on this folder"): this says how to do that, and you do not do it for them. Triggers work in any language the person writes in. Looks at how the folder is organized, asks what is not clear one question at a time, shows the change, and writes it only after a yes. Works with the Tria command line and with the Mac app. Never moves, renames or deletes documents.
allowed-tools:
  - Read
  - Grep
  - Glob
  - Bash(command -v tria)
  - Bash(tria --version)
  - Bash(tria rules check)
  - Bash(tria rules check *)
---

# Tria's rules

Tria files documents by the rules in `TRIA.md`, a text file at the root of the person's folder. What is not in it, Tria does not know. Your job is to turn how this person thinks about their documents into rules that are clear, valid and short.

**Your next output is text, not a tool call.** Write this now, in the person's language, and only then look at anything:

> Before I look: I'm going to see the names of your folders and files, and your `TRIA.md` and `PERFIL.md`. That goes through your Claude account. I won't open any document.

Write it even when the request is short and you already know what to do: it is how they find out. Skip it only if you already said it in this conversation.

Answer in the language the person writes in. Keep the rules in the language `TRIA.md` is already in; for a new one, use the person's.

<!-- never -->
## Never

- Never move, rename or delete a document or a folder, not even to tidy up. Filing is Tria's job, and the person's decision.
- Never run `tria sort` without `--dry-run`, and never with `--auto`. Never run `tria undo`.
- Never run `tria config`, and never read, ask for or write an API key.
- Never run `tria rules ask`, `tria rules learn` or `tria init --learn`: they pay another AI for what you are doing here, and the last two send it sample documents.
- Never open a document unless the person asks you to. Names are enough.
- Never ask for a tax ID or an account number. If `PERFIL.md` needs one, say which line it goes in and let the person type it there. If you see one, do not repeat it.

If the person asks you to file the documents, say that this skill only writes rules, and how Tria does it: `tria sort` in a terminal, where they review each proposal, or the inbox in the app.
<!-- /never -->

## 1. Say what you will see

If you have not written the opening sentences yet, write them now, before looking at anything. You do not need an answer to go on. If they use Tria with Ollama so that nothing leaves the Mac, say that this does leave it.

Do not run `tria status`: for what Tria has already read, it shows names that come from inside the documents.

## 2. Find the folder

The folder is the one that has `TRIA.md`: the current one, one above it, or the one the person names. If several could be the one, ask.

Check whether the command line is there with `command -v tria`. It is optional: with the Mac app alone, everything here works except the test in step 7. Do not ask anyone to install it in order to continue.

Quote the folder in every command: these paths often have spaces, as in `tria rules check --root "<folder>"`.

**If there is no `TRIA.md`,** ask which folder they want to organize, and offer to create it:

- **An empty folder, the command line, and rules in Spanish or Catalan:** `tria init --template <kind> --lang <es or ca> --root "<folder>"`, after a yes. `<kind>` is `autonomo` (a freelancer), `sl` (a company) or `hogar` (a home). It creates the folders of that template, the inbox and both files; say so first.
- **Anything else:** write both files yourself, from the folders that exist, with steps 3 to 6. Do not use a template in a folder that already has its own folders: it would add its own next to them. If the folder has its own folders, the only ones you create are the inbox and the one for duplicates. If it has none, propose the top-level ones as well, since Tria will not create them. Either way, name them in step 4 and create them after the yes.

## 3. Look, then ask

Read `TRIA.md` and `PERFIL.md` if they exist. List the folders down to three levels, and a sample of the file names: at most 15 per folder and 200 in all. Skip hidden folders, `.tria/` included.

Look for what the rules need to say and do not: a folder no rule mentions, two folders that could take the same document, names that follow no pattern, a year or a quarter that could come from two different dates.

**If the person asked for one change, make that change and nothing else.** If you see another problem, mention it in one line at the end.

Otherwise ask, one question at a time, and only what the names do not answer. Give a proposal with each question, based on what you saw: "I see 14 electricity bills among the supplier invoices. Shall they get their own folder, `Suministros/`, with a subfolder per year?" Stop asking when you can write the rules. If the person says to decide yourself, decide, and say what you decided.

## 4. Show the change and wait for a yes

For a change, show only the lines that change, before and after. For a new file, show it whole. If a rule sends documents to a folder that does not exist, Tria only creates it when `new_folders` lets it, and by default it does not at the top level: offer to create it yourself, and name it here. If the person already told you to go ahead without asking, show it and carry on.

Two warnings, when they apply:

- If documents are waiting in the inbox, Tria will read them again with the new rules, and that costs what reading costs.
- If automatic mode is on in the app, Tria will file on its own what it is sure about, with the new rules.

## 5. Save a copy and write once

1. **Is Tria working in this folder?** Look at `.tria/lock`, a small JSON file with `host`, `pid` and `since`. If it does not exist, go on. If it does:
   - If `host` is what `hostname` prints and `kill -0 <pid>` answers "no such process", that Tria is gone and left the file behind: go on, as Tria itself does, and leave the file where it is. `kill -0` only asks whether the process exists.
   - If `since` is more than 12 hours ago, go on too.
   - Otherwise Tria is working there. Do not write or create anything: say so, and offer to wait or to continue later.
2. **Copy the `TRIA.md` you are about to change,** to the place where Tria keeps its own copies:

   ```bash
   mkdir -p "<folder>/.tria/rules-history"
   cp -n "<folder>/TRIA.md" "<folder>/.tria/rules-history/$(date +%Y-%m-%d-%H%M%S).md"
   ```

   `PERFIL.md` has no such folder: keep its previous text at hand until step 6 passes.
3. **Create the folders named in step 4,** if any.
4. **Write the whole file in one go.** With automatic mode on, the app could file documents with rules that are half written. Keep everything you were not asked to change, word for word.

## 6. Validate

Run `tria rules check --root "<folder>"`. Without the command line, read the file again and check:

- The first line is `---`, and another `---` closes the header.
- `inbox` and `duplicates` are there, and neither is inside the other.
- `protected`, if present, is a list of paths in quotes, and it covers neither the inbox nor the duplicates folder.
- `new_folders`, if present, is `never`, `subfolders_only` or `anywhere`.
- Every path is relative to the folder: no `/` or `~` at the start, no `..`, nothing inside `.tria`.
- In `PERFIL.md`, `kind` is there and is `autonomo`, `sl` or `hogar`, and each item of a list has only the keys shown in "The format" below, with the first one always present. Any other key inside an item stops Tria.

If it fails, fix it and check again. If you cannot, put the previous version back and say what happened. Never leave a file that does not validate: Tria stops working in that folder until it is fixed.

## 7. Offer a test

**With the command line,** count the files in the inbox. If there are any, offer a test that moves nothing, and say first:

- How many documents Tria will read. It sends an excerpt of each one, or images of its pages if it is a scan without text, to the AI provider they have set up, paid with their key. With Ollama that part stays on the Mac and is free.
- That you will see the result: the proposed names and the reasons, which sum up what each document says (who it is from, the date, sometimes an amount). They go through their Claude account, also with Ollama.

Only after a yes to that:

```bash
tria sort --dry-run --json --root "<folder>"
```

Show the result as a table: document, where it would go, confidence. Ask what is not right, and go back to step 3 with the answer. If it says no provider is set up, tell the person to set it up in their terminal and stop there. If the inbox is empty, suggest putting in copies of a few documents that are hard to file.

**Without it,** say that Tria will use the new rules the next time it reads the inbox.

## The format

`TRIA.md` is a header that Tria always obeys and, below it, rules in plain language:

```markdown
---
inbox: "99-Pendiente"
duplicates: "98-Duplicados"
protected:
  - "1-Facturas Emitidas/2024"
new_folders: subfolders_only
---
# Organización de documentos

## Carpetas

| Carpeta | Contenido |
|---|---|
| `2-Facturas Recibidas/` | Facturas y tiques de proveedores. Subcarpetas `AAAA/1T`…`4T` según la fecha de la factura. |
| `3-Suministros/` | Luz, agua y teléfono. Una subcarpeta por año. No van con las facturas recibidas. |

## Nomenclatura

| Tipo | Formato | Ejemplo |
|---|---|---|
| Factura recibida | `Factura [Proveedor] - AAAA-MM-DD` | `Factura Papeleria Mar - 2025-03-14.pdf` |

## Casos especiales

- El trimestre se decide por la fecha de la factura, no por la del pago.
- Si no se ve la fecha, el emisor o el tipo de documento, el documento queda pendiente.
```

- `inbox` is where new documents wait; `duplicates`, where exact copies go. Both are required.
- `protected` lists folders Tria must not touch. It accepts wildcards: `"7-Facturas/20*/"`.
- `new_folders` says whether Tria may create folders: `never`, `subfolders_only` (the default: a year or a quarter inside a folder that exists) or `anywhere`.

`PERFIL.md` says who owns the documents, so that Tria can tell an invoice they issued from one they received:

```markdown
---
kind: sl
name: "EMPRESA EJEMPLO SL"
tax_id: "B00000000"
trade_names: ["Ejemplo Norte"]
partners:
  - { name: "Ana Ejemplo Roca", tax_id: "00000000T" }
clients:
  - { name: "ESTUDIO NORTE SL", short: "Estudio Norte" }
banks:
  - { name: "Banco Ejemplo", account_end: "1234" }
---
Las facturas de la gestoría llegan a nombre de Ana, pero son de la sociedad.
```

A home has other fields:

```markdown
---
kind: hogar
members:
  - { name: "Ana Ejemplo Roca", tax_id: "00000000T" }
vehicles:
  - { short: "Coche", plate: "0000 XXX" }
homes:
  - { short: "Piso", address: "Calle Ejemplo 1, Barcelona" }
banks:
  - { name: "Banco Ejemplo", account_end: "1234" }
---
```

`autonomo` takes the same fields as `sl`, except `partners`. Only `kind` is required: leave out the lines you have nothing for, tax IDs included. In a list, the first key of each item is required and the second is optional; no others are allowed. `account_end` is the last digits of the account, never the whole number. The full reference is at https://tria.lyn.cat/en/docs/rules/tria-md and https://tria.lyn.cat/en/docs/rules/perfil-md.

## What makes rules work

- One naming format per type of document, always with an example. Tria copies the example more faithfully than it follows the description.
- Say which date decides the folder when a document has several.
- Write down the doubtful cases the person explains to you. Those are the ones Tria gets wrong.
- Say when to leave a document pending. A document that waits is better than one in the wrong place.
