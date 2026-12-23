# Blocks and scope

A [**statement**](../glossary.md#statement) is one use of an instruction in
a `.wap` file, with the body it opens, if it opens one. A
[**context**](../glossary.md#context) is a kind of body: it says which
instructions may be used in it, and when its values must be known. A
[**block**](../glossary.md#block) is a statement with a body, up to its
`END`. A [**scope**](../glossary.md#scope) is where
something declared can be used. What a declaration's scope is depends on
its instruction, not on the block it's written in. There are two types:

- **Inherited scope**, which almost every declaration has, works like a
  Dockerfile's `ENV`. A declaration is part of what's being built when it's
  reached, not of the block it's written in. It can be used from there on,
  in the build's run order, and it's inherited by every stage built `FROM`
  that stage, and, from the top level, by the stages that run after it.
- **Lexical scope**, which a few listed things have, works the way scope
  does in most programming languages. A declaration belongs to the block
  it's written in and ends at that block's `END`.

Blocks are of two kinds:

- **A scope block** is `STAGE`, `REGISTER`'s or `SIGNAL`'s block. A stage's
  declarations are passed on to the stages built `FROM` it, a `REGISTER`
  block holds what its handler is given (a custom instruction's `PARAM`s,
  another handler's `${handler.…}`, and a command runner's `PARAM`s too),
  and a `SIGNAL` block its `PARAM`s.
- **A plain block** is `IF` (with `ELSE IF` and `ELSE`), `FOR`,
  `REPEAT … UNTIL`, `WHILE`, `TRY … ELSE`, `LAUNCH`'s block form,
  `LAYER-HINT` or `ON`. It only groups [statements](../glossary.md#statement): what's declared in it
  belongs to the stage, or top level, around it, except in a `LAUNCH` block,
  which runs when the app does and keeps its declarations to itself
  ([In a `LAUNCH` block](#in-a-launch-block)), and in a `FOR`, which declares
  nothing ([In a `FOR`](#in-a-for)).

The file's [**top level**](../glossary.md#top-level) is everything outside
every scope block.

```wrapp
INPUT patches --kind=list --of=text --default=[]  # the top level's
CONST install-dir = "Resources/game"

REGISTER INSTRUCTION patch            # a scope block
  PARAM id                            # lexical: ends at this block's END
  RUN ./patch.sh "${param.id}" "${const.install-dir}"
END

STAGE base                            # a scope block
  STATE mode = "direct"               # base's, and passed on through FROM
  IF input.patches HAS "taffy-sort"   # a plain block: no scope of its own
    SET mode = "patched"
    PATCH taffy-sort
  END
END

STAGE game FROM base
  RUN echo ${state.mode}              # base's mode, passed on through FROM
END
```

## Contexts

Which instructions a statement may use depends on its context, never on a
list of exceptions:

| A statement in… | May use… |
| --- | --- |
| the top level, a stage, a handler, a launch, an `ON`'s body | the build's and launch's instructions, as the table below says |
| a signature (the start of a `REGISTER INSTRUCTION`, `REGISTER COMMAND-RUNNER` or `SIGNAL` block, or of a module's top level) | [`PARAM`](instructions/param.md) |
| a signal (a `SIGNAL` block) | its signature's `PARAM`s, then `ON` naming its [watcher](../glossary.md#watcher), then [`FIELD`](instructions/field.md) (the data of a signal triggered by hand) |
| a kind (a `REGISTER KIND` block) | `FIELD` |

| Context | Opened by | Holds | Values known |
| --- | --- | --- | --- |
| the top level | the file | what a stage holds, `STAGE`, and one [`FROM`](instructions/from.md) | when planned |
| a stage | [`STAGE`](instructions/stage.md) | steps, declarations, records (`APP`, `LAUNCH`), processes and mounts (`START`, `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`), `TRIGGER`, `ON`, `USE`, `REGISTER`, and the plain blocks `IF`, `FOR` and `LAYER-HINT` | when planned |
| a handler | [`REGISTER`](instructions/register.md)'s block form | what a stage holds; a custom instruction's, what a stage holds or what a launch holds, as its body decides: one with a launch's only lines (`TRY`, `WHILE`, `REPEAT`, `BREAK`, or a launch's only instruction) is used only in a launch, one with a build's only lines (`ADD`, a record, `INPUT`, …) only in a build, and one line of each is an error | where it's used |
| a build's `ON` body | an `ON` in the top level, a stage or a handler | `TRIGGER`s, and `IF`s around them | when reached |
| a build's end | [`ON BUILD END`](instructions/on.md#on-build-end) in the top level, a stage or a handler | what a stage holds but declarations, `APP`, `LAUNCH`, `LAYER-HINT` and `ON` | when planned |
| a launch | a `LAUNCH` block ([The block form](instructions/launch.md#the-block-form)) | what a launch may run, including `REPEAT … UNTIL`, `WHILE`, `BREAK` and `TRY … ELSE`; never `LAUNCH`, `LAYER-HINT` or `STAGE` | when reached |
| a launch's `ON` body | an `ON` in a launch | what a launch holds, except `ON` | when reached |
| a signature | the start of a `REGISTER INSTRUCTION`, `REGISTER COMMAND-RUNNER` or `SIGNAL` block, or of a module's top level | `PARAM`s, before anything else in the block or file | when planned |
| a signal | [`SIGNAL`](instructions/signal.md)'s block form | its signature's `PARAM`s, then one `ON` naming its [watcher](../glossary.md#watcher), then any `FIELD`s | where it's [armed](../glossary.md#armed) |
| a kind | `REGISTER KIND` ([types.md](types.md)) | `FIELD`s | when planned |

When a value is known, and what may be computed then, is
[execution-model.md § "When a value is known"](../execution-model.md#when-a-value-is-known).

- **An instruction belongs to the contexts that take it.** `FIELD` used in
  a stage is an error (`wrong-context`), naming the contexts that take it.
  A custom instruction may share a name with one of the language's. In a
  context that takes the language's instruction, the name means the
  language's; in any other context, it means the custom one. Sharing a name
  is still a warning (`name-of-another-context`), so a module's element or
  field names never take a name from the language.
  **`PARAM` and `RETURN` are reserved** everywhere: no custom instruction
  may be named either.
- **`PARAM` is the signature context's**, written first in its block. In a
  body that opens with a signature, `PARAM` is always the signature's: one
  after another statement is `wrong-context`.
- **An instruction's signature lists the contexts it may be used in**, and
  `wrappa lint` checks each statement against its context. A code instruction's
  says `build` and/or `launch`, which wrappa expands to contexts: `build` to
  the top level, a stage and a handler, `launch` to a launch
  ([extensions/extension-protocol.md § "Signatures"](../extensions/extension-protocol.md#signatures)). A build-only step in
  a launch, or a `LAUNCH` block in another, is an error saying which
  contexts take it.
- **A plain block's body is the context around it**, narrowed by the
  block: an `IF` in a stage holds what a stage holds, one in a launch what
  a launch holds. A `LAYER-HINT` is never in an `ON`'s body, a launch or
  another `LAYER-HINT`, which keep no layers, and an `ON`'s body never holds
  an `ON`.
- **An `IF` is decided when its context's values are known**: while
  planning in a stage, each time it's reached in a launch or an `ON`'s body.
- **A custom instruction's body counts as written where it's used**: a
  `LAUNCH` block in its body, used in a `LAUNCH` block, is a `LAUNCH` inside
  a `LAUNCH`, and fails the plan the same way, naming the chain
  (`LAUNCH` › `SETUP` › `LAUNCH`).
- **An extension can add a context**, by giving its body's schema; its
  handler gets the body parsed and checked, never as raw text
  ([extensions/extension-points.md](../extensions/extension-points.md)).

## Scope blocks

| Block | Opened by | What it's for |
| --- | --- | --- |
| A stage | [`STAGE <name> [FROM <stage or path>]`](instructions/stage.md) | A tree that can be built on, copied from or built as the target |
| A handler | [`REGISTER <extension point> …`](../extensions/extension-points.md) | A custom instruction (`REGISTER INSTRUCTION <name>`), used by its name, with its `PARAM`s; or an unpacker's or path scheme's handler, with its `${handler.…}` |
| A signal | [`SIGNAL <name>`](instructions/signal.md) | A watcher, named, with the `PARAM`s it's given where it's armed |

- **A `STAGE` is written only at the top level**, outside every other block,
  so whether a stage exists never depends on an `IF`.
- **A `REGISTER` can be written at the top level, in a stage, or in another
  `REGISTER`'s block, but never inside an `IF`, a `FOR`, a `REPEAT`, a
  `WHILE` or a `TRY`**, as a `USE` can't be either
  ([modules/overview.md](../modules/overview.md)). So what a keyword means,
  and whether its line opens a body, never depends on a value
  ([execution-model.md § "What may be computed when"](../execution-model.md#what-may-be-computed-when)).
  It has inherited scope, as any declaration does: a stage can use what's registered in the top level before it runs, above it
  in the stage, or in a stage it's built `FROM`. One in a block is
  registered in the stage using that block
  ([In a `REGISTER` block](#in-a-register-block)).

## Plain blocks

| Block | Holds |
| --- | --- |
| [`IF`](instructions/if.md), `ELSE IF`, `ELSE` | Statements for some builds, or some launches, only |
| [`FOR <name> IN <list>`](instructions.md) | Statements run once for each item of a list known where it's reached ([In a `FOR`](#in-a-for)) |
| [`REPEAT` … `UNTIL <condition>`, `WHILE <condition>`](instructions.md) | Statements run again until, or while, a condition holds: in a launch only, as decided in [execution-model.md § "What may be computed when"](../execution-model.md#what-may-be-computed-when) |
| [`TRY` … `ELSE`](instructions.md) | Statements whose failure runs the `ELSE` branch instead of ending the launch: in a launch only |
| [`LAUNCH`](instructions/launch.md#the-block-form), as a block | Steps run when the app is opened, not by the build |
| [`LAYER-HINT`](instructions/layer-hint.md) | Steps, with a layer kept after the last of them and none inside |
| [`ON`](instructions/on.md) | Statements run each time a signal [triggers](../glossary.md#trigger): in a build only `TRIGGER`s, in a `LAUNCH` block what a launch may run ([states-and-signals.md § "Where `ON` can be written"](states-and-signals.md#where-on-can-be-written)) |
| [`ON BUILD END`](instructions/on.md#on-build-end) | Steps run once the target's last step has run, last-registered first, inherited through `FROM` |

- **What's declared in a plain block belongs to the stage, or top level,
  around it**: an `INPUT`, `CONST` or `STATE` declared in an `IF` branch or a
  `LAYER-HINT` can be used after the block's `END`
  ([In an `IF`](#in-an-if)).
- **`ELSE IF` and `ELSE` close the branch before them and open the next one**,
  in the same `IF`, which has one `END`. A `TRY`'s `ELSE` does the same;
  `ELSE IF` after a `TRY` is an error, and an `IF` is written inside its
  `ELSE` instead.

## Ending a block

- **`END` closes the innermost open block**, unless its signature names
  another closing word: `UNTIL <condition>` closes a `REPEAT`. A closing
  word, with what follows it on its line, belongs to the block's statement,
  not a statement of its own. A block left open at the end of a file is an
  error, naming the statement that opened it.
- **`wrappa fmt` indents each block's body two spaces**
  ([cli.md § "The style"](../cli.md#the-style)).

## Scope

Whether a declaration has inherited or lexical scope depends only on what
declares it:

| Scope | Declared by |
| --- | --- |
| [Inherited scope](#inherited-scope) | Every declaration not listed below: `INPUT`, `CONST`, `STATE` (and `SET`), `STORE`, `LOCK`, `SIGNAL`, `REGISTER`, `USE`, the names of a started process and a mount (`START … AS <name>`, `MOUNT … AS <name>`), and the name a custom instruction's returned handle is given where it's used (`<instruction> … AS <name>`) |
| [Lexical scope](#lexical-scope) | `PARAM`; what a handler is given, `${handler.…}`; a `FOR`'s name; a returned handle's name in the body that returns it; a failure, `${error.…}`, in a `TRY`'s `ELSE` |

Where a declaration is written never changes its type of scope. A `CONST`
in a custom instruction's block still has inherited scope, so it's made in
the stage using the instruction ([In a `REGISTER` block](#in-a-register-block)).

### Inherited scope

Docker's `ENV` is the model. An `ENV` in a stage is there for the rest of that
stage, and for every stage built `FROM` it, but not for a stage that only copies
from it (`COPY --from`). A declaration with inherited scope behaves the same
way:

- **It's made in the stage being built when it's reached**, or at the top
  level. That's the stage it's written in, even inside a plain block (an `IF`
  branch, a `LAYER-HINT`), except in a `REGISTER` block, which is
  reached in each stage that uses its handler
  ([In a `REGISTER` block](#in-a-register-block)).
- **It can be used below it, in the build's run order**, at the top level
  as in a stage. A stage's statements are a sequence: first what its
  `FROM` stage did, then its own body, top to bottom. A step may come before
  an `INPUT`, but if it reads that input it's an error, as it would be if
  the `INPUT` were never written.
- **`STAGE … FROM <stage>` passes on everything the stage had at its end**,
  as well as its tree: its declarations, and what it inherited in turn. The
  top level's own [`FROM`](instructions/from.md) passes on the same, where
  it's reached in the default build, to the top level alone: another stage
  starts from the top level's own declarations.
  - **`ADD stage://<stage>/<path>` takes only files**, as Docker's
    `COPY --from` does. None of that stage's declarations come with them.
  - **`FROM <path>` passes on no declarations**, as the folder it names
    isn't a `.wap` file's stage.
- **A state is one [handle](../glossary.md#handle), with one value along
  the build's run order**, as a variable in a script is. Which stages can
  name it is scoped, as for any declaration: the stage that declares it and
  the stages built from it, or every stage for a top-level one. A `SET`
  changes that one state, and a step reads what the last `SET` the build
  ran left it as, in whichever stage it ran. The run order is fixed by the
  target
  ([states-and-signals.md § "The run order"](states-and-signals.md#the-run-order)),
  so what a step reads is known when planned, and the same in every build
  of that target.

  ```wrapp
  STATE arch = "arm64"

  STAGE prefix32
    STATE prefix-arch = "win32"   # its own: no sibling can name it
    SET arch = "x86_64"           # the shared one, for whatever runs after this
  END
  ```

  A stage that wants a value of its own declares a state of its own; one
  that wants its context's value reads a shared one. Which is meant is
  written down, not implied by where the stage sits.
- **A stage starts from the top level as it stands where the stage runs**,
  a difference from Docker: it's as if each stage were built `FROM` the top
  level's declarations, but not its tree. With a `--target`, the top level
  has run to its end, without a tree, before the first stage runs; without
  one, a stage runs at the top-level step or `FROM` that needs it, and
  sees only what the top level has declared and set above that statement
  ([The top level](#the-top-level)). Reading a top-level declaration that
  isn't there yet is an error `wrappa lint` reports whether or not a target
  is given, as the same `.wap` file can be built either way:

  ```wrapp
  CONST version = "1.2"
  ADD stage://build/openttd MacOS/   # without a target, build runs here
  CONST flags = "--fast"

  STAGE build
    RUN make VERSION=${const.version}   # "1.2"
    RUN make ${const.flags}             # an error: flags is declared below the step that needs build
  END
  ```

  ```wrapp
  STATE mode = "a"
  RUN echo ${state.mode}    # "a", built without a target; skipped with one
  SET mode = "b"
  STAGE s
    RUN echo ${state.mode}  # "b", built with --target=s: the top level runs first
  END
  ```

- **The top level's own steps are a sequence too**: one sees only the
  top-level declarations above it, and a state as it stands there.
- **The order stages are written in never matters.** What a stage has comes
  from its `FROM` chain and the top level where it runs, not from the stages
  written above it. A stage can be named anywhere in the file, built on or
  added from by a stage or step above or below it, which lets `wrappa fmt`
  move stages ([The top level](#the-top-level)). A stage that builds on or
  adds from itself, directly or through others, is an error, reported
  once, at the first `STAGE` of the cycle in the file, naming the chain. Stages run in
  an order that depends only on the target, never on where they're written
  ([states-and-signals.md § "The run order"](states-and-signals.md#the-run-order)).
- **Every value a build's steps read is known when planned**
  ([execution-model.md § "When a value is known"](../execution-model.md#when-a-value-is-known)),
  as a build's `ON` may only trigger signals, never `SET` a state
  ([states-and-signals.md § "Where `ON` can be written"](states-and-signals.md#where-on-can-be-written)).

#### In an `IF`

- **The same name may be declared in each branch of one `IF`**, as only one
  branch is taken: `IF platform.arch == "arm64"`, `CONST wine = "wine-arm64"`,
  `ELSE`, `CONST wine = "wine-x86"`. That isn't declaring it twice.
- **One declared only in a branch that isn't taken** has no value, so using
  it is an error when the build is planned, as reading a state before
  anything has set it is.

#### In a `FOR`

```wrapp
FOR patch IN input.patches
  RUN ./patch.sh "${const.patch}"
END
```

- **Its name is read as `${const.<name>}`**, the item of the pass being run,
  from its line to its `END`, where it ends: it has lexical scope. A name an
  outer `CONST` already has is an error, as nothing is shadowed
  ([Finding a name](#finding-a-name)).
- **Its body may not declare anything**, an error, as a declaration there
  would be made again on each pass.

#### In a `REPEAT`, `WHILE` or `TRY`

- **A `REPEAT`'s or `WHILE`'s body may not declare anything**, an error, as
  a `FOR`'s may not: each pass would declare it again.
- **A `TRY`'s body and its `ELSE` may**, as each runs at most once.

#### In a `LAUNCH` block

A `LAUNCH` block is written in a stage, or at the top level, but runs when
the app is opened, after the whole build. A line reads what was declared and
set before it *ran*, so:

- **A launch starts from the build's end**: with everything the target has at
  its end, and each state at its value there, as if the block were written
  after the target's last line. A `LAUNCH` block in a stage the target is
  built `FROM` reads the target's values, not those at the `LAUNCH` line,
  and a launch may read what's declared below its `LAUNCH` line: the rule
  against reading from below is the build's
  ([The top level](#the-top-level)), not the launch's.
- **What it declares is the launch's own** (it may declare a `CONST`,
  `STATE` or `SIGNAL`), read below it in the launch. The build never sees
  it, and a stage built `FROM` this one doesn't inherit it.
- **One in a custom instruction's body finds names where the instruction is
  defined**, as the body does, never the using stage's own, with their values
  at the build's end.
- **After an `IF` or a `TRY` in it, a name is read only if every branch
  declares it**, an `IF` with an `ELSE`, or a `TRY`'s body and its `ELSE`: one
  only some declare may have no value, so reading it is an error
  (`declared-in-branch-not-taken`).
- **A process the build defines can't be named in it**: by the time the app
  runs, it has run, or never will.

([instructions.md § "The block form"](instructions/launch.md#the-block-form))

### Lexical scope

A lexical declaration belongs to the block it's written in and ends at that
block's `END`. It's never passed on, through `FROM` or anything else.

These have it:

- **`PARAM`** declares a parameter of a custom instruction, a signal or a
  command runner, in its signature ([Contexts](#contexts),
  [instructions.md](instructions.md)), which can be used only in that block.
  It also declares a parameter of a module, at the start of its top level,
  given on `USE`, which can be used anywhere in the module's file
  ([modules/overview.md § "Its params"](../modules/overview.md#its-params)).
  A module's `PARAM`s are options only, and values only, never a handle.
  A `PARAM` of a handle's kind (`--kind=process`) is a handle in the body,
  under its name ([value-expressions.md](value-expressions.md)).
- **`${handler.…}`** is what an unpacker's, path scheme's or command runner's
  handler is given
  ([extensions/extension-points.md](../extensions/extension-points.md)), which
  can be used only in that handler's block. Nothing declares it: the extension
  point says what it holds.
- **A `FOR`'s name**, read as `${const.<name>}` until its `END`
  ([In a `FOR`](#in-a-for)).
- **A returned handle's name in the body that returns it**
  ([Returning a handle](#returning-a-handle)).
- **`${error.…}`**, a failure, read only in the `ELSE` of a `TRY`
  ([value-expressions.md](value-expressions.md)).

```wrapp
REGISTER INSTRUCTION add-icon
  PARAM file
  PARAM name --option --default=app
  ADD ${param.file} Resources/${param.name}.icns
  APP --icon=Resources/${param.name}.icns
END

ADD-ICON assets/openttd.icns
ADD-ICON assets/openttd-hd.icns --name=openttd-hd
```

- **A `${param.…}` or `${handler.…}` is the innermost block's.** In a
  `REGISTER` block inside another, the inner block reads its own first, then
  the outer block's, as a nested function does in most languages, and a
  block in a module reads the module's own params last: the closest
  `PARAM` of a name is the one read. An
  instruction a block only uses has `PARAM`s of its own, which the block
  can't read.
- **A value from where it's used reaches the body only as a parameter**:
  `PATCH ${const.default-patch}` reads `${const.default-patch}` where `PATCH`
  is used, and the body reads it as `${param.id}`.

### In a `REGISTER` block

A `REGISTER` block holds a handler: a custom instruction's body, or an
unpacker's, path scheme's or command runner's. It holds what a stage holds
([Contexts](#contexts)), and each declaration in it has its scope, as anywhere
else. The block is planned where its handler is used, as if it were written
there. This section says "the instruction", but an unpacker's, path scheme's or
command runner's handler works the same way, used by the step it handles:

- **A `PARAM` or `${handler.…}` is the block's own**, lexically
  ([Lexical scope](#lexical-scope)).
- **A declaration with inherited scope is made in the stage using the instruction**,
  where it's used, as if it were written there. The using stage can read it
  after that line, and it's passed on through `FROM`, as any of the stage's
  own is. One in a body used at the top level is the top level's.

  ```wrapp
  REGISTER INSTRUCTION install-wine
    PARAM version --option --default=11.0
    CONST wine-bin = "SharedSupport/wine-${param.version}/bin"
    ADD --unpack https://example.com/wine-${param.version}.tar.xz SharedSupport/
  END

  STAGE game
    INSTALL-WINE
    RUN ${const.wine-bin}/wine --version   # declared in game by INSTALL-WINE
  END
  ```

- **So using it twice in one stage declares its names twice**, which is an
  error ([Finding a name](#finding-a-name)), unless what it declares can be
  declared again: a store or lock whose declarations agree
  ([STORE](instructions/store.md)). The same goes for using it in a stage and in a
  stage built `FROM` that one. What it returns is the exception
  ([Returning a handle](#returning-a-handle)).

What the body reads comes from where the instruction is defined, not from
where it's used:

- **Its `PARAM`s, and what its own body declares above** the line reading
  it.
- **The declarations with inherited scope in scope where it's defined**: those above
  the `REGISTER` in its stage (and what that stage inherited), or, for one
  defined at the top level, the top level as a stage sees it.
- **Never the using stage's own.** A stage that uses `PATCH` can't hand it a
  value by declaring one with the same name. It gives it as a parameter.

A state is the one difference between a name and its value. The name is
found where the instruction is defined, as above, but a state has one value
along the build's run order ([Inherited scope](#inherited-scope)), and the
body reads it as it stands where the instruction is used:

```wrapp
STATE mode = "a"

REGISTER INSTRUCTION show-mode
  RUN echo ${state.mode}
END

STAGE game
  SET mode = "b"
  SHOW-MODE                 # "b": the state's value where SHOW-MODE is used
END
```

What its body records (its `APP`, its `LAUNCH`) belongs to the stage
using it, and its steps change that stage's tree.

- **An instruction its body uses is found where the instruction is defined**,
  as a value is, **then where it's used**, as the body is planned as if
  written there. So two instructions registered one after the other can use
  each other, and a body using itself, directly or through others, is the error
  [execution-model.md § "What may be computed when"](../execution-model.md#what-may-be-computed-when)
  describes, rather than a name not found. `lint` checks such a use where the
  instruction is used, as it's planned.
- **A module's instruction declares its names under the module's name**, as
  the importer names the module's things: `TOOLS::SETUP`, whose body declares
  `CONST bin`, declares `${tools::const.bin}` in the stage using it
  ([Finding a name](#finding-a-name)).

#### Returning a handle

A custom instruction can make something for its caller to name, a
started process or a signal, and return it with `RETURN`, the last statement of
its body; the caller names it with `AS`
([instructions.md](instructions.md)):

```wrapp
REGISTER INSTRUCTION server
  # the body's own name
  START Resources/server/run --port=8123 AS server
  RETURN server
END

STAGE game
  SERVER AS api       # declares api in game
  SERVER AS admin     # and admin: server is never declared in game
END
```

- **A returned handle's name in the body is the body's own**, lexically.
  Only the caller's `AS` name is declared in the using stage, with inherited
  scope, so an instruction whose only declaration is what it returns can be
  used any number of times in one stage.
- **What else its body declares keeps inherited scope**, as above, so using
  it twice declares that twice, an error.

### Finding a name

- **A `${param.…}` or `${handler.…}` is looked up in the block it's written
  in**, then the blocks around it. A name with inherited scope is looked up
  in what the stage has at that point: its `FROM` chain, the top level as it stood when the
  stage started, and its own declarations above.
- **A name with inherited scope is declared once in what a stage has.**
  Declaring a name the stage already has, whether its own, inherited through
  `FROM`, or the top level's, is an error, so nothing is ever shadowed. A state
  is changed with `SET`, not declared again. Two stages that don't build on each
  other may each declare the same name. A `FOR`'s name follows the same rule:
  one a `CONST` around it already has is an error.
- **An unpacker or command runner, or a path scheme's short form, declares no
  name**, so registering several that match the same thing isn't declaring
  anything twice: the newest that matches is used
  ([extensions/extension-points.md § "Which one is
  used"](../extensions/extension-points.md#which-one-is-used)).
- **Naming or reading something undeclared is an error everywhere**, in any
  branch, whether the build takes it or not.
- **A module's are its own.** The importer uses them through the module's
  name (`${wine::const.bin}`, `WINE::INSTALL`), or as its own with
  `USE … DIRECTLY` ([modules/overview.md](../modules/overview.md#its-namespace)).
- **A store or lock is the same one wherever it's declared**: its
  retention, sharing and [store key](../glossary.md#store-key) say which it
  is ([STORE](instructions/store.md)), and declaring it in a stage, a module or an
  instruction's body only says where its name can be used. Two declarations
  of one store must agree.

- **A stage built `FROM` a module's stage inherits what that stage
  declares and registers under the module's name**, as the importer already
  names the module's things: `STAGE game FROM wine::macfixes-11.23-build4` has
  `${wine::state.drives}`, `WINE::INSTALL` and `wine::prefix-data`, never
  `${state.drives}`. Its handlers, being the module's, still name them by
  their short names. A module imported `DIRECTLY` has no name, so a stage
  built from one of its stages inherits its things as its own.

## The top level

Steps at the top level, outside every stage, are the file's own build.
They're what makes the simplest `.wap` file:

<!-- lint-clean -->
```wrapp
ADD --chmod=755 --checksum=sha256:4c13… https://example.com/tool MacOS/
LAUNCH MacOS/tool
```

How the top level runs with and without a [tree](../glossary.md#tree) is
[execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree);
what it means for scope is here.

- **Without a `--target`, the top level is the build**: one stage, starting
  from an empty tree, or from a stage or folder its
  [`FROM`](instructions/from.md) names, and able to add from any stage
  (`ADD stage://<stage>/<path>`). Its statements run in the order written,
  as one sequence, wherever they are among the stages. A stage it needs,
  directly or through others, runs at the statement that needs it, a step
  or its `FROM`, and sees the top level as it stands there: what's declared
  or set below that statement isn't there yet.
- **With a `--target`, the top level runs first, without a tree**, so
  everything it declares, sets and records is in place before the first
  stage runs, as Docker's `ARG`s before the first `FROM` are. Every stage
  starts from it, its own statements winning over it. The build then makes
  that stage and the stages it needs, as Docker does.
  - **What runs a process or changes the tree is skipped**: the steps
    (`ADD`, `RUN`, `EDIT`), and `START`, `STOP`, `WAIT`, `MOUNT` and
    `UNMOUNT`. So is `FROM`, so no stage starts from what it passes on, and
    a statement that takes effect may not read a name only `FROM` gives,
    with or without a target.
  - **Everything else takes effect, in the run order**: declarations, `SET`,
    `IF`, `USE`, `REGISTER`, `APP` and `LAUNCH`. An `ON` listens, its body only triggering
    signals, as a build's always does. A signal with no parameters declared
    there, and so armed there, whose watcher reads the tree (a `FILE` path)
    is an error, with or without a target
    ([states-and-signals.md § "Declaring a signal"](states-and-signals.md#declaring-a-signal)).
- **Reading a top-level declaration from below where it's declared is an
  error `wrappa lint` reports, whether or not a target is given**, as the
  same `.wap` file can be built either way. That's a step reading one
  declared below it, or a stage reading one declared below the step or
  `FROM` that needs it ([Inherited scope](#inherited-scope)).
- **A file with no stage whose top level has a `LAUNCH` and no step builds
  an app that runs a program already on the Mac**, from an empty tree, as a
  Dockerfile of `FROM` and `CMD` builds an image that adds no files.
  `APP --default-id=com.example.stay-awake` and
  `LAUNCH /usr/bin/caffeinate -d` alone make an app.
- **A top level with a `FROM` has something to build**, with steps or
  none: `FROM bass` alone builds what `--target bass` does.
- **Any other file with no top-level steps can't be built without a
  `--target`**, as an empty Dockerfile can't be. In a file with stages, a
  top-level `LAUNCH` is only the stages' default. This differs from Docker,
  which builds the last stage: here a stage is built only when it's asked
  for, by `--target`, by the top level's `FROM`, or by what builds on or
  copies from it.
- **A module's top level runs once, without a tree**, the first time the
  build reaches a `USE` of it: its declarations and `SET`s take effect, its
  steps and `FROM` never run, and its `APP`s and `LAUNCH`es are its own
  default build's, never the importer's. `wrappa lint` warns about its
  top-level steps and `FROM` ([modules/overview.md](../modules/overview.md)).
- **`wrappa fmt` moves every stage above the top level's `FROM`**, or,
  with none, above its first step, so the stages come before what builds
  on them, as a Dockerfile's do. Where a stage is written doesn't change what it does, as
  it sees the top level where it runs, not where it's written, and the top
  level's own order is kept, so this never changes what anything reads
  ([cli.md § "The style"](../cli.md#the-style)).
- **They're a sequence**: one sees only the top-level declarations above it,
  and a state as it stands there ([Inherited scope](#inherited-scope)).
