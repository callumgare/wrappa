#!/bin/sh
# Run by the fixture runner in the case's copy, before the build, with PATH=/usr/bin:/bin:/usr/sbin.
set -e
mkdir -p src/Drift
printf 'hi\n' > src/Drift/readme.txt
printf '#!/bin/sh\nexit 0\n' > src/Drift/run.sh
chmod 755 src/Drift/run.sh
cd src
bsdtar --format cpio -cf ../game.cpio Drift
bsdtar --format xar -cf ../game.xar Drift
bsdtar --format iso9660 -cf ../game.iso Drift
bsdtar --format 7zip -cf ../game.7z Drift
