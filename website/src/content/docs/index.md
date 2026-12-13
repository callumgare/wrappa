---
title: wrappa
description: Build macOS apps from `.wap` files, a Dockerfile-like language.
template: splash
hero:
  tagline: Build macOS apps from `.wap` files, a language shaped like a Dockerfile. If Docker and Platypus had a baby.
  actions:
    - text: Read about `.wap` files
      link: /wrapp/overview/
      icon: right-arrow
    - text: The CLI
      link: /cli/
      variant: minimal
    - text: The Swift API
      link: /swift-api/
      variant: minimal
---

<!-- The site's own page, the one page website/ holds by hand. Everything else is copied
     from docs/ or generated when the site is built (Scripts/build-website). -->

A `.wap` file says how an app is put together: what to download and copy in, what to
run to set it up, and what to launch when someone opens it. wrappa plans it, builds it
step by step in a sandbox, keeping each step as a layer it can reuse, and signs the
result into an `.app`.

```dockerfile
ADD --chmod=755 --checksum=sha256:4c13… https://example.com/tool MacOS/
LAUNCH MacOS/tool
```

- **[`.wap` files](/wrapp/overview/)**: the language, from its syntax to every
  instruction.
- **[How a build runs](/execution-model/)**: the phases, and what's known when.
- **[The apps it builds](/app-runtime/)**: what an app does when it's opened.
- **[Modules](/modules/overview/)**: importing `.wap` files, and the core modules
  `wine` and `rosetta`.
- **[The `wrappa` CLI](/cli/)** and **[the Swift API](/swift-api/)**, with
  [every command](/cli-reference/wrappa/) and
  [the API reference](/api/documentation/).

wrappa and the apps it builds need only a standard macOS install, macOS 15 or later:
neither Xcode nor the Command Line Tools.
