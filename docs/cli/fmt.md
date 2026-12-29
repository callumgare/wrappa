# wrappa fmt

```text
wrappa fmt <file or folder>… [--check] [--allow-path <path>]…
```

Writes `.wap` files in the one style, in place, a folder searched, with the
folders inside it, for files ending in `.wap` (a
module's, [modules/overview.md](../modules/overview.md)), hidden files and
folders, and what's inside a package such as an `.app`, left out. A file that doesn't parse isn't formatted: its problems are
printed as `lint` prints them, and fmt fails (1) once it has done the other
files. A line it can't place is printed as a `note:`, which doesn't fail it.

| Option | Meaning |
| --- | --- |
| `--check` | Changes nothing, names each file that isn't formatted (a line each, on standard output), and fails if any isn't |
| `--allow-path <path>` | A folder or file `fmt` may read to find a signature: a code instruction's program, or a module a file uses. One beside the file needs allowing too, unless it's pinned with `--checksum`. Without it, the lines that use it keep their spacing, with a `note:`. As for [`plan`](plan.md). Repeatable. |

## The style

`wrappa fmt` writes `.wap` files in one style, in place, and `wrappa fmt --check`
fails on one that isn't:

- instructions in upper case, their [keyword](../glossary.md#keyword) alone (`ELSE IF` as two words),
  and a signature's connecting words with them (`FROM`, `IN`, `MATCHES`,
  `VAR CHANGE`),
  a custom one's included where it's used. Its name is in lower case where
  `REGISTER INSTRUCTION` defines it. `AS`, an `ON`'s `THEN` and the operators
  (`AND`, `OR`, `NOT`, `IN`, `HAS`) are in upper case too, inside a `${…}`
  as anywhere, and `true`, `false` and `null` are as JSON writes them
  ([wrapp/syntax.md § "Case"](../wrapp/syntax.md#case)). So an `as`
  ending a `RUN --detach`'s raw command is written `AS`, showing what wrappa reads:
  `RUN --detach say Save as draft` becomes `RUN --detach say Save AS draft`
  ([wrapp/syntax.md § "A raw command"](../wrapp/syntax.md#a-raw-command)).
  An expression is wherever one is written: after `=`, the rest of an `IF`'s
  line, a `${…}` (in a raw command too) and an option's bracketed value. A
  word that isn't one keeps its case (`--name=True` may be text), and so do
  quoted text, an object's key (`{in: 1}`) and a name (`const.in`). A
  watcher's keyword is an instruction's, so it's upper case too, with the
  connecting words of wrappa's own watchables (`ON LOG … MATCHES …`);
- two spaces of indent for each block's body (`STAGE`, `REGISTER`,
  `SIGNAL`, `IF`, `ELSE`, `FOR`, `WHILE`, `REPEAT`, `TRY`, `LAYER-HINT`,
  `LAUNCH`, `ON`), whether a line opens one being read from its signature
  ([wrapp/syntax.md § "What a signature tells the parser"](../wrapp/syntax.md#what-a-signature-tells-the-parser)).
  Where a code instruction's program gave none, `fmt` keeps the file's
  indentation for it, and says so. Such a line (a module's instruction too,
  until modules are read) keeps its spacing as well, as its words may be a
  raw command, and only its keyword is written in upper case;
- an `ON … THEN` kept on one line, and an `ON` with a block kept as a block:
  `fmt` doesn't turn either into the other;
- every stage above the top level's `FROM`, or, with none, above the first
  top-level step, in the order they were written, so the top-level steps
  come last. Everything else at the top level
  keeps its order. As where a stage is written never changes what it does,
  this never changes what anything reads
  ([The top level](../wrapp/blocks-and-scope.md#the-top-level)). A step
  here is a statement that runs a process or changes the tree
  (`ADD`, `RUN`, `EDIT`, `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`), one of a custom or
  module's instruction, which may, or an `IF`, `FOR` or `LAYER-HINT` holding one.
  The comment lines leading into the step or `FROM` (with no blank line
  between) stay with it, the stages going above them;
- a `RUN`'s `--detach` first of the options on its line, as it says what the
  `RUN` is (`RUN --timeout=1h --detach …` becomes `RUN --detach --timeout=1h …`);
- a line continued with `\` indented four spaces past its statement, and
  a comment line between its continued lines with them. A line continuing an
  expression whose bracket is open keeps the indent it had past the line it
  continues (a tab counting as two spaces);
- a `RUN`'s [command written as a block](../wrapp/syntax.md#a-command-as-a-block)
  moved to its body's indent as a whole: a command's own lines keep their
  indentation within it, and are otherwise left as written;
- one space between a line's words, and within an expression outside
  quoted text. Spacing is kept as written within a raw command, which is
  the shell's (except the blanks ending it, which the shell never gets),
  within a `${…}`, and within an option's bracketed value. There's one
  space before a comment after a line too;
- one blank line between stages, before the comments that lead into a
  `STAGE` and after its `END`, never two blank lines in a row, and none at
  the start or end of the file or of a body. The file ends with one line
  break, and each line with `\n`;
- comments kept where they are, with their text unchanged, and a comment
  after a statement kept the distance from it it had. A comment line is
  indented as the lines of the body it's in are, and the comment lines
  leading into a `STAGE` (with no blank line between) move with it.
