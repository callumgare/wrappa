# For Docker users

If you've written a Dockerfile, most of a `.wap` file will look familiar.
Both describe a build as a list of steps, in stages, with a cache of
layers. The difference is what comes out: Docker builds an image you run in
a container, and wrappa builds a Mac app someone double-clicks.

## Side by side

A small Dockerfile that runs the game Beneath a Steel Sky in ScummVM, and
the `.wap` file that does the same job as a Mac app:

```text
# Dockerfile
FROM alpine:3.20 AS game
ADD --checksum=sha256:5320… "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" /tmp/
RUN unzip /tmp/bass-cd-1.2.zip -d /opt

FROM alpine:3.20
RUN apk add scummvm
COPY --from=game /opt/bass-cd-1.2 /games/bass
ENTRYPOINT ["scummvm", "--path=/games/bass", "--auto-detect"]
```

```wrapp
# app.wap
APP --name="Beneath a Steel Sky" --default-id=com.example.bass

STAGE game
  ADD --checksum=sha256:5320… --unpack \
      "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" Resources/
END

ADD --checksum=sha256:5614… --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg Resources/ScummVM.app
ADD stage://game/Resources/bass-cd-1.2 Resources/games/bass
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/games/bass --auto-detect
```

The [examples gallery](../examples.md) has the whole app, with the game's
saves kept between launches.

## What maps to what

| Dockerfile | `.wap` file | Notes |
| --- | --- | --- |
| `FROM base AS name` … | `STAGE name FROM base` … `END` | A stage is a block. Without `FROM`, it starts from nothing. |
| The last `FROM base` | `FROM base` at the top level | The top level is the file's own build, one stage, so it has one `FROM`, above its first step. |
| `COPY src dest` | `ADD src dest` | There's no `COPY`, as `ADD` only unpacks when asked. `ADD` copies as `cp -R` does: a folder goes into a folder that's there, unless you write it ending in `/` (`src/`) to copy what's in it, as `COPY` does. |
| `ADD https://… dest` | `ADD --checksum=sha256:… https://… dest` | Pin downloads with `--checksum`. `wrappa hash` prints one. |
| `ADD archive.tar dest` | `ADD --unpack archive.tar dest` | Unpacking is never automatic. |
| `COPY --from=stage /path dest` | `ADD stage://stage/path dest` | A stage's files are a path. |
| `RUN command` | `RUN command` | Run by `/bin/sh`, starting in the app's `Contents/`. |
| `RUN --network=…` | `RUN --network=default …` | A `RUN` has no network unless it asks. |
| `RUN --mount=type=cache,…` | `STORE name --retention=cache`, then `MOUNT store --source=name --target=…` in the `RUN`'s [`WITH`](../../wrapp/instructions/run.md) | A cache [store](../../wrapp/stores.md) is a folder kept between builds. |
| `ARG name` | `INPUT name` | Given with `wrappa build --input name=value`. |
| `ENV` | `env NAME=value` in a `RUN`, or a `CONST` | No instruction sets the environment for later steps. |
| `CMD`, `ENTRYPOINT` | `LAUNCH` | What runs when someone opens the app. |
| `LABEL` | `APP` | The app's name, id and icon. |
| `docker build --target` | `wrappa build --target` | Builds one stage. |
| `docker build --build-arg` | `wrappa build --input` | |
| `docker build --progress` | `wrappa build --reporter` | `auto` and `plain` by Docker's names, `pretty` for Docker's `tty`, `json` for programs, and `none`. `-v` and `-vv` show more. |

## What's different

- **The build is sandboxed.** A step reads the app it's building, macOS's
  own files, and only the files you allow, pin or give as an input. A Dockerfile's build context
  is open to every step; a `.wap` file's folder isn't
  ([Isolation](../../isolation.md)).
- Paths are in the app. A relative path, such as `MacOS/tool`, is inside
  the app's `Contents/` folder. An absolute path, such as `/usr/bin/env`, is
  your Mac's. There's no container file system.
- Layers aren't kept after every step. wrappa keeps one where
  it's worth it, such as after a `RUN`, so you don't need to chain commands
  with `&&` to keep files out of a layer
  ([Layers](../../building/what-builds-keep.md#layers)).
- The build's output reads like the `.wap` file. Docker's `--progress` is
  `--reporter` here, and `pretty` and `plain` draw a table: a row for each
  step, with its time, or `cached` for a step a layer saved, in place of
  Docker's numbered lines. `-v` shows every statement, with the values its `${…}`s
  had ([Progress](../../cli/build.md#progress)).
- The result is signed. `wrappa build` signs the app, ad hoc or with
  your Developer ID, so macOS will open it.
- The app runs on the Mac itself, not in a container. Its launch runs as
  the person who opened it, and keeps their data in
  [stores](../../wrapp/stores.md) outside the app.
- A `.wap` file can compute. It has typed values (`CONST`, `STATE`,
  `INPUT`), `IF` and `FOR`, and signals for following a build's progress
  ([Values and expressions](../../wrapp/value-expressions.md)).

## A common mistake

A `RUN` that downloads, as one in a Dockerfile often does, fails, because a
step has no network:

```wrapp
RUN curl -fsSLO https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg
```

In a Terminal window 100 columns wide, which cuts the long row, the build
shows:

```text
   failed │  RUN curl -fsSLO https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-ma…
          │    │ curl: (6) Could not resolve host: downloads.scummvm.org
          │    ╰─ Exited with status 6
```

Use `ADD` with `--checksum` for a download, so wrappa can cache and check
it. If the step really needs the network, give it `--network=default`,
which lets it reach the whole network. A step like that is cached on its
text, as in Docker, not on what it downloaded
([Programs' own requests](../../isolation.md#programs-own-requests)).

## Where to go next

- [Tutorial: your first app](../start/first-app.md)
- [Syntax basics](syntax-basics.md)
- [The instructions](../../wrapp/instructions.md)
