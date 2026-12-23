# wrappa lsp

```text
wrappa lsp [--syntax-only]
```

A language server for [Wrapp](../glossary.md#wrapp): it speaks the Language
Server Protocol on its standard input and output, for a code editor to
start ([language-support.md § "The language server"](../language-support.md#the-language-server)).
It colours a `.wap` file (semantic tokens), shows its problems (diagnostics)
and formats it, and runs until the editor tells it to exit.

| Option | Meaning |
| --- | --- |
| `--syntax-only` | Colours and the syntax's problems only: no full check and no formatting, which may read modules and ask code instructions' programs, so nothing a `.wap` file names is run ([language-support.md § "In a folder not trusted"](../language-support.md#in-a-folder-not-trusted)) |

It exits 0 when the editor sends `exit` after `shutdown`, and 1 when its
input ends, or `exit` comes, without one.
