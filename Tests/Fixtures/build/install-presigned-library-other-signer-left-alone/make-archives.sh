# A library signed by someone else (Apple, here), as a download's libraries often are
# (Wine's, by wine-mac-builds' Developer ID): an ad hoc build that signed it again would
# rewrite it, and the same bytes as the app must hold if it doesn't.
cp /usr/lib/libgmalloc.dylib lib.dylib
mkdir -p expected-files/Resources/lib
cp lib.dylib expected-files/Resources/lib/lib.dylib
