#!/usr/bin/env bash
# Builds the release package in an Ubuntu 24.04 container, from a clean copy of a commit:
#   build/ascii-deep-space_<version>_amd64.deb and its .sha256
# Usage: Linux/build-release.sh <version> [commit]     (default commit: HEAD)
#
# Why a container: a package built on a newer Ubuntu links against its newer glibc (26.10 has
# 2.44) and does not start on 24.04 (2.39), although it installs there. Built on 24.04, the
# same package runs on 24.04 and on 26.04 / 26.10. Needs Docker; SWIFT_IMAGE picks the image.
set -euo pipefail

VERSION="${1:?usage: Linux/build-release.sh <version> [commit]}"
COMMIT="${2:-HEAD}"
SWIFT_IMAGE="${SWIFT_IMAGE:-swift:6.4.3-noble}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PKG="ascii-deep-space_${VERSION}_amd64.deb"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
git -C "$ROOT" archive "$COMMIT" | tar -x -C "$WORK"

docker run --rm -v "$WORK:/src" -e VERSION="$VERSION" -e HOST="$(id -u):$(id -g)" "$SWIFT_IMAGE" bash -c '
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq libsdl2-dev libsdl2-ttf-dev dpkg-dev binutils >/dev/null
cd /src
Linux/build-deb.sh "$VERSION"
chown -R "$HOST" /src'

mkdir -p "$ROOT/build"
cp "$WORK/build/$PKG" "$ROOT/build/$PKG"
cd "$ROOT/build"
sha256sum "$PKG" > "$PKG.sha256"

# The glibc the binary needs must be one 24.04 has.
dpkg-deb --fsys-tarfile "$PKG" | tar -xO ./usr/bin/ascii-deep-space > "$WORK/bin"
NEEDS="$(objdump -T "$WORK/bin" | grep -oE 'GLIBC_[0-9.]+' | sort -Vu | tail -1)"
echo "$ROOT/build/$PKG (needs $NEEDS; Ubuntu 24.04 has GLIBC_2.39)"
