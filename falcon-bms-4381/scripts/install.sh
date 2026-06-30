#!/usr/bin/env bash

set -uo pipefail

BMS_BASE_DIR="Falcon BMS 4.38"
BMS_EXE="Falcon BMS_4.38.1_Full_Setup.exe"
BMS_NSISBIN="Falcon BMS_4.38.1_Full_Setup.nsisbin"
BMS_EXE_SHA256="4d616f0020b9cc9d86a13d01bf6641cbc2f6effc9a21ea11563e7b7b78a3bad1"
BMS_NSISBIN_SHA256="941c3c29ac06e8e168a598c496cfc8087c91be549895ad2379c5cf0252f1ee3c"
DEFAULT_TORRENT_URL="https://cdn.falcon-bms.com/web/torrent/Falcon-BMS_4.38.1_Full_Setup.torrent"
BMS_REG_KEY='HKLM\Software\Benchmark Sims\Falcon BMS 4.38'
BMS_REG_KEY_WOW='HKLM\Software\Wow6432Node\Benchmark Sims\Falcon BMS 4.38'

EXIT_NO_FALCON=10
EXIT_NO_PAYLOAD=11
EXIT_BAD_HASH=12
EXIT_INSTALL_FAILED=13
EXIT_EXISTS=14

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)"

gamedir="${GAMEDIR:-}"
cache="${CACHE:-}"
winebin="${WINEBIN:-}"
torrent_source="$DEFAULT_TORRENT_URL"
dry_run=0
detect_only=0
install_16k="${FALCON_BMS_INSTALL_16K:-auto}"
LOG_FILE=""

usage() {
  cat <<USAGE
Usage: $(basename "$0") [options]

Options:
  --gamedir PATH    Wine prefix / Lutris game directory.
  --cache PATH      Cache directory for downloads.
  --winebin PATH    Wine binary to use for registry writes and install. When
                    provided, this path is used instead of system wine.
  --torrent PATH    Torrent file or URL for the Falcon BMS setup payload.
  --install-16k MODE
                    16K texture mode: auto, yes, or no.
                    "yes" passes /16k, "no" passes /no16k, "auto" leaves the
                    choice to the upstream installer.
  --with-16k        Shortcut for --install-16k yes.
  --without-16k     Shortcut for --install-16k no.
  --dry-run         Detect inputs and print intended actions without writing.
  --detect-only     Print the detected Falcon 4.0 directory and exit.
  -h, --help        Show this help.
USAGE
}

log() {
  local msg="$*"
  printf '[falcon-bms-4381] %s\n' "$msg" >&2
  if [ -n "$LOG_FILE" ]; then
    printf '[falcon-bms-4381] %s\n' "$msg" >> "$LOG_FILE"
  fi
}

die() {
  local code="$1"
  shift
  log "ERROR: $*"
  exit "$code"
}

normalize_16k_mode() {
  local value="$1"

  case "$(printf '%s' "$value" | tr '[:upper:]' '[:lower:]')" in
    auto|default|'')
      printf '%s\n' "auto"
      ;;
    yes|y|true|1|on|with|install)
      printf '%s\n' "yes"
      ;;
    no|n|false|0|off|without|skip)
      printf '%s\n' "no"
      ;;
    *)
      return 1
      ;;
  esac
}

clean_path() {
  local value="$1"
  value="${value%\"}"
  value="${value#\"}"
  value="${value%\'}"
  value="${value#\'}"
  value="${value/#\~/$HOME}"
  value="${value//\$HOME/$HOME}"
  printf '%s\n' "$value"
}

append_unique() {
  local -n _target="$1"
  local value="$2"
  local existing

  [ -n "$value" ] || return 0
  for existing in "${_target[@]:-}"; do
    [ "$existing" = "$value" ] && return 0
  done
  _target+=("$value")
}

split_colon_paths() {
  local raw="$1"
  local target_name="$2"
  local item

  IFS=':' read -r -a _split_items <<< "$raw"
  for item in "${_split_items[@]:-}"; do
    item="$(clean_path "$item")"
    [ -n "$item" ] && append_unique "$target_name" "$item"
  done
}

find_falcon_dir_under() {
  local root="$1"
  local maxdepth="${2:-5}"
  local exe
  local dir

  [ -d "$root" ] || return 1
  exe="$(find "$root" -maxdepth "$maxdepth" -type f -iname 'falcon4.exe' -print -quit 2>/dev/null)"
  [ -n "$exe" ] || return 1
  dir="$(dirname "$exe")"
  (cd "$dir" 2>/dev/null && pwd -P) || printf '%s\n' "$dir"
}

parse_vdf_paths() {
  local vdf="$1"
  local path

  [ -f "$vdf" ] || return 0
  while IFS= read -r path; do
    path="$(clean_path "${path//\\\\/\\}")"
    [ -n "$path" ] && printf '%s\n' "$path"
  done < <(sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)".*$/\1/p' "$vdf")
}

parse_manifest_installdir() {
  local manifest="$1"
  local installdir

  installdir="$(awk -F '"' '/"installdir"/ {print $4; exit}' "$manifest" 2>/dev/null)"
  if [ -n "$installdir" ]; then
    printf '%s\n' "$installdir"
  else
    printf '%s\n' "Falcon 4.0"
  fi
}

steam_roots() {
  local roots=()

  if [ -n "${FALCON_BMS_STEAM_ROOTS:-}" ]; then
    split_colon_paths "$FALCON_BMS_STEAM_ROOTS" roots
  else
    append_unique roots "$HOME/.local/share/Steam"
    append_unique roots "$HOME/.steam/steam"
    append_unique roots "$HOME/.steam/root"
    append_unique roots "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam"
  fi

  printf '%s\n' "${roots[@]:-}"
}

steam_libraries() {
  local libs=()
  local root
  local path
  local candidate

  while IFS= read -r root; do
    [ -d "$root" ] || continue
    append_unique libs "$root"
    for candidate in "$root/steamapps/libraryfolders.vdf" "$root/config/libraryfolders.vdf"; do
      while IFS= read -r path; do
        [ -d "$path" ] && append_unique libs "$path"
      done < <(parse_vdf_paths "$candidate")
    done
  done < <(steam_roots)

  if [ -z "${FALCON_BMS_STEAM_ROOTS:-}" ]; then
    for candidate in /run/media/"$USER"/*/SteamLibrary /media/"$USER"/*/SteamLibrary /mnt/*/SteamLibrary; do
      [ -d "$candidate" ] && append_unique libs "$candidate"
    done
  fi

  printf '%s\n' "${libs[@]:-}"
}

detect_steam_falcon4() {
  local lib
  local manifest
  local installdir
  local candidate
  local found

  while IFS= read -r lib; do
    manifest="$lib/steamapps/appmanifest_429530.acf"
    if [ -f "$manifest" ]; then
      installdir="$(parse_manifest_installdir "$manifest")"
      candidate="$lib/steamapps/common/$installdir"
      found="$(find_falcon_dir_under "$candidate" 2 2>/dev/null || true)"
      if [ -n "$found" ]; then
        printf '%s\n' "$found"
        return 0
      fi
    fi

    candidate="$lib/steamapps/common/Falcon 4.0"
    found="$(find_falcon_dir_under "$candidate" 2 2>/dev/null || true)"
    if [ -n "$found" ]; then
      printf '%s\n' "$found"
      return 0
    fi
  done < <(steam_libraries)

  return 1
}

lutris_roots() {
  local roots=()

  if [ -n "${FALCON_BMS_LUTRIS_ROOTS:-}" ]; then
    split_colon_paths "$FALCON_BMS_LUTRIS_ROOTS" roots
  else
    append_unique roots "$HOME/.local/share/lutris"
    append_unique roots "$HOME/.var/app/net.lutris.Lutris/data/lutris"
  fi

  printf '%s\n' "${roots[@]:-}"
}

detect_lutris_falcon4() {
  local root
  local cfg
  local raw
  local path
  local found

  while IFS= read -r root; do
    [ -d "$root" ] || continue

    if [ -d "$root/games" ]; then
      while IFS= read -r cfg; do
        grep -Eiq 'Falcon 4\.0|falcon4\.exe|429530' "$cfg" 2>/dev/null || continue
        while IFS= read -r raw; do
          path="$(clean_path "$raw")"
          found="$(find_falcon_dir_under "$path" 8 2>/dev/null || true)"
          if [ -n "$found" ]; then
            printf '%s\n' "$found"
            return 0
          fi
        done < <(sed -n 's/^[[:space:]]*prefix:[[:space:]]*\(.*\)$/\1/p; s/^[[:space:]]*path:[[:space:]]*\(.*\)$/\1/p' "$cfg")
      done < <(find "$root/games" -maxdepth 1 -type f -name '*.yml' -print 2>/dev/null)
    fi

    for path in "$root/prefixes" "$HOME/Games"; do
      found="$(find_falcon_dir_under "$path" 8 2>/dev/null || true)"
      if [ -n "$found" ]; then
        printf '%s\n' "$found"
        return 0
      fi
    done
  done < <(lutris_roots)

  return 1
}

win_path_to_unix() {
  local prefix="$1"
  local win_path="$2"
  local drive
  local rest
  local drive_link

  win_path="${win_path//\\\\/\\}"
  win_path="${win_path//\\//}"

  if [[ "$win_path" =~ ^[A-Za-z]: ]]; then
    drive="$(printf '%s' "${win_path:0:1}" | tr '[:upper:]' '[:lower:]')"
    rest="${win_path:2}"
    rest="${rest#\\}"
    rest="${rest//\\//}"

    if [ "$drive" = "c" ]; then
      printf '%s\n' "$prefix/drive_c/$rest"
      return 0
    fi

    drive_link="$prefix/dosdevices/$drive:"
    if [ -e "$drive_link" ]; then
      printf '%s\n' "$(readlink -f "$drive_link")/$rest"
      return 0
    fi
  fi

  if [[ "$win_path" = /* ]]; then
    printf '%s\n' "$win_path"
    return 0
  fi

  return 1
}

prefix_roots() {
  local roots=()
  local lib

  if [ -n "${FALCON_BMS_PREFIX_ROOTS:-}" ]; then
    split_colon_paths "$FALCON_BMS_PREFIX_ROOTS" roots
  else
    append_unique roots "$HOME/.wine"
    append_unique roots "$HOME/Games"
    append_unique roots "$HOME/.local/share/lutris/prefixes"
    append_unique roots "$HOME/.var/app/net.lutris.Lutris/data/lutris/prefixes"
    while IFS= read -r lib; do
      append_unique roots "$lib/steamapps/compatdata/429530/pfx"
    done < <(steam_libraries)
  fi

  printf '%s\n' "${roots[@]:-}"
}

detect_registry_falcon4() {
  local root
  local reg
  local prefix
  local base
  local unix_base
  local found

  while IFS= read -r root; do
    [ -e "$root" ] || continue
    while IFS= read -r reg; do
      grep -Eiq 'MicroProse.*Falcon.*4\.0|Falcon\\\\4\.0' "$reg" 2>/dev/null || continue
      prefix="$(dirname "$reg")"
      base="$(sed -n 's/^"baseDir"="\([^"]*\)".*$/\1/ip' "$reg" | head -n 1)"
      [ -n "$base" ] || continue
      unix_base="$(win_path_to_unix "$prefix" "$base" 2>/dev/null || true)"
      [ -n "$unix_base" ] || continue
      found="$(find_falcon_dir_under "$unix_base" 3 2>/dev/null || true)"
      if [ -n "$found" ]; then
        printf '%s\n' "$found"
        return 0
      fi
    done < <(find "$root" -maxdepth 4 -type f -name system.reg -print 2>/dev/null)
  done < <(prefix_roots)

  return 1
}

fallback_roots() {
  local roots=()

  if [ -n "${FALCON_BMS_SEARCH_ROOTS:-}" ]; then
    split_colon_paths "$FALCON_BMS_SEARCH_ROOTS" roots
  else
    append_unique roots "$HOME"
    append_unique roots "/run/media/$USER"
    append_unique roots "/media/$USER"
    append_unique roots "/mnt"
  fi

  printf '%s\n' "${roots[@]:-}"
}

detect_fallback_falcon4() {
  local root
  local exe

  while IFS= read -r root; do
    [ -d "$root" ] || continue
    exe="$(find "$root" -maxdepth 8 -type f -iname 'falcon4.exe' -print -quit 2>/dev/null)"
    if [ -n "$exe" ]; then
      dirname "$exe"
      return 0
    fi
  done < <(fallback_roots)

  return 1
}

detect_falcon4() {
  local detected

  detected="$(detect_steam_falcon4 2>/dev/null || true)"
  if [ -n "$detected" ]; then
    printf '%s\n' "$detected"
    return 0
  fi

  detected="$(detect_lutris_falcon4 2>/dev/null || true)"
  if [ -n "$detected" ]; then
    printf '%s\n' "$detected"
    return 0
  fi

  detected="$(detect_registry_falcon4 2>/dev/null || true)"
  if [ -n "$detected" ]; then
    printf '%s\n' "$detected"
    return 0
  fi

  detected="$(detect_fallback_falcon4 2>/dev/null || true)"
  if [ -n "$detected" ]; then
    printf '%s\n' "$detected"
    return 0
  fi

  return 1
}

xdg_download_dir() {
  local value

  if [ -n "${XDG_DOWNLOAD_DIR:-}" ]; then
    printf '%s\n' "$XDG_DOWNLOAD_DIR"
    return 0
  fi

  if [ -f "$HOME/.config/user-dirs.dirs" ]; then
    value="$(sed -n 's/^XDG_DOWNLOAD_DIR="\([^"]*\)".*$/\1/p' "$HOME/.config/user-dirs.dirs" | head -n 1)"
    value="${value//\$HOME/$HOME}"
    [ -n "$value" ] && printf '%s\n' "$value"
  fi
}

payload_roots() {
  local roots=()
  local downloads

  if [ -n "${FALCON_BMS_PAYLOAD_ROOTS:-}" ]; then
    split_colon_paths "$FALCON_BMS_PAYLOAD_ROOTS" roots
  else
    append_unique roots "$REPO_DIR"
    append_unique roots "$SCRIPT_DIR"
    append_unique roots "$HOME/Downloads"
    downloads="$(xdg_download_dir 2>/dev/null || true)"
    [ -n "$downloads" ] && append_unique roots "$downloads"
    [ -n "$cache" ] && append_unique roots "$cache"
  fi

  printf '%s\n' "${roots[@]:-}"
}

find_payload_dir() {
  local root
  local exe
  local dir

  while IFS= read -r root; do
    [ -d "$root" ] || continue
    while IFS= read -r exe; do
      dir="$(dirname "$exe")"
      if [ -f "$dir/$BMS_NSISBIN" ]; then
        printf '%s\n' "$dir"
        return 0
      fi
    done < <(find "$root" -maxdepth 4 -type f -name "$BMS_EXE" -print 2>/dev/null)
  done < <(payload_roots)

  return 1
}

download_payload() {
  local download_dir="$cache/bms-4.38.1"

  if ! command -v aria2c >/dev/null 2>&1; then
    return "$EXIT_NO_PAYLOAD"
  fi

  mkdir -p "$download_dir" || return "$EXIT_NO_PAYLOAD"
  log "Downloading Falcon BMS setup payload with aria2c."
  log "Torrent source: $torrent_source"
  if ! aria2c --continue=true --seed-time=0 --dir="$download_dir" "$torrent_source" >> "$LOG_FILE" 2>&1; then
    return "$EXIT_NO_PAYLOAD"
  fi

  FALCON_BMS_PAYLOAD_ROOTS="$download_dir" find_payload_dir
}

locate_or_download_payload() {
  local payload_dir

  payload_dir="$(find_payload_dir 2>/dev/null || true)"
  if [ -n "$payload_dir" ]; then
    printf '%s\n' "$payload_dir"
    return 0
  fi

  payload_dir="$(download_payload 2>/dev/null || true)"
  if [ -n "$payload_dir" ]; then
    printf '%s\n' "$payload_dir"
    return 0
  fi

  return "$EXIT_NO_PAYLOAD"
}

verify_hash() {
  local file="$1"
  local expected="$2"
  local actual

  actual="$(sha256sum "$file" | awk '{print $1}')"
  [ "$actual" = "$expected" ]
}

verify_payload() {
  local payload_dir="$1"

  log "Verifying Falcon BMS installer hashes."
  verify_hash "$payload_dir/$BMS_EXE" "$BMS_EXE_SHA256" || return "$EXIT_BAD_HASH"
  verify_hash "$payload_dir/$BMS_NSISBIN" "$BMS_NSISBIN_SHA256" || return "$EXIT_BAD_HASH"
}

is_uint() {
  case "${1:-}" in
    ''|*[!0-9]*)
      return 1
      ;;
    *)
      return 0
      ;;
  esac
}

preflight_host_checks() {
  local mapcount
  local filelimit

  log "Checking host settings known to affect Falcon BMS on Linux."

  if [ -r /proc/sys/vm/max_map_count ]; then
    mapcount="$(cat /proc/sys/vm/max_map_count 2>/dev/null || true)"
    if is_uint "$mapcount" && [ "$mapcount" -lt 16777216 ]; then
      log "WARNING: vm.max_map_count is $mapcount; BenchmarkSims helper recommends at least 16777216. If BMS crashes, run: sudo sysctl -w vm.max_map_count=16777216"
    fi
  fi

  filelimit="$(ulimit -Hn 2>/dev/null || true)"
  if [ "$filelimit" != "unlimited" ] && is_uint "$filelimit" && [ "$filelimit" -lt 524288 ]; then
    log "WARNING: hard open file descriptor limit is $filelimit; BenchmarkSims helper recommends at least 524288."
  fi

  if [ -r /proc/cpuinfo ] && ! grep -m1 -Eq '(^|[[:space:]])avx([[:space:]]|$)' /proc/cpuinfo 2>/dev/null; then
    log "WARNING: CPU AVX support was not detected. Falcon BMS 4.x requires AVX-capable hardware."
  fi
}

resolve_winebin() {
  if [ -n "$winebin" ]; then
    if [ -x "$winebin" ]; then
      printf '%s\n' "$winebin"
      return 0
    fi
    log "Provided Wine binary is not executable: $winebin"
    return 1
  fi

  local system_wine
  system_wine="$(command -v wine 2>/dev/null || true)"
  if [ -n "$system_wine" ]; then
    printf '%s\n' "$system_wine"
    return 0
  fi

  return 1
}

ensure_prefix() {
  local resolved_wine="$1"

  mkdir -p "$gamedir" || return 1
  if [ ! -d "$gamedir/drive_c" ]; then
    log "Creating Wine prefix at $gamedir."
    WINEPREFIX="$gamedir" WINEDEBUG="${WINEDEBUG:--all}" "$resolved_wine" wineboot -u >> "$LOG_FILE" 2>&1 || return 1
  fi
  mkdir -p "$gamedir/drive_c" || return 1
}

ensure_proton_prefix_bridge() {
  if [ ! -d "$gamedir/drive_c" ]; then
    return 0
  fi

  if [ -e "$gamedir/pfx" ]; then
    if [ ! -L "$gamedir/pfx" ]; then
      log "WARNING: $gamedir/pfx exists and is not a symlink; leaving it unchanged."
    fi
    return 0
  fi

  log "Creating Proton-compatible pfx bridge at $gamedir/pfx."
  (cd "$gamedir" && ln -s . pfx) >> "$LOG_FILE" 2>&1
}

copy_falcon4() {
  local source="$1"
  local dest="$gamedir/drive_c/Falcon 4.0"

  if [ -f "$dest/falcon4.exe" ] || [ -f "$dest/Falcon4.exe" ]; then
    log "Falcon 4.0 copy already exists at $dest."
    return 0
  fi

  if [ -e "$dest" ]; then
    log "Falcon 4.0 destination exists but no falcon4.exe was found: $dest"
    return 1
  fi

  log "Copying Falcon 4.0 from $source to $dest."
  mkdir -p "$(dirname "$dest")" || return 1
  if command -v rsync >/dev/null 2>&1; then
    rsync -a "$source"/ "$dest"/ >> "$LOG_FILE" 2>&1
  else
    cp -a "$source" "$dest" >> "$LOG_FILE" 2>&1
  fi
}

reg_add() {
  local resolved_wine="$1"
  shift
  WINEPREFIX="$gamedir" WINEDEBUG="${WINEDEBUG:--all}" "$resolved_wine" reg add "$@" /f >> "$LOG_FILE" 2>&1
}

reg_query_sz() {
  local resolved_wine="$1"
  local key="$2"
  local name="$3"

  WINEPREFIX="$gamedir" WINEDEBUG="${WINEDEBUG:--all}" "$resolved_wine" reg query "$key" /v "$name" 2>> "$LOG_FILE" \
    | sed -n 's/^[[:space:]]*[^[:space:]][^[:space:]]*[[:space:]]*REG_SZ[[:space:]]*//p' \
    | head -n 1 \
    | tr -d '\r' || true
}

mirror_bms_registry() {
  local resolved_wine="$1"
  local name
  local native_value
  local wow_value

  log "Mirroring Falcon BMS registry keys between native and Wow6432Node views."
  for name in baseDir curPatch curTheater curUpdate Key; do
    native_value="$(reg_query_sz "$resolved_wine" "$BMS_REG_KEY" "$name")"
    wow_value="$(reg_query_sz "$resolved_wine" "$BMS_REG_KEY_WOW" "$name")"

    if [ -n "$native_value" ] && [ -z "$wow_value" ]; then
      reg_add "$resolved_wine" "$BMS_REG_KEY_WOW" /v "$name" /t REG_SZ /d "$native_value" || log "WARNING: Unable to mirror $name into Wow6432Node registry view."
    elif [ -z "$native_value" ] && [ -n "$wow_value" ]; then
      reg_add "$resolved_wine" "$BMS_REG_KEY" /v "$name" /t REG_SZ /d "$wow_value" || log "WARNING: Unable to mirror $name into native registry view."
    fi
  done
}

write_falcon4_registry() {
  local resolved_wine="$1"
  local key
  local mpr_key
  local base='C:\Falcon 4.0'

  log "Writing Falcon 4.0 registry keys for the BMS installer."
  for key in 'HKLM\Software\MicroProse\Falcon\4.0' 'HKLM\Software\Wow6432Node\MicroProse\Falcon\4.0'; do
    reg_add "$resolved_wine" "$key" /v baseDir /t REG_SZ /d "$base" || return 1
    reg_add "$resolved_wine" "$key" /v misctexDir /t REG_SZ /d "$base\\terrdata\\misctex" || return 1
    reg_add "$resolved_wine" "$key" /v objectDir /t REG_SZ /d "$base\\terrdata\\objects" || return 1
    reg_add "$resolved_wine" "$key" /v theaterDir /t REG_SZ /d "$base\\terrdata\\korea" || return 1
    reg_add "$resolved_wine" "$key" /v movieDir /t REG_SZ /d "$base" || return 1
  done

  for mpr_key in 'HKLM\Software\MicroProse\Falcon\4.0\MPR' 'HKLM\Software\Wow6432Node\MicroProse\Falcon\4.0\MPR'; do
    reg_add "$resolved_wine" "$mpr_key" /v MPRDetect3Dx /t REG_DWORD /d 1 || return 1
    reg_add "$resolved_wine" "$mpr_key" /v MPRDetectCPU /t REG_DWORD /d 1 || return 1
    reg_add "$resolved_wine" "$mpr_key" /v MPRDetectMMX /t REG_DWORD /d 1 || return 1
    reg_add "$resolved_wine" "$mpr_key" /v MPRDetectXMM /t REG_DWORD /d 1 || return 1
  done
}

write_launcher_ui_registry() {
  local resolved_wine="$1"

  log "Writing Falcon BMS Wine registry fixes."
  reg_add "$resolved_wine" 'HKCU\Software\Microsoft\Avalon.Graphics' /v DisableHWAcceleration /t REG_DWORD /d 1 || return 1
  reg_add "$resolved_wine" 'HKCU\Control Panel\Desktop' /v LogPixels /t REG_DWORD /d 96 || return 1
  reg_add "$resolved_wine" 'HKCU\Software\Wine\FileOpenAssociations' /v Enable /t REG_SZ /d N || return 1
}

run_bms_installer() {
  local resolved_wine="$1"
  local payload_dir="$2"
  local launcher="$gamedir/drive_c/$BMS_BASE_DIR/Launcher/FalconBMS_Alternative_Launcher.exe"
  local installer_args=("/S" "/noshort")

  case "$install_16k" in
    yes)
      installer_args+=("/16k")
      log "Falcon BMS installer 16K texture mode: yes."
      ;;
    no)
      installer_args+=("/no16k")
      log "Falcon BMS installer 16K texture mode: no. Passing /no16k; support depends on the upstream installer."
      ;;
    *)
      log "Falcon BMS installer 16K texture mode: auto."
      ;;
  esac

  log "Running Falcon BMS installer silently."
  (
    cd "$payload_dir" || exit 1
    WINEPREFIX="$gamedir" WINEDEBUG="${WINEDEBUG:--all}" "$resolved_wine" "$payload_dir/$BMS_EXE" "${installer_args[@]}"
  ) >> "$LOG_FILE" 2>&1 || return 1

  if [ ! -f "$launcher" ]; then
    log "Expected launcher was not created: $launcher"
    return 1
  fi
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --gamedir)
      gamedir="${2:-}"
      shift 2
      ;;
    --cache)
      cache="${2:-}"
      shift 2
      ;;
    --winebin)
      winebin="${2:-}"
      shift 2
      ;;
    --torrent)
      torrent_source="${2:-}"
      shift 2
      ;;
    --install-16k)
      install_16k="${2:-}"
      shift 2
      ;;
    --with-16k)
      install_16k="yes"
      shift
      ;;
    --without-16k)
      install_16k="no"
      shift
      ;;
    --dry-run)
      dry_run=1
      shift
      ;;
    --detect-only)
      detect_only=1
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

cache="${cache:-${XDG_CACHE_HOME:-$HOME/.cache}/falcon-bms-lutris}"
install_16k="$(normalize_16k_mode "$install_16k")" || {
  usage >&2
  exit 2
}

falcon_dir="$(detect_falcon4 2>/dev/null || true)"
if [ -z "$falcon_dir" ]; then
  die "$EXIT_NO_FALCON" "Falcon 4.0 was not found. Install Falcon 4.0 with Steam, GOG, Lutris, or Wine first."
fi

if [ "$detect_only" -eq 1 ]; then
  printf '%s\n' "$falcon_dir"
  exit 0
fi

[ -n "$gamedir" ] || die "$EXIT_INSTALL_FAILED" "--gamedir is required unless --detect-only is used."

LOG_FILE="$gamedir/falcon-bms-4381-install.log"
mkdir -p "$gamedir" || die "$EXIT_INSTALL_FAILED" "Unable to create game directory: $gamedir"
: > "$LOG_FILE" || die "$EXIT_INSTALL_FAILED" "Unable to write install log: $LOG_FILE"
preflight_host_checks

bms_install_dir="$gamedir/drive_c/$BMS_BASE_DIR"
launcher_exe="$bms_install_dir/Launcher/FalconBMS_Alternative_Launcher.exe"
if [ -e "$bms_install_dir" ]; then
  if [ -f "$launcher_exe" ]; then
    log "Falcon BMS is already installed at $bms_install_dir."
    log "Launcher found at $launcher_exe."
    resolved_wine="$(resolve_winebin || true)"
    [ -n "$resolved_wine" ] || die "$EXIT_INSTALL_FAILED" "No Wine binary was found."
    ensure_proton_prefix_bridge || die "$EXIT_INSTALL_FAILED" "Unable to create Proton prefix bridge."
    write_launcher_ui_registry "$resolved_wine" || die "$EXIT_INSTALL_FAILED" "Unable to write Falcon BMS Wine registry fixes."
    mirror_bms_registry "$resolved_wine"
    exit 0
  fi
  die "$EXIT_EXISTS" "Falcon BMS install directory already exists but the launcher was not found: $bms_install_dir"
fi

log "Detected Falcon 4.0 at $falcon_dir"
log "Install log: $LOG_FILE"

if [ "$dry_run" -eq 1 ]; then
  payload_dir="$(find_payload_dir 2>/dev/null || true)"
  log "Dry run: would copy Falcon 4.0 to $gamedir/drive_c/Falcon 4.0"
  log "Dry run: would write registry keys under HKLM\\Software\\MicroProse\\Falcon\\4.0 and HKLM\\Software\\Wow6432Node\\MicroProse\\Falcon\\4.0"
  log "Dry run: would write Wine registry fixes under HKCU\\Software\\Microsoft\\Avalon.Graphics, HKCU\\Control Panel\\Desktop, and HKCU\\Software\\Wine\\FileOpenAssociations"
  log "Dry run: would create a Proton-compatible pfx bridge when missing"
  log "Dry run: would mirror Falcon BMS registry keys between native and Wow6432Node views"
  log "Dry run: 16K texture mode is $install_16k"
  if [ -n "$payload_dir" ]; then
    log "Dry run: found local Falcon BMS payload in $payload_dir"
  elif command -v aria2c >/dev/null 2>&1; then
    log "Dry run: would download Falcon BMS payload with aria2c from $torrent_source"
  else
    log "Dry run: Falcon BMS payload not found locally; real install would require aria2c."
  fi
  log "Dry run complete; no install files were changed."
  exit 0
fi

resolved_wine="$(resolve_winebin || true)"

payload_dir="$(locate_or_download_payload 2>/dev/null || true)"
[ -n "$payload_dir" ] || die "$EXIT_NO_PAYLOAD" "Falcon BMS setup files were not found and could not be downloaded. Install aria2c or place $BMS_EXE and $BMS_NSISBIN in Downloads."

verify_payload "$payload_dir" || die "$EXIT_BAD_HASH" "Falcon BMS setup hash verification failed."

[ -n "$resolved_wine" ] || die "$EXIT_INSTALL_FAILED" "No Wine binary was found."
ensure_prefix "$resolved_wine" || die "$EXIT_INSTALL_FAILED" "Unable to prepare Wine prefix at $gamedir."
ensure_proton_prefix_bridge || die "$EXIT_INSTALL_FAILED" "Unable to create Proton prefix bridge."
copy_falcon4 "$falcon_dir" || die "$EXIT_INSTALL_FAILED" "Unable to copy Falcon 4.0 into the Wine prefix."
write_falcon4_registry "$resolved_wine" || die "$EXIT_INSTALL_FAILED" "Unable to write Falcon 4.0 registry keys."
write_launcher_ui_registry "$resolved_wine" || die "$EXIT_INSTALL_FAILED" "Unable to write Falcon BMS Wine registry fixes."
run_bms_installer "$resolved_wine" "$payload_dir" || die "$EXIT_INSTALL_FAILED" "Falcon BMS installer failed. See $LOG_FILE."
mirror_bms_registry "$resolved_wine"

log "Falcon BMS installation completed."
