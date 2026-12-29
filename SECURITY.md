# Security and privacy

**Only touch your key for an operation you started.** Check the prompt in the
original app. Blinker can help you notice a wait, but it cannot authenticate
the requester, verify a server or approve anything on your behalf.

## What the fork observes

[Güney’s original Blinker](https://github.com/guneysol/blinker) pairs smart-card
driver activity with local agent connections. This fork adds two USB signals
because a passkey or SSH security key can bypass that smart-card path.

| Signal | Evidence | Limits |
| --- | --- | --- |
| Smart card | Repeated time extensions from Apple’s smart-card driver under `/System` | A slow operation can also cause extensions. Clients connected to the agent are candidates. |
| FIDO2 | A compatible USB YubiKey requests user presence on its FIDO interface | A process holding the device open may have nothing to do with the request. The signal carries no website or operation name. |
| OpenSSH | An SSH security-key helper opens the device | The helper can close without a touch. Its parent process supplies context for the label. |

A single operation can trigger multiple signals. Neither an alert ending nor
a Recent entry proves a successful touch. Blinker doesn't monitor typing on
the OTP keyboard interface or detect legacy U2F polling.

## How much to trust a label

Blinker checks executable locations for known tools and looks for unusual
launch paths, conflicting names and SSH options that change routing or forward
an agent. It removes invisible and bidirectional characters from displayed
process text. These checks have limits.

- A local program can choose misleading arguments, names and working directories. Blinker checks common installation paths before matching AI tool names or script paths. Those locations may be writable by your account. The matching artwork is a visual hint.
- An SSH host is the requested destination. Configuration can redirect the connection.
- When several clients share an agent, Blinker cannot know which one will receive the next touch. Check each candidate before proceeding.

## What Stop does

Stop is available for smart-card clients. Before sending SIGTERM, Blinker
checks that the request is current, the selected process belongs to you, its
start time still matches and it remains connected to an agent socket. It
targets the client. A process can ignore SIGTERM, and the hardware may still
be waiting even after the client disconnects.

**If you requested cancellation, keep your hand off the key until it stops blinking.**
If the log stream drops, Blinker clears the client list and keeps the
cancellation warning until monitoring resumes and observes a quiet interval,
or the key disconnects. Cancel browser and SSH security-key prompts in the app that opened them.

## Local data and permissions

- Blinker runs as your user. Smart-card detection runs `/usr/bin/log stream` with your permissions. USB monitoring uses shared access to the FIDO interface.
- To describe requests, the app reads local process arguments, executable paths, parent processes, working directories and socket metadata. It reads working directories only for the client or its Git parent. macOS may return environment data alongside command arguments. Blinker clears the temporary buffer after parsing arguments. It doesn’t need private-key contents.
- Branch lookup reads small Git metadata files. It skips protected folders, symlinks and non-local filesystems. If the checks fail, the branch is omitted.
- The app stores preferences locally and keeps up to 20 recent entries in memory. Clear them with **⋯ → Clear History** or quit. Popups, the menu and local macOS notifications can show the agent, launcher, project, branch or host. Blinker closes the menu and hides popups on lock, clears pending and delivered alerts, and checks that lock-screen delivery is disabled before posting a native notification. Otherwise, activity alerts use a desktop panel. A display wake alone cannot clear a lock signal. Stop actions use a random notification identifier. The process ID and start time stay in Blinker’s memory. macOS controls notification retention. Remember this when sharing a display.
- The app has no network client or telemetry. App icons come from local files. Menu links open in your browser. The app writes fixed event descriptions, counts, flags and numeric status codes to its log. The built-in diagnostic commands omit client identifiers. Screenshots and raw system log exports can include extra information supplied by macOS or other apps.

Custom alerts store the chosen app label, action, nickname and appearance in local
preferences. Clearing Recent leaves these rules in place. Delete them in Appearance.
Labels can be imitated and the same rule can match different hosts or sites. The
nickname stays visible in Minimal mode. Never include secrets in a nickname.

## Build provenance

Use the [fork build instructions](README.md#install). The app is signed
ad hoc on your Mac. It has no Apple notarization or upstream release signature.
Record `git rev-parse HEAD` to identify the source. The app identifier and
version can match Güney’s release even when the code differs.

Starting with 0.2.0, the [installer](install.sh) verifies fork tags against
a pinned SSH signing key before checkout. It checks the signed name and
build version, skips inherited upstream tags and refuses accidental downgrades.
Use a trusted installer copy. A source signature does not certify the locally
built app or establish that a release is bug-free.

Alert Privacy defaults to Standard. Minimal hides project, branch and host
fields. Detailed can show them. Every level still shows application labels
and warnings. An application can choose a misleading name. These settings
do not redact the menu or in-memory history. Changing levels cannot recall
information someone has already seen.

## Reporting a vulnerability

Keep sensitive details out of public issues, pull requests and screenshots.
For a problem specific to this fork, check [J-Barlow’s profile](https://github.com/J-Barlow)
for a private contact option. If none is listed, ask for a private channel
without disclosing the vulnerability. This fork has no dedicated private
reporting channel configured.

For a problem that also affects the original app, follow
[Güney’s security policy](https://github.com/guneysol/blinker/blob/main/SECURITY.md).
The in-app feedback links go to the original project.
