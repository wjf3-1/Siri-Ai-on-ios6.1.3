#!/usr/bin/env bash
set -euo pipefail

THEOS="${THEOS:-$HOME/theos}"
TC="$THEOS/toolchain/linux/iphone/bin"
SDK="$THEOS/sdks/iPhoneOS9.3.sdk"
VER="3.6.2"

mkdir -p deps
if [ ! -d "deps/mbedtls-$VER" ]; then
  curl -fL "https://github.com/Mbed-TLS/mbedtls/releases/download/mbedtls-$VER/mbedtls-$VER.tar.bz2" -o "/tmp/mbedtls-$VER.tar.bz2"
  tar -xjf "/tmp/mbedtls-$VER.tar.bz2" -C deps/
  rm -f "/tmp/mbedtls-$VER.tar.bz2"
fi

# Patch clock_gettime(CLOCK_MONOTONIC) for iOS < 10 compatibility
python3 - <<'EOF'
p = "deps/mbedtls-3.6.2/library/platform_util.c"
with open(p, "r") as f:
    s = f.read()
marker = "#if defined(__APPLE__) && !defined(CLOCK_MONOTONIC)"
if marker not in s:
    target = "#if (defined(_POSIX_VERSION) && _POSIX_VERSION >= 199309L) || defined(__HAIKU__)"
    patch = """#if defined(__APPLE__) && !defined(CLOCK_MONOTONIC)
#include <sys/time.h>
mbedtls_ms_time_t mbedtls_ms_time(void)
{
    struct timeval tv;
    if (gettimeofday(&tv, NULL) != 0) {
        return (mbedtls_ms_time_t) time(NULL) * 1000;
    }
    return (mbedtls_ms_time_t) tv.tv_sec * 1000 + tv.tv_usec / 1000;
}
#elif (defined(_POSIX_VERSION) && _POSIX_VERSION >= 199309L) || defined(__HAIKU__)"""
    assert target in s
    s = s.replace(target, patch, 1)
    with open(p, "w") as f:
        f.write(s)
EOF

make -C "deps/mbedtls-$VER/library" -j"$(nproc)" \
  CC="$TC/clang" \
  AR="$TC/llvm-ar" \
  RANLIB="$TC/llvm-ranlib" \
  CFLAGS="-target armv7-apple-darwin -arch armv7 -isysroot $SDK -miphoneos-version-min=6.0 -O2 -fPIC" \
  libmbedcrypto.a libmbedx509.a libmbedtls.a

ls -lh "deps/mbedtls-$VER/library"/libmbed*.a
