#!/bin/sh
set -eu

die() { printf '%s\n' "$*" >&2; exit 1; }

prefix="${PREFIX:-$HOME/.local}"
selfhost="${YERUX_SELFHOST:-1}"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --prefix)
      [ "$#" -ge 2 ] && [ -n "$2" ] || die "--prefix requires a directory"
      prefix="$2"
      shift
      ;;
    --rust) selfhost=0 ;;
    -h|--help)
      cat <<'HELP'
Usage: install.sh [--prefix DIR] [--rust]
Installs Yerux in DIR/bin (default: ~/.local/bin).
Run from an unpacked release or pipe the script to sh to download a release.
YERUX_VERSION selects a stable release or release candidate (e.g. 1.0.0-rc1).
The default is the latest stable release.

By default, yerux and yerux-self select the native selfhost driver on Linux x86-64 and AArch64.
Use --rust or YERUX_SELFHOST=0 to install the Rust compiler instead.
YERUX_URL and YERUX_SHA256 select and pin a release archive.
For historical releases on x86-64, the installer can use their signed seed:
  YERUX_SEED_URL              the seed archive (its signature is at the same URL + .sig)
  YERUX_SEED_PUBKEY           a file with another trusted ssh-ed25519 key
  YERUX_SEED_MANIFEST_SHA256  also require this digest of the seed's MANIFEST
HELP
      exit 0
      ;;
    *) die "unknown option: $1" ;;
  esac
  shift
done

# ---- look: colors and a spinner only on a real terminal (NO_COLOR / dumb TERM disable them) ----
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; then
  fancy=1
  esc="$(printf '\033')"
  b="${esc}[1m"; g="${esc}[32m"; y="${esc}[33m"; d="${esc}[2m"; z="${esc}[0m"
  v="${esc}[38;5;135m"; bl="${esc}[38;5;33m"; c="${esc}[36m"; r="${esc}[31m"
  ok='✓'; warn='!'
else
  fancy=0
  b=; g=; y=; d=; z=; v=; bl=; c=; r=
  ok='ok'; warn='warning:'
fi

# run "label" command args...: spinner while it runs, then a check mark (or a cross and its status)
run() {
  label="$1"; shift
  if [ "$fancy" = 0 ]; then
    printf '  %s ...\n' "$label"
    "$@"
    return
  fi
  "$@" &
  pid=$!
  i=0
  while kill -0 "$pid" 2>/dev/null; do
    case $((i % 10)) in
      0) f='⠋' ;; 1) f='⠙' ;; 2) f='⠹' ;; 3) f='⠸' ;; 4) f='⠼' ;;
      5) f='⠴' ;; 6) f='⠦' ;; 7) f='⠧' ;; 8) f='⠇' ;; *) f='⠏' ;;
    esac
    if [ $((i % 20)) -lt 10 ]; then col="$v"; else col="$bl"; fi
    printf '\r  %s%s%s %s' "$col" "$f" "$z" "$label"
    i=$((i + 1))
    sleep 0.08
  done
  if wait "$pid"; then
    printf '\r\033[K  %s%s%s %s\n' "$g" "$ok" "$z" "$label"
  else
    printf '\r\033[K  %s✗%s %s\n' "$r" "$z" "$label"
    return 1
  fi
}

if [ "$fancy" = 1 ]; then
  printf '\n  %s╲ ╱%s  %s%sYerux%s %sinstaller%s\n' "$v" "$z" "$b" "$bl" "$z" "$d" "$z"
  printf '  %s ╳ %s  %sownership, borrow checking, native code%s\n\n' "$bl" "$z" "$d" "$z"
fi

tmp=
candidate=
formatter_candidate=
selfhost_staged=
selfhost_previous=
cleanup() {
  if [ -n "$selfhost_staged" ]; then rm -rf -- "$selfhost_staged"; fi
  if [ -n "$selfhost_previous" ]; then
    if [ -d "$selfhost_previous/installation" ] && [ ! -e "$prefix/lib/yerux-self" ]; then
      mv -T -- "$selfhost_previous/installation" "$prefix/lib/yerux-self"
    fi
    rm -rf -- "$selfhost_previous"
  fi
  if [ -n "$candidate" ]; then rm -f -- "$candidate"; fi
  if [ -n "$formatter_candidate" ]; then rm -f -- "$formatter_candidate"; fi
  if [ -n "$tmp" ]; then rm -rf -- "$tmp"; fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

check_version() {
  case "$1" in
    ''|*[!0-9.rc-]*) die "invalid release version: $1" ;;
  esac
  printf '%s\n' "$1" | grep -Eq '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc[1-9][0-9]*)?$' ||
    die "invalid release version: $1"
}

path_hint() {
  case ":$PATH:" in
    *":$prefix/bin:"*) return 0 ;;
  esac
  shown="$prefix/bin"
  case "$shown" in "${HOME:-/nonexistent}"/*) shown="\$HOME/${shown#"$HOME"/}" ;; esac
  printf '\n%s%s%s %s is not in your PATH. Add it for your shell:\n' "$y" "$warn" "$z" "$prefix/bin"
  sh_name="${SHELL:-}"; sh_name="${sh_name##*/}"
  case "$sh_name" in
    zsh)  printf '    echo '"'"'export PATH="%s:$PATH"'"'"' >> ~/.zshrc && exec zsh\n' "$shown" ;;
    fish) printf '    fish_add_path %s\n' "$shown" ;;
    bash) printf '    echo '"'"'export PATH="%s:$PATH"'"'"' >> ~/.bashrc && exec bash\n' "$shown" ;;
    *)    printf '    export PATH="%s:$PATH"   %s(add it to your shell profile)%s\n' "$shown" "$d" "$z" ;;
  esac
}

# The public half of the key that signs binary seeds (keys/yerux-seed.pub in the repository).
seed_public_key='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPlwMWmT83Cd/2VID5zzKZjZEamBZOt7Ehtf2UCoyHhm'

prepare_selfhost_installation() {
  mkdir -p -- "$prefix/lib" "$prefix/bin"
  selfhost_staged="$(mktemp -d "$prefix/lib/.yerux-self.XXXXXX")"
  chmod 755 "$selfhost_staged"
}

publish_selfhost() {
  install_version=$1
  [ -x "$selfhost_staged/yerux-self" ] && [ -s "$selfhost_staged/runtime/native-library.ast" ] ||
    die "incomplete selfhost installation"
  reported="$("$selfhost_staged/yerux-self" --version)" || die "the installed yerux-self does not run"
  if [ "${2:-}" = archive ] && [ "$reported" != "yerux-self $install_version" ]; then
    die "binary reports '$reported', expected 'yerux-self $install_version'"
  fi
  exec 9>"$prefix/lib/.yerux-self.lock"
  flock -x 9 || die "could not lock the selfhost installation"
  for link_name in yerux-self yerux; do
    if [ -d "$prefix/bin/$link_name" ] && [ ! -L "$prefix/bin/$link_name" ]; then
      die "$prefix/bin/$link_name is a directory"
    fi
  done
  installed="$prefix/lib/yerux-self"
  if [ -e "$installed" ] || [ -L "$installed" ]; then
    [ ! -L "$installed" ] && [ -f "$installed/yerux-self" ] &&
      [ -f "$installed/runtime/native-library.ast" ] ||
      die "$installed exists and is not a yerux-self installation: move it away"
    selfhost_previous="$(mktemp -d "$prefix/lib/.yerux-self-previous.XXXXXX")"
    mv -T -- "$installed" "$selfhost_previous/installation"
  fi
  mv -T -- "$selfhost_staged" "$installed"
  selfhost_staged=
  for link_name in yerux-self yerux; do
    ln -sfnT ../lib/yerux-self/yerux-self "$prefix/bin/$link_name"
  done
  printf '%s%s%s installed selfhost Yerux %s to %s/bin/yerux\n' "$g" "$ok" "$z" "$install_version" "$prefix"
  path_hint
  printf '\n%sNext steps%s\n' "$b" "$z"
  printf '    %syerux doctor%s                  %sthe host programs it uses%s\n' "$c" "$z" "$d" "$z"
  printf '    %syerux new hello && cd hello%s\n' "$c" "$z"
  printf '    %syerux run%s                     %snative code, no C compiler%s\n' "$c" "$z" "$d" "$z"
}

# `yerux-self` from the signed binary seed of a release. Nothing is built: the seed is a whole installation, used
# only after its signature and every file of its MANIFEST check out.
install_signed_seed() {
  [ "$(uname -s)" = Linux ] || die "the selfhost install requires Linux x86-64"
  case "$(uname -m)" in
    x86_64|amd64) ;;
    *) die "the selfhost install requires Linux x86-64, not $(uname -m)" ;;
  esac
  for tool in curl ssh-keygen sha256sum tar; do
    command -v "$tool" >/dev/null 2>&1 || die "the selfhost install needs $tool"
  done
  base="${YERUX_RELEASE_BASE_URL:-https://github.com/yerux-lang/yerux/releases}"
  base="${base%/}"
  version="${YERUX_VERSION:-}"
  version="${version#v}"
  url="${YERUX_SEED_URL:-}"
  if [ -z "$url" ]; then
    if [ -z "$version" ]; then
      version="$(curl -fsSL "$base/latest/download/VERSION")" || die "could not read the latest version from $base"
      version="${version#v}"
    fi
    check_version "$version"
    url="$base/download/v$version/seed.tar.gz"
  elif [ -n "$version" ]; then
    check_version "$version"
  fi
  if [ -n "${YERUX_SEED_PUBKEY:-}" ]; then
    [ -f "$YERUX_SEED_PUBKEY" ] || die "no public key file at $YERUX_SEED_PUBKEY"
    seed_public_key="$(cat -- "$YERUX_SEED_PUBKEY")"
  fi
  printf '%s\n' "$seed_public_key" | grep -Eq '^ssh-ed25519 [A-Za-z0-9+/]+=*$' || die "not an ssh-ed25519 public key"

  if [ -z "$tmp" ]; then tmp="$(mktemp -d)"; fi
  if ! curl -fsSL "$url" -o "$tmp/seed.tar.gz" 2>/dev/null || ! curl -fsSL "$url.sig" -o "$tmp/seed.tar.gz.sig" 2>/dev/null; then
    die "no signed selfhost seed${version:+ for yerux $version} could be downloaded from $url (and $url.sig).
The release may not publish one yet. Use --rust to select the Rust compiler, or build selfhost from source:
https://github.com/yerux-lang/yerux/blob/main/docs/TOOLCHAIN_FREE.md"
  fi
  printf 'yerux-seed namespaces="yerux-binary-seed-v1" %s\n' "$seed_public_key" >"$tmp/allowed_signers"
  ssh-keygen -Y verify -f "$tmp/allowed_signers" -I yerux-seed -n yerux-binary-seed-v1 \
    -s "$tmp/seed.tar.gz.sig" <"$tmp/seed.tar.gz" >/dev/null 2>&1 || die "bad signature for $url: nothing installed"

  # only plain files and directories, all inside the directory they are unpacked into
  tar -tzf "$tmp/seed.tar.gz" >"$tmp/members" || die "could not list the seed"
  if grep -Eq '^/|(^|/)\.\.(/|$)' "$tmp/members"; then die "unsafe path in the seed"; fi
  tar -tvzf "$tmp/seed.tar.gz" >"$tmp/types" || die "could not list the seed"
  if grep -qv '^[-d]' "$tmp/types"; then die "the seed holds something other than files and directories"; fi
  prepare_selfhost_installation
  tar -xzf "$tmp/seed.tar.gz" --no-same-owner -C "$selfhost_staged" || die "could not unpack the seed"

  manifest="$selfhost_staged/MANIFEST"
  [ -f "$manifest" ] || die "the seed has no MANIFEST"
  if [ -n "${YERUX_SEED_MANIFEST_SHA256:-}" ]; then
    [ "$(sha256sum <"$manifest" | cut -c1-64)" = "$YERUX_SEED_MANIFEST_SHA256" ] || die "MANIFEST SHA-256 mismatch"
  fi
  [ "$(sed -n '1p;2p;5p' "$manifest")" = "format=1
target=x86_64-linux
recipe=native-bootstrap-v1" ] || die "unsupported seed format"
  seed_version="$(sed -n '3s/^version=//p' "$manifest")"
  if [ -n "$version" ] && [ "$seed_version" != "$version" ]; then
    die "the seed is of yerux $seed_version, not $version"
  fi
  tail -n +6 "$manifest" >"$tmp/sums"
  (cd "$selfhost_staged" && sha256sum --status -c "$tmp/sums") || die "the seed's files differ from its MANIFEST"
  cut -c67- "$tmp/sums" | LC_ALL=C sort >"$tmp/listed"
  (cd "$selfhost_staged" && find . -type f ! -path ./MANIFEST | LC_ALL=C sort) >"$tmp/found"
  cmp -s "$tmp/listed" "$tmp/found" || die "the seed has files its MANIFEST does not list"
  publish_selfhost "$seed_version"
}

here=
case "$0" in
  install.sh|*/install.sh)
    if [ -f "$0" ]; then here="$(dirname -- "$0")"; fi
    ;;
esac

install_selfhost() {
  if [ -n "${YERUX_SEED_URL:-}${YERUX_SEED_PUBKEY:-}${YERUX_SEED_MANIFEST_SHA256:-}" ]; then
    install_signed_seed
    return
  fi
  if [ -n "$here" ] && [ -x "$here/bin/yerux-self" ] &&
     [ -z "${YERUX_URL:-}${YERUX_VERSION:-}${YERUX_RELEASE_BASE_URL:-}${YERUX_SHA256:-}" ]; then
    version="$(cat -- "$here/VERSION")"
    check_version "$version"
    prepare_selfhost_installation
    cp -R -- "$here/bin/." "$selfhost_staged/"
  else
    [ "$(uname -s)" = Linux ] || die "release downloads require Linux"
    case "$(uname -m)" in
      x86_64|amd64) arch=x86_64 ;;
      aarch64|arm64) arch=aarch64 ;;
      *) die "unsupported CPU architecture: $(uname -m)" ;;
    esac
    base="${YERUX_RELEASE_BASE_URL:-https://github.com/yerux-lang/yerux/releases}"
    base="${base%/}"
    url="${YERUX_URL:-}"
    version="${YERUX_VERSION:-}"
    if [ -n "$url" ] && [ -z "$version" ]; then
      version="${url##*/}"
      version="${version#yerux-self-}"
      version="${version%-linux-$arch.tar.gz}"
    elif [ -z "$version" ]; then
      version="$(curl -fsSL "$base/latest/download/VERSION")" || die "could not read the latest version from $base"
    fi
    version="${version#v}"
    check_version "$version"
    name="yerux-self-$version-linux-$arch"
    archive="$name.tar.gz"
    tmp="$(mktemp -d)"
    checksum_status=0
    if [ -z "${YERUX_SHA256:-}" ]; then
      checksum_http="$(curl -fsL -w '%{http_code}' "${url:-$base/download/v$version/$archive}.sha256" -o "$tmp/checksum")" ||
        checksum_status=$?
      if [ "$checksum_http" = 404 ] && [ -z "$url" ] && [ "$arch" = x86_64 ]; then
        YERUX_VERSION="$version" install_signed_seed
        return
      fi
      [ "$checksum_status" = 0 ] || die "could not download the checksum for $archive"
    fi
    fetch_release_archive "${url:-$base/download/v$version/$archive}" "$archive"
    tar -tzf "$tmp/$archive" >"$tmp/members" || die "could not list $archive"
    if grep -Eq '^/|(^|/)\.\.(/|$)' "$tmp/members"; then die "unsafe path in $archive"; fi
    tar -tvzf "$tmp/$archive" >"$tmp/types" || die "could not list $archive"
    if grep -qv '^[-d]' "$tmp/types"; then die "$archive holds something other than files and directories"; fi
    prepare_selfhost_installation
    tar -xzf "$tmp/$archive" --no-same-owner --strip-components=2 -C "$selfhost_staged" -- "$name/bin" ||
      die "could not unpack $archive"
  fi
  for stage in lexer parser resolve codegen lower x64 a64 fmt package_tool lsp; do
    [ -x "$selfhost_staged/$stage" ] || die "selfhost archive is missing $stage"
  done
  publish_selfhost "$version" archive
}

fetch_release_archive() {
  release_url="$1"
  release_archive="$2"
  hash="${YERUX_SHA256:-}"
  if [ -z "$hash" ]; then
    hash="$(awk -v file="$release_archive" '
      NF == 2 && ($2 == file || $2 == "*" file) { hash = $1; count++ }
      END { if (count != 1) exit 1; print hash }
    ' "$tmp/checksum")" || die "missing or ambiguous checksum for $release_archive"
  fi
  [ "${#hash}" -eq 64 ] || die "invalid SHA-256"
  case "$hash" in *[!0-9a-fA-F]*) die "invalid SHA-256" ;; esac
  run "Downloading $release_archive" curl -fsSL "$release_url" -o "$tmp/$release_archive" ||
    die "download failed: $release_url"
  run "Verifying SHA-256" sh -c 'cd "$1" && printf "%s  %s\n" "$2" "$3" | sha256sum -c - >/dev/null' _ "$tmp" "$hash" "$release_archive" ||
    die "checksum mismatch for $release_archive"
}

case "$selfhost" in
  1) install_selfhost; exit 0 ;;
  0) ;;
  *) die "YERUX_SELFHOST must be 1 or 0" ;;
esac

if [ -n "$here" ] && [ -x "$here/bin/yerux" ] &&
   [ -z "${YERUX_URL:-}${YERUX_VERSION:-}${YERUX_RELEASE_BASE_URL:-}${YERUX_SHA256:-}" ]; then
  src="$here/bin/yerux"
  version=
  formatter_dir="$here/bin"
else
  [ "$(uname -s)" = Linux ] || die "release downloads require Linux"
  case "$(uname -m)" in
    x86_64|amd64) arch=x86_64 ;;
    aarch64|arm64) arch=aarch64 ;;
    *) die "unsupported CPU architecture: $(uname -m)" ;;
  esac
  base="${YERUX_RELEASE_BASE_URL:-https://github.com/yerux-lang/yerux/releases}"
  base="${base%/}"
  url="${YERUX_URL:-}"
  version="${YERUX_VERSION:-}"
  if [ -n "$url" ] && [ -z "$version" ]; then
    archive="${url##*/}"
    version="${archive#yerux-}"
    version="${version%-linux-$arch.tar.gz}"
  elif [ -z "$version" ]; then
    version="$(curl -fsSL "$base/latest/download/VERSION")"
  fi
  version="${version#v}"
  check_version "$version"

  name="yerux-$version-linux-$arch"
  archive="$name.tar.gz"
  url="${url:-$base/download/v$version/$archive}"
  tmp="$(mktemp -d)"
  if [ -z "${YERUX_SHA256:-}" ]; then
    curl -fsSL "$url.sha256" -o "$tmp/checksum"
  fi
  fetch_release_archive "$url" "$archive"
  src="$tmp/yerux"
  run "Unpacking" sh -c 'tar -xOzf "$1" -- "$2" > "$3"' _ "$tmp/$archive" "$name/bin/yerux" "$src" ||
    die "could not unpack $archive"
  # Historical archives contain only the driver. Extract the companion if present.
  formatter="yerux-fmt-$version"
  formatter_dir="$tmp"
  tar -tzf "$tmp/$archive" >"$tmp/members" || die "could not list $archive"
  if grep -Fxq "$name/bin/$formatter" "$tmp/members"; then
    tar -xOzf "$tmp/$archive" -- "$name/bin/$formatter" >"$formatter_dir/$formatter" ||
      die "could not unpack $formatter"
  fi
fi

mkdir -p -- "$prefix/bin"
candidate="$(mktemp "$prefix/bin/.yerux.XXXXXX")"
install -m 755 -- "$src" "$candidate"
reported="$("$candidate" --version)"
if [ -n "$version" ] && [ "$reported" != "yerux $version" ]; then
  die "binary reports '$reported', expected 'yerux $version'"
fi
# Publish the matching companion first so the new driver can find it immediately.
# The versioned name also keeps older releases usable in the same prefix.
formatter="yerux-fmt-${reported#yerux }"
if printf '%s\n' "$formatter" | grep -Eq '^yerux-fmt-[0-9]+\.[0-9]+\.[0-9]+(-rc[0-9]+)?$' &&
   [ -f "$formatter_dir/$formatter" ]; then
  formatter_candidate="$(mktemp "$prefix/bin/.yerux-fmt.XXXXXX")"
  install -m 755 -- "$formatter_dir/$formatter" "$formatter_candidate"
  mv -fT -- "$formatter_candidate" "$prefix/bin/$formatter"
  formatter_candidate=
fi
mv -fT -- "$candidate" "$prefix/bin/yerux"
candidate=

# ---- summary ----
size=
if bytes="$(wc -c < "$prefix/bin/yerux" 2>/dev/null)" && [ -n "$bytes" ]; then
  size=" ($(( (bytes + 524288) / 1048576 )) MB)"
fi
printf '%s%s%s installed %s to %s/bin/yerux%s\n' "$g" "$ok" "$z" "$reported" "$prefix" "$size"

path_hint

if ! command -v cc >/dev/null 2>&1 && ! command -v gcc >/dev/null 2>&1 && ! command -v clang >/dev/null 2>&1; then
  printf '\n%s%s%s no C compiler found: the default backend needs one (install gcc or clang);\n  %s--native%s programs build and run without it.\n' "$y" "$warn" "$z" "$b" "$z"
fi

printf '\n%sNext steps%s\n' "$b" "$z"
printf '    %syerux doctor%s                       %scheck what this installation can do%s\n' "$c" "$z" "$d" "$z"
printf '    %syerux new hello && cd hello%s        %sa project: yerux.toml + src/main.yx%s\n' "$c" "$z" "$d" "$z"
printf '    %syerux run%s                          %sbuild and run it%s\n' "$c" "$z" "$d" "$z"
printf '  Guide: %shttps://github.com/yerux-lang/yerux/blob/main/docs/GUIDE.md%s\n' "$bl" "$z"
printf '  Bugs:  %shttps://github.com/yerux-lang/yerux/issues%s\n' "$bl" "$z"
