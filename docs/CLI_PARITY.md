# Paridad de la CLI nativa de Yerux

Referencia: [tabla de comandos de Yerux 2.2.0](../data/cli_commands.tsv), commit `1082442`.
Estado vigente para 3.1.0: el compilador selfhost es el único driver y `build` usa la ruta IR optimizada por
defecto. La tabla se conserva como inventario de paridad de comandos durante la migración desde Rust; las opciones
`--backend-c` y las referencias al compilador Rust que aparecen en sus filas son históricas. Para la sintaxis
vigente, consulta [CLI.md](CLI.md).

| Comando | Estado en `yerux-self` |
| --- | --- |
| `build` | Ruta IR optimizada por defecto; `--direct` opta por el emisor AST en Linux x86-64; `--target linux\|x86-64\|aarch64\|windows`, `--debug`, `--release`, `--no-opt`, `--dwarf` (Linux x86-64) y `--obj`. Acepta archivos, manifiestos y directorios de proyecto. `--native` se conserva como opción compatible. |
| `run` | Compila y ejecuta el destino host, reenvía stdin, stdout, stderr y los argumentos después de `--`, y devuelve el estado de la aplicación. En Linux, Windows PE puede ejecutarse con Wine si está instalado. |
| `test` | Archivos, directorios y proyecto actual; `--filter TEXT`, `--no-opt` y `--locked`. `--locked` se aplica al proyecto actual, incluidas sus dependencias. |
| `check` | Acepta `--locked` y entradas de proyecto. Comprueba tipos y ownership, y comprueba los cuerpos genéricos instanciados antes de emitir código. |
| `fmt` | Archivos o directorios, `--check`, `--stdout` y el proyecto actual; el driver verifica que se conserven los tokens significativos. |
| `doc` | Markdown por defecto, `--html`, `-o DIR` y entradas de archivo o directorio. |
| `lsp` | Transporte stdio, diagnósticos de sintaxis y tipos con búferes abiertos en el paquete y sus dependencias, definición de bindings locales e ítems importados, incluidas dependencias del lockfile, hover de nivel superior del mismo archivo y formato del búfer vía `fmt --stdout`. Acepta `--stdio` y `--selfhost`. Faltan referencias y renombrado semánticos, completado, ayuda de firmas, símbolos de documento y tokens semánticos. |
| `new` | Proyecto básico y las siete opciones de `--template`: yoke, yawl, yurt, yarrow, yonder, lib y cli. Reutiliza los ejemplos y etiquetas fijados de 2.2.0. Genera CI con la semilla nativa firmada de 2.1.2. |
| `init` | Extensión de selfhost. Inicializa el directorio actual o uno indicado conservando los archivos existentes. |
| `add` | `--path DIR [--version REQ]` o `--git URL [--tag TAG \| --version REQ]`; modifica manifiesto y lockfile. |
| `remove` | Elimina una dependencia directa y conserva las dependencias transitivas aún requeridas. |
| `lock` / `update` | Escritura, comprobación con `--locked` y resolución nueva con `--update`. `update` es alias de `lock --update` en selfhost. |
| `version` | `version`, `--version` y `-V` consultan el mismo `runtime/VERSION`. El nombre mostrado corresponde al ejecutable invocado. |
| `doctor` | Comprueba etapas, biblioteca y utilidades del host. |
| `help` | `--help`, `help [COMMAND]` y `COMMAND --help`. Respeta el separador `--` de `run`. |
| `completions` | Extensión de selfhost. Genera scripts para Bash, Zsh y Fish con comandos, opciones y valores de plantillas y destinos. |
| `tokens` y volcados del front-end | Disponibles `tokens`, `tokens-positioned`, `ast-file`, `ast-expr`, `ast-stmt`, `resolve-file`, `locals-file` y `types-file`. Imprimen las representaciones de las etapas Yerux. El árbol usa espacios distintos, la resolución conserva el orden de visita y las trazas de tipos pueden emitir filas complementarias. |
| `c` | Comando de compatibilidad histórica; no hay backend C en el compilador 3.1.0. |
| `ir` | Vuelca el IR breve optimizado. `--full` incluye tablas y ubicaciones; `--no-opt` muestra el IR sin las pasadas de optimización. Acepta proyectos y `--locked`. |
| `bench` | Archivos, directorios y proyecto actual; `--runs N`, `--filter TEXT`, `--no-opt` y `--locked`. Cada bloque tiene un calentamiento y reporta mínimo, mediana y media. |
| `obj` | `build`, `info` y `check` para archivos `.yxo`; `build`, `run` y `check` aceptan `--obj`. |

## Brechas actuales

Las diferencias restantes del CLI están descritas en [CLI.md](CLI.md), [LSP.md](LSP.md),
[WINDOWS.md](WINDOWS.md) y [WINDOWS_SELFHOST.md](WINDOWS_SELFHOST.md). Esta tabla de migración ya no es una
hoja de ruta: la ruta IR, el backend AArch64, el target PE y el driver selfhost están implementados.

## Pruebas locales dirigidas

Con un directorio de etapas de esta revisión:

```sh
bash tests/selfhost_cli.sh /ruta/a/yerux-self
bash tests/selfhost_pe.sh /ruta/a/yerux-self
bash tests/selfhost_project_templates.sh /ruta/a/yerux-self
SELFHOST_BIN_DIR=/ruta/a/etapas bash tests/selfhost_diagnostics.sh
YERUX_RUST="$PWD/target/debug/yerux" SELFHOST_BIN_DIR=/ruta/a/etapas bash tests/selfhost_parity.sh
YERUX=/ruta/a/yerux-self python3 tests/lsp_session.py --bindings
YERUX=/ruta/a/yerux-self python3 tests/lsp_session.py --packages
```

El smoke de CLI usa un `PATH` de utilidades básicas, con `YERUX_CC=/no/existe`.
El de plantillas usa repositorios Git locales y prueba `build --locked`,
`run --locked` y `test --locked` en cada plantilla.
