# Emisión de PE x64 desde selfhost

`yerux-self build main.yx --target windows` genera `main.exe` desde Linux
sin `rustc`, `cc`, ensamblador, enlazador externo, CRT ni bibliotecas de
importación. La etapa 1 incluye stdout, stderr, códigos de salida,
asignaciones y argumentos UTF-8. Los adaptadores usan `KERNEL32.dll` y,
si el programa lee sus argumentos, `SHELL32.dll` para aplicar las reglas
de comillas de Windows. [Emisor PE32+](../selfhost/backend/pe.yx),
[CommandLineToArgvW](https://learn.microsoft.com/en-us/windows/win32/api/shellapi/nf-shellapi-commandlinetoargvw)

La prueba de compilación cruzada verifica la imagen y ejecuta tres casos
con Wine cuando está disponible. Reutiliza el verificador PE y las salidas
de referencia para stdout, stderr y estado de salida. Aún quedan por
validar la carga con una base distinta y el corpus completo de Windows.
El emisor admite marcos de hasta 4000 bytes y diagnostica las llamadas al
sistema Linux, operaciones de hilos y llamadas externas sin adaptador.
[Prueba de la etapa 1](../tests/selfhost_pe.sh)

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
  `ReadConsoleW` y `WriteConsoleW`. Reservar y liberar memoria con
  `VirtualAlloc` y `VirtualFree`, conservando las garantías de alineación
  del runtime.
  [WriteFile](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-writefile),
  [VirtualAlloc](https://learn.microsoft.com/en-us/windows/win32/api/memoryapi/nf-memoryapi-virtualalloc)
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
  rechazar las demás con diagnóstico; `validate_windows` de Rust sirve de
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
| ABI y runtime mínimo | Validar 0–8 argumentos, registros, pila y desenrollado; correr programas de enteros, flotantes, strings y asignaciones en Windows con stdout y estados de salida esperados. | 3–5 |
| Biblioteca y CLI | Completar entorno, stdin, pipes, archivos, reloj y procesos. Portar adaptadores restantes según el corpus y verificar diagnósticos de operaciones aún pendientes. | 4–7 |
| Regresión | Comparar resultados contra el backend Rust con el [smoke](../tests/windows_vm_smoke.sh) y el [corpus de VM](../tests/windows_vm_corpus.py). Cubrir una base reubicada y repetir la paridad ELF en Linux. | 2–4 |
| Restante para compilación cruzada | Incluye integración y validación en VM. | **9–16** |
| Host Windows | Portar utilidades del driver para temporales, descubrimiento, bloqueo e instalación, además del manejo de rutas, búsqueda de `.exe` y pipeline de subprocesos. Arrancar las etapas en Windows y comprobar el punto fijo. | **5–10 adicionales** |

La incertidumbre principal está en la cobertura Win32 de la biblioteca
estándar y en el acceso a ejecución real con una base reubicada.
