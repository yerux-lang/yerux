> **Historical plan (2.0).** References below to the Rust compiler, generated C, `cc`, or a C backend describe the design at the time this plan was written. Since 3.0.0, the self-hosted compiler emits native code and does not require Rust or a C compiler. This plan is retained for history and is not a statement of current architecture.

# Yerux 2.0 · Bootstrap y release

## Estado en 1.1.0, commit `367f71c`

Medición local en Linux x86-64 con GCC 14.2.0. Se midieron el bootstrap, dos empaquetados del host y la instalación local. La cobertura histórica del backend nativo propio
en [SELFHOST.md](../SELFHOST.md#native-x86-64-backend-in-yerux-selfhostnativeyx)
es 12 ejemplos dirigidos y 60/481 programas del corpus compatibles con el
backend nativo de Rust. Ese corpus completo y AArch64 no se volvieron a medir
en esta revisión.

| Comprobación | Resultado |
|---|---|
| `cargo build --release --locked`; `YERUX_SEED="$PWD/target/release/yerux" bash tests/selfhost_stage2.sh` | 7/7 etapas con C y ejecutables idénticos byte a byte entre generaciones 1 y 2. El directorio de runtime coincide, pasan las pruebas del driver y el script sale 0 (1027 s en esta máquina). |
| AST enlazado de los siete ejecutables de bootstrap y de `selfhost/native.yx`, entregado a `native` | 0/8. El primer rechazo de los ocho AST enlazados es `native: unsupported: impl Drop` (exit 3). El control mínimo imprime `42` (exit 0). El emisor se compiló con el backend nativo de Rust. |
| `YERUX_CC="$tmp/no-cc" "$tmp/c/yerux-self" build "$tmp/smoke.yx" -o "$tmp/hello"` | Falla con exit 1 al intentar ejecutar cc. El driver sin envoltorio Rust tampoco reconoce `--version` (exit 2). |
| Dos ejecuciones de `scripts/release.sh "$tmp/dist1"` y `scripts/release.sh "$tmp/dist2"`, comparadas con `cmp` y SHA-256 del binario extraído con `tar -xOzf` | 2/2 builds correctos. Los tarballs difieren (`90d04999…` y `9d47bdd6…`) y ambos contienen el mismo binario (`20826460…`). Se separaron las dos llamadas por dos segundos. |
| `bash tests/dist.sh` | `dist: ok`. Instalación offline y por espejo local `file://`, versión correcta y rechazo de checksums ausentes o alterados. |

Para repetir el sondeo nativo después de compilar la semilla Rust:

```bash
tmp=$(mktemp -d)
seed="$PWD/target/release/yerux"
YERUX_SEED="$seed" bash selfhost/bootstrap.sh "$tmp/c"
"$seed" build selfhost/native.yx --native -o "$tmp/native"
printf 'fn main() { print(42) }\n' > "$tmp/smoke.yx"
for src in "$tmp/smoke.yx" selfhost/{lexer,parser,resolve,types,codegen,fmt,yerux-self,native}.yx; do
  status=0
  { "$tmp/c/yerux-self" --emit-ast "$src" -o "$tmp/probe.ast" &&
    "$tmp/native" "$tmp/probe.ast" -o "$tmp/probe"; } || status=$?
  printf '%s: %s\n' "$src" "$status"
  if [ "$status" = 0 ] && [ "$src" = "$tmp/smoke.yx" ]; then
    test "$("$tmp/probe")" = 42 || exit 1
  fi
done
```

En esa revisión, la CI Linux ejecutaba el punto fijo C en PR y push a main. El job de etiquetas construía
dos binarios Rust musl con Cargo y rust-lld y valida un hello nativo con QEMU en
cross. Publica cinco archivos para el compilador (dos tarballs, dos sumas y
`VERSION`), más la extensión VS Code en otro job. En esa revisión, los instaladores web
y local extraían únicamente `bin/yerux`.
[Pruebas de CI](../../tests/run_all.sh), [workflow de release](../../.github/workflows/release.yml).

## Hitos que ya se pueden abordar

| Paso | Qué se desbloqueó | Qué falta para cerrarlo |
|---|---|---|
| 1. Contrato de semillas | El prototipo Linux x86-64 valida la semilla contra el hash fijado y reconstruyó las 10 etapas nativas en 46 s desde una copia aislada, sin Rust ni C. | Publicar una semilla por arquitectura con procedencia verificada y firma. |
| 2. Bootstrap nativo inicial | Se puede preparar la integración x86-64 con el emisor Yerux `selfhost/x64.yx` y su entrada IR. La [matriz registrada en B4](backend-runtime.md#hitos) pasó **630/630** programas con ese emisor y el lowering de Rust (commit `49ab94a`). El resultado pertenece a ese corpus y no se volvió a medir aquí. | Lowering en Yerux, enlace y reconstrucción de todas las etapas con el emisor propio. El bootstrap de producción sigue en C. |
| 3. Punto fijo reproducible | El empaquetado normalizado está hecho. En Linux x86-64, dos empaquetados del mismo binario con `YERUX_RELEASE_BIN` y `SOURCE_DATE_EPOCH=0` dieron el mismo SHA-256 (`8a5c6327…`). `bash tests/dist.sh` también comprobó los tarballs y sus checksums con dos horas de staging y máscaras de permisos distintas. | Reproducibilidad de builds nativos independientes e igualdad byte a byte de B2 y B3. La igualdad de los tarballs anteriores reutilizaba el mismo binario. |
| 4. CI y paquetes por plataforma | La receta de archivos y checksums y el flujo Linux de x86-64 y AArch64 ya se pueden reutilizar. El formateador nativo independiente se construye, empaqueta e instala al lado de `yerux` como precedente para otros componentes. [Receta y pruebas](../RELEASING.md). | CI del punto fijo con semillas fijadas, build AArch64 propio, auditoría del entorno sin compiladores externos y promoción de los mismos artefactos verificados. |
| 5. Instalación y retirada | Se puede preparar el smoke de proyectos con `build`, `check`, `run`, `test`, `--locked` y `new`/`add`/`remove`/`lock`/`update` del driver selfhost. La referencia y el libro regeneran las tablas de CLI desde datos compartidos, con Python. [Alcance del driver](../SELFHOST.md#experimental-package-metadata-tool). | Integrar la CLI Stable en el ejecutable de distribución, verificar una instalación nativa limpia y aprobar los RC en ambos hosts antes de retirar Rust. |

## Huecos que bloquean el cambio

- **Semilla y etapas.** `YERUX_SEED` evita Cargo si se suministra un binario compatible,
  pero la ruta existente aún invoca cc. `--stage2` usa C, siete ejecutables y
  `runtime/`, incluidas cabeceras y la función de arranque C que amplía la pila. `native.yx`
  es una herramienta aparte, compilada hoy por Rust, ausente de `--stage2`.
- **Entrada del backend.** `--emit-ast` sale antes de las comprobaciones de
  `codegen`. El driver nativo debe consumir un programa ya comprobado,
  monomorfizado y con sus operaciones de ownership explícitas. El rechazo de
  `impl Drop` del sondeo histórico corresponde al emisor AST `native.yx`. Para
  `x64.yx` falta bajar el frontend a IR en Yerux y probar las fuentes del
  compilador con ese pipeline.
- **Runtime y destino.** El emisor IR x86-64 ya reutiliza memoria y maneja
  desbordamientos de pila. Hay que verificar esas capacidades, la ABI y las
  syscalls de archivos, E/S, temporales y procesos con las etapas reales.
  AArch64 propio no tiene una ruta equivalente de bootstrap. Para código Yerux puro
  se requiere un ejecutable sin loader de libc ni enlazador externo; FFI y PE
  requieren decisiones y matrices de pruebas separadas.
- **Driver y distribución.** La ejecución habitual y la CLI oficial aún son Rust.
  El gestor de proyectos y tests ya tiene una ruta experimental con el driver
  instalado. Falta llevar esa ruta al ejecutable oficial, completar la cobertura
  de diagnósticos y verificar los contratos de `lsp`, `doctor` y `obj`.
  El instalador todavía distribuye el compilador principal Rust, que usa
  cc para su backend C y recurre al nativo cuando cc no está disponible.

## Secuencia y estimación

Los días son de un agente para bootstrap y release. No incluyen completar el
frontend, toolchain ni los backends, que se gestionan como dependencias. El contrato del paso 1 y el armazón de pruebas del paso 2 pueden desarrollarse
mientras se completa el backend.

| Paso | Trabajo y dependencia | Días |
|---|---|---:|
| 1. Contrato de semillas | Definir un manifiesto por SO/CPU con SHA-256, commit de fuentes, receta, versión y versión de formato de bootstrap. Fijar orden de etapas, hashes de fuentes y preludio y el rango de fuentes que admite la semilla. Publicar una semilla firmada por arquitectura y permitir obtenerla de un espejo o vía local. Durante la transición construir la primera semilla con el compilador Rust fijado a un commit, preferentemente con su backend nativo si cubre las etapas. B0 contiene el driver Yerux y su emisor propio. El C congelado puede archivarse para recuperación histórica; reconstruirlo requiere un compilador C y queda fuera de la ruta 2.0. | 3–4 |
| 2. Bootstrap nativo inicial | Depende del frontend comprobado y del backend propio x86-64 capaz de emitir el compilador. Añadir una vía nativa a `build` y a la reconstrucción de etapas que incluya el emisor y el driver, con las mismas reglas de enlace estático y pila de los programas normales. Usar la semilla B0 para compilar el driver y todos sus componentes (B1). Ejecutar B1 para construir B2 y B2 para construir B3. Empaquetar preludio, stdlib y etapas dentro de `yerux` (despacho interno), conservando el contrato del instalador. El script de orquestación puede usar utilidades del sistema. La compilación y el enlace los hace el backend propio. | 5–8 |
| 3. Punto fijo reproducible | Depende de 2. Serializar símbolos, instancias, secciones y recursos en orden definido. Derivar el build ID del contenido y fijar el resto de metadatos de la distribución. Evitar datos volátiles como la hora o el directorio de trabajo. Remapear las rutas de fuentes y debug. Probar con dos directorios, usuarios y números de jobs distintos, con cachés vacías. Comparar B2 con B3 con `cmp` sobre el archivo binario final completo y comprobar el mismo SHA-256 entre las dos reconstrucciones limpias. Incluir todos los artefactos de producción y normalizar los tarballs (orden, permisos, dueños, mtime del commit y cabecera gzip). Mantener la igualdad del IR como diagnóstico adicional. | 4–6 |
| 4. CI y paquetes por plataforma | Depende de 2–3 y de la capacidad equivalente en AArch64. PR: bootstrap sin red y smoke x86-64 a partir de semilla fijada. Main: punto fijo completo y paridad con el compilador 1.x, con semillas x86-64 y AArch64, y pruebas en host ARM64 además de QEMU. Aislar bootstrap, reconstrucción y pruebas de ejecución en imágenes sin Rust, compiladores C ni ensamblador/enlazador; registrar `execve` en una corrida auditada. En release, comprobar que el tag señala el commit verificado, promover los artefactos de ambas reconstrucciones y firmar un manifiesto con sus hashes. | 5–7 |
| 5. Instalación y retirada | Depende de 4 y de la paridad de la CLI estable. Conservar nombres de assets, instalación offline y web, verificación de integridad y selección de RC. Verificar la firma con una clave anclada fuera del archivo descargado y probar rechazos con una firma o un hash alterado. Actualizar el aviso de cc y validar en un prefijo vacío con `doctor`, `build`, `run` y un proyecto con lockfile. Documentar compatibilidad y publicar un RC que use la cadena sin compiladores externos. Después promover 2.0 y retirar Rust de las rutas normales. | 4–6 |

Total estimado: **21–31 días de un agente de bootstrap y release**, más el trabajo
de frontend, CLI, runtime y backends que condiciona los pasos 2, 4 y 5.

## Transición, compatibilidad y versión

1. **1.x.** Conservar el compilador Rust y los defaults actuales. Agregar en paralelo
   la CI nativa experimental, entregar la semilla de prueba y mantener comparaciones
   diferenciales contra la versión Rust fijada. Si se retira una opción Stable,
   anunciar su sustituto y deprecarla en una versión menor 1.x antes de retirarla.
   Si el prototipo sólo arranca en x86-64, publicar la medición para ese destino.
2. **2.0 RC.** El `yerux` de los instaladores RC arranca en selfhost y emite nativo por
   defecto en Linux x86-64 y AArch64. Mantener `--native` como alias compatible.
   Publicar los cambios de opciones específicas del backend C. Si se conserva
   `yerux c`, ofrecerlo como exportación explícita, separada de la compilación normal.
   La versión 1.x sigue disponible para volver atrás. Dos RC consecutivas deben
   pasar las verificaciones en ambos destinos. La segunda usará como semilla el
   artefacto verificado de la primera y deberá poder repetir el arranque con la
   semilla anterior mediante una revisión compatible fijada.
3. **2.0 estable.** Actualizar [COMPATIBILITY.md](../COMPATIBILITY.md) con una fila
   Stable para la CLI del driver y un compromiso explícito de build nativo en los
   dos hosts Linux publicados. Retener contratos Stable (códigos de salida y
   diagnósticos, nombres y resultados de APIs, opciones documentadas) y leer los
   lockfiles 1.x sin reescribirlos con `--locked`. Cualquier modificación de formato
   necesita migración y pruebas. PE mantiene el estatus Experimental que ya tiene;
   documentar por separado el soporte de targets y la disponibilidad de compilador
   anfitrión. La identidad del ejecutable distribuido se verifica por release,
   commit, receta y arquitectura; las salidas binarias de usuario no son una ABI
   Stable por defecto.
4. **Retirada.** Tras las verificaciones del RC, dejar Rust fuera del build, CI obligatoria e
   instaladores de 2.0. Conservar la última versión Rust en el historial y como
   oráculo opcional durante el primer ciclo 2.x. Las ramas 1.x se mantienen aparte.
   Congelar `VERSION` como fuente del tag, ambas formas de la CLI de versión y el
   metadato de assets. Quitar el requisito de sincronizar Cargo.toml/Cargo.lock
   cuando se retire el build Rust. Versionar por separado el formato del manifiesto
   del seed y, si se distribuyen objetos, el formato de esos objetos.

## Riesgos y criterio de hecho

- **Confianza en la semilla.** Un punto fijo detecta inestabilidad y permite comparar
  artefactos. Una semilla alterada podría reproducir la misma alteración. Firmar y
  verificar procedencia, conservar la última semilla y su receta, y usar una
  reconstrucción independiente con la ruta Rust fijada como auditoría durante la
  transición. Documentar cualquier plataforma sin comprobación de diversidad.
- **Paridad del compilador.** Compilarse a sí mismo sólo cubre el subconjunto que usa
  el compilador. Exigir paridad en los contratos Stable del corpus, incluido
  diagnósticos y panics, además de la suite de proyectos y los programas reales.
  Los casos Experimentales excluidos deben estar enumerados por target.
- **Dependencias y binarios.** Un wrapper de C, rutas absolutas, timestamps, un
  runtime de stage distinto o la ausencia de un runner ARM64 pueden bloquear el
  release. Separar comprobación funcional, igualdad por destino y autenticidad de
  los assets. Una incompatibilidad detectada bloquea la promoción y deja publicado
  el 1.x anterior.

Hecho cuando una máquina limpia en cada host Linux publicado, sin red ni Rust
ni herramientas de compilación externas, construye B1–B3 a partir de fuentes y
de la semilla verificada, B2 y B3 coinciden byte por byte y otra máquina obtiene el
mismo hash para el mismo destino. Los artefactos empaquetados por ambas corridas
también coinciden. Las rutas de instalación web y offline verifican el hash e instalan esa misma
generación, y pasan paridad para el lenguaje, stdlib, diagnósticos y CLI Stable.
El job de release usa esos artefactos y su bitácora confirma que no se ejecutó
Cargo, rustc, cc ni un ensamblador o enlazador externo. El ejecutable del
compilador y el programa de control tampoco declaran intérprete dinámico ni
bibliotecas requeridas, comprobado con `readelf -l -d` desde el entorno de auditoría.
### Prototipo de semilla binaria Linux x86-64

El formato 1 contiene `yerux-self`, sus etapas ELF hermanas y el runtime
nativo. El manifiesto registra la versión, el commit completo de las
fuentes, el objetivo, la receta `native-bootstrap-v1` y el SHA-256 de cada
archivo. La versión y el commit son metadatos declarados por quien empaqueta.
El consumo es local. El orquestador comprueba el hash fijado del manifiesto
y los archivos de una copia privada antes de ejecutar el driver.

```sh
bash selfhost/binary-seed.sh pack /path/to/native-install /tmp/yerux-seed \
  "$(cat VERSION)" "$(git rev-parse HEAD)"
bash selfhost/binary-seed.sh verify /tmp/yerux-seed "$PINNED_SHA256"
bash selfhost/bootstrap.sh --binary-seed /tmp/yerux-seed "$PINNED_SHA256" target/selfhost
```

El operador obtiene `PINNED_SHA256` por un canal de confianza. Usar el hash
que acompaña a una descarga sin autenticar solo comprueba la integridad de la
transferencia. En la transición, `bootstrap-native.sh` puede crear la
instalación inicial con la semilla 1.x. La ruta `--binary-seed` compila las
etapas con el backend Yerux y regenera el runtime usando las fuentes locales.
La compatibilidad con fuentes de otros commits queda por medir.

Sobre las fuentes de `018d4c9`, el driver recompiló su propio ELF con
`YERUX_CC=/no/existe` y un PATH de utilidades del sistema en 7 s. Los dos
archivos dieron SHA-256
`3bc16e86282f6ed7212d80e6e8582b4d5ac9894b662d6804cb33251b3e6b0ede`.
En QEMU 10.0.13, dos ELF AArch64 generados por ese driver pasaron la prueba
de salida `42` y la de argumentos, stdin, stdout, stderr y código de salida 7.
`bash tests/selfhost_binary_seed.sh /path/to/native-install` comprueba que
el driver empaquetado puede emitir un ELF sin compiladores externos y que la
verificación rechaza hashes incorrectos, archivos extra, enlaces simbólicos
y binarios alterados.

En una copia aislada de `ac31e1c` creada con `git archive`, una ejecución de
`bootstrap.sh --binary-seed` terminó con código 0 en 46 s. Usó la
instalación de pruebas previa empaquetada como semilla, `YERUX_CC=/no/existe`
y un PATH que contenía solo las utilidades del sistema. Instaló diez ELF
x86-64 estáticos y regeneró el runtime nativo. Pasaron
`tests/selfhost_cli.sh` y `tests/selfhost_binary_seed.sh` sobre esa instalación.

### Diseño de firma y publicación

El workflow manual de previsualización verifica una firma Ed25519 separada
sobre el tarball de la semilla y exige el hash fijado de `MANIFEST`. Reconstruye
y empaqueta la CLI sin Cargo y conserva el resultado como artefacto de CI.
El índice firmado y la publicación de semillas siguen pendientes.

1. Construir la semilla en un checkout limpio del commit completo fijado para
   el release. Registrar el objetivo, la receta, el commit de la semilla anterior
   y el SHA-256 de su manifiesto en el registro de construcción. Dos
   reconstrucciones independientes deben producir los mismos binarios, el
   mismo manifiesto y el mismo tarball normalizado por objetivo. Publicar
   exactamente el tarball verificado en ese gate.
2. Preparar un índice de release con versión, commit, objetivo, nombre del
   tarball, SHA-256 del tarball y SHA-256 de su `MANIFEST`. Firmar los bytes del
   índice con una clave Ed25519 de release fuera de CI. El verificador usa una
   clave pública fijada en el checkout o instalador de confianza. La clave y
   la identidad de firma no provienen del espejo. Para rotar la clave,
   distribuir la nueva huella a través de una actualización autenticada
   antes de usarla para firmar el siguiente release.
3. Adjuntar el tarball, el índice y su firma a un release inmutable. Un espejo
   local puede proporcionar esos mismos tres archivos. El consumidor verifica
   primero la firma, selecciona la versión y el objetivo explícitos y valida el
   hash del tarball antes de extraerlo. Después pasa el hash de `MANIFEST` que
   figura en el índice a `bootstrap.sh --binary-seed`. CI fija versión y digest
   por objetivo para que el espejo no pueda escoger otra versión.
4. Probar el flujo offline en un checkout limpio sin compiladores instalados.
   Incluir rechazos por firma, clave, versión, objetivo y hashes incorrectos.
   Mantener accesibles la semilla anterior, su índice y la receta durante la
   transición. Linux x86-64 es el primer objetivo. La publicación para AArch64
   requiere verificar una reconstrucción del compilador en ese host.
