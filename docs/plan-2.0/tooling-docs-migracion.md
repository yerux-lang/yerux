> **Historical plan (2.0).** References below to the Rust compiler, generated C, `cc`, or a C backend describe the design at the time this plan was written. Since 3.0.0, the self-hosted compiler emits native code and does not require Rust or a C compiler. This plan is retained for history and is not a statement of current architecture.

# Yerux 2.0 · Tooling, documentación y migración

## Estado en 1.1.0, commit `367f71c`

El binario oficial Rust concentra el CLI y las herramientas. Su selector
`--selfhost` sólo redirige `build`, `check`, `c`, `run` y el bootstrap,
con una integración aparte para `fmt`. El driver Yerux entiende proyectos
simples y lee su nombre, pero no construye el grafo de dependencias ni aplica
`--locked`. La cadena de publicación se detalla en
[Bootstrap y release](bootstrap-y-release.md).

| Área | Evidencia del punto de partida |
|---|---|
| LSP | `src/lsp.rs` y `src/lsp/ide.rs` están en Rust. La prueba de integración `tests/lsp.rs` contiene 27 tests (`rg -c '^#\[test\]' tests/lsp.rs`). `YERUX=target/release/yerux bash tests/lsp_real.sh`: 69 programas, 1655 ítems, 1065 renombres aplicados y vueltos a comprobar, 0 fallos (459 s) |
| Formatter | `selfhost/fmt.yx` ya implementa un formateador. [SELFHOST.md](../SELFHOST.md#formatter-port-progress) registra 308/308 coincidencias e idempotencia en un corpus histórico de archivos que Rust reformateaba. Sondeo actual sobre `tests/fmt/ugly.yx`: 1/1 coincidencia byte a byte e idempotencia |
| Paquetes | `YERUX=target/release/yerux bash tests/packages.sh`: exit 0, grafo, lock e imports correctos. El gestor oficial resuelve dependencias transitivas por ruta y Git con SemVer y fija revisiones en `yerux.lock`. Usa Git externo y no tiene registro remoto. |
| Documentación | `YERUX=target/release/yerux DOCTEST_FILTER=16-tools bash tests/doctests.sh`: 1 aprobado, 0 fallos, 0 ignorados. El script cubre `docs/book/`, GUIDE y STDLIB, con el backend nativo de Rust por defecto. `docs/CLI.md` se generaba desde una tabla Rust con `scripts/gen_cli_doc.py`. |

El formatter se probó compilando `selfhost/fmt.yx` mediante
`target/release/yerux build selfhost/fmt.yx --native -o "$tmp/fmt"`.
Se comparó `"$tmp/fmt" tests/fmt/ugly.yx` con
`target/release/yerux fmt --stdout tests/fmt/ugly.yx` y con su propia segunda
pasada usando `cmp`. Las pruebas de esta tabla son parciales.

## Avance del formatter

`yerux fmt --selfhost --stdout FILE` y `yerux lsp --selfhost` comparten el
formateador Yerux en modo experimental. El LSP lo compila la primera vez que
lo necesita y le entrega el buffer sin guardar. Ambos rechazan resultados que
cambien los tokens del programa. Los tarballs Linux ya incluyen un binario
nativo del formateador; el instalador descarga o copia la versión que coincide
con el driver. Siguen pendientes el cambio de valor por defecto y los modos de escritura y
`--check` del CLI selfhost. La prueba
`cargo test -j1 --test lsp -- --test-threads=2` pasó 28/28, incluida la
comparación del buffer sin guardar con la salida del CLI y el rechazo de
una interpolación alterada. [Uso en el editor](../LSP.md).

## Avance del runner de tests

`yerux --selfhost test` ejecuta bloques de prueba en procesos aislados con el
backend C, desde archivos o directorios y con filtro por nombre. El arnés
puntual compara la salida con Rust para tres casos válidos y comprueba que
el runner sigue tras errores de compilación y ejecución. `--native` conecta
el backend AST experimental x86-64, con cobertura limitada. `--locked`
verifica el lock con el gestor en Yerux antes de ejecutar los tests del
proyecto. Los tests usan el mismo grafo de dependencias que build.
[Uso y prueba puntual](../SELFHOST.md#run-unit-tests-with-selfhost).

## Avance de paquetes

El compañero en Yerux resuelve grafos transitivos por ruta y Git,
incluidos rangos SemVer, etiquetas anotadas, revisión fijada, conflictos,
retroceso y actualización. La prueba puntual compara locks byte a byte
con Rust y verifica pins desde caché sin acceso al origen. `build`,
`check`, `run` y `test` de selfhost usan este grafo, preservan el ámbito de
imports por paquete y publican el lock con una operación atómica en
modo normal. `new`, `add`, `remove`, `lock` y `update` usan el gestor en Yerux para
los manifiestos que admite. Queda medir la compatibilidad con proyectos 1.x
más allá de los fixtures puntuales.
[Herramienta y alcance](../SELFHOST.md#experimental-package-metadata-tool).

El manual de CLI y la tabla del libro se generan con Python desde
`data/cli_commands.tsv`, también leído por la ayuda de Rust. Queda consumir
esa tabla desde la futura ayuda en Yerux.

## Avance en comprobaciones de documentación

`python3 scripts/gen_cli_doc.py --check` comprueba la referencia CLI y la
tabla del libro sin compilar. `DOCTEST_BACKEND=selfhost` ejecuta los
bloques con un driver Yerux instalado y su backend C, sin invocar Cargo
ni el compilador Rust. El filtro permite verificar un capítulo o bloque
concreto sin correr todo el libro.

Con el driver instalado, los capítulos 01, 03, 04 y 16 pasaron **13/13**.
En el capítulo 13 pasaron **4/5**. Ambos compiladores rechazan un `pub const`
sin anotación de tipo, pero el selfhost emite `pub-const-untyped` y el
doctest exige el mensaje de Rust con `explicit type`.
[Diagnósticos pendientes](../FRICTION.md#296-open-self-host-diagnostics-still-differ-from-the-rust-compiler-on-many-error-programs).

## Brechas y contratos que hay que conservar

- **Frontend para herramientas.** Exponer diagnósticos estructurados con ID de
  archivo, span, notas y códigos, árboles tolerantes a errores y un índice de
  símbolos y usos con identidad de cada binding. La CLI renderiza sus errores
  desde esa API y LSP usa los rangos directamente. El cargador debe admitir un
  overlay de buffers sin guardar y el mismo grafo de módulos que `check` y
  `build`. Evitar deducir tipos o referencias desde texto de stderr.
- **LSP y editor.** Portar el transporte JSON-RPC por stdio, incluyendo
  `--stdio`, encuadre por bytes, EOF e input parcial. Conservar offsets UTF-16,
  debounce y orden de publicación de versiones. Reusar lexer, checker y
  formatter. Llevar a pruebas de protocolo diagnósticos, símbolos, hover,
  definición, completado, referencias, rename, signature help, code actions,
  semantic tokens y formatting. Conservar el rechazo de renombres ambiguos y documentar que la cobertura
  actual de referencias y renombre se limita a archivos abiertos. Verificar VS Code
  con el binario instalado y medir latencia sobre proyectos reales antes de
  activar la opción por defecto.
- **Formatter.** Integrar una única implementación en el binario y compartirla
  con LSP. Portar el recorrido de archivos y directorios, exclusiones, salida
  de `--stdout` y el estado de salida de `--check`. Comparar todo el corpus
  actual, archivos limpios e inválidos incluidos. Verificar comentarios,
  Unicode, CRLF, enlaces y archivos omitidos. El layout canónico figura como
  Experimental, pero `fmt --check` es Stable. Documentar cualquier diferencia
  de estilo deliberada y verificar idempotencia y semántica.
- **Paquetes.** Portar en Yerux lectura y escritura de manifiesto y lock,
  comparación SemVer con prereleases, resolución determinista de grafos,
  inicio y actualización de caché Git, diagnósticos de conflicto e importación
  transitiva. Mantener `new`, `add`, `remove`, `lock`, `update` y los usos de
  `--locked` por proyectos y tooling. Un lock 1.x válido debe poder leerse
  sin reescribirlo en modo locked. La resolución con caché y locks fijados debe
  poder verificarse offline. El comando Git queda como requisito explícito
  para obtener dependencias Git. Mantener el arranque base sin Git ni red.
- **Resto de CLI y documentación.** Portar el runner de `test` (descubrimiento
  de archivos, filtros, resumen y códigos) y los comandos de usuario restantes,
  incluyendo `bench`, `doc` y `doctor`; acordar qué comandos experimentales
  se conservarán. Hacer que la nueva tabla declarativa del driver sea el origen
  de help y de CLI.md. Usar el compilador instalado para generar docs y correr
  ejemplos y doctests desde un checkout limpio. Enlazar la guía de migración
  desde README, guía, CHANGELOG y notas del RC. Revisar también el libro, LSP,
  paquetes, errores, targets y el texto de la extensión.

## Hitos, dependencias y esfuerzo

Estimaciones en días de un agente de tooling. Excluyen la implementación del
checker y backends generales, y el empaquetado contabilizado en Bootstrap y release.
Formatter, resolución y armazón de LSP pueden avanzar en paralelo después del hito 1.

| Hito | Entrega y dependencia | Días |
|---|---|---:|
| 1. Contratos y pruebas portables | Fijar commit y binario Rust 1.x como oráculo. Separar de Cargo los harnesses que arrancan el compilador y hacerlos aceptar ruta de binario, fixture y backend. Inventariar comandos, capacidades LSP, formatos y comportamiento Stable. Pactar con frontend la representación de spans y símbolos, diagnósticos, overlays y APIs de importación. | 3–5 |
| 2. Formatter integrado | Depende de 1 y de tokens con trivia y spans. Integrar formato en CLI y servidor, probar igualdad contra 1.x, no reescritura con `--check`, idempotencia y equivalencia sintáctica. | 3–5 |
| 3. Proyectos, paquetes y runners | Depende de 1 y de std.fs, TOML, ejecución de procesos y cargador de módulos. Portar etapas desde manifiesto/lock a resolución e integración con comandos de proyecto; preservar selección de versiones y la escritura transaccional. Ejecutar fixtures 1.x y probar dos resoluciones independientes, repositorios Git locales y caché offline. Completar `test`, `bench` y el runner de `run`. | 8–12 |
| 4. LSP | El transporte depende de E/S y JSON. Las funciones semánticas dependen de 1 y del frontend tolerante; diagnóstico de proyectos y formato dependen de 2–3. Primero sincronización y diagnóstico, luego navegación, edición y completado, finalmente pruebas de sesiones y editor. | 12–18 |
| 5. Documentación y migración con RC | Depende de 2–4, de los backends Linux y del instalador 2.0. Generar ayuda y docs, ejecutar la guía en dos proyectos reales, hacer pruebas de upgrades y vuelta a 1.x, fijar cambios en compatibilidad y dar instrucciones de retirada del driver Rust. | 4–7 |

Total aproximado **30–47 días de un agente**, además de las dependencias del frontend,
runtime, backends y la cadena de publicación.

## Guía de migración y compatibilidad

La [guía de migración](../MIGRATING_2.0.md) ya incluye la preparación en 1.x,
la prueba en paralelo del futuro RC y la vuelta a 1.x.

1. **Antes del cambio.** Publicar matriz por comando, plataforma, flags y
   env vars. Indicar qué configuraciones dejan de usar `YERUX_CC`, y cómo
   distinguir las opciones de backend nativo de las de exportación C. Si se
   retira una opción Stable, deprecarla primero en 1.x y anunciar el sustituto.
2. **Probar 2.0 en paralelo.** Instalar el RC en otro prefijo y apuntar allí
   `yerux.serverPath` o el cliente LSP equivalente. Guardar el manifiesto y lock
   existentes, ejecutar `yerux check`, `yerux build --locked`,
   `yerux test --locked` y `yerux fmt --check` con la versión nueva.
   Una prueba de instalación debe incluir un proyecto sin dependencias y otro
   con una mezcla de rutas y Git. Examinar cambios de estilo en un commit
   separado si los hubiera.
3. **Activar 2.0.** Mantener `--native` como alias del comportamiento por
   defecto en Linux y documentar los targets de publicación. Especificar qué
   hace `--selfhost` durante la transición y el reemplazo si se elimina;
   confirmar que el driver ya es Yerux en `doctor`. El frontend preserva la
   sintaxis y stdlib Stable y el formato contractual de errores. Alinear
   COMPATIBILITY con lo verificado y conservar una lista corta de features
   Experimentales, con su soporte por destino.
4. **Volver a 1.x si hace falta.** Volver a seleccionar el prefijo y la ruta del
   editor previos. Reponer el lock 1.x guardado si se optó por escribir un
   formato nuevo. No reutilizar binarios, cachés de build ni objetos `.yxo`
   entre versiones si sus cabeceras indican formatos incompatibles.

## Riesgos y criterio de hecho

- **Rename destructivo o spans corridos.** Usar IDs y validar todos los usos de
  un cambio antes de ofrecerlo. Incluir fixtures de texto no ASCII, múltiples
  buffers, imports sin guardar, archivo con errores y nombre homónimo.
- **Cambios silenciosos en proyectos.** Probar lectura y modo locked con
  locks 1.x, salida determinista, rechazo de cambios de lock y alineación de
  `check/build/run/test/lsp`. Comparar árboles de imports y revisiones exactas,
  además del programa final. No modificar el manifiesto ni el lock ante una
  resolución fallida.
- **Regresión de rendimiento o distorsión de las métricas.** Usar el mismo
  conjunto de proyectos y registrar resultados y latencias de 1.x y del RC
  (p50/p95). Fijar un presupuesto antes de cambiar el default y documentar
  diferencias observadas. Mantener pruebas basadas en protocolo y CLI para que
  funcionen incluso después de retirar Cargo.

Hecho cuando el binario instalado en ambos hosts Linux publicados pasa los
harnesses de CLI estable, paquetes, formatter, documentación, LSP y VS Code sin
Rust ni cc. Los fixtures de proyectos 1.x quedan verificables con `--locked`,
sin tocar su lock. La documentación y la guía se regeneran y se prueban desde
el tarball. Los únicos cambios de interfaz y las excepciones por plataforma
figuran en COMPATIBILITY y en la guía, con un procedimiento de rollback probado
en el RC.
