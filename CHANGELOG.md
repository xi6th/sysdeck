# Changelog

All notable changes are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.0.0]

### Added
- Dashboard with live CPU, memory, network and health for every container, and
  start, stop, restart, kill, pause, rename and remove actions.
- Container detail page with live logs, mounts, labels, hidden environment
  values and an interactive terminal over the Engine API.
- Run container, Build image, Compose, Images, Volumes and Networks pages, with
  confirmations that list what will be removed.
- Docker Hub browsing with a searchable category dropdown, including
  **All categories**, and your own repositories when signed in.
- Docker Hub sign-in: automatic from this computer's Docker login, in the
  browser through Docker's device-code flow, or with an access token.
- MCP Toolkit page for servers, catalog, profiles, clients, secrets and grants.
- Computer pages on Linux: System, Processes, Disks and disk usage, Network,
  Sensors, Services, Security checks and Logs.
- Light and dark themes with a teal accent, a collapsible sidebar, phone layout,
  quick search (`Ctrl+K`) and sidebar toggle (`Ctrl+B`).
- Debian package (`tool/package_deb.sh`).

### Changed
- State management moved from `ChangeNotifier` to Bloc (Cubits with immutable
  states).
