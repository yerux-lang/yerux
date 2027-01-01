# Proyectos y paquetes

`yerux new app` crea `app/yerux.toml`, `app/src/main.yx` y `app/tests/`.

Desde la raíz del proyecto, `yerux build` genera `target/<nombre>`,
`yerux run` compila y ejecuta el programa y `yerux test` ejecuta los bloques
de prueba de `tests/*.yx`.

## Plantillas de proyecto

```sh
yerux new my-app --template yawl
cd my-app
yerux lock
yerux build --locked
yerux run --locked
yerux test --locked
```

Elige `yoke` o `yawl` para una ruta web probada en proceso, `yurt` para
rutas con nombre, `yarrow` para una vista HTML, `yonder` para una vista
ASCII, `lib` para una biblioteca con ejecutable de ejemplo, o `cli` para
un comando que recibe argumentos. La plantilla crea un directorio nuevo con
`yerux.toml`, `src/`, `tests/`, `README.md`, `.gitignore`
y un workflow de GitHub Actions que instala Yerux.

`new` genera los archivos sin acceder a la red. Las cinco plantillas de
framework fijan en `yerux.toml` la última etiqueta estable de su framework en el
momento de publicar el compilador (hoy `v1.9.0` en Yoke, Yawl y Yurt, `v1.10.0` en Yarrow y `v1.15.0` en Yonder). Ejecuta
`yerux lock` para resolver esa etiqueta y guardar el commit resultante en
`yerux.lock`. Incluye el lockfile al publicar el proyecto.

El workflow generado instala, con el instalador de esa versión, el mismo Yerux
que creó el proyecto; resuelve las dependencias si falta el lockfile y usa
`--locked` para compilar y ejecutar los tests. Para pasar a otra versión, cambia
el número en `.github/workflows/ci.yml`.

La lista de etiquetas está en `framework_tag`, en `selfhost/pkg/starter.yx`. No
se consulta la red al crear un proyecto: la lista se actualiza al preparar cada
versión con `tools/check_framework_tags.sh` (ver [RELEASING.md](RELEASING.md)).
Las plantillas se seleccionan con el driver `yerux new`.

## Declarar dependencias

```toml
[package]
name = "app"
version = "0.1.0"

[dependencies]
geometry = { path = "../geometry", version = "^1.2" }
parser = { git = "https://example.com/parser.git", version = ">=1.2, <2" }
lexer = { git = "https://example.com/lexer.git", tag = "v0.8.0" }
```

`geometry = "../geometry"` abrevia una dependencia de ruta sin requisito
de versión. Las rutas relativas, incluidas las de repositorios Git locales,
se interpretan desde el manifiesto que las declara. Una dependencia por ruta
de un paquete Git debe permanecer dentro de su checkout. Cada clave de
dependencia debe ser un identificador de Yerux y coincidir con el nombre
del paquete. `std` está reservado para la biblioteca estándar.

También puedes editar el manifiesto desde la línea de órdenes.

```sh
yerux add geometry --path ../geometry --version '^1.2'
yerux add parser --git https://example.com/parser.git --version '>=1.2, <2'
yerux add lexer --git https://example.com/lexer.git --tag v0.8.0
yerux remove lexer
```

`add` y `remove` resuelven el grafo propuesto antes de guardar. Un error de
resolución conserva el manifiesto y el lock existentes.

## Versiones y resolución

Las versiones siguen SemVer, con versiones preliminares y metadatos de
compilación. Los requisitos admiten `^`, `~`, comparaciones, comodines e
intersecciones separadas por comas. Por ejemplo, `^1.2` admite versiones
desde `1.2.0` hasta antes de `2.0.0`, y `~0.4` admite parches de `0.4`.
Para admitir una versión preliminar, el requisito debe mencionar una versión
preliminar con los mismos números mayor, menor y de parche.
[Sintaxis de requisitos de versión](https://docs.rs/semver/latest/semver/struct.VersionReq.html)

Una dependencia de ruta toma su versión del manifiesto. Para un requisito de
versión de Git, Yerux prueba etiquetas SemVer, con o sin prefijo `v`, de
mayor a menor. La etiqueta seleccionada debe coincidir con la versión del
manifiesto en esa revisión. Un `tag` explícito selecciona la etiqueta exacta.
Si la entrada incluye `tag` y `version`, también se comprueba el requisito
contra el manifiesto seleccionado. Una entrada Git sin selector prefiere
`HEAD`. El comando `yerux add NAME --git URL` sin selector graba la etiqueta
estable más alta de forma explícita cuando existe. Si el repositorio carece
de etiquetas de versión estables, fija el commit de `HEAD` en el lock.

Yerux resuelve dependencias transitivas y comparte una fuente y una versión
por nombre de paquete. Si una restricción posterior invalida una revisión Git,
prueba otra candidata compatible. Los conflictos de fuente o versión y los
ciclos producen errores. Las fuentes disponibles son rutas y repositorios Git.

## Importar módulos

`import geometry` busca `src/geometry.yx` en la dependencia declarada, con
`src/lib.yx` como alternativa. `import geometry.curves` carga
`src/curves.yx` del mismo paquete. Se aplican las reglas habituales de
visibilidad de `pub` y los alias de `import ... as ...`.

Un import local (`import util`) se busca en la carpeta del archivo que se
compila, `<root>` (SPEC.md, sección 6). En un proyecto el archivo principal es
`src/main.yx`, así que los imports locales se resuelven en `src/`. Un
`yerux run main.yx` desde la raíz del paquete no ve `src/`, y falla con
`cannot find module`. Los nombres de dependencias se resuelven con
`src/<nombre>.yx` y, si no existe, `src/lib.yx`; tests/spec_conformance.sh lo verifica.

El orden de búsqueda es: la biblioteca estándar (`std.*`), después una dependencia
declarada cuyo nombre sea el primer segmento (aunque exista un archivo local con ese
nombre) y por último un archivo local. Un archivo de `src/` busca en `src/`; el
archivo compilado fuera de `src/` busca en su propia carpeta y, si no está, en
`src/`. tests/packages.sh fija este orden.

Cada módulo puede importar módulos locales y dependencias directas de su
propio paquete. Para importar una dependencia transitiva desde la aplicación,
declárala también en el manifiesto de la aplicación. Los comandos que reciben
un archivo, como `yerux run src/main.yx`, buscan el `yerux.toml` más cercano
en los directorios superiores.

### Un módulo por sistema

Junto a `foo.yx` se puede poner `foo.linux.yx`, `foo.windows.yx` o `foo.macos.yx`: `import foo` lee el del sistema para
el que se compila (`--target`, o el propio), y `foo.yx` solo cuando no lo hay. Así basta un `import` en todo el programa.
Vale en la carpeta del programa, en `src/` y en las dependencias (también `lib.linux.yx`). Todos los archivos de un
módulo deben ofrecer lo que el programa usa de él; el compilador solo comprueba el del destino, y `check`, `run` y
`test` usan siempre el propio, así que conviene compilar cada destino (`build --target`). El editor trabaja también con
los archivos del sistema propio: renombrar un símbolo no cambia los de los otros sistemas. `foo.yx` puede faltar si
están los archivos de todos los sistemas que se usan.

## Fijar y actualizar dependencias

Guarda `yerux.lock` en el control de versiones junto al manifiesto. Registra
el grafo completo, las versiones, las fuentes y los commits exactos de Git.
La resolución normal conserva las revisiones compatibles. Los checkouts
guardados en caché se pueden usar sin conexión. Las dependencias por ruta usan
los archivos actuales del disco, por lo que reproducir su contenido también
requiere conservar esos archivos.

- `yerux lock` resuelve el grafo y guarda el lock sin compilar.
- `yerux lock --update` resuelve de nuevo desde las fuentes configuradas y
  reconsidera las etiquetas que cumplen los requisitos.
- `yerux lock --locked` comprueba el lock existente. Usa `yerux build --locked`,
  `yerux run --locked` o `yerux test --locked` para exigirlo en CI. Si falta
  un checkout, Yerux intenta restaurarlo desde el commit que figura en el lock.
- Para migrar un lock antiguo sin versión de formato, ejecuta `yerux lock`.

Las dependencias Git requieren el comando `git`. Deja `.yerux/` y `target/`
fuera del control de versiones.

## Port a Yerux (experimental)

El [compañero de selfhost](SELFHOST.md#experimental-package-metadata-tool)
lee manifiestos simples, resuelve dependencias transitivas por ruta y
Git, y genera o verifica el lock de formato 1. Comprueba rangos SemVer,
retrocede al encontrar conflictos de revisión y reutiliza los pins
compatibles. `yerux --selfhost build`, `check`, `run` y `test` usan ese
grafo para resolver imports y aceptan `--locked`.

`yerux --selfhost new DIRECTORIO` crea el proyecto inicial y protege los
archivos existentes. `yerux --selfhost add` admite las opciones de ruta y
Git descritas arriba. `yerux --selfhost remove NOMBRE` quita una dependencia
directa y conserva los paquetes que siguen siendo necesarios por otras
dependencias. Ambos comandos resuelven el manifiesto antes de publicarlo. Desde la raíz del proyecto, `yerux --selfhost
lock` conserva los pins compatibles, `lock --locked` verifica el lock y
`update` equivale a `lock --update`.
