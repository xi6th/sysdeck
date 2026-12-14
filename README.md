<p align="center">
  <img src="assets/logo/sysdeck.svg" alt="Sysdeck logo" width="96" height="96">
</p>

<h1 align="center">Sysdeck</h1>

<p align="center">
  One desktop app for watching a machine and managing Docker.<br>
  Live CPU, memory, disks, processes, security and logs, plus containers, images,
  volumes, networks, Compose, Docker Hub and the MCP Toolkit.
</p>

<p align="center">
  <a href="LICENSE"><img alt="MIT licence" src="https://img.shields.io/badge/licence-MIT-2dd4bf"></a>
  <img alt="Platform: Linux" src="https://img.shields.io/badge/platform-Linux-0f766e">
  <img alt="Built with Flutter" src="https://img.shields.io/badge/built%20with-Flutter-02569B">
  <a href="https://github.com/xi6th/sysdeck/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/xi6th/sysdeck/actions/workflows/ci.yml/badge.svg"></a>
</p>

<p align="center">
  <strong>Free and open-source software for Linux</strong>, released under the MIT licence.<br>
  Flutter 3.44 · Dart ^3.12.2 · Material 3 · Bloc
</p>

<p align="center">
  <img src="docs/screenshots/dashboard-dark.png" alt="Sysdeck dashboard in the dark theme: fleet CPU chart, container table with health and live usage, and the sidebar" width="860">
</p>

> Sysdeck is an independent project. It is not affiliated with, or endorsed by,
> Docker, Inc.

---

## Contents

1. [What it is](#what-it-is)
2. [Features](#features)
3. [Prerequisites](#prerequisites)
4. [Installing Docker](#installing-docker)
5. [Install Sysdeck](#install-sysdeck)
6. [Versions and channels](#versions-and-channels)
7. [Connecting to Docker](#connecting-to-docker)
8. [Signing in to Docker Hub](#signing-in-to-docker-hub)
9. [Using the app](#using-the-app)
10. [Platform support](#platform-support)
11. [Privacy and safety](#privacy-and-safety)
12. [Architecture](#architecture)
13. [Project layout](#project-layout)
14. [Development](#development)
15. [Testing](#testing)
16. [Building and packaging](#building-and-packaging)
17. [Troubleshooting](#troubleshooting)
18. [Known limitations](#known-limitations)
19. [Contributing](#contributing)
20. [Licence](#licence)

---

## What it is

Sysdeck puts two jobs in one window:

- **Watch this computer.** CPU, memory, disks, network, sensors, processes,
  services, security settings and system logs. These pages are read-only. Anything
  that changes the machine (stopping a process, mounting a partition) asks first.
- **Manage Docker.** Containers, images, volumes, networks, Compose projects,
  Docker Hub and the MCP Toolkit. It talks to the Docker Engine API directly, so
  there is nothing to install on the host.

It is built for people who keep a terminal open next to `docker ps` and `htop`
and would like one calm, fast place to see both.

Sysdeck is free, open-source software built **for Linux**. The Docker half also
runs on macOS and over TCP elsewhere, but the computer pages, the browser sign-in
and the installable package are Linux only. See [Platform support](#platform-support).

### Screenshots

| Dark | Light |
| --- | --- |
| ![Dashboard, dark theme](docs/screenshots/dashboard-dark.png) | ![Dashboard, light theme](docs/screenshots/dashboard-light.png) |

The screenshots show sample containers, not a real machine.

### Design direction

The interface is a dense, quiet control deck rather than a marketing dashboard.

- **Accent.** One teal accent, used for the active item, primary actions and
  focus. Status colours (ok, warning, bad, idle) are reserved for status.
- **Type.** Geist for text and Geist Mono for numbers, ids and code, both
  bundled so the app looks the same offline.
- **Themes.** A considered light theme and a dark theme, each with its own
  surface, hairline and shadow tokens. The default follows the system.
- **Navigation.** A collapsible sidebar on wide screens (an icon rail when
  collapsed), a bottom tab bar on phones. `Ctrl+B` toggles the sidebar and
  `Ctrl+K` opens search and jump-to.
- **States.** Every list has loading skeletons, empty states, error states with
  a way to retry, and a stale-data banner when the daemon stops answering.

## Features

### Docker

| Area | What you can do |
| --- | --- |
| **Dashboard** | Live CPU, memory, network and health for every container. Start, stop, restart, kill, pause, resume, rename and remove, from the table or the detail page. |
| **Container detail** | Live log stream with a filter, mounts, labels, environment variables (values hidden until you ask) and an interactive terminal. |
| **Terminal** | A real pseudo-terminal through the Engine API's exec endpoints: bash if the image has it, otherwise sh. `vim`, `top` and colours work, and window resizes reach the program. A key row (Esc, Tab, Ctrl, arrows) appears on phones. |
| **Run container** | Image (local suggestions plus Docker Hub search), name, ports, environment, volumes, command and restart policy. Missing images are pulled with progress. |
| **Compose** | Projects are rebuilt from container labels. Start, stop and restart work on any host. Up and Down need a local socket and the `docker compose` CLI. |
| **Images** | List, search, pull, remove, and clean up unused ones with a confirmation that shows exactly what will go. |
| **Volumes, Networks** | List, search, create, remove and prune, with the same confirmation. |
| **Build image** | Runs `docker build` for a local folder. Needs the `docker` CLI; not offered for TLS hosts. |
| **Docker Hub** | Browse and search repositories, filter by category, read a repository's tags and description, and see your own repositories once signed in. |
| **MCP Toolkit** | Enabled servers, the catalog, profiles, AI clients (Claude Code, Cursor, VS Code and others), secrets and OAuth grants. Drives the `docker mcp` CLI plugin. |
| **Settings** | Theme, refresh interval, chart history, the Docker host, registry sign-in, a Kubernetes status panel, and a read-only view of the daemon (version, storage driver, cgroups, runtimes, mirrors, CPUs, memory, counts). |

### This computer (Linux)

| Page | What it shows |
| --- | --- |
| **System** | Live CPU, memory and load with history charts, and the machine's identity. |
| **Processes** | Searchable, sortable list with CPU and memory per process. Stop (SIGTERM) and force kill both ask first. |
| **Disks** | Block devices and partitions with the operating system found on each, usage, and a **Disk usage** view that scans a partition or folder and jumps to anything it finds in your file manager. Mounting a partition asks first. |
| **Network** | Live throughput per interface. |
| **Sensors** | Temperatures and fan readings the kernel exposes. |
| **Services** | systemd services and their state. |
| **Security** | A read-only checklist: firewall, program confinement (AppArmor or SELinux), Secure Boot, disk encryption, address randomisation (ASLR), kernel address hiding, process inspection (ptrace), SYN flood protection, pending software updates and whether a restart is needed. A check that cannot run is reported as unknown, never as a failure. |
| **Logs** | The system journal with severity, unit and process, a search box, and an analysis that groups repeated messages. Shows what to run when the account cannot read the whole journal. |

## Prerequisites

What Sysdeck needs to run, and what it needs from your machine. Building from
source needs more: see [Development](#development).

**To run Sysdeck itself**

- A Linux desktop on x86-64 (amd64) with a graphical session, X11 or Wayland.
  No Flutter or Dart install is needed to run a release build.
- glibc 2.34 or newer (Debian 12, Ubuntu 22.04 or newer). The `.deb` as built
  here depends on `t64` library names, so it installs on **Debian 13 or
  Ubuntu 24.04 and newer**. On older releases, build it yourself.
- GTK 3 and its libraries: `libgtk-3-0`, `libglib2.0-0`, `libcairo2`,
  `libpango-1.0-0`, `libharfbuzz0b`, `libatk1.0-0`, `libgdk-pixbuf-2.0-0`,
  `libfontconfig1`, `libepoxy0`, `zlib1g`. Installing the `.deb` with `apt`
  pulls these in; a plain `dpkg -i` does not, so follow it with
  `sudo apt -f install`.
- OpenGL. Flutter draws with it, so a working GPU driver or Mesa is needed
  (software rendering also works, just slower).
- About 30 MB of disk space (it installs to `/opt/sysdeck`).
- Network access only to what you point it at: your Docker daemon, Docker Hub
  and your registry.

**To manage Docker**

- A Docker Engine you can reach. Sysdeck talks to its API, so install Docker
  first: see [Installing Docker](#installing-docker).
- Permission to use it. On Linux that usually means your user is in the
  `docker` group (`sudo usermod -aG docker "$USER"`, then sign out and in), or
  you connect over TCP with TLS or an SSH tunnel. See
  [Connecting to Docker](#connecting-to-docker).

**Optional.** Without these, only the feature named is unavailable.

| Tool | Needed for |
| --- | --- |
| `docker` CLI | Docker Hub browser sign-in (`docker login`), Build, MCP Toolkit |
| `docker compose` plugin | Compose Up and Down (Start, Stop and Restart need nothing extra) |
| `docker mcp` plugin | The MCP Toolkit page |
| `kubectl` | The Kubernetes panel in Settings |
| `journalctl` access | The full system journal. Add your user to `adm` or `systemd-journal` |
| `util-linux` (`lsblk`, `script`) | Disk partitions and the browser sign-in code |
| `xdg-open` | Revealing a folder in your file manager |
| `ufw`, `mokutil`, AppArmor or SELinux tools | The matching Security checks (shown as unknown if absent) |

Compose Up and the other CLI-backed actions also need a local socket, so they
are not offered for TLS or remote hosts.

## Installing Docker

Sysdeck manages a Docker Engine; it does not include one. Skip this section if
`docker version` already prints both a **Client** and a **Server**.

These steps are for Debian and Ubuntu, which the `.deb` targets. For other
distributions, follow
[Docker's install guide](https://docs.docker.com/engine/install/).

### Option 1: Docker's own packages (recommended)

This gives you a current Engine, the `docker` CLI and the Compose plugin, which
Sysdeck uses for Compose Up and Down.

```sh
# 1. Remove old or unofficial packages, if any
sudo apt remove docker.io docker-doc docker-compose podman-docker containerd runc

# 2. Add Docker's signing key and package source
sudo apt update
sudo apt install ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] \
https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
  | sudo tee /etc/apt/sources.list.d/docker.list > /dev/null

# 3. Install
sudo apt update
sudo apt install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```

**On Ubuntu**, use `ubuntu` in place of `debian` in the key URL and the source
line (`.../linux/ubuntu/gpg` and `.../linux/ubuntu`), and
`$UBUNTU_CODENAME` in place of `$VERSION_CODENAME` if your release sets it
(derivatives such as Linux Mint do).

### Option 2: your distribution's package

Simpler, but usually older, and it has no Compose plugin:

```sh
sudo apt install docker.io
```

### After installing

**1. Make sure the daemon runs and starts at boot.** The packages normally do
this already:

```sh
sudo systemctl enable --now docker
systemctl is-active docker        # prints: active
```

**2. Let your user use it without `sudo`.** Sysdeck reads the Docker socket as
you, so this matters:

```sh
sudo usermod -aG docker "$USER"
```

Sign out and back in (or run `newgrp docker` in one terminal) so the group
applies.

> Members of the `docker` group can start containers that mount the whole
> filesystem, which is the same as root access. Only add users you trust. If
> that is a worry, use [rootless Docker](https://docs.docker.com/engine/security/rootless/)
> and point Sysdeck at its socket (`$XDG_RUNTIME_DIR/docker.sock`).

**3. Check it works:**

```sh
docker version                    # shows Client and Server
docker run --rm hello-world       # pulls a tiny image and prints a greeting
docker compose version            # only if you installed the Compose plugin
```

**4. Open Sysdeck.** The header says **Live** and the dashboard lists your
containers. If it cannot connect, see
[Connecting to Docker](#connecting-to-docker).

### Docker Desktop, Colima and other engines

Sysdeck works with any engine that exposes the Docker API. They keep their socket
elsewhere, so set it in **Settings → Docker host** and press **Test connection**.
Docker Desktop for Linux uses `~/.docker/desktop/docker.sock`. Run
`docker context ls` to see the endpoint the CLI uses.

### Uninstall

```sh
sudo apt purge docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```

Your images, containers and volumes stay in `/var/lib/docker` until you delete
that folder yourself.

## Install Sysdeck

Get the `.deb` from the
[Releases page](https://github.com/xi6th/sysdeck/releases), or run the app from
the source. Check [Prerequisites](#prerequisites) first.

### Option 1: install the `.deb`

For Debian 13, Ubuntu 24.04 and newer. The package installs to `/opt/sysdeck`,
adds a `sysdeck` command and a menu entry, ships `md5sums` for `debsums`, and
refreshes the menu and icon caches. It needs no extra privileges at run time.

**1. Get the package.** Every release on the
[Releases page](https://github.com/xi6th/sysdeck/releases) has the `.deb` and a
`SHA256SUMS` file. Take the one marked **Latest** for a stable release; betas
and release candidates are marked **Pre-release** (see
[Versions and channels](#versions-and-channels)). Download both files, then
check the package is intact:

```sh
sha256sum -c --ignore-missing SHA256SUMS
```

It should print `sysdeck_<version>_amd64.deb: OK`. If you would rather build it
yourself, follow Option 2 up to step 4, then run
`flutter build linux --release && bash tool/package_deb.sh`. The package is
written to `dist/`. Every commit on `main` also builds one, kept as the
`sysdeck-deb` artifact of its
[CI run](https://github.com/xi6th/sysdeck/actions) (GitHub sign-in needed).

**2. Install it.** `apt` installs the libraries Sysdeck depends on as well:

```sh
sudo apt install ./sysdeck_1.0.0_amd64.deb
```

`sudo dpkg -i` also works, but it does not fetch dependencies. If it complains,
run `sudo apt -f install`.

**3. Let your user talk to Docker.** Skip this if `docker ps` already works
without `sudo`.

```sh
sudo usermod -aG docker "$USER"
```

Then sign out and back in, so the new group applies.

**4. Start it.** Open **Sysdeck** from the application menu, or run:

```sh
sysdeck
```

**5. Check it worked.** The top left should say **Live** and the dashboard
should fill in within a few seconds. If a connection dialog opens instead, see
[Connecting to Docker](#connecting-to-docker). Other problems are in
[Troubleshooting](#troubleshooting).

**Verify, update, remove**

```sh
dpkg -L sysdeck                 # what was installed
debsums sysdeck                 # check files against the shipped md5sums
sudo apt install ./sysdeck_<newer>.deb   # update: install the newer package
sudo apt remove sysdeck         # remove
```

The package replaces the earlier `docker-monitor` package if that is installed.

### Option 2: run it from the source

Use this on any distribution, or to work on the code.

**1. Install the system packages.** On Debian and Ubuntu:

```sh
sudo apt update
sudo apt install git curl unzip xz-utils clang cmake ninja-build pkg-config \
  libgtk-3-dev liblzma-dev
```

**2. Install Flutter 3.44.6.** CI pins this version. Newer releases deprecate
`package:flutter/material.dart` and make `flutter analyze` report notices.

```sh
git clone --depth 1 -b 3.44.6 https://github.com/flutter/flutter.git ~/development/flutter
export PATH="$HOME/development/flutter/bin:$PATH"   # add this line to ~/.bashrc too
flutter config --enable-linux-desktop
flutter doctor
```

`flutter doctor` should show a tick next to **Linux toolchain**. If it lists
something missing, install it and run it again.

**3. Get the code.**

```sh
git clone https://github.com/xi6th/sysdeck.git
cd sysdeck
```

**4. Fetch the packages.**

```sh
flutter pub get
```

**5. Run it.**

```sh
flutter run -d linux
```

The first build takes a few minutes. After that, save a file and press `r` in
the terminal for hot reload.

**6. Or build a release.** This gives a faster, standalone app:

```sh
flutter build linux --release
build/linux/x64/release/bundle/systems
```

To turn that into a `.deb` (it needs `dpkg-deb` and `binutils`, both normally
present on Debian and Ubuntu):

```sh
bash tool/package_deb.sh        # writes dist/sysdeck_<version>_amd64.deb
```

Then install it as in Option 1. Before sending a change, run `flutter analyze`
and `flutter test`; see [Testing](#testing).

## Versions and channels

Sysdeck uses [Semantic Versioning](https://semver.org/): `MAJOR.MINOR.PATCH`.

- **Major**: a change that breaks something you rely on, such as saved
  settings or connections that no longer load.
- **Minor**: a new feature that keeps everything working.
- **Patch**: a bug fix.

Each release is on one of four channels, named by the text after the hyphen:

| Channel | Version looks like | Who it is for | On GitHub |
| --- | --- | --- | --- |
| **Stable** | `1.2.0` | Everyone. Tested and ready for daily use. | The **Latest** release |
| **Release candidate** | `1.2.0-rc.1` | People who want to help check the final build. Expect no new features. | Marked **Pre-release** |
| **Beta** | `1.2.0-beta.1` | Early adopters. Feature complete, but may have bugs. | Marked **Pre-release** |
| **Alpha** | `1.2.0-alpha.1` | Testers of unfinished work. Expect rough edges. | Marked **Pre-release** |

A version moves up the list: `1.2.0-alpha.1`, then `-beta.1`, then `-rc.1`, then
`1.2.0`. Only stable releases are shown as **Latest** and are what
`https://github.com/xi6th/sysdeck/releases/latest` opens. Pre-releases are on the
[Releases page](https://github.com/xi6th/sysdeck/releases) under their own
badge.

- **Which one do I install?** Stable, unless you want to help test.
- **Which version am I running?** Open **Settings → About**. It shows the
  version and its channel. A build from source without a release version says
  `dev`.
- **Upgrading.** The `.deb` orders them correctly: installing `1.2.0` over
  `1.2.0~beta.1` upgrades it, and `apt` never "upgrades" a stable release to an
  older beta. (In the package version a hyphen becomes `~`, which is how Debian
  sorts pre-releases before the final release.)
- **Every commit.** Builds of `main` that are not releases are kept for a while
  as `sysdeck-deb` artifacts on the
  [CI runs](https://github.com/xi6th/sysdeck/actions). They carry the version in
  `pubspec.yaml` and are for development, not for general use.

Changes for each version are in the [changelog](CHANGELOG.md).

## Connecting to Docker

The app speaks the Docker Engine API over a unix socket or TCP.

| Platform | Default | Notes |
| --- | --- | --- |
| Linux, macOS | `unix:///var/run/docker.sock` | Your user must be able to read the socket (the `docker` group on Linux). |
| Windows, Android, iOS | none, choose a host | TCP only. dart:io cannot open Windows named pipes. |
| Web | unsupported | Browsers cannot reach the Docker API. |

Open **Settings → Docker host** (or the connection button) to choose a socket path
or a remote TCP host, with a **Test connection** check. TLS can be switched on,
and the server certificate is then verified. The choice is remembered.

> Docker's plain TCP port (2375) has no authentication. Reach remote hosts over an
> SSH tunnel or a VPN, or use TLS. Do not expose it to the internet.

Rootless Docker and other non-default sockets work: point the socket path at
`$XDG_RUNTIME_DIR/docker.sock` or wherever your daemon listens.

## Signing in to Docker Hub

Signing in is optional. It unlocks your own repositories on the Hub page, private
image pulls and pushes through the CLI, and higher pull limits.

There are three ways to be signed in, in this order:

1. **This computer's login (automatic).** If you already ran `docker login` on
   this machine, Sysdeck picks that up on start and every 10 seconds after, and
   shows your account in the avatar menu with the caption *Docker Hub, from this
   computer*. It reads `~/.docker/config.json` (an inline login, or a credential
   helper such as `docker-credential-secretservice`). OAuth bookkeeping entries
   are ignored. If you sign out of Docker on the machine, the app disconnects
   too.
2. **In the browser.** From the avatar menu or the Hub page choose **Sign in**,
   then **Continue in browser**. The app runs Docker's own `docker login`
   device-code flow, shows the one-time code, opens the confirmation page, and
   connects as soon as you approve it. Your password never passes through the
   app. Closing the dialog abandons the sign-in; it times out after 10 minutes.
   This path is Linux only and needs the `docker` CLI and `script`
   (from `util-linux`).
3. **With an access token.** **Use an access token instead** shows a username and
   access-token form. It also works for registries other than Docker Hub. Create
   a token in Docker Hub under *Account settings → Personal access tokens*.

The avatar menu also offers **Use this computer's login** to re-read the machine
login on demand, and **Sign out** (**Disconnect** for a machine login). Signing
out on purpose sticks: the app will not silently reconnect until you ask.

## Using the app

### Navigation

- **Sidebar.** Sections are Dashboard, Compose, Images, Volumes, Networks, Hub and
  MCP, then the computer pages (System, Processes, Disks, Network, Sensors,
  Services, Security, Logs), then Settings. Container filters (all, running,
  stopped and so on) sit under the Dashboard. Sections can be folded.
- **Collapse.** The toggle in the top bar (or `Ctrl+B`) folds the sidebar to an
  icon rail. The active item keeps its accent marker.
- **Phones.** A bottom bar holds the main tabs. The computer pages share the
  System tab and switch with a chip row. Tab labels hide below 600 px so they
  never wrap.
- **Account menu.** The avatar at the top right shows who is connected to Docker
  Hub and holds sign-in, sign-out and Settings.

### Keyboard

| Keys | Action |
| --- | --- |
| `Ctrl+K` | Search and jump to a page or a container |
| `Ctrl+B` | Show or hide the sidebar |
| `↑` `↓` `Enter` | Move through and open a result in the search box and in dropdowns |
| `Esc` | Close a dialog, menu or the search box |

Every control is reachable with the keyboard and shows a visible focus ring.

### Docker Hub page

The category dropdown has searchable entries:

- **All repositories**: your own repositories when signed in, otherwise official
  images.
- **All categories**: one search per category in parallel, merged, de-duplicated,
  and sorted by pulls. Five repositories per category per page. A category that
  fails to load is left out unless every one fails.
- A single category, such as Databases, Monitoring or Web servers.

### Settings

| Setting | Choices |
| --- | --- |
| Theme | System, light or dark |
| Refresh interval | 1, 3, 5, 10 or 30 seconds (default 3) |
| Chart history | 5 minutes, 15 minutes or 1 hour (default 1 hour) |
| Hide Kubernetes system containers | Leaves `kube-system` pods out of the lists |

Preferences and the chosen Docker host are stored with `shared_preferences`.
Registry credentials are never stored.

## Platform support

| Capability | Linux | macOS | Windows | Android / iOS | Web |
| --- | --- | --- | --- | --- | --- |
| Docker over a unix socket | ✓ | ✓ | – | – | – |
| Docker over TCP / TLS | ✓ | ✓ | ✓ | ✓ | – |
| This computer's pages (System, Processes, Disks, Security, Logs and so on) | ✓ | – | – | – | – |
| Browser sign-in to Docker Hub | ✓ | – | – | – | – |
| Token sign-in | ✓ | ✓ | ✓ | ✓ | – |
| Debian package | ✓ | – | – | – | – |

Linux is the platform this project is built, tested and packaged on. The other
platform folders are the standard Flutter scaffolds. Platform-specific code sits
behind conditional imports (`*_io.dart` and `*_stub.dart`), so the app still
compiles for other targets. Pages that need Linux tell you so instead of
failing.

## Privacy and safety

- **Credentials stay in memory.** Registry credentials are never written to disk
  by Sysdeck, never logged, and never sent anywhere except the registry you are
  signing in to. The machine login is read from Docker's own config file, which
  Sysdeck does not modify.
- **No telemetry.** The only network calls are to your Docker daemon, to Docker
  Hub (search and repository pages) and to the registry you sign in to.
- **Secrets are write-only.** MCP secret values are passed to the CLI on stdin
  and are never displayed again. Container environment values are hidden until
  you reveal them.
- **Read-only by default.** The computer pages only read from `/proc`, `/sys`,
  `/etc`, `lsblk` and `journalctl`. Actions that change something (end a
  process, kill or remove a container, remove images and volumes, mount a
  partition) ask for confirmation, and the prune dialogs list what will go.
- **No elevated privileges.** The Debian package installs under `/opt` and does
  not touch system files outside the menu and icon caches. The app never asks for
  root.
- **Remote hosts.** Prefer TLS or an SSH tunnel. Plain TCP to port 2375 is
  unauthenticated, and the connection dialog warns about it.

## Architecture

Sysdeck is a layered Flutter app with Bloc for state.

```
┌───────────────────────────── lib/ui ─────────────────────────────┐
│ pages · dialogs · shared widgets · theme                          │
│   BlocBuilder / BlocsBuilder  ──reads──►  immutable states        │
└───────────────▲──────────────────────────────┬───────────────────┘
                │ emit(state)                  │ call methods
┌───────────────┴────────── lib/state ─────────▼───────────────────┐
│ One Cubit per feature, each with an immutable state class         │
└───────────────┬──────────────────────────────────────────────────┘
                │ uses
┌───────────────▼────────── lib/data ──────────────────────────────┐
│ Docker API client · transports · CLI runners · host sources       │
│ (abstract interface + *_io.dart for desktop + *_stub.dart)        │
└───────────────┬──────────────────────────────────────────────────┘
                │ builds
┌───────────────▼────────── lib/models ────────────────────────────┐
│ Plain value types and the maths (CPU %, memory, rates)            │
└──────────────────────────────────────────────────────────────────┘
```

### Decisions worth knowing

- **Cubits over events.** Every former `ChangeNotifier` is a `Cubit` with an
  immutable state. Features here are method-driven (refresh, start, filter), so
  events would add ceremony without adding clarity. `AppBlocObserver` logs
  errors that escape a cubit in debug builds, and is the one place to hook up crash reporting.
- **Ports and adapters.** Anything that touches the machine sits behind a small
  interface (`HostSource`, `ProcessSource`, `LogSource`, `SecuritySource`,
  `DiskScanner`, `RegistryLoginSource`, `WebLogin`, `Kubectl`). Each has a
  `create…()` factory that picks the real implementation on desktop and a stub
  elsewhere, and each can be replaced with a fake in tests.
- **Talk to the daemon directly.** `DockerApi` implements the Engine API over a
  `DockerTransport` (unix socket, TCP or TLS). It demultiplexes log streams,
  follows the events stream and speaks the exec protocol for the terminal. The
  CLI is used only where the API has no equivalent (`docker build`,
  `docker compose`, `docker mcp`, `docker login`).
- **One poller, many readers.** `MonitorCubit` polls containers and stats, keeps
  mutable internals, and publishes an immutable `MonitorState` through a single
  `_publish()`. Detail, Hub, MCP, process, disk, log and security cubits own
  their own lifecycles.
- **Tokens, not magic numbers.** `lib/ui/theme.dart` holds the colour and status
  tokens (`context.status.ok`, `warn`, `bad`, `idle`, `surfaceRaised`,
  `hairline`) and the `cardDecoration` used by every card.
- **Reusable pieces.** `Callout` (banners and notes), `SelectMenu` (searchable
  dropdown), `StatusPill`, `MeterBar`, `Sparkline`, `TimeSeriesChart`, skeletons
  and `PageHeader` are shared across pages.

### Docker Hub sign-in flow

```
avatar menu ─► LoginDialog ─► MonitorCubit.startWebLogin()
                                   │
                                   ▼
                    WebLogin (docker login via a pty)
                       emits WebLoginCode{code,url}  ──► dialog shows code, opens URL
                       emits WebLoginDone{ok}
                                   │ ok
                                   ▼
        syncMachineLogin(force: true) ─► RegistryLoginSource.read()
                                   │
                                   ▼
                       MonitorState.registry (in memory only)
```

`docker login` needs a terminal for its device-code flow, so it is run through
`script -qefc 'docker login' /dev/null`. The output is stripped of ANSI codes and
parsed for the code and URL. Cancelling kills the process.

## Project layout

```
lib/
  main.dart               entry point; wires the real sources
  app.dart                MaterialApp, theme, top-level providers
  data/                   Docker API, transports, CLI runners, host/log/security/disk sources,
                          registry login and browser sign-in, stores
  models/                 value types: containers, metrics, disks, security, logs, Hub, MCP, Kubernetes
  state/                  Cubits and their immutable states, one feature each
  ui/
    dashboard_page.dart   shell: top bar, sidebar, phone tabs, account menu
    side_nav.dart         destinations and the sidebar
    pages/                one file per section
    dialogs/              run, pull, build, login, MCP, quick jump, confirm
    widgets/              shared building blocks
    theme.dart            light and dark themes and tokens
assets/
  fonts/                  Geist, Geist Mono
  logo/                   SVG and PNG logo sizes
docs/screenshots/         README images (sample data)
test/                     unit, cubit and widget tests (26 files)
tool/package_deb.sh       builds the .deb from the Linux release bundle
linux/ macos/ windows/ android/ ios/ web/   Flutter platform folders
dist/                     build output (the .deb)
```

## Development

### Requirements

- Flutter 3.44.6 (Dart SDK `^3.12.2`), the version CI uses. Newer releases deprecate `package:flutter/material.dart` and make `flutter analyze` report notices.
- For Linux desktop builds: `clang`, `cmake`, `ninja-build`, `pkg-config`,
  `libgtk-3-dev` and `liblzma-dev`. `flutter doctor` lists what is missing.
- To exercise everything: a running Docker daemon, the `docker` CLI, and
  optionally the `docker mcp` plugin and `kubectl`.

### Commands

```sh
flutter pub get                 # fetch packages
flutter run -d linux            # run in debug with hot reload
flutter analyze                 # static analysis (flutter_lints)
flutter test                    # run the suite
flutter build linux --release   # release bundle
```

### Dependencies

| Package | Why |
| --- | --- |
| `flutter_bloc` | Cubits and `BlocBuilder` |
| `package_info_plus` | Reads the app's own version for Settings → About |
| `shared_preferences` | Remember theme, refresh interval, history and the Docker host |
| `url_launcher` | Open Docker Hub and the browser sign-in page |
| `xterm` | The terminal emulator widget |
| `bloc_test`, `flutter_lints` (dev) | Cubit tests and lint rules |

There are deliberately few. The Docker client, charts, markdown renderer, code
highlighter and select menu are written in this repo.

### Conventions

- New features get a model in `lib/models`, a cubit with an immutable state in
  `lib/state`, and a page in `lib/ui/pages`. Anything that touches the machine
  goes behind an interface in `lib/data` with a stub.
- Use theme tokens (`context.status`, `context.accentText`) and `cardDecoration`
  instead of raw colours.
- Reuse `Callout`, `SelectMenu`, `StatusPill` and the skeletons before writing a
  new widget.
- Keep `flutter analyze` at zero issues.
- Check layouts at 375, 768 and 1440 px, in light and dark.

## Testing

```sh
flutter test
```

The default run needs no daemon: it uses fakes (`test/fakes.dart`) for the Docker
API and the Hub API, and fake runners for every command-line tool. It covers
parsing, polling and cubit behaviour, charts, markdown, the terminal, page
rendering (including phone widths), the machine and browser sign-in, and the
host pages.

Some suites talk to something real, and skip themselves unless asked:

| Variable | Runs |
| --- | --- |
| `DOCKER_TEST_CONTAINER=<name>` | Start and kill against an existing container you name. Never creates or removes anything. |
| `DOCKER_TEST_MANAGE=1` | Full lifecycle and exec sessions on `zz-docker-monitor-*` resources it creates and removes itself. |
| `DOCKER_TEST_HUB=1` | Live Docker Hub search. Needs internet, sends no credentials. |

`test/docker_socket_test.dart` uses the real local daemon read-only and skips when
no socket exists. Linux-only tests skip on other platforms. A normal run reports
some skipped tests for these reasons.

## Building and packaging

### Linux release bundle

```sh
flutter build linux --release
# -> build/linux/x64/release/bundle/systems
```

### Debian package

```sh
flutter build linux --release
bash tool/package_deb.sh          # -> dist/sysdeck_<version>_amd64.deb
```

The version comes from `pubspec.yaml`. The script:

- stages the bundle under `/opt/sysdeck` and links `/usr/bin/sysdeck`;
- installs the logo as SVG and as 16 to 512 px PNGs, plus a `.desktop` entry;
- works out `Depends:` from the shared libraries the build actually links
  (`readelf`), so build on the oldest distribution you want to support;
- writes `md5sums`, and `postinst` and `postrm` scripts that refresh the menu and
  icon caches and never fail the install;
- prints a hint after install if the Docker socket is missing or unreadable.

Check a built package with `dpkg-deb -I dist/sysdeck_*.deb` and
`dpkg-deb -c dist/sysdeck_*.deb`.

### Other platforms

`flutter build macos`, `flutter build windows` and `flutter build apk` use the
standard Flutter scaffolds. Docker over a unix socket and the computer pages are
not available there; see [Platform support](#platform-support).

## Troubleshooting

| Symptom | Likely cause and fix |
| --- | --- |
| "Permission denied" for the Docker socket | Your user is not in the `docker` group. Run `sudo usermod -aG docker $USER`, then sign out and back in. |
| "Cannot connect" and the daemon is running | The socket is elsewhere (rootless Docker, Colima, Docker Desktop). Set the path in Settings → Docker host and use **Test connection**. |
| A remote host never connects | Port 2375 is closed, or the daemon is not listening on TCP. Prefer an SSH tunnel to the socket, or TLS. |
| Stale-data banner | The daemon stopped answering. Sysdeck keeps the last data on screen and retries. |
| Logs page shows only your own messages | The account cannot read the whole journal. Add it to `adm` or `systemd-journal`. The page shows the exact command (`sudo usermod -aG systemd-journal $USER`). |
| "Continue in browser" is missing | Browser sign-in needs Linux, the `docker` CLI and `script`. Use **Use an access token instead**. |
| Signed in on this computer but the app shows nobody | The login uses a credential helper that is not installed, or its entry is OAuth bookkeeping only. Run `docker login` again, or sign in from the app. |
| MCP page says the toolkit is unavailable | It needs a local socket and the `docker mcp` plugin. Docker Desktop includes it. |
| Build and Compose Up are disabled | They need the `docker` CLI and a local socket. They are not offered for TLS or remote hosts. |

## Known limitations

- **Docker Desktop only features are not included:** Extensions, Scout and
  AI/Models, which rely on Docker Desktop's own backend. The same goes for its
  resource limits, file sharing, proxies, Offload, notifications and update
  settings. Turning a Kubernetes cluster on or off is also Docker Desktop's, kind's
  or minikube's job; Sysdeck shows its status and lets you hide system pods.
- **Computer pages are Linux only.** macOS and Windows get the Docker half of the
  app only.
- **Windows named pipes** are not supported by `dart:io`, so Docker on Windows
  needs a TCP host.
- **Browser sign-in is Linux only** for now.
- **"All categories" on the Hub page is a view, not the default.** The page still
  opens on your repositories (signed in) or official images.
- **The packaged build targets amd64 Debian and Ubuntu.** Other formats (rpm,
  AppImage, Flatpak) are not produced.

## Contributing

Contributions are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) for setup,
conventions and the pull request checklist, and follow the
[Code of Conduct](CODE_OF_CONDUCT.md). In short:

1. Run `flutter analyze` and `flutter test`. Both must be clean.
2. Add or update tests with the change. Prefer fakes over a real daemon.
3. Keep destructive actions behind a confirmation that names the target.
4. Check 375, 768 and 1440 px in both themes, and the keyboard.
5. Keep secrets out of logs, tests and commits.

Report security problems privately; see [SECURITY.md](SECURITY.md). Changes are
tracked in [CHANGELOG.md](CHANGELOG.md).

## Licence

Sysdeck is released under the [MIT licence](LICENSE). Bundled fonts and
dependencies keep their own licences; see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Docker is a trademark of Docker, Inc. Sysdeck uses the public Docker Engine API
and the public Docker Hub API and is not affiliated with Docker, Inc.
