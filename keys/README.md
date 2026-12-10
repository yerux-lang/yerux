# Release keys

`yerux-seed.pub` is the public half of the Ed25519 key that signs binary seeds: one `ssh-ed25519` line without a
comment. `tools/gen_release_key.sh` writes it; commit it and set the repository variable `YERUX_SEED_PUBLIC_KEY` to the
same line for `.github/workflows/selfhost-release.yml`. `install.sh` carries a copy of the line (it is run without a
checkout): change both together; `tests/install_selfhost.sh` fails when they differ.

The private half lives outside the repository (`~/.yerux-keys/`, mode 600) and is never committed. `.gitignore` keeps
everything else in this directory out. See [docs/SELFHOST.md](../docs/SELFHOST.md) for signing and verification.
