# Wrapp reference

A `.wap` file says how an app is built, in Wrapp, wrappa's language:
Dockerfile-like steps, in stages, one for each way the app can be built (or
shared by several). A file that's alone is named `app.wap` by convention;
where there are several, each is named for what it is (`game.wap` using
`./wine.wap`). wrappa takes a `.wap` file by its path; it never looks in a
folder for one. The pages in this folder are the specification of the Wrapp
language:

| Page | Covers |
| --- | --- |
| This page | What a `.wap` file is, a summary of its syntax, and a map of these pages |
| [syntax.md](syntax.md) | The line grammar: words, quoting, `$`, `=`, the naming rule (a name first, or after `AS`), handles and values, case, the rules for names, and how the syntax changes |
| [paths.md](paths.md) | Paths: in the app or on the Mac, paths with a scheme and where one can be written, wrappa's own schemes (`stage://`, `http`, `https`) and those core modules add |
| [instructions.md](instructions.md) | Every instruction, from `ADD` to `WHILE` |
| [types.md](types.md) | Values (JSON), their kinds, the schema language `--kind=` writes, and `REGISTER KIND` |
| [input.md](input.md) | Inputs: values a build is given from outside |
| [blocks-and-scope.md](blocks-and-scope.md) | Contexts (what each kind of body holds); scope blocks (`STAGE`, `REGISTER`, `SIGNAL`) and plain blocks (`IF`, `FOR`, `LAUNCH`, `LAYER-HINT`, `ON` and the rest); the two types of scope, inherited scope (passed on through `FROM`) and lexical (`PARAM`); the top level, with and without a tree |
| [stores.md](stores.md) | Stores and locks: data kept outside the app |
| [states-and-signals.md](states-and-signals.md) | States (values that can change) and what can read them; following a build; signals, their parameters, arming them, `ON`, `TRIGGER`, and watching a process |
| [processes-and-mounts.md](processes-and-mounts.md) | Processes that outlive a step (`START`, `STOP`, `WAIT`) and mounts with a lifetime of their own (`MOUNT`, `UNMOUNT`): what's alive when, layers, what ends them, in a launch |
| [value-expressions.md](value-expressions.md) | `${…}`, namespaces, expressions and scopes |

How a `.wap` file is run, from `lint` to a launch, and when each of its values
is known, is [execution-model.md](../execution-model.md). The words this
spec gives a meaning of its own are in [glossary.md](../glossary.md).

Extending the language is specified in [`extensions/`](../extensions):
[extension-points.md](../extensions/extension-points.md) covers `REGISTER`
(custom instructions, unpackers, path schemes such as `wine://…` and
`stage://…`, editors for `EDIT`, command runners, and which handler is used), and
[executable-handlers.md](../extensions/executable-handlers.md) and
[extension-protocol.md](../extensions/extension-protocol.md) cover
handlers implemented by a program, executable handlers.

Its first draft is Second Chance's language
(`~/repos/second-chance/docs/wrappfile.md`,
[second-chance.md](../second-chance.md)), and wrappa changes nothing of it
except where [second-chance.md § "Wrapp
deviations"](../second-chance.md#wrapp-deviations) records a decision to.
How a build works a target out, and what it caches, is in
[building/](../building/planning.md). Checking a `.wap` file and its style are
`wrappa lint` and `wrappa fmt` ([cli.md](../cli.md)); what the built app does
when someone opens it is [app-runtime.md](../app-runtime.md); modules,
`.wap` files imported by another, are
[modules/overview.md](../modules/overview.md); the rules behind them all are
[goals-and-principles.md](../goals-and-principles.md).

Second Chance's module features (engines, path types, module instructions
and options) are set aside for now
([second-chance-modules.md](../second-chance-modules.md)).

```dockerfile
# The inputs the build is given, the stores the app keeps, and a fixed value
INPUT game --kind=host-relative-path
INPUT renderer --one-of=metal,opengl --default=metal
STORE saves
CONST install-dir = "Resources/game"

# The steps, at the top level: built when no stage is asked for
ADD ${input.game} ${const.install-dir}/ # the download's files
IF input.renderer == "opengl"           # a condition: an expression, written bare
  EDIT ${const.install-dir}/drift.ini --ini=Video.Renderer=opengl
END
LAUNCH
  RUN ${const.install-dir}/drift --saves="${store.saves}"   # the person's saves, kept outside the app
END
ADD assets/drift.icns Resources/drift.icns
APP --name=Drift --icon=Resources/drift.icns
```

## Terms

The words this spec, the CLI and the [Swift API](../swift-api.md) use each have one meaning,
and are defined in [glossary.md](../glossary.md), the [Wrapp
language's](../glossary.md#wrapp) among them: an
[instruction](../glossary.md#instruction) and the
[statement](../glossary.md#statement) that uses one, a [node](../glossary.md#node) and
the [context](../glossary.md#context) that says what it is, a
[step](../glossary.md#step), a [stage](../glossary.md#stage), the
[top level](../glossary.md#top-level), a [target](../glossary.md#target) and
its [tree](../glossary.md#tree), a [handle](../glossary.md#handle) and a
[value](../glossary.md#value). Most are Docker's, and mean what they do in a
Dockerfile.

## Syntax

The syntax is specified in [syntax.md](syntax.md). In short:

- **One node a line**: a keyword, then its words and options, then an
  `= <expression>` and an `AS <name>` where it takes them, and a body ending
  with `END` where it opens one. A lone `\` ending a line continues it, and
  `\` is special nowhere else, so Windows paths are written as they are
  (`HKCU\Software\Wine`), but in a raw command, which the shell reads.
- **Keywords are case-insensitive, upper case by convention**, as in Docker,
  and so are `AS` and an expression's operators (`AND`, `OR`, `NOT`, `IN`,
  `HAS`).
- **Words are split on spaces**, and double quotes make one word of what's
  between them; a `RUN`'s or `START`'s command is handed to the shell as
  written, values quoted for it. `#` at the start of a word starts a
  comment, but in a raw command, where only a line of its own is one
  ([syntax.md § "A raw command"](syntax.md#a-raw-command)).
- **Options are `--name` or `--name=value`**, and come before a line's `=`:
  `STATE window --kind=object = {width: 800, height: 600}`.
- **A slot that takes a [handle](../glossary.md#handle) takes its name, bare** (`SET mode`,
  `ON SIGNAL copying`, `FROM base`), **and `${…}` reads a value** into a word
  (`${const.install-dir}`); where the line expects a whole expression (after
  `=`, an `IF`'s condition) it's written without `${…}`
  ([value-expressions.md](value-expressions.md)). `$$` is a `$`, and a `$`
  followed by anything else is an error, but in a raw command, where it's
  the shell's.
- **A name that's the identity of what's defined comes first** (`STAGE game`,
  `STATE mode`); **one that labels what a line makes comes after `AS`**
  (`START … AS server`, `USE … AS wine`).
- **A name a module provides is written after the module's and a `::`**:
  `STAGE game FROM wine::macfixes-11.23-build4`, `WINE::INSTALL`, `${wine::const.bin}`
  ([modules/overview.md](../modules/overview.md)).
- **A relative path is in the app**, from its `Contents/`, except where a
  step reads a file of the Mac building it, where it's in the `.wap` file's
  folder; **an absolute path is the Mac's**, read only when it's allowed
  ([isolation.md](../isolation.md)).
- **After the first release, the syntax only grows**: new instructions,
  options and operators, never a changed meaning, so a `.wap` file has no
  version line. One using something newer than the wrappa reading it is an
  error naming what's unknown ([syntax.md](syntax.md)).
