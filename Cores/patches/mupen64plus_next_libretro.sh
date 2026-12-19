# The bundled libpng takes the tvOS SDK for classic Mac OS when TARGET_OS_MAC is defined and asks for <fp.h>,
# which no Apple SDK has had for twenty years. Drop that one test.
sed -i.orig 's/ || defined(__SC__) || defined(TARGET_OS_MAC)/ || defined(__SC__)/' custom/dependencies/libpng/pngpriv.h
grep -q 'defined(TARGET_OS_MAC)' custom/dependencies/libpng/pngpriv.h && sed -i.orig2 's/defined(THINK_C) || defined(__SC__) || defined(TARGET_OS_MAC)/defined(THINK_C) || defined(__SC__)/' custom/dependencies/libpng/pngpriv.h
! grep -q 'defined(TARGET_OS_MAC)' custom/dependencies/libpng/pngpriv.h
