# Callbacks: Yerux functions the system can call

Status: phase 1 is implemented (see "Phases"); experimental.

A library of the system often calls the program back: a comparison to sort with, the body of a thread it starts, the
methods of a macOS view or delegate (resize, menus, input methods), the lifecycle of an Android activity. Yerux could
call libraries, but no Yerux function could be handed to one.

## Surface

```yerux
link "libc.so.6"

extern "C" {
  fn qsort(base: Ptr<Int>, count: Int, size: Int, compare: Ptr<UInt8>)
}

extern "C" fn ascending(a: Ptr<Int>, b: Ptr<Int>) -> Int32 {
  unsafe {
    let x = a.read()
    let y = b.read()
    return if x < y { -1 } else if x > y { 1 } else { 0 }
  }
}

// inside a function, with `values` a Ptr<Int> to `count` numbers:
unsafe { qsort(values, count, 8, ascending) }
```

* `extern "C" fn name(..) -> T { .. }` at the top level of a module: a function with a body that follows the calling
  convention of the system. It is not generic and not a method.
* Parameters and result are plain machine values: `Int`, the sized integers, `Bool`, `Char`, `Float`, `Float32`,
  `Ptr<T>`. No `view` or `mut`, no `String`, no `Text`, no aggregates. At most 8 parameters.
* Its name used as a value, not called, is its address, a `Ptr<UInt8>`, and needs `unsafe`: whoever receives it must
  call it with that signature. Yerux code may also call it as any other function.
* No closures: there is no environment to carry. State travels the way the system offers, a pointer it gives back.

## State

A callback reaches the program's data through a pointer the program gave the library (the `user data` of a timer, an
instance variable or associated object of a macOS object). `Shared<T>` becomes that pointer:

```yerux
unsafe {
  let raw = state.into_raw()                       // one more reference, as a Ptr<UInt8>
  let own = Shared<Locked<State>>.from_raw(raw)    // in the callback: a Shared of its own
  Shared<Locked<State>>.release_raw(raw)           // when the library will not call again
}
```

The compiler cannot check that the type in `from_raw` is the one of `into_raw`: that is what `unsafe` says. A `Locked`
is not reentrant. A callback that runs while the same thread already holds the lock (a library that calls back from
inside a call the program made under the lock) waits for itself: calls that can call back are made outside the lock.

## What happens on entry

The address is not the function's code but a short entry the compiler writes for it:

1. Save every register the caller expects to keep.
2. Find the runtime's context of this thread. The runtime keeps it in a key of the system's thread library
   (`pthread_key_create`, `pthread_getspecific`, `pthread_setspecific`, added to the imports of a program that has
   callbacks). The main thread and every thread Yerux starts register theirs.
3. A thread Yerux did not start (`pthread_create` with a callback, a thread pool or audio thread of the system) has
   none: one is allocated and registered, and the key's destructor frees it when the thread ends.
4. A panic cannot unwind through the library's frames. While the callback runs the thread cannot recover: a panic
   prints its message and ends the program with 101, also when the callback arrived on a worker or inside
   `std.recover.catch`. A callback that wants to survive one uses `std.recover.catch` inside.
5. Move the arguments from the system's convention to the compiler's, extending narrow integers to 64 bits, call the
   function, move the result back, restore the context the thread had before (a callback may arrive while another one
   runs) and the registers.

A program with callbacks is built as one with threads: the heap and `print` take their locks.

| | x86-64 | arm64 |
|---|---|---|
| Registers saved | rbx, rbp, r12 to r15 | x19 to x30, d8 to d15 |
| Context | thread pointer `fs` (Linux), `r15` (macOS) | `x19` |
| Arguments | System V: 6 integer, 8 float registers, then the stack | AAPCS64: 8 integer, 8 float registers |
| Extra | on Linux the library's `fs` is put back on return | `x18`, reserved by macOS and Android, is never used |

Stack overflow inside a foreign thread ends with the system's fault, without the Yerux message: that thread has no
handler stack of the runtime.

## Targets

Linux x86-64 and AArch64 (with glibc), macOS arm64 and x86-64. Windows and the Android library refuse a program with
callbacks and say so.

What has run: Linux x86-64; AArch64 under QEMU; macOS arm64 under the stand-ins of `tests/macho_run.py`, for threads
(they have no `qsort`). The macOS x86-64 code is only known to build: the CI job on a Mac is its first run.

Android: the entry of an application (`ANativeActivity_onCreate`) is a callback with a fixed signature, and the
lifecycle functions it registers are ordinary callbacks. The shared library output is separate work
([DESIGN-ANDROID](DESIGN-ANDROID.md)). What it needs from here once it can import functions: the same entry sequence,
and process set up (heap, arguments) done once by the first entry. bionic has the same thread keys.

## Phases

1. Done. Linux x86-64 and AArch64, macOS: the surface above and `Shared` as a pointer. `tests/ffi_callback.yx`
   (`qsort`: same thread, reentrant, in a worker; `pthread_create`) and `tests/ffi_callback_threads.yx` (threads Yerux
   did not start, shared state).
2. Windows (window procedures) and the Android library.
3. Results of several floats: macOS input methods answer a rectangle (four `Float` in registers on arm64, through a
   hidden pointer on x86-64). Proposed: `-> (Float, Float, Float, Float)` on a callback. Structures passed by value as
   parameters already work where they are pairs or quadruples of floats on arm64, as separate `Float` parameters, and
   not in general; they wait for a structure layout in the language.

Not planned: signal handlers as callbacks (`std.signal` covers them), variadic callbacks.
