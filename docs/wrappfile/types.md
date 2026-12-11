# Values and kinds

What a value can be, and the one schema language that says what a slot
takes: an `INPUT`, a `PARAM`, a `FIELD`, a `RETURN`, a trigger's data,
what a handler is given, and an executable handler's
answer to `signature`. How a value is written is in
[syntax.md](syntax.md); how one is read and worked out, in
[value-expressions.md](value-expressions.md); when it's known, in
[execution-model.md](../execution-model.md#when-a-value-is-known).

> **Status: draft spec, nothing implemented yet.**

```dockerfile
STATE attempt = 0                                # a number
STATE renderer --one-of=metal,opengl = "metal"   # text, one of two
STATE answer --kind=text = null                  # text or null: null says nothing, so --kind is needed
CONST window = {width: 800, height: 600}         # an object with exactly these fields

REGISTER INSTRUCTION install-patches
  PARAM ids --kind=list --of=text
  PARAM pack --option --kind=bool                # given bare, as --pack
  …
END

SET attempt = "three"                            # an error: attempt is a number
```

## Values

**A value is JSON**: text, a number, `true` or `false`, `null`, a list or an
object. It's what the extension protocol carries, what a launch is recorded
as, and what a state, `CONST`, input or trigger's data holds.

- **Comparison is by value**, so `"0" == 0` is false, and a boolean is
  `true`, not `"true"`.
- **Nothing is converted for you**: `+` adds numbers, or joins text or
  lists, never a mix ([value-expressions.md](value-expressions.md)). Text
  is built by reading values into it: `"${state.attempt} of 3"`.
- **A number is a double**, as JSON numbers are in most readers, so a
  whole number of ±2^53 (9007199254740992) or beyond can't be kept exactly. One
  written in a Wrappfile, or given as an input, is an error
  (`number-too-large`) rather than rounded: an id that large is written as
  text.

### Handles

A [handle](../glossary.md#handle) is a declared thing (a state, signal,
process, store, lock, stage or mount), written by its name
([syntax.md § "Handles and values"](syntax.md#handles-and-values)).

- **A handle isn't a value.** It can't be stored in a state, written in a
  `CONST`, or be part of a list or object.
- **Its fields are values**: `${process.server.output}`, `${store.saves}`.
- **A slot can take one**: a `PARAM` or a `RETURN` of a handle's kind
  (`--kind=process`). A `FIELD` can't, a kind's or a signal's data's, as a
  record is a value ([REGISTER KIND](#register-kind)): something that needs a
  record and a handle takes them as two parameters.

### Text with a meaning

Some text names something, and is checked, and resolved, where it's given:

| Kind | Is | Such as |
| --- | --- | --- |
| `wrapp-relative-path` | a [path in the app](../glossary.md#wrapp-relative-path), from its `Contents/` | `ADD`'s destination, `EDIT`'s target, a mount's `target=` |
| `host-relative-path` | [somewhere to read from](../glossary.md#host-relative-path): a path of the Mac's (a relative one in the Wrappfile's folder), a stage's (`stage://…`), a store's (`store://…`), a scheme's (`wine://…`), or a URL | `ADD`'s source, a `bind` mount's `source=` |
| `any-path` | [a path wherever it is](../glossary.md#any-path): a relative one in the app, an absolute one the Mac's, or a scheme's (`stage://…`, `store://…`, `wine://…`), but never a URL | `APP --icon`, a module's option naming a folder anywhere (a Wine drive's) |
| `url` | an `http` or `https` URL, or one in a registered scheme that downloads | `INPUT --kind=url` |
| `regex` | a regular expression | a `LOG` watcher's `MATCHES` |
| `checksum` | a checksum, `sha256:<hash>` | `--checksum=` |
| `duration` | a length of time, in Docker's format, which is Go's: numbers, decimals allowed, each followed by a unit, `ns`, `us` (or `µs`), `ms`, `s`, `m` or `h` (`30s`, `90s`, `1.5h`, `1h30m`), as `HEALTHCHECK --interval=1m30s` takes | `RUN --timeout=`, `STALLED … --for=` |

So a relative path is read by its slot's kind: in the app for a
`wrapp-relative-path` or an `any-path`, in the Wrappfile's folder for a
`host-relative-path` ([paths.md](paths.md)). An `any-path` is the one
that may be anywhere, the app, the Mac or a scheme's, for a slot that
takes a path without reading or writing it then (a folder a launch will
link to). The names say what each is
relative to.

Where a value is given, and so which folder a relative path in it is in,
is the line that writes it (clarified 2026-12-11):

- **A value written on a line is given there**, in that Wrappfile's
  folder: a `CONST`'s, `STATE`'s or `SET`'s value, a `TRIGGER`'s fields, a
  use's options and arguments (a custom or code instruction's, in the
  caller's folder, not the folder of the module defining it), and a
  module's params on its `USE` (the importer's folder), in a build and in
  a launch alike. **One a launch works out only when it reaches it** (a
  launch's `CONST`, `STATE` or `SET` reading a state, a `TRIGGER`'s field,
  a custom instruction's option or argument) is checked against its kind
  and resolved there too, once worked out: the plan records the folder of
  the Wrappfile whose line gives it with its expression, a path of the
  building Mac's as for a value known when planned, and the launcher
  resolves the value's paths through its kind as the planner would
  ([building/planning.md § "Its schema"](../building/planning.md#its-schema);
  clarified 2026-12-11).
- **A `--default` is given where it's declared**, in the declaring file's
  folder: an `INPUT`'s, a `PARAM`'s (a module's or an instruction's, in the
  module's folder), a `FIELD`'s, a `REGISTER KIND` field's (so a field of a
  module's kind left out is in the module's folder, one given in the
  giver's).
- **An input given by whoever runs the build** is from the current
  directory ([input.md § "Its value"](input.md#its-value)), and **a
  watcher's data** is what it found, never resolved.
- **Through what holds it**: a list's items, a map's values, and a
  record's fields, by each field's kind, a `REGISTER KIND`'s too
  ([REGISTER KIND](#register-kind)).
- **A path with a scheme stays as written where it's given**
  (`stage://…`, `store://…`, `wine://…`), and is resolved where a path is
  taken
  ([paths.md § "Where a path can have a scheme"](paths.md#where-a-path-can-have-a-scheme)):
  a code instruction's option or argument, in a record's fields and a
  list's items too, through the schemes visible at its use, before its
  handler is asked.

## Kinds

A slot's **kind** says what it takes. It's written with `--kind=` and the
options beside it, on the line that declares the slot:

```dockerfile
INPUT disc --kind=host-relative-path
PARAM sizes --kind=list --of=number --min=1
FIELD renderer --kind=text --one-of=metal,opengl --default=metal
```

- **`--kind=<kind>`** is one of:
  - **`text`**, **`number`**, **`integer`**, **`bool`**, **`list`**,
    **`object`**, or **`any`**: a JSON value, an `integer` a number with no
    fraction (`640`, never `640.5`), as JSON Schema's `integer` is;
  - **`wrapp-relative-path`**, **`host-relative-path`**, **`any-path`**, **`url`**, **`regex`**, **`checksum`**,
    **`duration`**: text with a meaning ([Text with a meaning](#text-with-a-meaning));
  - **`state`**, **`signal`**, **`process`**, **`store`**, **`lock`**,
    **`stage`**, **`mount`**: a handle of that kind;
  - **`<module>::<name>`**: a kind a module declares
    ([`REGISTER KIND`](#register-kind)).
- **An `INPUT`, `PARAM` or `FIELD` without `--kind` takes text**, as a
  regex group is ([A trigger's data](#a-triggers-data)).
- **`--of=<kind>`** is the kind of each item of a `list`, or each value of
  an `object` used as a map from text.
- **`--one-of=<value>,<value>…`** allows only those values. It takes a
  list, written as one (`--one-of=["a,b", "c"]`), or, as a word with no
  `${…}` that doesn't start with `[`, split at its commas, each part read by
  the slot's kind, as a word is ([A value in a word](#a-value-in-a-word)):
  `--one-of=metal,opengl` is `["metal", "opengl"]`, and `--one-of=1,2` for
  a number slot `[1, 2]`. A value with a comma in it needs the list form.
- **`--pattern=<regex>`** allows only text matching it, anywhere in it
  unless the pattern anchors itself with `^` and `$`. A `$` in it is
  written `$$`, as anywhere outside a raw command
  ([syntax.md § "Words and quoting"](syntax.md#words-and-quoting)). It's
  read as ICU's regular expressions, as macOS's `NSRegularExpression`
  reads them, not ECMA-262's, which JSON Schema names: the two agree on
  what a kind usually needs (classes, groups, `*`, `+`, `?`, `{n,m}`,
  anchors), and wrappa has no second engine to read ECMA-262's exactly. One
  that isn't a regular expression is an error where the kind is read
  (`bad-pattern`).
- **`--min=` and `--max=`** bound a number, or a list's length.
- **`--default=<value>`** is its value when it isn't given. A slot with no
  default must be given, but for an option of kind `bool`, which is `false`
  when it isn't and has no default
  ([Booleans given bare](#booleans-given-bare)).
- **A value of another kind is an error where it's given**, naming the
  slot's kind and the value's: in a build, when planning, so it fails the
  plan rather than the step; and in `wrappa lint` wherever the value is
  known.
- **A kind's options are known when planned**, even on a declaration in a
  `LAUNCH` block: the plan records the kind as a schema
  ([building/planning.md § "Its schema"](../building/planning.md#its-schema)),
  so an option reading a value known only when reached
  (`--one-of=${platform.arch}` in a launch) is an error
  (`known-when-reached`) (clarified 2026-12-11).

### Booleans given bare

A boolean's kind is the schema's (`--kind=bool`); how it's written is the
[signature](../glossary.md#signature)'s. An option of kind `bool`:

- **given bare, as `--<name>`, is `true`**;
- **left out, is its default, or `false` without one**: it may have
  `--default=true` (or `false`), in JSON `"default": true`;
- **may be given a value, as `--<name>=<value>`**, so one instruction can
  pass a boolean on to another (`--create=${param.create}`), and
  `--<name>=false` turns a `true` default off.

```dockerfile
REGISTER INSTRUCTION prefix
  PARAM create --option --kind=bool
  …
END

WINE::PREFIX --create

REGISTER INSTRUCTION game-prefix
  PARAM create --option --kind=bool
  WINE::PREFIX --create=${param.create}
END
```

### The JSON form

Outside a Wrappfile (an executable handler's answer to `signature`, the
extension protocol, what a handler is given), a kind is written as JSON,
which maps to the Wrappfile's form one to one. **The JSON form is a strict
subset of [JSON Schema 2020-12](https://json-schema.org/draft/2020-12)**:

| Wrappfile | JSON | Means |
| --- | --- | --- |
| `--kind=text` | `{"type": "string"}` | text |
| `--kind=number` | `{"type": "number"}` | a number |
| `--kind=integer` | `{"type": "integer"}` | a number with no fraction |
| `--kind=bool` | `{"type": "boolean"}` | `true` or `false` |
| `--kind=list --of=text` | `{"type": "array", "items": {"type": "string"}}` | a list, each item of one kind |
| `--kind=object` | `{"type": "object"}` | an object, with any fields |
| `--kind=object --of=text` | `{"type": "object", "additionalProperties": {"type": "string"}}` | a map from text to one kind |
| `--kind=any` | `{}` | any value |
| `--one-of=metal,opengl` | `"enum": ["metal", "opengl"]` | one of these values |
| `--pattern=<regex>` | `"pattern": "<regex>"` | text matching it |
| `--min=1 --max=5` | `"minimum"`, `"maximum"` (a list's `"minItems"`, `"maxItems"`) | a number, or a list's length, in range |
| `--default=<value>` | `"default"`, and its absence from `"required"` | its value when none is given; with no default, it's required (a bool is `false` instead) |
| `--kind=wrapp-relative-path`, `host-relative-path`, `any-path`, `url`, `regex`, `checksum`, `duration` | `{"type": "string", "format": "wrappa:wrapp-relative-path"}`, and so on (`"format": "wrappa:duration"`) | text with a meaning, checked and resolved where it's given |
| `--kind=state`, `signal`, `process`, `store`, `lock`, `stage`, `mount` | `{"wrappa:handle": "process"}`, and so on | a handle: a bare name resolved to a declared thing of that kind |
| `--kind=wine::session` | `{"$ref": "#/$defs/wine::session"}`, the kind itself under the schema's `$defs` | a kind a module declares |
| `--kind=text`, with `null` as its value or default | `{"type": ["string", "null"]}` | its kind, or `null` ([A state's or constant's kind](#a-states-or-constants-kind)); a `type` list only ever adds `"null"` to a kind |
| `--kind=wine::session`, with `null` as its value or default | `{"anyOf": [{"$ref": "#/$defs/wine::session"}, {"type": "null"}]}` | a kind a `REGISTER KIND` declares, or `null`: as a `$ref` has no `type` to add `"null"` to, `anyOf` is taken in this one form, a `$ref` (with any keywords beside it) and `{"type": "null"}`, beside nothing but a `default` (clarified 2026-12-11) |

- **Each keyword taken means what JSON Schema 2020-12 says it means**, so a
  schema an ordinary validator checks gets the same answer from wrappa,
  handles aside, and `pattern`'s dialect, which is ICU's
  ([Kinds](#kinds)). So a keyword beside a `$ref` applies as well as the
  kind it names: `--kind=session --one-of=[{prefix: "a"}]` is
  `{"$ref": "#/$defs/session", "enum": [{"prefix": "a"}]}`, which refuses
  `{prefix: "zzz"}` (clarified 2026-12-11).
- **A module's kinds are under the schema's `$defs`**, by their full names,
  and a slot of one is a `$ref` into them (`"#/$defs/wine::session"`), a
  reference within the document, so a validator never tries to fetch one. A
  signature wrappa sends a handler holds the `$defs` its slots use
  ([REGISTER KIND](#register-kind)).
  - **Each schema is a document of its own** (a slot's, a signature's
    `options`, `arguments` or `returns`, a plan's `schema`): its `$ref`s are
    `#/$defs/<name>`, naming one of the `$defs` at its own root, and one
    written any other way, naming nothing there, or `$defs` below the root,
    is a keyword wrappa doesn't support. A handler's signature may use them
    too, its kinds named as it likes (clarified 2026-12-11). A schema wrappa
    puts together from kinds, such as a signal's data's from its `FIELD`s,
    gathers the `$defs` they bring at its root, as does one the kit puts
    together for a handler (clarified 2026-12-11).
  - **A full name is the kind's name as the schema's own slot names it**:
    `session` for the Wrappfile's own kind, `wine::session` for a module's
    named from its importer, and a kind that one's fields name in turn under
    the same prefix (`wine::drive`, which the module writes
    `--kind=drive`) (clarified 2026-12-11).
- **The subset is strict**: a keyword wrappa doesn't support is an error,
  naming it, never ignored. (JSON Schema's validators ignore keywords they
  don't know, which would let a schema written for a later wrappa be half
  checked by an earlier one.) So taking in more of JSON Schema later is
  explicit and safe: what was an error becomes allowed.
- **wrappa's own additions are prefixed `wrappa:`**: the `wrappa:handle`
  keyword, and the `wrappa:` formats for text with a meaning. None can ever
  clash with something JSON Schema adds.

### Left out

To keep what a kind can say easy to check and to explain, these are left
out for now: unions beyond optional (having a default) and `null` (having
`null` as a value or default, a `type` list that only adds `"null"`, or
for a kind a `$ref` names, `anyOf` it and `null`); JSON Schema's other
`anyOf`s, `oneOf`, `allOf` and `if`/`then`; custom validators; and generics beyond
`--of=`. Each is an error if written, by the strict subset's rule.

## A state's or constant's kind

A `STATE` or `CONST` needn't say its kind:

- **With no `--kind`, it takes its value's kind**: `STATE attempt = 0` is a
  number, and a later `SET attempt = "three"` is an error.
- **A list's kind is a list of its items' kind**: `CONST sizes = [640, 800]`
  is a list of numbers. An empty list, or one whose items differ in kind,
  needs `--kind`.
- **With `--kind`, its value must match it**, or it's an error naming both.
- **An object takes exactly its fields**, each of its value's kind, so a
  later `SET window = {widht: 900, height: 600}` is an error, catching the
  typo. `--kind=object` widens it to any object.
- **`null` has no kind of its own**, so a state or constant starting as
  `null` needs `--kind`: `STATE answer --kind=text = null`.
- **A declared kind admits `null` only when the declaration's value or
  default is `null`**: `answer` above is text or `null`, and a state
  declared `--kind=text = "none"` can't later be `SET` to `null`. In the
  JSON form, its `type` is a list: `["string", "null"]`; for a kind a
  `REGISTER KIND` declares, `anyOf` its `$ref` and `{"type": "null"}`
  ([The JSON form](#the-json-form), clarified 2026-12-11).
- **A `STATE` with neither a value nor `--kind` is an error**, as there's
  nothing to take its kind from: `STATE answer`.

## A value in a word

- **A word that's exactly one `${…}` keeps its value's kind**:
  `--attempt=${state.attempt}` gives a number, and `--sizes=${const.sizes}`
  a list.
- **A word with `${…}` and anything else in it is text**:
  `"${state.attempt} of 3"`, `Resources/${const.dir}`. A number, a boolean
  or `null` read into one is written as JSON writes it (`8 / 2` as `4`,
  `false` as `false`). A list or object read into one is an error, as it
  has no text of its own.
- **A word with no `${…}`, given to a slot whose kind isn't text, is read as
  JSON**, as `--input` reads its value
  ([input.md § "Its value"](input.md#its-value)), and is an error if it
  doesn't parse as the slot's kind: `--port=8123` gives the number 8123 to a
  `--kind=number` slot, and `TRIGGER progress --done=3` a number to
  `FIELD done --kind=number`. Given to a text slot, or one of text with a
  meaning, it stays text.
  - **Quotes don't change it**: they're only how a word is written, and the
    slot decides how it's read, so `--port="8123"` is 8123 too, as a
    shell-quoted `--input` value is.
  - **In a slot of kind `any`, a word that parses as JSON is that value, and
    any other is text**: `--x=3` is a number, `--x=hello` the text `hello`.
  - **The slot decides, an argument's as an option's.**
- **The slot's kind checks it**, so a number given where text is wanted is
  an error `wrappa lint` names, not a surprise.

## A trigger's data

A [trigger](../glossary.md#trigger)'s data is an object, its fields declared
in the schema language ([states-and-signals.md](states-and-signals.md)):

- **A signal triggered by hand** (`ON MANUAL TRIGGER`) declares its data
  with `FIELD`s in its `SIGNAL` block, and `TRIGGER` gives them as options.
- **A watcher's data has the fields it finds**: a `MATCHES`'s named groups,
  a `FILE`'s `path`. A regex group is text, as it's what was matched, and so
  is a `FIELD` without `--kind`, unless
  its `FIELD` says otherwise (`FIELD done --kind=number`): the text is then
  converted, or it's an error naming the line.

```dockerfile
SIGNAL progress
  ON MANUAL TRIGGER
  FIELD done --kind=number
  FIELD total --kind=number
END

TRIGGER progress --done=3 --total=12
```

## REGISTER KIND

```dockerfile
REGISTER KIND <name>
  FIELD <name> [--kind=<kind>] [<its options>]…
  …
END
```

Declares a kind of object, with the fields its `FIELD`s give, so a module
can say what its instructions take and give:

```dockerfile
# Part of the wine module
REGISTER KIND session
  FIELD prefix --kind=wrapp-relative-path
  FIELD drives --kind=list --of=text --default=["C:"]
END
```

```json
{ "$defs": { "wine::session": {
    "type": "object",
    "properties": {
      "prefix": { "type": "string", "format": "wrappa:wrapp-relative-path" },
      "drives": { "type": "array", "items": { "type": "string" }, "default": ["C:"] } },
    "required": ["prefix"],
    "additionalProperties": false } } }
```

- **A kind holds values only**: each `FIELD` is of a value's kind, never a
  handle's, so a value of the kind can be a `STATE`'s, a `CONST`'s or an
  `INPUT`'s, as any value can. The wine module's server, a process, is a
  `PARAM` of its own beside the session
  (`PARAM server --kind=process`).

- **A value of it takes exactly its fields**, as an object a `STATE` takes
  its kind from does, so a misspelt field is an error
  (`"additionalProperties": false`); **a field it leaves out is its
  default**, filled in wherever the value is checked against the kind (when
  planned, or by the launcher when it's reached), so
  `${param.session.drives}` reads `["C:"]` for a session given only its
  `prefix` (clarified 2026-12-11). That includes a trigger's data: a
  `FIELD` of the kind, given by a `TRIGGER` or found by a watcher, has its
  defaults filled in, in a build and in a launch (clarified 2026-12-11).
- **A path in one of its fields is resolved where the value is given**, as
  any text with a meaning is ([Text with a meaning](#text-with-a-meaning)),
  in its lists' items and its fields' own records too: a session given by
  an importer, `{prefix: "assets/p"}`, has its `host-relative-path` in the
  importer's folder, not the module's (clarified 2026-12-11).
- **It's used as a kind by its name**: `--kind=session` in the module, and
  `--kind=wine::session` where it's imported, as anything a module defines
  is named ([modules/overview.md](../modules/overview.md)). It's declared,
  with inherited scope, once its block ends, so a `FIELD` can't name its own
  kind, and a kind is declared once where it's seen (`declared-twice`). Its
  name follows an instruction's rule, and is never one of wrappa's own kinds
  (`text`, `process`, …), which `--kind=<name>` names first (`bad-name`)
  (clarified 2026-12-11).
- **A `FIELD` takes the same `--kind` and options as a `PARAM`**, and is
  written only in a `REGISTER KIND` block, a `SIGNAL` block, or another
  body whose [context](../glossary.md#context) takes one. A field with no
  default is required.
- **It describes a shape, made of the kinds above**, and adds nothing else:
  no new kind of primitive, no behaviour, no methods, no generics and no
  custom equality.
