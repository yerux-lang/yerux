# iOS and the web for Yonder: feasibility and plan (web phases W1 to W3 done, the Yonder demo runs in a browser)

Verdicts:

* **Web: feasible, and fully testable on this PC.** It needs a new code generator (WebAssembly), a small fixed loader in
  JavaScript and a window adapter for Yonder. Do it first.
* **iOS: feasible for the code, not for distribution without an Apple account.** The compiler already writes Mach-O for
  arm64 and x86-64. What can be tried today depends on the tools of the macOS virtual machine (below). Running on an
  iPhone needs a certificate from Apple, which no part of Yerux can make.

Estimates of size and time are rough: they compare with what exists (the arm64 generator is 3100 lines, the Android
window of Yonder about 800) and with how Android went. "Agent days" are days of continuous work by one session.

## What both need from Yonder

`window.run_on` takes any `window.Backend` (`inputs`, `show`, `show_area`, clipboard, `text_field`), painting is all done
on the CPU into RGBA pixels, and `Options` has `unit` (the screen's density) and `touch`. The finger behavior (scroll,
fling, long press menu) is in `window.Host` and is measured in event time. So each platform is an adapter:
pixels out, events in, clipboard, on-screen keyboard, safe areas.

## Web

### Compiler

| Piece | Detail | Lines |
|---|---|---|
| WebAssembly writer | Module sections, types, functions, imports, exports, memory, data | 300 to 500 |
| Instructions | From the IR that the arm64 and x86-64 generators read. 64-bit integers are native. Addresses are 64-bit in the IR and 32-bit in linear memory: narrowed at each access (`memory64` exists in current browsers, not needed) | 1000 to 1500 |
| Control flow | The IR is basic blocks with jumps; WebAssembly only has structured blocks. First a loop with a branch table (simple, slower), later a proper structuring pass | 100, then 300 |
| Runtime | Heap, strings, printing, checks and panics, which the native generators write by hand | 600 to 900 |
| System calls | The IR carries Linux system call numbers. A handful map to the loader (write, clock, random, exit); `std.fs`, `std.net`, `std.process` must be refused at compile time with a clear message | 200 |
| `extern` and `extern "C" fn` | Map naturally: `extern` functions are imports of the module, `extern "C" fn` are exports. A program can bring its own JavaScript | 150 |
| `--target wasm32-web` | Driver, and writing the loader and an HTML page beside the module | 150 |

About **3000 to 4000 lines**. Threads are not in the first version: they need `SharedArrayBuffer`, which a server must
enable with two response headers, and atomics in the generator.

### State

An installed release has the loader beside the compiler: `~/.local/lib/yerux-self/wasm/yerux.mjs`
(`DIR/lib/yerux-self/wasm/yerux.mjs` with `--prefix DIR`), and `wasm\yerux.mjs` in the Windows zip, whose compiler does
not write modules: there it only runs those built elsewhere. In a checkout it is `tools/wasm/yerux.mjs`.

```
yerux build app.yx --target wasm32-web -o app.wasm
node ~/.local/lib/yerux-self/wasm/yerux.mjs app.wasm
```

`yerux build app.yx --target wasm32-web -o app.wasm` works (experimental; `selfhost/backend/wasm.yx`), and
`node tools/wasm/yerux.mjs app.wasm` runs it. Of the 742 programs of `tests/` with a golden output, 586 give the same
output and exit status as the native build; the other 156 are refused when they are built, each with its reason: files
and directories, signals, threads, `std.recover` and `extern` (counted before `extern` functions became imports). `tests/wasm.sh` checks the module's own programs and a
sample of the suite.

What a module has: checked integers, floats, the heap, closures, trait objects, `Shared`, `Locked` and atomics with its
one thread, panics with their position, recursion that ends in `panic: stack overflow`, standard input and output,
clocks, sleep, random numbers, arguments and variables.

The generator differs from the plan in two things: it is a module of the arm64 stage of the compiler (so nothing had to
change in how it is packaged, and the Windows build of the compiler does not have it), and control flow is still the
loop with a branch table.

`extern` functions are imports of the module, given by the host by symbol name; `= *` calls a place in the module's
table; each `extern "C" fn` has an entry with the host's signature, in the table and exported by name, that JavaScript
may call also after `main` has returned (`tests/wasm/extern.yx`).

Yonder's desktop demo runs in headless Chromium with its window module replaced (`yonder.window_web`), checked by
clicks, keys, wheel, clipboard and captures. The plan had the page call the program (`run` returning at once). That is
not possible today: a generic state can not be kept between callbacks, because `Shared<T>` takes only thread
transferable values and a `dyn` is not one. The program runs instead in a worker that blocks on `Atomics.wait`, so it
keeps the desktop loop and `window.Backend`; the price is that the server must send the two isolation headers.

Still to do: a structuring pass for speed (none measured yet), threads, other browsers, phones, text composition and
accessibility.

### The loader

WebAssembly cannot reach the page by itself: a fixed JavaScript file (about 300 lines, shipped with the compiler) copies
pixels to a canvas, forwards events, and gives clipboard, time, random numbers and the log. This is the one part that is
not Yerux.

### Yonder

| Gap | Detail |
|---|---|
| The loop | A page cannot block: `run_on` waits for input inside a loop. Recommended: a `window_web` adapter whose `run` keeps the state and returns, and exports `event` and `frame` functions that call `Host.handle` and `Host.tick_after` (both exist). The state is kept across calls in a `Shared`. The other way, the program in a worker blocked on `Atomics.wait`, keeps `run` as it is but needs the server headers |
| Pixels | `putImageData` of each damaged rectangle (`show_area` already reports them); `devicePixelRatio` sets `unit` |
| Text input | A hidden text field in the page: it brings the phone keyboard and gives composed text (accents, other scripts) through composition events |
| Clipboard, links, back | Browser clipboard API (asks permission), `history` for the back button |
| Accessibility | A canvas shows nothing to a screen reader. Yonder has an accessibility tree (`a11y.yx`) that could be mirrored into hidden elements: a later phase |
| Fonts | The embedded Latin-1 font works; other scripts and emoji draw blank |

About **300 to 500 lines** of Yonder.

### Testing here, with nothing to install

Node 24 runs WebAssembly (the language's test programs can be run and compared with the expected output, as the arm64
ones are). Chromium 156 and Firefox 153 ESR are installed; headless Chromium gives screenshots and can be driven through
its debugging protocol with the `WebSocket` of Node. Safari can be tried in the macOS virtual machine.

### Phases

| Phase | Check | Agent days |
|---|---|---|
| W1: hello and the runtime | `print`, strings, lists, panics under Node, exit code as expected | 1 to 2 |
| W2: the language | Every `tests/` program without system services gives its golden output under Node | 1 to 2 |
| W3: canvas and events | A page draws and answers clicks and keys, checked by headless Chromium | 0.5 to 1 |
| W4: Yonder | The window demo, with a check like the Android one: tap, type, scroll, paste, screenshots | 1 to 2 |
| W5: phone browsers, composition, accessibility, size and speed | Manual checks; speed of a full repaint | 1 to 2 |

Risks: speed of painting (a native full 720p frame takes about 13 ms; in a browser expect some multiple of it, so partial
repaints matter), text input on phone browsers, and the size of the module (today's native programs carry the whole
library that is linked in; unused code should be dropped).

Cost in money: none.

## iOS

### What runs where

| Where | Binary | Needs | Without accounts or downloads |
|---|---|---|---|
| Mac Catalyst (a UIKit program on macOS) | Mach-O x86-64, platform "Mac Catalyst", ad-hoc signed | macOS 10.15 or later, which ships UIKit under `/System/iOSSupport` | **Yes** (measured below) |
| iOS Simulator | Mach-O x86-64 (on an Intel Mac), platform "iOS Simulator" | Xcode and a simulator runtime, several GB | No: the virtual machine has no Xcode |
| iPhone or iPad | Mach-O arm64, platform "iOS", signed with an Apple certificate and a provisioning profile | An Apple ID at least (free: 7 days, own devices), Xcode on a Mac, a device | No |
| TestFlight or App Store | As above | Apple Developer Program, 99 USD a year, and Apple's review | No |

### Measured in the virtual machine

macOS 13.7.8, x86-64. No Xcode and no command line tools; Safari 16.6; `codesign` is part of the system. A program that
links UIKit and asks for two of its classes was built on Linux with today's compiler for `macos-x86_64`:

| Binary | Result |
|---|---|
| As built (platform macOS) | UIKit does not load: "wrong platform to load into process" |
| The platform of `LC_BUILD_VERSION` changed by hand to Mac Catalyst, minimum 14.0, then `codesign -s -` | Runs: `UIView` and `UIWindow` found, as a bare file and inside an `.app` folder |

So the first obstacle of UIKit code is four bytes in the file, and no tool of Apple beyond the system is needed to try it.
What this does not show: a window with an application object (`UIApplicationMain`), drawing or input.

Linux alone can build the binaries (the compiler needs no Apple tool for Mach-O or for ad-hoc signatures) and check their
structure, as `tests/macho.sh` does for macOS. It cannot run them.

Apple's licence allows macOS virtual machines on Apple hardware only; the machine used for tests here is not on Apple
hardware. That is a matter for the owner of the project before anything that depends on it.

An iPhone can already run the **web** version, added to the home screen, with no account: it needs only a server and the
device. It is not a native application.

### Compiler

| Piece | Detail | Size |
|---|---|---|
| Targets | `macos-catalyst-x86_64`, `ios-simulator-x86_64` and `-arm64`, `ios-arm64`: the platform and minimum version of `LC_BUILD_VERSION`, which is fixed to macOS today | small |
| Frameworks | `link "/System/Library/Frameworks/UIKit.framework/UIKit"` already works as on macOS; Catalyst has its own paths | small |
| Bundle | A script writes `Info.plist` and the `.app` folder, like `tools/android_apk.sh` | 100 lines |
| Structures returned by value | `CGPoint` of a touch and the safe area insets come back as several floats, which `extern` cannot declare. There is a way round (ask through the object runtime into a buffer); the language change is phase 3 of [DESIGN-CALLBACKS](DESIGN-CALLBACKS.md) | workaround: none; language: medium |
| Process | `main` must call `UIApplicationMain`, which never returns, on the first thread; the program's loop runs on another and draws through `dispatch_async_f`, which takes a callback. Callbacks and calls to an address exist | none |
| Refused on iOS | `std.process`; writing outside the sandbox | small |
| Device signature | Entitlements and a certificate signature: leave to Apple's `codesign` on a Mac | not planned |

Messages to objects (`objc_msgSend` under several names), classes made at run time with callbacks as methods, and threads
are already used by the experimental macOS window of Yonder (`window_macos`).

### Yonder

| Gap | Detail |
|---|---|
| Window | A `UIView` subclass made at run time; the picture as a `CGImage` in its layer, as `window_macos` does |
| Touch | `touchesBegan`, `Moved`, `Ended`, `Cancelled`; each touch has its time, which the fling uses |
| Keyboard | `UIKeyInput` (insert, delete backwards) first: plain typing. `UITextInput` for composition and suggestions is much larger: its methods take and return structures |
| Clipboard | `UIPasteboard` |
| Screen | `contentScaleFactor` sets `unit`; safe areas; the keyboard's height as on Android |
| Lifecycle | Background and foreground, memory warnings, rotation |

About **600 to 900 lines**, with much shared with `window_macos` (the object runtime layer should become a module of its
own).

### Phases

| Phase | Check | Agent days |
|---|---|---|
| I0: ground | Done (above): a Catalyst program loads UIKit | done |
| I1: targets and bundle | A Catalyst `.app` shows a window with pixels; `tests/macho.sh` checks the new platforms on Linux | 0.5 to 1 |
| I2: Yonder, touches and keyboard | The window demo under Catalyst, with screenshots and synthetic clicks | 1 to 2 |
| I3: Simulator | The same in a simulator, once Xcode is available (a download) | 0.5 to 1 |
| I4: device | Signed on a Mac with an Apple ID; real touch, keyboard, speed | 1, plus a person with the device |
| I5: composition, accessibility, store | `UITextInput`, `UIAccessibility`, icons, privacy declarations | 3 or more |

Each check of I1 to I2 uses the virtual machine, which has no remote login turned on: it is driven by keyboard and
screenshots. Turning it on (a setting of that machine) would make the checks scripts.

Risks: Catalyst differs from iOS (pointer instead of fingers, no on-screen keyboard), so it proves the UIKit calls and not
the experience; `UITextInput` without structure support in the language; Apple changes the requirements every year.

Cost in money: none up to I3; 99 USD a year to distribute.

## Recommendation

1. Web, phases W1 to W4: 4 to 7 agent days, no cost, everything checked on this PC, and it reaches iPhones through the
   browser.
2. Then iOS I1 and I2 under Catalyst: 1.5 to 3 agent days, no cost, if the licence point above is settled.
3. Native iOS beyond that only when there is a decision about an Apple account, Xcode and a device.
