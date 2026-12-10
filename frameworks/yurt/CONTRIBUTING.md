# Contributing

Use the Yerux version listed in the README and run `bash check.sh`. Add a test to the example
that exercises the behavior you change. The package uses the Yerux standard library and keeps example
fixtures with the examples that consume them.

CI runs the same command. Set the repository variable `YERUX_VERSION` to install a compatible
published compiler. The default builds Yerux at the pinned post-rc3 upstream revision and
installs it with Yerux's installer.
