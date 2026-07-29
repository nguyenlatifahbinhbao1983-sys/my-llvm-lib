#!/usr/bin/env bash
# Benchmark a custom opt pass plugin against llvm-test-suite: correctness + speedup.
#
# Builds twice (plain baseline vs. plugin injected via `clang -fpass-plugin`),
# runs both under lit, and diffs with compare.py. Correctness = PASS/FAIL changes
# (output checked vs. bundled reference); speedup/size = metric deltas.
#
# The pass must register at an extension point (e.g. registerPipelineStartEPCallback);
# a bare -passes callback is never invoked by clang. See src/DCE.cpp for the pattern.
#
# Usage: scripts/bench-pass.sh [plugin.so] [opt-level] [subdir]
#   subdir  TEST_SUITE_SUBDIRS -- both what cmake builds AND what lit runs. Set it
#          DEEP to iterate fast: only that subtree compiles (e.g. Shootout = 14
#          files, not all ~2600 of SingleSource). A deep path skips the
#          intermediate CMakeLists that copy lit.local.cfg (which sets
#          traditional_output; without it every fpcmp VERIFY fails), so we
#          replicate that copy ourselves -- see seed_lit_local_cfgs.
# Examples:
#   scripts/bench-pass.sh                                    # MyDCE, O0, all SingleSource
#   scripts/bench-pass.sh build/lib/libMyGVN.so O0 SingleSource/Benchmarks/Shootout   # just Shootout
#
# Env overrides: TEST_SUITE_DIR, CC, CXX, LIT (default `lit`), JOBS, LIT_JOBS,
#   BASE_EXTRA/PASS_EXTRA (extra clang flags), BASE_ENV/PASS_ENV (env per build),
#   IR=<source-file> (dump base-vs-pass IR diff for one benchmark, then exit).
# Example: IR=SingleSource/Benchmarks/Shootout/heapsort.c scripts/bench-pass.sh \
#            build/lib/libMyGVN.so O0
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLUGIN="$(realpath "${1:-$ROOT/build/lib/libMyDCE.so}")"
OPTLEVEL="${2:-O0}"                       # picks cmake/caches/<OPTLEVEL>.cmake
SUBDIR="${3:-SingleSource}"               # TEST_SUITE_SUBDIRS: build + run scope (deep = fast)
TS="${TEST_SUITE_DIR:-$HOME/Documents/llvm-test-suite}"
CC="${CC:-clang-19}"
CXX="${CXX:-clang++-19}"
LIT="${LIT:-lit}"
JOBS="${JOBS:-8}"                         # ninja build parallelism
LIT_JOBS="${LIT_JOBS:-$JOBS}"             # set LIT_JOBS=1 for trustworthy timings
TAG="$(basename "$PLUGIN" .so)"           # build-dir / result-file suffix

[[ -f "$PLUGIN" ]] || { echo "error: plugin not found: $PLUGIN (build it first: cmake --build build)" >&2; exit 1; }
[[ -f "$TS/cmake/caches/${OPTLEVEL}.cmake" ]] || { echo "error: no cache cmake/caches/${OPTLEVEL}.cmake in $TS" >&2; exit 1; }

echo ">> plugin=$PLUGIN  opt=$OPTLEVEL  subdir=$SUBDIR  test-suite=$TS"
INVOKED_PWD="$PWD"                        # remembered before cd, for IR= path resolution
cd "$TS"

configure() { # <build-dir> <extra-cmake-args...>
  local bd="$1"; shift
  cmake -G Ninja -B "$bd" -C "cmake/caches/${OPTLEVEL}.cmake" \
    -DCMAKE_C_COMPILER="$CC" -DCMAKE_CXX_COMPILER="$CXX" \
    -DTEST_SUITE_SUBDIRS="$SUBDIR" \
    -DTEST_SUITE_COLLECT_COMPILE_TIME=ON \
    "$@"
  seed_lit_local_cfgs "$bd"
}

# A deep TEST_SUITE_SUBDIRS skips the parent CMakeLists that copy lit.local.cfg
# (e.g. SingleSource's sets traditional_output=True, without which the run step
# never captures program output to %o and every fpcmp VERIFY fails). lit anchors
# at lit.site.cfg (build root) and applies lit.local.cfg walking down, so
# replicate the source chain for each ancestor of SUBDIR into the build tree.
seed_lit_local_cfgs() { # <build-dir>
  local bd="$1" path="" p
  local IFS='/'
  for p in $SUBDIR; do
    path="${path:+$path/}$p"
    if [[ -f "$path/lit.local.cfg" ]]; then
      mkdir -p "$bd/$path"
      cp "$path/lit.local.cfg" "$bd/$path/lit.local.cfg"
    fi
  done
}

# baseline = no plugin; treatment = plugin injected at its EP.
BASE_EXTRA="${BASE_EXTRA:--g -fno-discard-value-names}"
PASS_EXTRA="${PASS_EXTRA:--fpass-plugin=$PLUGIN -g -fno-discard-value-names}"
# Env per build (plugin knobs must come via env, not -mllvm: cl::opt is parsed
# before the plugin loads).
BASE_ENV="${BASE_ENV:-}"
PASS_ENV="${PASS_ENV:-}"

# IR-inspection mode: `IR=<source-file> scripts/bench-pass.sh ...` dumps the
# base-vs-pass LLVM IR diff for a single benchmark and exits -- no build/run.
# It reuses BASE_EXTRA/PASS_EXTRA and the opt level, so the rewrite you see is
# what the full build would apply (the O<n> cache may add a few flags, so treat
# it as faithful to the *extra* flags, not byte-identical). Great for finding
# exactly what the pass changed on a benchmark that fails under the harness.
if [[ -n "${IR:-}" ]]; then
  # Resolve IR= against: absolute/CWD-of-testsuite, the dir you invoked from, then $TS.
  if   [[ -f "$IR" ]];              then SRC="$IR"
  elif [[ -f "$INVOKED_PWD/$IR" ]]; then SRC="$INVOKED_PWD/$IR"
  elif [[ -f "$TS/$IR" ]];          then SRC="$TS/$IR"
  else echo "error: IR source not found: $IR" >&2; exit 1; fi
  case "$SRC" in
    *.cpp|*.cc|*.cxx|*.C) COMP="$CXX" ;;
    *)                    COMP="$CC"  ;;
  esac
  echo ">> IR diff for $SRC   (opt=-$OPTLEVEL, plugin=$TAG)"
  # shellcheck disable=SC2086  # intentional word-splitting of *_EXTRA flag lists
  "$COMP" "-$OPTLEVEL" $BASE_EXTRA -emit-llvm -S "$SRC" -o ir-base.ll
  # shellcheck disable=SC2086
  "$COMP" "-$OPTLEVEL" $PASS_EXTRA -emit-llvm -S "$SRC" -o "ir-$TAG.ll"
  echo; echo "================ ir-base.ll (baseline) ================"; cat ir-base.ll
  echo; echo "================ ir-$TAG.ll (after $TAG) ================"; cat "ir-$TAG.ll"
  echo; echo "================ diff (base -> $TAG) ================"
  if diff -u ir-base.ll "ir-$TAG.ll"; then
    echo "(no IR difference -- pass changed nothing on this file)"
  fi
  echo ">> wrote $TS/ir-base.ll and $TS/ir-$TAG.ll"
  exit 0
fi

# Clean slate every run: ninja does not track the plugin .so as a dependency of
# each object, so a stale build dir would silently reuse binaries from the old
# pass and report misleading results. Wipe both build dirs and prior results.
rm -rf "build-base" "build-$TAG" base.json "$TAG.json"

configure build-base \
  -DTEST_SUITE_EXTRA_C_FLAGS="$BASE_EXTRA" \
  -DTEST_SUITE_EXTRA_CXX_FLAGS="$BASE_EXTRA"
configure "build-$TAG" \
  -DTEST_SUITE_EXTRA_C_FLAGS="$PASS_EXTRA" \
  -DTEST_SUITE_EXTRA_CXX_FLAGS="$PASS_EXTRA"

# shellcheck disable=SC2086  # intentional word-splitting of *_ENV assignments
env $BASE_ENV ninja -C build-base -j "$JOBS"
"$LIT" -j "$LIT_JOBS" -v -o base.json "build-base/$SUBDIR"
env $PASS_ENV ninja -C "build-$TAG" -j "$JOBS"
"$LIT" -j "$LIT_JOBS" -v -o "$TAG.json" "build-$TAG/$SUBDIR"

echo
echo "================ exec_time (correctness = PASS/FAIL status changes) ================"
python3 utils/compare.py base.json "$TAG.json"
echo
echo "================ compile_time ================"
python3 utils/compare.py -m compile_time base.json "$TAG.json"
echo
echo "================ code size (.text) ================"
python3 utils/compare.py -m size..text base.json "$TAG.json"
