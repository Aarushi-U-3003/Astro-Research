# Project status

**Last updated: 2026-12-29.** This is a live document. Update it when the state changes. Keep
the plan of record in `PHASE2_SWEEP_PLAN.md`; this file holds only the current state and the
next action.

---

## 1. Headline

**The Phase 2 sweep is complete. All 74 cells returned a valid posterior.** The run cost about
**$49 against a $15 budget**, because the cost model was 5.5 times low. The science is sound;
only the forecast was wrong. See section 4.

**The remaining 26 cells are now ready to launch** at a measured forecast of **$12**. See
section 6.

| Item | State | As of |
|---|---|---|
| Phase 1 | Complete. Figures 2, 3 and 4 exist. | 2026-11-11 |
| Phase 2 code | Complete and pushed. | 2026-11-28 |
| Phase 2 sweep, 74 cells | **Complete. 74 of 74.** | 2026-12-28 |
| Phase 2 posteriors | **In the repository**, under `Phase2/outdir_dl_*/`. | 2026-12-28 |
| Phase 2, remaining 26 cells | **Ready to launch. Not started.** | 2026-12-29 |
| EM post-processing | Not started. | 2026-12-29 |

---

## 2. Next action

Two independent jobs. Neither blocks the other.

**A. Launch the remaining 26 cells.** About $12 and about 12 hours.

```bash
export CLOUDSDK_CORE_ACCOUNT=aarushilu3003@gmail.com
gcloud config set project astro-phase2-klance-2026
SET=remaining ./benchmark/submit_sweep.sh astro-phase2-klance-2026-data
./benchmark/collect.sh astro-phase2-klance-2026-data remaining
```

`SET=remaining` is required. Without it the script defaults to the finished 74-cell set, and
it now stops to ask before repeating that work.

**B. Run the EM post-processing** over the 74 finished posteriors. The scripts are
`em_sgrb_postprocessing.py`, `em_host_galaxy_postprocessing.py` and
`em_joint_postprocessing.py`.

Confirm first that the path fix of plan section 3.5 holds. The delivered directories are named
`Phase2/outdir_dl_{D}_th_{T}/`, for example `Phase2/outdir_dl_100_th_0.17/`, holding
`dl100_th0.17_result.json`. **Verify that naming matches what the EM scripts expect before
running them.** This has already broken once. Deferred by the user on 2026-12-29.

---

## 3. Repository

| Item | Value |
|---|---|
| Branch | `main`, clean, level with `origin/main` |
| Last commit | `9748264`, "74 cases results from gcloud" |

**History was rewritten upstream.** Every commit up to the sweep work has a new hash; for
example `08374cd` became `58656c5`. A local `git reset --hard origin/main` then discarded the
first two versions of this file. They were recovered from the reflog at `51cb8d3`. No work was
lost, but **this clone and the submitting clone diverged**. See risk 3.

| Commit | Subject |
|---|---|
| `9748264` | 74 cases results from gcloud (touches `.DS_Store` only) |
| `9c95885` | posterior files from gcloud storage bucket (524 files, the real delivery) |
| `71b3e22` | posterior files imported from gcloud storage buckets |
| `58656c5` | Stop a stale clone from uploading old scripts to the bucket |

---

## 4. Phase 2 sweep, delivered

### 4.1 Result

| Metric | Model | **Measured** | Ratio |
|---|---|---|---|
| Cells finished | 74 | **74** | 1.0 |
| Cells failed | 0 | **0** | — |
| Total vCPU-hours | 214 | **1168** | **5.5x** |
| Cost | about $10 | **about $49** | **4.9x** |
| Wall clock at 24 vCPU | 8.9 h | **about 49 h** | 5.5x |
| Hours per cell | 2.9 mean | **15.5 median**, 12.4 to 22.6 | 5.3x |
| ms per likelihood call | 2.72 | **2.86** | 1.05 |
| Information gain `H` | 15.72 | **30.6 median**, 25.1 to 41.3 | **1.95x** |
| Acceptance rate `a` | 0.20 assumed | **0.0569 median** | **0.28x** |
| `eff` | 0.33% expected | **0.095% median** | — |

Posterior sample counts run from 1065 to 1324, median 1149.

### 4.2 Why the forecast was 5.5x low

Two independent errors, both in the call count. Neither is a speed problem; the 2.72 ms per
call estimate was good to 5%.

1. **`H` is about twice the anchor.** The anchor came from one cell at network SNR 4.57. Every
   selected cell is louder, and a louder signal carries more information. `H` sets the
   iteration count directly, through `iterations = nlive * H`.
2. **The acceptance rate is 0.057, not 0.20.** This was the known unmeasured input and the
   known cliff. It multiplies the cost by `naccept / a` per iteration.

Together `1.95 x 3.51 = 6.8`, against the observed 5.5. The remainder is per-cell spread.

### 4.3 The tripwire fired on every cell, and nobody saw it

The plan said to stop the job if any case reported an efficiency below 0.1%. The median `eff`
was **0.095%**. Every cell sat under the threshold for the whole run.

The tripwire was correct and it was useless, because it needed a human to watch a number that
only appears mid-run. **Any future rule of this kind must be enforced in `run_case.sh`, not in
a document.**

### 4.4 The results are nonetheless valid

A low `eff` is a cost symptom, not a correctness symptom. The three failure modes that would
corrupt a posterior did not occur:

| Check | Result |
|---|---|
| `walks` hit the `maxmcmc` cap | **No.** 0 of 74 logs warn. `walks ~= 60 / 0.057 ~= 1054`, well under 5000. |
| Random-point fallback fired | **No.** 0 of 74 logs mention it. |
| Fewer than 60 accepted steps | **No.** `acceptance-walk` lengthened the chain instead. |

This is the designed behaviour. `acceptance-walk` pays in time to hold statistical quality
fixed. It paid 5.5 times more than forecast and it delivered the quality.

### 4.5 Configuration as run

| Item | Value |
|---|---|
| Grid | 10 x 10. `luminosity_distance` 50 to 200 Mpc, `theta_jn` 0.1745 to 1.5708 rad. |
| Cells | 74 of 100, by a network optimal SNR >= 8 contour |
| Sampler | `dynesty`, `sample='acceptance-walk'`, `naccept=60`, `nlive=600`, `dlogz=0.5` |
| Parameters | All 15. All three marginalizations are `False`. |
| Machines | 3 x `t2d-standard-8`, on-demand, `us-central1`, 8 tasks per node, `npool=1` |
| GCP project | `astro-phase2-klance-2026`, bucket `astro-phase2-klance-2026-data` |
| Account | `aarushilu3003@gmail.com` (personal) |

**Ignore `phase2-sweep-20261128-114435_summary.txt`.** It records a job in state `FAILED` with
74 failed tasks on 2026-11-28. That is the first launch attempt, which died in under three
minutes. It is a stale artifact. The successful run is a later job, and that file does not
describe it.

---

## 5. Sampler mechanics, now measured

### 5.1 Correction to the plan of record

`PHASE2_SWEEP_PLAN.md` section 3.2 analyses `AcceptanceTrackingRWalk`. That class serves
`sample='rwalk'`, the setting the project **left**. The setting that ran,
`sample='acceptance-walk'`, routes at `dynesty.py:306` to `EnsembleWalkSampler`. The plan's
conclusion holds; its code citations point at a file that did not execute.

### 5.2 What causes what

The formula `walks = naccept / a` looks circular, because `a` is measured during the same walk
whose length it sets. It is not circular. The quantities fall into three groups, and the
arrows only point one way.

| Group | Quantity | Who sets it |
|---|---|---|
| **Knob** | `naccept` = 60 | You. It is the only input you choose. |
| **Given** | `a` = 0.057 | The likelihood geometry. You cannot choose it. |
| **Given** | `H` = 25 to 41 | The signal. Louder cells carry more information. |
| **Consequence** | `walks`, `eff`, hours, cost | Arithmetic. You never set these. |

The causal chain runs in one direction:

```
naccept (chosen) ─┐
                  ├─► walks = naccept / a ─► calls = nlive x H x walks ─► hours ─► cost
a (given) ────────┘                                         ▲
                                                 H (given) ─┘
eff = 100 / walks        a readout of walks, never an input
```

**Why `a` is not circular.** Each proposal step is one independent trial. `a` is the
probability that a trial succeeds. That probability belongs to the shape of the likelihood
contour and the proposal step size; it does not change because you take more trials. So
running a longer walk collects more successes at the same rate. It does not change the rate.

The fishing version: you want 60 fish, and the lake yields one fish per 17.5 casts. You must
make 1050 casts. The lake's yield is a fact about the lake. Casting more does not make the
fish bite more often.

**Why `tune()` is feedback, not circularity.** `dynesty3_utils.py:125` measures `a` from the
iterations just finished, then sets `walks` for the next one. That is a thermostat reading a
thermometer: measuring an output to set an input is control, not a definition that eats
itself. The damping is heavy, `delay = nlive // 10 - 1 = 59`, so it converges on the fixed
point instead of oscillating.

**Where `nfail` fits.** An out-of-bounds proposal never reaches the likelihood, so it is free
in CPU. But it still consumes one of the `walks` slots and still counts as a non-acceptance.
So it lowers `a`, which raises `walks`, which buys **real** likelihood calls. Free failures buy
expensive calls. This is why the `theta_jn = 0` prior wall was so costly, and why removing it
mattered. With the wall gone, `nfail` is now small.

**What happens if you turn the one knob.** Halving `naccept` to 30 halves `walks`, halves the
cost, and doubles `eff`. It also halves the decorrelation between a new live point and its
parent, which narrows the posterior. Posterior width is the measurement. That is why
`naccept` is fixed at 60 and why section 7 item 5 forbids lowering it: the knob that controls
cost is the same knob that controls correctness.

| If this changes | `walks` | `eff` | Cost | Posterior width |
|---|---|---|---|---|
| `naccept` up | up | down | up | wider, more correct |
| `naccept` down | down | up | down | **too narrow, silently wrong** |
| `a` up (easier geometry) | down | up | down | unchanged |
| `H` up (louder signal) | unchanged | unchanged | up | unchanged |
| `nfail` up (prior wall) | up | down | up | unchanged |

Read the last column. Only `naccept` touches it. Everything else is cost.

### 5.3 How to read `eff`, confirmed against the run

| Quantity | Meaning |
|---|---|
| `walks` | Proposal steps in one iteration. This is the cost. |
| `naccept` | The **target** accepted steps, 60. A goal, not a counter. |
| `a` | The acceptance rate. The fraction of proposals that pass. |
| `nfail` | Proposals outside the unit cube. Geometry kills them before the likelihood runs. |
| `eff` | What `dynesty` prints. `100 * it / ncall` at `dynesty/sampler.py:1187`. |

```
walks ≈ naccept / a            tune() drives this, dynesty3_utils.py:125
eff   ≈ 100 / walks  =  100 * a / naccept        (percent)
```

The formula is now verified. At the measured `a = 0.0569` it predicts `eff = 0.0948%`. The run
reported **0.095%**.

| `a` | `walks` | `eff` | Meaning |
|---|---|---|---|
| 0.5 | 120 | 0.83% | Healthy |
| 0.2 | 300 | 0.33% | What the plan assumed |
| 0.06 | 1000 | 0.10% | The tripwire |
| **0.057** | **1054** | **0.095%** | **What actually happened** |
| 0.012 | 5000 | 0.02% | The `maxmcmc` cap, never reached |

Use `eff` as the live cost gauge. Cost per cell scales as `1 / eff`.

### 5.4 What bounds a cell

1. **`a` barely moved across the grid**, from 0.053 to 0.058. It did not track SNR. Treat
   `a ~= 0.057` as a property of this likelihood and this parameter space, not of a cell.
2. **`H` is what varies**, from 25.1 to 41.3, and it does track SNR. The loud near cells cost
   most: `dl50_th0.17` took 22.6 h. The faint far cells cost least, about 12.4 h.
3. **The chain length is fixed before the iteration starts**, at `dynesty3_utils.py:192`. The
   old `rwalk` path recomputed it inside the loop at line 598 and could run away. That is gone.
4. **No configured limit binds.** `maxmcmc = 5000` and `maxRunDuration = 172800s` both sit far
   above the realised 22.6 h worst cell. Exposure was bounded only by the 24-vCPU quota, which
   holds the rate near $1.01 per hour.

---

## 6. The remaining 26 cells: forecast and launch path

### 6.1 Forecast

The runtime model in `benchmark/snr_grid.py` was recalibrated on 2026-12-28 against all 74
finished cells.

| Input | Old value | Calibrated |
|---|---|---|
| `H` | `15.72 + 5.0 * ln(SNR / 4.57)` | **`2.50 + 10.84 * ln(SNR)`**, R2 = 0.997, residual RMS 0.25 |
| `a` | 0.20 assumed | **0.0569 measured** |
| seconds per call | 0.00272 | **0.00286 measured** |

**The calibrated model re-predicts the finished sweep at 1153 vCPU hours against 1168
measured, an error of 1.3%.** That self-check is the reason to trust the forecast below.

| Quantity | Forecast for the 26 |
|---|---|
| Network SNR range | 4.6 to 7.8 |
| `H` range | 19.0 to 24.8 |
| Hours per cell | 9.5 to 12.5, mean 11.2 |
| Total | **291 vCPU hours** |
| Cost | **about $12** |
| Wall clock on 24 vCPU | **about 12 hours** |

Most expensive: `dl116_th1.57` at 12.5 h. Cheapest: `dl200_th1.57` at 9.5 h.

**Caveat.** The fit covers network SNR 8.0 to 36.4. These 26 cells sit at 4.6 to 7.8, so this
is an extrapolation below the fitted range. It is most likely an over-estimate: a faint
posterior approaches the prior, so `H` should flatten rather than keep following the log law
down. Treat $12 as a ceiling, not a point estimate.

### 6.2 What changed in the scripts

| File | Change |
|---|---|
| `benchmark/snr_grid.py` | Runtime model recalibrated. New `--remaining-out` writes the complement of the contour. Summary now prints both sets with a dollar figure. |
| `benchmark/cases_remaining.txt` | **New.** The 26 cells, loudest first. Verified disjoint from `cases.txt`. |
| `benchmark/remaining_job.json` | **New.** `taskCount` 26, `parallelism` 24, `PREFIX` `remaining`, `maxRunDuration` **108000s**. |
| `benchmark/submit_sweep.sh` | New `SET` variable selects `selected` or `remaining`. Bucket paths now follow `PREFIX`. Estimate is read from the calibrated CSV. A guard stops an accidental re-run of the finished 74. |
| `benchmark/collect.sh` | Knows the `remaining` prefix. An unknown prefix used to silently fall back to the 8-case list and report progress out of 8. |

`benchmark/cases.txt` and `benchmark/sweep_job.json` are **unchanged**, so the finished run
keeps its provenance.

The two sets use different bucket prefixes, `sweep/` and `remaining/`. Neither run can
overwrite the other's checkpoints or results.

### 6.3 On `maxRunDuration`

The new spec uses **108000s, which is 30 hours**. That is 2.4 times the 12.5 h forecast worst
cell and above the 22.6 h worst cell actually realised, so it stops a pathological cell
without threatening a healthy one.

`benchmark/sweep_job.json` is left at 172800s. It describes a job that already finished, so
changing it would edit the record of a completed run for no benefit.

### 6.4 Before launching

These 26 cells sit below network SNR 8. Plan section 4.1 excluded them because below that
threshold there is no GW trigger, so no electromagnetic follow-up could occur and the joint
measurement the paper describes cannot happen. **Running them is a completeness exercise, not
a detection claim.** Keep that distinction in the paper. The comment block in `snr_grid.py`
repeats this next to the code that writes the list.

### 6.5 The smoke run is a 12.5 hour case, not a 2 minute one

A smoke run submits task 0 of `cases_remaining.txt`, which is `116.6667 1.5708` at network
SNR 7.842. The model estimates 12.5 vCPU hours. The smoke VM is one `t2d-standard-1` at
`NPOOL=1`, so that figure is also the wall clock. A smoke run that is still going after
several hours is healthy, not stuck.

Only the first two minutes are a diagnostic. The four lines `uv <version>`, `venv built`,
`packages ready` and `sampler starts` prove the environment. Everything after that is real
science on task 0.

The banner used to quote a flat `$0.13` for a smoke run. That was wrong by about 5x. It now
reads `est_hours` out of `snr_grid.csv` for whichever case is line 1 of the selected list, and
it adds the boot disk, which stops being a rounding error on a one-vCPU VM:

| Set | Task 0 | Hours | Cost to completion |
|---|---|---|---|
| `remaining` | dl 116.7, theta 1.5708 | 12.5 | about $0.70 |
| `selected` | dl 50.0, theta 0.1745 | 20.8 | about $1.16 |

The smoke work is not thrown away. `RUN_ID` is `t${IDX}_dl${DL%%.*}_th${THETA}_npool${NPOOL}`,
and a smoke run shares the index, the case, the pool size and the `remaining` prefix with the
full run. Both therefore resolve to `t0_dl116_th1.57_npool1` and read the same checkpoint
prefix. Task 0 of the full run resumes whatever the smoke run reached.

**Do not submit the full 26 while a smoke run is still going.** The two would be the same task
index writing the same checkpoint prefix at the same time. The background loop in
`run_case.sh` rsyncs every 600 s, so cancel the smoke job first and lose at most 10 minutes.

---

## 7. Risks

1. ~~The acceptance rate is unmeasured.~~ **Resolved 2026-12-28.** It is 0.057.
2. ~~The resume path is unproven.~~ **Moot.** All 74 cells finished without a retry.
3. **The two clones have diverged.** Upstream history was rewritten and this clone was hard
   reset. Before any further submission, reconcile both clones and `git pull`. Do not assume
   the submitting clone carries this file.
4. **Cost control still depends on a human reading a number.** See section 4.3. Unresolved.
5. **`Phase2/` is committed but listed in `.gitignore`.** The results were force-added. The
   repository now holds about 370000 lines of result data. Decide whether that is intended.

---

## 8. Open items

1. **Launch the remaining 26 cells.** Ready. See section 2A and section 6.
2. **Run the EM post-processing.** Deferred by the user on 2026-12-29. See section 2B.
3. ~~Re-estimate the 26 excluded cells.~~ **Done 2026-12-29.** 291 vCPU hours, about $12. The
   model that produces that number re-predicts the finished sweep to 1.3%. See section 6.1.
4. ~~Lower `maxRunDuration`.~~ **Done for the new job only.** `benchmark/remaining_job.json`
   uses 108000 s. `benchmark/sweep_job.json` stays at 172800 s because it describes a run that
   already finished. See section 6.3.
5. **Move the `eff` tripwire into `run_case.sh`.** A threshold in a document did not work. The
   26-cell run will have the same low `eff` as the 74, near 0.095%, so a naive threshold would
   abort every task. Any check must compare against the calibrated expectation, not 0.1%.
   **Still open, and it matters more now that a second run is about to start.**
6. **Do not lower the sampler settings.** `naccept=60` is the validated default. Lowering it,
   or capping `walks` through `maxmcmc`, narrows the posteriors. Posterior width is what the
   `m2` and `m3` metrics measure, so the error would land on the result and stay invisible.
   Section 4.4 shows the current settings delivered the quality they promise. Section 5.2
   shows why this is the only knob that touches correctness.
7. **Update `PHASE2_SWEEP_PLAN.md` section 4.2** with the measured `H` and `a`, or mark it
   superseded by this file. `benchmark/snr_grid.py` now holds the calibrated model, so the
   plan is the last place carrying the wrong one.
8. **State the SNR cut in the paper** as a selection criterion with its justification. Now
   that the 26 excluded cells will also run, state clearly that they are a completeness
   exercise and not a detection claim. See section 6.4.
9. **`.venv/` is tracked in git**, 13393 files. Predates the sweep work. Left alone.

---

## 9. Decisions that are closed

Do not re-open these. `PHASE2_SWEEP_PLAN.md` section 6 holds the full reasoning.

| Option | Why it is closed |
|---|---|
| Narrow the `chirp_mass` and spin priors | The true values are known, so narrowing toward them is peeking. Decided by the user. |
| `distance_marginalization=True` | Not worth an untested change on the primary measurement. |
| `phase_marginalization=True` | The error lands on `theta_jn`. |
| Fix `ra` and `dec` | Imports EM information into the GW-only baseline. |
| Relative binning, or `jim` | Ruled out by the user on 2026-11-13. |
| GPUs | Nothing in this stack batches likelihood calls. |
| Spot VMs | Adds preemption recovery as a live dependency. |
| Lower `maxmcmc` to bound runtime | Starves the walk of accepted steps and narrows the posterior silently. |

---

## 10. How to update this file

- Change the date on line 3 every time.
- Put new state in sections 1, 4.1 and 6. Keep the tables; do not add prose.
- Move a finished open item out of section 7. Move a closed decision into section 8.
- Do not copy the plan here. Link to `PHASE2_SWEEP_PLAN.md` instead. Section 5 is an exception:
  it corrects the plan, so it must stay until the plan is revised.
