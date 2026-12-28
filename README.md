<div align="center">

<img src="Resources/AppIcon.png" width="128" alt="Blinker icon">

# Blinker

**Know why your YubiKey is blinking.**

When your key waits for a touch, Blinker tells you who asked and what for, before the
request times out.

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

## Instant popups for macOS

This fork of [Guney’s Blinker](https://github.com/guneysol/blinker) shows a popup at the top center of each display. It lets clicks pass through and leaves keyboard focus where it is.

- **What’s happening?** The square shows the action. A violet pencil means signing, a blue up arrow means pushing, and a teal terminal means SSH.
- **Which app?** The circle shows the app’s local icon when available. A gray question mark marks an unknown app or action.
- **Why?** The text can include the repository, branch or destination. The examples above use sample requests.

Blinker watches compatible USB YubiKeys for FIDO2 requests, SSH helper activity and smart-card waits. An SSH helper can open the key before a touch is needed. Browser requests may identify the browser without identifying a website. Standalone 1Password approvals are outside this monitor.

## Install

On macOS 14 or later with Xcode 16 or newer or its Command Line Tools, review the source and run:

```bash
git clone https://github.com/J-Barlow/blinker.git
cd blinker
./build.sh --install
```

This builds an ad-hoc signed app locally and replaces an existing Blinker installation. It shares the original app’s settings. The included upstream installer downloads Guney’s release, so use the build command above for this fork. To preview without installing, run `./build.sh --open`.

Launch at Login is enabled on first setup and can be turned off in the menu. Touch Chime defaults off. Notifications are optional. Recent activity stays in memory.

**Check it works:** start an SSH login using your key:

```bash
ssh -T -o ControlPath=none git@github.com
```

When the key blinks, Blinker should notify you. Only touch for the operation you just started.
An existing connection or cached touch can complete without blinking; Blinker cannot report a
wait that never happens. See the [FAQ](#faq) if nothing appears.

> Blinker reports a likely requester. It does not authenticate the requester, verify the SSH
> server, or authorize an operation. Only touch your key for something you started.

## Customize your popups

Click the **key** in the macOS menu bar, open **⋯ → Appearance**, then choose an action such as **Sign a commit…**.

<p align="center">
  <img src="docs/appearance.png" width="368" alt="Appearance editor for Sign a commit with a violet tile, automatic icon contrast, a grid of symbols, Reset this action and Preview popup">
</p>

1. **Choose an action.** Use the **Action** menu to switch between requests. You can give signing a commit and signing a tag different looks.
2. **Pick the colors.** Set **Tile color** for the square. Leave **Automatic** on for a contrasting black or white symbol, or use **Icon color** to pick your own.
3. **Choose a symbol.** Click an icon in the grid. This changes the action square. The circle still shows the requesting app.
4. **Click Preview popup** to see a two-second sample without using your YubiKey. Changes save automatically on this Mac.

**Default icon** restores just the symbol. **Reset this action** restores both the colors and the symbol for the selected action. To reset all actions at once, use **Restore Default Colors** or **Restore Default Icons** in the **Appearance** submenu.

## Why

Your key signs commits and authenticates `git fetch` and `git push`, but it has no screen. It
blinks, and the request times out after about 15 seconds if you don't notice. Then whatever
asked fails or hangs. With AI agents running git in the background, you often don't know a
request is waiting, and when you do notice, you don't know what you'd be approving.

The key can't tell your Mac why it's waiting. Blinker notices the wait from macOS itself and
matches it to the program that asked.

## What it does

- You get a notification within about half a second of the key starting to blink, and the menu
  bar key blinks green. Both go away when you touch the key.
- It says who asked and what for, like "Claude Code: Fetch from org/repo on github.com" or
  "Ghostty: Sign a commit", with the folder and branch. It recognizes Claude Code, Codex,
  Gemini CLI, Cursor, Aider, opencode and more, plus the terminal or editor you started it from.
- It warns instead of guessing when something looks off: several programs asking at once (it
  names them all), a program running from `/tmp` or Downloads, or SSH options that send the
  connection elsewhere or forward your key.
- The notification and the menu have a **Stop** button that cancels the waiting request, for a
  stuck `git fetch` or something you didn't start.
- The menu keeps the last 20 requests until you quit. Idle, Blinker uses no CPU.

<details>
<summary><b>How it works</b></summary>

1. **Detecting the wait.** While a smart-card key waits for a touch, it keeps asking the USB
   reader for more time, and Apple's smart-card driver logs each request. Blinker streams only
   those log lines, and only from Apple's own driver in the system-protected `/System` folder,
   so another program can't fake one. Touching the key stops them.
2. **Finding who asked.** Your key only waits on behalf of a program connected to the agent that
   holds it, and that program is blocked until you touch. Blinker lists the programs connected
   to the agent right then, and describes each one from its executable, its arguments, the
   programs that started it, and its folder and git branch.
</details>

## Security and privacy

The wait indication comes from time-extension events emitted by Apple’s smart-card driver.
It is a detection heuristic, not a cryptographic statement about the pending operation.
Who asked and why is read from the programs connected to your key's agent, and any program
running as you can fake those details. See [SECURITY.md](SECURITY.md) for the full picture and
to report a vulnerability.

- The app has **no telemetry or network client**. Menu links open in your browser only when clicked.
- It runs as you, never asks for sudo, and can only stop your own processes.
- It saves two settings (notifications and sound). History stays in memory until you quit.
- Notifications name the program and repo, never the command, and are removed once you touch the
  key. Raw command arguments are hidden in the menu and history to avoid exposing credentials.
- To infer the requester, it reads process arguments, executable paths, folders and agent socket
  metadata for your user. It does not intentionally parse environment variables or read private-key files.
  Git context reads are limited to small `.git` and `HEAD` files; protected folders, non-local
  mounts and symlink paths are skipped. If a path cannot be checked safely, its branch is omitted.
- It's built from source on your Mac and isn't notarized by Apple.

## FAQ

<details>
<summary><b>I installed it, but nothing happens when I use my key.</b></summary>

Most likely your key doesn't require a touch for that operation, so it never waits. Check with
`ykman openpgp info` (or `ykman piv info`) and look for "Touch policy". Legacy U2F polling and OTP are outside the FIDO2 detector. If the menu says "Not watching your key", your account isn't an admin (see
below).
</details>

<details>
<summary><b>Can't I just make my key ask less?</b></summary>

For stronger protection, keep touch required for every operation (`on`). With the optional
`cached` touch policy, one touch covers 15 seconds
of requests, including requests from other programs with access to your agent. Those requests
may not wait for a touch, so Blinker cannot alert you to them. This trades security for
convenience. If you deliberately accept that tradeoff, for SSH:

```bash
ykman openpgp keys set-touch aut cached
```

Use `sig` instead of `aut` for signing. Check your current policies with `ykman openpgp info`.
</details>

<details>
<summary><b>It listed two programs, "one of these is asking".</b></summary>

Two programs asked your key's agent at the same moment, for example two fetches. Your touch goes
to whichever one the agent serves first, which can't be seen from outside, so Blinker names both
instead of guessing. Click the notification to open the menu, where each has a Stop button. Every connected client remains a candidate, regardless of its age.
</details>

<details>
<summary><b>Why does it need an admin account?</b></summary>

The wait is only visible in the system log, and macOS only lets admin accounts (or members of the
`_developer` group) stream it. Blinker doesn't need sudo: it runs `/usr/bin/log stream` as you.
Without admin rights it shows "Not watching your key" and says why.
</details>

<details>
<summary><b>Why is there no downloadable app or Homebrew cask?</b></summary>

We currently distribute source, not a Developer ID–signed and notarized download.
The source-build path remains inspectable, but needs developer tools and GnuPG.
Do not disable Gatekeeper or remove quarantine attributes to install Blinker.
</details>

Stop sends a termination request. “Stop requested” means cancellation is pending; a process may ignore it. The client disappears when it disconnects, but the hardware may keep blinking until its operation times out. Blinker keeps a “Cancellation requested — don’t touch” warning until that wait ends. Do not touch the key based on a pending cancellation.

## Update and uninstall

To update, run `git pull --ff-only` and `./build.sh --install` in the checkout.

To uninstall, open the `⋯` menu, turn off **Launch at Login** and choose **Quit Blinker**, then:

```bash
rm -rf /Applications/Blinker.app ~/Applications/Blinker.app
defaults delete io.github.guneysol.blinker 2>/dev/null
```

macOS keeps Blinker's entry in System Settings › Notifications for a while; you can remove it
there, or it goes away on its own.

## Contributing

Feedback and ideas are welcome: DM [@guneysol](https://x.com/guneysol) on X, or use **Send
Feedback on X** in the app's `⋯` menu. Bug reports, agent names and PRs are welcome too.
[`CONTRIBUTING.md`](CONTRIBUTING.md) covers the development loop and the debug commands.

## License

[MIT](LICENSE)

---

<div align="center">

Made by [@guneysol](https://x.com/guneysol). Follow for updates.

</div>
