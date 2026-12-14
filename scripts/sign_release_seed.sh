#!/usr/bin/env bash
# Pack and sign the next bootstrap seed from a tagged selfhost release bundle.
set -euo pipefail
if [[ $# != 2 ]]; then
  echo "usage: $0 DIST_DIR SEED_OUTPUT_DIR" >&2
  exit 2
fi
dist=$(realpath -e -- "$1")
out=$(realpath -m -- "$2")
cd "$(dirname "$0")/.."

version=$(<VERSION)
commit=$(git rev-parse --verify "refs/tags/v$version^{commit}")
[[ $(git rev-parse HEAD) == "$commit" && -z $(git status --porcelain --untracked-files=no) ]] ||
  { echo "check out v$version with clean tracked files before signing" >&2; exit 1; }
git verify-tag "v$version"
[[ ! -e $out && ! -L $out ]] || { echo "output already exists: $out" >&2; exit 1; }
cmp VERSION "$dist/VERSION"
name="yerux-self-$version-linux-x86_64"
archive="$name.tar.gz"

mkdir -p -- "$(dirname "$out")"
work=$(mktemp -d "$(dirname "$out")/.yerux-release-seed.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
# Verify exactly the named bundle before reading it. Copy it so extraction uses the checked bytes.
cp -- "$dist/$archive" "$work/$archive"
(cd "$work" && sha256sum -- "$archive") | cmp - "$dist/$archive.sha256"
tar -xzf "$work/$archive" -C "$work" -- "$name/bin" "$name/VERSION"
cmp VERSION "$work/$name/VERSION"
cmp VERSION "$work/$name/bin/runtime/VERSION"

bash selfhost/binary-seed.sh pack "$work/$name/bin" "$work/seed" "$version" "$commit"
mkdir "$work/signed"
export SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-$(git show -s --format=%ct "$commit")}
export YERUX_PUBLIC_KEY="$PWD/keys/yerux-seed.pub"
bash tools/sign_seed.sh "$work/seed" "$work/signed/seed.tar.gz"
read -r digest _ < <(sha256sum "$work/seed/MANIFEST")
bash tools/verify_seed.sh "$work/signed/seed.tar.gz" "$digest" "$work/verified"
mv -T -- "$work/signed" "$out"
printf 'signed seed: %s/seed.tar.gz\nmanifest sha256: %s\n' "$out" "$digest"
