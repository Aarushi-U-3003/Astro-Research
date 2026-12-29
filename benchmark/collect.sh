#!/bin/bash
# Pulls the run reports from GCS and prints one table.
#
#   ./benchmark/collect.sh <bucket-name> [prefix]
#
# The prefix must match the PREFIX in the job spec:
#   benchmark   the eight-case benchmark
#   sweep       the 74 cells at network SNR >= 8
#   remaining   the 26 cells below the contour
set -euo pipefail

BUCKET="${1:?usage: collect.sh <bucket-name> [prefix]}"
PREFIX="${2:-sweep}"
TMP=$(mktemp -d)
trap 'rm -rf "${TMP}"' EXIT

# How many cases the run should produce, so the table shows progress and not
# just the cases that happen to have finished. An unknown prefix used to fall
# through to the eight-case benchmark list, which reported "12 of 8 done" for
# any larger run. Name every prefix instead.
case "${PREFIX}" in
  sweep)     CASE_LIST=benchmark/cases.txt ;;
  remaining) CASE_LIST=benchmark/cases_remaining.txt ;;
  benchmark) CASE_LIST=benchmark/cases_benchmark.txt ;;
  *)
    echo "STOP: unknown prefix '${PREFIX}'." >&2
    echo "Use one of: sweep, remaining, benchmark." >&2
    exit 1
    ;;
esac
WANT="$(wc -l < "${CASE_LIST}" | tr -d ' ')"

gcloud storage cp "gs://${BUCKET}/${PREFIX}/results/timing_*.txt" "${TMP}/" 2>/dev/null \
  || { echo "No reports yet in gs://${BUCKET}/${PREFIX}/results/"; exit 1; }

# This was an awk script. It used ENDFILE, which is a gawk extension, so the
# BSD awk on macOS printed an empty table and no error. Python is on every
# machine that runs this repository, so use it.
python3 - "${TMP}" "${WANT}" <<'PY'
import glob, os, sys

tmp, want = sys.argv[1], int(sys.argv[2])
rate = 0.042  # on-demand t2d, US dollars per vCPU hour. Verify before quoting.

rows = []
for path in sorted(glob.glob(os.path.join(tmp, "timing_*.txt"))):
    rec = {}
    for line in open(path):
        parts = line.split(None, 1)
        if len(parts) == 2:
            rec[parts[0]] = parts[1].strip()
    if "task_index" in rec:
        rows.append(rec)

rows.sort(key=lambda r: int(r["task_index"]))

head = f"{'IDX':<4} {'DL':>8} {'THETA':>7} {'EXIT':>5} {'HOURS':>7} {'VCPU_HR':>8} {'RSS_GB':>7}"
print(head)
print("-" * len(head))

total = 0.0
slowest = 0.0
failed = 0
for r in rows:
    vcpu = float(r.get("vcpu_hours", 0) or 0)
    hours = float(r.get("run_hours", 0) or 0)
    code = r.get("exit_code", "?")
    total += vcpu
    slowest = max(slowest, hours)
    if code not in ("0", "?"):
        failed += 1
    print(
        f"{r['task_index']:<4} {float(r.get('dl_mpc', 0)):>8.1f} "
        f"{float(r.get('theta_jn_rad', 0)):>7.4f} {code:>5} "
        f"{hours:>7.2f} {vcpu:>8.2f} {float(r.get('peak_rss_gb', 0)):>7.2f}"
    )

n = len(rows)
mean = total / n if n else 0.0
print("-" * len(head))
print(f"cases    {n} of {want} finished, {failed} with a non-zero exit code")
print(f"compute  {total:.0f} vCPU hours so far, {mean:.2f} mean, {slowest:.2f} h slowest")
print(f"cost     ${total * rate:.2f} so far at ${rate}/vCPU hour")
if n and n < want:
    print(f"project  {mean * want:.0f} vCPU hours total, ${mean * want * rate:.2f}")

if failed:
    print()
    print("Check the stdout log of any failed case:")
    print(f"  gcloud storage cat gs://BUCKET/PREFIX/results/stdout_<run_id>.log")
PY
