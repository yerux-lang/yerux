#!/usr/bin/env bash
# Package and verify a native Linux x86-64 selfhost installation for offline bootstrap.

binary_seed_stages=(lexer parser resolve lower x64 a64 fmt yerux-self package_tool)
native_install_stages=("${binary_seed_stages[@]}" lsp native)
# `codegen` (the native stage) is only in seeds up to 2.2.0: still accepted and packed when present, never built.
optional_seed_stages=(codegen lsp native)

seed_fail() {
  printf 'binary seed: %s\n' "$*" >&2
  return 1
}

seed_manifest() (
  set -euo pipefail
  export LC_ALL=C
  local root=$1 version=$2 commit=$3 stage header machine
  cd "$root" || return 1
  [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+([+-][0-9A-Za-z.+-]+)?$ ]] ||
    { seed_fail 'invalid version'; return 1; }
  [[ $commit =~ ^[0-9a-f]{40}$ ]] || { seed_fail 'expected a full source commit'; return 1; }
  local special
  special=$(find . ! -type d ! -type f -print -quit) || return 1
  [[ -z $special ]] || { seed_fail 'expected only regular files and directories'; return 1; }
  [[ -s runtime/native-library.ast && -d runtime/std ]] || { seed_fail 'native runtime is incomplete'; return 1; }
  # Keep existing format-1 seeds usable.
  local stages=("${binary_seed_stages[@]}")
  for stage in "${optional_seed_stages[@]}"; do
    if [[ -e $stage ]]; then stages+=("$stage"); fi
  done
  for stage in "${stages[@]}"; do
    [[ -f $stage && -x $stage ]] || { seed_fail "missing executable $stage"; return 1; }
    header=$(od -An -tx1 -N7 "$stage" | tr -d ' \n') || return 1
    machine=$(od -An -tx1 -j18 -N2 "$stage" | tr -d ' \n') || return 1
    [[ $header == 7f454c46020101 && $machine == 3e00 ]] || { seed_fail "$stage is not an x86-64 ELF"; return 1; }
  done
  printf 'format=1\ntarget=x86_64-linux\nversion=%s\nsource=%s\nrecipe=native-bootstrap-v1\n' "$version" "$commit"
  find . -type f ! -path ./MANIFEST -print0 | sort -z | xargs -0 sha256sum
)

verify_binary_seed() {
  local root=$1 expected=$2 actual
  local -a metadata
  [[ $expected =~ ^[0-9a-f]{64}$ ]] || { seed_fail 'expected a pinned SHA-256 of MANIFEST'; return 1; }
  [[ -f $root/MANIFEST && ! -L $root/MANIFEST ]] || { seed_fail 'missing MANIFEST'; return 1; }
  actual=$(sha256sum <"$root/MANIFEST") || return 1
  [[ ${actual%% *} == "$expected" ]] || { seed_fail 'MANIFEST SHA-256 mismatch'; return 1; }
  mapfile -tn 5 metadata <"$root/MANIFEST"
  [[ ${#metadata[@]} == 5 && ${metadata[0]} == format=1 &&
    ${metadata[1]} == target=x86_64-linux && ${metadata[4]} == recipe=native-bootstrap-v1 ]] ||
    { seed_fail 'unsupported manifest format, target or recipe'; return 1; }
  # The manifest is canonical. Regenerating it also catches unlisted files and
  # avoids treating untprevious compilered filenames in it as paths to open.
  cmp -s "$root/MANIFEST" <(seed_manifest "$root" "${metadata[2]#version=}" "${metadata[3]#source=}") ||
    seed_fail 'seed contents differ from MANIFEST'
}

unpack_signed_binary_seed() (
  # every step is checked by hand: bash ignores `set -e` in a function called as part of `||` or `if`, and a
  # skipped signature check must never reach the `mv`
  set -euo pipefail
  local archive=$1 signature=$2 public_key=$3 digest=$4 output=$5 work
  [[ ! -e $output && ! -L $output ]] || seed_fail 'output already exists' || return 1
  [[ $public_key =~ ^ssh-ed25519[[:blank:]]+[A-Za-z0-9+/]+=*$ ]] ||
    seed_fail 'expected a pinned ssh-ed25519 public key without a comment' || return 1
  work=$(mktemp -d) || return 1
  trap 'rm -rf -- "$work"' EXIT
  # Verify and extract the same bytes from a private copy.
  cp -- "$archive" "$work/archive.tar.gz" || return 1
  printf 'yerux-seed namespaces="yerux-binary-seed-v1" %s\n' "$public_key" >"$work/allowed_signers" || return 1
  ssh-keygen -Y verify -f "$work/allowed_signers" -I yerux-seed \
    -n yerux-binary-seed-v1 -s "$signature" <"$work/archive.tar.gz" >&2 || return 1
  mkdir "$work/seed" || return 1
  python3 -I - "$work/archive.tar.gz" "$work/seed" <<'PY' || return 1
import sys
import tarfile
from pathlib import PurePosixPath

with tarfile.open(sys.argv[1], "r:gz") as archive:
    seen = set()
    for member in archive:
        path = PurePosixPath(member.name)
        if (path.is_absolute() or ".." in path.parts or path in seen
                or not (member.isfile() or member.isdir())):
            sys.exit(f"binary seed: unsafe or duplicate archive member: {member.name!r}")
        seen.add(path)
        archive.extract(member, sys.argv[2], filter="data")
PY
  verify_binary_seed "$work/seed" "$digest" || return 1
  mv -T -- "$work/seed" "$output"
)

pack_binary_seed() (
  set -euo pipefail
  local installation=$1 output=$2 version=$3 commit=$4 work stage
  [[ ! -e $output && ! -L $output ]] || seed_fail 'output already exists'
  work=$(mktemp -d)
  trap 'rm -rf -- "$work"' EXIT
  mkdir -p "$work/runtime"
  for stage in "${binary_seed_stages[@]}"; do
    install "$installation/$stage" "$work/$stage"
  done
  for stage in "${optional_seed_stages[@]}"; do
    if [[ -f $installation/$stage ]]; then install "$installation/$stage" "$work/$stage"; fi
  done
  cp -RP -- "$installation/runtime/"prelude_*.yx "$installation/runtime/native-library.ast" \
    "$installation/runtime/std" "$work/runtime/"
  # older installations have no VERSION
  if [[ -f $installation/runtime/VERSION ]]; then cp -- "$installation/runtime/VERSION" "$work/runtime/"; fi
  seed_manifest "$work" "$version" "$commit" >"$work/MANIFEST"
  mv -T -- "$work" "$output"
  sha256sum "$output/MANIFEST"
)

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  set -euo pipefail
  if [[ $# == 5 && $1 == pack ]]; then
    pack_binary_seed "$2" "$3" "$4" "$5"
  elif [[ $# == 3 && $1 == verify ]]; then
    verify_binary_seed "$2" "$3"
  elif [[ $# == 6 && $1 == unpack-signed ]]; then
    unpack_signed_binary_seed "$2" "$3" "$4" "$5" "$6"
  else
    printf 'usage: %s pack NATIVE_INSTALL SEED_DIR VERSION SOURCE_COMMIT\n' "$0" >&2
    printf '       %s verify SEED_DIR MANIFEST_SHA256\n' "$0" >&2
    printf '       %s unpack-signed ARCHIVE SIGNATURE ED25519_PUBLIC_KEY MANIFEST_SHA256 SEED_DIR\n' "$0" >&2
    exit 2
  fi
fi
