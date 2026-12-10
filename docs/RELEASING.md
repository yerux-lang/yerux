# Releasing Yerux

Every compiler binary embeds the version from `VERSION`. Both `yerux --version` and
`yerux version` print it. To prepare a release, set the same version in `VERSION`
and `Cargo.toml`, refresh the package entry in `Cargo.lock` with `cargo check`,
and move the relevant `Unreleased` entries in `CHANGELOG.md` under the new
`## X.Y.Z` or `## X.Y.Z-rcN` heading. Start candidate numbers at 1. Commit
these changes together.

## Verify the release

On Linux x86-64, run the full test suite and build both release archives.
The shell commands use Bash. Install QEMU user-mode emulation, including
`qemu-aarch64`, to verify the cross-built compiler and its output.

```sh
cargo build --release --locked
setsid nohup bash tests/run_all.sh > /tmp/yerux-release-suite.log 2>&1 < /dev/null &
rustup target add x86_64-unknown-linux-musl aarch64-unknown-linux-musl
scripts/release.sh dist x86_64-unknown-linux-musl
scripts/release.sh dist aarch64-unknown-linux-musl
(cd dist && sha256sum -c ./*.sha256)
```

Wait for `failures: 0` in the suite log. If `actionlint` is available, run it
from the checkout to check both workflows. Run `bash tests/dist.sh` to exercise
the offline and download installers, the version commands, and checksum rejection.

Each archive includes the compiler, its embedded standard library,
documentation, and an offline installer. Linux archives also ship
`bin/yerux-fmt-VERSION`, built by the target's native backend and checked against
the formatter golden. A local QEMU AArch64 run of the formatter matched the
golden byte for byte and produced identical output on a second pass. The
default invocation of
`scripts/release.sh` packages a host build. The tagged Linux builds use
Rust's musl targets and LLD. Compilation through the C backend requires a C
toolchain on the machine running Yerux. On AArch64 Linux, use `--native`
when building programs that use standard-library OS services. The opt-in
`--selfhost` driver can be bootstrapped separately from a source checkout.
See [Using Yerux without Rust or cc](TOOLCHAIN_FREE.md) and [Self-hosting](SELFHOST.md).

## Reproduce an archive

Packaging the same binary and checkout with the same timestamp gives an identical
archive and checksum. The release script fixes archive member order, permissions,
owners and timestamps, and strips the gzip header's filename and timestamp.
The timestamp defaults to the last commit's Unix time, or zero for an exported
source tree. Set `SOURCE_DATE_EPOCH` explicitly when comparing an export with
a checkout. Use the same GNU tar and gzip versions to compare bytes. Binary
reproducibility across independent compiler builds is a separate check.

For a local packaging check, reuse an existing binary for the selected target:

```sh
YERUX_RELEASE_BIN="$PWD/target/release/yerux" scripts/release.sh /tmp/yerux-dist
bash tests/dist.sh
```

`YERUX_RELEASE_BIN` skips Cargo and still checks the version and, for an
explicit Linux target, runs the native smoke test. The tagged workflow builds
its own binaries. `tests/dist.sh` uses the existing host release binary and
checks byte identity, checksums and installation, including the Linux formatter.

## Publish a release

Linux CI builds and runs the fast suite for pull requests and the complete
suite for pushes to `main`. After verification, create and push an annotated
`vX.Y.Z` or `vX.Y.Z-rcN` tag on the release commit when authorized to publish.
The release workflow checks the tag against `VERSION`, builds and validates
both Linux archives, and publishes a GitHub release. Its five assets are the
two archives, their two `.sha256` files and the installer’s `VERSION` asset.
A candidate tag publishes a prerelease with `--latest=false`.

## Preview the release from a binary seed

The manual `selfhost release preview` workflow verifies an x86-64 Linux seed,
rebuilds the native stages without Cargo or a C toolchain, and packages the
result as a workflow artifact. The tagged release workflow continues to
produce the Rust-based Linux archives.

The preview takes HTTPS URLs for a gzip tar archive of the seed directory's
contents and its detached OpenSSH signature. It also takes the pinned SHA-256
of the seed's `MANIFEST`. Configure `YERUX_SEED_PUBLIC_KEY` as a repository
variable containing the trusted `ssh-ed25519 BASE64` public key without its
comment. The signature covers the compressed archive bytes and uses the
`yerux-binary-seed-v1` namespace. The private key stays with the signer.
The verifier checks the signature before extraction and checks the pinned
manifest before making the seed available to the bootstrap.

To make the key, sign a seed and rehearse these steps without publishing, see
[SELFHOST](SELFHOST.md#signing-and-rehearsing-a-binary-seed-release).

To package a previously rebuilt installation locally:

```sh
YERUX_RELEASE_SELFHOST_DIR=/path/to/selfhost scripts/release.sh /tmp/yerux-preview
```

The preview archive has a distinct `yerux-self-VERSION-linux-x86_64` name.
After verifying its checksum and extracting it, run `bin/yerux-self` in
place with its sibling stages and runtime. For the seed format, see the
[bootstrap plan](plan-2.0/bootstrap-y-release.md#prototipo-de-semilla-binaria-linux-x86-64).

## Checks on GitHub

- Confirm the annotated tag triggers the workflow, and that the hosted runner
  can install the Rust and QEMU dependencies and build both Linux archives.
- Confirm the job token can create the release, generate notes and upload all
  five assets under the repository’s rules. Check that GitHub labels the RC
  as a prerelease and keeps the previous stable release at `/releases/latest`.
  In a repository with no stable release, the latest-stable URL can return 404.
- Download the GitHub-hosted assets, verify both checksums, and run the pinned
  installer from the public release URL on Linux x86-64 and AArch64. The unpinned
  installer should still select the previous stable release if one exists.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/yerux-lang/yerux/main/install.sh | sh
curl -fsSL https://raw.githubusercontent.com/yerux-lang/yerux/main/install.sh | YERUX_VERSION=1.1.0 sh
```

The second command selects the candidate explicitly once GitHub publishes it.

The installer needs `curl`, `tar`, and `sha256sum` for downloads. It
selects the Linux archive for the current CPU, verifies its SHA-256, and
installs `yerux` and its matching formatter in `~/.local/bin`. Archives from
older releases install without the formatter. A versioned filename lets an
older driver in the same prefix use its own companion. Use `sh -s -- --prefix DIR` to install
into `DIR/bin`. For offline installation, verify the downloaded archive
with its `.sha256` file, extract it, and run the included `./install.sh`.
To test against a mirror or local fixtures, set `YERUX_RELEASE_BASE_URL` to
a URL with the same GitHub Releases layout. A direct archive URL can be
supplied with `YERUX_URL`. Keep the release archive filename and its
`.sha256` sidecar, or supply the version with `YERUX_VERSION` for a
renamed archive and a trusted digest with `YERUX_SHA256`.
