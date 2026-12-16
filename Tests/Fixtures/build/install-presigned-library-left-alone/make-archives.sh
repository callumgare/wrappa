# A library already signed ad hoc, with no entitlements, as codesign signs one whatever
# it's given; a build that signed it again would rewrite it, and the same bytes as the
# app must hold if it doesn't.
cp /usr/lib/libgmalloc.dylib lib.dylib
codesign --force --sign - --identifier com.example.fixture.library lib.dylib
mkdir -p expected-files/Resources/lib
cp lib.dylib expected-files/Resources/lib/lib.dylib
