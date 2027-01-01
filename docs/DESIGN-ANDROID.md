# Android: feasibility and plan (phases 0 and 1 done: a program runs inside an application and logs; no window yet)

Verdict: **feasible**, on arm64 first. The instruction set is already supported; what is missing is a different kind of
output (a position independent shared library the system loads and calls), an application package, and a window for
Yonder. Text input through the on-screen keyboard is the part that cannot be done without a little Java.

## What Android asks for

An application is a signed package (APK) that the system starts inside its own Java process. Code compiled ahead of time
enters that process as a shared library. `android.app.NativeActivity`, part of the system, loads the library and calls
`ANativeActivity_onCreate` on the main thread, so a first application needs no Java of its own. That function registers
callbacks and returns; the program itself runs on a second thread that waits for events.

A static executable, which Yerux produces today, runs from `adb shell` but is not an application: it has no window, no
icon and cannot be installed.

## Compiler

Today `--target aarch64` writes a static executable at a fixed address (`0x400000`, data at `0x10000000`); with
`extern` imports it writes a dynamic executable for the GNU loader, which Android does not have.

| Gap | Detail | Size |
|---|---|---|
| Position independent code | A library is loaded anywhere. `a64.yx` already reaches code and data with `adrp`/`add` for macOS; that mode has to be usable for Linux-family output too, plus relative relocations for pointers in data | medium |
| Shared library writer | `ET_DYN`, `SONAME`, a hash table, an exported symbol, **section headers** (the Android loader rejects a library without them), 16 KiB segment alignment, `/system` libraries by name (`libandroid.so`, `liblog.so`) | medium |
| Functions the system can call | No function with a body can be exported or passed as a pointer. Needed: the entry point and each lifecycle callback, saving the callee-saved registers and setting up the context register `x19` on a thread Yerux did not create | large, and it touches the language |
| Calls through a pointer | The Java bridge (JNI) is a table of function pointers; there is no way to call an address | medium |
| Start without `_start` | Heap, constants, panic state, arguments and environment are set up at process start today; a library has to do it on the first entry, once | medium |
| Threads | Workers must be `pthread` threads (already the case for arm64 programs with imports); raw `clone` threads must never reach the system library | small to medium |
| Output and panics | Standard output goes nowhere: send it to `__android_log_write`. A panic ends the whole process; it should at least log its line first | small |
| System calls | The app process has a system call filter, and paths such as `/tmp` or `/usr/share/zoneinfo` do not exist. Every call the library makes has to be checked inside an app, not only from the shell. `std.process`, `std.time` zones and `std.tls` certificates are suspects | unknown until measured |
| Reserved register | `x18` belongs to the system on Android. No use of it was found in the generator; a check in the tests should keep it so | small |

Types through `Ptr<T>` are limited to `Int`, `UInt64`, `UInt8` and pointers. The 32-bit fields of the window buffer can be
read byte by byte, so this is a convenience, not a blocker.

**x86-64 is not in the first plan.** That generator uses absolute addresses, so a library for x86-64 devices or emulators
would need position independence written from scratch. Phones are arm64.

### Packaging and signing

No new code is needed at first: the SDK build tools do it. Checked on the development PC with an empty library built by
the NDK: `aapt2 link` (binary manifest), `zip -0` of `lib/arm64-v8a/`, `zipalign -P 16`, `apksigner sign` with a key from
`keytool`, then `apksigner verify` and `zipalign -c` both passed. Not checked: installing it.

* Manifest: `hasCode="false"`, `extractNativeLibs="false"`, `NativeActivity` with `android.app.lib_name`, `minSdk` 29,
  a current `targetSdk`.
* Command: first a script over `yerux build --target android-arm64`; a `yerux` subcommand once the manifest fields are
  known. A package writer and signer of our own would remove the need for the SDK, and can wait.
* The Google Play store asks for an app bundle rather than an APK, a release key the author keeps, a recent `targetSdk`
  and 16 KiB page support. Publishing is outside this study.

## Yonder

`window.run_on` already takes any `window.Backend` (read input, show pixels, show a rectangle, clipboard), and painting is
all done on the CPU into RGBA pixels, which `ANativeWindow_lock` accepts. A `yonder.android` module and a
`window_android` adapter, like `window_win32`, reuse widgets, layout and painting.

| Gap | Detail |
|---|---|
| Window | `ANativeWindow` from the lifecycle callbacks: set the buffer format, lock, copy (respecting the row stride), post. The window appears, disappears and changes size while the program runs |
| Lifecycle | `Backend` has no notion of pause, resume, a lost surface or saved state. Needed: stop drawing without a window, stop the 60 Hz tick in the background, and let the program save its state, since the system kills processes without asking. The callback that saves state must answer before it returns |
| Screen density | A cell is 8 by 16 pixels. On a phone at 3x that is unreadable and far below the 48 dp touch target. Painting needs a scale factor (fonts and shapes drawn at the device's pixels); enlarging the finished picture is a blurry stopgap |
| Insets and back | Status bar, cut-outs, navigation bar and keyboard cover part of the window; the back button or gesture must reach the navigator |
| Touch | One pointer maps onto the existing input. Missing: drag to scroll with inertia and a movement threshold in `window.Host`, and several contacts (`touch.Surface` recognizes two but the window does not feed it) |
| On-screen keyboard | `NativeActivity` can show it, but gives key events only: no composed text, suggestions, swipe typing or most non-Latin input. Proper text fields need an `InputConnection` written in Java, talking to the library through JNI. `javac` and `d8` are available; the class would ship prebuilt with Yonder |
| Fonts | The embedded font covers Latin-1. Emoji and other scripts draw blank |
| Clipboard, links, accessibility | All reached only through Java. Accessibility (`AccessibilityNodeProvider`) is a project of its own |

## What this PC can test

Found: x86-64, 12 threads, 15 GiB of memory; `/dev/kvm` readable and writable by the user; SDK with platforms 34 and 36,
build tools 34 to 36, NDK 27.1, `adb`, `sdkmanager`, JDK 21. No device is attached. The emulator and one image were
downloaded for phase 0:

```bash
sdkmanager "emulator" "system-images;android-35;google_apis;x86_64"
avdmanager create avd -n yerux-a35 -k "system-images;android-35;google_apis;x86_64"
$ANDROID_HOME/emulator/emulator -avd yerux-a35 -no-window -no-audio
```

* The x86-64 image runs accelerated. Google APIs images are documented to run arm64 libraries by translation; phase 0
  confirms it, because the whole plan for testing rests on it.
* Without a screen: `adb install`, `am start`, `logcat`, `input tap`/`text`, `exec-out screencap`. A check like
  Yonder's X11 window check can drive the app and read its pixels.
* A 16 KiB page image exists for recent releases and should be a second test target.
* The emulator cannot answer: real speed and battery use, how real keyboards from vendors behave, touch feel, and faults
  that translation hides (memory ordering, instruction cache). A physical arm64 phone is needed before calling it
  supported.

## Phase 0 (a): results

Measured on the emulator with the AVD `yerux-a35` (Android 35, Google APIs, x86-64 image; abilist `x86_64,arm64-v8a`),
programs pushed to `/data/local/tmp` and run from `adb shell`.

* A static x86-64 hello built by 3.15.0 runs.
* A static arm64 hello built by 3.15.0 does **not**: the translator stops with
  `has unsupported e_shentsize: 0x0 (expected 0x40)`, and with that field patched, `invalid e_shstrndx`. It wants a
  real section table. A `--dwarf` build has one and runs.
* Static `--target aarch64` executables now always have a section table (`.text`, `.rodata`, `.bss`, `.shstrtab`),
  written after the loaded bytes; the hello runs. `tests/debug_symbols.sh` checks the table without an emulator.
* 713 programs of `tests/` that need no arguments or input, built static for arm64: 695 give the expected output and
  exit code. The other 18 give, byte for byte, the same output and code as their native x86-64 build on the same
  emulator, so they come from the system and not from translation: no `/tmp` or `/usr/share/zoneinfo`, no repository
  files, a different shell and environment, and rights of the `shell` user.

### Phase 0 (b): results

A stub library built with the NDK (it logs one line from `ANativeActivity_onCreate`), packaged with
`tools/android_apk.sh`, installs on the same image, starts through `NativeActivity`, logs its line and stays alive:
arm64 libraries are translated inside an application too.

```bash
tools/android_apk.sh libyerux.so app.apk
tools/android_emu.sh tools/android_start.sh app.apk   # boots without a window, installs, starts, shuts down
```

Not covered: programs with `extern` functions, and anything inside an application process.

## Phase 1: the library

`yerux build app.yx --target android-arm64 -o libyerux.so` writes a position independent shared library
(`selfhost/backend/elf_android.yx`): code and constants in one segment, the dynamic table and the globals in another,
16 KiB apart, with a section table. It exports `ANativeActivity_onCreate`, which
starts `main` on a thread of its own with an 8 MiB stack and returns at once, so the system's thread is never kept
waiting. No new syntax: the
program is an ordinary one with a `main`.

What the program writes to standard output and standard error goes to the log under the tag `yerux`, a line per entry
(information and error; a line longer than 4000 bytes is cut), through `__android_log_write` of `liblog.so`.

The functions of `extern` blocks are imports of the library, bound by the system loader: `libc.so` is always there for
them, and `link` adds `libandroid.so`, `liblog.so` or another public library of the system. The names glibc versions
(`libc.so.6`, `libm.so.6`, `libdl.so.2`, `libpthread.so.0`) are taken as Android's, so a program written for Linux
loads. A function the system does not have stops the library from loading. What native code writes to its own standard
output is not logged. `std` modules that import desktop libraries (`std.sqlite`, `std.tls`) do not work. Packaged and started on the emulator, a program's lines appear in `logcat` and the application stays alive:

```bash
yerux build app.yx --target android-arm64 -o libyerux.so
tools/android_apk.sh libyerux.so app.apk
tools/android_emu.sh tools/android_start.sh app.apk
```

Checked by `tests/android_lib.sh` without a device (headers, exports through the hash table, and the export run by an
emulator of the instructions at an arbitrary address), and on the Android emulator with a small loader built by the
NDK (`dlopen`, call twice): the output is the program's, the calls return, a panic prints its line and ends with 101.

### Callbacks of the activity

A program, or one of its modules, that declares `extern "C" fn android_create(activity: Ptr<Int>, saved: Ptr<UInt8>, size: Int)` has it called
inside `onCreate`, on the system's thread, before `main` is started: it is where the activity's callbacks are set, by
writing their addresses into the table `ANativeActivity.callbacks` (the activity's first word), before any of them is
due. The rest are ordinary callbacks of the language ([DESIGN-CALLBACKS](DESIGN-CALLBACKS.md)). They run on the system's
thread and must return quickly; `main` runs beside them on its own.

A panic in one of them also closes the application once: the library lets the thread's looper carry the finish out
before the process ends.

### Pixels

`tests/android/window.yx` sets `onNativeWindowCreated`, `onNativeWindowRedrawNeeded` and `onNativeWindowDestroyed`,
keeps its state in `ANativeActivity.instance`, and paints with `ANativeWindow_lock` and `ANativeWindow_unlockAndPost` of
`libandroid.so`. `tools/android_emu.sh tools/android_window.sh app.apk` reads the screen of the emulator and finds the
colours where they were painted. The package has no action bar (`tools/android_apk.sh`).

### Touches

The same program takes the input queue in `onInputQueueCreated` and gives it to the looper of the system's thread
(`AInputQueue_attachLooper`) with a callback that reads the motion events and paints where the finger is. A queue nobody
reads makes the system report the application as not responding, and the back button does nothing. On the emulator
(320x640): a tap paints its mark, a second one moves it, a swipe drags it to the end, and back leaves the activity.

What is still missing for phase 3 as planned: the `yonder.android` module and its window adapter, density scale, insets
and scrolling. They are work on Yonder; the compiler gives what they need.

### What the runtime assumes about the process

| Subject | In an application |
|---|---|
| Threads | Those of Yerux are `pthread` threads with the same 8 MiB. The heap and output always take their locks |
| Signals | None installed and no signal stack replaced: they belong to the Java runtime. A stack overflow is the system's crash, without a Yerux message |
| Directory and environment | The working directory, `HOME` and `TMPDIR` are the application's private files directory; there are no other variables and no arguments. `/tmp` and `/usr/share/zoneinfo` do not exist |
| End | `main` returning leaves the application open. It runs again only if the system creates an activity after it has returned |
| Panic and `env.exit` | The lines are logged, the activity is closed (`ANativeActivity_finish`, from `libandroid.so`), and a second later the process ends. Without that the system created the activity again and a panic at start repeated about a dozen times. A crash by a signal (stack overflow) is still the system's to handle |

Checked on the emulator: a program that takes eight seconds opens at once; eight threads, deep recursion, a relative
file written and read back through `HOME`, and a recovered panic work inside the application.

Not yet: a second activity of the same process while `main` runs does not start it again; permissions (a socket needs `INTERNET` in the manifest).

## Plan

Each phase ends with something that either passes or does not.

| Phase | Work | Check |
|---|---|---|
| **0. Ground** | Install the emulator. No compiler change | (a) a static arm64 and a static x86-64 hello built by today's compiler, pushed to `/data/local/tmp`, print their line and exit 0. (b) A package with a stub library built by the NDK installs and starts on the x86-64 image |
| **1. Library** | Position independent arm64 output, shared library writer, exported entry point, logging | `yerux build --target android-arm64` gives a library; packaged, it starts and its line appears in `logcat`. A reader test checks headers, alignment and exports without an emulator |
| **2. Callbacks and threads** | Lifecycle callbacks, the program on its own thread, calls through pointers | Pause, resume, rotate and back 100 times without a crash, each callback logged in order. The system call audit is done here, inside the app |
| **3. Pixels and touch** | `yonder.android`, density scale, insets, drag to scroll | A form with a list: `screencap` matches a golden picture, `input tap` and `swipe` change it as expected |
| **4. Text** | Java activity with `InputConnection`, keyboard show and hide, clipboard | Typing with accents and composition into a field; the field stays above the keyboard |
| **5. Supported** | Saved state, physical device, speed, CI job, documentation | The phase 3 and 4 checks on a real phone and in CI |

**Next step:** Yonder on Android (the rest of phase 3): pixels, touches and the activity's callbacks work.

Phases 1 and 2 are compiler work and the bulk of the uncertainty; 3 and 4 are mostly Yonder.

## Risks

1. **Callbacks and foreign threads** are new to the language and the runtime. A mistake shows up as a crash inside the
   system with no Yerux trace.
2. **The runtime assumes it owns the process**: start, exit, signals (the stack overflow handler would replace the one of
   the Java runtime, which uses the same signals), threads, system calls. This needs an audit; the size is unknown.
3. **Text input needs Java**, which breaks "Yerux only" for any application with a text field.
4. **Speed of CPU painting.** The window bench on this PC spends about 13 ms drawing a whole 1280x720 frame of widgets. A
   1080x2400 screen has 2.8 times the pixels, on a slower processor: scrolling at 60 frames a second is unlikely without
   repainting less, painting at a lower density, or a GPU path.
5. **Emulator only.** Translation of arm64 may hide or invent faults.
6. **Moving rules**: target level, page size and package format requirements change yearly.
