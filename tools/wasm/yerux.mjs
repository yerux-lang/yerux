// Runs a module built with `--target wasm32-web` (docs/DESIGN-IOS-WEB.md). The same file serves Node and, later, a page:
// `run` gets the module's bytes and where the two outputs go, and answers with the program's exit status.
//
//   node tools/wasm/yerux.mjs PROGRAM.wasm

class Exit { constructor(status) { this.status = status } }

export async function run(bytes, output) {
  let memory
  const view = (at, length) => new Uint8Array(memory.buffer, at >>> 0, length >>> 0)
  const encoder = new TextEncoder()
  const yerux = {
    write: (descriptor, at, length) => output(descriptor, view(at, length).slice()),
    print: (descriptor, value, newline) => output(descriptor, encoder.encode(String(value) + (newline ? '\n' : ''))),
    exit: status => { throw new Exit(status) },
  }
  const { instance } = await WebAssembly.instantiate(bytes, { yerux })
  memory = instance.exports.memory
  try {
    instance.exports._start()
  } catch (stop) {
    if (stop instanceof Exit) return stop.status
    // the engine's own stack is the one recursion runs out of
    if (stop instanceof RangeError) {
      output(2, encoder.encode('panic: stack overflow\n'))
      return 101
    }
    throw stop
  }
  return 0
}

if (typeof process !== 'undefined' && process.argv[1] && import.meta.url.endsWith(process.argv[1].split('/').pop())) {
  const { readFile } = await import('node:fs/promises')
  const { writeSync } = await import('node:fs')
  const write = (descriptor, bytes) => {
    let at = 0
    while (at < bytes.length) {
      try { at += writeSync(descriptor === 2 ? 2 : 1, bytes, at) } catch (error) { if (error.code !== 'EAGAIN') throw error }
    }
  }
  process.exit(await run(await readFile(process.argv[2]), write))
}
