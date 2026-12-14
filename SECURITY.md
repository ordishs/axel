# Security policy

Axel reads private data: mail, messages, notes, calendar events and reminders. A security
fault in Axel can expose that data, so please report it in private.

## Report a fault

Do not open a public issue for a security fault.

Use the private report form of this repository:
[Report a vulnerability](https://github.com/ordishs/axel/security/advisories/new).
You can also open the "Security" tab and click "Report a vulnerability".

Please include:

- The version of Axel and of macOS.
- The steps that show the fault.
- The data or the access that the fault exposes.

Do not include real private data in the report. Use example data.

## What to expect

- You get an answer in the private report.
- Please keep the details private until a release has the fix.
- The release notes name the fix. They name you too, if you want that.

## Versions with fixes

Only the latest release gets security fixes.

## In scope

- Access to data that the user did not turn on in Settings.
- Data that leaves the Mac when the privacy state says "Nothing leaves this Mac".
- The MCP service: access without a valid token, access from another machine, or access to a
  source that is off.
- A recipe file or a model reply that makes Axel run code, write data or send data.
