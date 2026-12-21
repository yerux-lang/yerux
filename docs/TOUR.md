# A tour of Yerux

A quick, runnable walk through Yerux, from values to native interfaces. Each `yerux` block is compiled and run by
[`tests/doctests.sh`](../tests/doctests.sh); its adjacent output is checked exactly. For a chapter-by-chapter course,
continue with [The Yerux Book](book/README.md).

## 1. Values

```yerux
fn main() {
  let name = "Ada"
  var visits = 1
  visits = visits + 1
  print("{name}: {visits}")
}
```
```output
Ada: 2
```

## 2. Types and conversion

```yerux
fn main() {
  let whole: Int = 7
  let half = whole.to_float() / 2.0
  let initial: Char = 'Y'
  print(half)
  print(initial)
}
```
```output
3.5
Y
```

## 3. Functions

```yerux
fn greet(name: view String) -> String {
  return "Hello, {name}!"
}
fn main() { print(greet("Yerux")) }
```
```output
Hello, Yerux!
```

## 4. Branches and loops

```yerux
fn main() {
  var total = 0
  for n in 1..5 {
    if n % 2 == 0 { total = total + n }
  }
  print(total)
}
```
```output
6
```

## 5. Structs

```yerux
struct Point { x: Int, y: Int }
fn main() {
  let p = Point { x: 3, y: 4 }
  print(p.x + p.y)
}
```
```output
7
```

## 6. Enums

```yerux
enum Shape { Circle(Int), Square(Int) }
fn area_twice(shape: view Shape) -> Int {
  match shape {
    Circle(r) => { return 2 * r * r }
    Square(side) => { return 2 * side * side }
  }
}
fn main() { print(area_twice(Shape.Square(5))) }
```
```output
50
```

## 7. `match` with `Option`

```yerux
fn main() {
  let value = Option.Some(8)
  match value {
    Some(n) => { print(n) }
    None => { print(0) }
  }
}
```
```output
8
```

## 8. Strings

```yerux
fn main() {
  var text = String.from("hello")
  text.push_str(" world")
  print(text.to_upper())
}
```
```output
HELLO WORLD
```

## 9. Lists

```yerux
fn main() {
  var values = List<Int>.new()
  values.push(4)
  values.push(2)
  values.sort()
  print(values.get(0))
  print(values.len())
}
```
```output
2
2
```

## 10. Ownership and `move`

A value has one owner. Passing it with `move` transfers ownership to the function.

```yerux
fn consume(s: String) { print(s) }
fn main() {
  let message = String.from("owned once")
  consume(move message)
}
```
```output
owned once
```

## 11. Borrows

`view` lets a function read a value without taking it; `mut` permits changes through that borrow.

```yerux
fn append_mark(s: mut String) { s.push_char('!') }
fn size(s: view String) -> Int { return s.len() }
fn main() {
  var s = String.from("hi")
  append_mark(s)
  print(size(s))
  print(s)
}
```
```output
3
hi!
```

## 12. Traits

```yerux
trait Described { fn describe(view self) -> String }
struct Badge { label: String }
impl Described for Badge {
  fn describe(view self) -> String { return "badge: {self.label}" }
}
fn main() {
  let b = Badge { label: String.from("gold") }
  print(b.describe())
}
```
```output
badge: gold
```

## 13. Generics

```yerux
fn first<T: Copy>(items: view List<T>) -> T { return items.get(0) }
fn main() {
  var values = List<Int>.new()
  values.push(8)
  print(first(values))
}
```
```output
8
```

## 14. `Result`

```yerux
fn main() {
  let result: Result<Int, String> = Result.Err(String.from("offline"))
  match result {
    Ok(code) => { print(code) }
    Err(message) => { print(message) }
  }
}
```
```output
offline
```

## 15. Propagating errors with `?`

```yerux
fn twice(n: Int) -> Result<Int, String> { return Result.Ok(n * 2) }
fn run() -> Result<Int, String> {
  let n = twice(6)?
  return Result.Ok(n + 1)
}
fn main() { print(run().unwrap()) }
```
```output
13
```

## 16. Closures

```yerux
fn main() {
  let add = |a: Int, b: Int| -> Int { return a + b }
  print(add(2, 3))
}
```
```output
5
```

## 17. Iteration

```yerux
fn main() {
  var total = 0
  for n in 1..4 { total = total + n }
  print(total)
}
```
```output
6
```

## 18. Formatting

```yerux
import std.fmt
fn main() {
  print(fmt.group(1234567, ","))
  print(fmt.fixed(3.14159, 2))
}
```
```output
1,234,567
3.14
```

## 19. Concurrency

Tasks are scoped and joined before their local data can go away.

```yerux
fn main() {
  scope {
    let task = spawn move || 6 * 7
    print(task.join().unwrap())
  }
}
```
```output
42
```

## 20. Foreign functions

FFI calls are explicit and live inside `unsafe`; this example uses the native library's `abs`.

```yerux
extern "C" {
  fn abs(x: Int32) -> Int32
}
fn main() {
  unsafe { print(abs(-19)) }
}
```
```output
19
```
