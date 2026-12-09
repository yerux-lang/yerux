# selfhost/pkg

Packages: manifests, version resolution, git sources. Format and rules: [docs/PACKAGES.md](../../docs/PACKAGES.md).
Mirrors of `src/project/`.

| Module | Does | Imports |
|---|---|---|
| `semver.yx` | versions and ranges | |
| `package_manifest.yx` | `yerux.toml` | `semver` |
| `package_git.yx` | git sources and the checkout cache | `semver`, `package_manifest` |
| `package_resolve.yx` | version choice, the lock | `package_git`, `package_manifest`, `semver` |

Order: `semver` -> `package_manifest` -> `package_git` -> `package_resolve` -> `selfhost/package_tool.yx` (the entry point
that `yerux-self` builds with `--stage`).
