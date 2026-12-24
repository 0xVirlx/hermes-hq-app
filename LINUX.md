# HQ Bot on Linux (desktop port of the official source)

This adds Linux support to the HQ Bot desktop source (`v2/`, Electron + React):
packaging, desktop integration and platform-aware copy. The official project
and its license/trademark notices remain at the repository root and in
[`v2/THIRD_PARTY.md`](v2/THIRD_PARTY.md).

> **Linux port status:** the desktop client works on Linux through Electron.
> The official native iPhone/iPad/Mac/Windows sources at the repository root are
> kept for upstream reference and are not built by the Linux packaging script.

## Build and run

Requirements: Node.js 22+ (upstream recommends 24), npm, Linux x86_64 or arm64,
and the usual Electron runtime libraries (GTK 3, NSS, Wayland/X11).

```sh
cd v2
npm ci
npm run package:linux
./"release/HQ Bot-linux-x64/hq-bot"
```

The packaging output is self-contained under
`v2/release/HQ Bot-linux-x64/` (`hq-bot` executable, `resources/app.asar`,
icons, desktop entry, `install.sh`, and license/upstream notices).

Install for the current user without root (XDG directories):

```sh
cd v2
npm run install:linux
# or, after a package exists:
bash packaging/linux/install.sh
# remove it again:
bash packaging/linux/install.sh --uninstall
```

The installer copies the app to `~/.local/share/hq-bot`, links
`~/.local/bin/hq-bot`, installs icons under `~/.local/share/icons/hicolor/` and
adds `~/.local/share/applications/hq-bot.desktop`.

Development launch (no packaging):

```sh
cd v2
npm run build
npm start
```

## What the Linux port changes

- **Electron desktop target:** a `package-linux.mjs` staging script packages
  `v2/` with `@electron/packager` for Linux, flips Electron security fuses, and
  bundles the Hermes screen-setup archive, icons, desktop files, and license
  notices. It does not invoke `codesign`, `xcrun`, `iconutil` or Mac-only Swift
  helpers.
- **Linux desktop identity:** `package.json` sets
  `desktopName: "com.hqbot.linux"`; Linux uses the bundled PNG window icon and
  requests a taskbar badge via `app.setBadgeCount` where the desktop supports it.
- **Copy and keyboard presentation:** a small shared presentation layer
  (`v2/src/shared/linuxCopy.ts`) keeps stored/wire values untouched while
  presenting "this computer"/Linux copy and Ctrl/Alt/Shift key hints on Linux.
  The existing non-Mac branches in the renderer are used for keyboard hints.
- **Secure storage on Linux:** Chromium only auto-selects a keyring on
  recognised GNOME/KDE desktops. On Hyprland, Sway, XFCE and other desktops it
  falls back to `basic_text`, which HQ refuses to use for saved credentials.
  The Linux main process therefore selects `gnome-libsecret` unless KDE/Plasma
  is detected, unless the user explicitly passes `--password-store=…`.
  Run with `HQ_DIAGNOSTIC_STORAGE=1` to print the selected backend and
  encryption availability. Install/start `gnome-keyring` (or KWallet on KDE) for saved remote gateways
  and encrypted local records. If no keyring is available, HQ reports locked
  secure storage and keeps local-only chat usable; it never silently stores
  credentials with the insecure basic backend.
- **SSH gateways:** the "Connect with SSH" path is enabled for Linux in Welcome
  and Gateways instead of being hidden behind the macOS-only check.
- **SSH agent discovery:** Linux uses `SSH_AUTH_SOCK` (and `IdentityAgent` from
  `~/.ssh/config`), not Mac-only 1Password sockets.
- **Wayland / X11:** Electron works under Wayland and X11. If a compositor or
  GPU driver behaves badly, launch with `--ozone-platform=x11`.
- **Desktop integration:** the installed launcher uses the `com.hqbot.linux`
  app identity and an explicit reverse-DNS desktop file name, matching
  Wayland's `app_id` and X11's `WM_CLASS`.

## Features that remain Mac-only (disabled or degraded on Linux)

These are native Apple features that have no faithful Linux equivalent in the
Electron source; the UI/feature gates continue to hide them on Linux:

- APNs push when the app is closed / native HQ Workspace companion (macOS
  Catalyst app), Apple Shortcuts, Dock icon customization, TouchID/Device
  Access (Apple services), Apple-speech on-device dictation, and macOS native
  menu-bar/notification behaviors.
- Electron desktop notifications work while HQ is running on Linux; the Mac
  close-window reminder helper and APNs relay do not.
- Screen viewing uses the Hermes display service and works where the gateway
  supports it; the bundled macOS screen-helper archive is only offered on a
  macOS host.
- Hermes Cloud, the native Mac workspace companion and Apple-specific local
  file/device sharing are not ported. Remote Hermes/OpenClaw gateways, SSH
  gateways, chat, tools/approvals, jobs, tasks, tiles, prompts, voice memo
  gateway transcription, connectors and the in-app browser remain available
  through the desktop client.
- Voice on Linux uses gateway transcription or the recording/off path; macOS
  on-device speech recognition and its language-model download UI are not
  shown.

## Verification

Validated on a Hyprland/Wayland (x86_64) Linux machine with Node 22:

- `npm run build` (typecheck + Vite renderer + esbuild main/preload/tile bundles): passed.
- `npm run test:design-rules`: 116/116 passed.
- `npm test`: 1926 passed, 0 failed, 11 skipped. (The three baseline failures
  seen before were fixed: the Linux test environment now provides the
  `CloseEvent` counterpart and the duplicate gateway-name expectation matches
  the deterministic alphabetical order already asserted by the code.)
- `npx playwright test tests/welcome.spec.ts`: 11/11 passed after dropping the
  macOS-only `--disable-gpu` visual-reference flag on Linux (it stalls
  Chromium's stability check under Wayland without changing app rendering).
- `npx playwright test tests/settings-workspace.spec.ts tests/settings-search.spec.ts`:
  18/18 passed, including remote gateway persistence with the system keyring.
- `npx playwright test tests/guide-workspace.spec.ts`: 4/4 passed.
- `npm run package:linux`: passed; the packaged `hq-bot` starts without flags.
- `HQ_DIAGNOSTIC_STORAGE=1 "./release/HQ Bot-linux-x64/hq-bot"` prints
  `gnome_libsecret (available: true)` on this machine; the packaged binary
  selects the GNOME keyring automatically under Hyprland.
- The installed desktop identity was verified with `hyprctl clients` / `xprop`:
  `WM_CLASS`/Wayland app-id is `com.hqbot.linux`, matching `StartupWMClass`.
- The user installer was exercised in a temporary HOME: it installs, links
  `~/.local/bin/hq-bot`, ships the icons, desktop file, license and
  third-party notices, and `--uninstall` removes them cleanly without root.
- Live desktop smoke (`scripts/gui-live.ts`) attached to the local Hermes
  gateway: 3 Bots loaded, 976 settings indexed, 8 connector entries found.

Apple-only tests skip on `process.platform !== 'darwin'`; Linux-specific copy
unit tests skip on other platforms. The upstream macOS/Xcode suites remain
separate from the Electron `v2/` checks.

## Repository layout

- `v2/` — Electron desktop app (the Linux port target)
- `v2/packaging/linux/` — desktop entry, PNG icons, user install/uninstall script
- `v2/scripts/package-linux.mjs` — Linux packager
- `v2/src/shared/linuxCopy.ts` — Linux copy/keyboard presentation
- `windows/`, `App/`, `HermesKit/` — official native sources retained untouched
