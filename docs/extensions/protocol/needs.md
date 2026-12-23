# Protocol: what a handler asks for

What a [handler program](../executable-handlers.md) sends wrappa of its own accord
in the extension protocol, `wrappa-extension/1`, while it answers a request,
and what its steps say they need to be allowed. How the messages travel is in
[messages and processes](messages.md), and what wrappa asks in
[what wrappa asks](actions.md).

## The handler's requests

While it handles `execute`, `download` or `watch`, and only then, a handler
can send wrappa requests of its own, with no `provider` or `phase`: only an
`action`, `call`, `download`, `started`, `ready`, `belongs-to`,
`set-aside`, or `trigger` while it watches ([Watching](actions.md#watching)) or does
a code instruction's work
([`trigger`](#trigger-a-code-instructions-signal)).

- **Each `call` and `download` is one it declared** when it was planned: in its execute step's
  `calls` and `needs`, or, for a path scheme's `download`, in `resolve`'s
  answer. One it didn't declare is answered with an `error` and fails the
  step, showing what was asked and what was declared. The exception is a
  build step that declared `unlisted-downloads`, which may ask for downloads
  it couldn't list ([`download`](#download-getting-a-file)).
- **One at a time.** It sends one only once the last is answered, and wrappa
  sends it nothing else until it has answered its `execute`, `download` or
  `watch`, but a `watch`'s `unwatch` ([Watching](actions.md#watching)).
  A code instruction's `trigger` is the exception: it may be sent while
  another request waits for its answer, as progress goes on during a call.
  Any other sent while one waits is answered with an `error`, and fails the
  step.
- **It answers only once its own requests are answered.** One still
  waiting when it answers its `execute` (one whose response wrappa hadn't
  begun to write when it read the answer, however soon it's answered
  after) fails the step, and is cancelled. A call's instruction is stopped as an interrupted build stops a step, and
  ended before the step is, so nothing it asked for runs after its step. A
  step that's cancelled (`wrappa build` interrupted, a launch quit) cancels
  its requests the same way.
- **Why they're declared**: so `wrappa plan` shows them, `lint` checks each
  as if written in the `.wap` file, the step's layer key covers them, and a
  launch, which isn't planned again, knows what it may be asked. Which ones
  it declares can't depend on the tree; only its own work can.

### `started`: the process's program

```json
← { "type": "request", "id": "s1", "action": "started",
    "path": "/private/var/folders/…/T/wrappa-build-7c2e/Contents/SharedSupport/wine/bin/wine", "pid": 4182 }
→ { "type": "response", "id": "s1", "ok": true }
```

- **Sent once, by an execute step marked `process`**, as soon as it has
  started the program: `path` is the program's on this Mac, and `pid` its
  process id. wrappa fills in the process's `path`, `dir` and `name` from
  it, and the signals given it can read them from then on.
- **It's not declared**, as which program starts is the work's own to
  know. Sent by a step not marked `process`, or twice, it's answered with an
  `error`; an execute step marked `process` that answers without sending it
  fails.
- **The pid must be a process its work started**: in
  a build, one in its work's sandbox; at launch, one of its step's
  ([app-runtime.md § "The launch's processes"](../../app-runtime.md#the-launchs-processes)).
  wrappa signals it later, so any other is answered with an `error`, and
  the step fails at once, its work ended without waiting for its answer.
  wrappa never signals a process that has taken the pid since.
- **Its exit status is its work's**: the program
  isn't wrappa's child, so a `PROCESS … --end` watching it gets `0` once
  the program has ended and its work has answered, `1` once the work has
  failed
  ([wrapp/states-and-signals.md § "A trigger's data"](../../wrapp/states-and-signals.md#a-triggers-data)).

### `ready`: the process is ready

```json
← { "type": "request", "id": "r1", "action": "ready" }
→ { "type": "response", "id": "r1", "ok": true }
```

- **Sent once, by a `START`'s execute step that declared `ready`**, after
  `started`, when the process is ready, so the `START` moves on. It's
  ignored when the `START` has `--ready-when`, which decides instead.
- **A process that ends before it's sent** fails the `START`. Sent by a step
  that didn't declare `ready`, or twice, it's answered with an `error`.

### `belongs-to`: a started process's programs

```json
← { "type": "request", "id": "b1", "action": "belongs-to", "pids": [4190, 4191], "process": 0 }
→ { "type": "response", "id": "b1", "ok": true }
```

- **Sent by a command runner's execute step for a `RUN`**, naming programs
  its command started that serve a started process rather than the step:
  Wine's own services, started by a Wine program but serving the server.
  `process` is that process's position among `context.alive`'s processes,
  and must be one this handler runs, named with `AS` or not. At launch,
  `context.alive` is what was alive when the `execute` was sent, whatever
  has ended since.
- **wrappa hands them over**: the `RUN`'s clean-up leaves them
  ([wrapp/processes-and-mounts.md § "A `RUN`'s processes"](../../wrapp/processes-and-mounts.md#a-runs-processes)),
  and they're stopped with that process. From then on they, and everything
  they start, before and after, belong to that process, at build and at
  launch alike: its `STOP`, the end of its stage, the build's end or the
  launch's quit end all of it. Programs handed to
  two processes stay each one's: one's `STOP` never ends what was handed to
  the other.
- **It's not declared**, as which programs start is the work's own to know.
  Naming a process the handler doesn't run, or one not alive, is answered
  with an `error`. So is a pid that isn't a program its command started (in
  a build, one in its work's sandbox; at launch, one of its step's), which
  also fails the step at once, its work ended, as wrappa would signal it
  later.

### `set-aside`: moving a target's contents aside

```json
← { "type": "request", "id": "a1", "action": "set-aside",
    "path": "/Users/me/Library/Caches/wrappa/wine/com.example.notepad-plus-plus/prefix/drive_c/users/wrappa/Documents" }
→ { "type": "response", "id": "a1", "ok": true }
```

- **Sent by a mount type's `place` step**, for a type whose signature has
  `replaces-target`, with the path its target resolved to, before it puts
  anything there.
- **wrappa moves what's at the path aside**, beside it on the same volume,
  and puts it back once the mount's last `remove` step has run, whatever
  happened. It's answered once the path is free.
- **At launch, a crash can't lose it**. Before it's
  moved, wrappa records it in the `set-asides/` folder of the store it's
  in, beside the store's `contents/`
  ([internals/building.md § "Set-asides"](../../internals/building.md#set-asides)):
  where it was, where it was moved, and the launch's session folder. The
  record is cleared once it's put back. A launch that ends without putting
  it back (the launcher killed, the Mac losing power) leaves the record.
  The next launch of an app with the store, before its first step, puts
  back each one whose launch isn't still running (its session's
  `session.lock` isn't held). It claims the record, so no other launch
  acts on it at once
  ([internals/building.md § "Set-asides"](../../internals/building.md#set-asides)).
  Then it removes whatever is at the path, renames back what was set
  aside, and clears the record. A record naming a path
  outside the store's folder is left alone, and logged; one naming the
  folder itself, which an older launch may have set aside, is put back.
A build needs
  none, as its tree is thrown away when it ends.
- **Putting back never crosses onto another volume**, at build, at launch
  and after a crash alike. What's at the path is removed only if none of
  it is on another volume than the folder it's in. If it is a mount point, or holds one (a volume a crash left
  attached there), nothing is removed, what was set aside stays where it
  was moved, and the record is kept, with a warning in the log naming
  where it is and why. Recovery runs none of the type's `remove` statements
  ([extension-points.md § "REGISTER MOUNT-TYPE"](../extension-points.md#register-mount-type)).
- **The path must be where the mount may write**: at build, in the tree,
  in a path its `writes` names. At launch, it's a path outside the app
  that its needs reach, in a folder they let it write but never that folder
  itself (a store's `contents/`), whose sibling would be outside the
  store's folder. Anything else is answered with an `error`, and so is one
  sent by a type whose signature doesn't have `replaces-target`, or by any
  other step; either fails the step, whatever the handler answers after.

### `trigger`: a code instruction's signal

```json
← { "type": "request", "id": "t1", "action": "trigger", "signal": "download",
    "data": { "received": 52428800, "total": 81264640 } }
→ { "type": "response", "id": "t1", "ok": true }
```

- **Sent by a code instruction's execute step**, at any point while it
  runs, outside its calls' order, naming one of the `signals` its use's
  `describe` declared ([The actions](actions.md#the-actions)), and `data`, an object
  of its fields. wrappa answers it, and the signal is triggered with it, as
  a watcher's `trigger` is ([Watching](actions.md#watching)).
- **It's not declared** beyond its signal, as how many triggers come, and
  when, is the work's own to know.
- **A signal its use didn't declare, or data that doesn't match its
  schema,** is answered with an `error`, and fails the step. Sent by
  another provider's step, it's answered with an `error` too.
- **It's never replayed**: a step restored from a layer runs nothing, so it
  sends nothing
  ([wrapp/states-and-signals.md § "Its signals"](../../wrapp/states-and-signals.md#its-signals)).

### `call`: running an instruction

```json
← { "type": "request", "id": "c1", "action": "call",
    "instruction": "RUN", "options": [], "arguments": ["fc-cache -f SharedSupport/fonts"] }
→ { "type": "response", "id": "c1", "ok": true }
```

- **Each call must be the next one declared**, compared with the call as
  its use's `describe` declared it, not as wrappa planned it: its
  `instruction`, its `options` in order and its `arguments`, equal as JSON
  (a key's order aside). So the handler sends the call as it wrote it in
  `calls`, a relative path still relative and a scheme's path unresolved.
  One that differs is answered with an `error` and fails the step,
  showing both. Declared calls it never made fail the step when it answers.
- **It's run as planned**: wrappa runs the call as it planned it from that
  declaration when the build was planned, its paths resolved and its
  checks made then, not from the request.
- **A call is run by wrappa**, held to its own instruction's rules: an `ADD`
  to `ADD`'s, a `RUN` in `RUN`'s sandbox, not the handler's. It's part of
  the handler's step, and shows under it in the build's report.
- **The response** is `ok: true`, or `ok: false` with the call's `error` and
  `log`: `error` the call's failure as a build reports a step's, and `log`
  a list of the last lines it wrote. The handler may carry on after a
  failure or fail itself.

### `download`: getting a file

```json
← { "type": "request", "id": "d1", "action": "download", "path": "ftp://files.example.com/fonts/times.zip" }
→ { "type": "response", "id": "d1", "path": "/private/var/folders/…/step-7/tmp/downloads/times.zip" }
```

- **The path is one of its declared `downloads`**, in any scheme that
  downloads: `https://…`, or a registered one's (`ftp://…`). wrappa resolves
  it, as anywhere else, and downloads it with that scheme's handler.
- **Or, for a build step that declared `unlisted-downloads`, any URL.** This
  is for work that only finds out what it needs as it goes, such as a
  script it runs that fetches its own files. A URL is an `http` or `https`
  one, or a registered scheme's; a file of the Mac's, or another stage's
  (`stage://…`), is only ever downloaded as declared, whatever checksum the
  request carries (as a handler's own checksum would
  otherwise let it read any file):

  ```json
  ← { "type": "request", "id": "d2", "action": "download",
      "path": "https://github.com/FunkyFr3sh/cnc-ddraw/releases/download/v7.0.0.0/cnc-ddraw.zip",
      "checksum": "sha256:f9640f69…239d6" }
  ```

  - **It's checked when it's asked for**, against the same rules as a
    declared one, so one the build doesn't allow fails the step then
    (`step-failed`, naming the path), rather than the plan, and is never
    fetched.
  - **The request may carry a `checksum`**, which pins it, as a declared
    download's does: it's checked, it's kept in the download cache, and the
    pin allows the request.
  - **A download that doesn't match its checksum is answered with an
    `error` that never holds the hash found**, declared or not, so a
    handler can't learn a file's hash by asking for it with a wrong one;
    the step's failure, wrappa's own, still shows it. Nor does anything else a handler is answered: a call
    whose instruction failed a checksum (an `ADD --checksum`, or another
    code instruction's download) is answered an `error` without it, and
    its `log` is its commands' lines, never wrappa's own text.
  - **The step's key doesn't cover it**, as it couldn't be known when the
    step was keyed. The step is cached on what it was planned with, as a
    `RUN` that downloads is cached on its text
    ([isolation.md § "Programs' own requests"](../../isolation.md#programs-own-requests)),
    so a cached step isn't run again when what it would download changes
    upstream. Building with the layer cache cleared or off runs it again.
- **It's asked for when it's wanted, in any order, or not at all.** A
  declared download it never asks for is fine: skipping what it turns out
  not to need is the point. One asked for twice is downloaded once in a
  step.
- **wrappa handles it as an `ADD` of the path**: a `checksum` declared with
  it is checked, a pinned one is kept in the
  [download cache](../../building/caching.md#the-download-cache), and the
  request must be one the build allows
  ([isolation.md § "Requests wrappa makes"](../../isolation.md#requests-wrappa-makes)).
- **A declared download's `headers` are sent with it**, to its URL's own
  origin only; the request names the path alone, and an unlisted download
  has none ([A download's headers](#a-downloads-headers)).
- **A path of the Mac's is a download too**, read as an `ADD` reads it,
  in a build only. The handler asks for it as it declared it (`data/table.txt`,
  relative to the use's folder, or written in full, as `granted` has it).
  wrappa checks it again as it's read (allowed, or pinned by its checksum,
  which is checked), then answers with a copy of the file, or of the folder,
  in the handler's `temp`, as for another stage's file. The source itself
  stays out of the handler's sandbox, and the step's key covers it as an
  `ADD`'s covers its source.
- **The response** is the `path` of the file or folder, in the handler's
  `temp`, or an `error`: the download failed, or its checksum didn't match.
  A downloaded file is named as an `ADD` names a download, the last segment
  of its URL's path, percent-decoded, or `download` when that gives no name
  a file can have (none, `.`, `..`, or one holding `/`), so a URL never
  leads the file out of `temp`.

## What it needs

What an execute step's work, or a download, reaches beyond the step's tree,
said when it's planned. wrappa checks each need against the isolation rules
when the build is planned, fails the plan for one they don't allow, and
shows them all in `wrappa plan`. What's on the Mac's file system, it builds
the step's sandbox from, so the handler reads what it said and nothing
more. The network it can't divide that way, so there it's the handler's
word.

| Need | Is | Allowed when |
| --- | --- | --- |
| `fs-access` | Files of the Mac's, outside the app, to read and run. Either `{ "path", "checksum"? }`, a file or folder; or `{ "program" }`, a program by path or by name on the search path, for wrappa to find what it needs: the program, its interpreter, their installations and the libraries they load ([isolation.md § "Programs a step uses"](../../isolation.md#programs-a-step-uses)) | A `path`: the [rules for a path outside the app](../../isolation.md#paths-outside-the-app), an allowed path, inside an input's path, or pinned by its `checksum`. A `program`: always, as a `RUN`'s `--uses` is |
| `network-access` | A URL it will request itself: `{ "url", "checksum"? }` | The [rules for a request wrappa makes](../../isolation.md#requests-wrappa-makes) allow it: an allowed request, or beneath an input's URL. A `checksum` doesn't allow it, as wrappa never sees what the handler fetches, so can't check it |
| `downloads` | A path it may ask wrappa to download: `{ "path", "checksum"?, "headers"? }`. `headers` is an object of header name to text, sent with each request wrappa makes for it ([A download's headers](#a-downloads-headers)) | As for an `ADD` of the path. `headers` only on an `http` or `https` URL wrappa downloads itself |
| `unlisted-downloads` | `true`: it may also ask wrappa to download URLs it can't list when it's planned, each checked as it's asked for (never a file of the Mac's or another stage's) ([`download`](#download-getting-a-file)) | Only in a build. In a launch it fails the plan, as a launch has no layer cache to keep what it fetched, and may be offline |
| `mounts` | Mounts placed in its tree before it starts and removed after, as a `RUN`'s `--mount` are: `{ "type": "store" \| "bind" \| "fetch", … }` | As for a `RUN`'s mount: a store declared (in a build, a cache or session store), a `bind` source allowed, a `fetch` pinned. Never in a launch, as a `RUN --mount` there isn't (`mount-type-not-at-launch`): each places something in the signed app |
| `stores` | Stores its work reaches itself, by their folders, rather than mounted in its tree: `{ "path", "write"?, "rebuild-on-contents-change"? }`. `path` is a [`store://` path](../../wrapp/paths.md#store); `write`, `true` to write it as well as read it; `rebuild-on-contents-change`, `false` for a store whose changes don't change what the step writes | In a build, a cache or session store, never a kept one ([stores.md § "What a build may reach"](../../wrapp/stores.md#what-a-build-may-reach)). In a launch, any store, which the launcher makes, checks and locks before the launch's first step, as it does any store a launch names |

- **Each need is written as the table says, or the plan fails**
  (`refused`). Each is a list of objects (`unlisted-downloads` `true` or
  `false`). Each object has its fields as text (a `program` or a `path`
  for `fs-access`, a `path` for `downloads` and `stores`, a `url` for
  `network-access`), and no field the table doesn't give it (a mount's
  settings are a `RUN`'s mount's, each checked as there). A `checksum` is
  written as `ADD --checksum`'s is, `sha256:<hex>`. An `fs-access` item
  giving both a `program` and a `path` has both checked, and its `path` is
  a file of the Mac's: one with a scheme is a `downloads` or
  `network-access` need. A store a `mounts` or `stores` need names is found where the use is, as a `RUN`'s mount there would
  find it.
- **A `downloads` or `mounts` need is checked as its `ADD` or `RUN` mount
  would be**: a `stage://` path has its stage planned, and built before the
  step. A download of one is answered with a copy in the handler's `temp`;
  a launch has none to fetch, so it fails the plan there. A download of a
  path of the Mac's is checked as an `ADD` of it, allowed or pinned, and
  fails the plan in a launch, where `ADD` isn't taken. A `bind` of a
  path of the Mac's that isn't there fails the plan (`file-missing`). A
  mount's `target` is a path in the app and a `store://` source's path stays
  in its store, or the plan fails (`refused`). A `bind` source or a
  download with a registered scheme (`tools://convert`) is resolved as an
  `ADD`'s source is. The need records what it resolved to: a bind's
  source as the path it resolved to; a download its
  scheme makes as written, with the scheme's program in the step's
  `handled-by`. A bind source its scheme would download fails the plan
  (`wrong-kind`), as a mount needs it in place. One with a scheme no
  registration names fails the plan (`undeclared-name`): it's never read as
  a relative path of the Mac's.
- **`granted`**, in `execute` and `download`, is its needs as checked, which
  its sandbox allows: a program's path as found, a mount's folder, a
  store's folder. Each need is as the plan records it (a relative path made
  absolute), with what was found added: an `fs-access` `program`'s
  `found`, its path on this Mac; a mount's and a `stores` need's `folder`,
  the folder in the tree or the store the work reaches. `tree` and `temp`
  are absolute paths with no trailing `/`. At launch, with no sandbox and
  no program looked for, only a `stores` need's `folder` is added
  ([At launch](messages.md#at-launch)).
- **A store a `stores` need names is used as a mount of it is**: locked
  while the work runs, and in a build, its identity and a fingerprint of
  what it holds in the step's key, the fingerprint left out when
  `rebuild-on-contents-change` is `false`
  ([building/layers.md](../../building/layers.md)). That's for a store whose
  changes don't change what the step writes (a plugin or font cache, a
  sign-in whose tokens are refreshed), so the key stays the same while it
  changes. A handler that says so of a store that does change what it
  writes gets stale layers restored.
- **A `checksum` is checked before the step starts**: a file's SHA-256 of its
  bytes, a folder's [folder checksum](../../wrapp/instructions/add.md). One
  that doesn't match fails the step before the handler runs. As
  everywhere in isolation, this guards against accidents: a file changed
  after it's checked isn't caught.
- **Its process has the network only when it declares `network-access`**,
  as a `RUN` has it only with `--network=default`, and then all of it, as
  `sandbox-exec` can refuse the network but not tell one host from another
  ([isolation.md § "Network access"](../../isolation.md#network-access)). So
  one URL declared lets it reach any: a request it didn't declare isn't
  stopped once it has the network. It should still declare each URL it will
  reach, so that wrappa can refuse one this build doesn't allow before
  anything runs, with a reason, rather than the handler finding out halfway. A request it makes itself is cached
  on the step's key, as a `RUN`'s download is; one it has wrappa make is
  kept in the download cache when pinned.
- **It can always**: read and write its tree and its temporary folder, read
  its own implementation (with its shebang's interpreter, its installation
  and libraries) and the Mac's system files, and start
  macOS's programs and those its `fs-access` allows, which run in its
  sandbox with it. Its `PATH` is a `RUN`'s
  ([isolation.md § "The search path"](../../isolation.md#the-search-path)). It
  can never write outside the app, but to the stores it mounts and those
  its `stores` need lets it write.
- **Calls need no needs**: each is run by wrappa under its own
  instruction's rules, and its own needs are its own.
- **A core module's handlers**, run inside wrappa, declare their needs the
  same way, and wrappa holds them to them in its own code instead of a
  sandbox.

### A download's headers

A `downloads` need may carry **`headers`**, for a
server that answers an anonymous download only with one, such as a
container registry's blob, which needs `Authorization: Bearer QQ==`:

```json
"downloads": [ { "path": "https://ghcr.io/v2/callumgare/wine-mac-builds/cabextract/blobs/sha256:6f1e…",
                 "checksum": "sha256:6f1e…",
                 "headers": { "Authorization": "Bearer QQ==" } } ]
```

- **It's an object of header name to text**, or the plan fails
  (`refused`): each name an HTTP token (letters, digits and
  ``!#$%&'*+-.^_`|~``), each value text with no line break.
- **Only on an `http` or `https` URL wrappa downloads itself.** On a file
  of the Mac's, another stage's (`stage://`), or a path a registered scheme
  takes (an `http` or `https` one a registered scheme replaces included),
  the plan fails (`refused`), as nothing there would send them.
- **They're sent with each request wrappa makes for the download**, a
  retry or a resume included, the work asking for it by its path alone, as
  for any declared download. A header wrappa sets itself (`User-Agent`,
  `Accept-Encoding`, `Range`, `If-Range`) stays wrappa's.
- **They go only to the URL's own origin**, its scheme, host and port: a
  redirect within it keeps them. One to another origin is followed
  without them, so a credential never follows a download elsewhere, such
  as to the signed URL of a CDN a registry hands its blobs to, which would
  refuse it or learn it.
- **They aren't in the step's key**: they say how a file is fetched, not
  what it is, as an `ADD`'s mirrors do, and a `checksum` pins what's
  fetched. One that isn't pinned is cached on its path, as a `RUN` that
  downloads is cached on its text
  ([building/layers.md § "Build layers"](../../building/layers.md#build-layers)).
- **Only a declared download has them**: one asked for under
  `unlisted-downloads` is sent none.
- **They're in the plan as declared**, and so, for a launch's download, in
  the app's `launch.json`: `headers` are for what a server asks of anyone,
  not for a secret.

### The planning sandbox

While it answers `signature`, `describe`, `match` or `resolve`, the
process may read its own implementation and its interpreter's
installation, the Mac's system files, and what the build may read: its allowed paths and the paths its
inputs give, and for `match`, the archive it's given. It has no network, as
its answers must depend on its requests alone, and writes nothing but its
own temporary folder, which is its `HOME` and `TMPDIR`, and its working
folder. It may run macOS's own programs (`/usr/bin/curl`, `/bin/sh`), as
reading and running them reaches nothing beyond what's above: without the
network, `curl` fails as any program would. A file it can only reach by
pinning is out of its reach until it's built, except the archive a
`match` is given. That's read wherever it is (a file of the Mac's only its
checksum pins, a download in the step's temporary folder when built).
That archive, when only a checksum pins it, is given only once wrappa has checked it,
while planning or before its step starts. One that doesn't match is left
for its step, which fails it.
