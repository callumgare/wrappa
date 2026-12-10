# Value expressions

A [value](../glossary.md#value) is read through a namespace, which says
where it comes from: `${const.install-dir}` in a word, or
`const.install-dir` where a line expects a whole expression
([Expressions](#expressions)).

> **Status: draft spec, nothing implemented yet.**

| Namespace | What it is | Declared by |
| --- | --- | --- |
| `input.<name>` | a value from outside: whoever runs the build's (`--input`), or the `INPUT`'s default ([Inputs](input.md)) | [`INPUT`](instructions.md#input) |
| `param.<name>` | in a `REGISTER INSTRUCTION` block, a parameter: an argument or option where it's used, or the `PARAM`'s default; in a `SIGNAL` block, what it's given where it's armed ([Arming a signal](states-and-signals.md#arming-a-signal)); in a `REGISTER COMMAND-RUNNER` block, an option given on the `RUN` or `START`, or the default ([Its options](../extensions/extension-points.md#its-options)); anywhere in a module, an option given on its `USE`, or the default ([Its params](../modules/overview.md#its-params)), the closest `PARAM` of a name being the one read. One of a handle's kind is a handle ([Handles and values](#handles-and-values)) | [`PARAM`](instructions.md) |
| `handler.<name>` | in an unpacker's, path scheme's or command runner's `REGISTER` block, what the handler is given ([Extension points](../extensions/extension-points.md)) | the extension point |
| `const.<name>` | a fixed value; in a `FOR`, the item of the pass being run, until its `END` ([blocks-and-scope.md § "In a `FOR`"](blocks-and-scope.md#in-a-for)) | [`CONST`](instructions.md#const), `FOR` |
| `state.<name>` | a value that can change, read as it stands where it's read ([States](states-and-signals.md#states)) | [`STATE`](instructions.md#state), changed by [`SET`](instructions.md#set) |
| `signal.<name>.<field>` | in an `ON` listening to the signal, its [trigger](../glossary.md#trigger)'s data ([A trigger's data](#a-triggers-data)) | [`SIGNAL`](instructions.md#signal) |
| `process.<name>.<field>` | a process started with `AS`, once it has started: `path`, `dir`, `name`, `stdout`, `stderr`, `output` ([Watching a process](states-and-signals.md#watching-a-process)) | [`START … AS <name>`](instructions.md#start) |
| `store.<name>` | in a `LAUNCH` block, a store's folder on the Mac the app is opened on ([Stores § "At launch"](stores.md#at-launch)) | [`STORE`](instructions.md#store) |
| `error.<field>` | in a `TRY`'s `ELSE`, the failure ([The failure a `TRY` reads](#the-failure-a-try-reads)) | `TRY` ([instructions.md](instructions.md)) |
| `platform.arch`, `platform.macos` | the Mac: in a build, the one building; in a launch, the one the app is opened on, which may not be the one that built it ([The Mac](#the-mac)) | the core |

A module's are read through its name: `${wine::const.bin}`
([modules/overview.md](../modules/overview.md)).

- **When each is known** (when planned or when reached) is
  [execution-model.md § "When a value is known"](../execution-model.md#when-a-value-is-known).
  A build's steps read only what's known when planned; a `${signal.…}`, a
  `${process.…}`, a signal's `${param.…}`, a `${store.…}`, an `${error.…}`,
  and a `${state.…}` or `${platform.…}` in a launch are known when reached.
- **An input, `CONST` or `STATE` has inherited scope**: it's read below its
  declaration in its stage, and in every stage built `FROM` that one, and a
  top-level one by every stage that runs after it. **A param has lexical
  scope**: it's read only in its `REGISTER INSTRUCTION` or `SIGNAL` block.
  So has a `FOR`'s name, read until its `END`, and an `${error.…}`, read
  only in a `TRY`'s `ELSE`. An `IF` makes no scope
  ([blocks-and-scope.md § "Scope"](blocks-and-scope.md#scope)).
- **By convention, though nothing checks it, a stage's `INPUT`s come before its
  `CONST`s and `STATE`s**: what it's given, then what it works out.
- **Reading or naming something undeclared is an error everywhere**, in any
  branch, reached or not. An `INPUT`, `PARAM`, `CONST` or `STATE` nothing reads
  is a warning.

`wrappa plan` and `wrappa build` take inputs with `--input <name>=<value>`
([input.md § "Giving one"](input.md#giving-one)).

## Values

- **Values are JSON**: text, a number, `true` or `false`, `null`, a list or
  an object. Their kinds, and the schema language `--kind=` writes, are
  [types.md](types.md).
- **A list or object is written as JSON**, extended so a key may be left
  unquoted and a last comma is allowed, and each item is an expression:
  `SET window = {width: 800, height: state.height}`. A bare key is a key by
  where it is, so `{bar: state.x}` reads `state.x` into the key `bar`
  ([syntax.md](syntax.md)).
- **A word that's exactly one `${…}` keeps its value's kind**:
  `--attempt=${state.attempt}` gives a number. A word with `${…}` and
  anything else in it (`"${state.attempt} of 3"`, `Resources/${const.dir}`)
  is text, and a list or object read into one is an error. A word with no
  `${…}`, given to a slot whose kind isn't text, is read as JSON:
  `--port=8123` is a number
  ([types.md § "A value in a word"](types.md#a-value-in-a-word)).
- **Text with a meaning** (a wrapp-relative or host-relative path, a URL) is text, checked where
  it's given ([types.md](types.md)).
- **Brackets hold a key worked out from another value**:
  `${const.patches[param.id].url}`, or a list's item by its position,
  from 0 (`${const.sizes[0]}`). A key that isn't there, or a position past
  the list's end, is an error. A `${…}` never holds another, and there are
  no modifiers (`:-`).

## Handles and values

A [handle](../glossary.md#handle) is a declared thing: a state, signal,
process, store, lock, stage or mount. It's written by its name, bare,
wherever a line takes one, and a value is read with `${…}`
([syntax.md](syntax.md)):

| A line takes… | Written | Examples |
| --- | --- | --- |
| a handle | its name, bare | `SET mode`, `STOP server`, `ON SIGNAL copying`, `ON STATE CHANGE renderer`, `--monitor-process=copying`, `FROM base` |
| a value | text, with `${…}` reading a value into it | `ADD ${input.disc} Resources/game/`, `--title="${state.players} online"` |
| an expression | the expression, `${…}` left out | `IF platform.arch == "arm64"`, `SET n = state.total` |

- **A handle's fields are values**: `${process.server.output}`,
  `${store.saves}`.
- **Handles aren't values**: one can't be held in a state or written in a
  `CONST`.
- **A `PARAM` of a handle's kind is a handle in the body, under its name**:
  given a bare name, written bare where a handle is taken
  (`ON PROCESS installer --end`), its fields read as
  `${param.installer.output}`.

## Expressions

A `${…}` holds an expression, and so does a slot that takes a whole one.

- **`${…}` is left out wherever a line expects a whole expression**: after
  `=`, in the conditions of `IF`, `ELSE IF`, `WHILE`, `UNTIL` and
  `ON CONDITION`, and in a `FOR`'s list. Writing it there anyway means the
  same.
- **Inside a word, `${…}` is needed**, as a word is text, and spaces inside
  it don't split the word: `--when=${state.phase != "done"}`.
- **An expression only ever makes a value**, never an instruction, an
  option's name or a block, so a line's structure is known without working
  anything out.

```text
IF platform.arch == "arm64"
IF input.patches HAS "taffy-sort"
SET attempt = state.attempt + 1
SET remaining = state.total - state.done
ON SIGNAL copying --when=${state.phase != "done"}
```

```text
expression := or
or         := and ( "OR" and )*
and        := not ( "AND" not )*
not        := "NOT" not | compare
compare    := sum [ ( "==" | "!=" | "<" | "<=" | ">" | ">=" | "IN" | "HAS" ) sum ]
sum        := product ( ( "+" | "-" ) product )*
product    := unary ( ( "*" | "/" | "%" ) unary )*
unary      := "-" unary | operand
operand    := lookup | literal | "(" expression ")" | list | object
lookup     := name ( "::" name )* "." name ( "." name | "[" expression "]" )*
literal    := quoted | number | "true" | "false" | "null"
```

`quoted`, `list` and `object` are [syntax.md](syntax.md)'s: a quoted text may
hold `${…}`. A `number` is written as JSON writes one, so `01` is an error, and
a `name` is ASCII letters, digits, `_` and its dashes
([syntax.md § "Names' rules"](syntax.md#names-rules)). An expression nests at
most 64 deep and joins at most 1000 operators; past that, wrappa doesn't read
it (`too-deep`).

- **Operators are case-insensitive, upper case by convention** (`AND`,
  `OR`, `NOT`, `IN`, `HAS`), as keywords are. `true`, `false` and `null`
  are values, not operators, and are written as JSON writes them.
- **`==` compares, and `=` only assigns.** `!=`, `<`, `<=`, `>` and `>=`
  compare too.
- **Comparison is by value**, so `"0" == 0` is false.
- **`<`, `<=`, `>` and `>=` compare numbers only**, and **`AND`, `OR` and
  `NOT` take booleans only**: text isn't ordered (`"10.0" < "9.0"` would be
  true), and nothing is converted, so either given anything else is an
  error. Every operand is worked out, so a name read on either side of an
  `AND` or `OR` is checked.
- **`IN` asks whether an item is in a list, or a key in an object; `HAS`
  whether text holds text, or a list an item.**
- **A `-` between two names is subtraction only with spaces around it**, as
  names keep their dashes: `state.total - state.done` subtracts,
  `state.running-jobs` is one name. `wrappa lint` warns about a `-` without
  spaces between two names.
- **`+` adds numbers, or joins text or lists**, never mixing them: a number
  and text is an error, not a conversion, so text is built in a quoted
  text (`"${state.attempt} of 3"`). **`-`, `*`, `/` and `%`** take
  numbers only; `/` may give a fraction (`7 / 2` is `3.5`), and `%` is the
  remainder. Dividing by zero is an error.
- **There are no functions yet.**

## The Mac

`${platform.…}` reads the Mac, in a build and a launch alike:

- **`platform.arch`** is the Mac's architecture, `"arm64"` or `"x86_64"`:
  the Mac's own, not the process's, so an Apple silicon Mac is `"arm64"`
  even to a program running under Rosetta, as a launcher run with "Open
  using Rosetta" is.
- **`platform.macos`** is the version of macOS, as text,
  `"<major>.<minor>"` (`"26.2"`), its patch left out.

## The failure a `TRY` reads

In a `TRY`'s `ELSE`, `${error.<field>}` reads the failure that ran it
([instructions.md § "TRY"](instructions.md#try)):

| Field | Is |
| --- | --- |
| `step` | the line that failed, as text, `<file>:<line>` (`Wrappfile:12`), the file as a plan's `at` names it |
| `exit-code` | the failed command's exit status, an integer, 128 + n when signal n ended it; `null` for a failure that isn't a command's (a program missing, a value that can't be worked out, a step its `--timeout` ended, an `EDIT` that failed) |
| `message` | wrappa's description of the failure, as text |

A quit isn't a failure, and never runs an `ELSE`. An `${error.…}` read
anywhere but a `TRY`'s `ELSE` (in its body, after it, or in a launch with
no `TRY`) reads a name that isn't declared there, `undeclared-name`, as
any name read outside its scope is. In a `TRY` inside an `ELSE`, the inner
`ELSE` reads its own failure.

## A trigger's data

Each trigger of a signal carries what its watcher found, or what
`TRIGGER` gave it
([states-and-signals.md § "A trigger's data"](states-and-signals.md#a-triggers-data)):

- **It's read as `${signal.<name>.<field>}`**
  (`${wine::signal.<name>.<field>}` for a module's), **only in an `ON`
  listening to that signal**. Read anywhere else, it fails the plan.
- **A regex's named group is text**, as it's what was matched, unless the
  signal's `FIELD` says otherwise ([types.md](types.md)).

```dockerfile
ON SIGNAL copying
  TRIGGER progress --done=${signal.copying.done} --total=${signal.copying.total}
END
```
