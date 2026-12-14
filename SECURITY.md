# Security policy

## Reporting a vulnerability

Please do not open a public issue for a security problem.

Report it privately through GitHub: **Security → Report a vulnerability** on the
repository. Include what you found, the steps to reproduce it, the affected
version, and the impact you expect. If private reporting is unavailable, open an
issue that says only "security report, please contact me" and leave out details;
a maintainer will reach out.

You can expect an acknowledgement within a week and a fix or a plan within 30
days, depending on severity. Reporters are credited unless they ask otherwise.

## Supported versions

Only the latest release receives security fixes.

## What matters most here

Sysdeck can reach the Docker daemon, which is equivalent to root on that host,
and can read system information. Reports in these areas are especially useful:

- **Credentials.** Anything that writes, logs, transmits or exposes registry
  credentials or MCP secret values. Registry logins are meant to stay in memory.
- **Command execution.** Argument or shell injection through container names,
  image names, paths or any text that reaches a command line.
- **Daemon access.** Unintended exposure of the Docker socket or TCP endpoints,
  or TLS verification being skipped.
- **Destructive actions** happening without the confirmation the interface
  promises.
- **Packaging.** The `.deb` scripts running with more access than needed.

## For users

- Do not expose Docker's plain TCP port 2375. Use TLS or an SSH tunnel.
- Add your user to the `docker` group only if you accept that it is root-equivalent.
- Download releases only from this repository's releases page and check the
  `md5sums` with `debsums` after installing.
