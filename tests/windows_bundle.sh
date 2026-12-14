# Source from the repository root. Run the PE compiler directly on Windows or through Wine on Linux.
windows_bundle() {
  local compiler
  compiler=${YERUX_BIN:-${YERUX_WINDOWS_BUNDLE:-$PWD/target/yerux-windows-x64}/yerux.exe}
  if [[ ! -f $compiler ]]; then
    echo "no compiler at $compiler (build tools/build_windows_selfhost.sh target/yerux-windows-x64)" >&2
    return 2
  fi
  compiler=$(realpath "$compiler") || return 2
  windows_runner=()
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) ;;
    *)
      local wine
      wine=${WINE:-$(command -v wine || command -v wine64 || true)}
      if [[ -z $wine ]] || ! command -v "$wine" >/dev/null; then
        echo "Wine is required to run the Windows bundle (set WINE)" >&2
        return 2
      fi
      export LC_ALL=C.UTF-8 WINEDEBUG=${WINEDEBUG:--all}
      wine=$(command -v "$wine")
      [[ $wine = /* ]] || wine="$PWD/$wine"
      windows_runner=("$wine")
      ;;
  esac
  windows_compiler=("${windows_runner[@]}" "$compiler")
}

windows_path() {
  if (( ${#windows_runner[@]} )); then
    realpath -m --relative-to="$PWD" -- "$1"
  else
    cygpath -aw "$1"
  fi
}
