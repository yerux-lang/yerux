#!/usr/bin/env bash
# The Windows x86-64 archive: yerux-self-VERSION-windows-x86_64.zip and its checksum, cross-built on Linux from the
# signed seed. The release workflow attaches it to the release after it has been installed and used on Windows.
#   tools/build_release_windows.sh OUTPUT_DIR [BUNDLE]   BUNDLE: a directory tools/build_windows_selfhost.sh wrote
set -euo pipefail
umask 022
if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "usage: $0 OUTPUT_DIR [BUNDLE]" >&2
  exit 2
fi
out=$(realpath -m -- "$1")
bundle=
if [[ $# == 2 ]]; then bundle=$(realpath -e -- "$2"); fi
cd "$(dirname "$0")/.."
version=$(cat VERSION)
name="yerux-self-$version-windows-x86_64"
epoch=${SOURCE_DATE_EPOCH:-$(git log -1 --format=%ct)}
[[ $epoch =~ ^[0-9]+$ ]] || { echo 'invalid SOURCE_DATE_EPOCH' >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
if [[ -z $bundle ]]; then
  bundle=$work/bundle
  bash tools/build_windows_selfhost.sh "$bundle"
fi
mkdir -p "$work/$name/docs"
cp -R "$bundle/." "$work/$name/"
# the loader of `--target wasm32-web` modules; the Windows compiler does not write them, it ships for those built elsewhere
mkdir -p "$work/$name/wasm"
install -m 644 tools/wasm/yerux.mjs "$work/$name/wasm/yerux.mjs"
# a 64-bit PE compiler
[[ $(head -c2 "$work/$name/yerux.exe") == MZ ]] || { echo "not a Windows program: $name/yerux.exe" >&2; exit 1; }
install -m 644 VERSION README.md SPEC.md CHANGELOG.md LICENSE-MIT LICENSE-APACHE "$work/$name/"
install -m 644 docs/{WINDOWS,GUIDE,STDLIB,ERRORS,DESIGN-IOS-WEB}.md "$work/$name/docs/"
mkdir -p "$out"
# sorted members with fixed times and modes, so that the same files give the same bytes
python3 -I - "$work" "$name" "$out/$name.zip" "$epoch" <<'PY'
import pathlib, sys, time, zipfile
work, name, target, epoch = sys.argv[1:]
root = pathlib.Path(work)
stamp = time.gmtime(max(int(epoch), 315532800))[:6]  # ZIP has no dates before 1980
with zipfile.ZipFile(target, "w") as archive:
    for path in sorted((root / name).rglob("*"), key=lambda p: p.as_posix()):
        if path.is_file():
            info = zipfile.ZipInfo(path.relative_to(root).as_posix(), stamp)
            info.external_attr = (0o755 if path.suffix == ".exe" else 0o644) << 16
            archive.writestr(info, path.read_bytes(), zipfile.ZIP_DEFLATED, 9)
PY
(cd "$out" && sha256sum "$name.zip" >"$name.zip.sha256")
install -m 644 VERSION "$out/VERSION"
echo "built $out/$name.zip"
