# Values: inputs, constants and states

A `.wap` file works with values: text, numbers, `true` and `false`, lists.
Each one comes from somewhere, and each is known at a particular moment.
This page explains the three kinds of value you declare, and why wrappa
cares so much about *when* a value is known.

## Three kinds you declare

| Declared with | Read as | Is |
| --- | --- | --- |
| `INPUT` | `${input.<name>}` | given by whoever runs the build, with `--input` |
| `CONST` | `${const.<name>}` | fixed where it's written |
| `STATE` | `${state.<name>}` | a value that `SET` can change |

This version of Stay Awake uses all three:

<!-- lint-clean -->
```dockerfile
APP --name="Stay Awake" --default-id=com.example.stay-awake
INPUT keep-display-on --kind=bool --default=true
CONST tool = "/usr/bin/caffeinate"
STATE flag = "-i"                # keep the Mac awake; the display may sleep
IF input.keep-display-on
  SET flag = "-d"                # keep the display awake too
END
LAUNCH ${const.tool} ${state.flag}
```

`${…}` reads a value into a word. After `=` and after `IF`, you write the
expression without it: `IF input.keep-display-on`.

An input is how one `.wap` file makes different apps. It's like a Docker
build argument: `--input keep-display-on=false` builds the other variant.
A constant names a value once, so a path written in five places is changed
in one. A state is a variable: it holds one value at a time, and a step
reads whatever the last `SET` before it left.

`wrappa plan` shows every value worked out. Here is its output for each
variant, trimmed to the last statement:

```text
LAUNCH /usr/bin/caffeinate -d    # app.wap:8
```

```text
LAUNCH /usr/bin/caffeinate -i    # app.wap:8
```

## When a value is known

Every value is known at one of two moments:

- *Known when planned*: worked out once, before the build runs anything. An
  input, a `CONST`, and a state during a build are all known then.
- *Known when reached*: worked out only when the statement reading it runs. A
  store's folder at launch, or a state that changes while the app runs,
  is known only then.

```text
   wrappa plan            wrappa build             someone opens the app
 ──────────────────▶ ──────────────────────▶ ──────────────────────────────▶
 known when planned:                         known when reached:
   inputs, CONSTs,                             ${store.saves},
   states in a build,                          states in a LAUNCH block,
   ${platform.arch} (the building Mac)         ${platform.arch} (the opening Mac)
```

Each place in a `.wap` file accepts values up to some point. **A build's
steps take only values known when planned.** A `LAUNCH` block's steps can
read values known when reached too. That's why the
[Beneath a Steel Sky example](../examples.md) reads `${store.saves}` in its
`LAUNCH` block: the saves folder belongs to whoever opens the app.

## Why wrappa cares

Keeping a build's values known when planned buys three things:

- The plan is the build. `wrappa plan` shows every step with its values
  filled in, before anything runs. What it shows is what the
  build does.
- The same `.wap` file, inputs, Mac and target give the same plan. That's what lets a layer's key be
  trusted, and what makes rebuilds fast
  ([Layers](../../building/layers.md)).
- Nothing a build makes steers the build. A step's output never feeds a
  value back into planning, so a build can't surprise you halfway.

A launch has the opposite job: it reacts to the Mac it's on and to the
person using it. So it's the launch that gets values known when reached,
along with `REPEAT`, `WHILE` and `TRY` ([What may be computed when](../../execution-model.md#what-may-be-computed-when)).

## A common mistake

A constant can't change. Declare the flag with `CONST` instead of `STATE`,
and the `SET` has nothing to change:

<!-- expect: undeclared-name -->
```dockerfile
APP --name="Stay Awake" --default-id=com.example.stay-awake
INPUT keep-display-on --kind=bool --default=true
CONST tool = "/usr/bin/caffeinate"
CONST flag = "-i"
IF input.keep-display-on
  SET flag = "-d"
END
LAUNCH ${const.tool} ${const.flag}
```

```text
app.wap:6:3: error[undeclared-name]: state.flag isn't declared here
```

`SET` changes only a state, so it looks for `state.flag` and finds none.
Declare the flag with `STATE`, as the example above does
([SET](../../wrapp/instructions.md#set)).

## Where to go next

- [Inputs](../../wrapp/input.md): declaring and giving one, and its kinds.
- [Value expressions](../../wrapp/value-expressions.md): every namespace and
  operator.
- [States and signals](../../wrapp/states-and-signals.md#states): states in
  full.
- [When a value is known](../../execution-model.md#when-a-value-is-known):
  the full rules.
