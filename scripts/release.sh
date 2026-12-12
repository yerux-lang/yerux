#!/usr/bin/env bash
# Build a release archive. Usage: scripts/release.sh [outdir] [rust-target]
# YERUX_RELEASE_BIN or YERUX_RELEASE_SELFHOST_DIR select a prebuilt distribution.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-dist}"
target="${2:-}"
version="$(cat VERSION)"
cargo_version="$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml)"
if [[ ! "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc[1-9][0-9]*)?$ ]] ||
   [[ "$version" != "$cargo_version" ]] || ! grep -Fxq "## $version" CHANGELOG.md; then
  echo "VERSION, Cargo.toml and CHANGELOG.md must agree on the release version" >&2
  exit 1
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
