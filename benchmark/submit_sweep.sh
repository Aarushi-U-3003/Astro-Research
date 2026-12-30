#!/bin/bash
# Submits a Phase 2 sweep to GCP Batch.
#
#   ./benchmark/submit_sweep.sh <bucket-name> [project-id]
#
# Run it from the repository root. benchmark/snr_grid.py must have written the
# case list first, because the task count in the job spec has to match the
# number of lines in that file.
#
# SET selects which half of the grid to run. It defaults to "selected".
#
#   SET=selected    74 cells at network SNR >= 8. DONE on 2026-12-28.
#   SET=remaining   the 26 cells below the contour. Not yet run.
#
#     SET=remaining ./benchmark/submit_sweep.sh astro-phase2-klance-2026-data
#
# The two sets use different bucket prefixes, so neither run can overwrite the
# other's checkpoints or results. Re-running SET=selected would repeat 1153
# vCPU hours of finished work, so the script asks for an extra confirmation.
#
# SMOKE=1 submits task 0 only, on one small VM. Use it to prove the VM can
# build the Python environment before the whole set tries it at once. Task 0 is
# a real case, and its checkpoint is reused by the full run, so the work counts.
set -euo pipefail

BUCKET="${1:?usage: [SET=selected|remaining] submit_sweep.sh <bucket-name> [project-id]}"
PROJECT="${2:-$(gcloud config get-value project 2>/dev/null)}"
REGION=us-central1
SMOKE="${SMOKE:-0}"
SET="${SET:-selected}"

case "${SET}" in
  selected)
    CASES=benchmark/cases.txt
    SPEC=benchmark/sweep_job.json
    PREFIX=sweep
    TAG=sweep
    # Column 9 of snr_grid.csv is the 'selected' flag.
    WANT=1
    ;;
  remaining)
    CASES=benchmark/cases_remaining.txt
    SPEC=benchmark/remaining_job.json
    PREFIX=remaining
    TAG=remain
    WANT=0
    ;;
  *)
    echo "STOP: SET must be 'selected' or 'remaining', not '${SET}'." >&2
    exit 1
    ;;
esac

if [ "${SMOKE}" = "1" ]; then
  JOB="phase2-smoke-$(date +%Y%m%d-%H%M%S)"
else
  JOB="phase2-${TAG}-$(date +%Y%m%d-%H%M%S)"
fi

if [ -z "${PROJECT}" ] || [ "${PROJECT}" = "(unset)" ]; then
  echo "No project set. Pass one, or run: gcloud config set project <id>" >&2
  exit 1
fi

# The task count and the case list are two copies of the same number. If they
# drift, Batch either skips cells or fails tasks on an empty line. Check them.
N_CASES="$(wc -l < "${CASES}" | tr -d ' ')"
N_TASKS="$(grep -o '"taskCount": *[0-9]*' "${SPEC}" | grep -o '[0-9]*')"
if [ "${SMOKE}" != "1" ] && [ "${N_CASES}" != "${N_TASKS}" ]; then
  echo "STOP: ${CASES} has ${N_CASES} cases but ${SPEC} asks for ${N_TASKS} tasks." >&2
  echo "Set taskCount to ${N_CASES}, or rerun benchmark/snr_grid.py." >&2
  exit 1
fi

ACCOUNT="$(gcloud config get-value account 2>/dev/null)"

# Column 8 is est_hours, column 9 is the selected flag. The runtime model
# behind column 8 was recalibrated on 2026-12-28 against the 74 finished
# cells, so these figures are measured, not guessed.
HOURS="$(awk -F, -v w="${WANT}" 'NR>1 && $9==w {s+=$8} END {printf "%.0f", s}' \
         benchmark/snr_grid.csv)"
COST="$(awk -v h="${HOURS}" 'BEGIN {printf "%.0f", h * 0.042}')"
WALL="$(awk -v h="${HOURS}" 'BEGIN {printf "%.0f", h / 24}')"

# A smoke run is one real case on one vCPU, so its est_hours IS its wall clock.
# The banner used to quote a flat $0.13, which was wrong by about 5x: task 0 of
# the remaining set is a 12.5 hour case. Read the figure out of the same column
# the full-set estimate uses, and add the boot disk, because a one-vCPU VM runs
# long enough for 100 GB of pd-balanced to stop being a rounding error.
#   0.042  US dollars per vCPU hour, on-demand t2d
#   0.014  US dollars per hour for a 100 GB pd-balanced boot disk
read -r SM_DL SM_TH < "${CASES}"
SMOKE_HOURS="$(awk -F, -v d="${SM_DL}" -v t="${SM_TH}" \
  'NR>1 && ($1+0)==(d+0) && ($2+0)==(t+0) {printf "%.1f", $8}' \
  benchmark/snr_grid.csv)"
SMOKE_COST="$(awk -v h="${SMOKE_HOURS:-0}" 'BEGIN {printf "%.2f", h * 0.056}')"

if [ "${SMOKE}" = "1" ]; then
cat <<EOF

  SMOKE RUN. Task 0 only.

  account   ${ACCOUNT}
  project   ${PROJECT}
  bucket    gs://${BUCKET}
  region    ${REGION}
  job       ${JOB}
  cases     1 of ${N_CASES} cells, the first line of ${CASES}
            dl=${SM_DL} theta=${SM_TH}, about ${SMOKE_HOURS} h on one vCPU
  machine   1 x t2d-standard-1, 1 task at npool=1, on-demand
  estimate  about \$${SMOKE_COST} if the case runs to the end, about \$0.01 if
            you cancel once the log says "packages ready"

  The case is real and it is long. The environment check finishes in about
  two minutes. Everything after that is task 0 of the full run, and its
  checkpoint carries over, so cancelling early wastes at most 10 minutes.

EOF
else
cat <<EOF

  account   ${ACCOUNT}
  project   ${PROJECT}
  bucket    gs://${BUCKET}/${PREFIX}
  region    ${REGION}
  job       ${JOB}
  set       ${SET}
  cases     ${N_CASES} cells, about ${HOURS} vCPU hours
  machine   3 x t2d-standard-8, 8 tasks each at npool=1, on-demand
  estimate  about \$${COST} at about ${WALL} hours wall clock on 24 vCPU

  The 24-vCPU quota caps the spend rate near \$1.01 per hour, whatever
  happens overnight.

EOF
fi

# The 74-cell set is finished. Re-running it costs 1153 vCPU hours and about
# \$48 to reproduce results that are already in the repository. Nothing else in
# this script would stop that, because a finished run leaves no local marker.
if [ "${SET}" = "selected" ] && [ "${SMOKE}" != "1" ]; then
  cat <<'EOF'
  WARNING: SET=selected ran to completion on 2026-12-28. All 74 posteriors are
  committed under Phase2/outdir_dl_*/. Submitting again repeats about 1153
  vCPU hours and about $48 of finished work.

  For the 26 cells that have NOT run, use:
    SET=remaining ./benchmark/submit_sweep.sh <bucket>

EOF
  read -r -p "Re-run the finished 74-cell set anyway? [y/N] " REPLY
  case "${REPLY}" in
    [Yy]) ;;
    *) echo "aborted"; exit 1 ;;
  esac
fi

# This research is self funded. Billing it to an employer project by accident
# is the one mistake that cannot be undone after the fact, so confirm first.
case "${ACCOUNT}" in
  *paloaltonetworks.com|*panwil2.com)
    echo "STOP: ${ACCOUNT} is a work account. Use the personal one:" >&2
    echo "  export CLOUDSDK_CORE_ACCOUNT=aarushilu3003@gmail.com" >&2
    exit 1
    ;;
esac

read -r -p "Submit and start billing this project? [y/N] " REPLY
case "${REPLY}" in
  [Yy]) ;;
  *) echo "aborted"; exit 1 ;;
esac

# 0. APIs. Harmless if they are already on. This is slow the first time.
gcloud services enable \
  batch.googleapis.com \
  compute.googleapis.com \
  storage.googleapis.com \
  logging.googleapis.com \
  --project="${PROJECT}"

# 1. Bucket. Harmless if it already exists.
gcloud storage buckets create "gs://${BUCKET}" \
  --project="${PROJECT}" --location="${REGION}" 2>/dev/null \
  || echo "bucket already exists, reusing it"

# 2. Payload: the sampler script. The distance marginalization lookup table is
# not shipped; distance_marginalization is False, and the cached table was
# built for the wrong distance prior anyway.
tar -czf /tmp/sweep_payload.tar.gz bilby_cbc_param_estimation.py

# The first benchmark ran with settings that did not match the committed file.
# The result recorded distance_marginalization=False while HEAD said True, so
# 40 hours measured something nobody chose. Show what is actually going up, and
# refuse to submit from a dirty working tree.
#
# run_case.sh and sweep_job.json are in this list for a reason. On 2026-11-28
# all 74 tasks failed with the pre-uv error, because this clone was behind
# origin and uploaded the old run_case.sh. The log read as a new fault.
if ! git diff --quiet -- bilby_cbc_param_estimation.py "${CASES}" \
                         benchmark/run_case.sh "${SPEC}"; then
  echo "STOP: the payload, the case list, run_case.sh or the job spec has" >&2
  echo "uncommitted changes. Commit or stash them, so the run matches a" >&2
  echo "known revision." >&2
  exit 1
fi

# A clean tree is not enough. A clean tree that is 3 commits behind origin
# uploads old files and looks perfectly healthy while doing it.
if git fetch -q origin main 2>/dev/null; then
  BEHIND="$(git rev-list --count HEAD..origin/main 2>/dev/null || echo 0)"
  if [ "${BEHIND}" != "0" ]; then
    echo "STOP: this clone is ${BEHIND} commit(s) behind origin/main." >&2
    echo "The bucket would get stale scripts. Run: git pull" >&2
    exit 1
  fi
else
  echo "WARNING: could not reach origin, so the staleness check was skipped." >&2
fi

echo
echo "  payload revision  $(git rev-parse --short HEAD)"
echo "  payload settings"
tar -xzOf /tmp/sweep_payload.tar.gz bilby_cbc_param_estimation.py \
  | grep -nE "sample=|naccept=|nlive=|dlogz=|_marginalization=" \
  | sed 's/^/    /'
echo

read -r -p "Do these settings match what you intend to run? [y/N] " REPLY
case "${REPLY}" in
  [Yy]) ;;
  *) echo "aborted"; exit 1 ;;
esac

gcloud storage cp /tmp/sweep_payload.tar.gz "gs://${BUCKET}/${PREFIX}/payload.tar.gz"
gcloud storage cp benchmark/run_case.sh     "gs://${BUCKET}/${PREFIX}/run_case.sh"
gcloud storage cp "${CASES}"                "gs://${BUCKET}/${PREFIX}/cases.txt"

# Read the object back and compare it with the local file. This is the only
# check that proves what the VMs will actually download. The git guards above
# can all pass while an earlier upload still sits in the bucket.
LOCAL_SHA="$(shasum -a 256 < benchmark/run_case.sh | cut -c1-16)"
REMOTE_SHA="$(gcloud storage cat "gs://${BUCKET}/${PREFIX}/run_case.sh" \
               | shasum -a 256 | cut -c1-16)"
if [ "${LOCAL_SHA}" != "${REMOTE_SHA}" ]; then
  echo "STOP: the uploaded run_case.sh does not match the local one." >&2
  echo "  local  ${LOCAL_SHA}" >&2
  echo "  bucket ${REMOTE_SHA}" >&2
  exit 1
fi
echo "  run_case.sh sha256 ${LOCAL_SHA}, local and bucket agree"
echo "  the same hash must appear in the task log as the first stamp"

# 3. Let the default compute service account read and write the bucket.
SA="$(gcloud projects describe "${PROJECT}" \
       --format='value(projectNumber)')-compute@developer.gserviceaccount.com"
gcloud storage buckets add-iam-policy-binding "gs://${BUCKET}" \
  --member="serviceAccount:${SA}" \
  --role=roles/storage.objectAdmin > /dev/null
echo "granted objectAdmin to ${SA}"

# 4. Fill the bucket name into the job spec and submit.
sed "s/__BUCKET__/${BUCKET}/g" "${SPEC}" > /tmp/sweep_job.json

# A smoke run is the same spec with the fan-out removed. One task, one small
# VM. Nothing else changes, so a pass here means the real spec works too.
if [ "${SMOKE}" = "1" ]; then
  sed -e 's/"taskCount": *[0-9]*/"taskCount": 1/' \
      -e 's/"parallelism": *[0-9]*/"parallelism": 1/' \
      -e 's/"taskCountPerNode": *[0-9]*/"taskCountPerNode": 1/' \
      -e 's/"machineType": *"[^"]*"/"machineType": "t2d-standard-1"/' \
      /tmp/sweep_job.json > /tmp/sweep_job_smoke.json
  mv /tmp/sweep_job_smoke.json /tmp/sweep_job.json
fi

gcloud batch jobs submit "${JOB}" \
  --project="${PROJECT}" \
  --location="${REGION}" \
  --config=/tmp/sweep_job.json

cat <<EOF

Submitted ${JOB}.

Watch the state:
  gcloud batch jobs describe ${JOB} --location=${REGION} --format='value(status.state)'

Count the finished tasks:
  gcloud batch jobs describe ${JOB} --location=${REGION} \\
    --format='value(status.taskGroups)'

Follow the log. Two traps here. JOB_UID, not UID: UID is read only in zsh and
the assignment fails there with "bad math expression". And --order=asc with a
small limit returns only VM boot noise, because the Batch agent writes
hundreds of lines before any task does. Pull a wide window, then grep.
  JOB_UID=\$(gcloud batch jobs describe ${JOB} --location=${REGION} --format='value(uid)')
  gcloud logging read "labels.job_uid=\$JOB_UID" \\
    --format='value(textPayload)' --order=desc --limit=2000 > /tmp/sweep.log
  grep -E "task [0-9]+:|error|Error|exit status" /tmp/sweep.log | sort -u

The setup is healthy when the log reaches these four lines, in about two
minutes. If it does, the environment is good and the rest is sampler time.
  task 0: uv <version>
  task 0: venv built with Python 3.12.x
  task 0: packages ready
  task 0: sampler starts

Pull the results down:
  gcloud storage rsync -r gs://${BUCKET}/${PREFIX}/results Phase2_results_${PREFIX}

Cancel it:
  gcloud batch jobs delete ${JOB} --location=${REGION}
EOF
