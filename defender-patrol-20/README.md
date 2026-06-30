# Hijong Park's Defender Patrol 2.0 Lutris installer

This package installs the itch.io Windows build of Hijong Park's Defender
Patrol through Lutris.

Run it from the repository root:

```bash
lutris -i defender-patrol-20/defender-patrol-20.yml
```

Run it from this directory:

```bash
lutris -i defender-patrol-20.yml
```

## Before running it

You need:

- Lutris with a Wine runner
- `bash` and `unzip`
- `Defender Patrol Standard.zip` downloaded from itch.io

The installer can also use `Defender Patrol Supporter Edition.zip` if you own
that package.

## Installer behavior

The Lutris YAML creates a 64-bit Wine prefix and calls `scripts/install.sh`.
The helper script:

- validates the selected ZIP file
- extracts the game into `drive_c/Defender Patrol`
- points Lutris at `Defender Patrol.exe`
- adds a VR launch option that passes `-VR`

The installer does not redistribute the game payload.

If `drive_c/Defender Patrol/Defender Patrol.exe` already exists, the helper
exits successfully and leaves the install alone. If `drive_c/Defender Patrol`
exists without the launcher, the helper exits with code `14` to avoid
overwriting a partial install or user files.

Exit codes from `scripts/install.sh`:

| Code | Meaning                                               |
| ---- | ----------------------------------------------------- |
| `10` | Missing argument, missing dependency, or bad ZIP path |
| `11` | ZIP extraction failed                                 |
| `12` | `Defender Patrol.exe` was not found after extraction  |
| `14` | Existing install directory would be overwritten       |

## Media and credits

Hijong Park's Defender Patrol is developed by hijong park. Game files are
downloaded by the user from itch.io and are not bundled with this package.
