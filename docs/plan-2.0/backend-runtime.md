# Plan 2.0: backend nativo y runtime/stdlib sin libc

Medido sobre `main` en `367f71c`. Meta 2.0: el compilador escrito en Yerux genera el ejecutable con su propio
backend, sin Rust ni `cc`. Planes relacionados: `selfhost.md` (rama `mejora/claude-2`, front end) y
`bootstrap-y-release.md` (rama `mejora/codex-1`, semilla y publicación).

## Resumen

El backend nativo ya existe y cubre el corpus, pero está escrito en Rust. El trabajo de 2.0 es sobre todo
portarlo a Yerux. `selfhost/native.yx` no sirve como base: genera código directo desde el AST con una máquina de
pila y cubre una fracción pequeña del lenguaje.

## Estado medido

### Backend de Rust (`yerux build`), 627 programas

Corpus: `tests/*.yx` y `examples/*.yx` sin los `e[0-9]*`, más los programas de `examples/real`.

```bash
yerux build P --native            # x86-64
yerux build P --target aarch64
yerux build P --target windows
```

| Objetivo | Compila | Rechaza | Ejecución comprobada en esta medición |
|---|---:|---:|---|
| x86-64 Linux | 627 | 0 | 532 de `tests/` contra su golden: 530 iguales; `env_set` e `io_basic` difieren del golden pero C y nativo dan lo mismo (entorno de la medición) |
| AArch64 Linux | 627 | 0 | ninguna (no hay `qemu-aarch64` en el PATH); `docs/BACKEND.md` y las notas de AArch64 registran 433/433 en QEMU 10.0.13 |
| Windows PE | 601 | 26 | ninguna (no hay `wine`); ver `docs/WINDOWS.md` para la corrida en Windows Server 2022 |

Rechazos de Windows (primer motivo):

| Motivo | Programas |
|---|---:|
| syscall 61 (`wait4`, al soltar `process.Child`) | 13 |
| syscall 90 (`chmod`) | 3 |
| syscall 88 (`symlink`) | 3 |
| `extern` de `libm.so.6` | 2 |
| syscalls 9, 89, 86, 271 (`mmap`, `readlink`, `link`, `ppoll`) | 4 |
| `extern` `malloc` | 1 |

Un hola mundo nativo ocupa 3.356 bytes, es estático y sin cabeceras de sección; el del backend C ocupa 16.312
bytes y enlaza libc de forma dinámica.

### Las etapas del selfhost compiladas con `--native`

Las seis etapas medidas compilan (una medición por caso, equipo compartido: orientativo).

| Etapa | build `--native` | build C | tamaño nativo | tamaño C |
|---|---:|---:|---:|---:|
| types | 11,8 s | 18,2 s | 771 KB | 454 KB |
| codegen | 23,8 s | 37,7 s | 1,66 MB | 924 KB |
| yerux-self | 3,1 s | 5,7 s | 215 KB | 145 KB |

Usando como semilla las siete etapas compiladas con `--native`, `compile_selfhost` terminó en 19,7 s y produjo
las siete etapas (no comparé el C byte a byte con el de una semilla C).

### `selfhost/native.yx` (1.459 líneas)

`bash tests/selfhost_native.sh` en `fc474c8` (3 min 25 s, sale 0): los 12 programas dirigidos coinciden y **64 de
562** programas de `tests/` y `examples/` (11 %) compilan y coinciden con el backend nativo de Rust; los otros 498
quedan fuera del subconjunto y no hubo discrepancias.
Subconjunto según `docs/SELFHOST.md`: Int, Bool, texto, listas de una palabra, structs y enums sin datos. Quedan
fuera genéricos, closures, `Option`/`Result`, traits, floats, hilos y `Drop`. Su ELF usa un único segmento RWX y
un heap fijo de 256 MiB que nunca libera; el de Rust separa RX y RW.

**El backend propio no compila ninguna etapa del compilador.** Medición de `codex-1` (no repetida aquí): 0 de 8
AST enlazados (las siete etapas y `native.yx`); en los ocho, el primer rechazo es
`native: unsupported: impl Drop`, mientras el programa mínimo de control sí funciona. Según el código
(`selfhost/native.yx:1393`), el rechazo salta al recorrer las declaraciones, así que cualquier módulo enlazado con
un `impl Drop` basta aunque no se use (`std.fs`, `std.process`, `std.net` y los hilos del preludio tienen).
Quitar esa barrera no basta: detrás faltan genéricos, agregados con datos, closures, intrínsecos de bytes y
llamadas al sistema.

Además `--emit-ast` sale antes de las comprobaciones de `codegen` (`codex-1`): el backend necesita un programa ya
comprobado, monomorfizado y con las operaciones de propiedad explícitas.

### Tamaño de lo que hay que portar

| Componente (Rust) | Líneas |
|---|---:|
| IR (`ir`, `ir_num`, `layout`) | 4.928 |
| Optimizador (`opt`, `inline`, `sroa`, `memopt`, `loopopt`) | 3.454 |
| `regalloc` | 802 |
| x86-64 y PE (`x64`) | 5.833 |
| AArch64 (`a64`) | 2.193 |
| ELF dinámico y DWARF | 904 |
| **Total** | **18.114** |

### Rendimiento (`docs/PERF.md`, no remedido)

Nativo frente a backend C: gana en binary-trees (101 contra 136 ms) y spectral-norm (169 contra 216); pierde en
hashmap (63 contra 52), strings (271 contra 219) y fannkuch (268 contra 231). Frente a C a mano, el peor caso es
hashmap (unas 2,3 veces).

### Sin libc

- La stdlib no declara ningún `extern`: `fs`, `io`, `net`, `process` y `env` usan `__syscall` (105 apariciones),
  con numeración x86-64 que AArch64 y Windows traducen.
- El ejecutable nativo sin FFI no usa libc (asignador, hilos con `clone`/futex y pánicos salen del backend).
  Con `extern "C"` pasa a ELF dinámico con glibc, e hilos con pthread.
- La libc entra por el backend C: `src/c_runtime.h` y `src/c_selfhost_*.h` (unas 1.540 líneas no vacías), que es
  lo que hoy usa el selfhost.

## Brechas

1. **No hay backend en Yerux.** Falta IR, asignación de registros, emisor y runtime para casi todo el lenguaje.
2. **El front del selfhost debe entregar lo que el lowering necesita** (tipos de cada expresión, instancias
   genéricas, modos de propiedad, puntos de destrucción). Hoy esa información vive repartida en `codegen.yx`.
   Según `selfhost.md`, además el front tarda 198 s en hacer `check` de `codegen.yx` (Rust: 1,8 s) y agota la
   memoria (1,9 GB) con `examples/real/jsonq`.
3. **Ensamblador y enlazador:** no hacen falta como programas aparte (el emisor escribe bytes y ELF/PE de
   programa completo), pero `--separate` y los objetos por módulo dependen de `cc`.
4. **AArch64:** sin DWARF ni diagnóstico de desbordamiento de pila; nunca probado en hardware real.
5. **Windows:** 26 programas rechazados (tabla de arriba).
6. **Sin libc de verdad:** `extern "C"` exige glibc y el cargador dinámico; `std.net` no resuelve DNS.
7. **Herramientas que dependen de `cc`:** ASan/TSan de la suite, `--separate`, arranque del selfhost.
8. **Semilla:** sin Rust, el primer binario tiene que venir de una release verificable.
9. **Depuración:** ELF sin tabla de símbolos; DWARF solo en x86-64 Linux.

## Hitos

Esfuerzo en días de un agente. Son estimaciones por tamaño de código, no medidas.

| # | Hito | Depende de | Días | Hecho cuando |
|---|---|---|---:|---|
| B0 | Arnés oráculo: C, nativo Rust y nativo selfhost sobre el mismo corpus (stdout, código, primera línea de pánico), con paralelismo limitado y lista de SKIP por causa | — | 2 | un comando da la matriz y falla si baja el conteo |
| B1 | IR en Yerux (lowering desde el AST tipado) con volcado textual comparable al `ir` de Rust | brecha 2 (área front) | 15 | el volcado coincide en el subconjunto y crece con el corpus |
| B2 | Emisor x86-64 y ELF en Yerux, asignación de registros simple | B1 | 12 | pasa lo que hoy pasa `native.yx`, que se borra |
| B3 | Runtime emitido: asignador, String/List/Map, pánicos con posición, floats, hilos y syscalls | B2 | 10 | pasan los goldens de stdlib y concurrencia |
| B4 | Paridad del corpus x86-64 | B3 | 10 | 627/627 compilan y coinciden; depurador de asignaciones sin fugas |
| B5 | Punto fijo nativo: el compilador se compila a sí mismo sin `cc` ni Rust | B4 | 3 | dos generaciones byte a byte iguales |
| B6 | `regalloc` y optimizador | B4 | 12 | ningún benchmark más de 15 % peor que el nativo de Rust |
| B7 | AArch64 | B4 (mejor tras B6) | 10 | corpus en QEMU y al menos una corrida en hardware |
| B8 | Windows PE y los 26 rechazos | B4 | 8 | corpus de la VM sin rechazos salvo POSIX documentado |
| B9 | FFI dinámico, DWARF, símbolos | B4 | 7 | `ffi_native.sh` y `gdb_native.sh` con el compilador nuevo |
| B10 | Distribución de la semilla, CI sin Rust ni `cc`, retirada del backend C como camino de usuario | B5, B7, B8 | 4 | un contenedor sin `rustc` ni `cc` compila y prueba el proyecto |

Estado:

- **B0 hecho:** `tests/native_matrix.sh` con línea base de todo el corpus en `tests/native_matrix.pass`. Pasada
  completa (630 programas, `-j 2`, unos 7 minutos): C 630, nativo Rust 630, `native.yx` 65 (565 SKIP) y `yx` 630,
  sin ningún FAIL.
- **B1 empezado:** `selfhost/ir.yx` tiene el modelo del IR, su volcado y un lector (`tests/ir_roundtrip.sh`), y
  `selfhost/lower.yx` baja el árbol enlazado y comprobado del front a ese IR. Cubre funciones sobre `Int`, `Bool`,
  `Char`, `Text`, `String`, structs y enums compuestos de ellos, también genéricos, `Option` y `Result` (por valor, `view`,
  `mut` y como resultado); variables, campos, literales de struct y variantes con datos; `match` con patrones
  anidados, literales, rangos, `|` y guardas (como valor, solo de una palabra); el `Equal` derivado; `if` (también
  como valor), `while`, `for` sobre rangos sin `step`, `break`, `continue`, `return`, operadores, llamadas y `print`.
  De `String`: `new`, `from`, `len`, `push_str`, `push_int`, `push_byte`, `eq`, `byte`, `clear` y su destrucción (marcas de
  destrucción, `move`), con las rutinas de soporte como funciones del IR. De `List`: `new`, `len`,
  `push`, `pop`, `at`, `get`, `set`, `swap`, `clear` y `for x in lista`. Las listas y enums que poseen memoria se
  destruyen con rutinas propias y `match` los presta o mueve sus partes; su número en el nombre de la rutina es lo
  único que `tests/lower_ir.sh` no compara.
  `tests/lower_ir.sh` exige el mismo volcado, byte a byte, que `yerux ir --full --no-opt` sin sus líneas `ranges:`.
  Los temporales con memoria que se prestan a una función o a un método viven en una variable propia durante la
  llamada, como en Rust.
  Medido en 311 programas de `tests/` sin floats ni `import`: 80 idénticos, 0 distintos y 231 fuera del subconjunto
  (entonces, structs y funciones genéricos, `trait`, `impl`, alias, otros anchos numéricos, `defer`, `step`, `unsafe`,
  `comptime`, interpolación). Tampoco cubre tipos recursivos, nombres dentro de `|`, patrones de tuplas ni el
  operador `?`.
  `tests/lower_ir/generic_structs.yx` verifica el layout de structs genéricos anidados con campos que poseen memoria.
  `tests/lower_ir/methods.yx` y `generic_methods.yx` comprueban métodos inherentes de structs normales y genéricos,
  incluidos estáticos y receptores `view`, `mut` y por valor.
  `tests/lower_ir/generic_functions.yx` verifica instanciación explícita e inferida, llamadas entre genéricos
  y parámetros y retornos que poseen memoria.
  `tests/lower_ir/interpolation*.yx` comprueba interpolación de `Int`, `Bool`, `Char`, `Text` y `String`,
  incluidos temporales y la transferencia de su propiedad al formateador.
  `tests/lower_ir/split*.yx` cubre `String.split` con separadores UTF-8, piezas vacías y el pánico de separador vacío.
  `trait_impl.yx` y `generic_trait_impl.yx` cubren traits propios y métodos de `Show`, `Equal` y `Ordered`.
  `trait_drop.yx` comprueba que el destructor de un struct concreto corre una vez tras moverlo y antes de
  destruir sus campos en orden inverso.
  `constants.yx` cubre constantes enteras plegadas y el sombreado local.
  `method_type_parameters.yx` verifica métodos de instancia y de tipo con parámetros genéricos propios.
  `slices.yx` y `slice_bounds.yx` cubren préstamos de listas completas y subrangos, mutación y el pánico por
  límites inválidos. `callback_parameters.yx` compara el IR de llamadas indirectas con un retorno agregado y
  argumentos prestados. Los casos de `Float` y `Float32` cubren aritmética y conversiones, incluido el pánico
  al convertir a `Int`. Los de `UInt8` incluyen conversiones y aritmética comprobada y modular.
  `raw_memory.yx` verifica bloques `unsafe`, memoria, globales y una llamada al sistema.
  `string_raw.yx` cubre `String.raw_addr` y `push_raw` sobre campos con un fragmento UTF-8 multibyte.
  La pasada focalizada de `tests/lower_ir.sh` con `Y=target/debug/yerux` y las etapas del front-end ya construidas
  dio 63 idénticos, 0 distintos y 0 omitidos. `source_order.yx` comprueba el orden de imports anidados y la
  inclusión de un archivo sin posiciones emitidas.
- **B2, preparación hecha:** `yerux ir --full` añade al volcado literales, vtables, `extern` (nombres, llamadas y
  clase de cada argumento), `link`, `main`, ubicaciones, rangos declarados y la marca de biblioteca;
  `selfhost/ir.yx` lo lee entero. No incluye la información de depuración (B9).
- **B2 hecho salvo paridad completa:** `selfhost/x64.yx` genera desde ese volcado un ELF x86-64, estático o enlazado
  a libc si hay `extern`, con enteros, floats, hilos, pánicos con posición y desbordamiento de pila.
  `tests/x64_yx.sh` lo compara con el backend de Rust y es la columna `yx` de `native_matrix.sh`.
- **Decisión pendiente (usuario): retornos de llamada desde C.** El lenguaje no los tiene (el comprobador rechaza
  `fn` en un `extern`; diseño en `docs/FFI.md`, hito F3). Añadirlos cambia el lenguaje, el comprobador y el backend C,
  así que no se hace sin esa decisión. `x64.yx` ya usa la convención System V entre funciones Yerux.
- **B6 cerca del objetivo:** `selfhost/x64alloc.yx` asigna registros enteros y XMM por exploración lineal (tras dar
  nombre propio a los temporales que las copias de bucles reutilizan); `x64.yx` opera sobre esos registros, divide
  por constantes sin `idiv`, copia bloques cortos sin `rep movs` y cachea un bloque libre por tamaño en cada hilo.
  En `bench/src` (22 programas) la media geométrica es 1,06 veces el backend de Rust (era 1,7) y 18 cumplen 1,15.
  `x64.yx` no emite los bloques que solo saltan a otro (los saltos van directos al destino) y usa las formas cortas
  (`imm8`, `disp8`) de `add`, `sub`, `cmp` y de los accesos al marco. Con eso `fib` pasó de 1,26 a 1,0 veces el
  backend de Rust, y en los 18 programas medidos de `bench/src` la media geométrica es 1,04 y 14 cumplen 1,15
  (tiempo de usuario, mejor de 3, solo CPU). En esa medición previa quedaban por encima de 1,15 `sort` (1,33),
  `strbuild` (1,26), `textops` (1,19) y `binary_trees` (1,3, 40 ms de ejecución). Los cambios medidos después
  bajaron `sort` a 308,9 ms frente a 223,5 ms de C (1,38x) y `strbuild` a 216 ms frente a 197 ms de C (1,10x).
  `textops` quedó en 57 ms frente a 42 ms de C (1,36x). Sin `perf` en la máquina, el siguiente paso es un
  muestreo con `gdb` de `sort` para ver si pesan más los registros derramados del bucle interior o el código del
  tiempo de ejecución.
- **B6, inspección del código caliente:** `sort` calcula `x % 2147483648` en su generador de datos. `x64.yx`
  optimizaba divisores potencia de dos, pero excluía el límite `2^31`, por lo que emitía `idiv` dentro del bucle.
  Ahora ese caso usa la misma corrección de signo y máscara que las demás potencias de dos; se limita a `Div`/`Mod`
  con signo. El fixture `tests/x64_yx/signed_div_pow2.yx` compara casos positivos, negativos y `Int.MIN` con Rust.
  En una medición local de 5 ejecuciones de `sort`, el tiempo de usuario mediano de x64 pasó de 326,3 a 308,9 ms;
  C fue 223,5 ms (1,46x a 1,38x). La dispersión fue alta, así que el tamaño de la mejora es orientativo.
  El IR de `strbuild` mostraba ocho millones de llamadas a `__str_push_int` y otras ocho millones a `__str_push`
  desde `main`; cada `__str_push_int` llamaba además una vez a `__str_push`. El inliner ahora permite insertar
  `__str_push_int` en los bucles (conserva la llamada interna a `__str_push`): la mediana local de 3 ejecuciones
  bajó de 266 a 216 ms; C fue 197 ms (1,35x a 1,10x). Las salidas coincidieron en Rust, x64 y C. Insertar también
  `__str_push` causó un fallo en ejecución por la presión de registros, por eso queda como llamada. En `textops`,
  `split` crea/copía cada fragmento y `join` vuelve a copiarlos,
  mientras C recorre los separadores en una sola pasada; son trabajo/allocaciones de biblioteca, no spills del
  emisor. El perfil de 82 muestras de `textops` registró 21 en `__str_push`, 15 en `String.split` y 7 en
  `List<String>.join`; el resultado nativo más reciente fue 57 ms frente a 42 ms en C. No se retuvo ningún
  cambio del asignador/codegen para `textops`; una medición anterior dio 79,5 -> 83,1 ms en 7 pares y también
  señaló que la variación del host supera el efecto de la prueba. El benchmark C no asigna campos de `split`,
  así que la comparación identifica trabajo pendiente, no cuantifica una aceleración alcanzable.
- **B5, estado del lexer enlazado:** al emitir el AST enlazado con `yerux-self build selfhost/lexer.yx --emit-ast` y pasarlo
  a `lower`, se registran los `impl` de la biblioteca y se procesan sus constantes, firmas con slices o
  callbacks y primitivas de memoria. El preámbulo de concurrencia se carga por identificadores, de modo que la
  mención de `Shared` en un comentario de `std.fs` ya no lo enlaza al lexer.
  `lower` usa el `Pos` de los operadores unarios y de `for`, e incluye el archivo declarado en las ubicaciones
  del IR. `propagate.yx` cubre `?` sobre `Option` y `Result`, la limpieza de variables al retornar temprano y la
  conversión de error por una función nombrada. Quedan pendientes la conversión automática mediante `Show` y
  los casos donde el retorno temprano debe liberar un operando anterior que aún no tiene un dueño registrado.
  `string_slice.yx` cubre `String.slice` e `is_boundary` con UTF-8, incluido el pánico por cortar un carácter.
  `int_minmax.yx` cubre las llamadas a `Int.min` y `Int.max`. Los 44 casos también coincidieron al ejecutar el
  ELF x86-64 generado a partir del IR de `lower` compilado con `yerux-self build --stage`.
  `defer.yx` cubre la limpieza LIFO antes de los destructores, con fin de ámbito, `return`, `?`, `break` y
  `continue`. También prueba `defer __free(p)` como en `std.io.write_stdout_bytes`. `defer_value.yx` cubre
  `defer` dentro de los bloques que producen un valor. `string_chars.yx` compara la lectura y escritura UTF-8,
  incluidas las cuatro longitudes y el pánico por leer un byte de continuación. `char_conversion.yx` verifica
  las conversiones entre `Int` y `Char`, incluido el rechazo de sustitutos UTF-16.
  `string_push_slice.yx` cubre el préstamo de `String` y `Text`, un temporal y el pánico por un rango inválido.
  Los métodos de `String` ya no se escriben a mano en `lower`: se bajan desde `src/prelude_string.yx`, cuyo árbol
  recibe como tercer argumento, cuando el programa los pide (`search.yx` y `library.yx` cubren `starts_with`,
  `ends_with`, `contains`, `find`, `replace`, `trim`, `repeat`, `is_empty`, `char_count` y `panic`).
  `widths.yx` cubre los enteros de ancho fijo (aritmética comprobada y modular, comparaciones de `UInt64`,
  conversiones) y `float_from_bits`; faltan las conversiones entre `UInt64` y float y los literales mayores que
  `Int`. `text_as_string.yx` cubre prestar un `Text` donde se pide un `view String`. `closures.yx` cubre
  closures que toman prestadas variables durante una llamada o se quedan con ellas, funciones usadas como valor
  (thunks `__fnv`) y el destructor de entornos, con la numeración `closure__N` de Rust. `closures_owned.yx`
  cubre closures que poseen otras closures y thunks con parámetros que poseen memoria o resultado agregado.
  Faltan `spawn` y las closures de la biblioteca. `text_equality.yx`
  cubre las comparaciones de `Text` y `String`, que llaman a los `impl` de `src/prelude.yx` (ahora parte de la
  biblioteca que recibe `lower`). `concat.yx` cubre `String.concat` con temporales.
  `swap_owned.yx`, `reserve.yx`, `call_temporaries.yx` y
  `parenthesized_receiver.yx` cubren lo último que faltaba al lexer enlazado. En las pruebas de ejecución, los ELF
  que genera `x64.yx` coincidieron con Rust en 61 archivos para el lexer y 63 para el parser.
  `lower.yx` ahora registra la línea `sources` del árbol antes de bajar los cuerpos
  ([fricción 309](../FRICTION.md#309-fixed-the-linked-tree-had-no-ordered-table-of-source-files)).
  Con `target/debug/yerux ir --full --no-opt` como oráculo, el lexer (315 funciones),
  el parser (409) y el resolver (353) enlazados coinciden también en la tabla de archivos y las ubicaciones,
  con la normalización de `tests/lower_ir.sh` para rangos y nombres de auxiliares.
  `box.yx` verifica el layout y el lowering de `Box<T>` con `new`, `get`/`*b`, `take` y la
  destrucción de cajas anidadas que poseen memoria. El ELF emitido coincide con el de Rust en la salida
  y en el recuento de memoria (6 asignaciones, 6 liberaciones, 0 vivas).
  `box_recursive.yx` agrega una cadena de 50 000 nodos con cadenas propias y un árbol sesgado de 50 000
  ramas. El ELF emitido coincide con Rust con 128 KiB de pila (200 013 asignaciones, 200 013 liberaciones,
  0 vivas). La cadena usa un registro para la próxima celda y el árbol usa una lista de celdas pendientes.
  `box_cycles.yx` y `box_generic_cycle.yx` cubren los ciclos entre tipos de caja distintos, los ciclos
  entre una caja y una lista, y `clear()` seguido de reutilización. El ELF de `box_cycles.yx` coincide
  con Rust con 128 KiB de pila y libera las 250 005 asignaciones. Queda pendiente `Box<dyn Trait>`.
  La biblioteca que recibe el lowerer incluye ahora `Clone for List<T>` desde `src/prelude_list.yx`.
  `list_clone.yx` compara el IR de la copia de listas de escalares y de cadenas, y modifica ambas copias.
  `eq_temporaries.yx` cubre `String.eq` con temporales de ambos lados, incluidos el orden de evaluación
  y la liberación de los argumentos. `for_array.yx` compara el IR de la iteración sobre literales y variables
  de array con elementos copiables, incluidos `Bool` empaquetados y structs, con `break` y `continue`.
  `owned_call_temporaries.yx` comprueba el orden de evaluación y la transferencia de propiedad cuando un
  argumento por valor precede a un temporal prestado. El ELF emitido coincide con Rust y libera sus cuatro
  asignaciones. Los AST enlazados de `types.yx` y `codegen.yx` superan el `for` sobre el array de `Text`
  y la llamada a `add_signature` con temporales en `types.yx`. `temporary_list_receiver.yx` cubre
  `len()` y `get()` escalar sobre listas temporales, con salida idéntica a Rust y las tres asignaciones
  liberadas. Ambos módulos superan `bound_pair(subject).len()`. `atomic.yx` compara las cuatro operaciones
  atómicas del prelude (`Load`, `Store`, `CompareExchange` y `FetchAdd`) con `Atomic<Int>` y
  `Atomic<Bool>`. El ELF coincide con Rust y libera las dos asignaciones.
  Los AST enlazados de `types.yx` y `codegen.yx` ya emiten IR completo. Frente a `yerux ir --full --no-opt`
  con la normalización de `tests/lower_ir.sh`, conservar el temporal izquierdo de `!=` hasta después
  de la negación mejora la coincidencia de 642/647 a 646/647 funciones en `types.yx` y de 791/796 a
  795/796 en `codegen.yx` sobre las mismas fuentes. `unequal_temporaries.yx` cubre el orden de
  evaluación y liberación. El problema afectaba a `member`, `check_loop_subject`,
  `check_impl_headers`, `trait_method` y `unify_targets`.
  Con las fuentes de `0acf748`, quedaba una copia del literal `-1` en `member` antes del argumento
  temporal `unknown()`. Al tratar el entero con signo como literal, el IR enlazado coincide byte a byte:
  649/649 funciones en `types.yx` y 798/798 en `codegen.yx`. `signed_call_temporaries.yx` comprueba
  el orden de evaluación con un literal y con una variable negada.
- **B5, inventario de los 24 archivos de `selfhost/`:** sobre `4d16bac` con los ajustes de préstamos y
  ubicaciones de las llamadas a `Option` y `Result`, los 23 módulos compilables dan IR idéntico.
  Se usó `yerux-self build FUENTE --emit-ast`, se ejecutó `lower AST FUENTE BIBLIOTECA.ast` con la
  biblioteca de `tests/lower_ir.sh` y se comparó con `yerux ir FUENTE --full --no-opt` usando la misma
  normalización. Para cada módulo sin `main`, la fuente fue un programa con `import MÓDULO` y un
  `fn main() {}`.

  | Módulos | IR idéntico a Rust |
  | --- | --- |
  | `ast`, `comptime`, `fmt`, `ir`, `lexer`, `locals`, `names`, `native`, `ownership`, `parser`, `resolve`, `semver`, `type_terms` | IR idéntico |
  | `types`, `codegen` | 665 y 815 funciones |
  | `package_manifest`, `package_git`, `package_resolve`, `package_tool` | 236, 470, 497 y 530 funciones |
  | `lower` | 1046 funciones |
  | `x64`, `x64alloc` | 456 y 344 funciones |
  | `yerux-self` | 438 funciones |

  Los cuatro módulos de paquetes superaron `Derive` con implementaciones explícitas de `Clone` y
  `Option<Int>.is_some()` al cargar los métodos de `src/prelude_opt.yx`. `option_predicates.yx`
  cubre receptores guardados y temporales con valores copiables y valores que poseen memoria.
  `uint64_literals.yx` comprueba el literal contextual `14695981039346656037` que usaba `package_git`,
  el máximo de `UInt64` y el límite de `Int`. `array_len.yx` comprueba longitudes fijas y la evaluación
  del receptor temporal. `result_map_err_position.yx` y `result_map_err_try.yx` comprueban las posiciones,
  el orden de evaluación y la liberación de los argumentos prestados de `map_err`.
- **B5, punto fijo ELF demostrado en Linux x86-64 (13/13).** La reserva de 16 MiB de `0017b57` permite emitir
  `lower` (2 614 751 bytes) y `codegen` (2 814 581 bytes). Desde una semilla preparada con Rust se
  encadenaron `yerux-self build FUENTE --emit-ast`, `lower AST FUENTE BIBLIOTECA.ast` y `x64 IR -o ELF`.
  Ambas generaciones usaron la misma biblioteca AST y un `PATH` limitado a utilidades del sistema.
  La primera generación reconstruyó los 13 ejecutables byte a byte: `lexer`, `parser`, `resolve`, `x64`,
  `a64`, `lower`, `yerux-self`, `types`, `codegen`, `fmt`, `ir`, `package_tool` y `native`.
  La cadena de la segunda generación compiló y ejecutó la regresión `result_map_err_position.yx`.
  El controlador usa esta cadena en `build --native` y `test --native`.
  `selfhost/bootstrap-native.sh` instala las etapas a partir de Yerux 1.x.
  La CI programa `tests/selfhost_elf_fixedpoint.sh` para comparar ambas generaciones vía la CLI,
  sin cabeceras C y con un `PATH` que solo contiene utilidades del sistema. El job instala QEMU y repite
  `tests/a64_yx.sh` con la instalación de segunda generación.
- **B5, concurrencia en `lower`.** Idénticos a Rust: `scope` y `spawn move` (`threads.yx`), `Shared`, `Locked`,
  `Mutex` y `Atomic` (`sync.yx`), canales con sus destructores genéricos (`channels.yx`), el grupo de hilos, y
  métodos sobre temporales (`temporary_receivers.yx`). De los 25 programas de `tests/` y `examples/` con `spawn`
  que Rust compila, los 25 dan el mismo IR, incluidos `http_server_loopback` y `http_server_fuzz`: `derive Clone`
  de structs y enums no genéricos (`derive_clone.yx`), arrays de tamaño fijo (`fixed_arrays.yx`) y campos escalares
  de un temporal con memoria (`temporary_field.yx`).
  Los programas de `tests/` sobre `std.cli`, `std.json` y `json.codec` dan el mismo IR.
  Pendiente: interpolar un temporal propio y `assert_eq` de tipos que no se comparan con una instrucción. El IR con hilos (los 25 programas con
  `spawn` de `tests/` y `examples/`) se ejecuta a través de `x64.yx` con la misma salida y código que el backend de
  Rust: `tests/x64_yx.sh $(grep -lw spawn tests/*.yx tests/programs/*.yx examples/*.yx)`.
  El parser emite la posición de `scope`, `for`, `while`, `if`, `match`, `return` y `parallel`; `lower` ya no la
  deduce de las líneas de la fuente.
  `prelude_spawn` no es un módulo aparte: `yerux-self` lo añade a los programas con `spawn` y Rust rechaza
  importarlo.
- **B3 casi cubierto en `x64.yx`:** el asignador libera y reutiliza (clases de tamaño, `mmap` aparte para bloques
  grandes) y `--debug-alloc` cuenta como `--native-debug-alloc`. La pasada completa de `native_matrix.sh` incluye los
  goldens de stdlib y concurrencia.
- **B4, paridad medida:** el emisor en Yerux pasa los 630 programas del corpus (stdout, código y primera línea de
  pánico). El lowering sigue siendo el de Rust. Falta comprobar fugas en todo el corpus con `--debug-alloc`.
- **B7, ELF AArch64 en QEMU.** `selfhost/a64.yx` lee el IR común y genera un ELF estático
  con registros virtuales en la pila, constantes de 64 bits, operaciones con desbordamiento
  modular, aritmética comprobada de enteros y comparaciones, saltos y llamadas directas
  con paso de argumentos en registros y pila.
  `tests/a64_yx.sh` comprueba en QEMU
  una salida con Unicode y una línea vacía, la igualdad byte a byte entre dos emisiones y
  un bucle con comparaciones y desbordamiento. Los pánicos de la aritmética de enteros y
  `assert` conservan la ubicación de la instrucción y el código 101. Pasa con IR de Rust
  y con IR de `lower` si se indica una instalación en `SELFHOST_BIN_DIR`.
  El runtime imprime texto, bytes, booleanos y enteros, incluido `Int.min`, con `write`
  de Linux. Los fixtures `branches`, `structs` y `for_array` de `tests/lower_ir` coinciden
  con el backend AArch64 de Rust. Los structs y arrays fijos usan slots en pila, copias de
  palabras, direcciones indexadas y comprobaciones de límites.
  `fixed_arrays`, `lists`, `strings`, `box`, `closures`, `closures_owned` y `concat`
  también coinciden. El asignador reutiliza bloques de 16 a 65 536 bytes (cabecera incluida),
  en clases de potencias de dos y arenas de 1 MiB que se conservan durante el proceso.
  Las reservas mayores usan `mmap` y `munmap` por bloque. El acceso a las listas libres
  y a la arena se sincroniza entre hilos. `heap_classes` cubre reutilización, varias arenas
  y ambos lados del umbral; la realocación sigue copiando el prefijo vivo.
  Las llamadas indirectas usan direcciones de función reubicadas y el mismo convenio que las
  llamadas directas. Se comprueba también un `panic` explícito con Unicode.
  La tabla de syscalls Linux traduce números constantes del IR y rechaza los dinámicos.
  `io_basic`, `io_stdin_all` e `io_exit` pasan sus goldens de stdout, stderr y código en QEMU
  con IR de ambos compiladores. También pasan `fs_basic`, `fs_links`, `env_basic` y `time_clock`.
  Las operaciones IEEE de `Float` y las conversiones de `Float32` coinciden en cuatro fixtures
  de `tests/lower_ir`. QEMU también comprueba los límites de conversión a entero y NaN.
  La traducción de `fork`, `dup2` y `poll` habilita `env_process`, `process_pipes`,
  `process_timeout` y `std_net_accept` en QEMU. Las operaciones secuencialmente consistentes
  de `Atomic` coinciden con Rust en `tests/lower_ir/atomic.yx`.
  El lowering de `Int<lo..hi>.from(x)` coincide con Rust en tres goldens de pánico
  y un caso de ampliación de rangos. QEMU reproduce el valor y los límites
  del pánico, incluido `Int.min`.
  En un host Linux x86-64, `yerux-self build --native --target aarch64` usa `lower`
  y el emisor `a64` instalado por `bootstrap-native.sh`. El smoke prueba la CLI y ejecuta
  su ELF en QEMU con un `PATH` sin compiladores. También pasó el smoke del `yerux-self` compilado
  para AArch64: ejecutado bajo QEMU, compiló un programa y el ELF resultante imprimió la salida esperada.
  Seis goldens con despacho dinámico y destrucción de `Box<dyn Trait>` coinciden en
  QEMU con IR de Rust. Tres también pasan por la CLI selfhost (`hard2_dyn_nested_drop`,
  `hard2_dyn_holders` y `dyn_shapes`). En `dyn_handlers`, `List.new()` dentro del literal
  de `Prefix` detiene el lowering con código 3 y `the method new of ?`. Escribir
  `List<Int>.new()` permite compilarlo y pasar el golden en QEMU.
  `dyn_call_order` compila, pero el IR pasa el valor de `count` al parámetro `mut Int`
  y evalúa `index()` antes que `input()`. QEMU termina con código 139.
  `hard2_dyn_generic_impls` compila, pero `Item__Int__add` actualiza un registro local
  en lugar de escribir a través de `mut self`; imprime `15, 19, 5, 7` y el golden espera
  `15, 25, 5, 11`. Los dos fallos de ejecución se reproducen con el asignador anterior.
  El smoke usa IR de Rust para los tres casos.
  Los ELF estáticos usan `clone`, una página de guarda y `futex` para hilos, canales y
  mutex. Los trabajadores recuperables ejecutan los destructores pendientes y envenenan
  el mutex al desenrollar. Las impresiones de los trabajadores se sincronizan por línea.
  En 13 fixtures de concurrencia, QEMU dio el mismo stdout, stderr y código que Rust,
  con IR de ambos compiladores. Incluyen pánico doble, spawn anidado y red loopback.
  El ELF con FFI enlaza símbolos con el cargador AArch64. Cinco goldens en QEMU
  cubren argumentos enteros y flotantes, retornos, variádicas y spill de ambos bancos
  AAPCS64. Se ejecutan con un sysroot glibc (`QEMU_LD_PREFIX`).
  El lowering de `Extern` y `Link` produce el mismo IR que Rust en `extern_text`,
  `ffi_float32` y `ffi_variadic`. Los tres pasan en QEMU con IR del selfhost.
  En QEMU también pasan por la CLI selfhost `ffi_text_contract`, `ptr_construct`,
  `ptr_rw`, `ptr_null_read` y `ffi_worker_tls`. Cubren la impresión de
  `UInt64`, la aritmética y el acceso a punteros y el pánico al leer un puntero nulo.
  El prelude usa el método numérico `sqrt` para que un `extern "C"` llamado
  `sqrt` pueda coexistir con él. Los seis casos de `--ffi` pasan en QEMU
  por la CLI selfhost, incluido `ffi_basic`.
  Los ELF con FFI y trabajadores usan `pthread_create` y `pthread_join` para obtener
  TLS de libc. En QEMU, `ffi_worker_tls` conserva el `errno` separado en tres hilos
  y recupera el pánico del trabajador anidado.
  El inventario actual de `tests/a64_yx.sh` tiene 74 programas, incluido `heap_classes`.
  La CLI selfhost compila 73/74 con `YERUX_CC=/bin/false` y 71/74 pasan en QEMU.
  El smoke pasa los 74 con el IR de Rust para los tres casos descritos arriba.
  El fallo inicial al compilar `lower.yx` se debía a ramas condicionales de alcance corto. El backend Rust
  ahora expande `b.cond`, `cbz` y `cbnz` a una condición inversa sobre un `b` de mayor alcance, con regresión
  de una rama que cruza 1 MiB en `tests/a64_yx/large_conditional.rs`. La CI instala `qemu-user` y
  `libc6-arm64-cross` tanto para `tests/a64_yx.sh` como para el smoke AArch64 del punto fijo.
  Para repetir los grupos con un `a64` ya instalado y QEMU en el `PATH`:

  ```sh
  export YERUX="$PWD/target/debug/yerux" QEMU_LD_PREFIX=/usr/aarch64-linux-gnu
  for group in network system process threads ffi; do
    bash tests/a64_all.sh "--$group" --selfhost-emitter target/selfhost/a64 -j 1
  done
  ```

  Para medir el corpus usando también el front-end y el lowering en Yerux, ejecutar
  `bash tests/a64_all.sh --selfhost-driver target/selfhost/yerux-self -j 1`
  con `YERUX`, QEMU y el sysroot configurados como arriba.
  Para inventariar la compilación del smoke por la misma CLI en una instalación existente,
  usar `SELFHOST_BIN_DIR="$PWD/target/selfhost" bash tests/a64_yx.sh --compile-only`.

  Quedan los tres casos de lowering anteriores, una medición actual del corpus completo
  de `tests/a64_all.sh` y una corrida en hardware real.

Dependencias con las otras áreas: B1 necesita H2 (rendimiento y memoria) y la entrega de tipos del front de
`selfhost.md`; su hito H9 y el paso 2 de `bootstrap-y-release.md` (bootstrap nativo) esperan a B4 y B5. B10 se
solapa con los pasos 3 a 5 de ese plan: la semilla, la firma y el empaquetado se cuentan allí.

Total: unos 93 días. Camino crítico hasta "x86-64 sin `cc`" (B0 a B5): unos 52. B7, B8 y B9 pueden ir en paralelo
una vez cerrado B4.

## Oráculo de pruebas

- Mantener el backend C congelado y el compilador de Rust como referencia hasta cumplir B5 en las tres
  plataformas que se publiquen.
- Los goldens de `tests/expected` son la fuente de verdad; el C solo desempata y genera los nuevos.
- ASan/UBSan siguen sobre el C. Para el nativo, usar `--native-debug-alloc` y el fuzzing diferencial
  (`tests/a64_fuzz.py` como modelo).
- Memoria: el equipo de desarrollo tiene 7 GB; el arnés debe permitir correr por lotes y una sola prueba pesada
  a la vez.

## Riesgos

- **Doble mantenimiento** mientras conviven los dos compiladores: cada cambio del lenguaje se hace dos veces.
  Conviene congelar el lenguaje durante B1 a B5.
- **Errores de memoria silenciosos** en el runtime emitido, sin sanitizadores.
- **Consumo del compilador autoalojado:** compilar `codegen.yx` ya tarda decenas de segundos; un emisor con
  `List<Int>` por byte (como `native.yx`) multiplica la memoria. Usar `List<UInt8>` y medir desde B2.
- **Estimaciones:** B1 y B3 son los que más pueden desviarse, porque dependen del estado del front.
- **Semilla** no reproducible si no se exige punto fijo byte a byte en CI.

## Criterio de hecho para el área

En una máquina Linux x86-64 sin Rust, compilador de C, ensamblador ni enlazador: se parte de la semilla
verificada, se reconstruye el compilador hasta punto fijo (B2 igual a B3 byte a byte), pasa todo el corpus con goldens, y produce binarios para x86-64, AArch64 y Windows que pasan sus
corpus. Ni el compilador ni ningún ejecutable sin `extern "C"` declaran intérprete dinámico ni bibliotecas
(`readelf -l -d`).
