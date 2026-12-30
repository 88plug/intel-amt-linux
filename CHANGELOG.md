# Changelog

## v0.1.3 — 2026-12-30

### Fixed
- Blank white window on a fresh install (#12). IMC builds its log path from `%APPDATA%`, which is unset on Linux; the preload now points it at the XDG config dir.
- `npm run setup` silently lost `deasync`: it was installed with `--no-save` and pruned by a later install, with errors hidden. App dependencies are now installed once, pinned, with errors shown, and setup verifies they exist.
- IMC installer download (#12). Intel's mirror returns 403 and the Wayback snapshot is gone; setup now uses the archive.org item with the same SHA256 and no longer caches an HTTP error page as the MSI.
- LMS container never answered through Docker's published ports — LMS drops non-local peers. It now runs with `--network host`.
- `run.sh` refuses to launch an app whose setup did not finish.
- AUR package: first run tried to set up inside root-owned `/opt`. The launcher now keeps a per-user working copy under `$XDG_DATA_HOME/intel-amt-linux`, refreshed when the package version changes.
- Docker mode: VNC never started (`x11vnc -port` is not a valid flag; now `-rfbport`), and the image no longer drops `@electron/remote`.

### Changed
- Electron 28 → 45 (first release with the dependabot bumps made since v0.1.2).
- LMS 2550.0.0 → 2625.0.0, container base Ubuntu 22.04 → 26.04.
- Node.js 22 or newer required (18 and 20 are end-of-life); CI and the Docker image use Node 26.
- `deasync` 0.1.33, `actions/setup-node` v7.

## v0.1.0 — 2026-05-26

Initial public release.

### Added
- Linux launcher for Intel® Manageability Commander 2.4.0
- `imrsdk` — pure-JS reimplementation of Windows-only `imrsdk.node` (AMT Redirection Protocol + SCSI/IDER engine)
- `krb-ticket` stub — Linux fallback to digest auth
- Electron 13 → 28 migration with `@electron/remote` shim
- LMS Docker container — proxies `/dev/mei0` to `localhost:16992/16993`
- Credential vault — OS keyring via `safeStorage`, "Remember credentials" checkbox in auth dialog
- `src/tools/amt-net.js` — WS-Man CLI for `AMT_EthernetPortSettings` (get/dhcp/static)
- CSME 16.1+ TLS enforcement — auto-upgrade cleartext 16994 → TLS 16995 on `ECONNREFUSED`
- IPv6 `Host:` bracket notation fix (RFC 2732) in AMT Redirection Protocol
- AUR package (`intel-amt-linux`)
- Setup script: auto-downloads IMC MSI from Intel's servers, verifies SHA256, patches main-electron.js
