# Releasing Yerux

Every compiler binary embeds the version from `VERSION`. Both `yerux --version` and
`yerux version` print it. To prepare a release, set the version in `VERSION` (the only place the
release scripts and tests read it from) and move the relevant `Unreleased` entries in `CHANGELOG.md` under the new
`## X.Y.Z` or `## X.Y.Z-rcN` heading. Start candidate numbers at 1. Commit
these changes together.

## Release candidate 3.0.0-rc1

A candidate is a normal release with a `-rcN` suffix; nothing in the scripts changes. The steps for `3.0.0-rc1`:

1. Make `VERSION` say `3.0.0-rc1` and rename the `## Unreleased (3.0.0)` heading of `CHANGELOG.md` to `## 3.0.0-rc1`.
   `scripts/release.sh` and `tools/build_release_selfhost.sh` require that exact line and accept
   `X.Y.Z` or `X.Y.Z-rcN` (N from 1). Keep this as its own commit, the last one of the branch.
2. Dry run, publishing nothing: `scripts/release.sh /tmp/dist-rc` (it downloads the seed pinned in `selfhost/seed.pin`, which stays
   on 2.3.0, and writes `yerux-self-3.0.0-rc1-linux-{x86_64,aarch64}.tar.gz`, their `.sha256` and `VERSION`), then
   `bash tests/dist_selfhost.sh`.
3. After verification and when authorized, push the annotated tag `v3.0.0-rc1` on that commit. `release.yml` accepts
   `v*-rcN`, checks the tag against `VERSION`, builds and tests both archives and publishes a **prerelease**
   (`--latest=false`); the Open VSX job skips candidates. `install.sh` without `YERUX_VERSION` still installs the latest
   stable release; install the candidate with `YERUX_VERSION=3.0.0-rc1`.

What to move after the candidate is published:

- `selfhost/seed.pin` stays on 2.3.0 for the candidate and for 3.0.0, which must be rebuildable from the previous signed
  seed. Sign the candidate's seed only if a later release should build from it (steps above), as a follow-up branch.
- The frameworks (Yoke, Yurt, Yarrow: `.github/workflows/ci.yml` default `2.1.2`; Yawl: `2.2.0`; Yonder: `check.sh`
  guard, `ci.yml` and `README.md`, already `2.3.0` on its prepared branch) keep their pins for now. To run their CI
  with the candidate, set the repository variable `YERUX_VERSION` to `3.0.0-rc1` (Yonder has no variable: edit its
  `check.sh`, `ci.yml` and `README.md`). Move the defaults to `3.0.0` only after the final tag.
- In this repository after the final `3.0.0`: `README.md` "Current version", the 3.0.0 mentions in `docs/MIGRATION-3.0.md`
  and `CHANGELOG.md` heading `## 3.0.0`.

## Framework tags of `yerux new`

Before a release, run `tools/check_framework_tags.sh` (needs the network). When a framework has a newer stable tag than
the one `framework_tag` in `selfhost/pkg/starter.yx` pins, update it there, in `tests/selfhost_project_templates.sh` and
in [PACKAGES.md](PACKAGES.md), and run `YERUX_NET=1 tests/tool_new.sh`, which builds and tests a project of each
framework. `release.yml` repeats the check and only warns. The generated workflow needs no edit: it installs the version
of the compiler that wrote it, so that version has to be a published release.

## Release 2.3.0 and sign its bootstrap seed

`VERSION` and `CHANGELOG.md` identify 2.3.0. Keep the 2.2.0 pin in
`selfhost/seed.pin` on the 2.3.0 tag so the tag can be rebuilt from the previous
signed seed. The `release` workflow publishes the selfhost x86-64 and AArch64
Linux bundles, their SHA-256 sidecars and `VERSION`. Extra archive and extension
jobs are disabled for `v2.3.0`. The Windows x64 bundle remains a CI artifact.

1. Run the [release checks](#verify-the-release) from the intended commit. Wait
   for `release-check`, `release-smoke-arm` and `windows-selfhost` to pass on that
   commit. Use a clean output directory for local packaging and leave
   `YERUX_RELEASE_SELFHOST_DIR` unset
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

On Linux x86-64, run the full test suite and build both release archives. Neither needs an external toolchain: the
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

The compiler archives, `tests/dist.sh`, `tests/ci_compiler.sh` and the legacy `YERUX_RELEASE_compiler` and `YERUX_RELEASE_BIN` paths of
`scripts/release.sh` are gone. `bash tests/dist_selfhost.sh` is the packaging test.

Each archive includes the compiler (`yerux-self` and its stages), the standard library, documentation, and an
offline installer. The release script checks the formatter golden with the rebuilt compiler.
See [Using Yerux without extra build tools](TOOLCHAIN_FREE.md) and [Self-hosting](SELFHOST.md).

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
tests each Linux architecture. To test packaging and installing, run `bash tests/dist_selfhost.sh`.

## Publish a release

Linux CI builds and runs the fast suite for pull requests and the complete
suite for pushes to `main`. After verification, create and push an annotated
`vX.Y.Z` or `vX.Y.Z-rcN` tag on the release commit when authorized to publish.
The release workflow checks the tag against `VERSION`, builds both Linux archives from the signed seed, installs and
runs each on a runner of its own architecture (x86-64 and AArch64), and only then publishes a GitHub release. It does so
with five assets: the two archives, their two `.sha256` files and the installer’s `VERSION` asset. The macOS archive
and its `.sha256` follow from `macos-release` ([below](#macos-arm64-archive-experimental)), and the Windows zip and its
`.sha256` from `windows-release` ([below](#windows-x86-64-archive)).
A candidate tag publishes a prerelease with `--latest=false`.

## Preview the release from a binary seed

The manual `selfhost release preview` workflow verifies an x86-64 Linux seed and rebuilds the native stages
without any external toolchain. It uploads both Linux archives, their SHA-256 sidecars and `VERSION` as a workflow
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
  five Linux assets, and later the two macOS and the two Windows ones, under the repository’s rules. Check that GitHub labels the RC
  as a prerelease and keeps the previous stable release at `/releases/latest`.
  In a repository with no stable release, the latest-stable URL can return 404.
- Download the GitHub-hosted assets, verify both checksums, and run the pinned
  installer against the tagged release on Linux x86-64 and AArch64. For a
  prerelease, the unpinned installer should still select the previous stable
  release if one exists.

## Publish the VS Code extension

The extension lives in `editors/vscode` and has its own version (`package.json`, [changelog](../editors/vscode/CHANGELOG.md));
raise it when its code, grammar or marketplace page changes. A release attaches `yerux-<version>.vsix` to GitHub.
Publishing to a marketplace is done by the owner, with the owner's account; nothing in the repository holds a token.
Features that need a newer compiler (the extension README says which) should be published after that compiler release.

### Build and check the package

Node.js 20 or later.

```sh
cd editors/vscode
npm ci --no-audit --no-fund
npx vsce ls                                       # the files that go in
npx vsce package                                  # writes yerux-<version>.vsix
d=$(mktemp -d)                                    # install into a throwaway profile
code --user-data-dir "$d/user" --extensions-dir "$d/ext" --install-extension yerux-*.vsix
code --user-data-dir "$d/user" --extensions-dir "$d/ext" --list-extensions --show-versions   # yerux.yerux@<version>
```

### Open VSX

The first time:

1. Register at <https://accounts.eclipse.org/user/register>, filling in the GitHub username used on open-vsx.org.
2. Sign in to <https://open-vsx.org> with GitHub. In *Settings → Profile*, choose *Log in with Eclipse*, then
   *Show Publisher Agreement* and agree to it.
3. In *Settings → Access Tokens*, generate a token. It is shown once.
4. Create the namespace, which must match `publisher` in `package.json`, if it does not exist:
   `npx ovsx create-namespace yerux -p "$OVSX_TOKEN"`

Each version: `npx ovsx publish yerux-<version>.vsix -p "$OVSX_TOKEN"`

To publish from the release workflow without a token afterwards (one version must already be published): at
<https://open-vsx.org/user-settings/trusted-publishers> register the namespace `yerux`, repository `yerux-lang/yerux`,
workflow `release.yml`, then set the repository variable `OPENVSX_TRUSTED` to `true`.

### Visual Studio Marketplace

The first time, sign in at <https://marketplace.visualstudio.com/manage> with a Microsoft account and create the publisher
with the ID `yerux` (the ID cannot be changed later).

Each version, on that same page: upload `yerux-<version>.vsix` (*New extension → Visual Studio Code* the first time,
*Update* afterwards). This needs no token.

Command-line alternative: `npx vsce publish --packagePath yerux-<version>.vsix` with an Azure DevOps personal access
token (scope *Marketplace: Manage*). Microsoft's
[publishing page](https://code.visualstudio.com/api/working-with-extensions/publishing-extension) says global tokens are
retired on 2027-01-27, so do not build automation on them. Its replacement for GitHub Actions is trusted publishing
(`vsce publish --oidc`, which needs `@vscode/vsce` 4 and Node.js 22); this repository still uses `vsce` 3 and has no such
job. Check that page before publishing: these steps were read on 2026-12-24 and were not run.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/yerux-lang/yerux/main/install.sh | sh
curl -fsSL https://raw.githubusercontent.com/yerux-lang/yerux/main/install.sh | YERUX_VERSION=2.3.0 sh
curl -fsSL https://raw.githubusercontent.com/yerux-lang/yerux/main/install.sh | sh -s -- --compiler
```

The second command selects that release explicitly. The third installs the compiler driver.

The installer selects the selfhost archive for the current CPU, verifies its SHA-256 and installs the driver in
`~/.local/lib/yerux-self/` with links in `~/.local/bin/`. Older x86-64 releases can use their signed binary seed.
On AArch64, select a release that carries a selfhost archive or install its compiler archive explicitly.
Use `sh -s -- --prefix DIR` for a different prefix. For offline installation, verify the archive using its
`.sha256` sidecar, extract it, and run the included `./install.sh` with the same mode as the archive.

To test against a mirror or local fixtures, set `YERUX_RELEASE_BASE_URL` to
a URL with the same GitHub Releases layout. A direct archive URL can be
supplied with `YERUX_URL`. Keep the release archive filename and its
`.sha256` sidecar, or supply the version with `YERUX_VERSION` for a
renamed archive and a trusted digest with `YERUX_SHA256`.

## macOS arm64 archive (experimental)

A tag also runs the jobs `macos-build` and `macos-smoke`: the archive `yerux-self-VERSION-macos-arm64.tar.gz` is built
on Linux from the signed seed, then installed and used on a macOS runner. `macos-release` attaches it and its
`.sha256` to the release after `release` has published the Linux assets, so the release never waits for a macOS runner;
until then `install.sh` on macOS reports that the version publishes no macOS archive.

A macOS runner that is never acquired leaves `macos-smoke` `cancelled`; `macos-smoke-retry` then tries once more. A
test that fails is not retried and nothing is attached. When both tries are cancelled, use "Re-run failed jobs" on the
workflow run and check that the release lists the two macOS assets. See [DESIGN-MACOS.md](DESIGN-MACOS.md).

## Windows x86-64 archive

A tag also runs `windows-build` and `windows-smoke`: `tools/build_release_windows.sh` packs
`yerux-self-VERSION-windows-x86_64.zip` on Linux from the signed seed, and a `windows-2022` runner installs it
(`tests/install_windows_release.ps1`), rebuilds it with itself and runs the smoke tests. `windows-release` attaches the
zip and its `.sha256` after `release` has published the Linux assets, so the release never waits for it. If a job fails
nothing is attached; use "Re-run failed jobs" when the failure was the runner's. Every push builds and installs the same
archive (`ci.yml`).
