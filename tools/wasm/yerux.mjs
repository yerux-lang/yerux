// Runs a module built with `--target wasm32-web` (docs/DESIGN-IOS-WEB.md). The same file serves Node and a page.
//
// `start(bytes, host)` runs `main` and answers with `{ status, api }`; `run` answers with the status alone.
// `host.output(descriptor, bytes)` takes what the program writes; the rest of the host is optional:
//
// * `input(length)` gives bytes of standard input (none: its end), `args` and `env` are what `std.env` sees, and
//   `sleep(milliseconds)` blocks.
// * `extern(api)` gives the program's `extern` functions, by symbol name. An integer or a pointer arrives as a BigInt,
//   `Float` and `Float32` as numbers; a function answers with a BigInt, a number or a boolean, or nothing.
// * `exited(status)` is told when a callback ends the program (a panic, `env.exit`).
//
// `api` is what JavaScript needs to work with the program: `text(address)` and `bytes(address, length)` read its
// memory, `address(value)` turns a pointer into a number, and `call(address, ...args)` calls an `extern "C" fn` whose
// address the program gave, also after `main` has returned. `api.exports` has those callbacks by name too.
//
//   node tools/wasm/yerux.mjs [--extern FUNCTIONS.mjs] PROGRAM.wasm [ARGUMENTS...]
//
// FUNCTIONS.mjs exports by default the `extern` function of the host.

class Exit { constructor(status) { this.status = status } }

export async function start(bytes, host) {
  let memory, exports
  const encoder = new TextEncoder()
  const decoder = new TextDecoder()
  const address = value => Number(BigInt.asUintN(32, BigInt(value)))
  const view = (at, length) => new Uint8Array(memory.buffer, at >>> 0, length >>> 0)
  let ended = null

  // run `work`, which enters the module: the status the program ends with, or null when it goes on
  const enter = work => {
    try {
      return { value: work(), status: null }
    } catch (stop) {
      if (stop instanceof Exit) return { status: stop.status }
      // the engine's own stack is the one recursion runs out of
      if (stop instanceof RangeError && /call stack/i.test(stop.message)) {
        host.output(2, encoder.encode('panic: stack overflow\n'))
        return { status: 101 }
      }
      throw stop
    }
  }

  let depth = 0
  const api = {
    get exports() { return exports },
    address,
    bytes: (at, length) => view(address(at), Number(length)),
    text: at => {
      let from = address(at), to = from
      const all = new Uint8Array(memory.buffer)
      while (all[to] !== 0) to++
      return decoder.decode(all.subarray(from, to))
    },
    call: (at, ...args) => {
      const callback = exports.table.get(address(at))
      if (ended !== null) return undefined
      // a callback made from inside another leaves the ending to the outermost
      if (depth > 0) return callback(...args)
      depth++
      let done
      try { done = enter(() => callback(...args)) } finally { depth-- }
      if (done.status !== null) {
        ended = done.status
        host.exited?.(done.status)
      }
      return done.value
    },
  }

  const started = Date.now()
  const yerux = {
    write: (descriptor, at, length) => host.output(descriptor, view(at, length).slice()),
    print: (descriptor, value, newline) => host.output(descriptor, encoder.encode(String(value) + (newline ? '\n' : ''))),
    exit: status => { throw new Exit(status) },
    read: (descriptor, at, length) => {
      const chunk = descriptor === 0 && host.input ? host.input(length) : new Uint8Array(0)
      view(at, chunk.length).set(chunk)
      return chunk.length
    },
    // 0 is the wall clock; any other counts from the start
    clock: which => which === 0
      ? BigInt(Date.now()) * 1000000n
      : BigInt(Math.round((typeof performance === 'undefined' ? Date.now() - started : performance.now()) * 1000)) * 1000n,
    sleep: nanoseconds => { if (host.sleep && nanoseconds > 0n) host.sleep(Number(nanoseconds) / 1e6) },
    random: (at, length) => {
      for (let done = 0; done < length; done += 65536) {
        crypto.getRandomValues(view(at + done, Math.min(65536, length - done)))
      }
    },
    // argc, the arguments, 0, the variables, 0, 0: eight bytes each, then the strings, as a system starts a program
    args: (at, room) => {
      const args = (host.args || ['program']).map(text => encoder.encode(text))
      const env = Object.entries(host.env || {}).map(([name, value]) => encoder.encode(`${name}=${value}`))
      const words = new DataView(memory.buffer)
      let word = at, text = at + 8 * (args.length + env.length + 5)
      const put = value => { words.setBigUint64(word, BigInt(value), true); word += 8 }
      const string = bytes => {
        if (text + bytes.length + 1 > at + room) throw new Error('arguments and variables do not fit')
        view(text, bytes.length).set(bytes)
        view(text + bytes.length, 1)[0] = 0
        put(text)
        text += bytes.length + 1
      }
      put(args.length)
      args.forEach(string)
      put(0)
      env.forEach(string)
      put(0)
      put(0)
    },
  }

  const module = await WebAssembly.compile(bytes)
  const imports = { yerux, extern: {}, extern_float: {}, extern_single: {} }
  const given = host.extern ? host.extern(api) : {}
  for (const { module: kind, name } of WebAssembly.Module.imports(module)) {
    if (kind === 'yerux') continue
    const implementation = given[name]
    if (typeof implementation !== 'function') throw new Error(`no JavaScript for the extern function '${name}'`)
    // an `extern` with no result still has one in the module: whatever else comes back counts as nothing
    const value = result => ['bigint', 'number', 'boolean'].includes(typeof result) ? result : 0
    imports[kind][name] = kind === 'extern'
      ? (...args) => BigInt(value(implementation(...args)))
      : (...args) => Number(value(implementation(...args)))
  }
  const instance = await WebAssembly.instantiate(module, imports)
  exports = instance.exports
  memory = exports.memory
  depth++
  let done
  try { done = enter(() => exports._start()) } finally { depth-- }
  ended = done.status
  return { status: done.status ?? 0, api }
}

export async function run(bytes, host) { return (await start(bytes, host)).status }

// Node: the program runs in a worker, whose stack can be made as deep as a native program's
if (typeof process !== 'undefined' && process.versions?.node) {
  const { Worker, isMainThread, workerData } = await import('node:worker_threads')
  const node = async () => {
    const { readFile } = await import('node:fs/promises')
    const { writeSync, readSync } = await import('node:fs')
    const { pathToFileURL } = await import('node:url')
    let [path, ...rest] = workerData.yerux
    let extern
    if (path === '--extern') {
      extern = (await import(pathToFileURL(rest[0]).href)).default
      ;[path, ...rest] = rest.slice(1)
    }
    const wait = new Int32Array(new SharedArrayBuffer(4))
    // a wait may end a little early: never sleep less than asked
    const sleep = milliseconds => {
      const end = performance.now() + milliseconds
      for (let left = milliseconds; left > 0; left = end - performance.now()) Atomics.wait(wait, 0, 0, left)
    }
    const again = work => {
      for (;;) {
        try { return work() } catch (error) {
          if (error.code !== 'EAGAIN') throw error
          sleep(1)
        }
      }
    }
    return run(await readFile(path), {
      output: (descriptor, bytes) => {
        for (let at = 0; at < bytes.length;) at += again(() => writeSync(descriptor === 2 ? 2 : 1, bytes, at))
      },
      input: length => {
        const chunk = new Uint8Array(Math.min(length, 65536))
        let count = 0
        try { count = again(() => readSync(0, chunk)) } catch (error) { if (error.code !== 'EOF') throw error }
        return chunk.subarray(0, count)
      },
      extern,
      args: [path, ...rest],
      env: process.env,
      sleep,
    })
  }
  if (isMainThread && process.argv[1] && import.meta.url.endsWith(process.argv[1].split('/').pop())) {
    const worker = new Worker(new URL(import.meta.url), {
      workerData: { yerux: process.argv.slice(2) },
      resourceLimits: { stackSizeMb: 256, maxOldGenerationSizeMb: 4096 },
      env: process.env,
    })
    worker.on('message', status => { process.exitCode = status })
    worker.on('error', error => { console.error(error.message ?? error); process.exitCode = 70 })
  } else if (!isMainThread && Array.isArray(workerData?.yerux)) {
    const { parentPort } = await import('node:worker_threads')
    parentPort.postMessage(await node())
  }
}
