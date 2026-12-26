# START

Starts a process that runs beside the statements after it, until its
[`STOP`](stop.md) or [`WAIT`](wait.md)
([processes-and-mounts.md](../processes-and-mounts.md)).

```wrapp
START [--ready-when=<signal>] [--fail-when=<signal>]… [--monitor-process=<signal>]… [--network=none|default] [--uses=<program>]… [--<runner option>[=<value>]]… <command> [AS <name>]

START AS <name>   # with the same options
  <command>
  …
[WITH
  <ON>
  …]
END
```

```wrapp
START caffeinate -i AS awake        # keeps the Mac awake…
RUN ./install-data.sh               # …while this long step runs
STOP awake

USE wine                            # its command runner runs `wine C:\…`
START wineserver --foreground --persistent AS wineserver
RUN wine C:\setup\setup.exe /s      # both installers share one Wine server
RUN wine C:\setup\patch.exe /s
STOP wineserver
```

| Option | Does |
| --- | --- |
| `--ready-when=<signal>` | Moves on when the signal is next triggered, instead of once the process has started. |
| `--fail-when=<signal>` | Ends the process and fails the build, or the launch, when the signal is triggered. Can be given more than once. |
| `--monitor-process=<signal>` | Arms a signal with the process while it runs. Can be given more than once. |
| `--network`, `--uses`, a runner's options | As a [`RUN`](run.md)'s. |

A `WITH` reacts to what the process does while it's alive
([syntax.md § "`WITH`: what's attached to a statement"](../syntax.md#with-whats-attached-to-a-statement)):

```wrapp
START AS server
  ./serve.sh --port=8080
WITH
  ON OUTPUT CONTAINS "Listening" THEN READY          # what follows waits for this
  ON EXIT THEN FAIL "The server ended by itself"
END
```

**Good to know**

- **Without `AS <name>`, the process can't be stopped or waited for.** It lasts
  until its stage's end.
- The command ends at the statement's last unquoted `AS <name>`, in any case:
  `START say Save as draft` runs `say Save` as a process named `draft`. Quote
  the word to keep it (`"as"`)
  ([syntax.md § "A raw command"](../syntax.md#a-raw-command)).
- Several commands can be written as a block, as a `RUN`'s can, with
  `AS <name>` on the first line
  ([syntax.md § "A command as a block"](../syntax.md#a-command-as-a-block)).
- A `START` isn't a step and keeps no layer, though what the process writes
  lands in the tree.

<details>
<summary>Full rules: readiness, failing, naming and layers</summary>

- **It starts the process and moves on once it's ready**, so the next statement
  runs beside it. The process is run as a `RUN`'s command is: with a shell,
  its sandbox and environment built from its own options and the mounts in
  place as it starts, a command runner asked about it ([RUN](run.md)).
- **`--ready-when=<signal>`** moves on when the signal is next triggered.
  Given a signal with parameters, it arms it with the process until its
  first trigger; given one with none, which is armed already, it waits for
  its next trigger. Without it, a command runner that runs the command says
  when it's ready, and otherwise it's ready once started.
- **A [`READY`](ready.md) in its `WITH`** does the same without a signal: the
  `START` waits for the first. A process that ends before it's ready fails
  the `START`, unless its own `STOP` ended it.
- **`--fail-when=<signal>`**, as many as needed, ends the process and fails
  the build, or the launch, when the signal is triggered, naming the trigger
  ([processes-and-mounts.md § "Ending a process early"](../processes-and-mounts.md#ending-a-process-early)).
- **`--monitor-process=<signal>`**, as many as needed, arms a signal with
  parameters with the process for as long as it runs, as a `RUN`'s does.
- **`AS <name>` names it**, a handle with inherited scope, written bare
  where a process is named (`STOP wineserver`) and read as
  `${process.<name>.…}`: its program and its output as files. It's never a
  mount's name. Where the command ends, and `lint`'s warning of a
  lower-case `as`, are [syntax.md § "A raw command"](../syntax.md#a-raw-command)'s.
- **Without `AS`**, the process can't be named, so it can't be stopped or
  waited for: it lasts until its stage's end.
- **It isn't a step**: it changes nothing in the tree itself, and keeps no
  layer. What the process writes lands in the tree as it runs. Its command
  and options are in the key of every step while it's alive
  ([processes-and-mounts.md § "Layers"](../processes-and-mounts.md#layers)).
- **A process is started once**: a name that's started again, in a target,
  fails the plan.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`runner-on-later-line`](../../check-ids.md#runner-on-later-line) | A line after the first of a command written as a block is one a command runner would take. |
| [`started-twice`](../../check-ids.md#started-twice) | A name a process was started with already, in the stage or in what it inherits. |
| [`lowercase-as`](../../check-ids.md#lowercase-as) | A warning: a lower-case `as` ending the command. |
| [`not-a-process-signal`](../../check-ids.md#not-a-process-signal) | A signal whose parameters don't take the one process the option gives. |
| [`armed-twice`](../../check-ids.md#armed-twice) | A signal armed where it's armed already. |
| [`unexpected-with`](../../check-ids.md#unexpected-with) | A `WITH` after a command written on the statement's own line. |
| [`unknown-option`](../../check-ids.md#unknown-option) | An option neither `START` nor the command runner takes. |
| [`program-not-found`](../../check-ids.md#program-not-found) | The command's program, or a `--uses`, isn't found. |
| [`alive-at-stage-end`](../../check-ids.md#alive-at-stage-end) | A warning: a named process still alive at its stage's end. |

</details>
