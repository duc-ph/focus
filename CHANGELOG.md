# Changelog

All notable changes to this project are documented here.
The format is based on [Keep a Changelog](https://keepachangelog.com/).

## [1.0.0] - 2026-06-11

First production release — a full rewrite of the original single-file
`dns_blocker.py` script.

### Added
- `focus` CLI with subcommands: `on`, `off`, `auto`, `status`, `install`,
  `uninstall`, `daemon`, `tick`, `config`, `version`.
- **Temporary off**: `focus off --for 30m` unblocks now and auto-reverts to
  the schedule when it expires. Also `focus on --for 2h`.
- **Schedule enforcement** via a root launchd daemon that reconciles the hosts
  file every 60s (default work hours 09:00–18:00, configurable days/hours).
- `focus auto` to clear an override and follow the schedule.
- Reflection typing challenge preserved for `focus off`, with three-layer
  paste/auto-type detection; tunable via config.
- IPv4 + IPv6 sinkholing and automatic macOS DNS cache flush on changes.
- JSON config file with validation and safe partial-merge of defaults.
- Atomic writes for hosts/state/config; resilient daemon loop.
- launchd install/uninstall, Spotlight app builder, install/uninstall scripts.
- Test suite (pytest) covering scheduling, state/expiry, hosts editing,
  duration parsing, config, and reconciliation.
