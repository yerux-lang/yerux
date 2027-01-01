// Runs a module built with `--target wasm32-web` (docs/DESIGN-IOS-WEB.md). The same file serves Node and, later, a page.
//
// `run(bytes, host)` answers with the program's exit status. `host.output(descriptor, bytes)` takes what it writes;
// the rest of the host is optional: `input(length)` gives bytes of standard input (none: its end), `args` and `env`
// are what `std.env` sees, and `sleep(milliseconds)` blocks.
//
//   node tools/wasm/yerux.mjs PROGRAM.wasm [ARGUMENTS...]

class Exit { constructor(status) { this.status = status } }

export async function run(bytes, host) {
  let memory
  const view = (at, length) => new Uint8Array(memory.buffer, at >>> 0, length >>> 0)
  const encoder = new TextEncoder()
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
  const { instance } = await WebAssembly.instantiate(bytes, { yerux })
  memory = instance.exports.memory
  try {
    instance.exports._start()
  } catch (stop) {
    if (stop instanceof Exit) return stop.status
    // the engine's own stack is the one recursion runs out of
    if (stop instanceof RangeError) {
      host.output(2, encoder.encode('panic: stack overflow\n'))
      return 101
    }
    throw stop
  }
  return 0
}

// Node: the program runs in a worker, whose stack can be made as deep as a native program's
if (typeof process !== 'undefined' && process.versions?.node) {
  const { Worker, isMainThread, workerData } = await import('node:worker_threads')
  const node = async () => {
    const { readFile } = await import('node:fs/promises')
    const { writeSync, readSync } = await import('node:fs')
    const [path, ...rest] = workerData.yerux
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
    worker.on('error', error => { console.error(error); process.exitCode = 70 })
  } else if (!isMainThread && Array.isArray(workerData?.yerux)) {
    const { parentPort } = await import('node:worker_threads')
    parentPort.postMessage(await node())
  }
}
