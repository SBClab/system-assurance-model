# Changelog

Notable changes to this project. The format follows [Keep a Changelog](https://keepachangelog.com/).
Changes before 0.1.2 are grouped by the date they were merged.

## 0.1.2 - 2026-12-29

The engine, the observer programs and the UI all report version `0.1.2`. System manifests that ask for engine `0.1`
need no change.

### Changed

- The systemd timer `sam-observe.timer` gives each host a fixed offset of up to 240 s (before: a new random delay of up
  to 60 s on every run), so the hosts no longer all push to the git server in the same minute. FreeBSD cron jobs are
  unchanged.

### Fixed

- `sam-publish` recovers from a push whose outcome is unknown, for example when the server accepted the commit and the
  reply was lost. It records the commit in `STATE/pending.json` before the push and pushes that same commit again on the
  next run. Before, every later push was rejected (`fetch first`) until `state.json` was edited by hand.
- `sam-publish` reports `[remote failure]` as a failed push with an unknown outcome, no longer as a rejection.

### Upgrade notes

- Rebuild and reinstall `sam-publish` on every host, keeping each host's embedded observer configuration
  (see [deploy/README.md](deploy/README.md)). No state migration is needed.
- On systemd hosts, install the new `sam-observe.timer` too, then run `systemctl daemon-reload` and
  `systemctl restart sam-observe.timer`. On NixOS, rebuild the system.
- A host that is already stuck has no `pending.json`: repair its `state.json` once, after or before the upgrade.
- If the server permanently refuses a commit whose first outcome was unknown, `sam-publish` stops and logs until
  `pending.json` is removed by hand.

## 2026-12-10

### Added

- Static history export (`sam-export`, DuckDB) from verified observations, and its Kubernetes deployment (#38).
- Read-only web UI for one system (`ui/`, see [docs/ui.md](docs/ui.md)) (#38).

## 2026-11-30

### Changed

- Errors about relationships name the relationship (type, source and target) (#36, #37).

## 2026-11-28

### Added

- `sam-edit`: list, search, add, modify and delete entities of a system's model (#31).
- Monitoring and alerting with `sam-alert`, and its Kubernetes deployment (#35).
- NixOS deployment documentation.

## 2026-11-25

### Added

- Storage mapping from disk to pool to service.

## 2026-11-21

### Changed

- Observer deployment fixes from the test installation on three hosts, including the device access rules for reading
  SMART values.
- Updated the vendored `tla2tools.jar`.

## 2026-11-20

### Added

- Hardened observer with its configuration embedded in the binary (#25, #26).
- `sam-publish`: signed, push-only publishing of observations (#27).
- `sam-verify`: signature and content checks of published observations (#28).
- Deployments for Debian, FreeBSD and NixOS (#30).

## 2026-11-19

### Added

- Hardware health telemetry and policies (#17).
- Remote observer protocol, threat model and TLA+ model (#19).
- System repositories with their own manifest, policies, Prolog rules and TLA+ composition (#11, #21, #23, #24).

## 2026-11-18

### Added

- Canonical infrastructure model, JSON schema and reference fixtures (#2, #3).
- `sam` model validation CLI and Prolog knowledge base (#4, #15).
- Hardware inventory collector for Linux, FreeBSD and macOS (#16).

## 2026-11-17

### Added

- Repository structure and CI (#1).
