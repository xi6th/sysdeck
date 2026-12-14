# Changelog

All notable changes are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/). Pre-releases carry a suffix
(`1.2.0-alpha.1`, `-beta.1`, `-rc.1`); see *Versions and channels* in the README.
Each release has its own heading, such as `## [1.2.0-beta.1]`, which becomes
that GitHub release's notes.

## [Unreleased]

### Added
- **Settings → About** shows the version and its release channel.
- Release channels: stable, release candidate (`-rc`), beta and alpha. Tags
  such as `v1.2.0-beta.1` publish a GitHub **Pre-release**; only stable tags
  become **Latest**. The `.deb` sorts pre-releases before the final release.
- `.deb` packages and a `SHA256SUMS` file are published on GitHub Releases.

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
