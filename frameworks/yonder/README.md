# yonder

Widgets and layout in [Yerux](https://github.com/yerux-lang/yerux), in the spirit of Flutter, without a window:
you build a tree of widgets from your state, feed it taps and text, and get a frame as text or SVG.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/yerux-lang/yerux/main/install.sh | sh
```

Then depend on this repository from your `yerux.toml`:

```toml
[dependencies]
yonder = { path = "../yonder" }
```

## Five minutes

```yerux
import yonder as ui
import yonder.painting

struct Counter { count: Int }

fn initial() -> Counter { return Counter { count: 0 } }

impl ui.StatefulWidget for Counter {
  fn build(view self, nav: view ui.Navigator) -> ui.Widget {
    let theme = ui.material()
    var children = List<ui.Widget>.new()
    children.push(ui.text("Count: {self.count}"))
    children.push(ui.elevated_button(theme, "+1", "add"))
    return ui.column(move children, 1)
  }

  fn set_state(mut self, event: view ui.Event, nav: mut ui.Navigator) {
    if event.action.eq("add") { self.count = self.count + 1 }
  }
}

fn main() {
  var state = initial()
  var nav = ui.navigator("home")
  var frame = ui.tree(state.build(nav), 20, 3)
  let tapped = ui.press(state, nav, frame, "add")
  print(painting.ascii(painting.display(frame.render)))
}
```

It prints the frame, one character a cell. From here: keep what the application knows in the struct, build the
scene from it in `build`, and change it in `set_state`, which gets the `action` of what was tapped or typed in.
`ui.press` taps a button by its action; a window host would call `pointer_down` and `pointer_up` with
coordinates instead.

For movement, keep a `motion.Scheduler` in the state, start an animation (`start("load", 0, 100, 10,
motion.Curve.EaseInOut)`), return `self.motion.tick()` from `tick`, read `value("load", 0)` in `build`, and call
`ui.frame(state, nav, tree)` as often as you want a step.

## Examples

| Directory | What it shows |
| --- | --- |
| [examples/hola](examples/hola/) | one screen, one button |
| [examples/lista](examples/lista/) | two screens, reusable components, a form, a scrolling list |
| [examples/galeria](examples/galeria/) | counter, to-dos, form, navigation, animation, palettes, SVG |

## Reference

| `yonder` | |
| --- | --- |
| `text`, `colored_text`, `elevated_button`, `text_field` | leaves; the last two carry an `action` |
| `row`, `column`, `flex`, `stack`, `list_view(children, offset)` | many children |
| `padding`, `align`, `sized_box`, `expanded`, `container` | one child |
| `app_bar`, `scaffold`, `progress(theme, width, percent)` | composed |
| `keyed(key, widget)` | identity (and focus) kept across rebuilds |
| `material()`, `Theme`, `Ink` | the roles widgets are painted with |
| `StatelessWidget.build`, `StatefulWidget.build/set_state/tick` | your widgets |
| `navigator(home)`; `register`, `push`, `pop`, `current` | named routes on a stack |
| `tree(widget, width, height)`; `rebuild`, `pointer_down/up/cancel`, `edit`, `locate` | the mounted scene |
| `press`, `tap`, `edit`, `dispatch`, `frame` | input and ticks, applied to your state |

| module | |
| --- | --- |
| `yonder.motion` | `scheduler()`; `start`, `repeat`, `stop`, `tick`, `value`, `running`; `Curve.Linear/EaseIn/EaseOut/EaseInOut` |
| `yonder.painting` | `display(tree.render)`, `ascii`, `svg`, `svg_with(frame, palette)`, `light()`, `dark()` |

## How layout works

Constraints go down and sizes come up, in whole cells. A cell is 8 x 16 pixels in SVG. `Expanded` children share
what the others leave. `ListView` clips painting and input to its viewport.

## Limits

No window, IME or text cursor. One cell per character: no wrapping or text shaping. Time is whatever your ticks
are.

## License

MIT or Apache-2.0, at your choice.
