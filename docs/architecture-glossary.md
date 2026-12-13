# Architecture glossary

The terms wrappa's architecture docs use beyond the [glossary](glossary.md),
which this extends: every term there means the same here. A doc links a term
here where it first uses it, as it links the glossary's: the architecture
docs (the syntax, the plan's schema, the implementation notes, the
documentation tooling), and any other page using one of these terms.

| Term | Area | Means |
| --- | --- | --- |
| [Node](#node) | parsing | A part of a `.wap` file matched to the one shape, before it's known which instruction it uses |

### Node

A part of a `.wap` file matched to the one shape, `keyword item* [=
expression] [AS name] [body]`, with its body if it has one, before it's known
which [instruction](glossary.md#instruction) it uses, or whether it's a valid
[statement](glossary.md#statement) where it's written. For a correct file,
the nodes and the statements are the same; a node is what the parser and
`fmt` work on, which need no meaning, and what `lint` reports when it isn't a
valid statement (`unknown-instruction`, `wrong-context`)
([wrapp/syntax.md](wrapp/syntax.md#lines)).
