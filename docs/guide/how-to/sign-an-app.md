# Sign an app for distribution

Sign an app with your own code-signing identity, to share it. Every build
signs the app as its last step. What changes is the identity it signs with
([Signing](../../cli/build.md#signing)).

## Know what the default gives you

Without `--sign`, the build signs the app ad hoc, with macOS's own
`codesign`. **An ad hoc signed app opens on the Mac that built it, and
another Mac's Gatekeeper refuses it** as from an unidentified developer.
The person on that Mac can still allow it, as Apple's
[Open a Mac app from an unknown developer](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac)
describes.

That's enough for an app you build and open on your own Mac.

## 1. Find your identity

You need a code-signing identity in your keychain, such as a
`Developer ID Application` certificate from Apple's developer program. To
list the identities your keychain holds, run:

```sh
security find-identity -v -p codesigning
```

Each is listed by its SHA-1 hash and its name. Either can be given to
`--sign`.

## 2. Build with `--sign`

Give the identity to `wrappa build`. Here it builds the
[Stay Awake](../examples.md) gallery app:

```sh
wrappa build app.wap --out "Stay Awake.app" --allow-path stay-awake.sh \
    --sign "Developer ID Application: …"
```

The build then signs the app with that identity and the hardened runtime.
It also adds a secure timestamp, which asks Apple's server, so the build
needs the network for it.

wrappa signs everything executable in the app, from the inside out: each
program and library in it, then the app itself. If signing a file fails,
the build fails, naming the file.

## 3. Give the app the entitlements it needs

The hardened runtime refuses some things a program may do, such as writing
code into memory. If your program needs one of them, give the app the
entitlement with `APP --entitlement`
([APP](../../wrapp/instructions/app.md)):

```wrapp
APP --entitlement=com.apple.security.cs.allow-unsigned-executable-memory
```

The app gets exactly the entitlements its `APP`s add up to, and none
other. The wine module adds the ones Wine needs, so a Windows program's
`.wap` file needn't. `wrappa plan app.wap --format json` lists the whole
set under `app.entitlements`.

## 4. Notarise it yourself

wrappa doesn't notarise the app. That's left to you, with Apple's tools,
after the build and before you share it. Until it's notarised, another Mac
refuses it as it does an ad hoc signed one.

## If the build fails while signing

A symbolic link that leads out of the app fails the build, as signing would
refuse it. The error names the link, and the steps since the build last
checked. Remove the link in a later step, or point it inside the app. A
link inside the app is fine.

## Sign from your own app

An app that builds with wrappa's Swift library sets the same choice on its
build request, as `.adHoc` or `.identity("Developer ID Application: …")`
([Describing a build](../../swift-api.md#describing-a-build)).

## See also

- [Signing](../../cli/build.md#signing): every rule
- [wrappa build](../../cli/build.md): `--sign` and the other options
- [An app won't open](../troubleshooting/app-wont-open.md#macos-says-the-app-cant-be-opened)
