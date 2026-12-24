#!/usr/bin/env bash
# Install an unpacked Linux build into the current user's XDG directories.
# No root access is needed. Run again to update, or pass --uninstall.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ $# -gt 0 && "$1" == "--uninstall" ]]; then
  rm -rf "${XDG_DATA_HOME:-$HOME/.local/share}/hq-bot"
  rm -rf "${XDG_CONFIG_HOME:-$HOME/.config}/HQ Bot"
  rm -f "${HOME}/.local/bin/hq-bot"
  rm -f "${XDG_DATA_HOME:-$HOME/.local/share}/applications/hq-bot.desktop"
  rm -f "${XDG_DATA_HOME:-$HOME/.local/share}/applications/com.hqbot.linux.desktop"
  rm -f "${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/512x512/apps/hq-bot.png"
  for size in 256x256 128x128 64x64 32x32; do
    rm -f "${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/${size}/apps/hq-bot.png"
  done
  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "${XDG_DATA_HOME:-$HOME/.local/share}/applications" >/dev/null 2>&1 || true
  fi
  printf 'Removed HQ Bot from the user installation.\n'
  exit 0
fi

if [[ $# -gt 0 ]]; then
  ROOT="$(cd "$1" && pwd)"
elif [[ -x "$HERE/hq-bot" ]]; then
  ROOT="$HERE"
else
  ROOT="$(cd "$HERE/../.." && pwd)/release/HQ Bot-linux-x64"
fi

if [[ ! -x "$ROOT/hq-bot" ]]; then
  printf 'No Linux build found at %s\n' "$ROOT" >&2
  printf 'Build it first with: cd v2 && npm run install:linux\n' >&2
  exit 1
fi

DATA_ROOT="${XDG_DATA_HOME:-$HOME/.local/share}"
DEST="$DATA_ROOT/hq-bot"
BIN="$HOME/.local/bin"
APPS="$DATA_ROOT/applications"
ICONS="$DATA_ROOT/icons/hicolor"
mkdir -p "$BIN" "$APPS" "$ICONS/512x512/apps" "$ICONS/256x256/apps" "$ICONS/128x128/apps" "$ICONS/64x64/apps" "$ICONS/32x32/apps"

rm -rf "$DEST"
mkdir -p "$DEST"
cp -a "$ROOT/." "$DEST/"
ln -sfn "$DEST/hq-bot" "$BIN/hq-bot"

ICON_ROOT="$ROOT/share/icons/hicolor"
if [[ -d "$ICON_ROOT" ]]; then
  for size in 512x512 256x256 128x128 64x64 32x32; do
    mkdir -p "$ICONS/$size/apps"
    if [[ -f "$ICON_ROOT/$size/apps/hq-bot.png" ]]; then
      cp "$ICON_ROOT/$size/apps/hq-bot.png" "$ICONS/$size/apps/hq-bot.png"
    fi
  done
else
  REPO_ROOT="$(cd "$HERE/../.." && pwd)"
  cp "$REPO_ROOT/packaging/linux/icons/hq-bot.png" "$ICONS/512x512/apps/hq-bot.png"
  for size in 256x256 128x128 64x64 32x32; do
    cp "$REPO_ROOT/packaging/linux/icons/$size/hq-bot.png" "$ICONS/$size/apps/hq-bot.png"
  done
fi

DESKTOP_SRC="$ROOT/hq-bot.desktop"
[[ -f "$DESKTOP_SRC" ]] || DESKTOP_SRC="$(cd "$HERE/.." && pwd)/hq-bot.desktop"
cp "$DESKTOP_SRC" "$APPS/com.hqbot.linux.desktop"
sed -i -e "s|^Exec=.*|Exec=${BIN}/hq-bot %U|" -e "s|^TryExec=.*|TryExec=${BIN}/hq-bot|" "$APPS/com.hqbot.linux.desktop"
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$APPS" >/dev/null 2>&1 || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -f -t "$ICONS" >/dev/null 2>&1 || true
fi

printf 'Installed HQ Bot to %s\n' "$DEST"
printf 'Run hq-bot or launch HQ Bot from your application launcher.\n'
