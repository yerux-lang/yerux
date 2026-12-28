# Emisión de PE x64 desde selfhost

`yerux-self build main.yx --target windows` genera `main.exe` desde Linux
sin `compiler`, ensamblador, enlazador externo ni bibliotecas de
importación. La base del runtime requiere Windows 8 x64 o posterior. La
etapa 2 añade stdin, argumentos y entorno UTF-8, archivos y enumeración
de directorios con rutas Unicode, relojes, procesos con E/S heredada e
hilos nativos con sincronización y recuperación de pánicos. El emisor
sondea las páginas de pila para los marcos grandes.
[Emisor PE32+](../selfhost/backend/pe.yx)

La etapa 3 incorpora la captura y redirección de stdin, stdout y stderr,
el entorno y directorio de trabajo de cada hijo y los tiempos de espera.
La captura drena stdout y stderr mientras escribe stdin, con un límite
total de 64 MiB. También incorpora TCP IPv4 e IPv6 con Winsock, aleatoriedad
con BCrypt, enlaces duros y borrado recursivo por descriptor sin seguir
enlaces simbólicos. Algunas operaciones de borrado usan la semántica POSIX
de las versiones modernas de Windows.

Un conjunto de funciones FFI de native se traduce al ABI Win64 y carga UCRT
desde el directorio del sistema cuando se usa. El código sin estas llamadas
funciona sin CRT. Las bibliotecas y símbolos externos restantes se
rechazan durante la compilación.

```bash
bash tests/selfhost_pe.sh /ruta/a/stages/yerux-self
python3 tests/selfhost_pe_corpus.py /ruta/a/stages/yerux-self --jobs 4
```

La prueba rápida verifica seis binarios PE y ejecuta con Wine los casos de
salida, argumentos y subprocesos. El corpus usa las salidas de referencia
y las 12 exclusiones POSIX de la [prueba para la VM](../tests/windows_vm_corpus.py).
Los errores de compilación y ejecución y los tiempos agotados cuentan en
el denominador. Con Wine 11.0 pasan 577 de 585 casos (98,6 %), frente a
542 de 585 (92,6 %) en la etapa 2 con Wine 10.0. En la etapa 3 quedan dos
rechazos de compilación y seis diferencias en ejecución.

- `native_linux_memory` y `net_timeouts` usan syscalls Linux para memoria y
  para comprobar la cola de escucha. Los tiempos de espera de lectura y
  escritura de TCP sí se probaron bajo Wine.
- `conf_drop_user_fd`, `fs_autoclose` y `net_drop` cuentan descriptores a través
  de `/proc/self/fd`.
- `hostile_fs`, `std_extra_fs` y `std_process_edges` requieren nombres de archivo,
  ejecutables o señales POSIX.

Wine 10.0 anuncia éxito al crear un enlace simbólico sin llegar a crear el
archivo. El emisor comprueba el resultado bajo Wine y devuelve un error si
falta el enlace. Para probar un subconjunto del corpus se puede usar
`--match`. [Implementación de Wine 10.0](https://github.com/wine-mirror/wine/tree/wine-10.0/dlls/kernelbase)

## Compilador nativo para Windows x64

En Linux x86-64, este comando reconstruye el compilador a partir del seed
firmado y genera un directorio listo para copiar a Windows.

```bash
bash tools/build_windows_selfhost.sh target/yerux-windows-x64
```

El paquete contiene `yerux.exe`, las etapas del compilador y `runtime/`.
Windows admite `yerux.exe --version`, `doctor`, `check`, `build` y `run`
para archivos con imports locales o de la biblioteca estándar. `build`
genera un PE x64 por defecto. El driver ubica sus etapas por la ruta
Unicode del ejecutable y usa directorios temporales propios, publicación
por renombrado y procesos nativos. El runtime usa una reserva de pila de
256 MiB al emitir las etapas.

El driver admite `new`, `init`, `add`, `remove`, `lock` y `update`.
`yerux lock` publica `yerux.lock` de forma atómica. `--locked` exige un lock
vigente al comprobar, compilar, ejecutar o probar el proyecto, incluidos
`test --locked` y `bench --locked`. El driver usa la enumeración de directorios
de Windows y aplica un límite de 30 segundos por test. Resuelve los enlaces
y junctions antes de identificar los paquetes y serializa los cambios en cada
proyecto con un bloqueo de archivo. Las dependencias Git requieren Git for
Windows en `PATH`.

### Comandos del driver

La tabla compara los 17 comandos de [la referencia de CLI](../data/cli_commands.tsv)
con el bundle de Windows. Las cuatro filas que requerían cambios eran `fmt`,
`doc`, `lsp` y `obj`. También faltaban algunos volcados asociados a `tokens`.

| Comandos | Cobertura en Windows x64 |
| --- | --- |
| `check`, `ir`, `build`, `run` | Comprobación, IR y compilación y ejecución de PE. El bundle incluye el emisor x64. El destino AArch64 y las opciones de depuración específicas de ELF requieren el bundle Linux. |
| `test`, `bench` | Archivos, directorios y proyectos con dependencias bloqueadas. |
| `new`, `add`, `remove`, `lock` | Plantillas, manifiestos y dependencias por ruta o Git. También se admiten `init` y `update`. |
| `version`, `doctor` | Versión y detección de las etapas nativas. |
| `fmt` | El paquete incluye `fmt.exe`. Admite directorios, edición en sitio, `--check` y `--stdout`. |
| `doc` | Generación de índices y páginas Markdown y HTML en directorios anidados. |
| `obj` | Construcción, inspección y comprobación de objetos, y carga con `--obj`. |
| `tokens` | Tokens con o sin posiciones y volcados de AST, bindings, resolución y tipos. |
| `lsp` | `lsp.exe` usa stdio, rutas de unidad en URI de archivo y las etapas del bundle. Se prueban diagnósticos, salto a un import y formato de un buffer. |

El job `windows-selfhost` usa el bundle inicial para reconstruir las etapas en
Windows. La primera generación reconstruye las mismas etapas por segunda vez.
El job exige que ambos juegos de ejecutables sean idénticos byte a byte. Con la
segunda generación prueba compilación y ejecución, manifiestos y locks en rutas
Unicode. Las reconstrucciones y las pruebas locales usan solo System32 en
`PATH`. Luego se añade Git para verificar que una dependencia queda fijada
hasta una actualización explícita.

Desde Linux se puede ejecutar el mismo gate con Wine.

```bash
python3 tests/windows_selfhost.py target/yerux-windows-x64 --wine wine --rebuild
```

Para incluir Git bajo Wine, añade Git for Windows a `WINEPATH` y pasa
`--git`. Los releases publican este bundle como
`yerux-self-VERSION-windows-x86_64.zip` (`tools/build_release_windows.sh`, [WINDOWS.md](WINDOWS.md#install-from-a-release)).
Queda pendiente un instalador.

### Pruebas con el bundle de Windows

Ejecuta `bash tests/win_smoke.sh` desde Git Bash en Windows o desde Linux con Wine.
Las pruebas usan `target/yerux-windows-x64/yerux.exe`. Para un bundle en otra ruta,
define `YERUX_WINDOWS_BUNDLE`. En Linux puedes indicar el ejecutable de Wine con `WINE`.

`python3 tests/windows_pe_audit.py --match 'pe_fs|io_exit'` comprueba la
compilación. Para probar la carga y ejecución en Windows Server 2022 con la
[VM local](WINDOWS.md#corpus-on-windows-server-2022), elige
`bash tests/windows_vm_smoke.sh --boot` o
`python3 tests/windows_vm_corpus.py '^(pe_fs|io_exit)$'`. El corpus gestiona
el arranque y apagado de la VM y requiere que esté apagada al iniciarse.

El smoke de la VM usa `SELFHOST_BIN_DIR` (por defecto `target/selfhost-native`)
para obtener las salidas de referencia en Linux y verifica la reubicación de
las imágenes en Windows. El emisor selfhost todavía carece de tablas de unwind.

## Imagen y ABI

- Reutilizar la selección de instrucciones x64, el IR y los parches de saltos
  internos de [`selfhost/x64.yx`](../selfhost/x64.yx). Incorporar un escritor
  PE32+ con cabecera DOS y `e_lfanew`, firma PE, cabecera COFF AMD64, cabecera
  opcional con punto de entrada y subsistema de consola, y tabla de secciones.
  Calcular tamaños, offsets de archivo y RVA antes de aplicar parches.
  La referencia usa alineación de archivo de 512 bytes y de imagen de 4 KiB.
  Dar permisos RX a `.text`, R a `.rdata` y RW a `.data`. Reservar slots para
  los directorios de importación, IAT, excepciones y relocaciones, y comprobar
  que todos los RVA y desplazamientos quepan en su campo.
  [Especificación PE/COFF](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format)
- Mantener referencias internas relativas a RIP cuando sea posible. Si se
  necesita una dirección virtual absoluta, emitir su relocación `DIR64` en
  `.reloc`. Verificar la carga en una base distinta antes de dar por probado
  ASLR. Publicar el ejecutable solo cuando todos los parches se hayan aplicado.
  [Relocaciones y directorios PE](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format)
- Generar descriptores de importación en `.idata`, inicialmente para
  `KERNEL32.dll`. Cada descriptor enlaza nombre de DLL, tabla de búsqueda y
  tabla de direcciones (IAT). Las entradas por nombre son RVA a registros
  de hint y nombre. Terminar las tablas y la lista de descriptores con ceros.
  El cargador rellena la IAT. Los adaptadores llaman indirectamente por RIP
  a sus slots.
  [Tablas de importación PE](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format)
- Mantener el ABI interno del emisor en el primer hito y usar adaptadores
  Win64 al llamar a DLL o entrar desde Windows. Pasar los cuatro primeros
  argumentos por RCX, RDX, R8 y R9 o por el XMM de su posición para flotantes,
  reservar 32 bytes para el callee, colocar el resto en la pila y preservar
  la alineación de 16 bytes y los registros no volátiles, incluidos RSI,
  RDI y XMM6–XMM15 cuando se usen. Emitir `.pdata` y `.xdata` para los marcos
  que lo requieran. Probar crecimiento de pila con marcos grandes y reservar
  un presupuesto explícito para las etapas del compilador.
  [Convención Win64](https://learn.microsoft.com/en-us/cpp/build/x64-calling-convention),
  [desenrollado x64](https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64)

## Runtime Win32

- El punto de entrada inicializa el runtime, llama a `main` y termina con
  `ExitProcess`. Implementar stdin, stdout y stderr con `GetStdHandle`,
  `ReadFile` y `WriteFile` para archivos y tuberías, incluidos los resultados
  parciales. Para una consola real, adaptar UTF-8 del lenguaje a UTF-16 con
  `ReadConsoleW` y `WriteConsoleW`. El runtime de selfhost usa el heap del
  proceso para las asignaciones.
  [WriteFile](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-writefile),
  [HeapAlloc](https://learn.microsoft.com/en-us/windows/win32/api/heapapi/nf-heapapi-heapalloc)
- Leer `GetCommandLineW` y reproducir las reglas de comillas y barras
  invertidas de argumentos sin el CRT. Leer el bloque de entorno con
  `GetEnvironmentStringsW` y liberarlo con `FreeEnvironmentStringsW`.
  Convertir a UTF-8 para Yerux. Usar APIs de archivos con sufijo `W`,
  capturar `GetLastError` al fallar y probar rutas largas y Unicode,
  pipes y redirecciones. Convertir `QueryPerformanceCounter` a nanosegundos
  con la frecuencia de `QueryPerformanceFrequency` sin desbordar.
  [GetCommandLineW](https://learn.microsoft.com/en-us/windows/win32/api/processenv/nf-processenv-getcommandlinew),
  [reloj de alta resolución](https://learn.microsoft.com/en-us/windows/win32/sysinfo/acquiring-high-resolution-time-stamps)
- Clasificar las primitivas del IR que todavía expresan llamadas Linux.
  Inicialmente traducir las operaciones soportadas a adaptadores Win32 y
  rechazar las demás con diagnóstico; `validate_windows` de compiler sirve de
  inventario. Añadir después archivos, directorios y procesos, seguidos de
  reloj, aleatoriedad, hilos y sincronización según la cobertura de los
  programas de referencia. Para sockets y APIs de otras DLL, decidir por
  familia qué importar explícitamente y qué resolver al necesitarlas con
  `LoadLibraryW` y `GetProcAddress`. Comprobar que el fallo de carga se
  traduzca al error esperado por `std`.

## Etapas y verificación

Estimación en días de trabajo de un agente, con acceso a una VM Windows x64.

| Etapa | Entregable y criterio de salida | Días |
| --- | --- | ---: |
| 1. PE y carga | Implementada. Cabeceras, secciones, importaciones y referencias relativas verificadas. Hola mundo, salida explícita y argumentos comprobados bajo Wine. | — |
| 2. Runtime y biblioteca | Archivos, directorios, entorno, args, procesos con E/S heredada e hilos verificados bajo Wine. | — |
| 3. E/S de subprocesos y corpus | Captura y redirección de subprocesos, Winsock, borrado por descriptor, aleatoriedad y FFI de native verificados bajo Wine. | — |
| ABI y adaptadores pendientes | Emitir y validar el desenrollado, completar las operaciones de biblioteca pendientes y comprobar sus diagnósticos. | Por estimar |
| Regresión | Comparar resultados contra el backend compiler con el [smoke](../tests/windows_vm_smoke.sh) y el [corpus de VM](../tests/windows_vm_corpus.py). Cubrir una base reubicada y repetir la paridad ELF en Linux. | 2–4 |
| Host Windows | El job `windows-selfhost` comprueba el punto fijo de las etapas del bundle y ejecuta las pruebas de proyectos con la segunda generación. Los releases publican un zip; queda un instalador. | Por estimar |

La incertidumbre principal está en la cobertura Win32 de la biblioteca
estándar y en el acceso a ejecución real con una base reubicada.
