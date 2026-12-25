# HQ Bot on Linux (desktop port of the official source)

This adds Linux support to the HQ Bot desktop source (`v2/`, Electron + React):
packaging, desktop integration and the secure-storage keyring selection. The
official project and its license/trademark notices remain at the repository
root and in [`v2/THIRD_PARTY.md`](v2/THIRD_PARTY.md).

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

The folder matches the machine architecture: `HQ Bot-linux-x64` or
`HQ Bot-linux-arm64`. `scripts/package-linux.mjs` also accepts
`--arch=x64|arm64` (default: the current Node architecture). The packaging
output is self-contained under `v2/release/HQ Bot-linux-<arch>/` (`hq-bot`
executable, `resources/app.asar`, icons, desktop entry, `install.sh`, and
license/upstream notices).

Install for the current user without root (XDG directories):

```sh
cd v2
npm run install:linux
# or, after a package exists:
bash packaging/linux/install.sh
# remove the app, launcher, icons and desktop entry (keeps saved gateways and drafts):
bash packaging/linux/install.sh --uninstall
# also delete ~/.config/HQ Bot with saved gateways and drafts:
bash packaging/linux/install.sh --uninstall --purge
```

The installer copies the app to `~/.local/share/hq-bot`, links
`~/.local/bin/hq-bot`, installs icons under `~/.local/share/icons/hicolor/` and
adds `~/.local/share/applications/com.hqbot.linux.desktop`. Install, uninstall
and purge first take one portable `mkdir` lock at
`~/.local/share/hq-bot.lock`; a second run exits non-zero with the lock path and
a `rmdir` command, without touching the app. If an earlier run crashed, remove
that folder manually only after checking no installer is still running. If a
saved `hq-bot.old.*` copy exists alongside the lock, the message names that
backup and prints the commands to restore it. An unwritable data folder is
reported separately instead of as another running installer. Running
the installed copy of `install.sh` (directly, through a symlink or with a
trailing slash) leaves that folder in place. An update copies the new build
aside before replacing an existing install, keeps the old copy until the whole
install is committed, and restores it on failure, a signal (`INT`, `TERM`, `HUP`)
or a broken `hq-bot` destination symlink. If restoring itself fails, the old
copy is kept under `~/.local/share/hq-bot.old.*/old` and its path is printed.
Interrupted staging folders (`hq-bot.install.*`) are cleaned on the next locked
run, while `hq-bot.old.*` folders are never deleted automatically. The desktop
file quotes and escapes `Exec=` per the Desktop Entry specification and escapes
backslashes in `TryExec=`. A home path containing `%` is refused with a clear
message because desktop launchers may treat it as a field code. The default
build folder is chosen for the current architecture (`x64` or `arm64`). Plain
`--uninstall` keeps `~/.config/HQ Bot`; only the explicit `--purge` flag removes
that folder.

Development launch (no packaging):

```sh
cd v2
npm run build
npm start
```

## What the Linux support changes

- **Electron desktop target:** a `package-linux.mjs` staging script packages
  `v2/` with `@electron/packager` for Linux, flips Electron security fuses, and
  bundles the Hermes screen-setup archive, icons, desktop files, and license
  notices. It does not invoke `codesign`, `xcrun`, `iconutil` or Mac-only Swift
  helpers.
- **Linux desktop identity:** `package.json` sets
  `desktopName: "com.hqbot.linux"`; the main process calls
  `app.setDesktopName('com.hqbot.linux')` and uses the bundled PNG window icon.
  The installed launcher uses the explicit reverse-DNS desktop file name,
  matching Wayland's `app_id` and X11's `WM_CLASS`.
- **Secure storage on Linux:** Chromium only auto-selects a keyring on
  recognised GNOME/KDE desktops. On Hyprland, Sway, XFCE and other desktops it
  falls back to `basic_text`, which HQ refuses to use for saved credentials.
  The Linux main process therefore selects `gnome-libsecret` unless KDE/Plasma
  is detected, unless the user explicitly passes `--password-store=…`.
  Run with `HQ_DIAGNOSTIC_STORAGE=1` to print the selected backend and
  encryption availability. Install/start `gnome-keyring` (or KWallet on KDE) for
  saved remote gateways and encrypted local records. If no keyring is available,
  HQ reports locked secure storage and keeps local-only chat usable; it never
  silently stores credentials with the insecure basic backend.
- **Linux runtime enablement:** the "Connect with SSH" path is available on
  Linux in Welcome and Gateways; OpenClaw **Find nearby** queries mDNS on
  Linux (`5353/udp`, TTL 255, wildcard bind with address reuse so Avahi answers)
  while Windows keeps its ordinary-port query that avoids a firewall prompt;
  OpenClaw management approval uses an explicit Linux confirmation dialog;
  Terminal hides the device-unlock control because the Linux port does not
  require a device unlock for Terminal; separate viewer windows support Linux
  title-bar double-click maximize/restore.
- **Reveal and vault on Linux:** revealing a saved value, showing an OpenClaw
  environment value or saved secret, creating a device invitation, and opening or changing the vault require
  the system password prompt through polkit. Before the system prompt, HQ shows
  its own text naming what is being approved and explaining that an
  administrator password is needed (polkit itself only names `/usr/bin/true`).
  HQ then runs `pkexec --disable-internal-agent /usr/bin/true` (or `/bin/true`)
  with fixed absolute paths, no shell and no user-supplied arguments. The stock
  `org.freedesktop.policykit.exec` action asks for administrator authentication
  (on most desktops, the logged-in user's own password when that user is an
  administrator). Only a clean exit approves; a cancel (126), not authorised,
  missing agent or polkit binary (127/ENOENT), timeout, signal or any other exit
  refuses. Exit 127 reports that polkit or its authentication agent may be
  missing or that the password was not accepted. A polkit rule that
  pre-authorises that action (for example passwordless admin policy) can approve
  without a prompt, just like passwordless `sudo`. Other Linux approvals keep
  their explicit confirmation dialog, which is never accepted for reveal or
  vault. **NixOS is unsupported for reveal and vault:** it has no
  `/usr/bin/pkexec` or `/bin/pkexec`; those actions fail closed there.
- **Wayland / X11:** Electron works under Wayland and X11. If a compositor or
  GPU driver behaves badly, launch with `--ozone-platform=x11`.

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

Run from `v2/`:

```sh
npm run typecheck
npm test
npm run test:design-rules
npm run package:linux
python3 ../.github/scripts/leak_check.py
```

The installer can be exercised in a temporary HOME (see
`tests/linux-port.test.ts`): `--uninstall` removes the app, launcher, icons and
desktop entry while keeping `~/.config/HQ Bot`, `--uninstall --purge`
also removes that folder, rerunning the installed `install.sh` (also via a
symlink or trailing slash) keeps the app, and a failed update restores the old
app. `tests/linux-approval.test.ts` covers polkit approve, cancel (126), not
authorised (127), missing binary and timeout without opening a real prompt.

## Repository layout

- `v2/` — Electron desktop app (the Linux port target)
- `v2/packaging/linux/` — desktop entry, PNG icons, user install/uninstall script
- `v2/scripts/package-linux.mjs` — Linux packager
- `v2/electron/linuxKeyring.ts` — Linux keyring backend selection
- `windows/`, `App/`, `HermesKit/` — official native sources retained untouched
