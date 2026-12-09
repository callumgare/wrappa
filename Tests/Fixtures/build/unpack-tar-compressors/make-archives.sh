#!/bin/sh
# Run by the fixture runner in the case's copy, before the build, with PATH=/usr/bin:/bin:/usr/sbin.
set -e
mkdir -p src/Drift
printf 'hi\n' > src/Drift/readme.txt
printf '#!/bin/sh\nexit 0\n' > src/Drift/run.sh
chmod 755 src/Drift/run.sh
cd src
bsdtar -cf ../game.tar Drift
bsdtar -czf ../game.tar.gz Drift
bsdtar -cjf ../game.tar.bz2 Drift
bsdtar -cJf ../game.tar.xz Drift
