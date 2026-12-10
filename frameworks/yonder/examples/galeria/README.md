# galeria

The full example: counter, to-dos, validated form, navigation, a progress bar animated by ticks and a light or
dark palette. The frames in `golden/` are compared by the tests.

```sh
yerux run                                   # every page as text
yerux run src/main.yx -- motion             # one page
yerux run src/main.yx -- todos svg > todos.svg
yerux run src/main.yx -- todos svg dark > todos-dark.svg
yerux test
```
