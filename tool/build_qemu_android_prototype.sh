#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TERMUX_DIR="${1:-$ROOT/build/termux-packages}"
OUT_DIR="${2:-$ROOT/build/qemu-android-prototype}"
MODE="${3:-all}"
PIN_FILE="$ROOT/ci/termux-packages-revision.txt"
EXPECTED_REV="$(grep -v '^#' "$PIN_FILE" | tr -d '[:space:]')"

if [[ ! -d "$TERMUX_DIR/.git" ]]; then
  echo "Expected a checked-out Termux packages repository at $TERMUX_DIR" >&2
  exit 2
fi
ACTUAL_REV="$(git -C "$TERMUX_DIR" rev-parse HEAD)"
if [[ "$ACTUAL_REV" != "$EXPECTED_REV" ]]; then
  echo "Termux packages checkout is not pinned revision $EXPECTED_REV (found $ACTUAL_REV)" >&2
  exit 2
fi

RECIPE="$TERMUX_DIR/packages/qemu-system-x86-64-headless/build.sh"
grep -Fq 'TERMUX_PKG_VERSION="1:11.1.4"' "$RECIPE" || {
  echo "Pinned QEMU version differs from the reviewed recipe; update the pin deliberately." >&2
  exit 2
}
grep -Fq 'TERMUX_PKG_SHA256=2ec793f6eb71425797906837e05f7539df2ba580810d5bcfcbb06f2dc9b07458' "$RECIPE" || {
  echo "Pinned QEMU source checksum differs from the reviewed recipe." >&2
  exit 2
}

BUILDER_IMAGE="androbox-termux-package-builder:${EXPECTED_REV:0:12}"
if [[ "$MODE" == "prepare" || "$MODE" == "all" ]]; then
  echo "Building the pinned Termux package-builder image: $BUILDER_IMAGE"
  docker build --tag "$BUILDER_IMAGE" "$TERMUX_DIR/scripts"
fi
if [[ "$MODE" == "prepare" ]]; then
  exit 0
fi
if [[ "$MODE" != "package" && "$MODE" != "all" ]]; then
  echo "Unknown mode '$MODE'; use prepare, package, or all." >&2
  exit 2
fi
docker image inspect "$BUILDER_IMAGE" >/dev/null

# This builds the Android/Bionic package through Termux's pinned package recipe.
# -I obtains dependencies from the Termux repository; -C enables low-disk cleanup.
(
  cd "$TERMUX_DIR"
  TERMUX_BUILDER_IMAGE_NAME="$BUILDER_IMAGE" \
    ./scripts/run-docker.sh -d ./build-package.sh -I -C -a aarch64 qemu-system-x86-64-headless
)

PACKAGE="$(find "$TERMUX_DIR/output" -type f -name 'qemu-system-aarch64-headless_*.deb' -print -quit)"
if [[ -z "$PACKAGE" ]]; then
  echo "QEMU ARM64 subpackage was not produced." >&2
  find "$TERMUX_DIR/output" -maxdepth 1 -type f -printf '%f\n' >&2 || true
  exit 1
fi

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR/package-root"
# Artifact upload rejects the Debian epoch separator ':' in dpkg filenames.
# Rename the copy only; package metadata and its checksum remain intact.
PACKAGE_NAME="$(basename "$PACKAGE" | tr ':' '_')"
cp "$PACKAGE" "$OUT_DIR/$PACKAGE_NAME"
PACKAGE_COPY="$OUT_DIR/$PACKAGE_NAME"
dpkg-deb --extract "$PACKAGE_COPY" "$OUT_DIR/package-root"
BINARY="$(find "$OUT_DIR/package-root" -type f -name qemu-system-aarch64 -print -quit)"
if [[ -z "$BINARY" ]]; then
  echo "QEMU package contains no qemu-system-aarch64 binary." >&2
  exit 1
fi

ARCH_HEADER="$(readelf -h "$BINARY")"
grep -Fq 'AArch64' <<< "$ARCH_HEADER" || {
  echo "QEMU executable is not an AArch64 ELF." >&2
  exit 1
}
PROGRAM_HEADERS="$(readelf -l "$BINARY")"
grep -Fq '/system/bin/linker64' <<< "$PROGRAM_HEADERS" || {
  echo "QEMU executable does not target Android's Bionic linker." >&2
  echo "$PROGRAM_HEADERS" | grep -F 'interpreter' >&2 || true
  exit 1
}

NEEDED_LIBRARIES="$(readelf -d "$BINARY" | sed -n 's/.*Shared library: \[\([^]]*\)\].*/\1/p' | paste -sd ',' -)"
RUNTIME_PATH="$(readelf -d "$BINARY" | sed -n 's/.*Library \(rpath\|runpath\): \[\([^]]*\)\].*/\2/p' | paste -sd ',' -)"
{
  echo "termuxPackagesRevision=$ACTUAL_REV"
  echo "qemuVersion=11.1.4"
  echo "qemuLicense=GPL-2.0 (per pinned Termux recipe)"
  echo "package=$(basename "$PACKAGE")"
  echo "packageArchitecture=$(dpkg-deb --field "$PACKAGE_COPY" Architecture)"
  echo "packageDepends=$(dpkg-deb --field "$PACKAGE_COPY" Depends)"
  echo "binary=$BINARY"
  echo "binarySha256=$(sha256sum "$BINARY" | cut -d ' ' -f 1)"
  echo "packageSha256=$(sha256sum "$PACKAGE_COPY" | cut -d ' ' -f 1)"
  echo "neededLibraries=$NEEDED_LIBRARIES"
  echo "rpathOrRunpath=$RUNTIME_PATH"
  echo "executionTest=NOT RUN: this workflow only validates Android ELF metadata on a Linux host"
} > "$OUT_DIR/manifest.txt"

cat "$OUT_DIR/manifest.txt"
readelf -h "$BINARY" | grep -E 'Class:|Machine:'
readelf -l "$BINARY" | grep -F 'Requesting program interpreter'
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    echo '## Android ARM64 QEMU prototype'
    echo 'The package was built and its Bionic ELF metadata was checked; the executable was not run on Android.'
    echo
    echo '```text'
    cat "$OUT_DIR/manifest.txt"
    echo '```'
  } >> "$GITHUB_STEP_SUMMARY"
fi
