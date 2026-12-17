---
title: wrappa
description: Build macOS apps from `.wap` files, a Dockerfile-like language.
template: splash
hero:
  tagline: Build macOS apps from `.wap` files, a language shaped like a Dockerfile. If Docker and Platypus had a baby.
  actions:
    - text: Get started
      link: /guide/start/install/
      icon: right-arrow
    - text: Build your first app
      link: /guide/start/first-app/
      variant: minimal
    - text: Examples
      link: /guide/examples/
      variant: minimal
---

<!-- The site's own page, the one page website/ holds by hand. Everything else is copied
     from docs/ or generated when the site is built (Scripts/build-website). -->

A `.wap` file says how an app is put together: what to download and copy in, what to
run to set it up, and what to launch when someone opens it. wrappa builds it step by
step in a sandbox, keeps layers to reuse next time, and signs the result into an
`.app`.

This one turns a shell script into a Mac app:

```dockerfile
APP --name="Stay Awake" --default-id=com.example.stay-awake
ADD stay-awake.sh MacOS/stay-awake.sh
LAUNCH MacOS/stay-awake.sh
```

```sh
wrappa build app.wap --out "Stay Awake.app" --allow-path stay-awake.sh
```

- **[Get started](/guide/start/install/)**: install wrappa and
  [build your first app](/guide/start/first-app/).
- **[How wrappa works](/guide/concepts/how-wrappa-works/)**, and
  [coming from Docker](/guide/concepts/for-docker-users/).
- **[Examples](/guide/examples/)**: a shell script, a 1994 adventure game in ScummVM,
  and a Windows program in Wine.
- **[Reference](/wrapp/overview/)**: the language, every instruction, the apps it
  builds and modules.
- **[The `wrappa` CLI](/cli/)** and **[the Swift API](/swift-api/)**, with
  [every command](/cli-reference/wrappa/) and
  [the API reference](/api/documentation/).

wrappa and the apps it builds need only a standard macOS install, macOS 15 or later:
neither Xcode nor the Command Line Tools.
