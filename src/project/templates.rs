// Embedded starter sources and their published framework tags.
use std::{
    fs,
    path::{Path, PathBuf},
};

struct Framework {
    name: &'static str,
    tag: &'static str,
    sample: &'static str,
    expected: &'static str,
    description: &'static str,
}

fn framework(name: &str) -> Result<Framework, String> {
    let selected = match name {
        "yoke" => Framework {
            name: "yoke",
            tag: "v0.7.0",
            sample: include_str!("../../data/project-templates/yoke.yx"),
            expected: "Hello from Yoke!",
            description: "The sample calls a Yoke route through its in-process test client.",
        },
        "yawl" => Framework {
            name: "yawl",
            tag: "v0.8.0",
            sample: include_str!("../../data/project-templates/yawl.yx"),
            expected: "Hello from Yawl!",
            description: "The sample calls a typed Yawl handler through its in-process test client.",
        },
        "yurt" => Framework {
            name: "yurt",
            tag: "v0.7.0",
            sample: include_str!("../../data/project-templates/yurt.yx"),
            expected: "Hello from Yurt at /hello/",
            description: "The sample registers a named Yurt route and reverses it to a URL.",
        },
        "yarrow" => Framework {
            name: "yarrow",
            tag: "v0.8.0",
            sample: include_str!("../../data/project-templates/yarrow.yx"),
            expected: "<h1>Hello from Yarrow!</h1>",
            description: "The sample renders a Yarrow component tree to HTML on stdout.",
        },
        "yonder" => Framework {
            name: "yonder",
            tag: "v0.8.0",
            sample: include_str!("../../data/project-templates/yonder.yx"),
            expected: "Hello from Yonder!",
            description: "The sample lays out a Yonder widget and paints it as ASCII on stdout.",
        },
        _ => {
            return Err(format!(
                "unknown project template {name:?}; choose yoke, yawl, yurt, yarrow, yonder, lib or cli"
            ))
        }
    };
    Ok(selected)
}

// The generated code and lock format are tested against this published release.
const WORKFLOW: &str = r#"name: CI
on: [push, pull_request]
permissions:
  contents: read
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v5
      - name: Install Yerux
        env:
          YERUX_VERSION: "2.1.0"
        run: |
          curl -fsSL https://raw.githubusercontent.com/yerux-lang/yerux/v2.1.0/install.sh | sh
          echo "$HOME/.local/bin" >> "$GITHUB_PATH"
      - run: if [ ! -f yerux.lock ]; then yerux lock; fi
      - run: yerux build --locked
      - run: yerux test --locked
"#;

pub(super) fn create(root: &Path, name: &str, template: &str) -> Result<(), String> {
    let mut manifest =
        format!("[package]\nname = \"{name}\"\nversion = \"0.1.0\"\n\n[dependencies]\n");
    let (module, sample, main, test, description) = match template {
        "lib" => (
            "lib",
            include_str!("../../data/project-templates/lib.yx"),
            "import lib\n\nfn main() { print(lib.add(2, 3)) }\n",
            "// mode: test\nimport lib\n\ntest \"adds integers\" { assert_eq(lib.add(2, 3), 5) }\n".into(),
            "The public API is in `src/lib.yx`. The executable demonstrates it.",
        ),
        "cli" => (
            "app",
            include_str!("../../data/project-templates/cli.yx"),
            "import app\nimport std.env\n\nfn main() {\n  let args = env.args()\n  if args.len() > 1 { print(app.greeting(args.at(1))) }\n  else { print(app.greeting(\"Yerux\")) }\n}\n",
            "// mode: test\nimport app\n\ntest \"greets the supplied name\" { assert(app.greeting(\"Ada\").eq(\"Hello, Ada!\")) }\n".into(),
            "The executable accepts an optional name. Try `yerux run src/main.yx -- Ada`.",
        ),
        template => {
            let framework = framework(template)?;
            if name == framework.name {
                return Err(format!("project name {name:?} conflicts with its framework dependency"));
            }
            let url = format!("https://github.com/yerux-lang/{}.git", framework.name);
            manifest.push_str(&format!(
                "{} = {{ git = \"{url}\", tag = \"{}\" }}\n",
                framework.name, framework.tag
            ));
            (
                "app",
                framework.sample,
                "import app\n\nfn main() { print(app.greeting()) }\n",
                format!(
                    "// mode: test\nimport app\n\ntest \"renders the greeting\" {{ assert(app.greeting().contains(\"{}\")) }}\n",
                    framework.expected
                ),
                framework.description,
            )
        }
    };
    let readme = format!(
        "# {name}\n\n{description}\n\nInstall [Yerux](https://github.com/yerux-lang/yerux/releases), then run:\n\n```sh\nyerux lock\nyerux build --locked\nyerux run --locked\nyerux test --locked\n```\n\nCommit `yerux.toml` and `yerux.lock` together when updating dependencies.\n"
    );
    let module_path = PathBuf::from("src").join(format!("{module}.yx"));
    if let Some(parent) = root.parent().filter(|p| !p.as_os_str().is_empty()) {
        fs::create_dir_all(parent)
            .map_err(|err| format!("cannot create {}: {err}", parent.display()))?;
    }
    fs::create_dir(root).map_err(|err| format!("cannot create {}: {err}", root.display()))?;
    let files = [
        (Path::new("yerux.toml"), manifest.as_str()),
        (module_path.as_path(), sample),
        (Path::new("src/main.yx"), main),
        (Path::new("tests/smoke.yx"), test.as_str()),
        (Path::new("README.md"), readme.as_str()),
        (Path::new(".gitignore"), "/.yerux/\n/target/\n"),
        (Path::new(".github/workflows/ci.yml"), WORKFLOW),
    ];
    for (relative, content) in files {
        let path = root.join(relative);
        let result =
            fs::create_dir_all(path.parent().unwrap()).and_then(|()| fs::write(&path, content));
        if let Err(err) = result {
            let mut message = format!("cannot write {}: {err}", path.display());
            if let Err(cleanup) = fs::remove_dir_all(root) {
                message.push_str(&format!("; could not remove incomplete project: {cleanup}"));
            }
            return Err(message);
        }
    }
    Ok(())
}
