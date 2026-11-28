#!/bin/bash
# Submits the full Phase 2 sweep to GCP Batch.
#
#   ./benchmark/submit_sweep.sh <bucket-name> [project-id]
#
# Run it from the repository root. benchmark/snr_grid.py must have written
# benchmark/cases.txt first, because the task count in sweep_job.json has to
# match the number of lines in that file.
#
# SMOKE=1 submits task 0 only, on one small VM. Use it to prove the VM can
# build the Python environment before 74 tasks try it at once. Task 0 is a
# real case, and its checkpoint is reused by the full run, so the work counts.
set -euo pipefail

BUCKET="${1:?usage: submit_sweep.sh <bucket-name> [project-id]}"
PROJECT="${2:-$(gcloud config get-value project 2>/dev/null)}"
REGION=us-central1
SMOKE="${SMOKE:-0}"
CASES=benchmark/cases.txt
SPEC=benchmark/sweep_job.json

if [ "${SMOKE}" = "1" ]; then
  JOB="phase2-smoke-$(date +%Y%m%d-%H%M%S)"
else
  JOB="phase2-sweep-$(date +%Y%m%d-%H%M%S)"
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
HOURS="$(awk -F, 'NR>1 && $9==1 {s+=$8} END {printf "%.0f", s}' benchmark/snr_grid.csv)"

if [ "${SMOKE}" = "1" ]; then
cat <<EOF

  SMOKE RUN. Task 0 only.

  account   ${ACCOUNT}
  project   ${PROJECT}
  bucket    gs://${BUCKET}
  region    ${REGION}
  job       ${JOB}
  cases     1 of ${N_CASES} cells, the first line of ${CASES}
  machine   1 x t2d-standard-1, 1 task at npool=1, on-demand
  estimate  about \$0.13 if the case runs to the end, about \$0.01 if you
            cancel once the log says "packages ready"

EOF
else
cat <<EOF

  account   ${ACCOUNT}
  project   ${PROJECT}
  bucket    gs://${BUCKET}
  region    ${REGION}
  job       ${JOB}
  cases     ${N_CASES} cells, about ${HOURS} vCPU hours
  machine   3 x t2d-standard-8, 8 tasks each at npool=1, on-demand
  estimate  about \$10 at 9 hours wall clock; budget \$15

EOF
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
if ! git diff --quiet -- bilby_cbc_param_estimation.py benchmark/cases.txt; then
  echo "STOP: the payload or the case list has uncommitted changes." >&2
  echo "Commit or stash them, so the run matches a known revision." >&2
  exit 1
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

gcloud storage cp /tmp/sweep_payload.tar.gz "gs://${BUCKET}/sweep/payload.tar.gz"
gcloud storage cp benchmark/run_case.sh     "gs://${BUCKET}/sweep/run_case.sh"
gcloud storage cp "${CASES}"                "gs://${BUCKET}/sweep/cases.txt"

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
  gcloud storage rsync -r gs://${BUCKET}/sweep/results Phase2_results

Cancel it:
  gcloud batch jobs delete ${JOB} --location=${REGION}
EOF
