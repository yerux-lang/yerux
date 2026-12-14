#!/usr/bin/env bash
# Build the release archives. Usage: scripts/release.sh [outdir]
# By default this needs neither Rust nor cc: it rebuilds the compiler from the signed seed pinned in selfhost/seed.pin
# (tools/build_release_selfhost.sh) and packs yerux-self-VERSION-linux-{x86_64,aarch64}.tar.gz with their checksums.
# YERUX_RELEASE_SELFHOST_DIR packs an installation you already built (x86-64 only).
# Legacy, until 3.0.0: the Rust archives. scripts/release.sh [outdir] [rust-target] with YERUX_RELEASE_RUST=1 builds
# the compiler with cargo; YERUX_RELEASE_BIN packs a Rust binary you already built.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-dist}"
target="${2:-}"
version="$(cat VERSION)"
if [[ ! "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc[1-9][0-9]*)?$ ]] ||
   ! grep -Fxq "## $version" CHANGELOG.md; then
  echo "VERSION must contain a valid release version listed in CHANGELOG.md" >&2
  exit 1
fi
if [[ -z ${YERUX_RELEASE_SELFHOST_DIR:-} && ( -n ${YERUX_RELEASE_BIN:-} || -n ${YERUX_RELEASE_RUST:-} ) ]]; then
  cargo_version="$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml)"
  if [[ "$version" != "$cargo_version" ]]; then
    echo "VERSION and Cargo.toml must agree on the release version" >&2
    exit 1
  fi
fi

epoch=${SOURCE_DATE_EPOCH:-}
if [[ -z "$epoch" ]]; then
  epoch=0
  if [[ -e .git ]]; then
    epoch="$(git log -1 --format=%ct 2>/dev/null || printf '0')"
  fi
fi
if [[ ! "$epoch" =~ ^[0-9]+$ ]]; then
  echo "SOURCE_DATE_EPOCH must be an integer timestamp in seconds since the Unix epoch" >&2
  exit 1
fi

if [[ -z ${YERUX_RELEASE_SELFHOST_DIR:-} && -z ${YERUX_RELEASE_BIN:-} && -z ${YERUX_RELEASE_RUST:-} ]]; then
  if [[ -n $target ]]; then
    echo "release target $target is for the Rust archives: set YERUX_RELEASE_RUST=1 (needs cargo)" >&2
    exit 2
  fi
  mapfile -t seed < <(bash tools/fetch_seed.sh)
  [[ ${#seed[@]} == 3 ]] || { echo "no signed seed (tools/fetch_seed.sh failed)" >&2; exit 1; }
  SOURCE_DATE_EPOCH=$epoch bash tools/build_release_selfhost.sh "${seed[0]}" "${seed[1]}" "${seed[2]}" "$out"
  echo "built $out"
  (cd "$out" && cat ./*.sha256)
  exit 0
fi

runner=()
case "$target" in
  "")
    os="$(uname -s | tr 'A-Z' 'a-z')"
    arch="$(uname -m)"
    ;;
  x86_64-unknown-linux-musl|aarch64-unknown-linux-musl)
    os=linux
    arch="${target%%-*}"
    if [[ "$(uname -s):$(uname -m)" != "Linux:$arch" ]]; then
      runner=("qemu-$arch")
      command -v "${runner[0]}" >/dev/null
    fi
    ;;
  *)
    echo "unsupported release target: $target" >&2
    exit 2
    ;;
esac

bin="${YERUX_RELEASE_BIN:-}"
selfhost="${YERUX_RELEASE_SELFHOST_DIR:-}"
if [[ -n "$selfhost" ]]; then
  if [[ -n "$bin" || "$os:$arch:$(uname -s):$(uname -m)" != linux:x86_64:Linux:x86_64 ]]; then
    echo 'selfhost release needs a native x86-64 Linux installation and host' >&2
    exit 2
  fi
elif [[ -z "$bin" ]]; then
  command -v cargo >/dev/null || { echo "YERUX_RELEASE_RUST needs cargo" >&2; exit 2; }
  if [[ -z "$target" ]]; then
    cargo build --release --locked
    bin="${CARGO_TARGET_DIR:-target}/release/yerux"
  else
    CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER=rust-lld \
      CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_LINKER=rust-lld \
      cargo build --release --locked --target "$target"
    bin="${CARGO_TARGET_DIR:-target}/$target/release/yerux"
  fi
fi
name="yerux-$version-$os-$arch"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
if [[ -n "$selfhost" ]]; then
  name="yerux-self-$version-$os-$arch"
  source selfhost/binary-seed.sh
  mkdir -m 755 "$stage/$name"
  commit=${YERUX_RELEASE_SOURCE_COMMIT:-$(git rev-parse HEAD)}
  pack_binary_seed "$selfhost" "$stage/$name/bin" "$version" "$commit" >/dev/null
  find "$stage/$name/bin" -type d -exec chmod 755 {} +
  find "$stage/$name/bin" -type f -exec chmod 644 {} +
  for executable in "${native_install_stages[@]}"; do
    if [[ -f $stage/$name/bin/$executable ]]; then chmod 755 "$stage/$name/bin/$executable"; fi
  done
  bin="$stage/$name/bin/yerux-self"
else
  reported="$("${runner[@]}" "$bin" --version)"
  if [[ "$reported" != "yerux $version" ]]; then
    echo "binary reports '$reported', expected 'yerux $version'" >&2
    exit 1
  fi
fi
if [[ -n "$target" || -n "$selfhost" ]]; then
  printf 'fn main() { print("release smoke") }\n' > "$stage/smoke.yx"
  flags=()
  if [[ -z "$selfhost" ]]; then flags+=(--native); fi
  "${runner[@]}" "$bin" build "$stage/smoke.yx" "${flags[@]}" -o "$stage/smoke"
  [[ "$("${runner[@]}" "$stage/smoke")" == "release smoke" ]]
fi

# Use the selected target's native backend so the formatter needs no system C toolchain.
formatter="yerux-fmt-$version"
if [[ -n "$selfhost" ]]; then
  "$bin" fmt --stdout tests/fmt/ugly.yx > "$stage/formatted.yx"
  cmp tests/fmt/ugly.expected "$stage/formatted.yx"
elif [[ "$os" == linux ]]; then
  "${runner[@]}" "$bin" build selfhost/fmt.yx --native -o "$stage/$formatter"
  "${runner[@]}" "$stage/$formatter" tests/fmt/ugly.yx > "$stage/formatted.yx"
  cmp tests/fmt/ugly.expected "$stage/formatted.yx"
fi

(
  umask 022
  mkdir -p "$stage/$name/bin" "$stage/$name/docs"
  if [[ -z "$selfhost" ]]; then
    install -m 755 "$bin" "$stage/$name/bin/yerux"
    install -m 755 install.sh "$stage/$name/install.sh"
    if [[ "$os" == linux ]]; then
      install -m 755 "$stage/$formatter" "$stage/$name/bin/$formatter"
    fi
  fi
  if [[ -n "$selfhost" ]]; then install -m 755 install.sh "$stage/$name/install.sh"; fi
  install -m 644 VERSION README.md SPEC.md CHANGELOG.md LICENSE-MIT LICENSE-APACHE "$stage/$name/"
  install -m 644 docs/{GUIDE,STDLIB,ERRORS,ITERATORS,GENERICS,CLONE,ARRAYS,RELEASING,SELFHOST}.md "$stage/$name/docs/"
)
mkdir -p "$out"
cp VERSION "$out/VERSION"
env -u TAR_OPTIONS LC_ALL=C tar -C "$stage" --format=ustar --sort=name --mtime="@$epoch" \
  --owner=0 --group=0 --numeric-owner -cf - "$name" |
  env -u GZIP gzip -n >"$out/$name.tar.gz"
(cd "$out" && sha256sum "$name.tar.gz" > "$name.tar.gz.sha256")
echo "built $out/$name.tar.gz"
cat "$out/$name.tar.gz.sha256"
