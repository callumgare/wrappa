game.tar.zst is a tar of Drift/readme.txt ("hi\n") compressed with zstd, made with Homebrew's zstd, as macOS has no zstd: `bsdtar -cf - Drift | zstd -q -19 > game.tar.zst`.
