# Registry layers' performance

2026-12-16. Opening the PuTTY app spends ~35s, and quitting ~29s, in `WineKit`'s
registry layers; `PREFIX-PACK` spends seconds in `removeForPacking`.

## What was measured

On the PuTTY prefix (17,412 keys, 29,626 values), release build: reading the
three files 0.24s, `compose` 14.8s, `split` with nothing changed 12.6s,
`removeForPacking` 3.5s, writing 0.14s. An open is a split, a clear and a
compose (`WineLaunchSession.recompose`), so ~35s.

Why:

- `RegistryLayer.takes` runs `PerSessionKeys.isPerSession` (~0.17ms in a debug
  build) for every value, before looking at what the layer owns. Each call
  canonicalises the path, maps `CurrentControlSet`, builds the 32-bit views of
  the 17 per-session keys and lowercases every path it compares: 40-50 strings.
- `snapshot`, `clear` (twice per layer: values, then keys) and `split` each walk
  every value of the prefix with it, for every layer.
- `RegistryFile.keyIndex` scans every entry, lowercasing both paths per
  comparison (~3ms a lookup on `system.reg`). `clear` re-reads `allKeys` for
  each candidate key; `removeKeys` removes one subtree at a time.

## The change

1. **Per-session rules compiled once** (`PerSessionRules`): the per-session
   keys with their views and the control set, the single values, the font
   keys, as normal paths. `PerSessionKeys`' public functions use them.
2. **Ownership compiled once per composition** (`RegistryOwnership`): the
   layers' reach, normal, with what each owner's key is (a per-session key, a
   single value's key) worked out once. Asked about a key, it gives a
   `KeyOwnership`, made once per key: the key's normal path, whether it's
   per-session, its single values' names, whether it's a font key, and which of
   each layer's owners reach it. A key no layer reaches is skipped whole; a
   value is checked only in a key some layer reaches.
3. **`RegistryFile` indexed**: a dictionary from each key's normal path to its
   entry, kept by every mutation (`entries` is read-only outside it), so a key
   or value lookup, a set and a removal of a value are O(1). Removing keys is
   one pass.
4. **`compose`, `clear`, `snapshot`, `split` and `removeForPacking`** rewritten
   over these: one walk of the keys each, nothing quadratic.

Behaviour stays exactly as it is: the `wine/` fixtures (`registry-layers-*`,
`registry-edit-*`, `pack-registry-*`) are the check.

## Tests

- The existing fixtures, unchanged.
- A timing test on a generated registry of the PuTTY prefix's size: compose
  and split well under a bound the old code was far over.

## Outcome

Built as planned, with one addition found while testing: `clear` removed each
emptied key on its own, and every removal re-indexed the file, so a layer that
emptied a hundred keys re-read the file a hundred times. Which keys go is now
worked out first, and they're removed in one pass.

`PrefixRegistry` also changes a file in place now: it takes the file out of
`files` while changing it, as changing a copy still in the dictionary copied
all of it, once a value set.

On the PuTTY prefix, release build, the old code against the new:

| | Before | After |
| --- | --- | --- |
| `compose` | 16.0s | 0.14s |
| `split` | 13.6s | 0.10s |
| `clear` | 8.1s | 0.22s |
| `removeForPacking` | 3.5s | 0.14s |

Every output (the composed files, the composition, a split with changes into
each layer, the cleared files, the packed files) was compared with the old
code's on that prefix and is the same, but for a new key's time stamp.
