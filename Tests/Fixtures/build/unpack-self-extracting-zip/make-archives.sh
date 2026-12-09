#!/bin/sh
# Run by the fixture runner in the case's copy, before the build, with PATH=/usr/bin:/bin:/usr/sbin.
set -e
mkdir -p src/Drift
printf 'hi\n' > src/Drift/readme.txt
printf '#!/bin/sh\nexit 0\n' > src/Drift/run.sh
chmod 755 src/Drift/run.sh
cd src && zip -q -r ../game.zip Drift && cd ..
# a DOS/PE stub ahead of the zip, as a self-extracting setup.exe has
{ printf 'MZ'; head -c 4094 /dev/zero; cat game.zip; } > setup.exe
zip -q -A setup.exe
rm game.zip
