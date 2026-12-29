# TRIGGER

Triggers a signal by hand, handing its `ON`s its data.

```wrapp
TRIGGER <signal> [--<field>=<value>]…
```

```wrapp
SIGNAL phase
  ON MANUAL TRIGGER
  FIELD name --kind=text
END

TRIGGER phase --name=unpacking     # a caller following the build sees "unpacking"
RUN ./unpack-data.sh
TRIGGER phase --name=configuring
RUN ./configure.sh
```

**Good to know**

- **A caller follows it**: `wrappa build` and the
  [Swift API](../../swift-api.md) report each trigger and its data. That makes
  `TRIGGER` the way a `.wap` file reports its progress.
- Only a signal whose watcher is `ON MANUAL TRIGGER` can be triggered this way.

<details>
<summary>Full rules: its data, where it's written, callers and layers</summary>

- **The signal's watcher must be `ON MANUAL TRIGGER`**: `TRIGGER` given any
  other signal is an error ([SIGNAL](signal.md)).
- **Its data is given as options**, one for each of the signal's
  [`FIELD`](field.md)s, checked against its kind; one with no `--default` must
  be given ([types.md](../types.md)).
- **It may be written between steps in a build, in a build's `ON` body**
  (the only thing that body may do, with `IF`s around it), **and at
  launch**.
- **A caller follows it**: `wrappa build` and the [Swift API](../../swift-api.md) report a build's
  triggers and their data. In `wrappa build`'s table, a run of one
  signal's triggers is one line holding the latest trigger's data
  ([variables-and-signals.md § "Following a build"](../variables-and-signals.md#following-a-build),
  [cli/build.md § "Progress"](../../cli/build.md#progress)).
- **It isn't a step**, and changes nothing in the tree. A `TRIGGER` between
  steps follows the run order, so it's replayed when a layer after it is
  restored ([The layer cache](../../building/what-builds-keep.md#layers)).

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`manual-trigger-only`](../../check-ids.md#manual-trigger-only) | A signal whose watcher isn't `MANUAL TRIGGER`. `lint` checks it in every stage and branch for a signal the file declares, and where the plan reaches the `TRIGGER` for one declared elsewhere. |
| [`missing-option`](../../check-ids.md#missing-option) | A field with no `--default` left out. |
| [`unknown-option`](../../check-ids.md#unknown-option) | An option that's no field of the signal. |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | A field given a value of another kind. |

</details>
