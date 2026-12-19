# Wrapp for VS Code

Wrapp is the language of [wrappa](https://wrappa.cals.cafe)'s `.wap` files,
which build macOS apps. This extension:

- colours `.wap` files, with Wrapp's grammar at once, and exactly, from
  wrappa itself, once its language server has started;
- shows a file's problems as you write it: the syntax's at each change, and
  everything `wrappa lint` checks each time you save;
- formats a file as `wrappa fmt` does (*Format Document*);
- colours a Markdown block fenced as `wrapp`, in the editor and the preview.

## Requirements

`wrappa`, on the `PATH` or named in the setting `wrappa.path`. Without it,
files are coloured by the grammar alone.

## A folder you don't trust

In Restricted Mode, the language server only colours files and shows the
syntax's problems: a full check and formatting may run the programs a `.wap`
file names, so neither is done until you trust the folder.

## Settings

| Setting | Default | |
| --- | --- | --- |
| `wrappa.path` | (empty) | The `wrappa` to start; empty, the one on the `PATH` |

## Licence

wrappa's: the Apache License 2.0, with a runtime exception (LICENSE).
