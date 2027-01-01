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

A callback that has to work on the variables of the function whose call is running, as a window that is resized while
the system runs its own loop, is lent a closure with `std.callback`:

```yerux
callback.lend(|width| { redraw(width) }, |lent| {
  // give `lent` to what will call back, make the call that calls back, take `lent` away
})
// in the callback:  unsafe { callback.call(lent, width) }
```

The pointer means nothing once `lend` returns, and the closure must not be running already: that is what the `unsafe` of
`call` says.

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

**Windows** needs less. Nothing of a thread has to last from one callback to the next (the heap keeps no blocks for a
thread there), so the entry makes the runtime's context in its own frame, zeroed, and points `r15` at it: no keys, no
imports, nothing set up for a thread the system started, and steps 2 and 3 are not there. It keeps rbx, rbp, rdi, rsi,
r12 to r15 and xmm6 to xmm15, and takes the first four arguments by position from rcx, rdx, r8, r9 or xmm0 to xmm3,
the rest from above the caller's 32 bytes. A thread the system started has no reserve for the stack overflow message.

## Targets

Linux x86-64 and AArch64 (with glibc), macOS arm64 and x86-64, Windows x86-64 and the Android library
(`--target android-arm64`).

What has run: Linux x86-64; AArch64 under QEMU; macOS x86-64 on macOS 13.7.8 in a virtual machine and in CI; macOS
arm64 under the stand-ins of `tests/macho_run.py`, for threads (they have no `qsort`), and in CI. Windows: Wine and
Windows Server, with `tests/ffi_callback.yx` and `tests/ffi_callback_threads.yx`; under Wine also the registers kept
and the positions of the arguments, against a DLL written for that.

Android: the library calls one callback by its name, `android_create`, on the system's thread
([DESIGN-ANDROID](DESIGN-ANDROID.md)); the activity's own callbacks are ordinary ones that it sets.

## Calling an address

A system also hands out tables of function pointers: JNI is one, and the members of an Android object are called the
same way. An `extern` function declared `= *` has no symbol; its first parameter is the address it calls, the others are
the arguments:

```yerux
extern "C" {
  fn find_class(to: Ptr<UInt8>, env: Ptr<UInt8>, name: Text) -> Ptr<UInt8> = *
}
```

The address is read from the table with `Ptr<Ptr<UInt8>>`. The call needs `unsafe`, follows the same convention as any
`extern` call and is not checked: an address of another signature, or null, is a crash. Linux, macOS,
Windows and Android; `tests/ffi_address.yx` calls callbacks of the program this way.

## What an Android application asks of callbacks

| Requirement | State |
|---|---|
| AArch64 convention: x19 to x30 and d8 to d15 kept, x18 untouched | met by the entry |
| The address computed while running, relative to the code, to write it in the table of `ANativeActivity` | met: a name used as a value is taken relative to the code wherever the output is position independent |
| Each entry sets x19 and finds the globals | met: x19 from the thread key; globals are reached from the code |
| They arrive on the main thread of Java while the program runs on another, which is a `pthread` | the entry gives the Java thread a context of its own. Threads are `pthread` when a program has imports, never `clone` |
| Calling an address | met, above |
| A panic cannot unwind into the system | met: it ends the program, by the same exit as any panic |
| A callback cannot block | the rule of the program, below. The entry itself only takes the heap lock, and only to allocate |
| The library exports a list of symbols | not needed by callbacks, which are handed over by address. Only a symbol the system looks up by name needs it, in `selfhost/backend/elf_android.yx` |

**Not blocking.** A callback on the main thread of an application records what happened and returns: it does not wait
for a channel, a lock held across slow work, a join or input. It hands the event to the program's thread with a channel
whose send does not wait (`Sender<T>.unbounded()`). The one wait the system asks for, that a window is no longer drawn
on when `onNativeWindowDestroyed` returns, is short and bounded by the program's own drawing.

**To join with the shared library**, once both are in one branch:

1. `library_entry` creates the key once, before the thread of `main` starts; `library_main` registers its context, as
   `callback_setup` and `register_thread` do.
2. The callback routines and entries are emitted before the system calls of the library are rewritten.
3. The system delivers events from the moment `ANativeActivity_onCreate` returns, so its table has to be filled before
   that, on the Java thread, and not later by `main`. Proposed: when the program has
   `extern "C" fn android_create(activity: Ptr<UInt8>)`, the entry calls it before it starts the thread of `main`.
4. `library_entry` itself stays as it is: it is not a callback of the program.

## Phases

1. Done. Linux x86-64 and AArch64, macOS: the surface above and `Shared` as a pointer. `tests/ffi_callback.yx`
   (`qsort`: same thread, reentrant, in a worker; `pthread_create`) and `tests/ffi_callback_threads.yx` (threads Yerux
   did not start, shared state).
2. Windows and the Android library are done.
3. Results of several floats: macOS input methods answer a rectangle (four `Float` in registers on arm64, through a
   hidden pointer on x86-64). Proposed: `-> (Float, Float, Float, Float)` on a callback. Structures passed by value as
   parameters already work where they are pairs or quadruples of floats on arm64, as separate `Float` parameters, and
   not in general; they wait for a structure layout in the language.

Not planned: signal handlers as callbacks (`std.signal` covers them), variadic callbacks.
