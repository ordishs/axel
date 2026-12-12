# Axel

> Your secrets are safe with me.

Axel is a free macOS app. It is a private secretary: it reads your mail, calendar, reminders,
notes and messages on a schedule, and a local language model writes a short result.

The model runs on the Mac, so the data stays on the Mac.

## Status

Axel is in design. This repository holds the design document only. There is no app to build or
run yet.

The design is a draft and waits for approval:
[docs/design.md](docs/design.md)

## Why

Other agent assistants send your data to an LLM that a company runs on its own servers. This
is not only your mail. It is all the data that the assistant reads: your calendar, reminders,
notes and messages too. The LLM gets the full text. You must trust that company with all of it.

Axel does the same work with a model that runs inside the app. Your mail, messages and notes
do not leave your Mac, so there is no remote party to trust.

## How it works

The user defines tasks, called recipes. A recipe is a list of steps:

| Step | Purpose |
|---|---|
| `read` | Get data from one source on the Mac |
| `shape` | Filter, limit or trim that data |
| `ask` | Send an instruction and the named data to the model |
| `show` | Make a result from the reply |

The recipe decides which data Axel reads. The model only writes text.

A recipe is one YAML file. A form in the app is the normal editor.

```yaml
axel: 1
name: Daily digest
when:
  every: day
  at: "10:00"
steps:
  - read: mail.list
    with: { since_days: 2, limit: 60, preview_chars: 400 }
    as: mail
  - read: calendar.events
    with: { range: today }
    as: calendar
  - ask: |
      What do I need to do today?
    with: [calendar, mail]
    as: digest
  - show: digest
```

A recipe file has no code, no shell command, no URL and no file path. A recipe from another
person can only read the sources that the user enabled, and show text.

## Planned for version 1

- A window to add, edit, remove and run recipes, with a history of results.
- A menu-bar item and a notification for each completed run.
- Sources: Mail, Calendar, Reminders, Messages, WhatsApp and Notes.
- A built-in model that runs with MLX Swift LM. Axel downloads it on first start.
- A setting for an external model server with an OpenAI-compatible API.
- A privacy line that is always visible. It names the host when data goes to another machine.

Version 1 only reads and shows. It does not send mail, write notes or offer free chat.

## Requirements

- macOS 14 or later.
- Apple silicon.
- 16 GB of memory or more.
- Full Disk Access, for the Mail, Messages, Notes and WhatsApp sources.

## Distribution

The plan is a signed and notarized disk image. Axel needs Full Disk Access, so it cannot use
the App Sandbox or the Mac App Store.
