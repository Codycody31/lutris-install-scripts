#!/usr/bin/env bash

set -uo pipefail

slug="falcon-bms"
media_dir=""
year=""
mark_db=0
defer_db=0
dry_run=0

usage() {
  cat <<USAGE
Usage: $(basename "$0") [options]

Options:
  --slug SLUG       Lutris game slug. Default: falcon-bms.
  --media-dir DIR   Directory containing banner.jpg, cover.jpg, and icon.png.
  --year YEAR       Release year to write to Lutris' local database with --mark-db.
  --mark-db         Mark the game as having local art in Lutris' local database.
  --defer-db        Retry database updates in the background for new installs.
  --dry-run         Print intended actions without writing.
  -h, --help        Show this help.
USAGE
}

log() {
  printf '[lutris-media] %s\n' "$*" >&2
}

install_media_file() {
  local src="$1"
  local dst="$2"
  local label="$3"

  if [ ! -f "$src" ]; then
    log "ERROR: missing local $label: $src"
    return 1
  fi

  log "Installing local $label to $dst"
  if [ "$dry_run" -eq 1 ]; then
    return 0
  fi

  mkdir -p "$(dirname "$dst")" || return 1
  cp -f "$src" "$dst"
}

update_db_once() {
  local db_path="${XDG_DATA_HOME:-$HOME/.local/share}/lutris/pga.db"

  [ -f "$db_path" ] || return 1
  python3 - "$db_path" "$slug" "$year" <<'PY'
import sqlite3
import sys

db_path, slug, year = sys.argv[1], sys.argv[2], sys.argv[3]
conn = sqlite3.connect(db_path)
try:
    fields = ["has_custom_banner = 1", "has_custom_icon = 1", "has_custom_coverart_big = 1"]
    params = []
    if year:
        fields.append("year = ?")
        params.append(int(year))
    params.append(slug)
    cur = conn.execute(f"UPDATE games SET {', '.join(fields)} WHERE slug = ?", params)
    conn.commit()
    raise SystemExit(0 if cur.rowcount else 1)
finally:
    conn.close()
PY
}

update_db_with_retries() {
  local attempts=30
  local delay=1

  while [ "$attempts" -gt 0 ]; do
    if update_db_once; then
      log "Updated Lutris database metadata for $slug"
      return 0
    fi
    attempts=$((attempts - 1))
    sleep "$delay"
  done

  log "Lutris database entry for $slug was not available yet; media files are still installed."
  return 0
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --slug)
      slug="${2:-}"
      shift 2
      ;;
    --media-dir)
      media_dir="${2:-}"
      shift 2
      ;;
    --year)
      year="${2:-}"
      shift 2
      ;;
    --mark-db)
      mark_db=1
      shift
      ;;
    --defer-db)
      defer_db=1
      shift
      ;;
    --dry-run)
      dry_run=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
done

[ -n "$slug" ] || {
  usage >&2
  exit 2
}

if [ -z "$media_dir" ]; then
  script_dir="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
  media_dir="$(CDPATH= cd -- "$script_dir/../media" 2>/dev/null && pwd || true)"
fi

[ -n "$media_dir" ] || {
  log "ERROR: no media directory found."
  exit 1
}

data_home="${XDG_DATA_HOME:-$HOME/.local/share}"
banner_dst="$data_home/lutris/banners/$slug.jpg"
cover_dst="$data_home/lutris/coverart/$slug.jpg"
icon_dst="$data_home/icons/hicolor/128x128/apps/lutris_$slug.png"

install_media_file "$media_dir/banner.jpg" "$banner_dst" "banner" || exit 1
install_media_file "$media_dir/cover.jpg" "$cover_dst" "cover art" || exit 1
install_media_file "$media_dir/icon.png" "$icon_dst" "icon" || exit 1

if [ "$mark_db" -eq 1 ]; then
  if [ "$dry_run" -eq 1 ]; then
    log "Dry run: would update Lutris database metadata for $slug"
  elif [ "$defer_db" -eq 1 ]; then
    (update_db_with_retries) >/dev/null 2>&1 &
    log "Queued deferred Lutris database metadata update for $slug"
  elif ! update_db_once; then
    log "Lutris database entry for $slug was not found; media files are still installed."
  else
    log "Updated Lutris database metadata for $slug"
  fi
fi
