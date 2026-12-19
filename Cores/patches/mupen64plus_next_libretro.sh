# The bundled libpng and zlib take the tvOS SDK for classic Mac OS when TARGET_OS_MAC is defined (the current SDK
# always defines it): libpng then asks for <fp.h> and zlib redefines fdopen. Drop those tests; nothing else changes.
set -e
sed -i.orig 's/ || defined(__SC__) || defined(TARGET_OS_MAC)/ || defined(__SC__)/' custom/dependencies/libpng/pngpriv.h
for f in custom/dependencies/libzlib/zutil.h libretro-common/include/compat/zutil.h libretro-common/include/compat/zlib/zutil.h; do
  [ -f "$f" ] && sed -i.orig 's/#if defined(MACOS) || defined(TARGET_OS_MAC)/#if defined(MACOS)/' "$f"
done
! grep -n 'defined(TARGET_OS_MAC)' custom/dependencies/libpng/pngpriv.h custom/dependencies/libzlib/zutil.h
