# Axel

> Your secrets are safe with me.

Axel is a free macOS app. It is a private secretary: it reads your mail, calendar, reminders,
notes and messages on a schedule, and a local language model writes a short result.

The model runs on the Mac, so the data stays on the Mac.

## Status

Axel works and has releases.

- Download: the [Releases](../../releases) page has a signed and notarized zip.
- Design: [docs/design.md](docs/design.md)

Axel only reads and shows. It does not send mail, write notes or offer free chat.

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

## What Axel does

- **Recipes.** A window to add, edit, remove and run recipes. A form is the editor, and you
  add a step at the position that you choose.
- **Schedule.** A recipe runs by hand, every few hours, each day or on days of the week. Axel runs a
  missed recipe one time after a wake from sleep.
- **Results.** A history of results, with markdown shown as headings, bullets and bold text.
  Each result has a run log.
- **Menu bar.** A lock icon shows an unread result. A notification tells you when a run completes.
- **Sources.** Mail, Calendar, Reminders, Messages, WhatsApp and Notes. You turn each source on
  or off. A source that is off is never read.
- **Search and full text.** A recipe can search mail, messages, WhatsApp and notes, and read
  the full text of a mail or a note.
- **Built-in model.** Axel runs the model itself with MLX Swift LM. It downloads the
  recommended model on first start. You can add folders that hold your own MLX models.
- **External model.** Optional. Axel can use a model server with an OpenAI-compatible API, for
  example oMLX, Ollama or LM Studio.
- **Privacy line.** A line at the foot of the window is always visible. It says "Nothing leaves
  this Mac", or it names the host that gets your data.

### `read` actions

| Action | Purpose |
|---|---|
| `mail.list`, `mail.search` | Recent mail, or mail that matches a query |
| `mail.read` | The full text of the first mail of an earlier step |
| `calendar.events` | Events for today, tomorrow or the next 7 days |
| `reminders.list` | Open reminders |
| `messages.recent`, `messages.search` | iMessage and SMS |
| `whatsapp.recent`, `whatsapp.search` | WhatsApp chats |
| `notes.search` | Notes that match a query |
| `notes.read` | The full text of the first notes of an earlier step |

A mail, Messages or WhatsApp step can take `since: last_run`. It then reads only the items that are
new since the last run of the recipe. The first run uses the time range of the step.

## Access for other apps (MCP)

This is an advanced option, and it is off by default. When you turn it on, an app on the same
Mac can read your data through Axel with the Model Context Protocol. An example is a local
coding agent.

- Axel shows a warning first, and you must confirm it.
- The service listens on `127.0.0.1` only. The default address is `http://127.0.0.1:7823/mcp`.
- Each app needs its own token. Axel shows a token one time and stores only its hash.
- Access is read only. The tools have the names of the `read` actions, for example `mail_list`.
- Axel keeps a log of each call: time, app, tool and number of items. It does not log the data.

Axel cannot control what the other app does with your data. If that app uses a cloud model,
your data leaves the Mac. The privacy line shows a warning while the access is on.

## Requirements

- macOS 14 or later.
- Apple silicon.
- 16 GB of memory or more for the built-in model.
- Full Disk Access, for the Mail, Messages, Notes and WhatsApp sources.
- The Calendars, Reminders and Contacts permissions, for those sources.

## Install

1. Download `Axel-<version>.zip` from the Releases page and open it.
2. Move `Axel.app` to the Applications folder.
3. Open Axel and follow the first-run steps.

Axel needs Full Disk Access, so it cannot use the App Sandbox or the Mac App Store.

## Build from source

You need Xcode 16 or later.

```sh
swift build
AXEL_TEST_MODEL_DIR=<folder of an MLX model> swift test
./scripts/build-app.sh              # build/Axel.app with a development signature
./scripts/build-app.sh --install    # the same, and a copy in /Applications
./scripts/build-app.sh --release    # a Developer ID signature and a zip
```

Seven tests load a real model, so `swift test` fails without `AXEL_TEST_MODEL_DIR`.

Set `AXEL_NOTARY_PROFILE` to a `notarytool` keychain profile to notarize a release build.

## Known limits

- A first run on a clean 16 GB Mac is not tested.
- The wake from real sleep for a scheduled recipe is not tested.

## Licence

MIT. See [LICENSE](LICENSE).
