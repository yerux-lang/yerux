# Rechazos del backend nativo autoalojado

La auditoría compila cada entrada con `yerux-self build FUENTE -o SALIDA` en
Linux x86-64. Verifica la cabecera ELF y registra el primer diagnóstico de
`lower: unsupported:` por programa. Un programa puede tener más de un bloqueo.
Los errores de otras etapas se contabilizan aparte. La auditoría compila, sin
ejecutar los binarios del corpus.

## Corpus de Yerux 2.2.0

Base `1082442`, 594 programas de `tests/` y 122 de `examples/`.

| Primer bloqueo | Programas | Estado |
| --- | ---: | --- |
| `lower: unsupported` | 0 | Ningún rechazo de lowering en el corpus. |
| `panic: stack overflow` | 2 | Ambos compilan al ampliar la pila de las etapas reconstruidas a 64 MiB. |

Con la pila inicial de 8 MiB se obtuvieron 714 ELF. Los dos restantes,
`tests/conf_comptime_depth_999.yx` y `tests/nesting_near_limit.yx`, compilan
también con la semilla nativa publicada de 2.1.2 y su pila predeterminada.
Las etapas reconstruidas para esta medición se ejecutan sobre la pila
heredada del proceso. Las etapas que emite el backend autoalojado con
`--stage` reservan su propia pila de 256 MiB.

## Sondeos fuera del corpus base

| Primer bloqueo | Programas | Estado |
| --- | ---: | --- |
| `assert_eq of Float` | 1 | Resuelto para `Float` y `Float32` con la comparación numérica de `==`. Regresión en `tests/assert_eq_float.yx`. |
| `this \`for mut\` over Array<Bool, 2>` | 1 | Resuelto. Las referencias a `Bool` cargan y almacenan un byte. Regresión en `tests/for_mut_bool_array.yx`. |
| `a constant this deep` | 1 | Resuelto. El lowering evalúa referencias a constantes anteriores y reutiliza los valores evaluados. Regresión en `tests/const_deep_lower.yx`. |

Los dos repros pasan el checker de referencia:

```yerux
fn main() {
  var values = [true, false]
  for mut value in values { value = !value }
  assert(!values.at(0))
  assert(values.at(1))
}
```

```yerux
const SUM: Int = 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1
fn main() { assert(SUM == 19) }
```

## Reproducir

Usa una instalación de `yerux-self` con las etapas nativas y el runtime del
commit auditado. Desde la raíz del repo:

```sh
flock /tmp/yerux-run_all.lock python3 tools/native_gaps.py /ruta/a/yerux-self > native-gaps.tsv
python3 tools/native_gaps.py /ruta/a/yerux-self tests/trait_default.yx
(ulimit -s 65536; python3 tools/native_gaps.py /ruta/a/yerux-self tests/conf_comptime_depth_999.yx tests/nesting_near_limit.yx)
```

La herramienta toma los `tests/*.yx` versionados y los `.yx` versionados en
`examples/` que declaran `main`. Excluye nombres de error `e<N>…`, fixtures
de tests con golden `.err` y entradas con `// mode: check-error`. Los módulos
auxiliares sin `main` se compilan a través de sus puntos de entrada. Las
compilaciones son seriales, sin `--compiler` y con `YERUX_CC=/no/existe`.

Para la base `1082442` (Yerux 2.2.0), se comprobó el SHA-256 de la semilla
publicada de 2.1.2 y se reutilizaron las etapas nativas cuya fuente no cambió.
Se reconstruyeron `parser` y `lower` con el Yerux 2.1.2 publicado y
`build --native`. Se regeneraron el runtime y la biblioteca nativa enlazada
con `prepare_selfhost_runtime … native-only` y `prepare_native_library`
de `selfhost/bootstrap.sh` en `1082442`. La ruta de compilación medida no
usa compiler ni un compilador de native.
