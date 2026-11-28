#!/bin/bash
# Collects everything needed to diagnose a Batch job into two files.
#
#   ./benchmark/debug_job.sh <job-name> [bucket] [region]
#
# It writes:
#   <outdir>/<job>_summary.txt   state, events, task counts, bucket, filtered log
#   <outdir>/<job>_raw.log       the full log window, for grepping further
#
# Nothing prints to the terminal except the two paths, because the raw log runs
# to thousands of lines and overflows a terminal buffer.
#
# Two traps this script exists to avoid:
#   1. UID is a read-only integer in zsh, so UID=$(...) fails with
#      "bad math expression". Use JOB_UID.
#   2. --order=asc with a small limit returns only VM boot and Batch agent
#      output. The agent writes hundreds of lines before a task prints
#      anything, so a healthy job looks silent. Read descending, and wide.
set -uo pipefail

JOB="${1:?usage: debug_job.sh <job-name> [bucket] [region]}"
BUCKET="${2:-astro-phase2-klance-2026-data}"
REGION="${3:-us-central1}"
LIMIT="${LIMIT:-3000}"
OUTDIR="${OUTDIR:-/tmp}"

SUMMARY="${OUTDIR}/${JOB}_summary.txt"
RAW="${OUTDIR}/${JOB}_raw.log"

JOB_UID="$(gcloud batch jobs describe "${JOB}" --location="${REGION}" \
            --format='value(uid)' 2>/dev/null)"

{
  echo "=============== JOB ==============="
  echo "job     ${JOB}"
  echo "uid     ${JOB_UID:-<could not read; check the job name and the account>}"
  echo "region  ${REGION}"
  echo "bucket  gs://${BUCKET}"
  echo "account $(gcloud config get-value account 2>/dev/null)"
  echo "project $(gcloud config get-value project 2>/dev/null)"

  echo
  echo "=============== STATE ==============="
  gcloud batch jobs describe "${JOB}" --location="${REGION}" \
    --format='value(status.state)' 2>&1

  echo
  echo "=============== EVENTS ==============="
  gcloud batch jobs describe "${JOB}" --location="${REGION}" \
    --format='value(status.statusEvents)' 2>&1 | tr ';' '\n'

  echo
  echo "=============== TASK COUNTS ==============="
  gcloud batch jobs describe "${JOB}" --location="${REGION}" \
    --format='value(status.taskGroups)' 2>&1

  echo
  echo "=============== BUCKET ==============="
  # Results and checkpoints are the ground truth. If these are empty, no task
  # ever reached the sampler, whatever the log suggests.
  gcloud storage ls -r "gs://${BUCKET}/sweep/" 2>&1 | head -200
} > "${SUMMARY}" 2>&1

if [ -n "${JOB_UID}" ]; then
  gcloud logging read "labels.job_uid=${JOB_UID}" \
    --format='value(textPayload)' --order=desc --limit="${LIMIT}" \
    > "${RAW}" 2>&1
else
  echo "no job uid, so no log was read" > "${RAW}"
fi

{
  echo
  echo "=============== LOG SIZE ==============="
  wc -l < "${RAW}" | tr -d ' '
  echo "lines pulled, limit ${LIMIT}"

  echo
  echo "=============== TASK STAMPS ==============="
  # Every line run_case.sh prints starts with "task N:".
  grep -Eh "task [0-9]+:" "${RAW}" | sort -u | head -200

  echo
  echo "=============== FAULTS ==============="
  grep -EIh "rror|ailed|exit status|No such|ermission|denied|Killed|Traceback|Cannot|cannot|Out of memory|oom" \
    "${RAW}" \
    | grep -v "FutureWarning" \
    | sort -u | head -200
} >> "${SUMMARY}" 2>&1

echo "summary  ${SUMMARY}"
echo "raw log  ${RAW}"
