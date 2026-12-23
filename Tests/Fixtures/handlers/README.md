# `handlers/`

Executable handlers and the protocol wrappa speaks with them
([extensions/protocol/messages.md](../../../docs/extensions/protocol/messages.md),
[executable-handlers.md](../../../docs/extensions/executable-handlers.md)).
Each case records an exchange: what wrappa sends, what a scripted handler
answers, and what wrappa concludes. The format is in
[../README.md](../README.md#handlers), under `handlers/`; this page is a
map of the cases.

Every case here is M5a's. The cases where a `.wap` file registers a handler,
and the planner asks it (M5b's), are `plan/code-plan-*`, `lint/code-lint-*`
and `fmt/code-*`, under "Handlers in a `.wap` file" in
[../README.md](../README.md#handlers-in-a-wap-file); what wrappa sends
there is checked by the rules a request must match.

## Asking a handler (`"do": "ask"`)

wrappa's side of the transport, driven below the planner: the case's
handler is read from its `register` path as a `REGISTER` line's would be,
then asked each of `asks` in the planning sandbox.

| Cases | What they show |
| --- | --- |
| `hello-*` | wrappa offers `wrappa-extension/1` first; a version it didn't offer, or `hello` with `error`, fails showing it; `hello`'s time limit |
| `signature-time-limit` | an asking action's time limit |
| `unnamed-registration-sends-no-name`, `name-not-served-refused` | `name` on requests (G1) |
| `error-response-refuses`, `unknown-response-property-ignored`, `message-not-understood`, `response-to-no-request`, `line-not-json`, `request-while-only-asked` | responses, and what fails the protocol |
| `one-request-at-a-time`, `ended-once-done`, `exits-between-requests`, `exits-with-request-unanswered` | processes: one request at a time, ending one, one that exits |
| `stdout-is-not-the-protocol`, `failure-shows-last-20-lines` | a handler's output while it's asked: the `handlers` log, and the last 20 lines on a failure (G8) |
| `script-*` | `/bin/sh` scripts, `/usr/bin/env`, a missing interpreter (`program-not-found`) |
| `artifact-bundle-*`, `swift-package-refused` | which executable a bundle gives (G15), and `handler-unusable` |
| `path-not-allowed`, `checksum-pins-the-handler`, `checksum-mismatch` | reading the implementation only when allowed or pinned |
| `signature-asked-*`, `signature-cache-per-wrappa` | signatures cached per implementation and name, for a `Wrappa`'s life (G9) |
| `sandbox-*` | the planning sandbox: reading what the build may read, writing only its temporary folder, no network |

## The kit (`"do": "kit"`, `kit-*`)

`WrappaExtensionKit`'s side: the test driver plays wrappa, sending each `→`
line of `exchange.jsonl` to `wrappa-test-handler`'s kit types and matching
each `←` line, over descriptor 3 and in-process. The types are described at
the top of `Tests/WrappaTestHandlerTypes/KitTypes.swift` and
`KitProviders.swift`.

## Watching (`"do": "watch"`, `watchable-*`)

M5f's. wrappa's side of a watch, below the planner and the build: the
case's handler is read from its `register` path, then sent one `watch`
as a build arming a signal would send it, its triggers checked against
the case's `fields`, and the signal disarmed (`unwatch` sent) after
`unwatch-after-triggers` of them, or once a trigger fails.

| Cases | What they show |
| --- | --- |
| `watchable-watch-trigger-unwatch-order` | `watch`, each `trigger` answered, `unwatch` naming the watch, then the unwatch's response before the watch's |
| `watchable-trigger-after-unwatch-dropped` | a trigger after `unwatch` answered `ok` but dropped |
| `watchable-trigger-bad-data` | a trigger that doesn't match `fields` answered with an error, failing the watch, which is still sent `unwatch` |

## Scripts

The `/bin/sh` handlers use nothing but the shell (`read -r line <&3`,
`printf … >&3`, parameter expansion), as a Mac without Xcode's tools has
it. They read a request's `id` (and `name`) by parameter expansion, so
they assume ids are strings, as every example in the spec has them.
