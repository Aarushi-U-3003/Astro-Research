# Phase 2 sweep plan

Date: 2026-11-27. This file is the plan of record. It supersedes `GCP_COMPUTE_PLAN.md`, and
it replaces an earlier draft of this same file whose cost model, SNR table and
recommendations were all wrong.

The code described here is committed at `2b128db` and pushed to `origin/main`.

---

## 1. Status

| Item | State |
|---|---|
| Sampler settings | Final. See section 2. |
| Grid | Final. 10 distances x 10 inclinations, `theta_jn` starts at 0.1745 rad. |
| Cells selected | 74 of 100, by network SNR contour. See section 4. |
| Infrastructure | 3 x `t2d-standard-8`, on-demand, `us-central1`. See section 5. |
| Launch | Ready. Run `./benchmark/submit_sweep.sh`. |
| Remaining 26 cells | Deferred. Decide after the first 74 finish. |

---

## 2. Final sampler settings

```python
sampler='dynesty',
sample='acceptance-walk',
naccept=60,
nlive=600,
dlogz=0.5,
check_point_delta_t=900,
resume=True,
npool=1,
check_point_plot=False,
```

All three marginalizations are `False`. All 15 parameters are sampled. `bound` is not passed,
because `dynesty.py` forces `bound="none"` for `acceptance-walk`.

The priors are unchanged from the original study design. `luminosity_distance` is
`PowerLaw(alpha=2, minimum=10, maximum=500)` and `theta_jn` is `Sine(0, np.pi)`.

---

## 3. The four defects that were fixed

The first Phase 2 attempt produced no usable posterior. One case ran 36.7 hours and reported
0.0% efficiency. The log showed no warning. There were four independent causes.

Note on source files: `dynesty==3.0.0` is installed, so `dynesty.py:293` imports
`dynesty3_utils` as `dynesty_utils`. The legacy `dynesty_utils.py` never executes. An earlier
analysis cited the legacy file and its line numbers were wrong.

### 3.1 The injection sat at zero prior density

The grid injected `theta_jn = 0.0`. The `Sine` prior density is `sin(theta)/2`, which is
exactly zero there. dynesty samples a unit cube where `u = (1 - cos(theta)) / 2`, so
`theta = 0` maps to `u = 0`, the wall of the cube.

Two separate harms followed. The posterior had to vanish at the true value, so the recovered
`theta_jn` was biased by construction. The live points also piled against the wall.

**Fix:** the grid starts at 0.1745 rad, which is 10 degrees. A short gamma-ray burst jet has
a half-opening angle of 6 to 17 degrees, so 10 degrees is still on-axis and the face-on
physics stays in the study. At 10 degrees the prior log-gradient is `cot(0.175) = 5.7`, which
shifts the posterior peak by about one fifth of a standard deviation. At 5 degrees the shift
would be a full standard deviation.

The face-on insensitivity itself is real physics and is the subject of the paper. The defect
was the prior boundary, not the inclination.

### 3.2 Boundary rejections collapsed the acceptance rate

A proposal that leaves the unit cube counts as `nfail` at `dynesty3_utils.py:608`. It costs no
likelihood call, but it still sits in the denominator at line 628:

```python
accept_ratio = accept / (accept + reject + nfail)
```

Line 701 then sets `estimated_act = 2 / accept_ratio - 1`. So free failures buy expensive
calls. The chain inflated until it hit the `maxmcmc` cap of 5000. At 2.72 ms per call that is
13.6 s per step and about 59 hours for one cell. dynesty prints `eff = 100 * it / ncall`,
which displays 0.02% as 0.0%.

Worse, lines 213-222 substitute a uniform prior draw when the chain accepts nothing. That
breaks nested sampling silently.

**Fix:** section 3.1 removes the wall. `acceptance-walk` also holds the chain length steady,
so one bad point can no longer run to the cap.

### 3.3 `nact=5` gave only 10 accepted steps

`dynesty.py:324` states that `rwalk` delivers `2 * nact` accepted steps on average. At
`nact=5` that is 10 accepted steps in a 15-dimensional space. The bilby validated default is
60.

Too few accepted steps leaves each new live point correlated with its parent. The symptom is a
posterior that comes out too narrow. The width and shape of the `luminosity_distance` and
`theta_jn` degeneracy is exactly what this study measures, so the error landed on the result.

**Fix:** `sample='acceptance-walk'` with `naccept=60`.

Note that `nact=5` made the run faster, not slower. It was a separate, quieter problem from
the 0% efficiency.

### 3.4 Three alarms were silenced

| Alarm | Where | What hid it |
|---|---|---|
| `maxmcmc` exceeded | `dynesty3_utils.py:636` | `filterwarnings("ignore", category=UserWarning)` |
| Random-point fallback | `dynesty3_utils.py:213` | `logger.setLevel(logging.ERROR)` |
| Marginalized reconstruction failed | `conversion.py:2588` | `logger.setLevel(logging.ERROR)` |

**Fix:** log levels are now `logging.WARNING`. The warning filter names one message instead of
a whole category.

### 3.5 The EM scripts read the wrong directory

The three `em_*_postprocessing.py` scripts read `Phase2/outdir_{case}_rslice/`. The sampler
writes `Phase2/outdir_{case}/`. No EM script could find a result.

**Fix:** the paths now match. `em_joint_postprocessing.py` also defaulted to
`true_thetajn=0.0`, a cell that no longer exists; it now defaults to 0.1745.

---

## 4. The SNR contour

`benchmark/snr_grid.py` builds the same interferometers and waveform generator as
`bilby_cbc_param_estimation.py`, injects every grid cell, and reads the network optimal SNR.
It runs no sampler, so 100 cells take under a minute and cost nothing. It writes
`benchmark/snr_grid.csv` (all 100 rows) and `benchmark/cases.txt` (the selected cells,
loudest first).

Each entry below is the network SNR, the tier, and the estimated single-vCPU hours. An `x`
marks a cell below the contour.

```
  dL\th        0.174       0.330       0.485       0.640       0.795       0.950       1.105       1.261       1.416       1.571
   50.0   36.4C  4    35.0C  4    32.9C  3    30.3C  3    27.5C  3    24.6C  3    22.1C  3    20.1C  3    18.8B  3    18.3B  3
   66.7   27.3C  3    26.2C  3    24.7C  3    22.7C  3    20.6C  3    18.5B  3    16.6B  3    15.0B  3    14.1B  3    13.7B  3
   83.3   21.8C  3    21.0C  3    19.7B  3    18.2B  3    16.5B  3    14.8B  3    13.3B  3    12.0B  3    11.2B  3    11.0B  3
  100.0   18.2B  3    17.5B  3    16.4B  3    15.2B  3    13.7B  3    12.3B  3    11.0B  3    10.0B  3     9.4B  3     9.1B  3
  116.7   15.6B  3    15.0B  3    14.1B  3    13.0B  3    11.8B  3    10.6B  3     9.5B  3     8.6B  3     8.0B  3     7.8A  3x
  133.3   13.6B  3    13.1B  3    12.3B  3    11.4B  3    10.3B  3     9.2B  3     8.3B  3     7.5A  2x    7.0A  2x    6.9A  2x
  150.0   12.1B  3    11.7B  3    11.0B  3    10.1B  3     9.2B  3     8.2B  3     7.4A  2x    6.7A  2x    6.2A  2x    6.1A  2x
  166.7   10.9B  3    10.5B  3     9.9B  3     9.1B  3     8.2B  3     7.4A  2x    6.6A  2x    6.0A  2x    5.6A  2x    5.5A  2x
  183.3    9.9B  3     9.5B  3     9.0B  3     8.3B  3     7.5A  2x    6.7A  2x    6.0A  2x    5.5A  2x    5.1A  2x    5.0A  2x
  200.0    9.1B  3     8.7B  3     8.2B  3     7.6A  2x    6.9A  2x    6.2A  2x    5.5A  2x    5.0A  2x     4.7A 2x    4.6A  2x
```

| Tier | Cells | SNR range | Meaning |
|---|---|---|---|
| A | 26 | 4.6 to 7.8 | Below the single-detector detection threshold |
| B | 59 | 8.0 to 19.7 | Marginal to confident detection |
| C | 15 | 20.1 to 36.4 | Loud. GW170817 was 32.4. |

The tiers are descriptive only. Every selected cell runs with identical settings.

### 4.1 Why the cut is at network SNR 8

The criterion is physical, not computational. Below about 8 there is no GW trigger. With no
trigger there is no alert, and with no alert there can be no electromagnetic follow-up. A
tier A cell therefore describes a joint GW and EM measurement that cannot occur. It is not a
weak case. It is an impossible one.

The 8 to 12 band is kept deliberately. That is the marginal regime where the
distance-inclination degeneracy is worst and where EM data helps most. A cut at 12, the
confident-detection threshold, would select only 42 cells and would remove the strongest part
of the argument.

**This exclusion must be stated in the paper as a selection criterion with its
justification.** `benchmark/snr_grid.csv` holds all 100 rows, so the contour is reproducible.

### 4.2 Runtime model

```
iterations = nlive * H
calls      = iterations * naccept / acceptance_rate
hours      = calls * seconds_per_call / 3600
```

Anchored on the one completed run: `H = 15.72` nats at network SNR 4.57, and 2.72 ms per
likelihood call at `duration=4` s and `sampling_frequency=1024` Hz. `H` is modelled to grow as
the log of the SNR, and the acceptance rate is assumed to be 0.2.

The acceptance rate is the one unmeasured input. It is also the whole risk: the cost curve is
a cliff, not a slope. At `a = 0.2` a cell costs 3 hours; at `a = 0.02` it costs 30.

---

## 5. Infrastructure, cost and runtime

| Item | Value |
|---|---|
| Total work | 214 vCPU hours, 2.89 mean per cell, range 2 to 4 |
| Machine | 3 x `t2d-standard-8`, on-demand, `us-central1` |
| Layout | 8 tasks per VM, `npool=1`, one task per physical core |
| Concurrency | 24 vCPU, which is the full `T2D_CPUS` quota |
| Wall clock | about 8.9 hours |
| Cost | about $10 at roughly $0.042 per vCPU hour. Budget $15. |
| `maxRunDuration` | 172800s, which is 48 hours, or 12x the longest modelled cell |
| `maxRetryCount` | 1 |

`t2d` is the right family because SMT is off, so one vCPU is one physical core. On `c3d`,
`c4d` or `n2d` a vCPU is a hyperthread, and eight compute-bound tasks on four physical cores
run at roughly half speed.

**The spend rate is capped at about $1.01 per hour** by the 24-vCPU quota. No failure mode can
run away overnight. Ten hours of sleep is $10 in the worst case.

The denied `T2D_CPUS` increase from 24 to 96 no longer matters. It would buy 6.7 hours of
wall clock instead of 8.9.

### 5.1 Preemption and resume

The run is on-demand, not Spot. Spot would save about $6.50 and would add preemption
recovery as a live dependency. At this price that trade is not worth it.

`run_case.sh` still syncs `Phase2/` to the bucket every 10 minutes and restores any
checkpoint at task start, so a retry resumes instead of restarting. That path has never
executed, so treat it as unproven until it does.

### 5.2 Commands

```bash
export CLOUDSDK_CORE_ACCOUNT=aarushilu3003@gmail.com
gcloud config set project astro-phase2-klance-2026

python benchmark/snr_grid.py                                  # rebuild the contour
./benchmark/submit_sweep.sh astro-phase2-klance-2026-data     # launch
./benchmark/collect.sh astro-phase2-klance-2026-data sweep    # progress and cost
```

Both submit scripts refuse a dirty working tree, print the sampler settings pulled back out
of the payload tarball, and ask for confirmation twice. `submit_sweep.sh` also checks that
`taskCount` in `sweep_job.json` matches the line count of `cases.txt`.

Confirm 3 VMs within 15 minutes of launch, not 10:

```bash
gcloud compute instances list --filter="name~phase2-sweep" --format="value(name)" | wc -l
```

---

## 6. Options considered and rejected

Record these so they are not re-opened.

| Option | Why it was rejected |
|---|---|
| Narrow the `chirp_mass` and spin priors | The true values are known, so narrowing toward them without literature support is peeking. Decided by the user. |
| `distance_marginalization=True` | Deletes `luminosity_distance` from the sampled set at `base.py:214`. The posterior returns only with `conversion_function=generate_all_bns_parameters`, and the EM pipeline consumes that posterior directly. Saves about 25 vCPU hours, which is under a dollar. Not worth an untested change on the primary measurement. |
| `phase_marginalization=True` | Approximate for a precessing waveform, and the error lands on `theta_jn`. |
| Drop the four precession parameters | Unmeasured parameters contribute almost nothing to `H`, so the gain is about 1.3x, not the 5-9x first claimed. It also changes the waveform in the methods section. Held in reserve. |
| Fix `ra` and `dec` | Imports electromagnetic information into the GW-only baseline, which is the thing the paper claims to break. |
| Relative binning, or `jim` | Ruled out by the user on 2026-11-13. |
| GPUs | Nothing in this stack batches likelihood calls. |
| Spot VMs | Saves $6.50 and adds preemption recovery as a live dependency. |
| Split the 9 loudest cells into a separate job | Premised on extreme SNR. The loudest cell is 36.4 and takes 4 hours. There is nothing to isolate. |
| A single-cell validation run before launch | No time. The settings were decided by argument instead. |

---

## 7. Open items

1. **The 26 excluded cells.** Decide after the first 74 finish.
2. **Do not lower the sampler settings for a second round.** `naccept=60` is the validated
   default, not a comfort margin. Lowering it narrows the posteriors, and posterior width is
   what the `m2` and `m3` metrics measure. The resulting constraint would look tighter than
   the truth, and the failure would be invisible in the output. If round 1 comes back cheaper
   than 214 vCPU hours, spend the surplus on the excluded cells or on a second seed per cell.
   A second seed feeds the paired-seed difference benchmark in `fig2`.
3. **`.venv/` is tracked in git**, 13393 files. This predates the sweep work. Removing it is a
   large history change and was left alone.
4. **The acceptance rate is still unmeasured.** Read it from the first finished cases with
   `./benchmark/collect.sh`. If any case reports an efficiency below 0.1%, stop the job.
