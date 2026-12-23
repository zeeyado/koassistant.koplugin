#!/bin/sh
# Headless scenarios (docs/test_automation_plan.md, layer 2): KOReader's own
# frontend with no window, in a NEW run folder per run, on the mock books.
#
#   sh tests/scenarios/run.sh [base folder] [scenario ...]
#
# base folder: where the run folder is made (default: $TMPDIR/koa_scenarios).
# scenario: a file name in tests/scenarios without .lua (default: all s*.lua),
# or the path of a scenario file elsewhere (a one-off probe in a scratch folder).
# Each run: <base>/run-<time>-<pid>/ with home/ (a fresh KOReader home, this
# plugin linked into its plugins/), Books/ (the fixture, groups written into
# the home), shots/ (screenshots) and the scenario's log. A run of several
# scenarios holds all of that once for each, in <run>/<scenario>/: nothing one
# of them leaves behind (a language, a setting, an X-Ray) reaches another, so
# any part of the set runs in any order (B1024). Nothing is
# deleted, nothing of a real KOReader home is read, and boot.lua blocks the
# network and keeps apikeys.lua out. Exit code: the number of failed scenarios.
# KOA_JOBS=<n>: n scenarios at once (default 1); each one's lines come together
# when it has ended, in the order of the list.
# KOA_BOOKS=<folder>: that folder is COPIED into Books/ too (read only at its
# source); the wiki shots use it (wiki_shots.sh, which also sets KOA_SCREEN).

TREE="$(cd "$(dirname "$0")/../.." && pwd)"
APP="/Applications/KOReader.app/Contents/koreader"
BASE="${1:-${TMPDIR:-/tmp}/koa_scenarios}"
[ $# -gt 0 ] && shift
if [ ! -x "$APP/luajit" ]; then
    echo "KOReader not found at $APP"
    exit 2
fi
if [ -n "$KOA_BOOKS" ] && [ ! -d "$KOA_BOOKS" ]; then
    echo "KOA_BOOKS is not a folder: $KOA_BOOKS"
    exit 2
fi
JOBS="${KOA_JOBS:-1}"
case "$JOBS" in
    *[!0-9]*) echo "KOA_JOBS is not a number: $JOBS"; exit 2 ;;
esac
[ "$JOBS" -ge 1 ] || JOBS=1

if [ $# -eq 0 ]; then
    set -- $(cd "$TREE/tests/scenarios" && ls s*.lua | sed 's/\.lua$//')
fi
TOTAL=$#

RUN="$BASE/run-$(date +%Y%m%d-%H%M%S)-$$"
JOBDIR="$RUN/.jobs" # <number in the list>/: its lines, its exit code, the app's process
mkdir -p "$JOBDIR" || exit 2

# What a scenario starts from, in the folder $1
make_home() {
    mkdir -p "$1/home/plugins" "$1/home/settings" "$1/Books" || return 1
    ln -s "$TREE" "$1/home/plugins/koassistant.koplugin" || return 1
    if ! (cd "$TREE" && lua tests/fixtures/mock_series/gen.lua --out "$1/Books" --home "$1/home") \
            > "$1/gen.log" 2>&1; then
        echo "   fixture generation failed, see $1/gen.log"
        return 1
    fi
    [ -z "$KOA_BOOKS" ] || cp -R "${KOA_BOOKS%/}" "$1/Books/"
}

# The scenario $1 (a name or a path), number $2 of the list
run_scenario() {
    case "$1" in
        */*|*.lua) file="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")" ;;
        *) file="$TREE/tests/scenarios/$1.lua" ;;
    esac
    s="$(basename "$file" .lua)"
    echo "== $s"
    own="$RUN"
    if [ "$TOTAL" -gt 1 ]; then
        own="$RUN/$s"
        # a name that is in the list twice
        mkdir "$own" 2>/dev/null || { own="$RUN/$s-$2"; mkdir "$own" || return 1; }
    fi
    make_home "$own" || return 1
    (cd "$APP" && exec env KO_HOME="$own/home" KOA_RUN="$own" KOA_PLUGIN="$TREE" \
        ./luajit "$file") > "$own/$s.log" 2>&1 &
    echo $! > "$JOBDIR/$2/app"
    wait $!
    code=$?
    grep -E '^  (PASS|FAIL)|^    |: [0-9]+ passed' "$own/$s.log"
    [ $code -eq 0 ] || echo "   exit $code (full log: $own/$s.log)"
    return $code
}

# One of the $JOBS: takes the next scenario nobody has taken, until the list is through
work() {
    k=0
    for scenario in "$@"; do
        k=$((k + 1))
        mkdir "$JOBDIR/$k" 2>/dev/null || continue
        run_scenario "$scenario" $k > "$JOBDIR/$k/lines" 2>&1
        echo $? > "$JOBDIR/$k/code.part"
        mv "$JOBDIR/$k/code.part" "$JOBDIR/$k/code"
    done
}

# Ctrl-C or a kill ends what still runs too
stop_run() {
    trap '' INT TERM HUP
    # shellcheck disable=SC2086
    kill $workers 2>/dev/null
    for dir in "$JOBDIR"/*; do
        [ -f "$dir/app" ] && [ ! -f "$dir/code" ] && kill "$(cat "$dir/app")" 2>/dev/null
    done
    echo "stopped"
    exit 130
}

echo "run folder: $RUN"
workers=""
trap stop_run INT TERM HUP
while [ "$JOBS" -gt 0 ]; do
    work "$@" &
    workers="$workers $!"
    JOBS=$((JOBS - 1))
done
failed=0
n=0
while [ $n -lt $TOTAL ]; do
    n=$((n + 1))
    until [ -f "$JOBDIR/$n/code" ]; do sleep 0.1; done
    cat "$JOBDIR/$n/lines"
    [ "$(cat "$JOBDIR/$n/code")" = 0 ] || failed=$((failed + 1))
done
echo "scenarios failed: $failed"
exit $failed
