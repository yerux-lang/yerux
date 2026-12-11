use std::{
    fs,
    process::Command,
    time::{SystemTime, UNIX_EPOCH},
};

fn temp() -> std::path::PathBuf {
    std::env::temp_dir().join(format!(
        "yerux-project-{}",
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ))
}

#[test]
fn new_build_and_run_project() {
    let root = temp();
    let status = Command::new(env!("CARGO_BIN_EXE_yerux"))
        .args(["new", root.to_str().unwrap()])
        .status()
        .unwrap();
    assert!(status.success());
    assert!(root.join("yerux.toml").is_file());
    assert!(root.join("src/main.yx").is_file());
    let build = Command::new(env!("CARGO_BIN_EXE_yerux"))
        .current_dir(&root)
        .arg("build")
        .status()
        .unwrap();
    assert!(build.success());
    assert!(root.join("yerux.lock").is_file());
    let run = Command::new(env!("CARGO_BIN_EXE_yerux"))
        .current_dir(&root)
        .arg("run")
        .output()
        .unwrap();
    assert!(run.status.success());
    assert!(String::from_utf8_lossy(&run.stdout).contains("Hello from Yerux!"));
    fs::remove_dir_all(root).unwrap();
}

fn checked(command: &mut Command) -> String {
    let output = command.output().expect("start subprocess");
    assert!(
        output.status.success(),
        "{command:?}: {}\n{}",
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
    String::from_utf8(output.stdout).unwrap()
}

#[test]
fn all_project_templates_build_and_test_with_local_git_fixtures() {
    let root = temp();
    let remotes = root.join("remotes");
    fs::create_dir_all(&remotes).unwrap();
    let config = root.join("gitconfig");
    fs::write(
        &config,
        format!(
            "[url \"file://{}/\"]\n\tinsteadOf = https://github.com/yerux-lang/\n",
            remotes.display()
        ),
    )
    .unwrap();
    let fixtures = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/project_templates");
    let cases = [
        ("cli", "", "", "Hello, Yerux!"),
        ("lib", "", "", "5"),
        ("yoke", "0.7.0", "", "Hello from Yoke!"),
        ("yawl", "0.7.0", "v0.7.0", "Hello from Yawl!"),
        ("yurt", "0.7.0", "", "Hello from Yurt at /hello/"),
        ("yarrow", "0.7.0", "v0.7.0", "<h1>Hello from Yarrow!</h1>"),
        ("yonder", "0.8.0", "", "Hello from Yonder!"),
    ];
    for (kind, version, tag, expected) in cases {
        let command = |dir: &std::path::Path| {
            let mut command = Command::new(env!("CARGO_BIN_EXE_yerux"));
            command
                .current_dir(dir)
                .env("GIT_CONFIG_GLOBAL", &config)
                .env("GIT_CONFIG_NOSYSTEM", "1")
                .env("GIT_ALLOW_PROTOCOL", "file");
            command
        };
        let name = format!("starter-{kind}");
        let app = root.join(&name);
        checked(command(&root).args(["new", &name, "--template", kind]));
        for path in [
            "yerux.toml",
            "yerux.lock",
            "src/main.yx",
            "tests/smoke.yx",
            "README.md",
            ".gitignore",
            ".github/workflows/ci.yml",
        ] {
            assert!(app.join(path).is_file(), "missing {kind}/{path}");
        }

        let manifest = fs::read_to_string(app.join("yerux.toml")).unwrap();
        let lockfile = app.join("yerux.lock");
        if version.is_empty() {
            assert!(!manifest.contains("git ="));
        } else {
            assert!(manifest.contains(&format!("https://github.com/yerux-lang/{kind}.git")));
            if tag.is_empty() {
                assert!(!manifest.contains("tag ="));
            } else {
                assert!(manifest.contains(&format!("tag = \"{tag}\"")));
            }
            let repo = remotes.join(format!("{kind}.git"));
            fs::create_dir_all(repo.join("src")).unwrap();
            fs::write(
                repo.join("yerux.toml"),
                format!("[package]\nname = \"{kind}\"\nversion = \"{version}\"\n"),
            )
            .unwrap();
            for fixture in fs::read_dir(fixtures.join(kind)).unwrap() {
                let fixture = fixture.unwrap();
                fs::copy(fixture.path(), repo.join("src").join(fixture.file_name())).unwrap();
            }
            let git = || {
                let mut git = Command::new("git");
                git.current_dir(&repo)
                    .env("GIT_CONFIG_GLOBAL", &config)
                    .env("GIT_CONFIG_NOSYSTEM", "1")
                    .args(["-c", "user.name=Test", "-c", "user.email=test@example.com"]);
                git
            };
            checked(git().args(["init", "--quiet"]));
            checked(git().args(["add", "."]));
            checked(git().args(["-c", "commit.gpgSign=false", "commit", "-qm", "fixture"]));
            if !tag.is_empty() {
                checked(git().args(["tag", tag]));
            }
            let revision = checked(git().args(["rev-parse", "HEAD"]));

            // Keep the manifest and the entire lock shape, substituting only the
            // revision so the real resolver can fetch from the offline mirror.
            let mut lock = fs::read_to_string(&lockfile)
                .unwrap()
                .parse::<toml_edit::DocumentMut>()
                .unwrap();
            let package = lock["package"]
                .as_array_of_tables_mut()
                .unwrap()
                .get_mut(0)
                .unwrap();
            let pin = package["rev"].as_str().unwrap();
            assert!(pin.len() == 40 && pin.bytes().all(|c| c.is_ascii_hexdigit()));
            assert_eq!(package["version"].as_str(), Some(version));
            assert_eq!(
                package.get("tag").and_then(|value| value.as_str()),
                (!tag.is_empty()).then_some(tag)
            );
            package["rev"] = toml_edit::value(revision.trim());
            fs::write(&lockfile, lock.to_string()).unwrap();
        }

        checked(command(&app).args(["build", "--locked"]));
        let run = checked(command(&app).args(["run", "--locked"]));
        assert!(run.contains(expected), "{kind}: {run}");
        let tests = checked(command(&app).args(["test", "--locked"]));
        assert!(tests.contains("1 passed; 0 failed"), "{kind}: {tests}");
    }
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn template_rejects_unknown_name_and_preserves_existing_directory() {
    let root = temp();
    let compiler = env!("CARGO_BIN_EXE_yerux");
    let invalid = Command::new(compiler)
        .args(["new", root.to_str().unwrap(), "--template", "unknown"])
        .output()
        .unwrap();
    assert!(!invalid.status.success());
    assert!(String::from_utf8_lossy(&invalid.stderr).contains("unknown project template"));
    assert!(!root.exists());

    fs::create_dir(&root).unwrap();
    fs::write(root.join("README.md"), "Existing work").unwrap();
    let existing = Command::new(compiler)
        .args(["new", root.to_str().unwrap(), "--template", "lib"])
        .output()
        .unwrap();
    assert!(!existing.status.success());
    assert_eq!(
        fs::read_to_string(root.join("README.md")).unwrap(),
        "Existing work"
    );
    assert!(!root.join("yerux.toml").exists());
    fs::remove_dir_all(root).unwrap();
}
