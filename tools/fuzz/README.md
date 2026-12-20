# Fuzzers del frontend y de los backends

Scripts de Python 3 (solo biblioteca estándar). Usan `target/selfhost-native/yerux-self` (o `$YERUX`). Los fuzzers por mutación toman sus semillas de `tests/` y `examples/`, guardan
cada fallo en `<out>/c<N>/` e imprimen el total en `done N ... bad K`.

- `fuzz_syntax.py SEED N OUT` — entradas malformadas (truncar, duplicar o borrar tokens y llaves, Unicode raro, números enormes,
  anidamiento profundo, cambios de palabras clave y tipos). Pasa `yerux check` (plazo 5 s); con `DEEP=1` también `yerux c`, `ir` y `fmt --stdout` (sin pánico; la salida compila y es punto fijo).
  Busca pánicos (`panicked at src/`, código >= 101, señal), desbordes de pila, cuelgues y errores sin texto.
- `fuzz_valid.py SEED N OUT` — mutaciones que conservan la sintaxis (literales, operadores, tipos, orden de sentencias, funciones
  duplicadas, closures, modos `view`/`mut`/`move`). Si compila: `check`, `c`, `ir`, build native y `--native`, y compara salida y código
  de salida de los dos ejecutables. `ASAN=1` añade una compilación native con `-fsanitize=address,undefined` (vía `YERUX_CC_FLAGS`).
  `J=n` fija los hilos (6 por defecto). La diferencia «native sin guarda de pila / nativo con `stack overflow`» está documentada y se ignora.

Ejemplo: `python3 tools/fuzz/fuzz_valid.py 7 2000 /tmp/fz-out` (unos 2-3 minutos con 6 hilos).

## Optimizado frente a `--no-opt` con programas generados

```sh
bash tools/native_from_seed.sh target/selfhost-native
python3 tools/fuzz/fuzz_backends.py --seed 231000 --count 2100 -j 8 --out /tmp/yerux-backends
```

Genera programas válidos desde cero con aritmética `Int` y `UInt8` a `UInt64` (división, desbordamientos, operaciones
modulares), Unicode, listas, mapas, structs, enums, closures y patrones sobre `Option` y `Result`. Yerux 1.0 no tiene
operadores de desplazamiento. Las pruebas cubren su equivalente sin signo con división y multiplicación modular por
potencias de dos.

Compara byte a byte stdout y el código de salida de `yerux run` (optimizado) y `yerux run --no-opt`, ambos nativos; no hay
compiler ni de compiler.
Guarda el programa, stdout, stderr y estado de ambas compilaciones para cada diferencia, rechazo o timeout en
`<out>/<perfil>-<semilla>/`. Para repetir un caso usa `--profile PERFIL --seed SEMILLA --count 1` con otro directorio de
salida.  Se ejecuta manualmente, fuera de la suite.

En `f1514ce` (Linux x86-64) coincidieron los 2100 casos del ejemplo y otros 210 con `--seed 240000 --count 210 --no-opt`.

- `fuzz_stdlib.py [--cases N] [--seed S] [--suite LIST] [--batch B] [--jobs J] [--backend native] [--out DIR]`
  — comparación diferencial de la biblioteca estándar contra oráculos de Python: `std.json` contra `json`,
  `std.csv` contra `csv`, `std.toml` contra `tomllib`, y `std.text`, `std.fmt` y `std.args` contra una
  implementación de la regla escrita en `docs/STDLIB.md`. Genera entradas aleatorias y malformadas, compila los
  casos en lotes (un programa por lote, backend nativo: unos 3000 casos en 20 s con `--jobs 6`) y compara cada
  respuesta; un caso que hace pánico o no compila se aísla y su programa queda en `<out>/caseNNNNN_<suite>.yx`
  (por defecto `/tmp/yerux_fuzz_stdlib`). Sale 0 si no hay discrepancias y 1 si hay alguna.
  Ejemplo: `python3 tools/fuzz/fuzz_stdlib.py --cases 3000 --seed 7 --suite all --jobs 6`.
  Las divergencias conocidas y aceptadas (enteros fuera de `Int64`, números no finitos en JSON, espacios o `_` en
  `parse_int`/`parse_float`) están explicadas en `docs/REAL_PROGRAMS.md`, ronda 23.

## Propiedades del compilador selfhost (nativo)

```sh
bash tools/native_from_seed.sh target/selfhost-native      # sin compiler, sin compilador adicional
python3 tools/fuzz/fuzz_selfhost.py --seed 233000 --count 2100 -j 8 --out /tmp/yerux-selfhost-fuzz
```

Muta programas independientes de `tests/` y `examples/` que `yerux-self` acepta, más los generados por
`fuzz_backends.py` (mutadores de `fuzz_valid.py`, `fuzz_syntax.py` y `mutators_semantic.py`, sin duplicados). No hay
compilador de referencia: cada caso comprueba propiedades del propio `yerux-self` (sin compiler, sin backend native, sin compilador adicional):
no se cuelga ni se cae; `check` da el mismo veredicto y primer mensaje dos veces; `check` y `build` coinciden en
aceptar o rechazar; dos `build` dan ejecutables idénticos byte a byte; el ejecutable optimizado y el de `--no-opt`
dan el mismo stdout y estado (y una segunda ejecución repite el resultado); `fmt` es idempotente y no cambia el
programa (`yerux ir` antes y después es igual). Un programa aceptado que el backend nativo aún no baja
(`unsupported`) se cuenta como `native-gap`, no como fallo. Ejecuta en directorios temporales con plazos. El
arnés es manual y queda fuera de la suite. `fuzz_valid.py` hace lo mismo (optimizado frente a `--no-opt`) con
`YERUX=ruta/a/yerux-self`.

`results.jsonl` tiene un registro por caso. Cada caso marcado conserva su fuente y sus salidas en
`case-<id>/`. Pasa uno o más archivos independientes como argumentos posicionales para repetir o reducir un
hallazgo en un directorio de salida nuevo.

Un caso con diferencias se reduce con `python3 tools/fuzz/reduce_selfhost.py case.yx -o reducido.yx` (corta por líneas y
por tokens mientras el tipo de fallo y los dos primeros mensajes no cambien; `--loose` solo exige el tipo).
`tools/fuzz/mutators_semantic.py` reúne los mutadores que rompen una sola regla (modos, `move`, brazos de `match`,
funciones de los tipos integrados, nombres reservados); `fuzz_selfhost.py` los usa como tercer mutador.

## Operaciones de colección (selfhost)

`fuzz_collections.py` genera casos independientes para `String`, `List`, `Map`, `Option`, JSON, formato, tiempo,
CLI, rangos enteros, `Float`, `Char`, bytes y ordenación/búsqueda. Incluye entradas vacías, Unicode y límites enteros;
ejecuta cada caso con `yerux-self` y comprueba stdout, stderr y estado de salida. Ante una diferencia guarda
el programa y cada función divergente como `repro_caseNNNN.yx` en `--out`. `--long` amplía strings y colecciones.

```sh
bash tools/native_from_seed.sh target/selfhost-native
YERUX_SELF=target/selfhost-native/yerux-self python3 tools/fuzz/fuzz_collections.py --count 200 --seed 600201
# Lote ampliado: 500 casos con strings y colecciones mayores
YERUX_SELF=target/selfhost-native/yerux-self python3 tools/fuzz/fuzz_collections.py --count 500 --seed 3701 --long
```

`YERUX_SELF` permite elegir un driver ya compilado; debe estar construido con
la versión actual del compilador y tener su runtime al lado. Corrida de referencia: seed `600201`, 200 casos, 0
divergencias. Tres seeds adicionales (701, 1701 y 2701; 200 casos cada una) y un lote largo
(seed 3701; 500 casos) también dieron 0 divergencias. El fuzzer es manual y no forma parte de la suite.

## Inlining, rangos y sustitución escalar en Linux x64

```sh
python3 tools/fuzz/fuzz_optimizer.py --seed 310000 --count 4096 -j 4
tests/run_all.sh '^fuzz_optimizer$'
```

Cada semilla produce un programa. Para reproducir un fallo, usa la semilla
impresa con `--count 1`. La fila de CI recorre 16 familias a partir de 310064.
Incluye índices negativos, accesos justo después del último elemento, cambios
de longitud con límites guardados, copias de structs, llamadas hoja y
aritmética en los extremos de Int.

El generador calcula en Python la salida, el motivo del pánico y el código de
salida (0 o 101). Exige además que stderr completo, incluida la ubicación,
coincida en las cinco compilaciones. Compara `build` con `--direct` y con
cada variable por separado (`YERUX_NO_INLINE=1`, `YERUX_NO_RANGES=1`,
`YERUX_NO_SROA=1`). El driver puede volver al IR cuando el bucle copia un
struct completo. La prueba alterna esas copias con copias de campos escalares
para ejercitar también el emisor directo. Cuenta los binarios distintos y
verifica el resultado incluso cuando los binarios son idénticos.

El resumen indica cuántos binarios cambiaron al desactivar cada pase. Un cero
puede significar que el compilador aún no incluye ese pase. Desactivar inlining
también puede desactivar SROA según la versión. Selecciona el compileron
`YERUX_BIN` o `YERUX`, en ese orden.
