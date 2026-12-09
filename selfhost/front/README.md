# selfhost/front

The model of the tree every later stage reads.

| Module | Does |
|---|---|
| `ast.yx` | the flat tree: a node, its `end`, accessors (`child`, `name_at`), reader of the linked AST text |
| `locals.yx` | source-order identity of each binding, closure captures |

Dependencies: `ast` imports nothing of the project; `locals` imports `ast`. The stages `lexer`, `parser`, `resolve`
come before these in the pipeline and live in `selfhost/`.
