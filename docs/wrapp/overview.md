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
| [syntax.md](syntax.md) | How a statement is written: words, quoting, `$`, `=`, `AS`, names and case |
| [paths.md](paths.md) | Paths in the app and on the Mac, and paths with a scheme (`stage://`, `store://`, `https://`) |
| [instructions.md](instructions.md) | Every instruction, a page each |
| [types.md](types.md) | Values, their kinds, and the schema language `--kind=` writes |
| [value-expressions.md](value-expressions.md) | `${…}`, its namespaces, and expressions |
| [blocks-and-scope.md](blocks-and-scope.md) | What each kind of body holds, and where a name can be used |
| [stores.md](stores.md) | Stores and locks: data kept outside the app |
| [variables-and-signals.md](variables-and-signals.md) | Values that can change, following a build, and signals |
| [processes-and-mounts.md](processes-and-mounts.md) | Processes and mounts that outlive a step |
| [execution-model.md](../execution-model.md) | How a `.wap` file is run, and when each of its values is known |

The other topics build on it: [modules](../modules/overview.md),
[extending the language](../extensions/extension-points.md),
[the built app](../app-runtime.md) and [the CLI](../cli.md).

```wrapp
# The inputs the build is given, the stores the app keeps, and a fixed value
INPUT game --kind=host-relative-path
INPUT renderer --one-of=surfacesdl,opengl --default=surfacesdl
STORE saves
CONST install-dir = "Resources/game"

# The steps, at the top level: built when no stage is asked for
ADD ${input.game} ${const.install-dir}/ # the download's files
IF input.renderer == "opengl"           # a condition: an expression, written bare
  EDIT ${const.install-dir}/scummvm.ini --ini=scummvm.gfx_mode=opengl
END
LAUNCH
  RUN ${const.install-dir}/scummvm --config=${const.install-dir}/scummvm.ini --savepath="${store.saves}"   # the person's saves, kept outside the app
END
ADD assets/scummvm.icns Resources/scummvm.icns
APP --name=ScummVM --icon=Resources/scummvm.icns
```

## Terms

The words this spec, the CLI and the [Swift API](../swift-api.md) use each
have one meaning, and are defined in [glossary.md](../glossary.md). The
[Wrapp language's](../glossary.md#wrapp) are among them: an
[instruction](../glossary.md#instruction) and the
[statement](../glossary.md#statement) that uses one, the
[body context](../glossary.md#body-context) that says which instructions a statement
may use, a [step](../glossary.md#step), a [stage](../glossary.md#stage), the
[top level](../glossary.md#top-level), a [target](../glossary.md#target) and
its [tree](../glossary.md#tree), a [handle](../glossary.md#handle) and a
[value](../glossary.md#value). Most are Docker's, and mean what they do in a
Dockerfile.

## Syntax

The syntax is specified in [syntax.md](syntax.md). In short:

- **A statement**: a keyword, then its words and options, then an
  `= <expression>` and an `AS <name>` where it takes them, and a body ending
  with `END` where it opens one. A lone `\` ending a line continues it, and
  `\` is special nowhere else, so Windows paths are written as they are
  (`HKCU\Software\Wine`), except in a raw command, which the shell reads.
- **Keywords are case-insensitive, upper case by convention**, as in Docker,
  and so are `AS` and an expression's operators (`AND`, `OR`, `NOT`, `IN`,
  `HAS`).
- **Words are split on spaces**, and double quotes make one word of what's
  between them; a `RUN`'s or `START`'s command is handed to the shell as
  written, values quoted for it. `#` at the start of a word starts a
  comment, except in a raw command, where only a line of its own is one
  ([syntax.md § "A raw command"](syntax.md#a-raw-command)).
- **Options are `--name` or `--name=value`**, and come before a line's `=`:
  `VAR window --kind=object = {width: 800, height: 600}`.
- **A slot that takes a [handle](../glossary.md#handle) takes its name, bare** (`SET mode`,
  `ON SIGNAL copying`, `FROM base`), **and `${…}` reads a value** into a word
  (`${const.install-dir}`); where the line expects a whole expression (after
  `=`, an `IF`'s condition) it's written without `${…}`
  ([value-expressions.md](value-expressions.md)). `$$` is a `$`, and a `$`
  followed by anything else is an error, except in a raw command, where it's
  the shell's.
- **A name that's the identity of what's defined comes first** (`STAGE game`,
  `VAR mode`); **one that labels what a line makes comes after `AS`**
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
