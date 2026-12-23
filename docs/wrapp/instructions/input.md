# INPUT

Declares an [input](../../glossary.md#input): a value a build is given from
outside, such as a disc to install from, a download, the app being updated,
or a choice. A `.wap` file reads it below its `INPUT` as `${input.<name>}`,
or as `input.<name>` where a whole expression is expected. A custom
instruction's parameters are [`PARAM`](param.md)s, not inputs.

```wrapp
INPUT <name> [--kind=<kind>] [<the kind's options>]… [--default=<value>]
```

```wrapp
INPUT installer --kind=host-relative-path    # wrappa build … --input installer=~/Downloads/putty.msi
INPUT launch-mode --one-of=direct,steam --default=direct
ADD ${input.installer} Resources/installer.msi
IF input.launch-mode == "steam"              # a whole expression: no ${…}
  …
END
```

| Option | Does |
| --- | --- |
| `--kind=<kind>` | What its value is, `text` by default, with that kind's options. |
| `--default=<value>` | Its value when nothing gives it one. |

> **Familiar with Docker?** An input is a Dockerfile's build argument: `INPUT`
> is `ARG`, and `wrappa build --input` is `docker build --build-arg`.

## Declaring one

- **An input has inherited scope**
  ([blocks-and-scope.md § "Inherited scope"](../blocks-and-scope.md#inherited-scope)),
  declared at the top level or in a stage. A step may come before it, but
  reading it there is an error. By convention, though nothing checks it, a
  stage's inputs come before its `CONST`s and `STATE`s: what it's given,
  then what it works out.
- **It's given by whoever runs the build**, even when declared in a
  `REGISTER` block, where it's declared in the stage using it. An
  instruction's parameters are [`PARAM`](param.md)s.
- **A module declares none**, as an importer can't give it values
  ([modules/overview.md](../../modules/overview.md#importing)). Its custom
  instructions still take parameters.
- **`--kind`** says what its value is, in the schema language every
  declaration's kind is written in ([types.md](../types.md)), with that kind's
  options (`--of=`, `--one-of=`, `--pattern=`): `text` unless it says
  otherwise ([Its value](#its-value)).
- **`--default=<value>`** is used when nothing gives the input a value, and
  must be of its kind. A relative `host-relative-path` default is in the
  `.wap` file's folder, as any path the `.wap` file writes is, and allows
  nothing: only what whoever runs the build gives does
  ([What it allows](#what-it-allows)).

## Giving one

- **Whoever runs the build gives the inputs of the file and its stages**, by
  name, one value for every `INPUT` of that name: `--input
  <name>=<value>` to `wrappa lint`, `plan` and `build` ([cli/plan.md](../../cli/plan.md)),
  or the [Swift API](../../swift-api.md).
- **Every input is given before the build starts**, and none is asked for
  while it runs: a build never asks anything
  ([cli/build.md § "wrappa build"](../../cli/build.md)). A game on several
  discs is given them all, so a caller with one drive copies each disc to the
  Mac before asking for the next, and gives the build the copies.
- **A value given always beats the default.**
- **One missing is an error only if the build reads it**: a target that never
  reads an input needn't be given it. The error is at the first line that
  reads it; a value that doesn't parse as the input's kind, at its
  `INPUT`.
- **One given that's declared but the target never reads is a warning**
  (only this one, not also that nothing reads it), not an error, as whether it's read can depend on the Mac building (an `IF` on
  `${platform.arch}`). One given that the file declares nowhere is an error,
  so a misspelt name doesn't go unnoticed.

## Its value

- **An input's kind is declared, never guessed from its value**, so
  `--input mode=/` is the text `/` unless `mode` is a `host-relative-path` input. Any
  kind of [types.md](../types.md) but a handle's can be an input's, as a
  handle isn't a value:
  - **`text`**, the default: the value as given.
  - **`number`, `integer`, `bool`, `list`, `object`, `any`**: the value given is read
    as JSON, and fails the plan if it doesn't parse or isn't of the kind.
    An object's fields are read with a `.` (`${input.game.app-id}`), or with
    brackets for a key worked out from another value
    (`${const.patches[param.id].url}`), and an `IF` tests whether a list
    holds an item with `HAS` (`IF input.patches HAS "taffy-sort"`,
    [value-expressions.md § "Expressions"](../value-expressions.md#expressions)).
  - **`host-relative-path`**: somewhere to read from, here a file or folder of the
    Mac's (a disc, a download, an app), never a URL (`file:///…` included).
    It must exist when the build is planned. So must each one a list or
    object input holds (`--kind=list --of=host-relative-path`), and each in a
    field of a kind a [`REGISTER KIND`](register.md#register-kind) declares,
    each allowing what it names as one given alone does. A relative one
    given on the command line, or as text through the Swift API, is from the
    current directory ([cli.md](../../cli.md)).
  - **`url`**: an `http` or `https` URL, or one in a registered scheme that
    downloads.
- **Every value is known when the build is planned**
  ([execution-model.md § "When a value is known"](../../execution-model.md#when-a-value-is-known)).
  An app never works one out.

## Using one

An input can be used wherever an instruction takes a value, as any `${…}` can
([value-expressions.md](../value-expressions.md)). It isn't special to any
instruction:

- **`STAGE update FROM ${input.previous}`** starts a stage from the app the
  input's path names, as a path written out would
  ([STAGE](stage.md)).
- **`ADD ${input.disc} …`** adds the folder it names, and
  `ADD ${input.disc}/setup.exe …` a file in it
  ([ADD](add.md)).

## What it allows

Giving a build a `host-relative-path` or `url` input allows it to reach what the input
names, as whoever runs the build chose it. An input of another kind allows
nothing, whatever its text looks like:

- **A `host-relative-path` input** may be read, and everything beneath it once fully
  resolved ([isolation.md § "Paths outside the app"](../../isolation.md#paths-outside-the-app)).
- **A `url` input** may be requested, and everything beneath it once
  resolved ([isolation.md § "Requests wrappa makes"](../../isolation.md#requests-wrappa-makes)).

## In a plan and a layer's key

- **A plan writes an input's value out in full**: a `host-relative-path` as the
  absolute path it is ([building/planning.md](../../building/planning.md)).
- **A step's key holds each input it reads**: a `host-relative-path` input by its
  fingerprint (a file's size and time, every entry beneath a folder), and any
  other by its value. So giving a different disc rebuilds from the first step
  that reads it
  ([building/what-builds-keep.md § "What a source adds to a key"](../../building/what-builds-keep.md#what-a-source-adds-to-a-key)).

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`missing-input`](../../check-ids.md#missing-input) | The target reads it, and neither `--input` nor `--default` gives it a value. |
| [`undeclared-input`](../../check-ids.md#undeclared-input) | An `--input` names no `INPUT` the file declares. |
| [`input-in-module`](../../check-ids.md#input-in-module) | An `INPUT` in a module, which is given params instead. |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | The value given isn't of its `--kind`. |

</details>
