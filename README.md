<div align="center">

<img src="Resources/AppIcon.png" width="128" alt="Blinker icon">

# Blinker

**Know why your YubiKey is blinking.**

See the likely action and app without switching windows. This is
[J-Barlow’s fork](https://github.com/J-Barlow/blinker) of [Güney’s Blinker](https://github.com/guneysol/blinker).

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue)
![Swift](https://img.shields.io/badge/Swift-SwiftUI-orange)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

<p>
  <img src="docs/popup-commit.png" width="416" alt="Purple pencil for a Git commit requested by Codex on the main branch of blinker">
  <img src="docs/popup-browser.png" width="416" alt="White key tile for a YubiKey tap while Google Chrome has the key open">
</p>
<p>
  <img src="docs/popup-push.png" width="416" alt="Blue up arrow for Claude Code pushing demo/blinker to GitHub">
  <img src="docs/popup-ssh.png" width="416" alt="Teal terminal tile for Terminal opening an SSH tunnel to staging.example">
</p>

</div>

**New in [v0.2.1](docs/releases/v0.2.1.md)** — [Create a custom alert](#create-a-custom-alert) for a specific app and action from Recent.

## Why this fork exists

Güney built Blinker to answer a question a blinking key can’t answer on its own.
Which program is waiting for a touch? His original Mac app watches smart-card
activity and finds programs connected to the key’s agent. This fork keeps that
menu bar view, the warnings and the ability to stop a waiting client.

I wanted to tell a commit from a push at a glance, especially when an AI tool
starts Git in the background. I also wanted the same heads-up when using a
passkey or an SSH security key. That led to three changes.

- **More ways to notice a request.** Blinker also watches compatible USB YubiKeys for FIDO2 activity and OpenSSH helper connections.
- **A popup that stays out of the way.** It appears at the top of each display without taking keyboard focus. Clicks pass through to the window underneath.
- **A visual language you can change.** The square shows the action and the circle shows the app. You can change the action’s colors and symbol without changing the app icon.

The screenshots above use sample data. A violet pencil means signing, a blue up
arrow means pushing and a teal terminal means SSH. A gray question mark means
Blinker couldn't identify that part of the request. An amber message explains what to check. It never blocks an operation or takes focus.
Open the menu for the reason.

> **Only touch your key for something you started.** Check the original app or
> browser prompt. A familiar icon or repository name can be misleading.

## What Blinker can tell you

| Signal | What you might see | What remains uncertain |
| --- | --- | --- |
| OpenPGP or PIV smart card | A Git action, folder and branch, or several possible requesters | A slow operation can look like a wait. Several clients can share an agent. |
| FIDO2 over USB | A tap request and the app holding the key open | The key doesn’t identify the site, browser tab or whether you’re signing in or registering. |
| OpenSSH security key | An SSH destination, tunnel or Git transfer | The helper can open the key before a touch is needed, or close it without one. SSH settings can change the destination. |

One operation can produce more than one signal. A disappearing alert doesn’t tell you whether the operation succeeded.

## Install

You’ll need macOS 14 or later and Xcode 16 or newer or the corresponding
Command Line Tools. Smart-card monitoring also needs permission to read the
system log. FIDO2 monitoring uses a separate USB interface.

**Already using Güney’s Blinker?** Both builds use the same app identifier and
preferences. Installing this fork replaces the existing app. Save a copy first
if you want to switch back. The fork installer only accepts signed J-Barlow releases from v0.2.0 onward.

To build from source, review the checkout before running the last command.

```bash
git clone https://github.com/J-Barlow/blinker.git
cd blinker
./build.sh --install
```

The script verifies the new build before replacing your copy in place. If you
have copies in both Applications folders, choose which to keep first. A fresh
install goes to `/Applications` or `~/Applications`. To try the build without replacing the
installed copy, use `./build.sh --open` instead. This still quits the running
copy and shares its settings.

### Signed releases

From a trusted copy of this fork’s v0.2.0 or newer installer, run
`bash install.sh --verify-only` to check the latest stable release without
building. Use `bash install.sh` to verify, build and install. The installer
requires Git with SSH signing support and macOS OpenSSH. It checks the tag
name, signer, version and downgrade rules. It stops if no fork release exists.
Old copies of this script from before v0.2.0 install Güney’s build.

## Try it

1. Click the menu bar **key**, then **⋯ → Test Popup**. This checks the display without using a key.
2. Start a familiar operation that normally makes your key blink. Check the original prompt before touching the key.
3. Open the key menu to see details. **Recent** keeps up to 20 entries in memory. Select a row to expand it or choose **AI only** to filter by recognized tools.

Under **⋯**, use **Alert Types** to quiet individual categories. Muted activity
can still appear in Recent and light up the menu bar key. For macOS notifications,
turn **Instant Popups** off and **Notifications** on. Notifications include the same local context as popups. The circle uses the outermost recognized app icon. For example, “Codex via T3 Code” uses T3 Code’s icon. **Touch Chime** starts off.
Blinker tries to enable **Launch at Login** on first setup. You can turn it off here.

Blinker hides alerts when your session locks. For native notifications,
turn off **Show on Lock Screen** for Blinker in System Settings → Notifications.
If Blinker can’t confirm that setting is off or delivery fails, activity
alerts use a desktop popup. Monitoring failures remain visible on the menu bar
key and in its menu. Locking the Mac also closes the menu and hides previews.

## Choose how much to show

Use **⋯ → Alert Privacy**. The setting applies to popups and macOS notifications,
including a request already on screen. It leaves the menu and Recent unchanged.

| Setting | What appears when available |
| --- | --- |
| Minimal | Application and action |
| Standard (default) | Application, action and repository or project folder |
| Detailed | Full action with requested destination or signing folder and branch |

When several smart-card clients are connected, the alert names up to two possible
sources, their actions and any extra connection count. Always check the full list
in the menu. Amber warnings explain unusual programs, temporary launchers and SSH
options. Monitoring notices distinguish USB failures from smart-card log access or
stream failures. Raw system errors stay out of notifications.

## Create a custom alert

Open the key menu, expand an identified request in **Recent** and choose
**Create Custom Alert**. Enter a name, click **Create**, then choose a color
and symbol. Use **Preview popup** to check it. Reopen the rule in **⋯ → Appearance**
to rename or delete it, even after clearing Recent.

A rule matches the displayed app label and action across projects, hosts and sites.
For example, a push from Terminal can have a different style from a push from
another app. A browser tap cannot distinguish individual sites. The name appears
alongside the original action at every privacy level, including in native notifications.
Colors and icons apply to instant popups. Choose a name safe for screen sharing.

Warnings, ambiguous sources and unidentified requests keep the built-in display.
Blinker skips matching while it identifies the app. A custom label never verifies a requester.

## Customize your popups

Click the **key** in the macOS menu bar, open **⋯ → Appearance**, then choose an action such as **Sign a commit…**.

<p align="center">
  <img src="docs/appearance.png" width="368" alt="Appearance editor for Sign a commit with a violet tile, automatic icon contrast, a grid of symbols, Reset this action and Preview popup">
</p>

1. **Choose an action.** Use the **Action** menu to switch between requests. You can give signing a commit and signing a tag different looks.
2. **Pick the colors.** Set **Tile color** for the square. Leave **Automatic** on for a contrasting black or white symbol, or use **Icon color** to pick your own.
3. **Choose a symbol.** Click an icon in the grid. This changes the action square. The circle still shows the requesting app.
4. **Click Preview popup** to see a two-second sample without using your YubiKey. Changes save automatically on this Mac.

**Default icon** restores just the symbol. **Reset this action** restores both the colors and the symbol for the selected action. To reset all built-in actions at once, use **Restore Default Colors** or **Restore Default Icons** in the **Appearance** submenu.

## Common questions

### Why did I get a popup with no app name?

Blinker can see a tap request before it knows who has the key open. It fills in
details as they become available. If several apps have the key open, check the
prompt in the app you were using.

### Can I cancel a request?

For smart-card waits, open the key menu and choose **Stop** beside the client.
Some notifications also offer Stop. This asks that program to quit. It can
ignore the request, and the key can keep blinking after the program exits.
**Don’t touch while the cancellation warning is visible.** For FIDO2 or SSH
helper alerts, cancel in the original app.

### The test popup works. Why didn’t my key trigger one?

Check **Alert Types** and whether the operation actually needed a fresh touch.
A cached touch or an existing SSH connection can skip the wait. Smart-card
monitoring uses the macOS system log, which may require an administrator or
developer account. Legacy U2F polling, OTP typing and standalone 1Password
approvals are outside the detectors.

### What stays on my Mac?

Blinker saves preferences locally. **⋯ → Clear History** clears Recent, and
quitting also clears it. The app has no telemetry or network client. Popups can
show project names or destinations on every display, including a shared screen.
See [Security and privacy](SECURITY.md) for what Blinker reads and how it
estimates who asked.

## Update or remove

If you installed a signed release, rerun a trusted copy of the fork’s [installer](#signed-releases) to verify and install the latest version. Your saved alerts stay on this Mac.

From the checkout you cloned above, run `git pull --ff-only`, review the changes
and run `./build.sh --install` again. To identify the exact source you built,
use `git rev-parse HEAD`. Earlier fork builds shared the original version number.

To remove Blinker, turn off **Launch at Login**, choose **Quit Blinker** and
move Blinker.app from Applications to the Trash. To switch back, restore your
saved copy or follow [Güney’s installation guide](https://github.com/guneysol/blinker#install).

## Project history and contributions

[Güney (@guneysol)](https://github.com/guneysol) created Blinker. This fork
started from [his original code](https://github.com/guneysol/blinker/tree/1607ec90cb305018c5894246ebd758f14c7a55a6).
[J-Barlow](https://github.com/J-Barlow) added [USB detection, instant popups and appearance controls](https://github.com/J-Barlow/blinker/commit/0dfc717628442d4f7ebde24a544f920faab19a5f).

See [Contributing](CONTRIBUTING.md) for the fork’s design choices and tests.
The app’s GitHub and feedback links still point to Güney’s project.

[MIT license](LICENSE) · Copyright © 2026 guneysol
