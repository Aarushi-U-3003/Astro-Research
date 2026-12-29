# Project status

**Last updated: 2026-12-28.** This is a live document. Update it when the state changes. Keep
the plan of record in `PHASE2_SWEEP_PLAN.md`; this file holds only the current state and the
next action.

---

## 1. Headline

**The Phase 2 sweep is complete. All 74 cells returned a valid posterior.** The run cost about
**$49 against a $15 budget**, because the cost model was 5.5 times low. The science is sound;
only the forecast was wrong. See section 4.

| Item | State | As of |
|---|---|---|
| Phase 1 | Complete. Figures 2, 3 and 4 exist. | 2026-11-11 |
| Phase 2 code | Complete and pushed. | 2026-11-28 |
| Phase 2 sweep | **Complete. 74 of 74 cells.** | 2026-12-28 |
| Phase 2 posteriors | **In the repository**, under `Phase2/outdir_dl_*/`. | 2026-12-28 |
| EM post-processing | Not started. | 2026-12-28 |

---

## 2. Next action

Run the EM post-processing over the 74 posteriors. That is the measurement the sweep exists to
feed. The scripts are `em_sgrb_postprocessing.py`, `em_host_galaxy_postprocessing.py` and
`em_joint_postprocessing.py`.

Confirm first that the path fix of plan section 3.5 holds. The delivered directories are named
`Phase2/outdir_dl_{D}_th_{T}/`, for example `Phase2/outdir_dl_100_th_0.17/`, holding
`dl100_th0.17_result.json`.

**Verify that naming matches what the EM scripts expect before running them.** This has already
broken once.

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

### 5.2 How to read `eff`, confirmed against the run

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

### 5.3 What bounds a cell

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

## 6. Risks

1. ~~The acceptance rate is unmeasured.~~ **Resolved 2026-12-28.** It is 0.057.
2. ~~The resume path is unproven.~~ **Moot.** All 74 cells finished without a retry.
3. **The two clones have diverged.** Upstream history was rewritten and this clone was hard
   reset. Before any further submission, reconcile both clones and `git pull`. Do not assume
   the submitting clone carries this file.
4. **Cost control still depends on a human reading a number.** See section 4.3. Unresolved.
5. **`Phase2/` is committed but listed in `.gitignore`.** The results were force-added. The
   repository now holds about 370000 lines of result data. Decide whether that is intended.

---

## 7. Open items

1. **Run the EM post-processing.** This is the next action. See section 2.
2. **The 26 excluded cells now cost about $12, not $2.** Re-estimate from measured data: they
   sit below the cheapest run cell, so about 11 h each, about 290 vCPU-hours, and about 12 h of
   wall clock at 24 vCPU. Decide against that figure, not against the old model.
3. **Move the `eff` tripwire into `run_case.sh`.** A threshold in a document did not work.
4. **Lower `maxRunDuration`, still pending.** `benchmark/sweep_job.json` is unchanged at
   172800 s. The realised worst cell was 22.6 h, so a limit near 30 h is now a measured choice
   rather than a guess. **Not applied.**
5. **Do not lower the sampler settings.** `naccept=60` is the validated default. Lowering it,
   or capping `walks` through `maxmcmc`, narrows the posteriors. Posterior width is what the
   `m2` and `m3` metrics measure, so the error would land on the result and stay invisible.
   Section 4.4 shows the current settings delivered the quality they promise.
6. **Update `PHASE2_SWEEP_PLAN.md` section 4.2** with the measured `H` and `a`, or mark it
   superseded by this file. Its runtime model is wrong by 5.5x.
7. **State the SNR cut in the paper** as a selection criterion with its justification.
   `benchmark/snr_grid.csv` holds all 100 rows, so the contour is reproducible.
8. **`.venv/` is tracked in git**, 13393 files. Predates the sweep work. Left alone.

---

## 8. Decisions that are closed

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

## 9. How to update this file

- Change the date on line 3 every time.
- Put new state in sections 1, 4.1 and 6. Keep the tables; do not add prose.
- Move a finished open item out of section 7. Move a closed decision into section 8.
- Do not copy the plan here. Link to `PHASE2_SWEEP_PLAN.md` instead. Section 5 is an exception:
  it corrects the plan, so it must stay until the plan is revised.
