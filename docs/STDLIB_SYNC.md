# `std.sync`

`sync.once()`, `sync.barrier(parties)`, and `sync.semaphore(permits)` create
atomic coordination primitives. `Once.call(action)` runs the winning action
once; `Barrier.wait()` releases all configured participants at each arrival
round; `Semaphore.acquire/release()` decrement and increment permits. These
helpers sleep on a futex while they wait. Because they can wait, `call`, `wait` and `acquire` are rejected inside
a `Locked`, `Mutex` or `RwLock` callback. `Once` assumes its
initializer completes normally; a panicking initializer leaves it in progress.

## `select` over several channels

`sync.select(receivers)` waits, without a limit, for the first item of any receiver in a `List<Receiver<T>>` and
returns `Some((index, value))`; lower indices are polled first, so a busy one can starve the others. It returns `None`
once every channel is closed and drained. `sync.select_timeout(receivers, ms)` also returns `None` when the time passes.
All receivers carry the same `T` (wrap different messages in an enum). The wait spins a few rounds and then sleeps,
from 1 us doubling up to 1 ms, so an idle `select` does not occupy a core and may see a value up to about 1 ms late.
Like `recv`, neither may be called inside a `with` closure. See `tests/concurrency_select_many.yx`.

