# Syntax basics

A `.wap` file looks much like a Dockerfile: a list of statements, each
starting with an instruction in capitals. This page covers what you need to
read and write one, and the mistakes people make most often.
[Syntax](../../wrapp/syntax.md) has the full rules.

<!-- lint-clean -->
```wrapp
# A comment, on a line of its own
APP --name="Hello" --default-id=com.example.hello
CONST greeting = "Hello from wrappa"
STATE mode --one-of=window,fullscreen = "window"     # options go before the =

RUN mkdir -p Resources/logs && \
    touch Resources/logs/first-run
RUN echo "${const.greeting}, built on macOS $(sw_vers -productVersion)" > Resources/greeting.txt
IF state.mode == "fullscreen"
  RUN echo fullscreen > Resources/mode.txt
END
LAUNCH /usr/bin/open -e Resources/greeting.txt
```

## Statements and instructions

Each of these is a *statement*, and a long one can carry on over several
lines. Its first word is the *instruction* it uses:
`ADD`, `RUN`, `APP` and so on. Instructions are written in capitals by
convention, though `run` works too.

Some statements hold others. A *block* such as `IF`, `STAGE` or `LAUNCH`
holds the statements after it, up to its `END`. Indent what's inside a block.
`wrappa fmt` indents a file for you.

## Words, quotes and comments

- Words are split on spaces. Double quotes make one word of what's
  between them: `--name="Stay Awake"`.
- A comment starts with `#`, on a line of its own or after a statement.
  After a `RUN` command, a `#` is the shell's, which also reads it as a
  comment.
- A line ending in ` \` (a space, then a backslash) carries on to the
  next. Anywhere else, `\` is an ordinary character, so Windows paths are
  written as they are: `C:\Games\setup.exe`.

## Options

An option is `--name=value`, as in a Dockerfile: `ADD --chmod=755 …`. A
yes-or-no option can be written alone, `--accept-license`, to mean yes.

Options can go anywhere among a statement's words, as long as they come
before an `=`, before a `RUN`'s or `START`'s command, and before a
`LAUNCH`'s program. Anything after those belongs to the value, the command
or the program.

## Values: `${…}` and `=`

`${…}` reads a value into a word: `${const.greeting}`, `${input.game}`. The
part before the dot says where the value comes from:

| You write | It reads |
| --- | --- |
| `${const.name}` | a `CONST`, which never changes |
| `${state.name}` | a `STATE`, which `SET` can change |
| `${input.name}` | an `INPUT`, given when you build |
| `${store.name}` | in a `LAUNCH` block, a store's folder |

`CONST`, `STATE` and `SET` take a value after `=`, and **`=` needs a space on
each side**. Without the spaces, wrappa can't see the value. This statement:

```text
STATE foo={bar: 4}
```

gives this error:

```text
app.wap:1:7: error[equals-without-spaces]: `foo={bar:` is one word: an `=` needs a space on each side to give STATE a value, as in `STATE name = value`.
```

After `=`, and after `IF`, you write an expression without `${…}`:
`IF state.mode == "fullscreen"`.

## Dollar signs

A `$` starts `${…}`, so a `$` you mean literally is written `$$`. In a
`RUN` command, a shell variable without braces works as it is (`$HOME`), and
one with braces needs the `$$`: `$${HOME}`. Outside a `RUN` command, a lone
`$` is an error:

```text
app.wap:2:7: error[bad-dollar]: A `$` here must start `${…}`, which reads a value, or be written `$$` for a `$` itself.
```

## Names after `AS`

A statement that gives a name to something it starts, such as a process,
puts the name last, after `AS`:

```wrapp
START caffeinate -d AS awake
STOP awake
```

Here `caffeinate` keeps the display awake until `STOP awake` ends it.

`AS` works in any case, so in a `START` command, a lower-case `as` before the
last word ends the command. `START say Save as draft` runs `say Save` and
names the process `draft`. Quote the word to keep it:
`START say Save "as" draft`.

## Where to go next

- [How wrappa works](how-wrappa-works.md): what happens when you build.
- [Values and expressions](../../wrapp/value-expressions.md): everything an
  expression can do.
- [The instructions](../../wrapp/instructions.md): every instruction, A to Z.
