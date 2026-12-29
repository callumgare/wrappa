# Write your own instruction

Give steps you repeat a name of their own with `REGISTER INSTRUCTION`, and
use that name as you'd use `ADD` or `RUN`. wrappa plans a custom
instruction where you use it, as if its statements were written there.

## 1. Name the steps

Open a `REGISTER INSTRUCTION` block with the instruction's name, in lower
case, and put the steps in its body:

```wrapp
REGISTER INSTRUCTION add-icon
  ADD assets/putty.icns Resources/putty.icns
  APP --icon=Resources/putty.icns
END

ADD-ICON    # adds the icon and sets it as the app's
```

You use it in upper case, as every instruction is written by convention.
It can be used below the `REGISTER`, and in every stage built `FROM` the
stage it's in. Registered at the top level, every stage can use it.

## 2. Give it parameters

Declare its parameters with `PARAM`, first in the body. Read each as
`${param.<name>}`:

- `PARAM url` is an argument, given by position.
- `PARAM checksum --option` is an option, given as `--checksum=…`
  anywhere in the statement.
- `--default=<value>` makes it optional. Only the last arguments may
  have defaults.
- `--kind=<kind>` checks its value when the build is planned, such as
  `--kind=number` or `--kind=bool` ([Types](../../wrapp/types.md)).

```wrapp
REGISTER INSTRUCTION add-game
  PARAM url
  PARAM checksum --option
  PARAM folder --option --default=Resources/games
  ADD --checksum=${param.checksum} --unpack ${param.url} ${param.folder}/
END

ADD-GAME "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
    --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593
# unpacks the game into Resources/games/
```

A parameter with no default must be given. Leaving one out fails `lint`:

```text
app.wap:21:1: error[missing-option]: ADD-GAME needs --checksum
```

## 3. Return a handle, if callers need one

An instruction can hand back a store, a signal, a variable, a process, a lock
or a mount, which the caller names with `AS`. Make it with `RETURN`, the
last statement of the body. A returned store must give its `--key`:

```wrapp
REGISTER INSTRUCTION game-saves
  PARAM game
  RETURN STORE --key=com.example.scummvm.${param.game}.saves
END

GAME-SAVES beneath-a-steel-sky AS saves    # a store named saves, read as ${store.saves}
```

An instruction returns handles only, never a value
([RETURN](../../wrapp/instructions/return.md)).

## A complete example

Beneath a Steel Sky in ScummVM, using both instructions:

<!-- lint-clean -->
```wrapp
# Beneath a Steel Sky in ScummVM, with two instructions of its own.
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky

REGISTER INSTRUCTION add-game
  PARAM url
  PARAM checksum --option
  PARAM folder --option --default=Resources/games
  ADD --checksum=${param.checksum} --unpack ${param.url} ${param.folder}/
END

REGISTER INSTRUCTION game-saves
  PARAM game
  RETURN STORE --key=com.example.scummvm.${param.game}.saves
END

ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app

ADD-GAME "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
    --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593

GAME-SAVES beneath-a-steel-sky AS saves

LAUNCH
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/games/bass-cd-1.2 \
      --savepath=${store.saves} --auto-detect
END
```

`wrappa plan` shows each use with the statements it expands into under
it, each `PARAM`'s value in place where it's read (shortened here):

```text
ADD-GAME "https://downloads.scummvm.org/…/bass-cd-1.2.zip" \
    --checksum=sha256:5320…
  ADD --checksum=sha256:5320… --unpack https://downloads.scummvm.org/…/bass-cd-1.2.zip Resources/games/
GAME-SAVES beneath-a-steel-sky AS saves
  RETURN STORE --key=com.example.scummvm.beneath-a-steel-sky.saves
```

## Good to know

- **Don't give it the name of one of wrappa's own instructions.** Using it
  where wrappa's own can be used is an error
  ([REGISTER INSTRUCTION](../../wrapp/instructions/register.md#register-instruction)).
- **An instruction reads the names declared where it's defined, not where
  it's used.** A `CONST` of the stage using it doesn't reach its body:
  pass the value in as a parameter.
- What its body records, such as an `APP` or a `LAUNCH`, is the stage's
  that uses it.
- An instruction that's only useful to several apps belongs in a module
  ([Share steps between apps with modules](share-steps-with-modules.md)).

## When a block isn't enough

A block can only chain statements wrappa already has. To read an
installer's files, edit a format no instruction knows, or do other work
of your own, register a program instead of a block, an
[executable handler](../../extensions/executable-handlers.md):

```wrapp
REGISTER INSTRUCTION --checksum=sha256:… install-fonts tools/install-fonts
```

It's used the same way, and its program says which options it takes
([Code instructions](../../extensions/executable-handlers.md#code-instructions)).

## See also

- [REGISTER INSTRUCTION](../../wrapp/instructions/register.md#register-instruction),
  [PARAM](../../wrapp/instructions/param.md) and
  [RETURN](../../wrapp/instructions/return.md)
- [Extension points](../../extensions/extension-points.md#register-instruction)
