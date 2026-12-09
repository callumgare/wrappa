#!/bin/sh
# Run by the fixture runner in the case's copy, before the build, with PATH=/usr/bin:/bin:/usr/sbin.
set -e
mkdir -p src/Drift
printf 'hi\n' > src/Drift/readme.txt
printf '#!/bin/sh\nexit 0\n' > src/Drift/run.sh
chmod 755 src/Drift/run.sh
hdiutil create -quiet -srcfolder src/Drift -volname Drift -format UDZO -fs APFS game.dmg
