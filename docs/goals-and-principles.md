# Goals and principles

The goals say what wrappa must achieve; the principles are the rules for
deciding its design questions: what a new feature looks like, and how it
should behave. If a proposal and a goal or principle
disagree, either the proposal changes, or the goal or principle is changed here
first. They apply to the [`.wap` file](glossary.md#wap-file) language
([wrapp/overview.md](wrapp/overview.md)), the [apps](glossary.md#app) wrappa builds
([app-runtime.md](app-runtime.md)), the CLI ([cli.md](cli.md)) and the Swift
API.

## Goals

### Works on a standard macOS install

wrappa, and the apps it builds, work on a Mac as it comes, without Xcode or the
Command Line Tools installed. Someone shouldn't need a developer toolchain to
build an app from a `.wap` file, let alone to open one.

So wrappa can't rely on anything those tools provide, including at build
time. It doesn't compile with `swiftc` or `clang` (a
[launcher](glossary.md#launcher) wrappa needs is shipped prebuilt, not
compiled per app). Nor does it shell out to `git`, `python3` or `make`,
which on a standard install are stubs that prompt to install the Command
Line Tools. What wrappa uses from the system must be part of macOS
itself.

**This binds what we control**: the library, the CLI, the launcher, the [core
modules](glossary.md#core-module) that ship with wrappa, and anything wrappa does on its own account.
It doesn't bind what a `.wap` file's author chooses to use. A `.wap` file or a
third-party [module](glossary.md#module) may `RUN` a program that isn't part of macOS, or use a
[code instruction](glossary.md#code-instruction) written in Python; on a Mac without it, that `.wap` file's
build fails, and that's the author's choice to make. wrappa should make such
a failure clear, not prevent it.

## Principles

### 1. Adopt existing concepts/syntax/conventions where we can satisfy the assumptions that brings

wrappa uses concepts, syntax and conventions people already know where it
can. Someone seeing a `.wap` file for the first time should get a sense of how it
works without reading the reference first. Docker is the main source of inspiration.
[Wrapp](glossary.md#wrapp), the language, is written much as a Dockerfile is: both the general
[instruction](glossary.md#instruction)-based approach to building, structured in
[stages](glossary.md#stage) (`STAGE … FROM …`, after Docker's `FROM … AS …`), and
the specific instructions it makes available (`ADD`, `RUN`, etc.). It
also adopts other concepts from Docker, like its [layer](glossary.md#layer) cache.
However, Docker isn't the only place we adopt ideas from.

We have to be careful about invoking existing ideas, however. While the
assumptions that familiarity brings can help someone quickly understand how
to use wrappa, this only works if those assumptions hold. Otherwise it can lead
to mistakes, confusion and annoyance, which is generally a worse experience
than something unfamiliar that takes some reading or experimenting to
understand.

So we want to:

- **Borrow a name or syntax only if it behaves the way people will expect**
  in the ways they'll rely on. Take its meaning along with its spelling.
- **Give a thing that only looks similar a name of its own.** A [store](glossary.md#store) is like
  a Docker named volume, but it has a retention, who shares it, a key and a [lock](glossary.md#lock), so it is
  `STORE`, not `VOLUME`.
- **Point out a small difference where it's used.** For example, a `RUN`'s [mounts](glossary.md#mount)
  are a bit different to mounts in Docker so we want to make sure the documentation
  makes that really clear. There should be a note for this next
  to the borrowed thing, not only in a list of differences somewhere else.
- **For something new, look first at what our main sources of inspiration do.** When
  wrappa needs something it doesn't have yet, take Docker's word and meaning
  for it if they hold, then another familiar source's, and only then invent
  one.

### 2. Isolate where it can, to prevent accidents

Code that runs in a build or an app is trusted not to be malicious. wrappa
isolates what it runs where it can, with the goal of avoiding mistakes
(like a [step](glossary.md#step) that writes in the wrong folder, or a
program that searches every disk). It also isolates so that anyone trying
to understand what an app can reach can see it, as access to the Mac's
resources is made explicit. Any security benefit that comes from
isolation is provided on a best-effort basis. We promise none of the
separation of a Docker container, so wrappa shouldn't be used to run code that
isn't trusted (at least not without other security measures in place first).

- **A build reads only what it is given**. Outside the app, that's the
  paths whoever runs it allows, the paths its [inputs](glossary.md#input)
  give, files pinned by a checksum, and the Mac's own system files. It's
  also the programs its steps name, with what they need to run
  ([isolation.md § "Programs a step uses"](isolation.md#programs-a-step-uses)).
  Nothing is read for being "next to" the `.wap` file
  ([isolation.md § "File system access"](isolation.md#file-system-access)).
- **A build shouldn't be able to destructively change what is meant to outlive it**,
  nor take the person's data into the app: a build never reaches a kept
  store, to read it, seed it or change it.
- **A program run in an environment of its own sees only that
  environment.** A Wine prefix has no links to the Mac's file system unless
  the `.wap` file makes them.
- **Apps are isolated from each other too.** A store belongs to its app unless
  a `.wap` file declares it `--shared-by=key`, with a key it chose, which
  makes it an explicit connection shared by every app that declares the
  same key (one sign-in serving several games). Nothing is shared by
  accident: a store shared by key must name its key, and a store is found
  by its key, never by the name a module is imported under. An app's id is never invented for it,
  because the id decides which stores it reaches.
- **What reaches outside is written down.** Where code needs something from
  outside the app (a folder of the person's, the network, another app's
  store), the `.wap` file says so, rather than the code being allowed it
  silently.

### 3. Keep simple cases simple, and add help as cases grow

A simple app should take a few statements to describe. Someone wrapping
a shell script shouldn't have to learn stages, stores or modules first,
or copy in a block of setup they don't understand. As what they build
gets more complex, wrappa should have something ready to help, and they
should be able to pick it up when they need it, one piece at a time.

Stay Awake, the smallest app in the examples, is the whole of a simple
case:

```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake
ADD stay-awake.sh MacOS/stay-awake.sh
LAUNCH MacOS/stay-awake.sh
```

It has no stage, because the top level is one. It names no store or
module, and gives no option it can leave to a default. Each feature it
doesn't use is there for the app that needs it. A second build of the
same file is a `STAGE`, and a part of the build shared by several apps
is a module. Steps written out again and again become an instruction of
the file's own (`REGISTER INSTRUCTION`), and an instruction a block can't
express is a program.

So we want to:

- **Make the simplest use of a feature the shortest.** An option has a
  default when one answer is right for most `.wap` files: a store belongs
  to its app unless it says it's shared. The one-step form comes first
  where there is one: a `MOUNT` in a `RUN`'s `WITH` for a mount that only
  one step needs, before `MOUNT` and `UNMOUNT` on their own.
- **Let each piece be adopted alone, without rewriting what's there.**
  Adding a stage leaves the top level as it was. A statement that uses an
  instruction doesn't change when its handler moves from a block to a
  program.
- **Keep what isn't used out of sight.** A `.wap` file that uses no stores
  doesn't mention them, and the errors it can get don't ask its author to
  know about them. The Guide teaches in the same order: the first app,
  then what each harder case adds.
- **Treat a line that says nothing as a cost.** Boilerplate is text that's
  the same in every `.wap` file, or that wrappa could work out for itself.
  What only the author knows isn't boilerplate. Principle 2 asks a `.wap`
  file to write down what reaches outside the app, and that stays, as it
  can't be guessed. So does an app's id, which decides which stores it
  reaches. When a default would be wrong often enough to cause harm, the
  `.wap` file says it instead.
