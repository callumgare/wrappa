# Check ids

Every problem wrappa reports carries the id of the check that found it
([cli.md § "Check ids"](cli.md#check-ids)). Each section here says what one
id means, shows a `.wap` file with that mistake, and then the fix. Some
mistakes can't be shown by linting one `.wap` file alone: those only `plan`,
`build` or `fmt` report, and those that need a `--target`, an input, a flag,
a second file or an executable handler. Their sections say when the problem
is reported instead.

The ids are grouped by area. An id's "Raised by" line links the pages whose
Errors table lists it. One with no such line belongs to no one instruction: any
statement, value or handler can raise it.

| Area | Check ids |
| --- | --- |
| [Statements and syntax](#statements-and-syntax) | [`unknown-instruction`](#unknown-instruction), [`unknown-option`](#unknown-option), [`missing-option`](#missing-option), [`repeated-option`](#repeated-option), [`wrong-argument-count`](#wrong-argument-count), [`unexpected-as`](#unexpected-as), [`unexpected-assignment`](#unexpected-assignment), [`missing-assignment`](#missing-assignment), [`wrong-context`](#wrong-context), [`unclosed-body`](#unclosed-body), [`unexpected-end`](#unexpected-end), [`unexpected-with`](#unexpected-with), [`words-after-end`](#words-after-end), [`words-after-closing`](#words-after-closing), [`missing-until`](#missing-until), [`unclosed-quote`](#unclosed-quote), [`unclosed-bracket`](#unclosed-bracket), [`bad-dollar`](#bad-dollar), [`too-deep`](#too-deep), [`bad-name`](#bad-name), [`uppercase-name`](#uppercase-name), [`equals-without-spaces`](#equals-without-spaces), [`backslash-ends-word`](#backslash-ends-word), [`lowercase-as`](#lowercase-as), [`dash-between-names`](#dash-between-names), [`then-without-statement`](#then-without-statement), [`then-opens-block`](#then-opens-block) |
| [Values and expressions](#values-and-expressions) | [`wrong-kind`](#wrong-kind), [`bad-expression`](#bad-expression), [`escaped-quote`](#escaped-quote), [`number-too-large`](#number-too-large), [`wrong-operand`](#wrong-operand), [`divide-by-zero`](#divide-by-zero), [`missing-key`](#missing-key), [`value-not-text`](#value-not-text), [`value-not-quotable`](#value-not-quotable), [`escaped-value`](#escaped-value), [`value-in-unsupported-quoting`](#value-in-unsupported-quoting), [`value-in-comment`](#value-in-comment), [`bad-pattern`](#bad-pattern), [`known-when-reached`](#known-when-reached) |
| [Declarations, states and inputs](#declarations-states-and-inputs) | [`undeclared-name`](#undeclared-name), [`declared-twice`](#declared-twice), [`declared-in-branch-not-taken`](#declared-in-branch-not-taken), [`kind-needed`](#kind-needed), [`unknown-kind`](#unknown-kind), [`state-not-set`](#state-not-set), [`unused-declaration`](#unused-declaration), [`missing-input`](#missing-input), [`undeclared-input`](#undeclared-input), [`unread-input`](#unread-input) |
| [Files and paths](#files-and-paths) | [`file-missing`](#file-missing), [`not-a-file`](#not-a-file), [`not-a-wap-file`](#not-a-wap-file), [`path-not-allowed`](#path-not-allowed), [`any-path-allowed`](#any-path-allowed), [`two-editors`](#two-editors), [`create-with-glob`](#create-with-glob) |
| [Stages and FROM](#stages-and-from) | [`stage-cycle`](#stage-cycle), [`nothing-to-build`](#nothing-to-build), [`unknown-target`](#unknown-target), [`from-twice`](#from-twice), [`from-below-step`](#from-below-step), [`read-only-through-from`](#read-only-through-from), [`overridden-by-from`](#overridden-by-from) |
| [Modules](#modules) | [`unknown-module`](#unknown-module), [`module-cycle`](#module-cycle), [`module-name-needed`](#module-name-needed), [`input-in-module`](#input-in-module), [`module-values-differ`](#module-values-differ), [`module-under-two-names`](#module-under-two-names), [`module-top-level-step`](#module-top-level-step), [`checksum-mismatch`](#checksum-mismatch) |
| [Custom instructions](#custom-instructions) | [`recursive-instruction`](#recursive-instruction), [`not-written-out`](#not-written-out), [`name-of-another-context`](#name-of-another-context), [`name-taken-by-wrappa`](#name-taken-by-wrappa), [`return-not-last`](#return-not-last), [`missing-return`](#missing-return), [`ambiguous-return`](#ambiguous-return), [`too-many-steps`](#too-many-steps) |
| [Handlers and registrations](#handlers-and-registrations) | [`refused`](#refused), [`handler-failed`](#handler-failed), [`handler-unusable`](#handler-unusable), [`handler-warning`](#handler-warning), [`not-one-process-step`](#not-one-process-step), [`unlisted-downloads-at-launch`](#unlisted-downloads-at-launch), [`signal-schemas-differ`](#signal-schemas-differ), [`reserved-name`](#reserved-name), [`reserved-option`](#reserved-option), [`bad-capture`](#bad-capture), [`scheme-no-match`](#scheme-no-match), [`handler-cycle`](#handler-cycle), [`runner-on-later-line`](#runner-on-later-line) |
| [The app](#the-app) | [`no-app-id`](#no-app-id), [`reserved-app-id`](#reserved-app-id), [`app-store-needs-executable`](#app-store-needs-executable), [`app-store-session`](#app-store-session), [`icon-not-icns`](#icon-not-icns) |
| [Downloads and ADD](#downloads-and-add) | [`request-not-allowed`](#request-not-allowed), [`any-request-allowed`](#any-request-allowed), [`mirror-without-checksum`](#mirror-without-checksum), [`mirror-not-a-download`](#mirror-not-a-download), [`download-needs-a-name`](#download-needs-a-name), [`unpack-not-a-file`](#unpack-not-a-file), [`accept-license-without-unpack`](#accept-license-without-unpack) |
| [Programs, processes and mounts](#programs-processes-and-mounts) | [`program-not-found`](#program-not-found), [`needs-command-line-tools`](#needs-command-line-tools), [`developer-tool-by-path`](#developer-tool-by-path), [`not-alive`](#not-alive), [`started-twice`](#started-twice), [`alive-at-stage-end`](#alive-at-stage-end), [`run-mount-while-alive`](#run-mount-while-alive), [`mounts-collide`](#mounts-collide) |
| [Stores and locks](#stores-and-locks) | [`kept-store-in-build`](#kept-store-in-build), [`rebuild-without-store`](#rebuild-without-store), [`store-key-needed`](#store-key-needed), [`bad-store-key`](#bad-store-key), [`store-key-no-dot`](#store-key-no-dot), [`store-no-key`](#store-no-key), [`session-shared-by-key`](#session-shared-by-key), [`lock-shared-differently`](#lock-shared-differently), [`store-declared-differently`](#store-declared-differently), [`store-in-two-files`](#store-in-two-files) |
| [Signals](#signals) | [`missing-watcher`](#missing-watcher), [`manual-trigger-with-params`](#manual-trigger-with-params), [`manual-trigger-only`](#manual-trigger-only), [`not-a-process-signal`](#not-a-process-signal), [`armed-twice`](#armed-twice), [`event-outside-on`](#event-outside-on), [`unknown-field`](#unknown-field), [`top-level-watcher-reads-tree`](#top-level-watcher-reads-tree), [`signal-and-state-share-name`](#signal-and-state-share-name), [`on-reads-state-set-below`](#on-reads-state-set-below) |
| [Launch](#launch) | [`no-launch`](#no-launch), [`launch-and-executable`](#launch-and-executable), [`launch-writes-app`](#launch-writes-app), [`launch-edit-outside-stores`](#launch-edit-outside-stores), [`mount-type-not-at-launch`](#mount-type-not-at-launch) |
| [Wine and Rosetta](#wine-and-rosetta) | [`wine-not-installed`](#wine-not-installed), [`feature-missing`](#feature-missing), [`prefix-not-created`](#prefix-not-created), [`wine-alive`](#wine-alive), [`registry-edit-owned-at-launch`](#registry-edit-owned-at-launch), [`rosetta-helper-missing`](#rosetta-helper-missing) |
| [Formatting and unfinished features](#formatting-and-unfinished-features) | [`signature-unknown`](#signature-unknown), [`not-yet-supported`](#not-yet-supported) |

## Statements and syntax

How a statement is written: its instruction, options, bodies, quotes and names.

### `unknown-instruction`

A keyword that isn't an instruction in scope.

<!-- expect: unknown-instruction -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
CMD /usr/bin/caffeinate -d   # CMD is Docker's; wrappa's is LAUNCH
```

The fix: use wrappa's own instruction, `LAUNCH`.

<!-- lint-clean -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
LAUNCH /usr/bin/caffeinate -d
```

### `unknown-option`

An option the instruction doesn't take. For a `RUN` or `START`, it's an option neither the instruction nor the command runner that runs its command takes, naming the runner, or one given to a command no runner runs itself ([extensions/extension-points.md § "Its options"](extensions/extension-points.md#its-options)). It's also a setting a mount's type doesn't have, or an option on a registered watcher other than `ON`'s own ([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](extensions/extension-points.md#register-mount-type), [§ "REGISTER WATCHABLE"](extensions/extension-points.md#register-watchable)).

Raised by: [`EDIT`](wrapp/instructions/edit.md), [`MOUNT`](wrapp/instructions/mount.md), [`PARAM`](wrapp/instructions/param.md), [`RUN`](wrapp/instructions/run.md), [`START`](wrapp/instructions/start.md), [`TRIGGER`](wrapp/instructions/trigger.md) and [`USE`](wrapp/instructions/use.md).

<!-- expect: unknown-option -->
```wrapp
APP --title="Stay Awake" --default-id=com.example.stay-awake   # APP's is --name
LAUNCH /usr/bin/caffeinate -d
```

The fix: use the option `APP` has, `--name`.

<!-- lint-clean -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
LAUNCH /usr/bin/caffeinate -d
```

### `missing-option`

An option the instruction needs, not given, or a setting a mount's type needs; or a block `REGISTER UNPACKER` with neither `--extension` nor `--magic` ([extensions/extension-points.md § "REGISTER UNPACKER"](extensions/extension-points.md#register-unpacker)), or a block `REGISTER COMMAND-RUNNER` without `--match` ([extensions/extension-points.md § "Its forms"](extensions/extension-points.md#its-forms)).

Raised by: [`MOUNT`](wrapp/instructions/mount.md), [`PARAM`](wrapp/instructions/param.md), [`RUN`](wrapp/instructions/run.md), [`TRIGGER`](wrapp/instructions/trigger.md) and [`USE`](wrapp/instructions/use.md).

<!-- expect: missing-option -->
```wrapp
APP --name="DOSBox Staging" --default-id=com.example.dosbox-staging
RUN mkdir -p Resources && touch Resources/dosbox.conf
EDIT Resources/dosbox.conf   # EDIT needs an editor's option
LAUNCH /usr/bin/true
```

The fix: give `EDIT` an editor's option, here `--ini`.

<!-- lint-clean -->
```wrapp
APP --name="DOSBox Staging" --default-id=com.example.dosbox-staging
RUN mkdir -p Resources && touch Resources/dosbox.conf
EDIT Resources/dosbox.conf --ini=sdl.fullscreen=true
LAUNCH /usr/bin/true
```

### `repeated-option`

An option given twice that may be given once.

<!-- expect: repeated-option -->
```wrapp
APP --name="Stay Awake" --name="Keep Awake" --default-id=com.example.stay-awake   # --name twice
LAUNCH /usr/bin/caffeinate -d
```

The fix: give `--name` once.

<!-- lint-clean -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
LAUNCH /usr/bin/caffeinate -d
```

### `wrong-argument-count`

Too few or too many arguments. It's also a [`STOP`](wrapp/instructions/stop.md) with no name outside an `ON` in a `WITH`, an `ON OUTPUT` that says nothing to look for, and an `ON QUIET` naming no signals outside a `WITH` or in one with no other event to listen to.

Raised by: [`ON`](wrapp/instructions/on.md), [`PARAM`](wrapp/instructions/param.md) and [`STOP`](wrapp/instructions/stop.md).

<!-- expect: wrong-argument-count -->
```wrapp
APP "Stay Awake" --default-id=com.example.stay-awake   # APP takes no arguments
LAUNCH /usr/bin/caffeinate -d
```

The fix: give the name as `--name`.

<!-- lint-clean -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
LAUNCH /usr/bin/caffeinate -d
```

### `unexpected-as`

An `AS <name>` on a statement whose instruction makes nothing to name.

<!-- expect: unexpected-as -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake AS app   # APP makes nothing to name
LAUNCH /usr/bin/caffeinate -d
```

The fix: remove the `AS`.

<!-- lint-clean -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
LAUNCH /usr/bin/caffeinate -d
```

### `unexpected-assignment`

An ` = <expression>` on a statement whose instruction takes none (`APP --name=OpenTTD = 1`).

<!-- expect: unexpected-assignment -->
```wrapp
INPUT edition = "cd"   # INPUT's default is --default
RUN mkdir -p Resources && echo ${input.edition} > Resources/edition.txt
LAUNCH /usr/bin/true
```

The fix: give the default as `--default`.

<!-- lint-clean -->
```wrapp
INPUT edition --default=cd
RUN mkdir -p Resources && echo ${input.edition} > Resources/edition.txt
LAUNCH /usr/bin/true
```

### `missing-assignment`

No ` = <expression>` on a statement whose instruction needs one (`CONST`, `SET`).

Raised by: [`SET`](wrapp/instructions/set.md).

<!-- expect: missing-assignment -->
```wrapp
CONST version   # a CONST needs its value
RUN mkdir -p Resources && echo ${const.version} > Resources/version.txt
LAUNCH /usr/bin/true
```

The fix: give the `CONST` its value.

<!-- lint-clean -->
```wrapp
CONST version = "2.9.1"
RUN mkdir -p Resources && echo ${const.version} > Resources/version.txt
LAUNCH /usr/bin/true
```

### `wrong-context`

An instruction used in a [body context](glossary.md#body-context) that doesn't take it, naming those that do: a `FIELD` in a stage, a `PARAM` that isn't first, a `STAGE` inside another block, or a `REGISTER` or `USE` inside an `IF` or a loop. It's also a `REGISTER TOOL` anywhere but a file's top level ([extensions/extension-points.md § "REGISTER TOOL"](extensions/extension-points.md#register-tool)), a launch-only block in a build, a `${store.<name>}` read outside a `LAUNCH` block, or a `LAUNCH` block in a launch. It's a declaration in a `FOR`, `REPEAT` or `WHILE` body, or a `BREAK` outside a loop. It's an instruction a launch doesn't take reached through a custom instruction used in one, naming the chain (`LAUNCH › SETUP › ADD`). It's a `FROM` anywhere but the top level outside every block, as a stage names its base in its `STAGE` line instead. It's a `FAIL` or a `READY` outside an `ON` in a `WITH`, and an `ON OUTPUT`, `ON EXIT` or `ON WINDOW` outside a `WITH`.

Raised by: [`BREAK`](wrapp/instructions/break.md), [`FAIL`](wrapp/instructions/fail.md), [`FIELD`](wrapp/instructions/field.md), [`FOR`](wrapp/instructions/for.md), [`FROM`](wrapp/instructions/from.md), [`LAUNCH`](wrapp/instructions/launch.md), [`ON`](wrapp/instructions/on.md), [`PARAM`](wrapp/instructions/param.md), [`READY`](wrapp/instructions/ready.md), [`REGISTER`](wrapp/instructions/register.md), [`REPEAT`](wrapp/instructions/repeat.md), [`SET`](wrapp/instructions/set.md), [`SIGNAL`](wrapp/instructions/signal.md), [`STAGE`](wrapp/instructions/stage.md), [`TRY`](wrapp/instructions/try.md), [`USE`](wrapp/instructions/use.md), [`WHILE`](wrapp/instructions/while.md) and [Stores](wrapp/stores.md).

<!-- expect: wrong-context -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
RUN mkdir -p Resources
LAUNCH
  LAUNCH /usr/bin/caffeinate -d   # a launch takes no LAUNCH
END
```

The fix: start the program with the block's `RUN`.

<!-- lint-clean -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
RUN mkdir -p Resources
LAUNCH
  RUN /usr/bin/caffeinate -d
END
```

### `unclosed-body`

A body left open at the end of the file, naming the line that opened it. A `RUN` or `START` with no command on its line opens one ([wrapp/syntax.md § "A command as a block"](wrapp/syntax.md#a-command-as-a-block)).

<!-- expect: unclosed-body -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
IF platform.arch == "arm64"   # no END closes it
  LAUNCH /usr/bin/caffeinate -d
```

The fix: close the `IF` with `END`.

<!-- lint-clean -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
IF platform.arch == "arm64"
  LAUNCH /usr/bin/caffeinate -d
END
```

### `unexpected-end`

An `END`, or a closing line, with no body open that it closes.

Raised by: [`TRY`](wrapp/instructions/try.md).

<!-- expect: unexpected-end -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
LAUNCH /usr/bin/caffeinate -d
END   # no body is open
```

The fix: remove the `END`, as a `LAUNCH <program>` opens no body.

<!-- lint-clean -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
LAUNCH /usr/bin/caffeinate -d
```

### `unexpected-with`

A `WITH` that isn't the second part of a `RUN`'s or `START`'s block ([wrapp/syntax.md § "`WITH`: what's attached to a statement"](wrapp/syntax.md#with-whats-attached-to-a-statement)). The likeliest cause is a command written on the statement's own line, which has no block for the `WITH` to be part of.

Raised by: [`RUN`](wrapp/instructions/run.md) and [`START`](wrapp/instructions/start.md).

<!-- expect: unexpected-with -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
RUN mkdir -p Resources
WITH   # the RUN's command is on its line, so it has no block
  ON EXIT THEN STOP
END
LAUNCH /usr/bin/caffeinate -d
```

The fix: put the command on a line of its own.

<!-- lint-clean -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
RUN
  mkdir -p Resources
WITH
  ON EXIT THEN STOP
END
LAUNCH /usr/bin/caffeinate -d
```

### `words-after-end`

Anything except a comment after `END` on its line.

<!-- expect: words-after-end -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
IF platform.arch == "arm64"
  LAUNCH /usr/bin/caffeinate -d
END IF   # END takes no words after it
```

The fix: end the block with `END` alone.

<!-- lint-clean -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
IF platform.arch == "arm64"
  LAUNCH /usr/bin/caffeinate -d
END
```

### `words-after-closing`

Anything except a comment after `ELSE`, or an `=`, `AS` or command on `ELSE IF` or `UNTIL`.

<!-- expect: words-after-closing -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
RUN mkdir -p Resources
IF platform.arch == "arm64"
  LAUNCH /usr/bin/caffeinate -d
ELSE LAUNCH /usr/bin/caffeinate -di   # the LAUNCH belongs on the next line
END
```

The fix: put the `LAUNCH` in the `ELSE`'s body, on a statement of its own.

<!-- lint-clean -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
RUN mkdir -p Resources
IF platform.arch == "arm64"
  LAUNCH /usr/bin/caffeinate -d
ELSE
  LAUNCH /usr/bin/caffeinate -di
END
```

### `missing-until`

A `REPEAT` closed by `END`: it closes only with `UNTIL <condition>`.

Raised by: [`REPEAT`](wrapp/instructions/repeat.md).

<!-- expect: missing-until -->
```wrapp
APP --name="DOSBox Staging" --default-id=com.example.dosbox-staging
RUN mkdir -p Resources
LAUNCH
  STATE attempt = 0
  REPEAT
    SET attempt = state.attempt + 1
    RUN "Resources/DOSBox Staging.app/Contents/MacOS/dosbox"
  END   # REPEAT closes with UNTIL
END
```

The fix: close the `REPEAT` with `UNTIL` and a condition.

<!-- lint-clean -->
```wrapp
APP --name="DOSBox Staging" --default-id=com.example.dosbox-staging
RUN mkdir -p Resources
LAUNCH
  STATE attempt = 0
  REPEAT
    SET attempt = state.attempt + 1
    RUN "Resources/DOSBox Staging.app/Contents/MacOS/dosbox"
  UNTIL state.attempt >= 3
END
```

### `unclosed-quote`

A quote with no closing quote on its line; or, in a [command written as a block](wrapp/syntax.md#a-command-as-a-block), a quote or a heredoc still open at its `END`.

<!-- expect: unclosed-quote -->
```wrapp
APP --name="Stay Awake --default-id=com.example.stay-awake   # the name's quote isn't closed
LAUNCH /usr/bin/caffeinate -d
```

The fix: close the quote.

<!-- lint-clean -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
LAUNCH /usr/bin/caffeinate -d
```

### `unclosed-bracket`

A `[`, `{` or `${` with no matching close.

<!-- expect: unclosed-bracket -->
```wrapp
CONST name = "Stay Awake"
APP --default-id=com.example.stay-awake --name=${const.name
LAUNCH /usr/bin/caffeinate -d
```

The fix: close the `${` with `}`.

<!-- lint-clean -->
```wrapp
CONST name = "Stay Awake"
APP --default-id=com.example.stay-awake --name=${const.name}
LAUNCH /usr/bin/caffeinate -d
```

### `bad-dollar`

A `$` followed by neither `{` nor `$`, outside a raw command.

<!-- expect: bad-dollar -->
```wrapp
APP --name=Stay$Awake --default-id=com.example.stay-awake   # $ before a letter
LAUNCH /usr/bin/caffeinate -d
```

The fix: write the `$` itself as `$$`.

<!-- lint-clean -->
```wrapp
APP --name=Stay$$Awake --default-id=com.example.stay-awake
LAUNCH /usr/bin/caffeinate -d
```

### `too-deep`

Blocks nested more than 64 deep, modules importing each other more than 64 deep, an expression or a value given nesting more than 64 deep, or an expression joining more than 1000 operators, which wrappa doesn't read.

Reported where the nesting passes the limit, such as at the 65th `[` of a list written 65 deep (`CONST deep = [[[…1…]]]`), which no example here shows whole.

### `bad-name`

A name a `STAGE`, `REGISTER INSTRUCTION` or `USE … AS` defines that breaks its rule: an ASCII letter, then ASCII letters, digits and the punctuation the rule lists, and a module's never `app` ([wrapp/syntax.md § "Names' rules"](wrapp/syntax.md#names-rules)). It's also a `REGISTER KIND` name that breaks an instruction's rule, or is one of wrappa's own kinds (`text`, `process`, …) ([wrapp/instructions/register.md § "REGISTER KIND"](wrapp/instructions/register.md#register-kind)), or a `REGISTER PATH-SCHEME` name under two characters, which a drive letter (`C:`) would be read as.

Raised by: [`REGISTER INSTRUCTION`](wrapp/instructions/register.md#register-instruction), [`REGISTER KIND`](wrapp/instructions/register.md#register-kind) and [`STAGE`](wrapp/instructions/stage.md).

<!-- expect: bad-name -->
```wrapp
STAGE 2nd-disc   # a name starts with a letter
  RUN mkdir -p Resources
  LAUNCH /usr/bin/true
END
RUN mkdir -p Resources
LAUNCH /usr/bin/true
```

The fix: start the name with a letter.

<!-- lint-clean -->
```wrapp
STAGE disc-2
  RUN mkdir -p Resources
  LAUNCH /usr/bin/true
END
RUN mkdir -p Resources
LAUNCH /usr/bin/true
```

### `uppercase-name`

A warning: a stage's name written all in upper case, as an instruction is ([wrapp/syntax.md § "Names' rules"](wrapp/syntax.md#names-rules)).

Raised by: [`STAGE`](wrapp/instructions/stage.md).

<!-- expect: uppercase-name -->
```wrapp
STAGE TOOLS   # reads as an instruction
  RUN mkdir -p Resources
END
STAGE game FROM tools
  LAUNCH /usr/bin/true
END
RUN mkdir -p Resources
LAUNCH /usr/bin/true
```

The fix: write the stage's name in lower case.

<!-- lint-clean -->
```wrapp
STAGE tools
  RUN mkdir -p Resources
END
STAGE game FROM tools
  LAUNCH /usr/bin/true
END
RUN mkdir -p Resources
LAUNCH /usr/bin/true
```

### `equals-without-spaces`

A word with an `=` in it where an `=` alone was likely meant (`STATE foo={bar: 4}`).

Raised by: [`STATE`](wrapp/instructions/state.md).

<!-- expect: equals-without-spaces -->
```wrapp
STATE volume={music: 4}   # one word, so no value
RUN mkdir -p Resources
LAUNCH MacOS/openttd
```

The fix: put a space on each side of the `=`.

<!-- lint-clean -->
```wrapp
STATE volume = {music: 4}
RUN mkdir -p Resources
LAUNCH MacOS/openttd
```

### `backslash-ends-word`

A warning: a line ending in a `\` that's part of a word, in case a continuation was meant.

<!-- expect: backslash-ends-word -->
```wrapp
RUN mkdir -p Resources
EDIT Resources/putty.ini --ini=Paths.Dir=C:\PuTTY\
LAUNCH MacOS/putty
```

The fix: end the word without the `\`, as `C:\PuTTY` names the same folder.

<!-- lint-clean -->
```wrapp
RUN mkdir -p Resources
EDIT Resources/putty.ini --ini=Paths.Dir=C:\PuTTY
LAUNCH MacOS/putty
```

### `lowercase-as`

A warning: a lower-case `as` ending a `START`'s raw command, in case quotes were meant.

Raised by: [`START`](wrapp/instructions/start.md).

<!-- expect: lowercase-as -->
```wrapp
RUN mkdir -p Resources
# names the process draft
START say Save as draft
LAUNCH MacOS/stay-awake
```

The fix: quote the words, so `as` stays one of them.

<!-- lint-clean -->
```wrapp
RUN mkdir -p Resources
START say "Save as draft" AS speech
STOP speech
LAUNCH MacOS/stay-awake
```

### `dash-between-names`

A warning: a `-` between two names without a space on each side, which is part of a name rather than subtraction (`state.total-state.done`).

<!-- expect: dash-between-names -->
```wrapp
STATE total = 5
STATE done = 2
CONST left = state.total-state.done   # one name, total-state
RUN echo ${const.left}
LAUNCH MacOS/openttd
```

The fix: put a space on each side of the `-`.

<!-- lint-clean -->
```wrapp
STATE total = 5
STATE done = 2
CONST left = state.total - state.done
RUN echo ${const.left}
LAUNCH MacOS/openttd
```

### `then-without-statement`

A `THEN` with no statement after it on its line ([wrapp/syntax.md § "`THEN`: a body of one statement"](wrapp/syntax.md#then-a-body-of-one-statement)).

Raised by: [`ON`](wrapp/instructions/on.md).

<!-- expect: then-without-statement -->
```wrapp
SIGNAL changed ON MANUAL TRIGGER
STATE phase = "copying"
ON STATE CHANGE phase THEN   # the statement is on the next line
  TRIGGER changed
SET phase = "done"
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

The fix: write the statement after the `THEN`, or leave `THEN` out and close the body with `END`.

<!-- lint-clean -->
```wrapp
SIGNAL changed ON MANUAL TRIGGER
STATE phase = "copying"
ON STATE CHANGE phase THEN TRIGGER changed
SET phase = "done"
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

### `then-opens-block`

A statement after a `THEN` that opens a block, which has no line of its own to close.

Raised by: [`ON`](wrapp/instructions/on.md).

<!-- expect: then-opens-block -->
```wrapp
SIGNAL finished ON MANUAL TRIGGER
STATE phase = "copying"
ON STATE CHANGE phase THEN IF state.phase == "done"   # an IF is a block
  TRIGGER finished
END
SET phase = "done"
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

The fix: write the `ON` as a block, or its condition as `--when`.

<!-- lint-clean -->
```wrapp
SIGNAL finished ON MANUAL TRIGGER
STATE phase = "copying"
ON STATE CHANGE phase --when=${state.phase == "done"} THEN TRIGGER finished
SET phase = "done"
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

## Values and expressions

Expressions, kinds, and values read into text or a raw command.

### `wrong-kind`

A value that isn't of its slot's kind: a condition that isn't `true` or `false`, or a `FOR`'s list that isn't a list. It's also a `PARAM` given a value of another kind (or a handle of another kind, a handle's with a `--default`, or a lock, stage or mount read as `${param.<name>}`), or a `RETURN` of another kind of handle than its `--kind` or its other branches'. It's a mount of a type that's no mount type (or, for `RUN --mount`, with no `type=`), or a launch's watched `store://` path whose `..` leaves its store's folder. It's a `REGISTER UNPACKER --magic` that isn't hex or a `--separator` that isn't one character. It's a path a registered scheme resolves to a download where a path in the app is taken, or a path in the app that leaves it. It's a declarative scheme's plain path where something is read from, as the wine module's Windows paths are refused there too ([modules/wine/drives-and-links.md § "Windows paths"](modules/wine/drives-and-links.md#windows-paths)). It's a code instruction's declared download or bind source only a block scheme downloads ([extensions/extension-points.md § "Resolving"](extensions/extension-points.md#resolving)).

Raised by: [`ADD`](wrapp/instructions/add.md), [`CONST`](wrapp/instructions/const.md), [`FIELD`](wrapp/instructions/field.md), [`FOR`](wrapp/instructions/for.md), [`IF`](wrapp/instructions/if.md), [`INPUT`](wrapp/instructions/input.md), [`MOUNT`](wrapp/instructions/mount.md), [`ON`](wrapp/instructions/on.md), [`PARAM`](wrapp/instructions/param.md), [`REGISTER KIND`](wrapp/instructions/register.md#register-kind), [`REPEAT`](wrapp/instructions/repeat.md), [`RETURN`](wrapp/instructions/return.md), [`RUN`](wrapp/instructions/run.md), [`SET`](wrapp/instructions/set.md), [`STATE`](wrapp/instructions/state.md), [`TRIGGER`](wrapp/instructions/trigger.md), [`WHILE`](wrapp/instructions/while.md) and [Wine: paths, drives and links](modules/wine/drives-and-links.md).

<!-- expect: wrong-kind -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
RUN mkdir -p Resources && echo "Keeps the Mac awake" > Resources/about.txt
IF platform.arch   # text, not true or false
  LAUNCH /usr/bin/caffeinate -d
END
```

The fix: compare the text, which makes a condition.

<!-- lint-clean -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
RUN mkdir -p Resources && echo "Keeps the Mac awake" > Resources/about.txt
IF platform.arch == "arm64"
  LAUNCH /usr/bin/caffeinate -d
END
```

### `bad-expression`

An expression that doesn't parse: an operand or operator out of place, a bracket not closed, `=` where `==` was meant, a key given twice ([wrapp/value-expressions.md § "Expressions"](wrapp/value-expressions.md#expressions)).

Raised by: [`IF`](wrapp/instructions/if.md).

<!-- expect: bad-expression -->
```wrapp
INPUT fullscreen --kind=bool --default=false
IF input.fullscreen = true   # = assigns
  RUN mkdir -p Resources/fullscreen
END
LAUNCH MacOS/dosbox
```

The fix: compare with `==`.

<!-- lint-clean -->
```wrapp
INPUT fullscreen --kind=bool --default=false
IF input.fullscreen == true
  RUN mkdir -p Resources/fullscreen
END
LAUNCH MacOS/dosbox
```

### `escaped-quote`

A `\"` in an expression's quoted text, where a quote is `""` ([wrapp/syntax.md § "After `=`"](wrapp/syntax.md#after-)).

<!-- expect: escaped-quote -->
```wrapp
CONST title = "The \"Stay Awake\" app"
APP --name=${const.title}
RUN mkdir -p Resources
LAUNCH MacOS/stay-awake
```

The fix: write the quote twice.

<!-- lint-clean -->
```wrapp
CONST title = "The ""Stay Awake"" app"
APP --name=${const.title}
RUN mkdir -p Resources
LAUNCH MacOS/stay-awake
```

### `number-too-large`

A whole number of ±2^53 or beyond, which a value can't keep exactly ([wrapp/types.md § "Values"](wrapp/types.md#values)).

<!-- expect: number-too-large -->
```wrapp
CONST serial = 9007199254740993   # past 2^53
RUN mkdir -p Resources && echo ${const.serial} > Resources/serial.txt
LAUNCH /usr/bin/true
```

The fix: write the number as text.

<!-- lint-clean -->
```wrapp
CONST serial = "9007199254740993"
RUN mkdir -p Resources && echo ${const.serial} > Resources/serial.txt
LAUNCH /usr/bin/true
```

### `wrong-operand`

An operator given operands it doesn't take (`1 + "a"`), or a key read from a value that has none: nothing is converted. [Text a watcher found](wrapp/states-and-signals.md#text-a-watcher-found) is text here too, until a signal's `FIELD` gives it a kind.

<!-- expect: wrong-operand -->
```wrapp
CONST width = 800
CONST size = const.width + "x600"   # a number and a text
RUN echo ${const.size}
LAUNCH MacOS/openttd
```

The fix: give `+` two texts, with the number written as text.

<!-- lint-clean -->
```wrapp
CONST width = "800"
CONST size = const.width + "x600"
RUN echo ${const.size}
LAUNCH MacOS/openttd
```

### `divide-by-zero`

A `/` or `%` by zero.

<!-- expect: divide-by-zero -->
```wrapp
CONST columns = 0
CONST width = 800 / const.columns   # columns is 0
RUN echo ${const.width}
LAUNCH MacOS/openttd
```

The fix: divide by a number that isn't zero.

<!-- lint-clean -->
```wrapp
CONST columns = 2
CONST width = 800 / const.columns
RUN echo ${const.width}
LAUNCH MacOS/openttd
```

### `missing-key`

A key an object doesn't have, or a position past a list's end.

<!-- expect: missing-key -->
```wrapp
CONST size = {width: 800}
RUN echo ${const.size.height}   # no key height
LAUNCH MacOS/openttd
```

The fix: give the object the key.

<!-- lint-clean -->
```wrapp
CONST size = {width: 800, height: 600}
RUN echo ${const.size.height}
LAUNCH MacOS/openttd
```

### `value-not-text`

A list or object read into text: a word with `${…}` and anything else in it, a quoted text, a `LAUNCH`'s argument.

<!-- expect: value-not-text -->
```wrapp
CONST versions = ["2.8", "2.9"]
CONST title = "ScummVM ${const.versions}"   # a list in text
RUN echo ${const.title}
LAUNCH MacOS/scummvm
```

The fix: read one item of the list.

<!-- lint-clean -->
```wrapp
CONST versions = ["2.8", "2.9"]
CONST title = "ScummVM ${const.versions[1]}"
RUN echo ${const.title}
LAUNCH MacOS/scummvm
```

### `value-not-quotable`

A list inside the shell's quotes, anything but a number inside its `((…))`, or an object anywhere, read into a raw command ([wrapp/syntax.md § "A raw command"](wrapp/syntax.md#a-raw-command)).

Raised by: [`RUN`](wrapp/instructions/run.md).

<!-- expect: value-not-quotable -->
```wrapp
CONST size = {width: 800, height: 600}
RUN echo ${const.size}   # an object in a command
LAUNCH MacOS/openttd
```

The fix: read its keys into the command one at a time.

<!-- lint-clean -->
```wrapp
CONST size = {width: 800, height: 600}
RUN echo ${const.size.width}x${const.size.height}
LAUNCH MacOS/openttd
```

### `escaped-value`

A `${…}` straight after a `\` in a raw command, which the shell would read together.

<!-- expect: escaped-value -->
```wrapp
CONST folder = "games"
RUN mkdir -p Resources && echo mount c C:\${const.folder} > Resources/autoexec.txt
LAUNCH /usr/bin/true
```

The fix: quote the `\`, so the value follows a quote.

<!-- lint-clean -->
```wrapp
CONST folder = "games"
RUN mkdir -p Resources && echo mount c 'C:\'${const.folder} > Resources/autoexec.txt
LAUNCH /usr/bin/true
```

### `value-in-unsupported-quoting`

A `${…}` in a raw command inside `$'…'`, `$"…"`, backticks, a heredoc or the shell's own `$${…}`, straight after a `$$`, or after quotes the shell may read in more than one way: nothing says how to quote it there.

<!-- expect: value-in-unsupported-quoting -->
```wrapp
CONST app = "ScummVM.app"
RUN mkdir -p Resources && echo `basename ${const.app} .app` > Resources/name.txt
LAUNCH /usr/bin/true
```

The fix: use `$(…)` in place of backticks.

<!-- lint-clean -->
```wrapp
CONST app = "ScummVM.app"
RUN mkdir -p Resources && echo $(basename ${const.app} .app) > Resources/name.txt
LAUNCH /usr/bin/true
```

### `value-in-comment`

A `${…}` in a raw command's shell comment, which a line break in the value would end.

<!-- expect: value-in-comment -->
```wrapp
CONST version = "2.9.1"
RUN mkdir -p Resources && echo ScummVM > Resources/version.txt   # for ScummVM ${const.version}
LAUNCH /usr/bin/true
```

The fix: move the value out of the comment.

<!-- lint-clean -->
```wrapp
CONST version = "2.9.1"
RUN mkdir -p Resources && echo ${const.version} > Resources/version.txt   # for ScummVM
LAUNCH /usr/bin/true
```

### `bad-pattern`

A `--pattern` that isn't a regular expression, as ICU reads one ([wrapp/types.md § "Kinds"](wrapp/types.md#kinds)), or a `REGISTER PATH-SCHEME`'s or `REGISTER COMMAND-RUNNER`'s `--match` or `--short` that isn't one.

<!-- expect: bad-pattern -->
```wrapp
REGISTER COMMAND-RUNNER --match=^(dosbox\s --to="Resources/DOSBox Staging.app/Contents/MacOS/dosbox "   # ( isn't closed
RUN mkdir -p Resources
LAUNCH /usr/bin/true
```

The fix: write a regular expression with no group left open.

<!-- lint-clean -->
```wrapp
REGISTER COMMAND-RUNNER --match=^dosbox\s --to="Resources/DOSBox Staging.app/Contents/MacOS/dosbox "
RUN mkdir -p Resources
LAUNCH /usr/bin/true
```

### `known-when-reached`

A value known only when reached (a started process's `${process.…}`) where its slot takes one known when planned ([execution-model.md § "When a value is known"](execution-model.md#when-a-value-is-known), [wrapp/states-and-signals.md § "Known when planning"](wrapp/states-and-signals.md#known-when-planning)). The slot may be a build's step, or its `SET`, or a kind's option, even in a launch ([wrapp/types.md § "Kinds"](wrapp/types.md#kinds)). It may be a one-program `LAUNCH`'s program, or an argument of it reading anything known when reached except `${platform.…}`. It may be a launch's `store://` path whose store's name is read from a value (`store://${state.s}/x`, [wrapp/paths.md § "`store://`"](wrapp/paths.md#store)). It may be a step or call a code instruction's use in a launch answered with that holds an unknown ([extensions/protocol/messages.md § "At launch"](extensions/protocol/messages.md#at-launch)). It may be a declarative command runner's `--match` that reaches into such a value in a launch's command ([extensions/extension-points.md § "Its forms"](extensions/extension-points.md#its-forms)).

Raised by: [`LAUNCH`](wrapp/instructions/launch.md) and [`SET`](wrapp/instructions/set.md).

<!-- expect: known-when-reached -->
```wrapp
RUN /usr/bin/true
LAUNCH Resources/${platform.arch}/scummvm   # the program is worked out when the app is opened
```

The fix: run the program from a `LAUNCH` block, whose `RUN` may work its program out.

<!-- lint-clean -->
```wrapp
RUN /usr/bin/true
LAUNCH
  RUN Resources/${platform.arch}/scummvm
END
```

## Declarations, states and inputs

Names declared and read, states, and the inputs a build is given.

### `undeclared-name`

A value read (`${…}`, or a name in an expression) that names nothing declared above it, or a `SET` of something that isn't a state. It's also a `${handler.…}` outside a `REGISTER` block, or of a field its extension point doesn't give, or a path whose scheme no registration names ([wrapp/paths.md § "Paths with a scheme"](wrapp/paths.md#paths-with-a-scheme)).

Raised by: [`APP`](wrapp/instructions/app.md), [`PARAM`](wrapp/instructions/param.md) and [`SET`](wrapp/instructions/set.md).

<!-- expect: undeclared-name -->
```wrapp
RUN mkdir -p ${const.games}   # no CONST games
LAUNCH MacOS/scummvm
```

The fix: declare it above the statement that reads it.

<!-- lint-clean -->
```wrapp
CONST games = "Resources/games"
RUN mkdir -p ${const.games}
LAUNCH MacOS/scummvm
```

### `declared-twice`

A name declared where it's declared already ([wrapp/blocks-and-scope.md § "Inherited scope"](wrapp/blocks-and-scope.md#inherited-scope)).

Raised by: [`CONST`](wrapp/instructions/const.md), [`FOR`](wrapp/instructions/for.md), [`PARAM`](wrapp/instructions/param.md), [`REGISTER INSTRUCTION`](wrapp/instructions/register.md#register-instruction), [`REGISTER KIND`](wrapp/instructions/register.md#register-kind), [`RETURN`](wrapp/instructions/return.md), [`SIGNAL`](wrapp/instructions/signal.md) and [`STATE`](wrapp/instructions/state.md).

<!-- expect: declared-twice -->
```wrapp
CONST width = 800
CONST width = 640   # width again
RUN echo ${const.width}
LAUNCH MacOS/openttd
```

The fix: give the second its own name.

<!-- lint-clean -->
```wrapp
CONST width = 800
CONST small-width = 640
RUN echo ${const.width} ${const.small-width}
LAUNCH MacOS/openttd
```

### `declared-in-branch-not-taken`

A value read that's declared only in an `IF` branch the build doesn't take, so has no value ([wrapp/blocks-and-scope.md § "In an `IF`"](wrapp/blocks-and-scope.md#in-an-if)).

Raised by: [`IF`](wrapp/instructions/if.md).

<!-- expect: declared-in-branch-not-taken -->
```wrapp
INPUT online --kind=bool --default=false
IF input.online
  CONST port = 3979
END
RUN echo ${const.port}   # the IF isn't taken
LAUNCH MacOS/openttd
```

The fix: declare it in every branch, so whichever is taken gives it a value.

<!-- lint-clean -->
```wrapp
INPUT online --kind=bool --default=false
IF input.online
  CONST port = 3979
ELSE
  CONST port = 0
END
RUN echo ${const.port}
LAUNCH MacOS/openttd
```

### `kind-needed`

A `STATE` or `CONST` whose kind its value can't say (`null`, an empty list, items of differing kinds) given no `--kind`, or a `STATE` with neither ([wrapp/types.md § "A state's or constant's kind"](wrapp/types.md#a-states-or-constants-kind)).

Raised by: [`CONST`](wrapp/instructions/const.md) and [`STATE`](wrapp/instructions/state.md).

<!-- expect: kind-needed -->
```wrapp
CONST games = []   # a list of what?
RUN echo ${const.games}
LAUNCH MacOS/scummvm
```

The fix: say its kind with `--kind`, and its items' with `--of`.

<!-- lint-clean -->
```wrapp
CONST games --kind=list --of=text = []
RUN echo ${const.games}
LAUNCH MacOS/scummvm
```

### `unknown-kind`

A `--kind` or `--of` naming no kind.

Raised by: [`FIELD`](wrapp/instructions/field.md), [`REGISTER KIND`](wrapp/instructions/register.md#register-kind) and [`STATE`](wrapp/instructions/state.md).

<!-- expect: unknown-kind -->
```wrapp
INPUT fullscreen --kind=boolean --default=false   # wrappa's is bool
RUN echo ${input.fullscreen}
LAUNCH MacOS/dosbox
```

The fix: name one of wrappa's kinds.

<!-- lint-clean -->
```wrapp
INPUT fullscreen --kind=bool --default=false
RUN echo ${input.fullscreen}
LAUNCH MacOS/dosbox
```

### `state-not-set`

A state read before anything has set it.

Raised by: [`STATE`](wrapp/instructions/state.md).

<!-- expect: state-not-set -->
```wrapp
STATE volume --kind=number
RUN echo ${state.volume}   # nothing has set it
LAUNCH MacOS/openttd
```

The fix: give it a value before it's read.

<!-- lint-clean -->
```wrapp
STATE volume = 80
RUN echo ${state.volume}
LAUNCH MacOS/openttd
```

### `unused-declaration`

A warning: an `INPUT`, `CONST` or `STATE` nothing in the file reads.

Raised by: [`STATE`](wrapp/instructions/state.md).

<!-- expect: unused-declaration -->
```wrapp
CONST width = 800   # nothing reads it
RUN mkdir -p Resources
LAUNCH MacOS/openttd
```

The fix: read it, or remove it.

<!-- lint-clean -->
```wrapp
CONST width = 800
RUN echo ${const.width}
LAUNCH MacOS/openttd
```

### `missing-input`

An input the target reads that nothing gives a value: no `--input`, no default ([INPUT § "Giving one"](wrapp/instructions/input.md#giving-one)).

Raised by: [`INPUT`](wrapp/instructions/input.md).

Reported by `wrappa plan` and `wrappa build`. `wrappa lint` checks a target that reads an input given no value without planning it, so doesn't report it.

```wrapp
INPUT disc --kind=any-path
RUN echo ${input.disc}
LAUNCH MacOS/dosbox
```

```sh
$ wrappa plan app.wap
app.wap:2:12: error[missing-input]: input.disc is read here, but nothing gives it a value: give it with --input disc=<value>, or give its INPUT a --default
```

### `undeclared-input`

An input given that the `.wap` file declares nowhere.

Raised by: [`INPUT`](wrapp/instructions/input.md).

Reported by `wrappa lint`, `wrappa plan` and `wrappa build`, when given an `--input`.

```wrapp
INPUT fullscreen --kind=bool --default=false
RUN echo ${input.fullscreen}
LAUNCH MacOS/dosbox
```

```sh
$ wrappa lint app.wap --input full-screen=true
error[undeclared-input]: --input full-screen is given, but the .wap file declares no INPUT full-screen: it declares fullscreen
```

### `unread-input`

A warning: an input given that the target never reads.

Reported by `wrappa lint`, `wrappa plan` and `wrappa build`, when given an `--input` that only another stage reads.

```wrapp
INPUT fullscreen --kind=bool --default=false
STAGE tools
  RUN echo ${input.fullscreen}
END
RUN mkdir -p Resources
LAUNCH MacOS/dosbox
```

```sh
$ wrappa lint app.wap --input fullscreen=true
app.wap:1:1: warning[unread-input]: --input fullscreen is given, but the target never reads input.fullscreen
```

## Files and paths

The `.wap` file itself, paths outside the app, and `EDIT`'s files.

### `file-missing`

A file the `.wap` file names, or the `.wap` file itself, isn't there.

Raised by: [`ADD`](wrapp/instructions/add.md), [`APP`](wrapp/instructions/app.md), [`FROM`](wrapp/instructions/from.md), [`MOUNT`](wrapp/instructions/mount.md), [`RUN`](wrapp/instructions/run.md), [`STAGE`](wrapp/instructions/stage.md) and [`USE`](wrapp/instructions/use.md).

Reported for the `.wap` file given to `lint`, `plan` or `build` when it isn't there, and for a module a `USE` imports that isn't there. It's reported too, when planned, for a missing `ADD` source, `FROM` folder, `bind` mount `source=` or `APP --icon` outside the app; an `APP --icon` in the app is checked only when the app is built. Whether a path may be read is checked first, so one that isn't allowed is [`path-not-allowed`](#path-not-allowed) whether it's there or not. A `USE`'s module, for example, is reported only with `--allow-path` or a checksum:

```sh
$ wrappa lint app.wap --allow-path .
app.wap:1:5: error[file-missing]: the module /Users/someone/apps/putty/putty.wap isn't there
```

### `not-a-file`

A folder given where one file is taken: as the `.wap` file to check, plan or build, or as the module a `USE` imports ([modules/overview.md § "Importing"](modules/overview.md#importing)).

Raised by: [`USE`](wrapp/instructions/use.md).

Reported for a folder given as the `.wap` file to `lint`, `plan` or `build`, and for a `USE` whose path is a folder, once reading it is allowed:

```sh
$ wrappa lint scummvm
error[not-a-file]: /Users/someone/apps/scummvm/ is a folder: give the path of a .wap file
```

### `not-a-wap-file`

A warning, from `lint` alone: the file given, or one a `USE` imports, has a name not ending in `.wap` (at the `USE`'s line for an import, as its path is written).

Raised by: [`USE`](wrapp/instructions/use.md).

Reported by `lint` for the file it's given, and for a module a `USE` imports once reading it is allowed:

```sh
$ wrappa lint app.txt
warning[not-a-wap-file]: app.txt doesn't end in .wap
```

### `path-not-allowed`

A path outside the app the build may not read ([isolation.md § "Paths outside the app"](isolation.md#paths-outside-the-app)).

Raised by: [`ADD`](wrapp/instructions/add.md), [`APP`](wrapp/instructions/app.md), [`FROM`](wrapp/instructions/from.md), [`STAGE`](wrapp/instructions/stage.md) and [`USE`](wrapp/instructions/use.md).

<!-- expect: path-not-allowed -->
```wrapp
ADD /Applications/PuTTY.app Resources/   # outside the app
LAUNCH MacOS/putty
```

The fix: take the path as an input, which allows it.

<!-- lint-clean -->
```wrapp
INPUT putty --kind=any-path
ADD ${input.putty} Resources/
LAUNCH MacOS/putty
```

### `any-path-allowed`

A warning: `--allow-path=*` allows any path, so paths outside the app aren't checked.

Reported by `wrappa lint`, `wrappa plan` and `wrappa build`, when given `--allow-path='*'`.

```sh
$ wrappa lint app.wap --allow-path='*'
warning[any-path-allowed]: any path outside the app may be read: paths aren't being checked
```

### `two-editors`

An `EDIT` with options of two editors (`--ini` and `--plist`), which uses one ([EDIT](wrapp/instructions/edit.md)).

Raised by: [`EDIT`](wrapp/instructions/edit.md).

<!-- expect: two-editors -->
```wrapp
RUN mkdir -p Resources
EDIT Resources/putty.ini --ini=Window.Columns=120 --plist=Fast:bool=true
LAUNCH MacOS/putty
```

The fix: give each editor its own `EDIT`, of the file it edits.

<!-- lint-clean -->
```wrapp
RUN mkdir -p Resources
EDIT Resources/putty.ini --ini=Window.Columns=120
EDIT Info.plist --create --plist=Fast:bool=true
LAUNCH MacOS/putty
```

### `create-with-glob`

An `EDIT --create` whose `--ini` target is a glob, with no one file to make.

Raised by: [`EDIT`](wrapp/instructions/edit.md).

<!-- expect: create-with-glob -->
```wrapp
RUN mkdir -p Resources
EDIT Resources/*.ini --create --ini=Window.Columns=120   # which file?
LAUNCH MacOS/putty
```

The fix: name the one file to make.

<!-- lint-clean -->
```wrapp
RUN mkdir -p Resources
EDIT Resources/putty.ini --create --ini=Window.Columns=120
LAUNCH MacOS/putty
```

## Stages and FROM

Stages, the top level's `FROM`, and the `--target` that picks one.

### `stage-cycle`

A stage that builds on or adds from itself, directly or through others, reported once, at the first `STAGE` of the cycle in the file ([wrapp/blocks-and-scope.md § "Inherited scope"](wrapp/blocks-and-scope.md#inherited-scope)).

Raised by: [`STAGE`](wrapp/instructions/stage.md).

<!-- expect: stage-cycle -->
```wrapp
STAGE game FROM game   # builds on itself
  RUN mkdir -p Resources
  LAUNCH /usr/bin/true
END
RUN mkdir -p Resources
LAUNCH /usr/bin/true
```

The fix: build on another stage.

<!-- lint-clean -->
```wrapp
STAGE tools
  RUN mkdir -p Resources
END
STAGE game FROM tools
  LAUNCH /usr/bin/true
END
RUN mkdir -p Resources
LAUNCH /usr/bin/true
```

### `nothing-to-build`

A file whose top level builds nothing (no step and no `FROM`, nor, in a file with no stage, a `LAUNCH`) built without a `--target` ([wrapp/instructions/stage.md](wrapp/instructions/stage.md)).

Raised by: [`STAGE`](wrapp/instructions/stage.md).

Reported by `wrappa plan` and `wrappa build`, when no `--target` names a stage and the top level builds nothing: here a stage, and a top-level `LAUNCH` that's only the stages' default. `wrappa lint` checks such a file without planning it, as it would a module, so it doesn't report it.

```wrapp
STAGE scummvm
  RUN mkdir -p Resources/games
END
LAUNCH MacOS/scummvm
```

```sh
$ wrappa plan app.wap
error[nothing-to-build]: the top level has no steps to build: give a --target, one of its stages, or build on one with FROM
```

The fix: give `--target scummvm`, or build the top level on the stage with `FROM scummvm`.

### `unknown-target`

A `--target` that names no stage, of the file or, through its name, of a module it imports.

Raised by: [`STAGE`](wrapp/instructions/stage.md).

Reported by `wrappa lint`, `wrappa plan` and `wrappa build`, when given a `--target`. With this file:

```wrapp
STAGE scummvm
  RUN mkdir -p Resources/games
  LAUNCH MacOS/scummvm
END
```

```sh
$ wrappa lint app.wap --target dosbox
error[unknown-target]: --target dosbox names no stage: there are scummvm
```

### `from-twice`

A second `FROM` at the top level, which is one stage and so builds on one base ([FROM](wrapp/instructions/from.md)).

Raised by: [`FROM`](wrapp/instructions/from.md).

<!-- expect: from-twice -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
STAGE tools
  RUN mkdir -p Resources/tools
END
STAGE scripts
  RUN mkdir -p Resources/scripts
END
FROM tools
FROM scripts   # the top level already builds on tools
LAUNCH /usr/bin/caffeinate -d
```

The fix: build on one stage, and add what's wanted from the other with `stage://`.

<!-- lint-clean -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
STAGE tools
  RUN mkdir -p Resources/tools
END
STAGE scripts
  RUN mkdir -p Resources/scripts
END
FROM tools
ADD stage://scripts/Resources/scripts Resources/scripts
LAUNCH /usr/bin/caffeinate -d
```

### `from-below-step`

A top-level `FROM` below the top level's first step, whose work the stage's tree would replace ([FROM](wrapp/instructions/from.md)).

Raised by: [`FROM`](wrapp/instructions/from.md).

<!-- expect: from-below-step -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
STAGE tools
  RUN mkdir -p Resources/tools
END
RUN mkdir -p Resources/scripts
FROM tools   # below the RUN above it
LAUNCH /usr/bin/caffeinate -d
```

The fix: move `FROM` above the first step.

<!-- lint-clean -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
STAGE tools
  RUN mkdir -p Resources/tools
END
FROM tools
RUN mkdir -p Resources/scripts
LAUNCH /usr/bin/caffeinate -d
```

### `read-only-through-from`

A top-level statement that takes effect with a `--target`, such as a declaration, `SET`, an `IF`'s condition, a `FOR`'s list, `APP`, `LAUNCH`, `ON`, `TRIGGER`, `ON BUILD END` or a `REGISTER` block's body, using a name only the top level's `FROM` gives: reading its value, or naming its signal, store or lock. With a target, `FROM` is skipped, so the name isn't there; it's reported whether or not a target is given, as the same `.wap` file can be built either way ([FROM](wrapp/instructions/from.md)). A step may use such a name.

Raised by: [`FROM`](wrapp/instructions/from.md).

<!-- expect: read-only-through-from -->
```wrapp
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky
STAGE scummvm
  CONST engine = "Resources/ScummVM.app"
  RUN mkdir -p ${const.engine}/Contents/MacOS
END
FROM scummvm
LAUNCH ${const.engine}/Contents/MacOS/scummvm   # engine is scummvm's, which a target skips
```

The fix: declare it at the top level, above `FROM`, where the stage sees it too.

<!-- lint-clean -->
```wrapp
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky
CONST engine = "Resources/ScummVM.app"
STAGE scummvm
  RUN mkdir -p ${const.engine}/Contents/MacOS
END
FROM scummvm
LAUNCH ${const.engine}/Contents/MacOS/scummvm
```

### `overridden-by-from`

A warning: a top-level `APP` value or `LAUNCH` written above the top level's `FROM` that the stage's `APP` or `LAUNCH` replaces, as records combine in the run order and the stage's are reached at `FROM` ([FROM](wrapp/instructions/from.md)).

Raised by: [`APP`](wrapp/instructions/app.md), [`FROM`](wrapp/instructions/from.md) and [`LAUNCH`](wrapp/instructions/launch.md).

<!-- expect: overridden-by-from -->
```wrapp
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky   # scummvm's APP replaces both
STAGE scummvm
  APP --name=ScummVM --default-id=com.example.scummvm
  RUN mkdir -p Resources
  LAUNCH /usr/bin/caffeinate -d
END
FROM scummvm
```

The fix: write the `APP` below `FROM`, so its values win.

<!-- lint-clean -->
```wrapp
STAGE scummvm
  APP --name=ScummVM --default-id=com.example.scummvm
  RUN mkdir -p Resources
  LAUNCH /usr/bin/caffeinate -d
END
FROM scummvm
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky
```

## Modules

Importing modules with `USE`.

### `unknown-module`

A `USE` of a bare name that isn't a core module this wrappa has, naming the core modules wrappa ships and saying a file is written `./…`, or of one the program using wrappa doesn't include, saying so ([modules/overview.md § "Importing"](modules/overview.md#importing)); likewise `wrappa module`'s `<module>`.

Raised by: [`USE`](wrapp/instructions/use.md).

<!-- expect: unknown-module -->
```wrapp
USE rossetta   # misspelt
RUN mkdir -p Resources
LAUNCH MacOS/stay-awake
```

The fix: spell the core module's name as it is.

<!-- lint-clean -->
```wrapp
USE rosetta
RUN mkdir -p Resources
LAUNCH MacOS/stay-awake
```

### `module-cycle`

A module that imports itself, directly or through others, at the `USE` that closes the cycle.

Raised by: [`USE`](wrapp/instructions/use.md).

Reported by `wrappa lint`, `wrappa plan` and `wrappa build`, at the `USE` that closes the cycle, naming the files it goes through. A module `modules/loop.wap` that imports itself is the shortest cycle:

```wrapp
USE ./loop.wap   # in modules/loop.wap
```

### `module-name-needed`

A module imported without `AS` whose file's name makes no module name (`app.wap`, `2d.wap`) ([modules/overview.md § "Its name"](modules/overview.md#its-name)).

Raised by: [`USE`](wrapp/instructions/use.md).

Reported by `wrappa lint`, `wrappa plan` and `wrappa build`, at the `USE` of such a file. The fix is `AS` with a name the module may have.

```wrapp
USE ./modules/2d.wap            # makes no module name
USE ./modules/2d.wap AS sprites # names it
```

### `input-in-module`

An `INPUT` in a module, which is given values as params instead.

Raised by: [`INPUT`](wrapp/instructions/input.md) and [`USE`](wrapp/instructions/use.md).

Reported at the `INPUT` in the module's file, when a `.wap` file that imports it is checked. A file checked alone is the app, so its `INPUT`s are allowed. The fix is a `PARAM`, given its value on the `USE`.

```wrapp
INPUT disc --kind=any-path   # in a module: an error
PARAM disc --kind=any-path   # a module's value, given on its USE
```

### `module-values-differ`

Two `USE`s of one module giving it different values: in `lint` where they're written out, in a plan where they're worked out, at the second ([modules/overview.md § "Its params"](modules/overview.md#its-params)).

Raised by: [`USE`](wrapp/instructions/use.md).

Reported at the second `USE` of a module file that declares params, such as a `modules/platform.wap` holding `PARAM account`.

```wrapp
USE ./modules/platform.wap --account=alice
USE ./modules/platform.wap --account=bob AS other   # one module, another value
```

### `module-under-two-names`

A warning: a file importing one module under two names.

Raised by: [`USE`](wrapp/instructions/use.md).

<!-- expect: module-under-two-names -->
```wrapp
USE wine
USE wine AS w   # wine again, under another name
RUN mkdir -p Resources
LAUNCH MacOS/putty
```

The fix: import it once.

<!-- lint-clean -->
```wrapp
USE wine
RUN mkdir -p Resources
LAUNCH MacOS/putty
```

### `module-top-level-step`

A warning: a step or `FROM` at a module's top level, which never runs when it's imported.

Raised by: [`FROM`](wrapp/instructions/from.md) and [`USE`](wrapp/instructions/use.md).

Reported at the step or `FROM` in the module's file, when a `.wap` file that imports it is checked. A file checked alone is the app, whose top-level steps and `FROM` are its build. The fix is to put the steps in a stage the importer builds on, with `STAGE … FROM <module>::<stage>` or its own top-level `FROM <module>::<stage>`.

```wrapp
RUN mkdir -p Resources/tools   # at a module's top level: never runs

STAGE tools                    # the importer's STAGE … FROM <module>::tools runs it
  RUN mkdir -p Resources/tools
END
```

### `checksum-mismatch`

A module whose file doesn't match its `USE --checksum`, or a handler whose file doesn't match its `REGISTER --checksum`.

Raised by: [`USE`](wrapp/instructions/use.md).

Reported by `wrappa lint`, `wrappa plan` and `wrappa build`, at the `USE` or `REGISTER`, giving the checksum expected and the one found. `wrappa hash <path>` prints a file's checksum, to give as `--checksum`.

```wrapp
USE --checksum=sha256:0000000000000000000000000000000000000000000000000000000000000000 ./modules/scummvm.wap
```

## Custom instructions

`REGISTER INSTRUCTION`, its `RETURN`, and what it expands to.

### `recursive-instruction`

A custom instruction whose body uses itself, directly or through others. There's one error for a cycle, at the first `REGISTER INSTRUCTION` of it in its file, naming the chain. For a cycle through a code instruction's steps, found as it's planned, it's at the use that closes it ([execution-model.md § "What may be computed when"](execution-model.md#what-may-be-computed-when)).

Raised by: [`REGISTER INSTRUCTION`](wrapp/instructions/register.md#register-instruction).

<!-- expect: recursive-instruction -->
```wrapp
REGISTER INSTRUCTION ping
  PONG
END
REGISTER INSTRUCTION pong
  PING   # PING uses PONG, which uses PING
END
RUN mkdir -p Resources
LAUNCH MacOS/stay-awake
```

The fix: end the chain with a statement that isn't one of them.

<!-- lint-clean -->
```wrapp
REGISTER INSTRUCTION ping
  PONG
END
REGISTER INSTRUCTION pong
  RUN echo pong
END
PING
LAUNCH MacOS/stay-awake
```

### `not-written-out`

A `REGISTER INSTRUCTION <name> <path>` whose name or path is worked out from a value (`${…}`), not written out, as its signature is asked before the `.wap` file runs ([extensions/executable-handlers.md § "Registering one"](extensions/executable-handlers.md#registering-one)); a `USE` whose module's path is, as a module is read before the `.wap` file runs ([modules/overview.md § "Importing"](modules/overview.md#importing)).

<!-- expect: not-written-out -->
```wrapp
CONST module = "wine"
USE ${const.module}   # read before the file runs
RUN mkdir -p Resources
LAUNCH MacOS/putty
```

The fix: write the module's name out.

<!-- lint-clean -->
```wrapp
USE wine
RUN mkdir -p Resources
LAUNCH MacOS/putty
```

### `name-of-another-context`

A warning: a custom instruction named like one of wrappa's own from another [body context](glossary.md#body-context) (a custom `TRY`, used in a stage), which can't be used in that context ([wrapp/blocks-and-scope.md § "Body contexts"](wrapp/blocks-and-scope.md#body-contexts)).

Raised by: [`REGISTER INSTRUCTION`](wrapp/instructions/register.md#register-instruction).

<!-- expect: name-of-another-context -->
```wrapp
REGISTER INSTRUCTION try   # TRY is a launch's own instruction
  RUN mkdir -p Resources
END
TRY
LAUNCH /usr/bin/true
```

The fix: name the instruction after what it does, a name no body context has.

<!-- lint-clean -->
```wrapp
REGISTER INSTRUCTION prepare
  RUN mkdir -p Resources
END
PREPARE
LAUNCH /usr/bin/true
```

### `name-taken-by-wrappa`

A statement whose name means both a custom instruction in scope and one of wrappa's own that's taken there. Neither is used, so a wrappa that adds an instruction never quietly changes what a file does ([wrapp/syntax.md § "How the syntax changes"](wrapp/syntax.md#how-the-syntax-changes)).

Raised by: [`REGISTER INSTRUCTION`](wrapp/instructions/register.md#register-instruction).

<!-- expect: name-taken-by-wrappa -->
```wrapp
REGISTER INSTRUCTION run
  START /usr/bin/true
END
RUN mkdir -p Resources   # wrappa's RUN, or the custom one?
LAUNCH /usr/bin/true
```

The fix: rename the custom instruction.

<!-- lint-clean -->
```wrapp
REGISTER INSTRUCTION run-quietly
  RUN mkdir -p Resources
END
RUN-QUIETLY
LAUNCH /usr/bin/true
```

### `return-not-last`

A `RETURN` that isn't the last statement of its body, or of a branch of a final `IF` ([RETURN](wrapp/instructions/return.md)).

Raised by: [`RETURN`](wrapp/instructions/return.md).

<!-- expect: return-not-last -->
```wrapp
REGISTER INSTRUCTION server
  START Resources/openttd/openttd -D AS server
  RETURN server
  RUN echo started   # after the RETURN
END
SERVER AS game
STOP game
LAUNCH MacOS/openttd
```

The fix: move the other statements above the `RETURN`.

<!-- lint-clean -->
```wrapp
REGISTER INSTRUCTION server
  RUN echo starting
  START Resources/openttd/openttd -D AS server
  RETURN server
END
SERVER AS game
STOP game
LAUNCH MacOS/openttd
```

### `missing-return`

A final `IF` that returns a handle in some branches but not every one, or has no `ELSE`, so some path returns none.

Raised by: [`RETURN`](wrapp/instructions/return.md).

<!-- expect: missing-return -->
```wrapp
INPUT online --kind=bool --default=false
REGISTER INSTRUCTION server
  IF input.online   # no ELSE
    START Resources/openttd/openttd -D AS server
    RETURN server
  END
END
SERVER AS game
STOP game
LAUNCH MacOS/openttd
```

The fix: add an `ELSE` that returns one too.

<!-- lint-clean -->
```wrapp
INPUT online --kind=bool --default=false
REGISTER INSTRUCTION server
  IF input.online
    START Resources/openttd/openttd -D AS server
    RETURN server
  ELSE
    START Resources/openttd/openttd -D -n AS server
    RETURN server
  END
END
SERVER AS game
STOP game
LAUNCH MacOS/openttd
```

### `ambiguous-return`

A `RETURN <name>` whose body declares the name as more than one kind of handle (`STATE server` and `START … AS server`), with no `--kind` saying which ([RETURN](wrapp/instructions/return.md)).

Raised by: [`RETURN`](wrapp/instructions/return.md).

<!-- expect: ambiguous-return -->
```wrapp
REGISTER INSTRUCTION server
  STATE server = "starting"
  START Resources/openttd/openttd -D AS server
  RETURN server   # the state or the process?
END
SERVER AS game
STOP game
LAUNCH MacOS/openttd
```

The fix: say which with `--kind`.

<!-- lint-clean -->
```wrapp
REGISTER INSTRUCTION server
  STATE server = "starting"
  START Resources/openttd/openttd -D AS server
  RETURN server --kind=process
END
SERVER AS game
STOP game
LAUNCH MacOS/openttd
```

### `too-many-steps`

A plan holding more than 50,000 statements, as custom instructions using each other many times over expand to, or more than 50,000 triggers that follow the run order, as an `ON` triggering a signal it hears makes. wrappa doesn't plan that many (more than 50,000 from one moment as a build runs fail the build instead, as `step-failed`: [wrapp/states-and-signals.md § "Signals"](wrapp/states-and-signals.md#signals)).

<!-- expect: too-many-steps -->
```wrapp
SIGNAL ping ON MANUAL TRIGGER
ON SIGNAL ping
  TRIGGER ping   # heard by this ON again, without end
END
TRIGGER ping
RUN mkdir -p Resources
LAUNCH MacOS/stay-awake
```

The fix: trigger another signal, which this `ON` doesn't hear.

<!-- lint-clean -->
```wrapp
SIGNAL ping ON MANUAL TRIGGER
SIGNAL pong ON MANUAL TRIGGER
ON SIGNAL ping
  TRIGGER pong
END
TRIGGER ping
RUN mkdir -p Resources
LAUNCH MacOS/stay-awake
```

## Handlers and registrations

Code instructions' handlers, path schemes and command runners.

### `refused`

A code instruction refused its use, with its own message; or an executable handler answered a request with an `error`, shown with the last lines it wrote ([extensions/protocol/messages.md § "Requests and responses"](extensions/protocol/messages.md#requests-and-responses)).

<!-- expect: refused -->
```wrapp
USE wine
APP --name=PuTTY --default-id=com.example.putty
WINE::INSTALL --version=macfixes-11.23-build4
WINE::PREFIX --create
WINE::DRIVE p "C:\putty" --serial=putty   # a serial is up to eight hex digits
LAUNCH
  RUN wine 'P:\putty.exe'
END
```

The fix: give a serial of up to eight hex digits.

<!-- lint-clean -->
```wrapp
USE wine
APP --name=PuTTY --default-id=com.example.putty
WINE::INSTALL --version=macfixes-11.23-build4
WINE::PREFIX --create
WINE::DRIVE p "C:\putty" --serial=9e77a001
LAUNCH
  RUN wine 'P:\putty.exe'
END
```

### `handler-failed`

An executable handler that didn't answer as the protocol says: no `hello`, or one choosing a version wrappa didn't offer, or a request not answered within its time limit. The handler may also send a message wrappa doesn't understand, or one at the wrong time, or exit with a request unanswered. The error shows the last lines it wrote ([extensions/protocol/messages.md § "Processes"](extensions/protocol/messages.md#processes)).

Reported by `lint`, `plan` or `build` when an executable handler, a program a `REGISTER` names, breaks the protocol, such as a program that isn't a handler at all and never sends `hello`.

### `handler-unusable`

A registered handler wrappa can't run: not an executable file, or a folder that's neither a program nor an artifact bundle (a Swift package's, which wrappa doesn't compile). It's also an artifact bundle without exactly one artifact, of type `executable`, with a variant for the Mac, or a pinned one with a symlink leading out of it ([extensions/executable-handlers.md § "Registering one"](extensions/executable-handlers.md#registering-one)).

Reported when a `REGISTER` names a handler that's there, and allowed to be read, which wrappa can't run, such as a plain file that isn't executable.

### `handler-warning`

A warning a code instruction's handler gave about its use when `lint` or `plan` asked, shown at the use's line, not failing it ([extensions/protocol/actions.md § "The `lint` phase"](extensions/protocol/actions.md#the-lint-phase); in `plan`).

Raised by: [Wine: running programs](modules/wine/running-programs.md).

<!-- expect: handler-warning -->
```wrapp
USE wine
APP --default-id=com.example.putty
WINE::INSTALL --version=macfixes-11.22-build1   # lacks view-layer
WINE::PREFIX --create
WINE::DXMT
LAUNCH
  RUN wine 'C:\Program Files\PuTTY\putty.exe'
END
```

The fix: install a Wine version that has `view-layer`.

<!-- lint-clean -->
```wrapp
USE wine
APP --default-id=com.example.putty
WINE::INSTALL --version=macfixes-11.23-build4
WINE::PREFIX --create
WINE::DXMT
LAUNCH
  RUN wine 'C:\Program Files\PuTTY\putty.exe'
END
```

### `not-one-process-step`

A code instruction's use run as a process (`--monitor-process`), or a `START`'s or process-taking `RUN`'s command a runner runs itself, whose handler didn't answer with exactly one execute step, marked as the process. It's also such a command a block runner takes, as only a program says which program it started ([extensions/executable-handlers.md § "As a process"](extensions/executable-handlers.md#as-a-process)).

Reported when an executable handler, asked for a use that's run as a process, answers with no execute step marked as the process, or with more than one.

### `unlisted-downloads-at-launch`

A code instruction's execute step in a launch that declared `unlisted-downloads`, which only a build may ([extensions/protocol/needs.md § "What it needs"](extensions/protocol/needs.md#what-it-needs)).

Reported when an executable handler, asked for a use in a `LAUNCH` block, answers with an execute step that declares `unlisted-downloads`.

### `signal-schemas-differ`

Two uses of code instructions declaring one signal with different schemas ([wrapp/states-and-signals.md § "A code instruction's signals"](wrapp/states-and-signals.md#a-code-instructions-signals)).

Reported when two uses of code instructions, whose executable handlers declare their signals, declare one signal's parameters or fields differently.

### `reserved-name`

A `REGISTER PATH-SCHEME` of `stage` or `store`, wrappa's own schemes, which no registration replaces ([extensions/extension-points.md § "Its name and forms"](extensions/extension-points.md#its-name-and-forms)), or a custom instruction named `PARAM`, `RETURN` or a closing word (`END`, `ELSE`, `ELSE IF`, `UNTIL`) ([wrapp/blocks-and-scope.md § "Body contexts"](wrapp/blocks-and-scope.md#body-contexts)).

Raised by: [`REGISTER INSTRUCTION`](wrapp/instructions/register.md#register-instruction).

<!-- expect: reserved-name -->
```wrapp
REGISTER PATH-SCHEME stage --match=^(.*)$$ --to=Resources/$$1   # stage:// is wrappa's
RUN mkdir -p Resources
LAUNCH /usr/bin/true
```

The fix: register the scheme under a name of its own.

<!-- lint-clean -->
```wrapp
REGISTER PATH-SCHEME assets --match=^(.*)$$ --to=Resources/$$1
RUN mkdir -p Resources
LAUNCH /usr/bin/true
```

### `reserved-option`

A command runner's `PARAM … --option` named as one of `RUN`'s or `START`'s own options (`--network`, `--uses`, `--mount`, …), which no runner can declare ([extensions/extension-points.md § "Its options"](extensions/extension-points.md#its-options)). It's also a mount type whose signature declares `type` or `rebuild-on-contents-change`, wrappa's own settings ([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](extensions/extension-points.md#register-mount-type)), or a tool whose signature declares `format`, `help` or `allow-path`, `wrappa module`'s own ([cli/module.md § "wrappa module"](cli/module.md)).

Raised by: [`PARAM`](wrapp/instructions/param.md).

<!-- expect: reserved-option -->
```wrapp
REGISTER COMMAND-RUNNER --match=^dosbox\s
  PARAM network --option --default=none   # RUN's own option
  RUN "Resources/DOSBox Staging.app/Contents/MacOS/dosbox" ${handler.rest}
END
RUN mkdir -p Resources
LAUNCH /usr/bin/true
```

The fix: name the option after what the runner does with it.

<!-- lint-clean -->
```wrapp
REGISTER COMMAND-RUNNER --match=^dosbox\s
  PARAM machine --option --default=svga_s3
  RUN "Resources/DOSBox Staging.app/Contents/MacOS/dosbox" --machine=${param.machine} ${handler.rest}
END
RUN mkdir -p Resources
LAUNCH /usr/bin/true
```

### `bad-capture`

A `REGISTER PATH-SCHEME --to` or `REGISTER COMMAND-RUNNER --to` whose `$1` to `$9` names a group its `--match` doesn't have ([extensions/extension-points.md § "Resolving"](extensions/extension-points.md#resolving)).

<!-- expect: bad-capture -->
```wrapp
REGISTER PATH-SCHEME dosbox --match=^[Cc]:\\(.*)$$ --to=Resources/drive_c/$$2 --separator="\"   # --match has one group
RUN mkdir -p Resources/drive_c
LAUNCH /usr/bin/true
```

The fix: read `$$1`, the one group `--match` has.

<!-- lint-clean -->
```wrapp
REGISTER PATH-SCHEME dosbox --match=^[Cc]:\\(.*)$$ --to=Resources/drive_c/$$1 --separator="\"
RUN mkdir -p Resources/drive_c
LAUNCH /usr/bin/true
```

### `scheme-no-match`

A path in a registered scheme its `--match` doesn't match, or that its program answers isn't its own, written in full, so no other scheme can take it ([extensions/extension-points.md § "Resolving"](extensions/extension-points.md#resolving)).

<!-- expect: scheme-no-match -->
```wrapp
REGISTER PATH-SCHEME dosbox --match=^[Cc]:\\ --to=Resources/drive_c/ --separator="\"
RUN mkdir -p Resources/drive_c && touch Resources/drive_c/DOSBOX.CONF
EDIT "dosbox://D:\DOSBOX.CONF" --ini=sdl.fullscreen=true   # only C: resolves
LAUNCH /usr/bin/true
```

The fix: write a path the scheme's `--match` matches.

<!-- lint-clean -->
```wrapp
REGISTER PATH-SCHEME dosbox --match=^[Cc]:\\ --to=Resources/drive_c/ --separator="\"
RUN mkdir -p Resources/drive_c && touch Resources/drive_c/DOSBOX.CONF
EDIT "dosbox://C:\DOSBOX.CONF" --ini=sdl.fullscreen=true
LAUNCH /usr/bin/true
```

### `handler-cycle`

A chain of path schemes that comes back to a path it has already seen, naming the chain, or that goes through more than 64 paths without ending (a program answering a new path each time) ([extensions/extension-points.md § "Resolving"](extensions/extension-points.md#resolving)). It's also a chain of command runners' rewrites that does the same with commands, or a block runner whose steps run a command it runs itself ([extensions/extension-points.md § "REGISTER COMMAND-RUNNER"](extensions/extension-points.md#register-command-runner)).

<!-- expect: handler-cycle -->
```wrapp
REGISTER PATH-SCHEME games --match=^(.*)$$ --to=data://$$1
REGISTER PATH-SCHEME data --match=^(.*)$$ --to=games://$$1   # back to games://
RUN mkdir -p Resources && touch Resources/scummvm.ini
EDIT games://scummvm.ini --ini=scummvm.fullscreen=true
LAUNCH /usr/bin/true
```

The fix: have the last scheme resolve to a path in the app.

<!-- lint-clean -->
```wrapp
REGISTER PATH-SCHEME games --match=^(.*)$$ --to=data://$$1
REGISTER PATH-SCHEME data --match=^(.*)$$ --to=Resources/$$1
RUN mkdir -p Resources && touch Resources/scummvm.ini
EDIT games://scummvm.ini --ini=scummvm.fullscreen=true
LAUNCH /usr/bin/true
```

### `runner-on-later-line`

A line after the first of a [command written as a block](wrapp/syntax.md#a-command-as-a-block) that a command runner would take. A runner is asked about the whole command, so the shell would be given a program it may not know.

Raised by: [`RUN`](wrapp/instructions/run.md) and [`START`](wrapp/instructions/start.md).

<!-- expect: runner-on-later-line -->
```wrapp
REGISTER COMMAND-RUNNER --match=^dosbox\b --to=MacOS/dosbox
RUN
  mkdir -p Resources
  dosbox -c "exit"   # the shell knows no dosbox
END
LAUNCH /usr/bin/true
```

The fix: give the command a `RUN` of its own.

<!-- lint-clean -->
```wrapp
REGISTER COMMAND-RUNNER --match=^dosbox\b --to=MacOS/dosbox
RUN mkdir -p Resources
RUN dosbox -c "exit"
LAUNCH /usr/bin/true
```

## The app

`APP`: the app's id and its store.

### `no-app-id`

An app with no id: neither the caller's nor `APP --default-id`.

Raised by: [`APP`](wrapp/instructions/app.md).

Reported by `wrappa build`, before the first step, when there's no `--app-id` and no `APP --default-id`.

```wrapp
RUN mkdir -p Resources
LAUNCH MacOS/stay-awake
```

```sh
$ wrappa build app.wap --out "Stay Awake.app"
   failed │  The app has no id: give it one with APP --default-id, or the build's app id [no-app-id]
```

### `reserved-app-id`

An app whose id is `wrappa`, in any case: it would share the folders wrappa keeps stores shared by key in ([wrapp/stores.md § "Where each lives"](wrapp/stores.md#where-each-lives)).

Raised by: [`APP`](wrapp/instructions/app.md).

Reported at the `APP` by `lint`, `plan` and `build` when `APP --default-id` gives it; and by `plan` and `build`, before the first step, when the caller's id (`--app-id`) does.

<!-- expect: reserved-app-id -->
```wrapp
APP --name="Stay Awake" --default-id=wrappa
LAUNCH
  RUN /usr/bin/caffeinate -d
END
```

The fix: give the app a reverse-DNS id of its own.

<!-- lint-clean -->
```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
LAUNCH
  RUN /usr/bin/caffeinate -d
END
```

```sh
$ wrappa build app.wap --app-id Wrappa --out "Stay Awake.app"
error[reserved-app-id]: the build's app id `Wrappa` is refused: `wrappa` can't be an app's id, as it would share the folders wrappa keeps stores shared by key in
```

### `app-store-needs-executable`

An `APP --store` on an `APP` that gives no `--executable` ([APP](wrapp/instructions/app.md)).

Raised by: [`APP`](wrapp/instructions/app.md).

<!-- expect: app-store-needs-executable -->
```wrapp
STORE saves --key=com.example.scummvm.saves
APP --default-id=com.example.scummvm --store=saves   # no --executable
RUN /usr/bin/true
LAUNCH
  RUN /usr/bin/true --savepath=${store.saves}
END
```

The fix: remove `--store`, as the launch finds the store by `${store.saves}`.

<!-- lint-clean -->
```wrapp
STORE saves --key=com.example.scummvm.saves
APP --default-id=com.example.scummvm
RUN /usr/bin/true
LAUNCH
  RUN /usr/bin/true --savepath=${store.saves}
END
```

### `app-store-session`

An `APP --store` naming a session store.

Raised by: [`APP`](wrapp/instructions/app.md).

<!-- expect: app-store-session -->
```wrapp
STORE scratch --retention=session
APP --default-id=com.example.scummvm --executable=MacOS/scummvm --store=scratch   # a session store
RUN /usr/bin/true
```

The fix: name a kept or cache store.

<!-- lint-clean -->
```wrapp
STORE saves --key=com.example.scummvm.saves
APP --default-id=com.example.scummvm --executable=MacOS/scummvm --store=saves
RUN /usr/bin/true
```

### `icon-not-icns`

A warning: the app's icon isn't an `.icns` file, by its contents, so macOS won't show it.

Raised by: [`APP`](wrapp/instructions/app.md).

Reported when planned for an icon outside the app, `wrappa build --icon`'s included, and when the app is built for one in it:

```sh
$ wrappa lint app.wap --allow-path .
app.wap:1:1: warning[icon-not-icns]: the app's icon /Users/someone/apps/putty/icon.png isn't an .icns file, so macOS won't show it
```

The fix: make an `.icns` from the picture, with Xcode's `actool` or `iconutil`.

## Downloads and ADD

What a build may request, and `ADD`'s options.

### `request-not-allowed`

A URL wrappa would request (an `ADD` of one, or one a code instruction's execute step needs) that no checksum pins and nothing allows: no allowed request, and not beneath an input's URL ([isolation.md § "Requests wrappa makes"](isolation.md#requests-wrappa-makes)).

Raised by: [`ADD`](wrapp/instructions/add.md).

<!-- expect: request-not-allowed -->
```wrapp
ADD https://example.com/scummvm.dmg Resources/   # nothing pins or allows it
LAUNCH MacOS/scummvm
```

The fix: take the URL as an input, which allows it.

<!-- lint-clean -->
```wrapp
INPUT installer --kind=url
ADD ${input.installer} Resources/
LAUNCH MacOS/scummvm
```

### `any-request-allowed`

A warning: `--allow-net-req=*` allows any request, so requests aren't checked.

Reported by `wrappa lint`, `wrappa plan` and `wrappa build`, when given `--allow-net-req='*'`.

```sh
$ wrappa lint app.wap --allow-net-req='*'
warning[any-request-allowed]: any request may be made: requests aren't being checked
```

### `mirror-without-checksum`

An `ADD --mirror` on an `ADD` with no `--checksum`, which is what makes another URL safe ([ADD](wrapp/instructions/add.md)).

Raised by: [`ADD`](wrapp/instructions/add.md).

<!-- expect: mirror-without-checksum -->
```wrapp
APP --name=ScummVM --default-id=com.example.scummvm
# no --checksum
ADD --mirror=https://mirror.example.org/scummvm-2026.4.0-macosx.dmg \
    --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm
```

The fix: give the download's checksum, which every URL must match.

<!-- lint-clean -->
```wrapp
APP --name=ScummVM --default-id=com.example.scummvm
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --mirror=https://mirror.example.org/scummvm-2026.4.0-macosx.dmg \
    --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm
```

### `mirror-not-a-download`

An `ADD --mirror` whose source isn't a download.

Raised by: [`ADD`](wrapp/instructions/add.md).

<!-- expect: mirror-not-a-download -->
```wrapp
APP --name=ScummVM --default-id=com.example.scummvm
# the source is a file beside the .wap file
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --mirror=https://mirror.example.org/scummvm-2026.4.0-macosx.dmg \
    --unpack=ScummVM.app \
    scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm
```

The fix: download the file from its URL, with the mirror as another place to get it.

<!-- lint-clean -->
```wrapp
APP --name=ScummVM --default-id=com.example.scummvm
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --mirror=https://mirror.example.org/scummvm-2026.4.0-macosx.dmg \
    --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm
```

### `download-needs-a-name`

An `ADD` of a URL whose path ends in `/`, so names no file, to a destination that ends in `/` too.

Raised by: [`ADD`](wrapp/instructions/add.md).

<!-- expect: download-needs-a-name -->
```wrapp
APP --name=ScummVM --default-id=com.example.scummvm
# the URL names a folder, and so does the destination
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/ \
    Resources/
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm
```

The fix: name the file in the URL.

<!-- lint-clean -->
```wrapp
APP --name=ScummVM --default-id=com.example.scummvm
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm
```

### `unpack-not-a-file`

An `ADD --unpack` whose source is a folder: only a file is unpacked.

Raised by: [`ADD`](wrapp/instructions/add.md).

<!-- expect: unpack-not-a-file -->
```wrapp
APP --name=Chess --default-id=com.example.chess
# an app is a folder
ADD --checksum=sha256:11c7454d317c289eb9a41fd25de1b3316244cd0bdd8c91244780ea5bbee828dc \
    --unpack /System/Applications/Chess.app Resources/Chess.app
LAUNCH Resources/Chess.app/Contents/MacOS/Chess
```

The fix: remove `--unpack`, as a folder is added as it is. The checksum shown is one macOS version's copy of Chess; `wrappa hash` prints a Mac's own.

<!-- lint-clean -->
```wrapp
APP --name=Chess --default-id=com.example.chess
ADD --checksum=sha256:11c7454d317c289eb9a41fd25de1b3316244cd0bdd8c91244780ea5bbee828dc \
    /System/Applications/Chess.app Resources/Chess.app
LAUNCH Resources/Chess.app/Contents/MacOS/Chess
```

### `accept-license-without-unpack`

An `ADD --accept-license` with no `--unpack`: only a disk image being unpacked has a licence agreement to accept ([ADD](wrapp/instructions/add.md)).

Raised by: [`ADD`](wrapp/instructions/add.md).

<!-- expect: accept-license-without-unpack -->
```wrapp
APP --name=ScummVM --default-id=com.example.scummvm
# the disk image is added, not unpacked
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --accept-license \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/scummvm.dmg
LAUNCH /usr/bin/open Resources/scummvm.dmg
```

The fix: unpack the disk image, whose licence agreement `--accept-license` accepts.

<!-- lint-clean -->
```wrapp
APP --name=ScummVM --default-id=com.example.scummvm
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --accept-license --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm
```

## Programs, processes and mounts

Programs a step runs, named processes, and mounts.

### `program-not-found`

A program a step uses (a `RUN`'s or `START`'s first word or `--uses`, or a script's interpreter) that isn't found: a bare name on no folder of the search path, or a path that isn't a program ([isolation.md § "How one is resolved"](isolation.md#how-one-is-resolved)).

Raised by: [`RUN`](wrapp/instructions/run.md) and [`START`](wrapp/instructions/start.md).

<!-- expect: program-not-found -->
```wrapp
APP --name=ScummVM --default-id=com.example.scummvm
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app
RUN scummvm --version   # scummvm is on no folder of the search path
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm
```

The fix: name the program by its path in the app.

<!-- lint-clean -->
```wrapp
APP --name=ScummVM --default-id=com.example.scummvm
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app
RUN Resources/ScummVM.app/Contents/MacOS/scummvm --version
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm
```

### `needs-command-line-tools`

A program that's one of Apple's `xcrun` stubs (`/usr/bin/git`), on a Mac with no developer folder, or one without that program.

Reported by `wrappa lint`, `plan` and `build` on a Mac with neither Xcode nor the Command Line Tools, for a step whose program is one of the stubs, such as this `RUN`. It's reported too when the developer folder has no program of the stub's name.

```wrapp
RUN git --version
LAUNCH /usr/bin/caffeinate -d
```

### `developer-tool-by-path`

One of Apple's `xcrun` stubs named by its path (`RUN /usr/bin/git …`, `#!/usr/bin/python3`), which can't run in a step's sandbox: named bare, the developer folder's program runs in its place ([isolation.md § "How one is resolved"](isolation.md#how-one-is-resolved)).

Raised by: [`RUN`](wrapp/instructions/run.md).

<!-- expect: developer-tool-by-path -->
```wrapp
RUN /usr/bin/git --version   # the stub, by its path
LAUNCH /usr/bin/caffeinate -d
```

The fix: name the program bare. The building Mac then needs the developer tools, which [`needs-command-line-tools`](#needs-command-line-tools) checks.

<!-- lint-clean -->
```wrapp
RUN git --version
LAUNCH /usr/bin/caffeinate -d
```

### `not-alive`

A `STOP` or `WAIT` of a process that isn't alive there, or an `UNMOUNT` of a mount that isn't in place there: never started or mounted, or already stopped, waited for or unmounted ([wrapp/processes-and-mounts.md § "Known when planning"](wrapp/processes-and-mounts.md#known-when-planning)).

Raised by: [`STOP`](wrapp/instructions/stop.md), [`UNMOUNT`](wrapp/instructions/unmount.md) and [`WAIT`](wrapp/instructions/wait.md).

<!-- expect: not-alive -->
```wrapp
START /usr/bin/caffeinate -d AS awake
STOP awake
STOP awake   # stopped already
LAUNCH /usr/bin/caffeinate -d
```

The fix: stop the process once.

<!-- lint-clean -->
```wrapp
START /usr/bin/caffeinate -d AS awake
STOP awake
LAUNCH /usr/bin/caffeinate -d
```

### `started-twice`

A `START … AS <name>` of a name a process was started with already, in the stage or in what it inherits, even one since ended ([START](wrapp/instructions/start.md)).

Raised by: [`START`](wrapp/instructions/start.md).

<!-- expect: started-twice -->
```wrapp
START /usr/bin/caffeinate -d AS awake
STOP awake
# awake was started above
START /usr/bin/caffeinate -d AS awake
STOP awake
LAUNCH /usr/bin/caffeinate -d
```

The fix: give the second process a name of its own.

<!-- lint-clean -->
```wrapp
START /usr/bin/caffeinate -d AS awake
STOP awake
START /usr/bin/caffeinate -d AS awake-again
STOP awake-again
LAUNCH /usr/bin/caffeinate -d
```

### `alive-at-stage-end`

A warning: a named process still alive, or a named mount still in place, at its stage's end, where wrappa stops or removes it, at its `START` or `MOUNT` ([wrapp/processes-and-mounts.md § "What ends them"](wrapp/processes-and-mounts.md#what-ends-them)).

Raised by: [`MOUNT`](wrapp/instructions/mount.md) and [`START`](wrapp/instructions/start.md).

<!-- expect: alive-at-stage-end -->
```wrapp
STAGE stay-awake
  # never stopped
  START /usr/bin/caffeinate -d AS awake
  RUN /usr/bin/true
  LAUNCH /usr/bin/caffeinate -d
END
LAUNCH /usr/bin/caffeinate -d
```

The fix: stop the process where it should end.

<!-- lint-clean -->
```wrapp
STAGE stay-awake
  START /usr/bin/caffeinate -d AS awake
  RUN /usr/bin/true
  STOP awake
  LAUNCH /usr/bin/caffeinate -d
END
LAUNCH /usr/bin/caffeinate -d
```

### `run-mount-while-alive`

A warning: a `RUN --mount` while a process is alive, which can reach a `bind` or `fetch` mount while it's in place ([RUN](wrapp/instructions/run.md)).

Raised by: [`RUN`](wrapp/instructions/run.md).

<!-- expect: run-mount-while-alive -->
```wrapp
START /usr/bin/caffeinate -d AS awake
# awake is alive
RUN --mount=type=fetch,url=https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg,sha256=5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598,target=scummvm.dmg \
    /bin/ls -l scummvm.dmg
STOP awake
LAUNCH /usr/bin/caffeinate -d
```

The fix: stop the process before the `RUN`.

<!-- lint-clean -->
```wrapp
START /usr/bin/caffeinate -d AS awake
STOP awake
RUN --mount=type=fetch,url=https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg,sha256=5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598,target=scummvm.dmg \
    /bin/ls -l scummvm.dmg
LAUNCH /usr/bin/caffeinate -d
```

### `mounts-collide`

Two mounts in place at once of which one writes a path the other writes, or one inside it: a mount type's `writes`, wrappa's own mounts' targets, at the statement placing the second ([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](extensions/extension-points.md#register-mount-type)).

Raised by: [`MOUNT`](wrapp/instructions/mount.md) and [`RUN`](wrapp/instructions/run.md).

<!-- expect: mounts-collide -->
```wrapp
STORE games --retention=cache --key=com.example.scummvm.games
STORE extras --retention=cache --key=com.example.scummvm.extras
MOUNT store --source=games --target=Resources/games/ AS games
RUN --mount=type=store,source=extras,target=Resources/games/extras/ /usr/bin/true   # inside games
UNMOUNT games
LAUNCH /usr/bin/true
```

The fix: mount the second store where the first doesn't write.

<!-- lint-clean -->
```wrapp
STORE games --retention=cache --key=com.example.scummvm.games
STORE extras --retention=cache --key=com.example.scummvm.extras
MOUNT store --source=games --target=Resources/games/ AS games
RUN --mount=type=store,source=extras,target=Resources/extras/ /usr/bin/true
UNMOUNT games
LAUNCH /usr/bin/true
```

## Stores and locks

Stores, their keys, and locks.

### `kept-store-in-build`

A build step reaching a kept store: a mount of one, or its `store://` path, or a code instruction's execute step needing one (`mounts`, `stores`) ([wrapp/stores.md § "What a build may reach"](wrapp/stores.md#what-a-build-may-reach)).

Raised by: [`MOUNT`](wrapp/instructions/mount.md), [`RUN`](wrapp/instructions/run.md), [`STORE`](wrapp/instructions/store.md) and [Stores](wrapp/stores.md).

<!-- expect: kept-store-in-build -->
```wrapp
STORE saves --key=com.example.scummvm.saves
RUN --mount=type=store,source=saves,target=saves/ /bin/ls saves   # saves is kept
LAUNCH /usr/bin/true
```

The fix: keep the build's own data in a cache store.

<!-- lint-clean -->
```wrapp
STORE build-cache --retention=cache --key=com.example.scummvm.build-cache
RUN --mount=type=store,source=build-cache,target=build-cache/ /bin/ls build-cache
LAUNCH /usr/bin/true
```

### `rebuild-without-store`

`rebuild-on-contents-change=false` on an `ADD` whose source isn't in a store, or a mount whose source isn't a store (a `bind` of anything but a `store://` path, a `fetch`) ([wrapp/stores.md § "What a build may reach"](wrapp/stores.md#what-a-build-may-reach)).

Raised by: [`ADD`](wrapp/instructions/add.md), [`MOUNT`](wrapp/instructions/mount.md), [`RUN`](wrapp/instructions/run.md) and [Stores](wrapp/stores.md).

<!-- expect: rebuild-without-store -->
```wrapp
APP --name=ScummVM --default-id=com.example.scummvm
# a download isn't in a store
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --unpack=ScummVM.app --rebuild-on-contents-change=false \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm
```

The fix: remove the setting, as a download is in the step's key by its checksum.

<!-- lint-clean -->
```wrapp
APP --name=ScummVM --default-id=com.example.scummvm
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm
```

### `store-key-needed`

A store or `LOCK` shared by key with no `--key`, or a `RETURN STORE` or `RETURN LOCK` with none ([STORE](wrapp/instructions/store.md)).

Raised by: [`LOCK`](wrapp/instructions/lock.md), [`RETURN`](wrapp/instructions/return.md) and [`STORE`](wrapp/instructions/store.md).

<!-- expect: store-key-needed -->
```wrapp
STORE sign-in --retention=cache --shared-by=key   # no --key
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

The fix: give the key the apps share it by.

<!-- lint-clean -->
```wrapp
STORE sign-in --retention=cache --shared-by=key --key=com.example.sign-in
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

### `bad-store-key`

A store key that isn't ASCII letters, digits, `.`, `-` and `_`, or starts with `.`: written out, or worked out from an input or param.

Raised by: [`STORE`](wrapp/instructions/store.md) and [`LOCK`](wrapp/instructions/lock.md).

<!-- expect: bad-store-key -->
```wrapp
STORE saves --key=com.example/saves   # a key has no /
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

The fix: write the key with `.` in place of `/`.

<!-- lint-clean -->
```wrapp
STORE saves --key=com.example.saves
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

### `store-key-no-dot`

A warning: a key shared by key with no `.` in it.

Raised by: [`STORE`](wrapp/instructions/store.md) and [`LOCK`](wrapp/instructions/lock.md).

<!-- expect: store-key-no-dot -->
```wrapp
STORE sign-in --retention=cache --shared-by=key --key=signin   # no .
RUN --mount=type=store,source=sign-in,target=sign-in/ /usr/bin/true
LAUNCH /usr/bin/true
```

The fix: give a reverse-DNS key.

<!-- lint-clean -->
```wrapp
STORE sign-in --retention=cache --shared-by=key --key=com.example.sign-in
RUN --mount=type=store,source=sign-in,target=sign-in/ /usr/bin/true
LAUNCH /usr/bin/true
```

### `store-no-key`

A warning: a store shared by `app-bundle-id`, other than a session store, with no `--key`, naming the key it falls back to.

Raised by: [`STORE`](wrapp/instructions/store.md).

<!-- expect: store-no-key -->
```wrapp
STORE downloads --retention=cache   # its key falls back to downloads
RUN --mount=type=store,source=downloads,target=downloads/ /usr/bin/true
LAUNCH /usr/bin/true
```

The fix: give the store a key of its own.

<!-- lint-clean -->
```wrapp
STORE downloads --retention=cache --key=com.example.scummvm.downloads
RUN --mount=type=store,source=downloads,target=downloads/ /usr/bin/true
LAUNCH /usr/bin/true
```

### `session-shared-by-key`

A session store shared by key ([STORE](wrapp/instructions/store.md)).

Raised by: [`STORE`](wrapp/instructions/store.md).

<!-- expect: session-shared-by-key -->
```wrapp
STORE scratch --retention=session --shared-by=key --key=com.example.scratch
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

The fix: remove `--shared-by` and `--key`, as a session store is only its own build's or launch's.

<!-- lint-clean -->
```wrapp
STORE scratch --retention=session
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

### `lock-shared-differently`

A store shared by `key` whose `--exclusive=<lock>` names a `LOCK` shared by `app-bundle-id` ([LOCK](wrapp/instructions/lock.md)).

Raised by: [`LOCK`](wrapp/instructions/lock.md) and [`STORE`](wrapp/instructions/store.md).

<!-- expect: lock-shared-differently -->
```wrapp
LOCK own --key=com.example.scummvm.own   # shared by app-bundle-id
STORE sign-in --retention=cache --shared-by=key --key=com.example.sign-in --exclusive=own
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

The fix: share the lock by key too.

<!-- lint-clean -->
```wrapp
LOCK own --shared-by=key --key=com.example.scummvm.own
STORE sign-in --retention=cache --shared-by=key --key=com.example.sign-in --exclusive=own
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

### `store-declared-differently`

Two declarations of one store (the same retention, sharing and key) with different locks, naming both.

Raised by: [`STORE`](wrapp/instructions/store.md).

<!-- expect: store-declared-differently -->
```wrapp
STORE cache --retention=cache --key=com.example.scummvm.cache
STORE other-cache --retention=cache --key=com.example.scummvm.cache --exclusive   # the same store, locked
RUN --mount=type=store,source=cache,target=a/ --mount=type=store,source=other-cache,target=b/ /usr/bin/true
LAUNCH /usr/bin/true
```

The fix: declare the store once.

<!-- lint-clean -->
```wrapp
STORE cache --retention=cache --key=com.example.scummvm.cache
RUN --mount=type=store,source=cache,target=a/ /usr/bin/true
LAUNCH /usr/bin/true
```

### `store-in-two-files`

A warning: two declarations of one store from different files, unless both give `--key`.

Raised by: [`STORE`](wrapp/instructions/store.md).

Reported by `wrappa lint` only for a `.wap` file that uses another, so one file alone never shows it. Here `app.wap` and the module it uses each declare a session store named `scratch`, with no `--key`:

```wrapp
# modules/temp.wap
STORE scratch --retention=session
```

```wrapp
# app.wap
USE ./modules/temp.wap
STORE scratch --retention=session
RUN --mount=type=store,source=scratch,target=a/ --mount=type=store,source=temp::scratch,target=b/ /usr/bin/true
LAUNCH /usr/bin/true
```

## Signals

Signals, their watchers, triggers and data.

### `missing-watcher`

A `SIGNAL` block with no `ON` statement naming its watcher.

Raised by: [`SIGNAL`](wrapp/instructions/signal.md).

<!-- expect: missing-watcher -->
```wrapp
SIGNAL copying   # no ON says what it watches
  PARAM installer --kind=process
END
RUN mkdir -p Resources
LAUNCH /usr/bin/true
```

The fix: name the watcher with an `ON` statement.

<!-- lint-clean -->
```wrapp
SIGNAL copying
  PARAM installer --kind=process
  ON LOG "${param.installer.output}" MATCHES "Copying"
END
RUN mkdir -p Resources
LAUNCH /usr/bin/true
```

### `manual-trigger-with-params`

A `MANUAL TRIGGER` signal with `PARAM`s, which nothing would arm.

Raised by: [`SIGNAL`](wrapp/instructions/signal.md).

<!-- expect: manual-trigger-with-params -->
```wrapp
SIGNAL progress
  PARAM installer --kind=process   # nothing arms a MANUAL TRIGGER signal
  ON MANUAL TRIGGER
END
RUN mkdir -p Resources
LAUNCH /usr/bin/true
```

The fix: drop the `PARAM`, so the signal is armed from its declaration.

<!-- lint-clean -->
```wrapp
SIGNAL progress ON MANUAL TRIGGER
RUN mkdir -p Resources
LAUNCH /usr/bin/true
```

### `manual-trigger-only`

A `TRIGGER` naming a signal whose watcher isn't `MANUAL TRIGGER` ([TRIGGER](wrapp/instructions/trigger.md)).

Raised by: [`TRIGGER`](wrapp/instructions/trigger.md).

<!-- expect: manual-trigger-only -->
```wrapp
SIGNAL installed
  PARAM installer --kind=process
  ON PROCESS installer --end
END
RUN --monitor-process=installed /usr/bin/true
TRIGGER installed   # only its watcher triggers it
LAUNCH /usr/bin/true
```

The fix: declare the signal with `MANUAL TRIGGER` as its watcher.

<!-- lint-clean -->
```wrapp
SIGNAL installed ON MANUAL TRIGGER
RUN /usr/bin/true
TRIGGER installed
LAUNCH /usr/bin/true
```

### `not-a-process-signal`

A `--monitor-process`, `--ready-when`, `--fail-when` or `--done-when` given a signal whose parameters don't take the one process it gives (a first of kind `process`, and any after it with defaults), or a `--monitor-process` given a signal with no parameters, which is armed already ([wrapp/states-and-signals.md § "Arming a signal"](wrapp/states-and-signals.md#arming-a-signal)).

Raised by: [`RUN`](wrapp/instructions/run.md), [`SIGNAL`](wrapp/instructions/signal.md) and [`START`](wrapp/instructions/start.md).

<!-- expect: not-a-process-signal -->
```wrapp
SIGNAL done ON MANUAL TRIGGER
RUN --monitor-process=done /usr/bin/true   # done takes no process
LAUNCH /usr/bin/true
```

The fix: give the signal a parameter of kind `process`.

<!-- lint-clean -->
```wrapp
SIGNAL done
  PARAM installer --kind=process
  ON PROCESS installer --end
END
RUN --monitor-process=done /usr/bin/true
LAUNCH /usr/bin/true
```

### `armed-twice`

A signal armed where it's armed already, naming both causes.

Raised by: [`SIGNAL`](wrapp/instructions/signal.md) and [`START`](wrapp/instructions/start.md).

<!-- expect: armed-twice -->
```wrapp
SIGNAL copying
  PARAM installer --kind=process
  ON LOG "${param.installer.output}" CONTAINS "Copying"
END
START --monitor-process=copying /usr/bin/caffeinate -d AS awake
RUN --monitor-process=copying /usr/bin/true   # the START has armed copying already
STOP awake
LAUNCH /usr/bin/true
```

The fix: arm the signal again only once the process that armed it has ended.

<!-- lint-clean -->
```wrapp
SIGNAL copying
  PARAM installer --kind=process
  ON LOG "${param.installer.output}" CONTAINS "Copying"
END
START --monitor-process=copying /usr/bin/caffeinate -d AS awake
STOP awake
RUN --monitor-process=copying /usr/bin/true
LAUNCH /usr/bin/true
```

### `event-outside-on`

A trigger's data (`${event.<field>}`) read anywhere except in an `ON`'s body or its `--when` ([wrapp/states-and-signals.md § "A trigger's data"](wrapp/states-and-signals.md#a-triggers-data)).

Raised by: [`ON`](wrapp/instructions/on.md).

<!-- expect: event-outside-on -->
```wrapp
SIGNAL progress
  ON MANUAL TRIGGER
  FIELD done --kind=number
END
SIGNAL halfway ON MANUAL TRIGGER
TRIGGER progress --done=50
IF event.done >= 50   # outside an ON
  TRIGGER halfway
END
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

The fix: read the data in an `ON` listening to the signal.

<!-- lint-clean -->
```wrapp
SIGNAL progress
  ON MANUAL TRIGGER
  FIELD done --kind=number
END
SIGNAL halfway ON MANUAL TRIGGER
ON SIGNAL progress
  IF event.done >= 50
    TRIGGER halfway
  END
END
TRIGGER progress --done=50
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

### `unknown-field`

An `${event.<field>}` of a field the trigger's data doesn't have.

Raised by: [`FIELD`](wrapp/instructions/field.md) and [`ON`](wrapp/instructions/on.md).

<!-- expect: unknown-field -->
```wrapp
SIGNAL progress
  ON MANUAL TRIGGER
  FIELD done --kind=number
END
SIGNAL halfway ON MANUAL TRIGGER
ON SIGNAL progress
  IF event.total >= 50   # progress has no total
    TRIGGER halfway
  END
END
TRIGGER progress --done=50
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

The fix: read a field the signal declares.

<!-- lint-clean -->
```wrapp
SIGNAL progress
  ON MANUAL TRIGGER
  FIELD done --kind=number
END
SIGNAL halfway ON MANUAL TRIGGER
ON SIGNAL progress
  IF event.done >= 50
    TRIGGER halfway
  END
END
TRIGGER progress --done=50
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

### `top-level-watcher-reads-tree`

A signal with no parameters declared at the top level, or a top-level `ON` with its watcher written in place, whose watcher reads the tree (a `FILE` path in it), whether or not a target is given ([wrapp/instructions/signal.md](wrapp/instructions/signal.md)).

Raised by: [`ON`](wrapp/instructions/on.md) and [`SIGNAL`](wrapp/instructions/signal.md).

<!-- expect: top-level-watcher-reads-tree -->
```wrapp
SIGNAL done ON FILE "Resources/done.flag"   # a path in the tree
RUN /usr/bin/true
LAUNCH /usr/bin/true
```

The fix: declare the signal in the stage whose tree it reads.

<!-- lint-clean -->
```wrapp
RUN /usr/bin/true
LAUNCH /usr/bin/true

STAGE stay-awake
  SIGNAL done ON FILE "Resources/done.flag"
  RUN /usr/bin/true
  LAUNCH /usr/bin/caffeinate -d
END
```

### `signal-and-state-share-name`

A signal and a state named alike where both can be named.

Raised by: [`RETURN`](wrapp/instructions/return.md), [`SIGNAL`](wrapp/instructions/signal.md) and [`STATE`](wrapp/instructions/state.md).

<!-- expect: signal-and-state-share-name -->
```wrapp
STATE phase = "starting"
SIGNAL phase ON MANUAL TRIGGER   # a state is named phase
RUN echo ${state.phase}
LAUNCH /usr/bin/true
```

The fix: give the signal a name of its own.

<!-- lint-clean -->
```wrapp
STATE phase = "starting"
SIGNAL phase-changed ON MANUAL TRIGGER
RUN echo ${state.phase}
LAUNCH /usr/bin/true
```

### `on-reads-state-set-below`

A warning: in a `LAUNCH` block, an `ON` reads a state that an `ON` written below it, listening to the same signal or state, sets. For one trigger, `ON`s run in the order they're written, so the first reads the value from before.

Raised by: [`ON`](wrapp/instructions/on.md).

<!-- expect: on-reads-state-set-below -->
```wrapp
STATE phase = "starting"
SIGNAL ready
  ON MANUAL TRIGGER
END
LAUNCH
  ON SIGNAL ready
    RUN echo ${state.phase}   # "starting"
  END
  ON SIGNAL ready
    SET phase = "ready"
  END
  TRIGGER ready
  RUN /usr/bin/caffeinate -d
END
```

The fix: write the `ON` that sets the state first.

<!-- lint-clean -->
```wrapp
STATE phase = "starting"
SIGNAL ready
  ON MANUAL TRIGGER
END
LAUNCH
  ON SIGNAL ready
    SET phase = "ready"
  END
  ON SIGNAL ready
    RUN echo ${state.phase}   # "ready"
  END
  TRIGGER ready
  RUN /usr/bin/caffeinate -d
END
```

## Launch

What a target's launch may hold and do.

### `no-launch`

A target that reaches no `LAUNCH` and has no `APP --executable`.

Raised by: [`APP`](wrapp/instructions/app.md) and [`LAUNCH`](wrapp/instructions/launch.md).

<!-- expect: no-launch -->
```wrapp
RUN mkdir -p Resources   # and nothing to run
```

The fix: say what the app runs with `LAUNCH`.

<!-- lint-clean -->
```wrapp
RUN mkdir -p Resources
LAUNCH MacOS/stay-awake
```

### `launch-and-executable`

A target that reaches a `LAUNCH` and has an `APP --executable`: nothing would run its launch.

Raised by: [`APP`](wrapp/instructions/app.md) and [`LAUNCH`](wrapp/instructions/launch.md).

<!-- expect: launch-and-executable -->
```wrapp
APP --default-id=com.example.scummvm --executable=MacOS/scummvm
RUN /usr/bin/true
LAUNCH MacOS/scummvm   # nothing runs it
```

The fix: remove the `LAUNCH`, as the app's executable runs in its place.

<!-- lint-clean -->
```wrapp
APP --default-id=com.example.scummvm --executable=MacOS/scummvm
RUN /usr/bin/true
```

### `launch-writes-app`

An `EDIT` in a launch of a path in the app, which is never written to once built ([EDIT](wrapp/instructions/edit.md)), or a mount in a launch whose type's `target` setting is a path in the app by its kind ([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](extensions/extension-points.md#register-mount-type)).

Raised by: [`EDIT`](wrapp/instructions/edit.md) and [`LAUNCH`](wrapp/instructions/launch.md).

<!-- expect: launch-writes-app -->
```wrapp
STORE settings --key=com.example.scummvm.settings
RUN /usr/bin/true
LAUNCH
  EDIT Resources/scummvm.ini --ini=scummvm.fullscreen=true   # in the app
  RUN /usr/bin/true
END
```

The fix: edit the file in one of the launch's stores.

<!-- lint-clean -->
```wrapp
STORE settings --key=com.example.scummvm.settings
RUN /usr/bin/true
LAUNCH
  EDIT ${store.settings}/scummvm.ini --ini=scummvm.fullscreen=true
  RUN /usr/bin/true
END
```

### `launch-edit-outside-stores`

An `EDIT` in a launch of an absolute path on the Mac, which can't be in one of the launch's stores, or of a `store://` path whose `..` leaves its store's folder.

Raised by: [`EDIT`](wrapp/instructions/edit.md).

<!-- expect: launch-edit-outside-stores -->
```wrapp
RUN /usr/bin/true
LAUNCH
  EDIT "/Users/someone/Library/Preferences/ScummVM Preferences" --ini=scummvm.fullscreen=true
  RUN /usr/bin/true
END
```

The fix: keep the file in a store, and edit it there.

<!-- lint-clean -->
```wrapp
STORE settings --key=com.example.scummvm.settings
RUN /usr/bin/true
LAUNCH
  EDIT ${store.settings}/scummvm.ini --ini=scummvm.fullscreen=true
  RUN /usr/bin/true
END
```

### `mount-type-not-at-launch`

A mount of one of wrappa's own types (`store`, `bind`, `fetch`) in a launch, by `MOUNT`, `RUN --mount` or a code instruction's execute step's `mounts` need, each of which places something in the signed app ([LAUNCH § "The block form"](wrapp/instructions/launch.md#the-block-form)).

Raised by: [`LAUNCH`](wrapp/instructions/launch.md), [`MOUNT`](wrapp/instructions/mount.md) and [`RUN`](wrapp/instructions/run.md).

<!-- expect: mount-type-not-at-launch -->
```wrapp
STORE saves --key=com.example.scummvm.saves
RUN /usr/bin/true
LAUNCH
  RUN --mount=type=store,source=saves,target=saves/ /usr/bin/true --savepath=saves   # in the app
END
```

The fix: reach the store through its folder, `${store.saves}`.

<!-- lint-clean -->
```wrapp
STORE saves --key=com.example.scummvm.saves
RUN /usr/bin/true
LAUNCH
  RUN /usr/bin/true --savepath=${store.saves}
END
```

## Wine and Rosetta

The core modules' own checks.

### `wine-not-installed`

A Wine step (a `RUN` or `START` the wine module's runner takes, a `WINE::PREFIX`) with no `WINE::INSTALL` before it to lay Wine in, or a `WINE::INSTALL --version` the module's table doesn't have ([modules/wine.md § "Versions and their features"](modules/wine.md#versions-and-their-features)).

Raised by: [Wine: paths, drives and links](modules/wine/drives-and-links.md), [Wine: the prefix](modules/wine/prefix.md), [Wine: the registry](modules/wine/registry.md) and [Wine: running programs](modules/wine/running-programs.md).

<!-- expect: wine-not-installed -->
```wrapp
USE wine
WINE::PREFIX --create   # no WINE::INSTALL before it
ADD --checksum=sha256:16cbe40fb24ce2d422afddb5a90a5801ced32ef52c22c2fc77b25a90837f28ad \
    https://the.earth.li/~sgtatham/putty/0.83/w64/putty.exe "C:\Program Files\PuTTY\putty.exe"
LAUNCH
  RUN wine 'C:\Program Files\PuTTY\putty.exe'
END
```

The fix: lay Wine in with `WINE::INSTALL` first.

<!-- lint-clean -->
```wrapp
USE wine
WINE::INSTALL
WINE::PREFIX --create
ADD --checksum=sha256:16cbe40fb24ce2d422afddb5a90a5801ced32ef52c22c2fc77b25a90837f28ad \
    https://the.earth.li/~sgtatham/putty/0.83/w64/putty.exe "C:\Program Files\PuTTY\putty.exe"
LAUNCH
  RUN wine 'C:\Program Files\PuTTY\putty.exe'
END
```

### `feature-missing`

A step that needs a Wine feature the version `WINE::INSTALL` laid in lacks, naming it: an `EDIT --registry` of a Mac driver's `ColorDepth` without `color-depth`, among others ([modules/wine.md § "Versions and their features"](modules/wine.md#versions-and-their-features)).

Raised by: [Wine: the registry](modules/wine/registry.md) and [Wine: running programs](modules/wine/running-programs.md).

Reported by `wrappa lint` (where it plans), `plan` and `build` when the version laid in lacks the feature. Every version in the module's table has `color-depth`, the one feature this version of wrappa checks for, so none of them is reported for this `EDIT`:

```wrapp
USE wine
WINE::INSTALL --version=macfixes-11.23-build4
WINE::PREFIX --create
EDIT --registry="HKCU\Software\Wine\AppDefaults\putty.exe\Mac Driver\ColorDepth=dword:00000010"
```

### `prefix-not-created`

`WINE::PREFIX --pack` or `--delete` of a prefix that isn't `created`, `--unpack` of one that isn't `packed`, or `--create` of one that is. It's also a Wine `RUN` or `START` while the prefix isn't `created` (none made, deleted, or packed), or a Windows path into the prefix (`C:\…`) once it's packed, naming the line that packed it or the build's end. A path into `C:\` with no prefix (`none`) resolves into the tree as ever ([modules/wine/prefix.md § "The prefix"](modules/wine/prefix.md#the-prefix), [§ "Running programs"](modules/wine/running-programs.md#running-programs), [§ "Windows paths"](modules/wine/drives-and-links.md#windows-paths)).

Raised by: [Wine: paths, drives and links](modules/wine/drives-and-links.md), [Wine: the prefix](modules/wine/prefix.md), [Wine: the registry](modules/wine/registry.md) and [Wine: running programs](modules/wine/running-programs.md).

<!-- expect: prefix-not-created -->
```wrapp
USE wine
WINE::INSTALL
WINE::PREFIX --create
WINE::PREFIX --pack
# the prefix is packed
ADD --checksum=sha256:16cbe40fb24ce2d422afddb5a90a5801ced32ef52c22c2fc77b25a90837f28ad \
    https://the.earth.li/~sgtatham/putty/0.83/w64/putty.exe "C:\Program Files\PuTTY\putty.exe"
LAUNCH
  RUN wine 'C:\Program Files\PuTTY\putty.exe'
END
```

The fix: add the file before the prefix is packed.

<!-- lint-clean -->
```wrapp
USE wine
WINE::INSTALL
WINE::PREFIX --create
ADD --checksum=sha256:16cbe40fb24ce2d422afddb5a90a5801ced32ef52c22c2fc77b25a90837f28ad \
    https://the.earth.li/~sgtatham/putty/0.83/w64/putty.exe "C:\Program Files\PuTTY\putty.exe"
WINE::PREFIX --pack
LAUNCH
  RUN wine 'C:\Program Files\PuTTY\putty.exe'
END
```

### `wine-alive`

`WINE::PREFIX --delete`, `--pack` or `--unpack`, `WINE::DRIVE`, or a `wine::drive` or `wine::registry` mount, while a Wine process is alive, naming its `START` ([modules/wine/prefix.md § "The prefix"](modules/wine/prefix.md#the-prefix), [§ "Drives"](modules/wine/drives-and-links.md#drives), [§ "Registry layers"](modules/wine/registry.md#registry-layers)).

Raised by: [Wine: paths, drives and links](modules/wine/drives-and-links.md), [Wine: the prefix](modules/wine/prefix.md) and [Wine: the registry](modules/wine/registry.md).

<!-- expect: wine-alive -->
```wrapp
USE wine
WINE::INSTALL
WINE::PREFIX --create
START wineserver --foreground --persistent AS wineserver
WINE::PREFIX --pack   # wineserver is alive
STOP wineserver
LAUNCH
  RUN wine 'C:\Program Files\PuTTY\putty.exe'
END
```

The fix: stop the Wine process first.

<!-- lint-clean -->
```wrapp
USE wine
WINE::INSTALL
WINE::PREFIX --create
START wineserver --foreground --persistent AS wineserver
STOP wineserver
WINE::PREFIX --pack
LAUNCH
  RUN wine 'C:\Program Files\PuTTY\putty.exe'
END
```

### `registry-edit-owned-at-launch`

A warning: a build's `EDIT --registry` or `--registry-remove` of the prefix changes a value or key a launch's `wine::registry` mount owns, so composing the mount's layer overrides the change at every launch. It's reported once at the mount, naming each such `EDIT` and its line ([modules/wine/registry.md § "Registry layers"](modules/wine/registry.md#registry-layers)).

Raised by: [Wine: the registry](modules/wine/registry.md).

<!-- expect: registry-edit-owned-at-launch -->
```wrapp
USE wine
APP --default-id=com.example.windows-game
STORE settings --key=com.example.windows-game.settings
WINE::INSTALL
WINE::PREFIX --create
EDIT --registry="HKCU\Software\Game\Volume=dword:00000005"   # the layer owns HKCU\Software\Game
LAUNCH
  RUN --mount=type=wine::registry,source=store://settings/registry.reg,owns="HKCU\Software\Game" \
      wine 'C:\Game\Game.exe'
END
```

The fix: own only what the game changes as it runs, so the build's value stays the default.

<!-- lint-clean -->
```wrapp
USE wine
APP --default-id=com.example.windows-game
STORE settings --key=com.example.windows-game.settings
WINE::INSTALL
WINE::PREFIX --create
EDIT --registry="HKCU\Software\Game\Volume=dword:00000005"
LAUNCH
  RUN --mount=type=wine::registry,source=store://settings/registry.reg,owns="HKCU\Software\Game\Saves" \
      wine 'C:\Game\Game.exe'
END
```

### `rosetta-helper-missing`

A `ROSETTA::REQUIRE` in a launch whose app has no Rosetta helper, as no `ROSETTA::REQUIRE` in its build comes before it ([modules/rosetta.md § "ROSETTA::REQUIRE"](modules/rosetta.md#rosettarequire)).

<!-- expect: rosetta-helper-missing -->
```wrapp
USE rosetta
RUN /usr/bin/true
LAUNCH
  ROSETTA::REQUIRE   # nothing in the build added the helper
  RUN /usr/bin/true
END
```

The fix: add a `ROSETTA::REQUIRE` to the build too, which puts the helper in the app.

<!-- lint-clean -->
```wrapp
USE rosetta
ROSETTA::REQUIRE
LAUNCH
  ROSETTA::REQUIRE
  RUN /usr/bin/true
END
```

## Formatting and unfinished features

A note from `fmt`, and what this version doesn't do yet.

### `signature-unknown`

A note from `fmt`, not a problem: a statement whose instruction's signature it couldn't learn, which keeps the indentation and spacing it's written with ([cli/fmt.md § "The style"](cli/fmt.md#the-style)).

Reported by `wrappa fmt` for a statement of a code instruction whose program gave no signature, such as one that isn't there. It doesn't fail `fmt`, which writes the keyword in upper case and leaves the rest as it is:

```wrapp
REGISTER INSTRUCTION scummvm-game ./scummvm-game
scummvm-game   --id=sky
LAUNCH /usr/bin/true
```

```sh
$ wrappa fmt app.wap
app.wap:2:1: note: SCUMMVM-GAME's signature isn't known, so its line keeps the indentation and spacing it's written with
```

### `not-yet-supported`

Something the spec has that this version of wrappa doesn't do yet; only while the first version is being written.

Reported by `wrappa lint`, `wrappa plan` or `wrappa build`, naming what this
version doesn't do. The `.wap` file can only leave it out until a version of
wrappa does it.
