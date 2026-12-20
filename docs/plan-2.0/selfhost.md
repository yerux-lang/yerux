> **Historical plan (2.0).** References below to the Rust compiler, generated C, `cc`, or a C backend describe the design at the time this plan was written. Since 3.0.0, the self-hosted compiler emits native code and does not require Rust or a C compiler. This plan is retained for history and is not a statement of current architecture.

# Plan 2.0: self-host (cobertura, paridad y diagnósticos)

Meta 2.0: self-host completo y backend propio, sin el compilador Rust ni `cc`. Este documento cubre el frente del
lenguaje en `selfhost/`: aceptar, rechazar y diagnosticar igual que el compilador Rust. El backend nativo y el
runtime sin C son otra área; aquí solo figuran como dependencia.

## 1. Estado medido (2026-12-07, main `367f71c`)

```
cargo build --release
bash selfhost/bootstrap.sh target/selfhost
# por cada .yx versionado de tests/ examples/ selfhost/ (sin tests/selfhost/):
target/release/yerux check F ; target/selfhost/yerux-self check F
```

| Medida (1314 archivos) | Valor |
|---|---|
| Ambos aceptan | 670 |
| Ambos rechazan, misma primera línea | 479 |
| Ambos rechazan, otro mensaje | 59 |
| Ambos rechazan, self-host sin `error:` (`codegen: ..`, `yerux-self: ..`) | 51 |
| Solo self-host acepta | 33 |
| Solo self-host rechaza (incluye timeouts) | 22 |

Programas válidos: 670 de 692 (96,8 %). Programas de error `tests/e*` y `examples/e*` (425): 317 misma primera
línea, 36 otra, 39 sin `error:`, 33 aceptados.

Salida completa sobre los 388 `tests/e*.yx` con golden (`tests/expected/*.err`, sin la línea resumen):

| Nivel de igualdad | Casos |
|---|---|
| Primera línea | 292 (75 %) |
| Primera línea y posición `-->` | 121 (31 %) |
| Salida entera (subrayado, notas, ayudas, todos los errores) | **58 (15 %)** |

Tamaño: self-host 15 196 líneas `.yx` (`types` 4888, `codegen` 4105, `parser` 1588, `native` 1459,
`yerux-self` 895). Rust: 48 441 líneas, de ellas ~17 800 de front end (`check*.rs`, `syntax*`, `modules`,
`comptime`). Plantillas de diagnóstico distintas en el front end Rust: 382; **168 no aparecen literalmente en
`selfhost/`** (cota superior: alguna puede componerse por partes) y 101 de esas no tienen ningún test.

Rendimiento de `check` (máquina compartida, orientativo):

| Archivo | Rust | Self-host |
|---|---|---|
| `examples/01_lists.yx` | 0,03 s | 0,05 s |
| `selfhost/types.yx` | 1,0 s | 46 s (front 11 s) |
| `selfhost/codegen.yx` | 1,8 s | 198 s |

`examples/real/jsonq` (usa `std.json`): la etapa `codegen` llega a 1,9 GB en 7 s y muere con `out of memory`.

Última corrida de `tests/selfhost_codegen.sh` (ronda 26, antes de los últimos merges): 600/610 ejecuciones
idénticas, 0 discrepancias, concurrencia 14/14, 9 fuera del subconjunto con límite 8 (sale con rc=1).
Fuzzer, semilla 261000, 2400 casos (ronda 26): 2111 coinciden.

Dependencias externas hoy: la semilla se construye con `cargo` (`selfhost/bootstrap.sh`), cada etapa y cada
programa pasan por `cc`, y `native.yx` solo compila un subconjunto Int/Bool.

## 2. Brechas

### 2.1 Programas válidos rechazados (22)

| Causa | Programas |
|---|---|
| Módulos std anidados: `import std.http.server` se busca junto al programa | `http_server_*`, `fuzz/text_input`, `std_extra_server`, `std_http_util`, `real/{httprouter,httpsuite,webkv}` |
| Memoria o tiempo en `codegen` | `real/{jsonq,kvstore,taskmgr,tmpl,jql}` |
| Métodos de `Ptr` y `Ptr.from_addr` | `ptr_rw`, `ptr_null_read`, `pe_ffi`, `eq_left_call_non_string`, `a64/ffi_worker_tls` |
| Combinadores `Option`/`Result` (`and_then`, `ok_or_else`) | `option_result_methods`, `real/{asmvm,libshelf}` |
| ~~Regresión de la ronda 26: `i64`, `u8`, `f64`.. daban `unknown type`~~ (arreglada en H0) | `modobj/app` |

### 2.2 Programas inválidos aceptados (33, fricción 271)

| Grupo | Tests | Referencia Rust |
|---|---|---|
| Flujo de rangos y exhaustividad de rangos (13) | `e760`-`e788`, `e1978` | `check_range.rs` |
| `comptime` E-K1/E-K3/E-K6 (6) | `e50`, `e51`, `e54`, `e966`, `e1027`, `e1028` | `comptime.rs` |
| Préstamos, exclusividad y movimientos (7) | `e707`, `e736`, `e726`, `e738`, `e1019`, `e1513`, `e1514` | `check.rs` |
| Bounds, genéricos y derive (3) | `e1972`, `e1973`, `e1033` | `check.rs` |
| Hilos y resto (4) | `e729`, `e741`, `e2059`, `e2203` | `check*.rs` |

`.at(i) = v` y `[i] = v` producen el mismo AST: hace falta distinguirlos en el parser.

### 2.3 Diagnósticos (fricción 273)

- 51 rechazos no son un `error:`: comprobaciones que hoy hace `codegen` (123 llamadas a `unsupported`) y no
  `types` (métodos desconocidos de `Ptr`, `String`, listas, `Show`, `derive`, slices).
- El resolver imprime códigos internos (`error:@:late-import`, ciclos de import).
- `types` anota la posición como "la última expresión terminada", así que subrayado y línea suelen diferir; casi no
  hay notas ni ayudas; el orden y el número de errores no coinciden.
- Redacción: `a Int` (Rust ya dice `an Int`), parser (`expected a name`), cierres, Box, tuplas.

### 2.4 Herramientas

`yerux-self` solo tiene `build`, `check` y `c`. Faltan `run`, `test`, `fmt` (343 líneas frente a 920), `doc`,
`bench`, `new`, `add`, dependencias y `lsp` (1388 líneas Rust, nada en self-host).

## 3. Hitos, en orden

| Hito | Contenido | Depende de | Días-agente |
|---|---|---|---|
| H0 Red de seguridad | Comparador de paridad como test (acepta/rechaza + salida completa) con listas de excepciones que solo pueden encoger; arreglar la regresión `i64` | — | 1-2 |
| H1 Rechazos baratos | std anidada; combinadores; `Ptr` | H0 | 3-4 |
| H2 Rendimiento y memoria | Perfilar `std.json`; índices hash en lugar de búsquedas lineales (`shape_index`, `signature_index`, recorridos del árbol); `check` sin generar C | H0 | 5-8 |
| H3 Diagnósticos estructurados | Tipo `Diag{mensaje, span, notas}`, span propio por nodo, orden y multi-error como Rust; todo rechazo del usuario sale de `parser/resolve/types`, nunca de `codegen` | H0 | 8-12 |
| H4 Análisis que faltan | Rangos (5-7), `comptime` (4-6), préstamos/movimientos (5-7), bounds (3-4), hilos y resto (2) | H3 | 19-26 |
| H5 Cola larga | Un test por cada plantilla Rust sin equivalente (168) y portarla | H3, H4 | 10-15 |
| H6 Goldens completos | Los 388 `e*` con salida idéntica | H3-H5 | 6-10 |
| H7 Fuzzing a cero | 3 semillas × 5000 casos; reductor de casos; ampliar mutadores | H1-H5 | 4-6 |
| H8 Herramientas | `run`, `test`, `bench`, `new`, `add`; `fmt` completo; `doc`; `lsp` al final | H2, H3 | 15-25 |
| H9 Sin Rust ni `cc` | Semilla binaria versionada con punto fijo, backend propio completo y runtime sin C | H1, H2 + área backend | (área backend) |

Total de esta área: **56-83 días-agente** hasta H7, 71-108 con H8. Son estimaciones por tamaño del código Rust
equivalente, no mediciones.

Paralelizable: H1 y H2 desde el principio; dentro de H4 cada análisis es independiente. `types.yx` es un solo
archivo de 4900 líneas: conviene partirlo (rangos, préstamos, patrones, diagnósticos) al empezar H3 para que
varios agentes no choquen.

### Orden para llegar a 0 diferencias

1. H0, para que nada retroceda.
2. H1 + H2: 0 programas válidos rechazados.
3. H3: la base de mensajes y posiciones.
4. H4: 0 programas inválidos aceptados en el corpus.
5. H5 + H6: 0 diferencias de salida en el corpus.
6. H7: 0 diferencias en fuzzing.

H0 hecho: `tests/selfhost_parity.sh` (por defecto los 432 programas pequeños, ~20 s con las etapas ya
construidas; `--all` para todo el corpus) y `tests/selfhost_parity.known`. Base (con `--all`, 1307 programas, ~3 min con 2 trabajos): 728 idénticos.

H1 hecho: `std.http.server`, combinadores y `Ptr`. Las fricciones 291 (posición de panic en módulos) y 292
(`http_server_fuzz`) están resueltas.

H2, objetivo cumplido: `check selfhost/codegen.yx` en 7 s y 80 MB (antes 198 s; objetivo <10 s y <500 MB), y
`std.json` ya no agota la memoria (fricciones 293-294). Ya no quedan entradas `slow` en la paridad. Pendiente, sin
urgencia: índices hash (`shape_index`, `signature_index`) y `check` sin generar C.

H3: notas y ayudas, subrayado de la expresión completa y posiciones en declaraciones, tipos escritos y
sentencias; la paridad ligera pasa de 72 a 159 programas idénticos (de 438). Queda la cola: errores del resolver y
de bloques `impl` sin posición, operadores unarios, algunas notas y errores posteriores (fricción 296).

H4, empezado: cotas `Ordered` en llamadas genéricas, resultado no escalar de `comptime`, `.at` sobre el resultado
de una llamada, `match` sobre un temporal con payload propio y `move` dentro de otro argumento. Los rangos siguen
ya el flujo (condiciones, `match`, `assert`, `as ... else`, bucles) y ningún programa de rangos inválido del corpus
se acepta; sus errores llevan las mismas notas y líneas `help:` que los de Rust. `comptime`
se evalúa ya al comprobar (`selfhost/check/comptime.yx`, compartido con el generador) y falla como en Rust. También se
rechazan ya las closures que modifican lo prestado en la misma llamada o guardan un slice ajeno, la firma de
`__thread_start` y `Shared`/`Locked` con un valor que no puede cruzar hilos. Con `derive Clone` de campos sin
`clone`, `.at(i) = v`, un `Text` de un temporal como `view String`, el receptor movido por un argumento y prestar
como `mut` lo de un `Shared`, `tests/e*.yx` ya no tiene programas inválidos aceptados.

Paridad de diagnósticos (H5): los errores que solo veía el generador (`codegen: ..`) y casi todos los de texto
distinto en `tests/e*.yx` dan ya el primer error de Rust. Quedan de ese grupo `e1517`, `e2202`, `e728` (objeto
`dyn` con receptor de otro tipo) y `e984` (Rust da primero el resultado descartado; el selfhost, el tipo del argumento).

### Arranque de H6 (propuesta, 2026-12-08)

La salida completa de `yerux-self check` difiere de la de Rust en 153 `tests/e*.yx`, 21 `examples/e*` y 30 programas
más (`tests/selfhost_parity.known`). Por primera diferencia, en `tests/e*`: sin `-->` 33, otra posición 31, subrayado
24, notas o ayudas 45, número de errores 18. Orden propuesto, un lote por commit y `--update` tras cada uno:

1. Sin posición: sobre todo errores del resolver (ítem inexistente o privado, módulos importados).
2. Posición y subrayado: marcas `Pos` que faltan en el parser.
3. Notas y ayudas.
4. Errores de más o de menos (recuperación tras el primero).

Antes del lote 1: una opción `--why` en `selfhost_parity.sh` que dé esa clasificación. Para cerrar H6: comparar contra
`tests/expected/*.err` sin ejecutar el compilador Rust.

Lote 1 (`selfhost_parity.sh --why`): de 35 programas sin posición quedan 12. Diez son «cannot wait or acquire a lock
inside a with closure», que además pide la cadena de llamadas en las notas (el análisis del self-host no la guarda), y
dos son casos sueltos: el presupuesto de `comptime` y un literal fuera de rango en una instancia.

Lote 2: otra posición pasa de 29 a 7 programas y subrayado de 30 a 2 (424 de 551 idénticos en el conjunto ligero).
Quedan en otra posición tres esperas dentro de `with`, tres a los que les falta el segundo error (lote 4) y un genérico
importado, que Rust señala en la llamada; en subrayado, una cadena interpolada y un índice constante negado.

Lote 3: notas distintas pasa de 79 a 2 (502 de 551 idénticos). Quedan 12 sin posición y 24 con otro número de errores
(lote 4). `selfhost_types.sh` entra en las comprobaciones ligeras: ejecuta la etapa `types` sin verificar propiedad y
ahí falló el lote 2.

Lote 4: otro número de errores pasa de 24 a 2 programas (526 de 551 idénticos);
salieron tres programas inválidos que el self-host aceptaba (fricción 312). Quedan de H6: 12 sin posición (diez son
esperas dentro de `with`), 7 de posición, y casos sueltos de notas y subrayado.

Cierre de H6: el análisis de esperas bajo un candado sigue a `src/lockwait.rs` (sitios, cadena más corta y notas).
543 de 554 idénticos en el conjunto ligero. Los 11 que quedan se dejan: Rust señala en la llamada los errores de una
instancia genérica y el self-host comprueba el cuerpo genérico una vez (`e1501`, `e2328`, `e968`); errores que Rust
añade en cascada o por orden de fases (`e2331`, `e2069`, `e2176`, `e1037`); el presupuesto de `comptime` (`e53`);
la nota de `Hash` en `Set` (`e37`) y dos subrayados (`e2330`, `e2343`).

## 4. Riesgos

- **Blanco móvil**: cada función nueva del compilador Rust abre brecha (la ronda 26 encontró dos recién
  añadidas). Regla propuesta: un cambio de lenguaje entra en Rust y self-host a la vez, o no entra.
- **El corpus oculta huecos**: 101 diagnósticos sin test; "0 diferencias" en el corpus no es paridad.
- **Arquitectura**: tipos escritos como cadenas y búsquedas lineales; H2 o H4 pueden exigir una tabla de tipos
  internada (+10-15 días). Decidirlo antes de H4.
- **Rechazos falsos al endurecer**: cada comprobación nueva puede romper programas válidos (pasó con `i64`);
  H0 debe correr antes de cada commit.
- **Referencia incorrecta**: el diferencial encontró también un error de compilación en Rust (fricción 268).
  Una diferencia se decide con la especificación, no copiando a Rust sin mirar.
- **Tiempo de ciclo**: `bootstrap` + corpus tardan 15-25 min en esta máquina y `selfhost_codegen` unos 16.

## 5. Criterio de "hecho"

1. 0 "solo self-host acepta" y 0 "solo self-host rechaza" sobre todos los `.yx` versionados.
2. Los goldens `e*` pasan íntegros usando `yerux-self` como compilador.
3. Ninguna salida `codegen: ..` ni código interno ante un programa de usuario.
4. `selfhost_codegen`: 0 fuera del subconjunto, 0 discrepancias.
5. Fuzzer: 3 semillas × 5000 casos sin casos marcados.
6. `check` de `selfhost/codegen.yx` en menos de 10 s y todo el corpus por debajo de 500 MB.
7. Cada plantilla de diagnóstico tiene un test.
8. (Con el área backend) punto fijo a partir de una semilla binaria, sin `cargo` ni `cc`.
