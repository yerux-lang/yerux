//! `yerux --help`, `yerux help [COMMAND]` and `yerux COMMAND --help`: one table describes every subcommand, and
//! docs/CLI.md is written from the same words. Help goes to stdout and exits 0; a wrong command line prints the usage
//! to stderr and exits 2.

struct Command {
    name: &'static str,
    summary: &'static str,
    usage: &'static str,
    details: &'static str,
}

// Commands are shared with the documentation generator. The last two fields
// use a literal \n for a line break in the help output.
fn commands() -> impl Iterator<Item = Command> {
    include_str!("../data/cli_commands.tsv")
        .lines()
        .skip(1)
        .map(|line| {
            let mut fields = line.split('\t');
            Command {
                name: fields.next().expect("command name"),
                summary: fields.next().expect("command summary"),
                usage: fields.next().expect("command usage"),
                details: fields.next().expect("command details"),
            }
        })
}

fn find(name: &str) -> Option<Command> {
    let name = match name {
        "-V" | "--version" => "version",
        "tokens-positioned" | "ast-file" | "ast-expr" | "ast-stmt" | "resolve-file"
        | "locals-file" | "types-file" => "tokens",
        n => n,
    };
    commands().find(|c| c.name == name)
}

/// The overview printed by `yerux --help`.
pub fn overview() -> String {
    let mut s = String::from("yerux: the Yerux compiler and tools\n\nusage: yerux COMMAND [ARGS]\n       yerux help [COMMAND]\n       yerux COMMAND --help\n\ncommands:\n");
    for Command { name, summary, .. } in commands() {
        s.push_str(&format!("  {:<8} {}\n", name, summary));
    }
    s.push_str("\nexit status: 0 success, 1 the program or the check failed (diagnostics on stderr), 2 a bad command line.\nenvironment: YERUX_CC (C compiler), YERUX_LOCS / YERUX_BACKTRACE (source locations in panics), YERUX_LSP_DEBOUNCE_MS.\n`yerux --selfhost COMMAND ...` runs the self-hosted front end (docs/SELFHOST.md).\n");
    s
}

/// The help of one command, or None when there is no such command.
pub fn command(name: &str) -> Option<String> {
    let Command {
        name,
        summary,
        usage,
        details,
    } = find(name)?;
    let usage = usage.replace("\\n", "\n");
    let mut s = format!("yerux {name}: {summary}\n\nusage: {usage}\n");
    if !details.is_empty() {
        s.push_str(&format!("\n{}\n", details.replace("\\n", "\n")));
    }
    Some(s)
}

/// `usage: ...` lines of one command (for error messages).
pub fn usage_of(name: &str) -> Option<String> {
    find(name).map(|c| format!("usage: {}", c.usage.replace("\\n", "\n")))
}

/// The usage for a wrong command line (stderr).
pub fn usage() -> String {
    "usage: yerux COMMAND [ARGS]   (yerux --help lists the commands, yerux COMMAND --help describes one)".to_string()
}

/// Handles `--help`, `-h`, `help [COMMAND]` and `COMMAND --help|-h`; Some(exit status) when it did.
pub fn dispatch(args: &[String]) -> Option<i32> {
    let first = args.first()?.as_str();
    if matches!(first, "--help" | "-h") || (first == "help" && args.len() == 1) {
        print!("{}", overview());
        return Some(0);
    }
    if first == "help" {
        return Some(match command(&args[1]) {
            Some(text) => {
                print!("{}", text);
                0
            }
            None => {
                eprintln!("yerux: no command '{}'\n{}", args[1], usage());
                2
            }
        });
    }
    // `yerux run prog.yx -- --help` is the program's flag
    let own = args[1..].iter().take_while(|a| a.as_str() != "--");
    if find(first).is_some() && own.clone().any(|a| a == "--help" || a == "-h") {
        print!("{}", command(first)?);
        return Some(0);
    }
    None
}
