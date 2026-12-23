# wrappa hash

```text
wrappa hash <path>
```

Prints the checksum `ADD --checksum` takes for a path
([ADD](../wrapp/instructions/add.md)), ready to
paste: `sha256:<hash>`, of a file's bytes or a folder's NAR serialisation.
A symlink in a folder is hashed as a symlink, not followed; the path given,
if it's a symlink itself, is followed, as an `ADD`'s source is resolved. It reads only the path it's given, and exits non-zero if it can't
read all of it.
