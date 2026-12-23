# INPUT

Declares an input, a value from outside read as `${input.<name>}` below it
([Inputs](../input.md)). It has inherited scope. A custom instruction's
parameters are `PARAM`s, not inputs ([PARAM](param.md)).

```wrapp
INPUT <name> [--kind=<kind>…] [--default=<value>]
```

```wrapp
INPUT installer --kind=host-relative-path    # wrappa build … --input installer=~/Downloads/putty.msi
INPUT fullscreen --kind=bool --default=false
ADD ${input.installer} Resources/installer.msi
```

- **`--kind`** says what its value is, in the schema language, `text` by
  default ([types.md](../types.md)). Only an input whose kind names somewhere
  (`host-relative-path`, `url`) allows the build to reach what it names
  ([input.md § "Its value"](../input.md#its-value)).
- **`--default=<value>`** is its value when nothing gives it one.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `missing-input` | The target reads it, and neither `--input` nor `--default` gives it a value. |
| `undeclared-input` | An `--input` names no `INPUT` the file declares. |
| `input-in-module` | An `INPUT` in a module, which is given params instead. |
| `wrong-kind` | The value given isn't of its `--kind`. |

</details>
