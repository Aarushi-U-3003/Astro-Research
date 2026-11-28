#!/bin/bash
# Submits the one-case Phase 2 benchmark to GCP Batch.
#
#   ./benchmark/submit.sh <bucket-name> [project-id]
#
# Run it from the repository root.
set -euo pipefail

BUCKET="${1:?usage: submit.sh <bucket-name> [project-id]}"
PROJECT="${2:-$(gcloud config get-value project 2>/dev/null)}"
REGION=us-central1
JOB="phase2-bench-$(date +%Y%m%d-%H%M%S)"

if [ -z "${PROJECT}" ] || [ "${PROJECT}" = "(unset)" ]; then
  echo "No project set. Pass one, or run: gcloud config set project <id>" >&2
  exit 1
fi

ACCOUNT="$(gcloud config get-value account 2>/dev/null)"

cat <<EOF

  account   ${ACCOUNT}
  project   ${PROJECT}
  bucket    gs://${BUCKET}
  region    ${REGION}
  job       ${JOB}
  machine   t2d-standard-8, 8 tasks at npool=1, on-demand
  estimate  about \$2.30 at 7 hours, about \$10 if cases run long

EOF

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
tar -czf /tmp/payload.tar.gz bilby_cbc_param_estimation.py

# The first benchmark ran with settings that did not match the committed file.
# The result recorded distance_marginalization=False while HEAD said True, so
# 40 hours measured something nobody chose. Show what is actually going up, and
# refuse to submit from a dirty working tree.
if ! git diff --quiet -- bilby_cbc_param_estimation.py; then
  echo "STOP: bilby_cbc_param_estimation.py has uncommitted changes." >&2
  echo "Commit or stash them, so the run matches a known revision." >&2
  exit 1
fi

echo
echo "  payload revision  $(git rev-parse --short HEAD) bilby_cbc_param_estimation.py"
echo "  payload settings"
tar -xzOf /tmp/payload.tar.gz bilby_cbc_param_estimation.py \
  | grep -nE "sample=|naccept=|nlive=|dlogz=|_marginalization=" \
  | sed 's/^/    /'
echo

read -r -p "Do these settings match what you intend to run? [y/N] " REPLY
case "${REPLY}" in
  [Yy]) ;;
  *) echo "aborted"; exit 1 ;;
esac

gcloud storage cp /tmp/payload.tar.gz          "gs://${BUCKET}/benchmark/payload.tar.gz"
gcloud storage cp benchmark/run_case.sh       "gs://${BUCKET}/benchmark/run_case.sh"
# run_case.sh reads its case list from cases.txt. The benchmark uses its own
# eight-point list, not the 74-cell sweep list.
gcloud storage cp benchmark/cases_benchmark.txt "gs://${BUCKET}/benchmark/cases.txt"

# 3. Let the default compute service account read and write the bucket.
SA="$(gcloud projects describe "${PROJECT}" \
       --format='value(projectNumber)')-compute@developer.gserviceaccount.com"
gcloud storage buckets add-iam-policy-binding "gs://${BUCKET}" \
  --member="serviceAccount:${SA}" \
  --role=roles/storage.objectAdmin > /dev/null
echo "granted objectAdmin to ${SA}"

# 4. Fill the bucket name into the job spec and submit.
sed "s/__BUCKET__/${BUCKET}/g" benchmark/benchmark_job.json > /tmp/job.json

gcloud batch jobs submit "${JOB}" \
  --project="${PROJECT}" \
  --location="${REGION}" \
  --config=/tmp/job.json

cat <<EOF

Submitted.

Watch the state:
  gcloud batch jobs describe ${JOB} --location=${REGION} --format='value(status.state)'

Confirm all 8 tasks landed on ONE VM:
  gcloud batch jobs describe ${JOB} --location=${REGION} \\
    --format='value(allocationPolicy.instances[0].policy.machineType,status.taskGroups)'

Follow the log:
  UID=\$(gcloud batch jobs describe ${JOB} --location=${REGION} --format='value(uid)')
  gcloud logging read "labels.job_uid=\$UID" \\
    --format='value(textPayload)' --order=asc --limit=200

Read the report when it finishes:
  gcloud storage cat gs://${BUCKET}/benchmark/results/timing_*.txt

Cancel it:
  gcloud batch jobs delete ${JOB} --location=${REGION}
EOF
