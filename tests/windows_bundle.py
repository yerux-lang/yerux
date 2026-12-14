"""Run the Windows selfhost bundle from a native Windows host or under Wine."""

import os
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parents[1]


def add_compiler_arguments(parser):
    parser.add_argument("--yerux", type=Path, default=os.getenv("YERUX_BIN") or None,
                        help="path to the bundled yerux.exe")
    parser.add_argument("--wine", default=os.getenv("WINE"),
                        help="Wine binary for running yerux.exe on Linux")


def compiler_command(parser, args):
    bundle = Path(os.getenv("YERUX_WINDOWS_BUNDLE") or ROOT / "target/yerux-windows-x64")
    compiler = (args.yerux or bundle / "yerux.exe").resolve()
    if not compiler.is_file():
        parser.error(f"no compiler at {compiler} (build tools/build_windows_selfhost.sh target/yerux-windows-x64)")
    if os.name == "nt" and not args.wine:
        return [compiler]
    wine = shutil.which(args.wine) if args.wine else shutil.which("wine") or shutil.which("wine64")
    if not wine:
        parser.error("Wine is required to run the Windows bundle (use --wine or WINE)")
    return [Path(wine).absolute(), compiler]


def build_command(compiler, source, output):
    # Wine maps the subprocess cwd to a Windows path. Relative arguments work with any drive mapping.
    destination = str(output) if os.name == "nt" else os.path.relpath(output, ROOT)
    return [*compiler, "build", source, "-o", destination]


def compiler_env():
    env = os.environ.copy()
    if os.name != "nt":
        env["LC_ALL"] = "C.UTF-8"
        env.setdefault("WINEDEBUG", "-all")
    return env


def pe_rejection(lines):
    for line in lines:
        if line.startswith("x64: unsupported:") and "Windows target" in line:
            return line.removeprefix("x64: unsupported: ").removesuffix(" on the Windows target")
    return None
