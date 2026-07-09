#!/usr/bin/env bash
#
# Run Falcon BMS in VR through Steam and Proton.
#
# Plain Wine has no OpenXR loader, so the Lutris entry cannot do VR. Proton
# ships wineopenxr, which bridges the Windows OpenXR calls BMS makes to the
# Linux runtime (SteamVR or WiVRn). That makes Steam the launcher for VR:
#
#   1. Steam -> Games -> Add a Non-Steam Game -> Browse... and pick
#      <prefix>/drive_c/Falcon BMS 4.38/Launcher/FalconBMS_Alternative_Launcher.exe
#   2. Shortcut properties -> Compatibility -> force Proton Experimental.
#   3. Launch the shortcut once from Steam, then quit it. Steam creates a
#      fresh prefix under steamapps/compatdata. The launcher misbehaves in
#      that prefix because it lacks dotnet48; the launch only needs to
#      create the compatdata directory.
#   4. Run this script with the Lutris prefix path:
#
#        scripts/vr-steam.sh --gamedir /path/to/falcon-bms
#
#      It replaces the fresh prefix with a symlink to the Lutris prefix, so
#      Steam launches reuse dotnet48, the winetricks components, and the
#      registry fixes from install.sh. It also installs the Steam artwork
#      from ../media (portrait grid, wide capsule, hero, logo).
#   5. Start your streamer (ALVR needs SteamVR running; WiVRn stands alone),
#      launch the shortcut from Steam, and enable the VR toggle in the
#      launcher.
#
# Keep BMS in windowed mode. Fullscreen and borderless hit the known
# "fullscreen in VR" bug and the headset stays black.
#
# To skip this script entirely, set the shortcut launch options to
#
#   STEAM_COMPAT_DATA_PATH=/path/to/falcon-bms %command%
#
# install.sh already created the pfx bridge that makes the Lutris prefix
# Proton-compatible. Both routes end at the same prefix; the symlink keeps
# the shortcut working when launch options get reset.
#
# The Lutris entry keeps working for flat-screen play either way.

set -euo pipefail

compatdata="$HOME/.local/share/Steam/steamapps/compatdata"
gamedir=""

usage() {
  cat <<USAGE
Usage: $(basename "$0") --gamedir PATH [--compatdata PATH]

Options:
  --gamedir PATH     Wine prefix / Lutris game directory for Falcon BMS.
  --compatdata PATH  Steam compatdata directory when Steam lives outside
                     ~/.local/share/Steam.
USAGE
}

while [ $# -gt 0 ]; do
  case "$1" in
    --gamedir) gamedir="${2:-}"; shift 2 ;;
    --compatdata) compatdata="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

if [ -z "$gamedir" ] || [ ! -d "$gamedir/drive_c" ]; then
  echo "ERROR: --gamedir must point at the Falcon BMS Wine prefix." >&2
  exit 2
fi

newest=$(ls -td "$compatdata"/*/ 2>/dev/null | head -1)
if [ -z "$newest" ]; then
  echo "ERROR: no prefixes under $compatdata. Launch the shortcut once first." >&2
  exit 1
fi
appid=$(basename "$newest")

# Non-Steam shortcuts get appids above 2^31. Refuse anything below that so a
# real Steam game's prefix never gets replaced.
if ! [[ "$appid" =~ ^[0-9]+$ ]] || (( appid < 2147483648 )); then
  echo "ERROR: newest compatdata entry ($appid) is not a non-Steam shortcut." >&2
  echo "Launch the BMS shortcut from Steam, quit it, and rerun this script." >&2
  exit 1
fi

# Only touch a prefix Steam just created.
if (( $(date +%s) - $(stat -c %Y "$newest") > 3600 )); then
  echo "ERROR: newest shortcut prefix ($appid) is older than an hour." >&2
  echo "Launch the BMS shortcut from Steam, quit it, and rerun this script." >&2
  exit 1
fi

echo "Linking ${newest}pfx -> $gamedir"
rm -rf "${newest}pfx"
ln -s "$gamedir" "${newest}pfx"

media_dir="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../media" 2>/dev/null && pwd || true)"
if [ -n "$media_dir" ] && [ -f "$media_dir/steam/wide.jpg" ]; then
  for cfg in "$HOME/.local/share/Steam/userdata"/*/config; do
    [ -d "$cfg" ] || continue
    mkdir -p "$cfg/grid"
    cp -f "$media_dir/cover.jpg" "$cfg/grid/${appid}p.jpg"
    cp -f "$media_dir/steam/wide.jpg" "$cfg/grid/${appid}.jpg"
    cp -f "$media_dir/steam/hero.jpg" "$cfg/grid/${appid}_hero.jpg"
    cp -f "$media_dir/steam/logo.png" "$cfg/grid/${appid}_logo.png"
    echo "Installed Steam artwork into $cfg/grid"
  done
fi

echo "Done. Launch Falcon BMS from Steam with your VR streamer running."
