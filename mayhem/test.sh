#!/usr/bin/env bash
#
# mayhem/test.sh — RUN this repo's OWN functional test suite (already built by mayhem/build.sh).
# exit 0 = pass. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# Runs upstream's two TestFramework suites (gtest-style output), every test except the skips below:
#   CoreTest   (Core/CoreTest: strings, containers, streams, file IO, paths, hashing, threads, sockets)
#   FBuildTest (Tools/FBuild/FBuildTest: BFF parser, node graph incl. .fdb save/load, compressor,
#               include parser, project generation, compilation database, ...)
# Every test asserts values with TEST_ASSERT. A failed assert ends the runner process, so each test
# runs in its own process; one is counted passed only when it printed "[       OK ] <name>".
CORE_RUNNER="$SRC/mayhem/out/CoreTest"
FBT_RUNNER="$SRC/mayhem/out/FBuildTest"
for r in "$CORE_RUNNER" "$FBT_RUNNER"; do
  if [ ! -x "$r" ]; then
    echo "test.sh: $r missing — mayhem/build.sh must build it" >&2
    emit_ctrf "fastbuild-testframework" 0 1 0
    exit 1
  fi
done

# FBuildTest cases that cannot pass in the image, by reason (anchored ERE alternatives; '\..*' = whole group).
# (a) They compile/link C++ through the toolchain External/SDK/GCC|Clang .bff files name at fixed
#     versioned paths (e.g. /usr/bin/x86_64-linux-gnu-gcc-9, /usr/lib/llvm-14/bin), which the image
#     does not have, or they run/load what that build produces (helper exes, DLLs, the cache plugin .so,
#     test executables, remote-worker jobs).
SKIP_TOOLCHAIN='TestDLL\..*|TestExe\..*|TestFastCancel\..*|TestListDependencies\..*|TestTest\..*|TestWarnings\..*'
SKIP_TOOLCHAIN+='|TestArgs\.(ResponseFile_CommandLineQuoting|ArgumentParsing)'
SKIP_TOOLCHAIN+='|TestBuildAndLinkLibrary\.(TestBuildLib|TestBuildLib_NoRebuild|TestBuildLib_NoRebuild_BFFChange|TestLibMerge|TestLibMerge_NoRebuild|TestLibMerge_NoRebuild_BFFChange|DeleteFile)'
SKIP_TOOLCHAIN+='|TestBuildFBuild\.(BuildClean|Build_NoRebuild|Build_NoRebuild_BFFChange|BuildCleanWithCache)'
SKIP_TOOLCHAIN+='|TestCachePlugin\.(BuildPlugin|UsePlugin)'
SKIP_TOOLCHAIN+='|TestCache\.(Write|Read|ReadWrite|ConsistentCacheKeysWithDist|LightCache_IncludeUsingMacro|LightCache_IncludeUsingMacro2|LightCache_IncludeUsingMacro3|LightCache_IncludeUsingUndefinedMacros1|LightCache_IncludeUsingUndefinedMacros2|LightCache_IncludeUsingUndefinedMacros3|LightCache_IncludeHierarchy|LightCache_CyclicInclude|LightCache_ImportDirective|LightCache_ResponseFile|LightCache_NoStdInc|LightCache_NoRebuild|LightCache_MissingInclude|LightCache_CommentInDirective|ExtraFiles_GCNO)'
SKIP_TOOLCHAIN+='|TestCompiler\.(CompilerExecutableAsDependency|CompilerExecutableAsDependency_NoRebuild)'
SKIP_TOOLCHAIN+='|TestCopy\.(ObjectListChaining|ObjectListChaining2)'
SKIP_TOOLCHAIN+='|TestDistributed\.(TestWith1RemoteWorkerThread|TestWith4RemoteWorkerThreads|WithPCH|TestLocalRace|RemoteRaceWinRemote|AnonymousNamespaces|ShutdownMemoryLeak)'
SKIP_TOOLCHAIN+='|TestExec\.(BuildHelperExe|Build_ExecCommand_ExpectedSuccesses|Build_ExecCommand_NoRebuild|Build_ExecCommand_SingleInputChange|Build_ExecCommand_MultipleInputChange|Build_ExecCommand_UseStdOut|Build_ExecEnvCommand|Exclusions)'
SKIP_TOOLCHAIN+='|TestGraph\.(TestDeepGraph|TestNoStopOnFirstError)'
SKIP_TOOLCHAIN+='|TestObjectList\.(Exclusions|CompilerInputFilesRoot|ObjectListChaining|ObjectListChaining_Bad)'
SKIP_TOOLCHAIN+='|TestObject\.(Preprocessor|TestStaleDynamicDeps|ModTimeChangeBackwards|CacheUsingRelativePaths|SourceMapping|ClangExplicitLanguageType|ClangDependencyArgs|OwnerObjectList|OwnerObjectListPCH)'
SKIP_TOOLCHAIN+='|TestPrecompiledHeaders\.(TestPCH|TestPCH_NoRebuild|TestPCH_NoRebuild_BFFChange|TestPCHWithCache|TestPCHWithCache_NoRebuild|TestPCHWithCache_BFFChange|CacheUniqueness|CacheUniqueness2|Deoptimization|PCHOnly|PCHReuse|PCHMultipleUses)'
SKIP_TOOLCHAIN+='|TestUnity\.(TestCompile|TestCompile_NoRebuild|TestCompile_NoRebuild_BFFChange|TestExcludedFiles|IsolateFromUnity_Regression|UnityInputIsolatedFiles|IsolateListFile|ClangStaticAnalysis|ClangStaticAnalysis_InjectHeader|LinkMultiple|LinkMultiple_InputFiles|CacheUsingRelativePaths|NoUnityCommandLineOption|NoUnityCache)'
FBT_SKIP_RE="^(${SKIP_TOOLCHAIN})\$"
CORE_SKIP_RE='^$'   # every CoreTest case runs (TCPConnectionPool/Network use loopback only)

# A login shell sets $USER; a container build step does not. The XCode project generator
# (TestProjectGeneration.XCode/IntellisenseAndCodeSense) stamps it into project.pbxproj (Env::GetLocalUserName).
export USER="${USER:-$(id -un 2>/dev/null || echo mayhem)}"
passed=0; failed=0; skipped=0
LOG="$(mktemp)"
run_suite() { # <runner> <skip ERE> <min passed>
  local runner="$1" skip_re="$2" min="$3" p0=$passed t
  local tests
  tests=$("$runner" --gtest_list_tests 2>/dev/null | awk '/^[A-Za-z]/{g=$1} /^  [A-Za-z]/{print g $1}')
  for t in $tests; do
    if printf '%s\n' "$t" | grep -qE "$skip_re"; then skipped=$((skipped + 1)); continue; fi
    if "$runner" "--gtest_filter=$t" >"$LOG" 2>&1 && grep -qF "[       OK ] $t " "$LOG"; then
      passed=$((passed + 1))
    else
      failed=$((failed + 1)); echo "[   FAILED ] $t"; tail -n 15 "$LOG"
    fi
  done
  # The suite must actually have run.
  if [ $((passed - p0)) -lt "$min" ]; then
    echo "test.sh: only $((passed - p0)) tests passed in $(basename "$runner") (expected >= $min)" >&2
    failed=$((failed + 1))
  fi
}
cd "$SRC/Code"   # the runners locate the 'Code' dir from the cwd; scratch output goes to ../tmp (gitignored)
run_suite "$CORE_RUNNER" "$CORE_SKIP_RE" 160
run_suite "$FBT_RUNNER" "$FBT_SKIP_RE" 280
rm -f "$LOG"
emit_ctrf "fastbuild-testframework" "$passed" "$failed" "$skipped"
