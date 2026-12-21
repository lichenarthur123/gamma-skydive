#!/usr/bin/env bash
# Client bench suite: stepbench (frozen observations) + fullbench (whole tasks).
# Contract: docs/bench.md §5.1.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLIENT="$(cd "$ROOT/../client" && pwd)"
RUNS=3
MODE=""
YES=0
CONFIG=""
STEP_ONLY=0
FULL_ONLY=0

usage() {
    cat <<'EOF'
usage: bench/run.sh [options]

  --runs N        stepbench repetitions (default 3)
  --mode MODE     fullbench mode: dry_run or drive (default: skip fullbench)
  --yes           consent to real input injection; required with --mode drive
  --config PATH   client config file
  --step-only     run stepbench only
  --full-only     run fullbench only (requires --mode drive --yes)
  -h, --help      show this help
EOF
}

need_value() {
    if [ "$2" -lt 2 ]; then
        echo "missing value for $1" >&2
        exit 2
    fi
}

while [ $# -gt 0 ]; do
    case "$1" in
        --runs) need_value "$1" "$#"; RUNS="$2"; shift 2;;
        --mode) need_value "$1" "$#"; MODE="$2"; shift 2;;
        --yes) YES=1; shift;;
        --config) need_value "$1" "$#"; CONFIG="$2"; shift 2;;
        --step-only) STEP_ONLY=1; shift;;
        --full-only) FULL_ONLY=1; shift;;
        -h|--help) usage; exit 0;;
        *) echo "unknown option: $1" >&2; usage >&2; exit 2;;
    esac
done

if ! [[ "$RUNS" =~ ^[0-9]+$ ]] || [ "$RUNS" -lt 1 ]; then
    echo "--runs must be a positive integer" >&2
    exit 2
fi

if [ "$STEP_ONLY" -eq 1 ] && [ "$FULL_ONLY" -eq 1 ]; then
    echo "--step-only and --full-only are mutually exclusive" >&2
    exit 2
fi
if [ "$MODE" != "" ] && [ "$MODE" != "dry_run" ] && [ "$MODE" != "drive" ]; then
    echo "unknown mode: $MODE (expected dry_run or drive)" >&2
    exit 2
fi
if [ "$FULL_ONLY" -eq 1 ] && { [ "$MODE" != "drive" ] || [ "$YES" -ne 1 ]; }; then
    echo "fullbench requires --mode drive --yes" >&2
    exit 2
fi

config_args=()
if [ "$CONFIG" != "" ]; then
    config_args=(--config "$CONFIG")
fi

echo "building gamma-skydive"
if ! (cd "$CLIENT" && swift build >/dev/null); then
    echo
    echo "== conclusion =="
    echo "result: FAIL (build failed)"
    exit 1
fi
BIN="$(cd "$CLIENT" && swift build --show-bin-path)/gamma-skydive"

step_status="SKIPPED"
full_status="SKIPPED"
step_rc=0
full_rc=0

if [ "$FULL_ONLY" -eq 0 ]; then
    echo
    echo "== stepbench =="
    "$BIN" bench --manifest "$ROOT/stepbench/manifest.json" --runs "$RUNS" \
        ${config_args[@]+"${config_args[@]}"}
    step_rc=$?
    if [ "$step_rc" -eq 0 ]; then step_status="PASS"; else step_status="FAIL"; fi
fi

if [ "$STEP_ONLY" -eq 0 ]; then
    echo
    echo "== fullbench =="
    if [ "$MODE" = "drive" ] && [ "$YES" -eq 1 ]; then
        "$BIN" bench --full --manifest "$ROOT/fullbench/manifest.json" \
            --mode drive --yes --runs 1 ${config_args[@]+"${config_args[@]}"}
        full_rc=$?
        if [ "$full_rc" -eq 0 ]; then full_status="PASS"; else full_status="FAIL"; fi
    else
        echo "skipped: fullbench injects real input; run with --mode drive --yes"
    fi
fi

echo
echo "== conclusion =="
echo "stepbench: $step_status"
echo "fullbench: $full_status"
if [ "$step_rc" -ne 0 ] || [ "$full_rc" -ne 0 ]; then
    echo "result: FAIL"
    exit 1
fi
if [ "$full_status" = "SKIPPED" ]; then
    echo "result: PARTIAL (fullbench was not run)"
    exit 0
fi
echo "result: PASS"
exit 0
