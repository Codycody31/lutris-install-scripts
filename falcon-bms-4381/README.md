# Falcon BMS 4.38.1 Lutris installer

This package installs Falcon BMS 4.38.1 through Lutris for Linux users who
already own Falcon 4.0.

Run it from the repository root:

```bash
lutris -i falcon-bms-4381/falcon-bms-4381.yml
```

Run it from this directory:

```bash
lutris -i falcon-bms-4381.yml
```

## Before running it

You need:

- Lutris with a Wine runner
- Falcon 4.0 installed somewhere under your user account
- `bash` and `sha256sum`
- `aria2c` only when the Falcon BMS setup files are missing locally

The fastest path is Steam Falcon 4.0. The installer looks for Steam AppID
`429530` first. After Steam, it falls through to the other Lutris, Wine, GOG,
registry, and mounted-library locations the helper knows how to inspect.

If you already downloaded Falcon BMS, keep both setup files in the same
directory:

```none
Falcon BMS_4.38.1_Full_Setup.exe
Falcon BMS_4.38.1_Full_Setup.nsisbin
```

The helper searches this package directory, `~/Downloads`, `$XDG_DOWNLOAD_DIR`,
and Lutris cache paths. If it cannot find both files, it tries the official
torrent URL baked into `scripts/install.sh`.

## Installer behavior

The Lutris YAML creates a 64-bit Wine prefix, runs the required winetricks
components, and then calls `scripts/install.sh`.

When Lutris runs the YAML, it passes its selected Wine runner through `$WINEBIN`.
The helper treats that path as authoritative. System `wine` is only used when
the helper is run directly without `--winebin` or `$WINEBIN`.

The helper script:

- warns about low host limits that are known to cause Falcon BMS crashes
- finds Falcon 4.0 without opening a file picker
- copies Falcon 4.0 into the prefix as `C:\Falcon 4.0`
- writes the Falcon 4.0 registry keys expected by the BMS installer
- creates a Proton-compatible `pfx` bridge when it is missing
- looks for the Falcon BMS 4.38.1 setup files locally
- downloads the official 4.38.1 torrent with `aria2c` when local files are absent
- verifies the setup files with SHA256 before running them
- runs the Falcon BMS installer silently
- points Lutris at `FalconBMS_Alternative_Launcher.exe`
- writes Wine registry fixes for the launcher and file associations
- mirrors Falcon BMS registry keys between native and Wow6432Node views
- installs the bundled Lutris media files

The installer does not ship Falcon 4.0 or Falcon BMS setup payloads.
It also does not change host sysctl or file-limit configuration. If the helper
logs a host warning, fix that through your distro or system manager.

If the launcher already exists, the helper exits successfully and leaves the
install alone after reapplying the Wine registry and prefix-layout fixes. If
`drive_c/Falcon BMS 4.38` exists without the launcher, the helper exits with
code `14`. That protects partial installs and user files from being overwritten.

Lutris asks whether to use the upstream default, request 16K textures, or request
base textures only.

For direct helper runs:

```bash
scripts/install.sh --gamedir /path/to/prefix --install-16k auto
scripts/install.sh --gamedir /path/to/prefix --with-16k
scripts/install.sh --gamedir /path/to/prefix --without-16k
```

`--with-16k` passes `/16k`. `--without-16k` passes `/no16k`. The Falcon BMS
installer decides whether those silent-mode flags are honored.

From this directory:

```bash
scripts/install.sh --detect-only
scripts/install.sh --dry-run --gamedir /tmp/falcon-bms-test
scripts/install-media.sh --dry-run --mark-db --year 2025
```

Exit codes from `scripts/install.sh`:

| Code | Meaning                                                         |
| ---- | --------------------------------------------------------------- |
| `10` | Falcon 4.0 was not found                                        |
| `11` | Falcon BMS setup files were missing and could not be downloaded |
| `12` | Falcon BMS setup hash verification failed                       |
| `13` | Wine or the Falcon BMS installer failed                         |
| `14` | Existing BMS directory would be overwritten                     |

## Media and credits

Falcon BMS is developed by Benchmark Sims. The Falcon BMS branding and gallery
screenshots are credited to the Benchmark Sims team.

`scripts/install-media.sh` always installs the media bundled in this package. It
does not download or prefer remote artwork at install time.

- `media/banner.jpg`: Lutris-hosted Falcon BMS banner
- `media/cover.jpg`: local portrait composition from a Benchmark Sims gallery
  screenshot and the official Falcon BMS logo
- `media/icon.png`: resized copy of the official Falcon BMS site icon

Cover source:

- `https://api.falcon-bms.com/uploads/2560x1080_14_411937c7a1.png`

The public Falcon BMS gallery and API record for `2560x1080_14.png` do not
publish an individual screenshot author. The image is credited here to Benchmark
Sims, which is the attribution published by the Falcon BMS site.

The cover is local packaging art for Lutris. It is not official Falcon BMS cover
art. Falcon 4.0 and Falcon BMS installer payloads are not redistributed by this
package.
