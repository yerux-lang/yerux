// The host's side of tests/wasm/extern.yx.
export default api => {
  let kept
  return {
    add_one: x => x + 1n,
    narrow: (x, y) => x * y,
    half: x => x / 2,
    single: (x, y) => x * y,
    length_of: at => api.text(at).length,
    fill: (at, count) => api.bytes(at, count).fill(7),
    answer: () => true,
    keep: (callback, mixed, state) => { kept = { callback, mixed, state } },
    // calls back into the program while it waits for this function
    fire: times => {
      for (let i = 1n; i <= times; i++) api.call(kept.callback, kept.state, 10n * i, i)
      api.call(kept.mixed, 1.25, 2.5, 9n)
    },
  }
}
