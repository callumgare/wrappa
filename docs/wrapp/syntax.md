# Syntax

How a `.wap` file is written: the one shape every line has, how a line is
split into words, how a name is given and a value read, case, the rules for
names and paths, and how the syntax may change. What each instruction means
is in [instructions.md](instructions.md); what a value can be, in
[types.md](types.md); what an expression can do, in
[value-expressions.md](value-expressions.md).

```wrapp
# A comment, on a line of its own
INPUT disc --kind=host-relative-path
VAR renderer --one-of=metal,opengl = "metal"     # options before the =
CONST window = {width: 800, height: 600}
USE wine                                            # for wine::macfixes-11.23-build4, and its command runner

STAGE game FROM wine::macfixes-11.23-build4
  WINE::PREFIX --create
  ADD ${input.disc} Resources/game/
  RUN --detach wineserver --foreground --persistent AS wineserver
  RUN wine C:\setup\setup.exe /s \
      /dir="C:\Games\OpenTTD"
  STOP wineserver
END
```

## Lines

A `.wap` file is read as [statements](../glossary.md#statement), all in one
shape, whatever their keyword:

```text
statement := keyword item* [ "=" expression ] [ "AS" name ] [ body ]
item      := option | word
body      := NEWLINE statement* closing | "THEN" statement
closing   := "END", or a closing line the signature names (ELSE, ELSE IF, UNTIL)
```

- **The parser knows nothing about any instruction except what its
  [signature](../glossary.md#signature) tells it**
  ([What a signature tells the parser](#what-a-signature-tells-the-parser)).
  Which instruction a statement uses, and whether its
  [body context](../glossary.md#body-context) takes it, isn't the syntax's to say: one
  that names no instruction is `unknown-instruction`, and one out of place
  `wrong-context` ([blocks-and-scope.md](blocks-and-scope.md)).
- **`=`, `AS` and an `ON`'s `THEN` are the only infix words the grammar
  reserves.** Every other connecting word stays where it reads naturally (`FROM`, `MATCHES`,
  `DIRECTLY`, `VAR CHANGE`, `MANUAL TRIGGER`), as a word the signature
  expects, as Docker's `HEALTHCHECK CMD` is: `STAGE game FROM base`,
  `ON LOG "setup.log" MATCHES "(\d+)%"`.
- **One statement a line**, with its continuations
  ([Words and quoting](#words-and-quoting)). A body's statements follow on the
  lines after it, up to its closing line, except an `ON`'s one statement after
  [`THEN`](#then-a-body-of-one-statement).
- **`END` closes the innermost open body**, unless its signature names
  another closing word: `UNTIL <condition>` closes a `REPEAT`. `ELSE IF` and
  `ELSE` close the branch before them and open the next, in the same `IF`. A
  closing word, with what follows it on its line, belongs to the statement
  that opened the body, and isn't a statement of its own. A body left open at
  the end of a file is an error, naming the statement that opened it.

### Places in a file

A [place](../glossary.md#place) in a `.wap` file is a line and a column,
both counted from 1, as `app.wap:3:14`. Every place wrappa reports or
reads is given this way: a problem's, a plan statement's `at`, a
highlight span's, an event's.

```text
ADD "café" Resources/   # the `R` of Resources is column 12: é is one scalar here
```

- **A line is a physical line.** Lines are split at each line feed, and
  a carriage return ending one isn't part of it.
- **A column counts Unicode scalar values (code points), not bytes,
  UTF-16 code units or characters as a person sees them.** An emoji is one
  column; an `é` written as `e` and a combining accent is two. Unicode
  changes how scalars group into characters from version to version, but
  never what a scalar is, so a column read from a plan or an event means
  the same thing everywhere. It's what Python's `str` and JavaScript's
  `[...text]` index, and LSP's `utf-32` position encoding.
- **A combining mark is never a blank or a delimiter.** After a quote, a
  `$`, a bracket or `=`, it's read as the character it is, so it stays part
  of the word it follows; after a blank, it starts a word.

### What a signature tells the parser

A keyword's signature decides seven things about how a line is read:

- **Whether the line opens a body, in each body context it's used in.** `ON` has
  one in a stage or a launch, and none as a `SIGNAL`'s watcher.
- **Which form a line with two is**, from the line's shape: `SIGNAL <name>`
  opens a body and `SIGNAL <name> ON …` doesn't; nor does `LAUNCH <program>`,
  where `LAUNCH` alone does; nor `REGISTER … <path>`.
- **What the rest of the line is after the keyword's words**:
  - **words**, the usual;
  - **an expression**: the conditions of `IF`, `ELSE IF`, `WHILE` and
    `UNTIL`, and a `FOR`'s list, so `IF "a" IN {a: 1}` parses, and a bracket
    may continue onto the next line ([After `=`](#after-)); or
  - **raw**: a `RUN`'s command, handed on as written
    ([A raw command](#a-raw-command)).
- **Its closing lines other than `END`**: `ELSE` and `ELSE IF` for `IF`,
  `UNTIL` for `REPEAT`.
- **Whether a `THEN` on the line gives it a body of one statement**: an
  `ON`'s does, wherever it has a body
  ([below](#then-a-body-of-one-statement)).
- **Whether a line with no command opens a block that is one**, as a `RUN`'s
  does ([A command as a block](#a-command-as-a-block)).
- **Whether a last word `WITH` opens a block**, as it does for an instruction
  the language doesn't have itself
  ([below](#with-whats-attached-to-a-statement)).

> **Not yet supported:** a code instruction with a body or a raw command. Its
> use is one line of words
> ([extensions/protocol/actions.md § "Signatures"](../extensions/protocol/actions.md#signatures)).

### `THEN`: a body of one statement

An [`ON`](instructions/on.md) whose body is one statement can be written on
one line, with `THEN` before the statement and no `END`:

```wrapp
SIGNAL mounted ON MANUAL TRIGGER
ON VAR CHANGE phase THEN TRIGGER mounted
```

It means the same as the block:

```wrapp
ON VAR CHANGE phase
  TRIGGER mounted
END
```

- **`THEN` is a word of its own, in any case, outside quotes and brackets.**
  Quoted, it's an ordinary word: `ON LOG setup.log CONTAINS "then"`.
- **What follows it, to the end of the line, is one statement**, read as it
  is on a line of its own: its options, a raw command, an `AS`, a comment
  and a `\` continuing it included. A `\` before or after the `THEN`
  continues the line too.
- **The statement can't open a block**, as the `END` below would be read as
  the `ON`'s: an `IF` or a `FOR` needs the `ON`'s block form. An `ON` that
  has a `THEN` of its own opens none, so the syntax takes one there, and it's
  `wrong-context` as an `ON` in any `ON`'s body is.
- **`THEN` is only an `ON`'s.** Anywhere else it's an ordinary word, a
  `SIGNAL`'s `ON` included, which has no body.

Where a signature can't be had (a code instruction's program that's missing,
or built for another Mac), `wrappa fmt` falls back to the indentation and
says so, and `wrappa lint` reports the statements that use it as unchecked rather than wrong
([cli/fmt.md](../cli/fmt.md), [cli/lint.md](../cli/lint.md)).

## Words and quoting

```text
word    := piece+                 (pieces touch: no space between them)
piece   := bare | quoted | value
bare    := ( any character but space, tab, newline, `"` or `$` | "$$" )+
quoted  := `"` ( any character but `"` or `$` | `""` | "$$" | value )* `"`
value   := "${" expression "}"    (the expression runs to its matching `}`,
                                   so its own quotes don't end a quoted word)
```

- **Words are split on spaces and tabs.** Double quotes make one word of
  what's between them, and `""` inside them is a quote. Quotes may start or
  end inside a word, joining what's around them, as a shell's do:
  `files="a b;*.hs"` is the one word `files=a b;*.hs`.
- **`#` starts a comment** at the start of a word, outside quotes, to the
  end of the line; a `#` inside a word is ordinary. A comment may follow a
  statement on its line, except a raw command's
  ([A raw command](#a-raw-command)), where only a line of its own is a
  comment.
- **A line whose last word, outside quotes, is a lone `\`** (a `\` with a
  space or tab before it) continues on the next. A comment line between
  continued lines is skipped, as in a Dockerfile, and a `\` followed by a
  comment doesn't continue the line. That's the only place `\`
  is special to the `.wap` file (in a raw command, the shell reads it:
  [A raw command](#a-raw-command)), so Windows paths and registry keys are written as they are
  (`HKCU\Software\Wine`), even at a line's end: `ADD setup.exe
  C:\Games\OpenTTD\` ends there. `wrappa lint` warns about a line ending in a
  `\` that's part of a word, in case a continuation was meant.
- **`${…}` reads a value** into a word, on one line
  ([Handles and values](#handles-and-values)): `${const.install-dir}`,
  `"${var.attempt} of 3"`. A word that's exactly one `${…}` keeps its
  value's kind; one with `${…}` and anything else in it is text; and one
  with no `${…}`, given to a slot whose kind isn't text, is read as JSON
  ([Options](#options), [types.md](types.md#a-value-in-a-word)).
- **`$$` is a `$`.**
- **A `$` followed by anything but `{` or `$` is an error**, outside a raw
  command, which is the shell's. It's almost always `${…}` meant, and the
  message suggests `${…}` or `$$`.
- **`=` alone is the grammar's** ([After `=`](#after-)); inside a word it's
  ordinary: `--registry="HKCU\Software\Game\Volume=dword:00000005"`.

### Options

```text
option  := "--" name [ "=" ( word | list | object ) ]
```

- **An option is `--name` or `--name=<value>`**, as a Dockerfile's flags
  are (`ADD --checksum=…`, `RUN --network=…`), its `--` written unquoted. Any
  other word is an argument, so `"--name"` quoted is the text `--name`.
- **`--name` alone is `true`**, for an option of kind `bool`, and leaving it
  out is its default, or `false` without one; `--name=<value>` gives one
  too, as in `--create=${param.create}` or `--name=false`
  ([types.md § "Booleans given bare"](types.md#booleans-given-bare)).
- **A value with no `${…}` in it is read by the slot's kind**. Given to a
  slot whose kind isn't text, it's read as JSON, as `--input`'s value is, and
  is an error if it doesn't parse as that kind. In a slot of kind `any`, it's
  the JSON value if it parses and text if it doesn't. So `--port=8123` is
  the number 8123 where a number is taken, and the text `8123` where text
  is. Quotes don't change it (`--port="8123"` is 8123 too), as they're only
  how a word is written, and the same holds for an argument: the slot
  decides ([types.md § "A value in a word"](types.md#a-value-in-a-word)).
- **An option's value starting with `[` or `{` is an expression running to
  its matching bracket**, by the same rule as after `=`:
  `--buttons=["Try Again", "Quit"]` is a list of two, and
  `--default={width: 800, height: 600}` an object.
- **Options may be written anywhere among a line's words, as long as
  they come**:
  - **before `=`**, as what follows it is an expression to the end of the
    line: `VAR foo --kind=object = {bar: 4}`;
  - **before a raw command**, or a `LAUNCH`'s program: the first word that
    isn't an option starts it, and everything after it is the command, or
    the program's arguments.

### After `=`

- **A value after `=` is an [expression](../glossary.md#expression)**, not
  words, running to the end of the line, or to an `AS <name>` or a comment
  ([value-expressions.md](value-expressions.md)). `${…}` isn't needed
  around it: `SET attempt = var.attempt + 1`.
- **`=` needs a space on each side**: the words of `VAR foo={bar: 4}`
  are `foo={bar:` and `4}`, none of them an `=` alone, so it has no value.
  `wrappa lint` explains it where a declaration's name has an `=` in it, and
  `wrappa fmt` doesn't guess.
- **Objects and lists extend JSON**, so JSON without escapes parses. A
  quoted text writes a quote as `""`, as a word does, and has no other
  escapes: `\` is an ordinary character, so `"C:\Games"` is that path, and
  `"line one\nline two"` holds a backslash and an `n`. JSON's escapes mean
  what JSON says only where a value is read as JSON, as `--input`'s is
  ([INPUT § "Its value"](instructions/input.md#its-value)). `wrappa lint` points at a
  `\"` in an expression, which JSON would read as a quote:

  ```text
  object := "{" [ entry ( "," entry )* [","] ] "}"
  entry  := ( name | quoted ) ":" expression
  list   := "[" [ expression ( "," expression )* [","] ] "]"
  ```

  A bare key is a key by where it is, so `{bar: var.x}` reads `var.x`
  into the key `bar`. A trailing comma is allowed.
- **An expression continues onto the next line while a bracket is open**,
  with no `\`:

  ```wrapp
  CONST patches = {
    taffy-sort: {url: "https://example.com/taffy.zip"},
    widescreen: {url: "https://example.com/wide.zip"},
  }
  ```

- **The same holds wherever a whole expression is expected**: the
  conditions of `IF`, `ELSE IF`, `WHILE` and `UNTIL`, and a `FOR`'s list
  (`IF platform.arch == "arm64"`, `FOR patch IN input.patches`). Inside a
  word, an expression is written in `${…}`:
  `--when=${var.phase != "done"}`. Writing `${…}` where it could be left
  out means the same.

### A raw command

A `RUN`'s command is the shell's, as in Docker: it's handed on
as written once `${…}` values are read into it and continued lines joined
([RUN](instructions/run.md)). A continued line is
joined to the one before it by one space, the `\` and the line's indent
taken out, and the command's trailing spaces are dropped.

- **A comment is only a line of its own**, as in a Dockerfile. A `#` later
  in the line is the shell's, which reads a word starting with `#` as a
  comment too, so `RUN make   # builds it` works as it reads, and
  `RUN echo '[Video] # set by wrappa' >> scummvm.ini` writes the whole text.
  So a `RUN --detach`'s `AS <name>` takes no comment after its command: the comment
  goes on the line above.
- **`$` is the `.wap` file's first.** `${…}` reads a `.wap` file value, so a
  shell variable in braces is written `$${HOME}`; `$HOME` and `$$` are left
  for the shell, `$$` becoming `$`. A lone `$` isn't an error here.
- **A `${…}` reaches the shell as exactly its value**, quoted for it,
  whatever the value holds: spaces, quotes, `$`, a backtick. wrappa follows
  the shell's quotes (`'…'`, `"…"` and `\`) to know how:
  - **outside quotes, it's one single-quoted word**, so
    `RUN cp -R ${input.disc}/Data Resources/game/`, given
    `/Volumes/Steel Sky CD`, hands the shell
    `cp -R '/Volumes/Steel Sky CD'/Data Resources/game/`: two arguments
    to `cp`, as written. A list is one quoted word for each item, so
    `RUN make ${const.flags}` passes each flag as an argument, and an empty
    list is no word at all. That's only for a `${…}` that's a word of its
    own: a list, empty or not, with anything else in its word
    (`--flags=${const.flags}`, `x${const.empty}y`) is an error, as nothing
    says how to write it;
  - **inside the shell's double quotes**, it's escaped for them (a `\`
    before each `"`, `$`, `` ` `` and `\`), so
    `"${store.saves}/scummvm.ini"` is one argument, as written;
  - **inside single quotes**, each `'` in it is written `'\''`, so it
    stays inside them.

  A list inside quotes, and an object anywhere, is an error, as nothing
  says how to write it. So is a `${…}` straight after a `\`
  (`RUN wine C:\Games\${const.exe}`), as the shell would read the `\` and
  the value's quoting together; quote the `\` instead
  (`'C:\Games\'${const.exe}`).

  A value may stand outside quotes, inside `'…'` or `"…"`, and inside a
  `$(…)`, which starts afresh outside quotes wherever it's written, so
  `"$(echo ${input.x})"` is quoted as outside quotes. Inside `$((…))` or
  `((…))` it must be a number, as the shell runs a `$(…)` in text there
  however it's quoted. Inside
  `$'…'`, `$"…"` or backticks, and in a shell comment (a word starting
  with `#`, outside quotes), it's an error, as nothing says how to quote
  it there, or a line break in it would end the comment. So it is inside the
  shell's own `$${…}`, straight after a `$$`, and after anything the shell
  may read in more than one way, such as a heredoc with a lone quote inside
  a `$(…)`: set a shell variable to the value first
  (`name=${input.name}`), and read that. A heredoc
  (`<<`) has lines of its own only in
  [a command written as a block](#a-command-as-a-block), so a value beside
  one on a command's one line is read as anywhere else on the line.

  A number, a boolean or `null` is written as JSON writes
  it, so `RUN echo ${error.exit-code}` prints `null` for a failure that
  isn't a command's. To have the shell read a value as shell syntax, which is rarely
  wanted, pass it through a variable the command sets
  (`RUN env FLAGS=${const.flags-text} sh -c 'make $$FLAGS'`).
- **Quotes in it reach the shell**, which removes them, as a shell's quotes
  always are.
- **So does `\`**, which the shell also removes, so `RUN wine C:\setup.exe`
  reaches Wine as `C:setup.exe`. A [command runner](../glossary.md#command-runner)
  that reads the command first can read it its own way (the wine module's
  does, so `RUN wine C:\setup.exe` works where `USE wine` is in scope);
  without one, quote the path: `RUN wine "C:\setup.exe"`.
- **Without `--detach`, a `RUN` takes no `AS`**, so the shell gets every word:
  `RUN say Save as draft` says all three.
- **A `RUN --detach`'s command ends at the line's last unquoted `AS <name>`**,
  and `AS` is case-insensitive ([Names and `AS`](#names-and-as)). So
  `RUN --detach say Save as draft` runs `say Save`, as a process named
  `draft`. To keep the word, quote it: `RUN --detach say Save "as" draft`
  always works, as the shell removes the quotes and the program gets the same
  three words.
  Quoting the phrase, `RUN --detach say "Save as draft"`, also stops `AS` ending
  the command, and often reads better, but the program then gets one
  argument instead of three, which is the same only to a program that joins
  its arguments, as `say` does.
- **`wrappa fmt` writes it `AS`**, which shows what wrappa reads
  (`RUN --detach say Save AS draft`), and **`wrappa lint` warns about a lower-case
  `as` ending a raw command**, which is only seen in a file `fmt` hasn't
  formatted, in case quotes were meant.

### A command as a block

A `RUN` with no command on its line takes the lines below it, to
its `END`, as its command:

```wrapp
RUN --network=default
  curl -O https://example.com/levels.zip
  unzip -q levels.zip -d Resources/levels
  rm levels.zip
END
```

- **Its options stay on its first line**, with a
  [`RUN --detach`](instructions/run.md#run---detach)'s `AS <name>`, and a comment may
  follow them. Anything else on the line is a command, so there's no block:
  `RUN \` continues onto the next line as ever.
- **Its lines are one command, run by one shell**, so a `cd` or a variable
  one line sets lasts to the last of them.
- **The first command that fails ends it**, with that command's exit code,
  as the shell's `set -e` does. So one that may fail is written
  `<command> || true`. As with `set -e`, a command an `if` or a `while`
  tests doesn't end it, nor does one before a `&&` or `||`
  (`cd games && make` goes on when there's no `games`), and in a pipeline
  only the last program's exit code counts.
- **It ends at a line that's only `END`**, in upper case, which a comment may
  follow. An `end` in lower case is the command's, as scripts in other
  languages have such lines. In a heredoc or a quote, a line that's only
  `END` ends the block too: indenting it doesn't help, so a script holding
  one goes in a file of its own.
- **The indentation every line shares is dropped**, so what's inside a
  heredoc or a quote starts where the command's own lines do. A line of only
  blanks is an empty line.
- **Each line is read as a raw command is**: `$`, and how a `${…}` is quoted,
  are the same, the shell's quotes followed from line to line. A lone `\`
  ending a line joins it to the next by one space.
- **A comment line between its commands is the shell's.** One above the first
  or below the last is the `.wap` file's.
- **A `${…}` in a heredoc is an error** (`value-in-unsupported-quoting`), as
  a heredoc has no quoting to keep it apart from its text. Set a variable to
  it above the heredoc, or write the text with `printf`.
- **A command runner is asked about the whole of it**, as about any command.
  So a command only a runner can run, such as `wine …`, goes in a `RUN` of
  its own: a line after the first that a runner would take is an error
  (`runner-on-later-line`), unless a runner runs the whole block itself.
- **The program its first line starts is allowed**, and another is allowed
  with `--uses` ([RUN](instructions/run.md)).

### `WITH`: what's attached to a statement

A `RUN`'s block can have a second part, after a line that's only
`WITH`: what's attached to the statement while its process is alive.

```wrapp
RUN --timeout=2h
  ./install-data.sh
WITH
  MOUNT bind --source=answers.txt --target=answers.txt
  ON OUTPUT MATCHES "Copying (?<done>\d+) of (?<total>\d+)"
    TRIGGER progress --done=${event.done} --total=${event.total}
  END
  ON OUTPUT CONTAINS "Installation complete" THEN STOP
  ON QUIET --for=10m THEN FAIL "The installer stopped making progress"
END

RUN --detach AS server
  ./serve.sh
WITH
  ON OUTPUT CONTAINS "Listening" THEN READY
END
```

| In a `WITH` | Does |
| --- | --- |
| [`ON`](instructions/on.md) | Hears the process's own events, and any other `ON`'s ([variables-and-signals.md § "Events of a statement's own"](variables-and-signals.md#events-of-a-statements-own)). |
| [`MOUNT`](instructions/mount.md), for a `RUN` | Puts a mount in the app before the command starts, and removes it after it ends (a `RUN --detach`'s, after its `STOP`, its `WAIT` or its stage's end). |

An `ON`'s body in a `WITH` can give its own statement three commands:

| Command | Does |
| --- | --- |
| [`STOP`](instructions/stop.md) | Ends the process, and the statement succeeds. |
| [`FAIL`](instructions/fail.md) | Ends the process, and the statement fails. |
| [`READY`](instructions/ready.md), for a `RUN --detach` | Lets what follows it go on. |

- **The command is always a block.** A command written on the statement's
  line has no `WITH`: to give it one, move it to a line of its own.
- **It's a line that's only `WITH`**, in upper case, which a comment may
  follow, as the block's `END` is. A `with` in lower case is the command's.
  In a heredoc or a quote, a line that's only `WITH` ends the command too.
- **Its `ON`s last as long as the process**: they're armed before it runs
  anything, and hear nothing once it has ended.
- **Its mounts last as long as the statement.** In a build, a `RUN`'s are gone
  before the next statement, and a `RUN --detach`'s once its `STOP`, its `WAIT`
  or its stage's end has seen to it.
- **A process a command runner runs has a `WITH` too**
  ([processes-and-mounts.md § "Command runners"](processes-and-mounts.md#command-runners)),
  except a command a block runner takes, whose process wrappa can't tell
  ([`not-one-process-step`](../check-ids.md#not-one-process-step)).
- **A name can't be declared in one**: a `MOUNT` in it takes no `AS`, as
  nothing unmounts it by name.
- **The statements a registered handler answers with take no `ON` in a
  `WITH`**, as they're part of the statement the handler works for. That
  statement can have one.

A [code instruction's](../extensions/executable-handlers.md#code-instructions)
use has no command, so its `WITH` ends its line, and only `END` follows:

```wrapp
INSTALL-FONTS --fonts=["arial"] Resources/fonts/ WITH
  ON INSTALLED THEN TRIGGER progress --done=${event.count}
END
```

- **It's the line's last word, in upper case and unquoted**, after any
  `AS <name>`. To give an instruction the word itself last, quote it
  (`"WITH"`).
- **It holds `ON`s**: the instruction's own events, and any other `ON`
  ([variables-and-signals.md § "A code instruction's events"](variables-and-signals.md#a-code-instructions-events)).
- **Only a code instruction's use takes one.** One of wrappa's own
  instructions, or a custom one written as a block, is an error with it
  (`unexpected-with`): give a `WITH` to the statements in the block that need
  it. So is the use a [`RETURN`](instructions/return.md) returns.

## Names and `AS`

Where a line's name goes depends on what it names:

- **A name that's the identity of what's defined comes first**:
  `STAGE <name>`, `STORE`, `LOCK`, `SIGNAL`, `INPUT`, `CONST`, `VAR`,
  `PARAM`, `FIELD`, `REGISTER INSTRUCTION`, `REGISTER PATH-SCHEME`,
  `REGISTER WATCHABLE`, `REGISTER KIND`.
- **A name that labels the result of something a line does comes after
  `AS`**, as in Docker's `FROM … AS`: `RUN --detach … AS <name>`,
  `MOUNT … AS <name>`, `USE … AS <name>`, and a custom
  instruction that returns a [handle](../glossary.md#handle)
  (`SERVER --port=8123 AS api`).
- **The test**: could the line make sense with no name at all? If so, its
  name comes after `AS`. So `AS` is optional on `RUN --detach` and `MOUNT`: an
  unnamed process or mount lasts until its stage's end
  ([processes-and-mounts.md](processes-and-mounts.md)). A stage is only ever
  built by being named, so `STAGE <name>` keeps its name first.
- **`AS` is read as `AS` only unquoted, and followed by one name that ends
  the line** (before a comment): letters, digits, `-`, `_`, `.` and `::`,
  unquoted. Anywhere else it's an ordinary word, and a
  literal "as" in that place is quoted.
- **`AS` is case-insensitive**, as every keyword is ([Case](#case)), so a
  lower-case `as` can end a `RUN --detach`'s command
  ([A raw command](#a-raw-command)). `wrappa fmt` writes it `AS`.

## Handles and values

The slot decides how a word is read, never the word:

| A slot that takes… | Is written | Such as |
| --- | --- | --- |
| a [handle](../glossary.md#handle): a variable, signal, process, store, lock, stage or mount | its name, bare | `SET mode`, `STOP wineserver`, `FROM base`, `TRIGGER copying`, `ON SIGNAL copying`, `ON VAR CHANGE renderer` |
| a value | words, with `${…}` reading a value into them | `ADD ${input.disc} Resources/game/`, `--title="${var.players} online"` |
| an expression | the expression, `${…}` optional | `IF platform.arch == "arm64"`, `SET n = var.total` |

- **A handle's fields are values**, read with `${…}`:
  `${process.wineserver.output}`, `${store.saves}`.
- **A handle can't be a value**: it isn't stored in a variable or written in a
  `CONST` ([types.md](types.md)).
- **A `PARAM` of a handle's kind is a handle in its body, under its name**:
  written bare in a handle slot (`ON PROCESS installer --end`), its fields read as
  `${param.installer.output}`.
- **Where a name and text could both be meant, there are two options**: a
  process filter is a started process's name, bare (`ON PROCESS wineserver
  --end`), or any process on the Mac by name with `--named=`
  (`ON PROCESS --named="Steam" --start`).
- **`ON` is always followed by a keyword** (`ON SIGNAL`, `ON VAR CHANGE`,
  `ON CONDITION`, `ON LOG`, `ON MANUAL TRIGGER`), so what it listens to is
  never told apart by a word's case.

## Case

- **Keywords are case-insensitive, and written in upper case by
  convention**, as in Docker: `stage` and `run` are `STAGE` and `RUN`. So
  are `END`, a signature's connecting words (`from`, `matches`) and `AS`:
  `USE ./wine.wap as wine` is `USE ./wine.wap AS wine`, as Docker's
  `FROM base as builder` is.
- **A `.wap` file's own instructions are too**, though by convention
  `REGISTER INSTRUCTION` names one in lower case, and it's used in upper
  case ([REGISTER INSTRUCTION](instructions/register.md#register-instruction)).
- **Operators are case-insensitive, upper case by convention**: `AND`,
  `OR`, `NOT`, `IN`, `HAS`. `==` compares, and `=` only assigns
  ([value-expressions.md](value-expressions.md)).
- **`true`, `false` and `null` are values, not operators**, and are written
  as JSON writes them. They're read in any case (`True`), as keywords are,
  and `wrappa fmt` writes them in lower case.

## Names' rules

- **Stage names follow Docker's rule for stage names**: they're
  case-insensitive (`FROM Prefix` finds `STAGE prefix`), and start with an
  ASCII letter followed by ASCII letters, digits, `-`, `_` and `.`. One written all in
  upper case is warned about, to keep names and instructions apart; a
  plan names it as its `STAGE` writes it.
- **An instruction's name** is an ASCII letter followed by ASCII letters,
  digits and `-`, as the core's are (`LAYER-HINT`), and case-insensitive
  ([REGISTER INSTRUCTION](instructions/register.md#register-instruction)).
- **A module's name follows the rule for stage names**, and can't be `app`
  ([modules/overview.md](../modules/overview.md)).
- **A value's, store's or signal's name** (`CONST`, `INPUT`, `VAR`, `PARAM`,
  `STORE`, `SIGNAL`) is case-sensitive: `${const.Dir}` doesn't find
  `CONST dir`.
- **A letter in a name is an ASCII one** (`a` to `z`, `A` to `Z`), and a
  digit `0` to `9`, so a name reads the same however it's typed or
  displayed. `wrappa lint` reports a name a `STAGE`, `REGISTER INSTRUCTION`
  or `USE … AS` defines that breaks its rule (`bad-name`).
- **A name a module provides is written after the module's and a `::`**,
  as a namespace is in C++ or Rust: `STAGE game FROM wine::macfixes-11.23-build4`,
  `WINE::INSTALL`, `${wine::const.bin}`, `--kind=wine::session`; through a
  module of a module, `b::c::helper` ([modules/overview.md](../modules/overview.md)).
- **Names keep their dashes** (`var.running-jobs`), so in an expression a
  `-` between two names is subtraction only with spaces around it
  (`var.total - var.done`). `wrappa lint` warns about one without.

## Paths

A relative path is in the app, from its `Contents/`, except where a slot
reads from the Mac, where it's in the `.wap` file's folder; an absolute path
is the Mac's; and a path with a scheme (`stage://…`, `https://…`) is the
scheme's. All of it is in [paths.md](paths.md).

## How the syntax changes

A `.wap` file has no version line, as Docker's `# syntax=` exists to fetch a
newer parser than the one installed, which wrappa never does, and Compose
made its `version:` obsolete.

- **After the first release, the syntax only grows**: new instructions,
  options and operators, never a changed meaning.
- **A file using something newer than the wrappa reading it is an error**,
  naming what's unknown. That wrappa can't support the file, and needs
  updating.
- **A new core instruction may take a `.wap` file's own instruction's name.**
  Where the core instruction is taken, using the name is then an error
  (`name-taken-by-wrappa`), so the file never quietly does something else.
  Renaming its own fixes it
  ([REGISTER INSTRUCTION](instructions/register.md#register-instruction)).
- **If a breaking change is ever unavoidable**, a version line comes then,
  and a file without one is the version before it.
