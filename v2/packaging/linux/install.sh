#!/usr/bin/env bash
# Install an unpacked Linux build into the current user's XDG directories.
# No root access is needed. Run again to update, or pass --uninstall.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  cat <<'EOF'
Usage:
  install.sh [PATH]            Install the unpacked Linux build (default: this build or release/HQ Bot-linux-x64)
  install.sh --uninstall       Remove the app, launcher, desktop entry and icons; keep ~/.config/HQ Bot
  install.sh --uninstall --purge
                               Also delete ~/.config/HQ Bot (saved gateways and drafts)
  install.sh --help            Show this help
EOF
}

action="install"
purge=0
root_arg=""
for arg in "$@"; do
  case "$arg" in
    --uninstall) action="uninstall" ;;
    --purge) purge=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) printf 'Unknown option: %s\n' "$arg" >&2; usage >&2; exit 2 ;;
    *)
      if [[ -n "$root_arg" ]]; then
        printf 'Only one build path can be installed at a time.\n' >&2
        exit 2
      fi
      root_arg="$arg"
      ;;
  esac
done

if [[ "$purge" -eq 1 && "$action" != "uninstall" ]]; then
  printf '%s\n' '--purge is only valid together with --uninstall.' >&2
  exit 2
fi

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/HQ Bot"

if [[ "$action" == "uninstall" ]]; then
  rm -rf "${XDG_DATA_HOME:-$HOME/.local/share}/hq-bot"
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
  if [[ "$purge" -eq 1 ]]; then
    rm -rf "$CONFIG_DIR"
    printf 'Removed HQ Bot from the user installation and deleted %s.\n' "$CONFIG_DIR"
  else
    printf 'Removed HQ Bot from the user installation.\n'
    if [[ -d "$CONFIG_DIR" ]]; then
      printf 'Kept your data in %s (saved gateways and drafts).\n' "$CONFIG_DIR"
      printf 'Run install.sh --uninstall --purge to delete it too.\n'
    fi
  fi
  exit 0
fi

if [[ -n "$root_arg" ]]; then
  ROOT="$(cd "$root_arg" && pwd)"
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

# The packaged tree includes this script, so a later run can use the installed
# copy as both source and destination. Copy aside first, then replace.
same_tree=0
if [[ -d "$DEST" && "$ROOT" -ef "$DEST" ]]; then
  same_tree=1
fi
if [[ "$same_tree" -eq 0 ]]; then
  STAGE="$(mktemp -d "$DATA_ROOT/hq-bot.install.XXXXXX")"
  cleanup_stage() { rm -rf "$STAGE"; }
  trap cleanup_stage EXIT
  cp -a "$ROOT/." "$STAGE/"
  rm -rf "$DEST"
  mv "$STAGE" "$DEST"
  trap - EXIT
fi
ln -sfn "$DEST/hq-bot" "$BIN/hq-bot"

ICON_ROOT="$DEST/share/icons/hicolor"
if [[ ! -d "$ICON_ROOT" ]]; then
  ICON_ROOT="$ROOT/share/icons/hicolor"
fi
if [[ -d "$ICON_ROOT" ]]; then
  for size in 512x512 256x256 128x128 64x64 32x32; do
    mkdir -p "$ICONS/$size/apps"
    if [[ -f "$ICON_ROOT/$size/apps/hq-bot.png" ]]; then
      cp "$ICON_ROOT/$size/apps/hq-bot.png" "$ICONS/$size/apps/hq-bot.png"
    fi
  done
elif [[ -f "$HERE/icons/hq-bot.png" ]]; then
  cp "$HERE/icons/hq-bot.png" "$ICONS/512x512/apps/hq-bot.png"
  for size in 256x256 128x128 64x64 32x32; do
    cp "$HERE/icons/$size/hq-bot.png" "$ICONS/$size/apps/hq-bot.png"
  done
elif [[ ! -f "$ICONS/512x512/apps/hq-bot.png" ]]; then
  printf 'No HQ Bot icons found for this build.\n' >&2
  exit 1
fi

DESKTOP_SRC="$DEST/hq-bot.desktop"
[[ -f "$DESKTOP_SRC" ]] || DESKTOP_SRC="$ROOT/hq-bot.desktop"
[[ -f "$DESKTOP_SRC" ]] || DESKTOP_SRC="$(cd "$HERE/.." && pwd)/hq-bot.desktop"
desktop_tmp="$(mktemp "$APPS/com.hqbot.linux.desktop.XXXXXX")"
while IFS= read -r line || [[ -n "$line" ]]; do
  case "$line" in
    Exec=*) printf 'Exec=%s/hq-bot %%U\n' "$BIN" ;;
    TryExec=*) printf 'TryExec=%s/hq-bot\n' "$BIN" ;;
    *) printf '%s\n' "$line" ;;
  esac
done < "$DESKTOP_SRC" > "$desktop_tmp"
mv "$desktop_tmp" "$APPS/com.hqbot.linux.desktop"
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$APPS" >/dev/null 2>&1 || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -f -t "$ICONS" >/dev/null 2>&1 || true
fi

printf 'Installed HQ Bot to %s\n' "$DEST"
printf 'Run hq-bot or launch HQ Bot from your application launcher.\n'
