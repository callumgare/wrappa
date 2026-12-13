# Statements and instructions: every line a statement

Date: 2026-12-13. Status: decided (review and answers below); not implemented. Follows
docs/historical-plans/2026-12-13-statement-events.md.

## Summary

Today most lines of a `.wap` file are statements, but `PARAM`, `FIELD` and a
signal's watcher `ON` are "nodes of other contexts" that aren't. From a reader's
side that split has no visible reason: `REGISTER INSTRUCTION` is a statement,
the `PARAM` under it isn't. The proposal: **every line is a statement, and every
keyword names an instruction that belongs to the contexts that take it.** What
varies between statements is whether the run order reaches them. A statement it
reaches is reported in the build's events; a statement in a definition (a
`SIGNAL`'s body, a `REGISTER KIND`'s, a window's elements) isn't. A `PARAM` is
reached where a use or a `USE` gives it its value, and is reported there with
that value.

## The current model

The terms, as docs/glossary.md has them since the instruction/statement pass:

| Term | Means |
| --- | --- |
| Node | Any line in the one line shape (`keyword item* [= expression] [AS name] [body]`), with its body. A syntax word: what a node *is* depends on its context. |
| Instruction | A kind, named by its keyword: `ADD`, `RUN`, `IF`, `STAGE`, a custom instruction. |
| Statement | One use of an instruction: a node at the top level, in a stage, a handler's body, a launch or an `ON`'s body. A `.wap` file is made of statements. |
| Step | A statement that changes the tree (`ADD`, `RUN`, `EDIT`; `START`, `STOP`, `WAIT`, `UNMOUNT` are numbered too). |
| Context | A kind of body: which nodes it takes, and what each is there. |

Nodes of other contexts: `PARAM` (a node of the signature context: first in a
`REGISTER INSTRUCTION`, `REGISTER COMMAND-RUNNER` or `SIGNAL` block, or a
module's top level), `FIELD` (a field of a `REGISTER KIND` or a signal's data),
and a `SIGNAL` block's watcher `ON` line. docs/wrapp/instructions.md §
"Nodes of other contexts" says they "are written in a body, as statements are,
but aren't statements", and "take up no instruction name".

What's reported: every statement the run order reaches gets
`statement-started` and `statement-finished`
(docs/wrapp/states-and-signals.md § "The builder's events"). A body that's a
definition isn't reached where it's written: a `REGISTER INSTRUCTION`'s body is
reported each time a use expands it; a `LAUNCH` block's isn't reported by the
build at all. Nodes of other contexts are never reported.

## The new model

- **Every line is a statement.** A statement is one use of an instruction,
  wherever it's written: the top level, a stage, a handler's body, a launch, an
  `ON`'s body, a signature, a `SIGNAL`'s or `REGISTER KIND`'s body, and any
  context an extension adds (a `UI::WINDOW`'s elements).
- **Every keyword names an instruction, which belongs to the contexts that take
  it.** `PARAM` is the signature context's, `FIELD` the kind and signal
  contexts', `ON` both the build's (listening) and the signal context's
  (declaring its watcher), `BUTTON` the elements context's. Contexts already
  say which instructions may be written where (`LAUNCH` isn't taken
  everywhere either); this only stops singling three out as not instructions.
- **An instruction's name is taken only in the contexts it belongs to.** Within
  a context, its own instructions come first; outside it, the name is free. So
  `PARAM` and `FIELD` reserve nothing in a stage, and a module's elements
  (`TEXT`, `BUTTON`) don't take names from the language. This replaces "take up
  no instruction name" with a rule every context follows, an extension's
  included.
- **A statement is reached, or it's part of a definition.** The run order
  reaches the statements of the top level, stages, launches, `ON` bodies as they
  run, and a custom instruction's body where a use expands it. It doesn't reach
  the statements of a definition, which are read when something uses it: a
  `SIGNAL`'s body, a `REGISTER KIND`'s, a window's elements, a `LAUNCH` block's
  during the build. Only reached statements have events.
- **A `PARAM` is reached where its value is given**, and reported there with
  that value as its `result`, as an `INPUT` is (Callum, 2026-12-13):
  - in a custom instruction's body, at each use that expands it;
  - in a module's top level, at its `USE`;
  - in a `SIGNAL` block, where a step arms the signal, with what it's given
    (`RUN --monitor-process=copying …`: the process);
  - in a `REGISTER COMMAND-RUNNER` block, where a `RUN` uses the runner, with
    the options that `RUN` gives it.

  The rest of a `SIGNAL`'s body (its watcher `ON`, its `FIELD`s) stays a
  definition.
- **"Node" is a line parsed to the one line shape, not yet known to be a
  statement** (Callum, 2026-12-13): matched as `keyword item* [= expression] [AS
  name] [body]`, before it's known which instruction it uses, or whether it's a
  valid statement where it's written. For a correct file the nodes and the
  statements are the same lines; node stays for what's before that's known:
  - the syntax (docs/wrapp/syntax.md § "Lines") and `fmt`'s layout, which needs
    no meaning;
  - lint's checks of lines that aren't valid statements (`unknown-instruction`,
    a keyword written in a context that doesn't take it);
  - the code's parser stage: `Node` (WrappaSyntax);
  - documentation clearly aimed at people learning wrappa's internals
    (docs/implementation-notes.md, the DocC articles on its architecture).
- **The user-facing docs say "statement"** (the glossary, the instructions, the
  events, the plan, blocks and scope) (Callum, 2026-12-13).
- **Internal terms get a glossary of their own** (Callum, 2026-12-13): an
  internals glossary that extends docs/glossary.md, for documentation aimed at
  people learning wrappa's internals. It holds "Node" and any other term only
  the internals use; docs/glossary.md drops them. An internals doc links a term
  to whichever glossary defines it (the standard one for user-facing terms such
  as statement or step); a user-facing doc never links to the internals one.

## How it differs

| | Current | New |
| --- | --- | --- |
| What's a statement | A node at the top level, in a stage, a handler, a launch or an `ON`'s body | Every line, in every context |
| `PARAM`, `FIELD`, a watcher `ON` | Nodes of other contexts, not statements, not instructions | Statements; instructions of their contexts |
| Instruction names | Global; `PARAM`, `FIELD` take up none | Belong to contexts; a context's own come first within it, free outside it |
| An extension's context (a window's elements) | Would be another kind of node of another context | Its statements are statements; its keywords instructions of that context |
| What's reported | Statements the run order reaches | The same: statements the run order reaches, definitions not |
| A custom instruction's `PARAM`s | Never reported | Reported at each use, with the value given |
| A module's `PARAM`s | Never reported | Reported at its `USE`, with the value given |
| A signal's or command runner's `PARAM`s | Never reported | Reported where a step arms the signal, or a `RUN` uses the runner, with the value given |
| "Node" | The syntax term, and what non-statements are called | A line matched to the line shape, not yet known to be a statement: the syntax, `fmt`, lint's checks of invalid lines, the code, docs on internals |
| The code's types | `Node` (parsed), `BoundNode` (bound), `PlannedStep` (a node kept whole: statements, and a launch's copied `SIGNAL`'s `PARAM`/`ON`/`FIELD`), `PlannedStatement` (one worked out while planning), `PlannedEntry` (either, in a stage's list) | `Node` stays; `BoundNode` → `BoundStatement`; `PlannedStep` and `PlannedStatement` one `PlannedStatement`, with `when`; `PlannedEntry` and the `isNode` flag go |

## Examples

A signal with a watcher (docs/wrapp/states-and-signals.md):

```dockerfile
SIGNAL copying
  PARAM installer --kind=process
  ON LOG "${param.installer.output}" MATCHES "Copying (?<done>\d+) of (?<total>\d+)"
  FIELD done --kind=number
  FIELD total --kind=number
END
```

- Current: `SIGNAL` is a statement; its `PARAM`, `ON` and `FIELD`s are nodes of
  other contexts.
- New: all five lines are statements. `SIGNAL` is reached and reported. Its
  `PARAM` is reached where a step arms the signal
  (`RUN --monitor-process=copying …`), and reported there with the process.
  The watcher `ON` and the `FIELD`s are a definition, read when the signal is
  armed, so they aren't reported.

A custom instruction:

```dockerfile
REGISTER INSTRUCTION PATCH
  PARAM file --kind=text
  RUN patch -p1 < patches/${param.file}
END

PATCH taffy-sort.diff
```

- Current: the use `PATCH taffy-sort.diff` is reported, then the `RUN` it
  expands to; the `PARAM` never is.
- New: the use, then `PARAM file --kind=text` with `result` `"taffy-sort.diff"`,
  then the `RUN`. Progress shows `#- [game -/7] PARAM file --kind=text
  "taffy-sort.diff"`, so a use's arguments are visible where they're bound.

A module's params:

```dockerfile
USE ./steam.wap --appid=440
```

- Current: the `USE` is reported, then the module's top-level statements; its
  `PARAM appid` isn't.
- New: the `USE`, then the module's `PARAM appid --kind=number` with `result`
  `440`, then the rest of its top level.

A window (the `ui` module's plan, .local/plans/in-progress/2026-11-16-ui-module.md):

```dockerfile
UI::WINDOW launcher --title="Drift"
  VSTACK
    TEXT "Choose a profile"
    BUTTON play --result=play
  END
END
```

- Current: the plan calls the body "the elements context, not instructions";
  each element a node of another context.
- New: every line is a statement; `VSTACK`, `TEXT` and `BUTTON` are instructions
  of the elements context, which the window's signature supplies (the plan's
  C1). The body is a definition, drawn when `UI::SHOW` shows the window, so
  it's never reported; `IF` and `FOR` among elements are the ordinary
  instructions in that context.

## What would change

- **Spec**:
  - docs/glossary.md: "Statement" (every line, in any context), "Instruction"
    (belongs to contexts), "Context" (says which instructions it takes and what
    each is there); "Node" moves out.
  - A new internals glossary (say docs/internals-glossary.md), extending
    docs/glossary.md: "Node", and the standard glossary's other terms that only
    internals docs use, moved there after a pass over every entry. It gets a
    row in AGENTS.md's docs table, and AGENTS.md § "Linking terms" says which
    glossary a doc links to.
  - The internals docs that use those terms link to it:
    docs/implementation-notes.md, the DocC articles on wrappa's architecture
    (*Architecture*, *The build pipeline*), and whichever others the pass finds.
  - docs/documentation-tooling.md: whether the website publishes it, with the
    internals docs it serves.
  - docs/wrapp/instructions.md: "Nodes of other contexts" becomes instructions
    of those contexts (`PARAM`, `FIELD`, a signal's `ON`).
  - docs/wrapp/blocks-and-scope.md § "Contexts": instruction names belong to
    contexts; a context's own come first within it.
  - docs/wrapp/syntax.md: "what a node is" wording.
  - docs/wrapp/states-and-signals.md § "The builder's events": reached
    vs definition; a `PARAM`'s event and `result`.
  - docs/building/planning.md: a `PARAM` in a plan's statements, with its result.
  - The `ui` plan's wording, when it's taken up.
- **Code's names** (Callum, 2026-12-13; replaces the queued `PlannedStep` →
  `PlannedNode` rename, which the new model makes wrong: a planned value is
  known to be a statement):
  - `Node` (WrappaSyntax) stays: a line matched to the shape, meaning unknown.
  - `BoundNode` → `BoundStatement`: binding has worked out its meaning.
  - `PlannedStep` and `PlannedStatement` → one `PlannedStatement`, with a
    `when` (`planned` or `built`), as the plan's JSON already has it. One
    worked out while planning is a `PlannedStatement` with `when: .planned`,
    no options, arguments or body, its `decided` and `result`, carried by
    `PlannedPoint.statement`. `isStep` looks at `when` as well as the keyword.
    `PlannedEntry` goes (a stage's `statements` are `[PlannedStatement]`), and
    so does `isNode` (a `TRIGGER` or `LAYER-HINT` is one value, its point
    pointing at the node's place rather than duplicating it).
  - A commit of its own, after the spec's, before the model's other code.
- **Code**:
  - Binder: name lookup by context, a context's own instructions first.
  - Planner: a statement point for each `PARAM` a custom instruction's use, a
    `USE`, a signal's arming or a command runner's use binds, with its value.
  - Builder: nothing new; points are reported as now.
  - Fixtures: new spec-first cases for `PARAM` events; existing event and plan
    fixtures gain the `PARAM` entries where uses bind them.
- **Names**: a custom instruction may be named `PARAM` or `FIELD` (below).

## Decided questions

- **A `SIGNAL` block's `PARAM` is reported** where a step arms the signal, with
  the process it's given (Callum, 2026-12-13).
- **A `REGISTER COMMAND-RUNNER`'s `PARAM`s are reported** where a `RUN` uses
  the runner, as a custom instruction's are (Callum, 2026-12-13).
- **A custom instruction may be named `PARAM` or `FIELD`** (`REGISTER
  INSTRUCTION PARAM`) (Callum, 2026-12-13: "I don't see why not"). Under the
  context rule, a signature's `PARAM` wins inside the signature context, and
  the custom one is used everywhere else.
- **The internals docs** (Claude's pick, as Callum asked, 2026-12-13): the docs
  written for people working on wrappa itself. They are
  docs/implementation-notes.md, docs/documentation-tooling.md,
  Tests/Fixtures/README.md, and the DocC articles *Architecture* and *The
  build pipeline*. User-facing, though technical: docs/extensions/ (for
  handler authors), docs/swift-api.md and the DocC article *Integrating
  wrappa into an app* (for callers), and the API reference's symbol
  documentation. Frozen plans in docs/historical-plans/ are exempt, as ever.
- **The proposal is taken**, pending a review of its full implications
  (Callum, 2026-12-13).

## Review (2026-12-13) and Callum's answers

A review judged the model sound with changes; its points and Callum's answers
(decision page, 2026-12-13), which override the sections above where they differ:

1. **Docs split into the general docs and an advanced section.** General docs:
   a short syntax overview, and planning in general terms. The concrete syntax
   (syntax.md's grammar) and the plan's specifics (planning.md's schema, nodes,
   keys) move to the advanced section, the only place "node" appears. Don't use
   "line" for a statement or node: one can span several lines of the file.
2. **The site has topics, each with its own sidebar** (Callum, 2026-12-13),
   with the `starlight-sidebar-topics` plugin and a switcher (names and
   placement confirmed by Callum, 2026-12-13):
   - **Guide**: writing `.wap` files and building apps (the language, building
     in general terms, the app runtime, isolation, modules, the CLI, the
     standard glossary).
   - **Creating Modules & Extensions**: module and extension authors (extension points,
     executable handlers, the extension protocol, the kit).
   - **Library API Reference**: apps that embed wrappa's Swift library
     (swift-api.md, the DocC reference), a topic of its own.
   - **Architecture**: people working on wrappa itself (the concrete syntax,
     the plan's schema and details, implementation notes, documentation
     tooling, the Second Chance history), and the **Architecture glossary**
     (the internals glossary's name), which extends the standard one.
   Any page, a Creating Modules & Extensions page's included, links an architecture term
   ("node") to the Architecture glossary; user terms stay in the standard one.
   docs/documentation-tooling.md and website/astro.config.mjs change with it.
3. **Names are free outside their contexts** (as proposed), but a custom
   instruction named like an instruction of another context is a lint warning.
   **`PARAM` is reserved** everywhere, as a signature's `PARAM` always wins
   (4). This replaces "a custom instruction may be named `PARAM`" above.
4. **A signature's `PARAM` always wins** in a body that opens with a
   signature; a misplaced one stays `wrong-context`. The signature becomes a
   context of its own in the code.
5. **What a statement is**, precisely: every node in the one shape is a
   statement; closing lines (`END`, `ELSE`, `ELSE IF`, `UNTIL`) belong to their
   block's statement; the node after `RETURN` is part of the `RETURN` statement;
   a one-line `SIGNAL x ON …`'s watcher is part of the `SIGNAL` statement; a
   handler's answer is statements too. A statement is the written use, reported
   each time it's reached.
6. **Reported each time the run order reaches it**, with the existing
   exceptions (`STAGE`, a step at the top level with a target, a branch not
   taken, a stage not built). A definition's statements are reached only through
   what uses it; a handler block's statements are part of the step they take
   part in.
7. **A command runner's `PARAM`s are listed first among its statements** in
   the `RUN`'s `handled-by`, with their values, not as events of their own.
8. **A `SIGNAL`'s `PARAM`** is reported where a step arms the signal: its
   `result` the handle's name, or `null` for a `RUN`'s own process; `when`
   `planned`; just before the arming step's `statement-started`, once per
   arming; in a restored stretch, where the signal is actually armed.
9. **"Statement" only**: the glossary drops parameter, field, element and
   watcher as role names. **"Step" stays**, its own concept (a statement that
   changes the tree, numbered, with a layer key).
10. **One `PlannedStatement` type**, `when` `planned`, `built` or `launch`;
    `PlannedEntry` and `isNode` go; a public API break (`!`, DocC pages).
11. **Lint's `wrong-context`** says "an instruction used where its context
    doesn't take it", naming the contexts that do.

Taken from the review without a decision: a custom instruction used in a
`LAUNCH` block doesn't list its `PARAM`s in launch.json; a module's `PARAM`s are
reported at its first `USE` only; KeywordTableTests' citation of § "Nodes of
other contexts" moves with that heading.

## Implementation notes (2026-12-13, Claude)

What was built, and where it departs from the sections above:

- **Commits**: the spec and site (9de210ca, 4fba6e29, 8eef363f); one
  `PlannedStatement` type and `BoundStatement` (0f5f10fa, `refactor(api)!`);
  names free outside their contexts (0c44b75e); `PARAM`s reported where
  they're given their values (the commit after).
- **The parser reads a custom instruction named like a keyword** as one line
  of words where that keyword isn't taken: a file whose custom instructions
  (its own, and those `USE … DIRECTLY` brings) share a keyword's name is parsed
  again with those names (`Signatures(custom:)`), and `wrappa fmt` does the
  same with the file's own. Otherwise a custom `TRY` in a stage would be read
  as opening a block.
- **The signature isn't a `ContextKind` of its own**: with `PARAM` reserved,
  "a signature's `PARAM` always wins" holds without one (no custom instruction
  can be named `PARAM`), and the binder's existing PARAM checks give the
  `wrong-context` for a misplaced one. Making it a context would change no
  behaviour.
- **The built file's own `PARAM`s are reported too**, as its top level
  starts, each its default: they're given their values there, as the rule
  says. The spec now names them.
- **A signal's `PARAM`s ride on the step's `StepSignal`** (`params`): the plan
  lists them just before the step, and the builder reports them just before
  its `statement-started` when it runs. A step restored from a layer doesn't
  run, so arms nothing and reports none: the spec's "restored stretch"
  wording is replaced by that.
- **`RETURN` is reserved** as `PARAM` is: a body's `RETURN` always is one, so a
  custom `RETURN` could never be used where it's taken, and the parser reads
  `RETURN` apart from every other keyword.
- **A command runner's `PARAM`s are listed in a build only**, as a custom
  instruction used in a `LAUNCH` block lists none in launch.json; they're
  left out of what a key reads beside the tree (`KeyWorker+Needs`), though
  `handled-by` in a key still lists them, as constant entries.
