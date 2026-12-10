# Flutter-like for Yerux

A headless Flutter-inspired UI core in Yerux. An application builds a widget tree from its current state. The framework reconciles element identities, lays out boxes, and paints a display list. The same list can be rendered as SVG or as a fixed-cell ASCII frame.

## Run the gallery

From `frameworks/flutter-like/examples/gallery`:

```sh
yerux run --locked
yerux run src/main.yx -- counter
yerux run src/main.yx -- todos svg > /tmp/yerux-todos.svg
yerux run src/main.yx -- form
yerux test --locked
yerux test --native
```

The gallery drives the same input API as a host adapter. The counter receives two taps. The to-do page receives text edits and submissions, then marks the first task complete. The form validates edits on submission. The default command prints all three final frames. SVG and ASCII frames for those interactions are checked into [golden/](examples/gallery/golden/).

## Build your own scene

Declare a path dependency named `flutter`. Import `flutter` for widgets and `flutter.painting` for output.

1. Return a widget from `StatelessWidget.build(view self)`, or compose the constructors directly. Pass owned children to `row`, `column`, `stack` and `list_view`. Widget descriptions are values. Use constructors and modifiers like `keyed` to produce a new description when configuration changes.
2. Keep application data in a struct implementing `StatefulWidget`. Its `build` receives a read-only view of that data and the current `Navigator`. Its `set_state` receives an event with a kind, action name and value. `dispatch` applies the change and rebuilds the scene. See [GalleryState](examples/gallery/src/gallery.yx).
3. Mount the result with `tree(widget, width, height)`. Rebuilding preserves an element's identity when its kind and key match. Use unique keys among siblings to preserve a focused field as children move. Unkeyed siblings match by index and kind. Changing kind or parent mounts a fresh element.
4. Feed pointer down, up and cancel to the tree, or call `tap` to dispatch a complete tap. Hit testing checks the last-painted child first and excludes clipped areas. A field tap gives that element focus. Feed the focused field its complete text via `edit`; set the last argument to true for submission. Hosts with separate down and up events can pass the result of `pointer_up` to `dispatch`.
5. Give `painting.display(tree.render)` to `painting.svg` or `painting.ascii`. The display list contains clipped fills and glyph runs in paint order. A host can also consume those commands directly.

## Layout and Material widgets

| Widget | Layout |
| --- | --- |
| Row, Column, Flex | Non-flex children supply their natural main-axis size first. Expanded children split the remaining span into tight constraints by weight. Gaps count against available space. |
| Stack | Children receive loose constraints and paint in insertion order from the same origin. |
| Padding, Align | Padding subtracts the inset before laying out its child and adds it back to the returned size. Align positions a loosely laid-out child in the available box. |
| SizedBox, Expanded, Container | SizedBox requests tight dimensions within the incoming constraints. Expanded consumes its allotted share of a flex. Container paints its fill around its child's box. |
| Scaffold, AppBar | Scaffold paints the theme surface. AppBar fills the width and the body receives the height that remains. |
| Text, ElevatedButton, TextField | Text occupies one cell per Unicode scalar. Button and field include horizontal padding and carry action names. |
| ListView | Children lay out vertically. A caller-supplied offset scrolls the content and the viewport clips painting and input. |

Constraints and sizes use bounded, integer cells. SVG maps a cell to 8 × 16 pixels. ASCII marks the viewport edges with pipes and displays non-ASCII glyphs as `?`. Wrapping and text shaping, platform window adapters, text cursors/IME, timed animations and Flutter's wider Material API are outside this version. Routes are registered names on a push/pop stack. The caller owns application state across route changes, and the element tree tracks identity and input focus.
