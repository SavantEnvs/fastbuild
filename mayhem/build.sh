#!/usr/bin/env bash
# Build FASTBuild's fuzz targets and its own test suite without a prebuilt fbuild.
# FASTBuild builds itself with fbuild (Code/fbuild.bff); there is no bootstrap, so this compiles the
# same source sets the .bff files list (Core, FBuildCore, TestFramework, FBuildTest, LZ4/xxHash/Zstd)
# directly. Idempotent: objects are rebuilt only when their source is newer. Output dirs are under
# mayhem/out/ (gitignored by mayhem/.gitignore).
set -euo pipefail

: "${SRC:=/mayhem}"
SANITIZER_FLAGS="${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer -g}"
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC/Code"
EXT="$SRC/External"
LZ4="$EXT/LZ4/lz4-1.10.0/lib"
XXH="$EXT/xxHash/0.8.2"
ZSTD="$EXT/Zstd/zstd-1.5.7/lib"
INC="-I. -I$LZ4 -I$XXH -I$ZSTD -I$EXT/VSProjTypeExtractor"
CXXSTD="-std=c++17 -D__LINUX__ -m64 -fno-rtti -Wno-everything"

# compile <outdir> <compiler> <flags> <src...>: one object per source (paths flattened), in parallel.
compile() {
    local out="$1" cc="$2" flags="$3"; shift 3
    mkdir -p "$out"
    # a change of flags invalidates every object in this tree
    if [ "$(cat "$out/.flags" 2>/dev/null)" != "$flags" ]; then printf '%s' "$flags" > "$out/.flags"; fi
    printf '%s\n' "$@" | OUT="$out" CCX="$cc" FLAGS="$flags" xargs -P "$MAYHEM_JOBS" -I{} bash -c '
        s="{}"; o="$OUT/$(echo "$s" | tr "/." "__").o"
        if [ ! -f "$o" ] || [ "$s" -nt "$o" ] || [ "$OUT/.flags" -nt "$o" ]; then
            extra=""
            # Upstream UB at startup (FBuild ctor -> SetCurrentThreadAffinityMask: `1 << i` for i >= 32,
            # CPUInfo.cpp:120) fires on every input before any data is read, so only the shift check is
            # relaxed, on this one file; ASan and the rest of UBSan stay on and halting.
            [ "$s" = Core/Env/CPUInfo.cpp ] && extra="-fno-sanitize=shift"
            $CCX $FLAGS $extra -c "$s" -o "$o"
        fi'
}

CORE_SRCS=$(find Core -name '*.cpp' -not -path '*CoreTest*' | sort)   # Core/CoreTest is a test suite: built into $OUT/CoreTest below
FBC_SRCS=$(find Tools/FBuild/FBuildCore -name '*.cpp' | sort)
TF_SRCS=$(find TestFramework -name '*.cpp' -not -name TestMain.cpp | sort)
FBT_SRCS=$(find Tools/FBuild/FBuildTest/Tests -name '*.cpp' | sort)
CT_SRCS=$(find Core/CoreTest/Tests -name '*.cpp' | sort)
ZSTD_SRCS=$(ls $ZSTD/common/*.c $ZSTD/compress/*.c $ZSTD/decompress/*.c | grep -v -e common/debug.c -e common/threading.c -e compress/zstdmt_compress.c)
LZ4_SRCS="$LZ4/lz4.c $LZ4/lz4hc.c $LZ4/xxhash.c"
XXH_SRCS="$XXH/xxhash.c $XXH/xxh_x86dispatch.c"
CEXT="-DZSTD_DISABLE_ASM -I$ZSTD"
XXHDEF="-DXXH_NAMESPACE=xxHashLib_ -DXXH_STATIC_ASSERT(x)="

build_lib() { # <dir> <cxxflags> <cflags> <extra cxx srcs...>
    local d="$1" cxxf="$2" cf="$3"; shift 3
    compile "$d/cpp" "$CXX" "$CXXSTD $INC $cxxf" $CORE_SRCS $FBC_SRCS "$@"
    compile "$d/ext" "$CC" "$cf $CEXT" $ZSTD_SRCS $LZ4_SRCS
    compile "$d/xxh" "$CC" "$cf $XXHDEF -I$XXH" $XXH_SRCS
    # ext objects: build lib archive of everything but the explicitly-listed extra (test) sources
    rm -f "$d/libfbuild.a"
    ar rcs "$d/libfbuild.a" $(ls "$d"/cpp/Core_*.o "$d"/cpp/Tools_FBuild_FBuildCore_*.o | grep -v /Core_CoreTest_) "$d"/ext/*.o "$d"/xxh/*.o
}

OUT="$SRC/mayhem/out"

# 1) Sanitized project library (ASan+UBSan, halting) + harnesses.
# -fsanitize=fuzzer-no-link: SanCov on the project code itself (unconditionally, also without sanitizers).
FUZZ_CXX="-DRELEASE -D__ASAN__ -O1 $SANITIZER_FLAGS -fsanitize=fuzzer-no-link $DEBUG_FLAGS"
FUZZ_C="-O1 $SANITIZER_FLAGS -fsanitize=fuzzer-no-link $DEBUG_FLAGS"
build_lib "$OUT/fuzz" "$FUZZ_CXX" "$FUZZ_C"

$CC $SANITIZER_FLAGS $DEBUG_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o "$OUT/fuzz/standalone_main.o"
$CXX $SANITIZER_FLAGS $DEBUG_FLAGS -c "$SRC/mayhem/lsan_off.cc" -o "$OUT/fuzz/lsan_off.o"

LIBS="$OUT/fuzz/libfbuild.a -pthread -ldl -lrt -lm"
build_target() { # <name> <harness.cpp>
    local name="$1" src="$2"
    $CXX $CXXSTD $INC $FUZZ_CXX -I"$SRC/mayhem/harnesses" -c "$src" -o "$OUT/fuzz/$name.o"
    $CXX $SANITIZER_FLAGS $DEBUG_FLAGS $LIB_FUZZING_ENGINE "$OUT/fuzz/$name.o" "$OUT/fuzz/lsan_off.o" $LIBS -o "$SRC/$name"
    $CXX $SANITIZER_FLAGS $DEBUG_FLAGS "$OUT/fuzz/standalone_main.o" "$OUT/fuzz/$name.o" "$OUT/fuzz/lsan_off.o" $LIBS -o "$SRC/$name-standalone"
}
build_target BFFFuzzer "$SRC/mayhem/harnesses/BFFFuzzer.cpp"
for h in nodegraph_load compressor include_parser tool_manifest job; do
    build_target "fuzz_$h" "$SRC/mayhem/harnesses/fuzz_$h.cpp"
done

# 2) Upstream test suites (FBuildTest and CoreTest, each with TestFramework) with normal Release flags, for mayhem/test.sh.
TEST_CXX="-DRELEASE -O2 $COVERAGE_FLAGS"
build_lib "$OUT/test" "$TEST_CXX" "-O2 $COVERAGE_FLAGS"
compile "$OUT/test/cpp" "$CXX" "$CXXSTD $INC $TEST_CXX" $TF_SRCS $FBT_SRCS $CT_SRCS TestFramework/TestMain.cpp
$CXX $COVERAGE_FLAGS $(ls "$OUT"/test/cpp/TestFramework_*.o "$OUT"/test/cpp/Tools_FBuild_FBuildTest_*.o) \
    "$OUT/test/libfbuild.a" -pthread -ldl -lrt -lm -o "$OUT/FBuildTest"
# CoreTest (Core/CoreTest/CoreTest.bff): CoreTest + TestFramework + Core/LZ4/xxHash (all in libfbuild.a).
$CXX $COVERAGE_FLAGS $(ls "$OUT"/test/cpp/TestFramework_*.o "$OUT"/test/cpp/Core_CoreTest_*.o) \
    "$OUT/test/libfbuild.a" -pthread -ldl -lrt -lm -o "$OUT/CoreTest"
echo "build.sh: done"
