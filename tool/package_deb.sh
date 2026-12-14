#!/usr/bin/env bash
# Builds dist/sysdeck_<version>_amd64.deb from the Linux release bundle.
# The version comes from pubspec.yaml; pre-releases use ~ in the package version.
# Usage: flutter build linux --release && tool/package_deb.sh
set -euo pipefail
PATH="$PATH:/sbin:/usr/sbin"  # ldconfig
cd "$(dirname "$0")/.."

bundle=build/linux/x64/release/bundle
[ -x "$bundle/systems" ] || { echo "Run: flutter build linux --release" >&2; exit 1; }

# 1.2.0, or a pre-release such as 1.2.0-beta.1. The "+build" part is dropped.
version=$(sed -n 's/^version: *\([^+ ]*\).*/\1/p' pubspec.yaml)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-(alpha|beta|rc)(\.[0-9]+)?)?$ ]] \
  || { echo "pubspec.yaml version '$version' is not X.Y.Z or X.Y.Z-(alpha|beta|rc).N" >&2; exit 1; }
# Debian sorts 1.2.0~beta.1 before 1.2.0, so a stable release upgrades a beta.
# A "-" would sort it after.
debversion=${version/-/\~}
pkg=sysdeck
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

install -d "$stage/DEBIAN" "$stage/opt/$pkg" "$stage/usr/bin" \
  "$stage/usr/share/applications" "$stage/usr/share/icons/hicolor/scalable/apps"
cp -a "$bundle/." "$stage/opt/$pkg/"
ln -s "/opt/$pkg/systems" "$stage/usr/bin/$pkg"

# The logo, scalable and as PNGs for launchers that do not read SVG.
here="$(cd "$(dirname "$0")/.." && pwd)"
cp "$here/assets/logo/sysdeck.svg" "$stage/usr/share/icons/hicolor/scalable/apps/$pkg.svg"
for n in 16 24 32 48 64 128 256 512; do
  install -d "$stage/usr/share/icons/hicolor/${n}x${n}/apps"
  cp "$here/assets/logo/sysdeck-$n.png" "$stage/usr/share/icons/hicolor/${n}x${n}/apps/$pkg.png"
done

cat > "$stage/usr/share/applications/$pkg.desktop" <<DESK
[Desktop Entry]
Type=Application
Name=Sysdeck
Comment=Monitor this computer and manage Docker
Exec=/opt/$pkg/systems
Icon=$pkg
Terminal=false
GenericName=System and container dashboard
Categories=Development;
Keywords=docker;containers;images;compose;monitor;
StartupNotify=true
StartupWMClass=io.github.xi6th.sysdeck
DESK

# Runtime packages: the shared libraries the app links directly (readelf
# NEEDED), minus those it bundles. Transitive ones come in through these.
needed=$(
  for f in "$bundle/systems" "$bundle"/lib/*.so; do readelf -d "$f"; done |
    sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' | sort -u
)
deps=$(
  for lib in $needed; do
    [ -e "$bundle/lib/$lib" ] && continue
    path=$(ldconfig -p | awk -v l="$lib" '$1==l && /x86-64/ {print $NF; exit}')
    [ -n "$path" ] || continue
    dpkg -S "$(readlink -f "$path")" 2>/dev/null | head -1 | cut -d: -f1
  done | sort -u | tr '\n' ',' | sed 's/,$//; s/,/, /g'
)
[ -n "$deps" ] || { echo "Could not work out dependencies" >&2; exit 1; }

size=$(du -sk "$stage/opt" "$stage/usr" | awk '{s+=$1} END {print s}')
cat > "$stage/DEBIAN/control" <<CTL
Package: $pkg
Version: $debversion
Architecture: amd64
Maintainer: The Sysdeck authors <noreply@localhost>
Section: utils
Priority: optional
Installed-Size: $size
Depends: $deps
Recommends: xdg-utils, docker-ce-cli
Replaces: docker-monitor
Conflicts: docker-monitor
Description: Monitor this computer and manage Docker from one desktop app
 Live CPU, memory, disks, sensors, processes, security checks and system
 logs, plus Docker containers, images, volumes, networks, Compose projects
 and Docker Hub search. Not affiliated with Docker, Inc.
CTL

cat > "$stage/DEBIAN/postinst" <<'POST'
#!/bin/sh
set -e
if [ "$1" = configure ]; then
  # Refresh the app menu and icon caches; never fail the install over it.
  command -v update-desktop-database >/dev/null && update-desktop-database -q /usr/share/applications || true
  command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
  if [ ! -S /var/run/docker.sock ] || [ ! -r /var/run/docker.sock ]; then
    echo "Sysdeck: the Docker socket is missing or unreadable for some users."
    echo "Add your user to the 'docker' group (then log in again) to monitor local Docker."
  fi
fi
exit 0
POST
cat > "$stage/DEBIAN/postrm" <<'POSTRM'
#!/bin/sh
set -e
case "$1" in
  remove|purge)
    command -v update-desktop-database >/dev/null && update-desktop-database -q /usr/share/applications || true
    command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
    ;;
esac
exit 0
POSTRM
chmod 755 "$stage/DEBIAN/postinst" "$stage/DEBIAN/postrm"

# Checksums of every installed file, for `debsums` / `dpkg --verify`.
(cd "$stage" && find opt usr -type f | sort | xargs md5sum > DEBIAN/md5sums)

find "$stage" -type d -exec chmod 755 {} +
find "$stage" -type f ! -perm -u+x -exec chmod 644 {} +
chmod 755 "$stage/opt/$pkg/systems"
mkdir -p dist
out="dist/${pkg}_${version}_amd64.deb"
dpkg-deb --root-owner-group -Zxz --build "$stage" "$out" >/dev/null
echo "$out"
