# wrappa lint

```text
wrappa lint <file> [--target <stage>] [--input <name>=<value>]… [--allow-path <path>]… [--allow-net-req <url>]…
```

Checks a `.wap` file, and the [modules](../glossary.md#module) it uses, without
building it. The file is given by its path, never a folder. The options are
[`plan`](plan.md)'s. An error makes it fail (1); a warning doesn't.

```text
$ wrappa lint app.wap
app.wap:4:1: error[path-not-allowed]: /Users/you/stay-awake/stay-awake.sh is outside the app, and nothing allows reading it: allow it (--allow-path), pin it with --checksum, or give it as an input
```

Problems, warnings and notes are printed on stderr.

## What it checks

`wrappa lint` first checks the whole file, every [stage](../glossary.md#stage)
and branch, whether or not the target reaches it. Each rule is on the page of
the instruction or topic it belongs to, and each problem's
[check id](../cli.md#check-ids) is explained in [check-ids.md](../check-ids.md):

| Checked | Rules | Check ids |
| --- | --- | --- |
| Each line parses | [wrapp/syntax.md](../wrapp/syntax.md) | [Statements and syntax](../check-ids.md#statements-and-syntax) |
| Each statement's instruction exists, takes the [options](../glossary.md#option) and [arguments](../glossary.md#argument) it's given, and may be used where it is | [wrapp/instructions.md](../wrapp/instructions.md), [Body contexts](../wrapp/blocks-and-scope.md#body-contexts), [What may be computed when](../execution-model.md#what-may-be-computed-when) | [Statements and syntax](../check-ids.md#statements-and-syntax) |
| Each value is of the [kind](../glossary.md#kind) its place takes | [wrapp/types.md](../wrapp/types.md), [wrapp/value-expressions.md](../wrapp/value-expressions.md) | [Values and expressions](../check-ids.md#values-and-expressions) |
| Each name used is declared where it can be used, and declared once | [Scope](../wrapp/blocks-and-scope.md#scope), [The top level](../wrapp/blocks-and-scope.md#the-top-level) | [Declarations, variables and inputs](../check-ids.md#declarations-variables-and-inputs) |
| Each file named is there and may be read | [Paths outside the app](../isolation.md#paths-outside-the-app) | [Files and paths](../check-ids.md#files-and-paths) |
| Stages and `FROM` | [STAGE](../wrapp/instructions/stage.md), [FROM](../wrapp/instructions/from.md) | [Stages and FROM](../check-ids.md#stages-and-from) |
| Modules, and the params a `USE` gives | [modules/overview.md](../modules/overview.md), [USE](../wrapp/instructions/use.md) | [Modules](../check-ids.md#modules) |
| Custom instructions, and what they return | [REGISTER INSTRUCTION](../wrapp/instructions/register.md#register-instruction), [RETURN](../wrapp/instructions/return.md) | [Custom instructions](../check-ids.md#custom-instructions) |
| Downloads | [ADD](../wrapp/instructions/add.md), [Network access](../isolation.md#network-access) | [Downloads and ADD](../check-ids.md#downloads-and-add) |
| Programs, processes and mounts | [Programs a step uses](../isolation.md#programs-a-step-uses), [wrapp/processes-and-mounts.md](../wrapp/processes-and-mounts.md) | [Programs, processes and mounts](../check-ids.md#programs-processes-and-mounts) |
| Stores and locks, and their keys | [STORE](../wrapp/instructions/store.md), [LOCK](../wrapp/instructions/lock.md) | [Stores and locks](../check-ids.md#stores-and-locks) |
| Signals, their watchers and their data | [wrapp/variables-and-signals.md](../wrapp/variables-and-signals.md) | [Signals](../check-ids.md#signals) |
| The app and its launch | [APP](../wrapp/instructions/app.md), [LAUNCH](../wrapp/instructions/launch.md) | [The app](../check-ids.md#the-app), [Launch](../check-ids.md#launch) |

Checking the whole file leaves out what only a plan can know:

- **What isn't known without planning isn't checked.** That's the value of an
  input, a variable or a param, and `${platform.arch}` and `${platform.macos}`. A
  statement that reads one has the rest of it checked: in
  `ADD notes.txt Resources/${platform.arch}/`, `notes.txt` must be there.
- **A constant an `IF`'s condition reads isn't known in its branches**, as the
  branch may be there because of its value.
- **A file or URL is checked where a build's step reads it**: an `ADD`'s source,
  an `APP`'s icon, the source of a `RUN`'s or `MOUNT`'s bind mount, and the
  folder a `STAGE` is built `FROM`. In the body of a custom instruction, only
  an `ADD`'s is.
- **What an imported module's own steps read** must be there and allowed only
  where the target uses them, so a file needn't allow what it never uses.

### Planning the target

When the whole file has no error, `lint` plans the target too, as
[`wrappa plan`](plan.md) does, so a problem only a plan shows fails the check
rather than a build. The target is the [top level](../glossary.md#top-level)
without `--target`. Some checks need the plan: a path a `${…}` starts, one a
custom instruction writes, or one with a module's
[scheme](../glossary.md#path-scheme) (`wine://…`) is checked only in a stage
the target builds.

A target is checked but not planned when:

- it reads an [input](../glossary.md#input) `lint` isn't given;
- no `--target` is given and the file's top level builds nothing
  ([STAGE](../wrapp/instructions/stage.md)). It may be a module, which only a
  `USE` builds. `plan` and `build` fail such a file (`nothing-to-build`).

The plan is for the Mac `lint` runs on, as any plan is. The checks of the whole
file cover the branches for the other kind of Mac.

### Executable handlers

`lint` asks each [executable handler](../glossary.md#executable-handler) whether
it accepts each use of it: a
[code instruction](../glossary.md#code-instruction), a
[path scheme](../glossary.md#path-scheme)'s path, a command a runner takes, an
`EDIT` of a registered [editor](../glossary.md#editor), or a mount of a
[mount type](../glossary.md#mount-type).

- **It asks in the `lint` phase**, in stages it can't plan and `IF` branches a
  plan wouldn't take too, with what only a plan knows marked unknown
  ([extensions/protocol/actions.md § "The `lint` phase"](../extensions/protocol/actions.md#the-lint-phase)).
- **Where it plans, it asks again in the `plan` phase**, with the
  [variables](../glossary.md#variable) as they stand at each use. That covers code
  instructions, command runners, editors and a launch's mount types. So a Wine
  `RUN` with no `WINE::INSTALL` before it in the target's stages fails the
  check (`wine-not-installed`), as it fails a plan. A build's `RUN` or `START`
  whose options read an input `lint` isn't given is asked in the `lint` phase
  instead.
- **What a handler answers when planned is checked too**: its
  [steps](../glossary.md#step), needs, calls and downloads pass the checks the
  same written out would, and what it needs is allowed
  ([extensions/protocol/needs.md § "What it needs"](../extensions/protocol/needs.md#what-it-needs)).
- **A use that can't be checked is listed as unchecked**, as a `note:`, and
  doesn't fail the check. The handler can't check it without planning, or its
  program gave no [signature](../glossary.md#signature)
  ([extensions/executable-handlers.md § "Its signature"](../extensions/executable-handlers.md#its-signature)).

### Warnings

A warning doesn't stop a build. One is given for:

- a file given or imported whose name doesn't end in `.wap`
  ([`not-a-wap-file`](../check-ids.md#not-a-wap-file)). `lint` alone warns about
  it, as `plan` and `build` read any file;
- a stage's name written all in upper case
  ([`uppercase-name`](../check-ids.md#uppercase-name)), and a custom instruction
  named like one of wrappa's own from another body context
  ([`name-of-another-context`](../check-ids.md#name-of-another-context)). Using
  it where wrappa's own is taken is an error;
- where the target is planned, an `INPUT`, `CONST` or `VAR` nothing reads
  ([`unused-declaration`](../check-ids.md#unused-declaration)), and an input
  given with `--input` that the target never reads
  ([`unread-input`](../check-ids.md#unread-input));
- a line ending in a `\` that's part of a word
  ([`backslash-ends-word`](../check-ids.md#backslash-ends-word)), a `-` between
  two names without a space on each side
  ([`dash-between-names`](../check-ids.md#dash-between-names)), and a lower-case
  `as` ending a `START`'s raw command
  ([`lowercase-as`](../check-ids.md#lowercase-as));
- in a `LAUNCH` block, an `ON` that reads a variable set by an `ON` written below it
  for the same signal or variable
  ([`on-reads-var-set-below`](../check-ids.md#on-reads-var-set-below));
- an `APP --icon` outside the app that isn't an `.icns`
  ([`icon-not-icns`](../check-ids.md#icon-not-icns));
- `*` given as an allowed path or request
  ([`any-path-allowed`](../check-ids.md#any-path-allowed),
  [`any-request-allowed`](../check-ids.md#any-request-allowed));
- a store shared by `app-bundle-id`, other than a session store, with no
  `--key` ([`store-no-key`](../check-ids.md#store-no-key)), and a store's or
  `LOCK`'s key shared by `key` with no `.`
  ([`store-key-no-dot`](../check-ids.md#store-key-no-dot));
- two declarations of one store from different files, unless both give `--key`
  ([`store-in-two-files`](../check-ids.md#store-in-two-files));
- a file importing one module under two names
  ([`module-under-two-names`](../check-ids.md#module-under-two-names)), and a
  module's top-level steps and `FROM`, which never run when it's imported
  ([`module-top-level-step`](../check-ids.md#module-top-level-step));
- a top-level `APP` value or `LAUNCH` above the top level's `FROM` that the
  stage's replaces ([`overridden-by-from`](../check-ids.md#overridden-by-from));
- a named process or mount still alive at its stage's end
  ([`alive-at-stage-end`](../check-ids.md#alive-at-stage-end)), and a
  `RUN` with a `MOUNT` in its `WITH` while a process is alive
  ([`run-mount-while-alive`](../check-ids.md#run-mount-while-alive));
- whatever an executable handler warns of
  ([`handler-warning`](../check-ids.md#handler-warning)), such as a build's
  registry edit a launch's layer overrides
  ([`registry-edit-owned-at-launch`](../check-ids.md#registry-edit-owned-at-launch)).
