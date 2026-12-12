#!/usr/bin/env bash
set -euo pipefail

report_failure() {
  local status=$?
  local line="${BASH_LINENO[0]:-unknown}"
  local command="${BASH_COMMAND:-unknown}"
  printf '::error title=QEMU runtime packaging::failed at line %s (exit %s): %s\n' "$line" "$status" "$command"
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    printf '\n> QEMU runtime packaging failed at line `%s`, exit `%s`: `%s`\n' "$line" "$status" "$command" >> "$GITHUB_STEP_SUMMARY"
  fi
  exit "$status"
}
trap report_failure ERR

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${1:-$ROOT/build/qemu-android-prototype}"
CONTAINER_NAME="${CONTAINER_NAME:-termux-package-builder}"
PREFIX="/data/data/com.termux/files/usr"
PACKAGE_ROOT="$OUT_DIR/package-root"
BINARY="$(find "$PACKAGE_ROOT" -type f -name qemu-system-aarch64 -print -quit)"
RUNTIME="$OUT_DIR/runtime"
PREFIX_LIBS="$OUT_DIR/prefix-libs"

if [[ -z "$BINARY" ]]; then
  echo "The unpacked QEMU package has no qemu-system-aarch64 executable." >&2
  exit 1
fi
if ! docker exec "$CONTAINER_NAME" test -d "$PREFIX/lib"; then
  echo "The pinned Termux build container has no runtime dependency prefix at $PREFIX/lib." >&2
  exit 1
fi

rm -rf "$RUNTIME" "$PREFIX_LIBS"
mkdir -p "$RUNTIME/bin" "$RUNTIME/lib" "$RUNTIME/share/qemu" "$PREFIX_LIBS"
echo "Staging QEMU executable from $BINARY"
cp "$BINARY" "$RUNTIME/bin/qemu-system-aarch64"
echo "Copying Android/Bionic dependency library tree from $CONTAINER_NAME:$PREFIX/lib"
docker exec "$CONTAINER_NAME" tar -C "$PREFIX" -chf - lib | tar -xf - -C "$PREFIX_LIBS"
if docker exec "$CONTAINER_NAME" test -d "$PREFIX/share/qemu/keymaps"; then
  echo 'Copying QEMU keymaps'
  docker exec "$CONTAINER_NAME" tar -C "$PREFIX/share/qemu" -chf - keymaps | tar -xf - -C "$RUNTIME/share/qemu"
else
  echo "No keymap tree in $PREFIX/share/qemu/keymaps; checking extracted QEMU package contents."
  find "$PACKAGE_ROOT" -path '*/share/qemu/keymaps' -type d -print
fi

# Resolve the complete ELF DT_NEEDED closure from the Android/Bionic package
# against libraries installed by the pinned Termux build environment. Libraries
# supplied by Android itself are left external. Fail closed on everything else.
SYSTEM_LIBS='libandroid.so libdl.so liblog.so libm.so libc.so libz.so libEGL.so libGLESv1_CM.so libGLESv2.so libOpenSLES.so libVulkan.so libjnigraphics.so libmediandk.so libnativewindow.so libsync.so libvndksupport.so'
queue=("$RUNTIME/bin/qemu-system-aarch64")
declare -A visited=()
declare -A copied=()
index=0
while (( index < ${#queue[@]} )); do
  current="${queue[$index]}"
  ((index += 1))
  [[ -n "${visited[$current]:-}" ]] && continue
  visited["$current"]=1
  while IFS= read -r dependency; do
    [[ -z "$dependency" ]] && continue
    case " $SYSTEM_LIBS " in
      *" $dependency "*) continue ;;
    esac
    [[ -n "${copied[$dependency]:-}" ]] && continue
    source_library="$(find -L "$PREFIX_LIBS" -type f -name "$dependency" -print -quit)"
    if [[ -z "$source_library" ]]; then
      echo "Unresolved non-system QEMU dependency: $dependency" >&2
      exit 1
    fi
    cp -L "$source_library" "$RUNTIME/lib/$dependency"
    copied["$dependency"]=1
    queue+=("$RUNTIME/lib/$dependency")
  done < <(readelf -d "$current" | sed -n 's/.*Shared library: \[\([^]]*\)\].*/\1/p')
done

if [[ ! -d "$RUNTIME/share/qemu/keymaps" ]]; then
  echo "The runtime has no QEMU keymaps. Expected them in the pinned package prefix." >&2
  exit 1
fi

cat > "$RUNTIME/README.txt" <<'EOF'
AndroBox QEMU runtime prototype, Android ARM64 / Bionic.

This component contains QEMU 11.1.4 under GPL-2.0. It is only an engine bundle:
it contains no Android guest kernel or system image and is not itself a running
virtual machine. The release APK sets LD_LIBRARY_PATH to this bundle's lib/;
QEMU data files are under share/qemu/.

Source and build recipe are identified in SOURCE.txt. COPYING.QEMU contains the
license text shipped with the exact QEMU source version.
EOF

COPYING_SOURCE="$(docker exec "$CONTAINER_NAME" sh -c \
  'find /home/builder -type f -path "*/qemu-11.1.4/COPYING" -print -quit' 2>/dev/null || true)"
if [[ -n "$COPYING_SOURCE" ]]; then
  docker exec "$CONTAINER_NAME" cat "$COPYING_SOURCE" > "$RUNTIME/COPYING.QEMU"
elif [[ -f /usr/share/common-licenses/GPL-2 ]]; then
  # Ubuntu runner's canonical GPL-2 text is a reliable fallback when the
  # Termux builder removes its temporary source tree after packaging.
  cp /usr/share/common-licenses/GPL-2 "$RUNTIME/COPYING.QEMU"
else
  echo "Could not provide the GPL-2 license text for the bundled QEMU runtime." >&2
  exit 1
fi
cat > "$RUNTIME/SOURCE.txt" <<'EOF'
Component: QEMU 11.1.4, GPL-2.0
QEMU source archive: https://download.qemu.org/qemu-11.1.4.tar.xz
Android packaging recipe and compatibility patches:
https://github.com/termux/termux-packages/tree/6204623c62367a5a8056e9b2584c2836f940d94e/packages/qemu-system-x86-64-headless
The package is built by the pinned Termux recipe; consult that revision for its
complete build flags and patch set. The AndroBox runtime bundle includes the
QEMU COPYING license text and identifies the corresponding source and recipe.
EOF

{
  echo "qemuVersion=11.1.4"
  echo "termuxPackagesRevision=$(grep -v '^#' "$ROOT/ci/termux-packages-revision.txt" | tr -d '[:space:]')"
  echo "qemuBinarySha256=$(sha256sum "$RUNTIME/bin/qemu-system-aarch64" | cut -d ' ' -f 1)"
  echo "bundledSharedLibraries=${#copied[@]}"
  echo "qemuData=share/qemu/keymaps"
  echo "elfMachine=$(readelf -h "$RUNTIME/bin/qemu-system-aarch64" | sed -n 's/.*Machine: *//p')"
  echo "interpreter=$(readelf -l "$RUNTIME/bin/qemu-system-aarch64" | sed -n 's/.*Requesting program interpreter: \([^]]*\).*/\1/p')"
  echo "executionTest=NOT RUN: Android app sandbox execution is still pending"
} > "$RUNTIME/manifest.txt"
cp "$RUNTIME/manifest.txt" "$OUT_DIR/runtime-manifest.txt"

# Use Python bundled in the pinned builder image only for portable zip creation;
# this also avoids adding another toolchain dependency to the GitHub runner.
docker cp "$RUNTIME" "$CONTAINER_NAME:/tmp/androbox-qemu-runtime"
docker exec "$CONTAINER_NAME" python3 -c 'import os,sys,zipfile; root="/tmp/androbox-qemu-runtime"; target="/tmp/qemu-android-arm64-runtime.zip"; z=zipfile.ZipFile(target,"w",zipfile.ZIP_DEFLATED,compresslevel=6); [(z.write(os.path.join(d,f),os.path.relpath(os.path.join(d,f),root))) for d,_,fs in os.walk(root) for f in fs]; z.close()'
docker cp "$CONTAINER_NAME:/tmp/qemu-android-arm64-runtime.zip" "$OUT_DIR/qemu-android-arm64-runtime.zip"

cat "$OUT_DIR/runtime-manifest.txt"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    echo
    echo '### Relocatable runtime bundle prototype'
    echo 'This bundle resolves Android/Bionic dynamic dependencies, but has not yet been executed inside an AndroBox APK.'
    echo
    echo '```text'
    cat "$OUT_DIR/runtime-manifest.txt"
    echo '```'
  } >> "$GITHUB_STEP_SUMMARY"
fi
