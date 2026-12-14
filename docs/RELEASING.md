# Releasing Yerux

Every compiler binary embeds the version from `VERSION`. Both `yerux --version` and
`yerux version` print it. To prepare a release, set the version in `VERSION` (the only place the
release scripts and tests read it from; the legacy Rust crate keeps its own `Cargo.toml`
version until it is deleted, so bump it too if you still build that crate) and move the relevant `Unreleased` entries in `CHANGELOG.md` under the new
`## X.Y.Z` or `## X.Y.Z-rcN` heading. Start candidate numbers at 1. Commit
these changes together.

## Release 2.3.0 and sign its bootstrap seed

`VERSION` and `CHANGELOG.md` identify 2.3.0. Keep the 2.2.0 pin in
`selfhost/seed.pin` on the 2.3.0 tag so the tag can be rebuilt from the previous
signed seed. The `release` workflow publishes the selfhost x86-64 and AArch64
Linux bundles, their SHA-256 sidecars and `VERSION`. Extra archive and extension
jobs are disabled for `v2.3.0`. The Windows x64 bundle remains a CI artifact.

1. Run the [release checks](#verify-the-release) from the intended commit. Wait
   for `release-check`, `release-smoke-arm` and `windows-selfhost` to pass on that
   commit. Use a clean output directory for local packaging and leave
   `YERUX_RELEASE_RUST`, `YERUX_RELEASE_BIN` and `YERUX_RELEASE_SELFHOST_DIR` unset
   so `scripts/release.sh` rebuilds both bundles from the pinned seed.
2. When authorized to publish, use the maintainer's configured Git signing key
   to sign and verify the release tag, then push it. For SSH-signed Git tags,
   configure `gpg.ssh.allowedSignersFile` with the trusted Git signing public key.

   ```sh
   git tag -s v2.3.0 -m 'Yerux 2.3.0'
   git verify-tag v2.3.0
   git push origin refs/tags/v2.3.0
   ```

3. Wait for the tagged workflow to publish the smoke-tested assets. On the
   signer's machine, check out the tag and download the x86-64 bundle and its
   checksum from the official release. The following script verifies the tag,
   matches the checksummed bundle and both embedded versions to the checkout,
   and packs its existing stages into the signed seed. It uses the seed key in
   `~/.yerux-keys` or `$YERUX_KEY_DIR`, and verifies the signature against
   `keys/yerux-seed.pub`. The script prints the new MANIFEST digest.

   ```sh
   git switch --detach v2.3.0
   work=$(mktemp -d)
   gh release download v2.3.0 --repo yerux-lang/yerux --dir "$work/dist" \
     --pattern VERSION --pattern 'yerux-self-2.3.0-linux-x86_64.tar.gz' \
     --pattern 'yerux-self-2.3.0-linux-x86_64.tar.gz.sha256'
   bash scripts/sign_release_seed.sh "$work/dist" "$work/seed"
   gh release upload v2.3.0 --repo yerux-lang/yerux \
     "$work/seed/seed.tar.gz" "$work/seed/seed.tar.gz.sig" "$work/seed/seed.tar.gz.sha256"
   ```

4. Download the three seed files back from GitHub and run
   `tools/verify_seed.sh seed.tar.gz MANIFEST_SHA256 VERIFIED_DIR` with the digest
   printed in step 3. On a follow-up branch, update `selfhost/seed.pin` to
   `version=2.3.0` and `manifest_sha256=<that digest>`. Run
   `tools/native_from_seed.sh` with a fresh output directory and a clean seed
   cache to prove the new pin works before merging it.

## Verify the release

On Linux x86-64, run the full test suite and build both release archives. Neither needs Rust or a C compiler: the
compiler comes from the signed seed pinned in `selfhost/seed.pin`. Install QEMU user-mode emulation, including
`qemu-aarch64`, to run the AArch64 checks.

```sh
tests/ci.sh                                         # the compiler from the seed, then the full suite
scripts/release.sh dist                             # yerux-self-VERSION-linux-{x86_64,aarch64}.tar.gz
(cd dist && sha256sum -c ./*.sha256)
bash tests/install_selfhost_release.sh dist         # install both ways into throwaway prefixes and run
```

`scripts/release.sh` downloads `seed.tar.gz` and `seed.tar.gz.sig` of the release named in `selfhost/seed.pin`
(`tools/fetch_seed.sh`; `YERUX_SEED_BASE_URL` points it at a mirror, `YERUX_SEED_ARCHIVE` and `YERUX_SEED_SIGNATURE` at
local files), checks the signature against `keys/yerux-seed.pub` and the MANIFEST against the pinned digest, and
rebuilds the stages from the checkout (`tools/build_release_selfhost.sh`). Move the pin to a newer release with
`tools/verify_seed.sh seed.tar.gz` and the SHA-256 of its `MANIFEST`. A release does not carry its own seed: the owner
signs one after the release and the next pin points at it.

If `actionlint` is available, run it from the checkout to check the workflows.

The Rust archives are legacy until 3.0.0. `YERUX_RELEASE_RUST=1 scripts/release.sh dist x86_64-unknown-linux-musl`
builds one with cargo (so does the optional `rust-archives` job of the release workflow, when the repository variable
`YERUX_RUST_ARCHIVES` is `true`); `YERUX_RELEASE_BIN` packs a Rust binary you already built, and `bash tests/dist.sh`
exercises that path together with the offline and download installers and checksum rejection. `tests/ci_rust.sh` is the
legacy gate for `cargo fmt`, clippy, `cargo test` and the suite on a Rust-built seed.

Each archive includes the compiler (`yerux-self` and its stages), the standard library, documentation, and an
offline installer. The release script checks the formatter golden with the rebuilt compiler.
See [Using Yerux without Rust or cc](TOOLCHAIN_FREE.md) and [Self-hosting](SELFHOST.md).

## Reproduce an archive

Packaging the same binary and checkout with the same timestamp gives an identical
archive and checksum. The release script fixes archive member order, permissions,
owners and timestamps, and strips the gzip header's filename and timestamp.
The timestamp defaults to the last commit's Unix time, or zero for an exported
source tree. Set `SOURCE_DATE_EPOCH` explicitly when comparing an export with
a checkout. Use the same GNU tar and gzip versions to compare bytes. Binary
reproducibility across independent compiler builds is a separate check.

To check local packaging with an existing Linux x86-64 selfhost installation:

```sh
bash tests/dist_selfhost.sh target/selfhost-native
```

The test checks byte identity, checksums and installation from the archive and a local release mirror.
It runs the installed compiler and formatter with a minimal PATH. The tagged workflow rebuilds and
tests each Linux architecture. To test packaging and installing the legacy Rust archive, run
`YERUX=target/release/yerux bash tests/dist.sh`.

## Publish a release

Linux CI builds and runs the fast suite for pull requests and the complete
suite for pushes to `main`. After verification, create and push an annotated
`vX.Y.Z` or `vX.Y.Z-rcN` tag on the release commit when authorized to publish.
The release workflow checks the tag against `VERSION`, builds both Linux archives from the signed seed, installs and
runs each on a runner of its own architecture (x86-64 and AArch64), and only then publishes a GitHub release. Its five
assets are the two archives, their two `.sha256` files and the installer’s `VERSION` asset.
A candidate tag publishes a prerelease with `--latest=false`.

## Preview the release from a binary seed

The manual `selfhost release preview` workflow verifies an x86-64 Linux seed and rebuilds the native stages
without Cargo or a C toolchain. It uploads both Linux archives, their SHA-256 sidecars and `VERSION` as a workflow
artifact. Native x86-64 and AArch64 runners test the installation. The tagged release workflow does the same with
the pinned seed, so the preview is for trying another seed.

The preview takes HTTPS URLs for a gzip tar archive of the seed directory's
contents and its detached OpenSSH signature. It also takes the pinned SHA-256
of the seed's `MANIFEST`. To override the checked-in key, configure `YERUX_SEED_PUBLIC_KEY` as a repository
variable containing the trusted `ssh-ed25519 BASE64` public key without its
comment. The signature covers the compressed archive bytes and uses the
`yerux-binary-seed-v1` namespace. The private key stays with the signer.
The verifier checks the signature before extraction and checks the pinned
manifest before making the seed available to the bootstrap.

To make the key, sign a seed and rehearse these steps without publishing, see
[SELFHOST](SELFHOST.md#signing-and-rehearsing-a-binary-seed-release).

Run the same build on an x86-64 Linux host:

```sh
YERUX_CC=/no/existe bash tools/build_release_selfhost.sh seed.tar.gz seed.tar.gz.sig MANIFEST_SHA256 /tmp/yerux-preview
(cd /tmp/yerux-preview && sha256sum -c ./*.sha256)
bash tests/install_selfhost_release.sh /tmp/yerux-preview
```

The output names are `yerux-self-VERSION-linux-x86_64.tar.gz` and `yerux-self-VERSION-linux-aarch64.tar.gz`.
The archive timestamps use `SOURCE_DATE_EPOCH`, which defaults to the checkout's commit time.

## Checks on GitHub

- Confirm the annotated tag triggers the workflow, and that the hosted runner
  can build both Linux archives from the pinned seed.
- Confirm the job token can create the release, generate notes and upload all
  five assets under the repository’s rules. Check that GitHub labels the RC
  as a prerelease and keeps the previous stable release at `/releases/latest`.
  In a repository with no stable release, the latest-stable URL can return 404.
- Download the GitHub-hosted assets, verify both checksums, and run the pinned
  installer against the tagged release on Linux x86-64 and AArch64. For a
  prerelease, the unpinned installer should still select the previous stable
  release if one exists.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/yerux-lang/yerux/main/install.sh | sh
curl -fsSL https://raw.githubusercontent.com/yerux-lang/yerux/main/install.sh | YERUX_VERSION=2.3.0 sh
curl -fsSL https://raw.githubusercontent.com/yerux-lang/yerux/main/install.sh | sh -s -- --rust
```

The second command selects that release explicitly. The third installs the Rust driver.

The installer selects the selfhost archive for the current CPU, verifies its SHA-256 and installs the driver in
`~/.local/lib/yerux-self/` with links in `~/.local/bin/`. Older x86-64 releases can use their signed binary seed.
On AArch64, select a release that carries a selfhost archive or install its Rust archive explicitly.
Use `sh -s -- --prefix DIR` for a different prefix. For offline installation, verify the archive using its
`.sha256` sidecar, extract it, and run the included `./install.sh` with the same mode as the archive.

To test against a mirror or local fixtures, set `YERUX_RELEASE_BASE_URL` to
a URL with the same GitHub Releases layout. A direct archive URL can be
supplied with `YERUX_URL`. Keep the release archive filename and its
`.sha256` sidecar, or supply the version with `YERUX_VERSION` for a
renamed archive and a trusted digest with `YERUX_SHA256`.
