# wrappa module

```text
wrappa module <module> [--allow-path <path>]… [--<param>=<value>]… <tool> [<arguments and options>…] [--format text|json]
wrappa module <module> [--allow-path <path>]… <tool> --help
wrappa module <module> [--allow-path <path>]…
```

Runs a module's [tool](../glossary.md#tool), a command it offers outside any
build
([extensions/extension-points.md § "REGISTER TOOL"](../extensions/extension-points.md#register-tool)):

```text
wrappa module wine audit ~/Applications/Notepad++.app
wrappa module wine shadows ~/Applications/Notepad++.app --remove=4c13…
wrappa module ./modules/platform.wap --account=alice sign-out
```

- **`<module>` is named as `USE` names one**: a core module by its name
  (`wine`), any other by its path (with `./`, `../` or `/`). A bare name
  that isn't a core module this wrappa has fails as `USE` fails,
  `unknown-module`, saying a file is written `./…` when it looks like one
  (`m.wap`). A module's
  file named here is read as the `.wap` file given to `wrappa lint` is, and
  a handler it registers as `USE` reads one, allowed or pinned by its
  `--checksum`. Its top level is run, without a tree, to find its tools.
- **`--allow-path <path>`**, before the tool's name, allows a folder or
  file the module and its handlers may be read from, as for
  [`plan`](plan.md), so a tool registered without `--checksum` can
  run. Repeatable.
- **The module's params come before the tool's name**, given as `USE`
  gives them ([modules/overview.md § "Its params"](../modules/overview.md#its-params)),
  so they're never mistaken for the tool's options. Running a tool needs
  every param without a default; listing the tools and a tool's `--help`
  need none, as which tools a module has never depends on a value.
- **What follows the tool is parsed by its signature**: its arguments and
  options, written as a statement's are, refused with exit code 2 if
  they don't match, before the tool runs. `--help` prints them, and
  `wrappa module <module>` lists the module's tools.
  - **An option is `--<name>=<value>`**, and one of kind `bool` may be
    given bare, `--<name>`, for `true`, as a statement's may
    ([wrapp/types.md § "Booleans given bare"](../wrapp/types.md#booleans-given-bare)).
  - **A value, an argument's or an option's, is read by its kind** as
    `--input` reads one ([INPUT](../wrapp/instructions/input.md)): text as
    written, anything else as its kind reads it (`--port=8123` a number,
    `--fonts=["arial"]` a list). One of a path's format
    (`host-relative-path`, `any-path`) is made absolute from the current
    directory, as every path on the command line is, and so is one in a
    list or an object.
- **It prints the value the tool returns**, as text, or as JSON with
  `--format json`. As text, a string is printed as it is, and any other
  value as JSON indented by two spaces. A tool that fails exits 1,
  printing its error.
- **It runs unsandboxed**, as a launch does
  ([isolation.md § "Tools"](../isolation.md#tools)).
- **`--format`**, `--help` and `--allow-path` are wrappa's, so a tool
  can't declare any of them, nor a module a param of their names.
