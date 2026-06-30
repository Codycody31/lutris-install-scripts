#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: install.sh --archive /path/to/Defender-Patrol.zip --gamedir /path/to/prefix
USAGE
}

die() {
  local code="$1"
  shift
  printf 'Error: %s\n' "$*" >&2
  exit "$code"
}

archive=
gamedir=

while [ "$#" -gt 0 ]; do
  case "$1" in
    --archive)
      [ "$#" -ge 2 ] || die 10 "--archive requires a path"
      archive="$2"
      shift 2
      ;;
    --gamedir)
      [ "$#" -ge 2 ] || die 10 "--gamedir requires a path"
      gamedir="$2"
      shift 2
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      die 10 "unknown argument: $1"
      ;;
  esac
done

[ -n "$archive" ] || die 10 "--archive is required"
[ -n "$gamedir" ] || die 10 "--gamedir is required"
[ -f "$archive" ] || die 10 "archive not found: $archive"
command -v unzip >/dev/null 2>&1 || die 10 "unzip is required"

target="$gamedir/drive_c/Defender Patrol"
exe="$target/Defender Patrol.exe"

if [ -f "$exe" ]; then
  printf 'Defender Patrol is already installed at %s\n' "$target"
  exit 0
fi

if [ -e "$target" ]; then
  die 14 "refusing to overwrite existing directory without Defender Patrol.exe: $target"
fi

tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/defender-patrol.XXXXXX")"
cleanup() {
  rm -rf "$tmpdir"
}
trap cleanup EXIT

if ! unzip -q "$archive" -d "$tmpdir"; then
  die 11 "failed to extract archive: $archive"
fi

source_exe="$(find "$tmpdir" -type f -name 'Defender Patrol.exe' -print -quit)"
[ -n "$source_exe" ] || die 12 "Defender Patrol.exe was not found in the archive"

source_dir="$(dirname "$source_exe")"
[ -d "$source_dir/Defender Patrol_Data" ] || die 12 "Defender Patrol_Data was not found next to Defender Patrol.exe"

mkdir -p "$gamedir/drive_c"
mv "$source_dir" "$target"

printf 'Installed Defender Patrol to %s\n' "$target"
