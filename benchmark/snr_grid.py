#!/usr/bin/env python
"""
Computes the network optimal SNR for every cell of the Phase 2 grid.

This replaces the distance/inclination rectangle with an SNR contour. It runs no
sampler, so the whole grid takes under a minute and costs nothing.

The detectors, the waveform and the injection all mirror
bilby_cbc_param_estimation.py. Keep the two files in step, or the contour will
not describe the runs.

    python benchmark/snr_grid.py [--out benchmark/snr_grid.csv]

Writes: dl, theta_jn, snr_h1, snr_l1, snr_v1, snr_net, tier
"""
import argparse
import csv
import logging

import bilby
import numpy as np

bilby.core.utils.logger.setLevel(logging.ERROR)

DURATION = 4.0
SAMPLING_FREQUENCY = 1024.0
MINIMUM_FREQUENCY = 100.0
REFERENCE_FREQUENCY = 100.0
APPROXIMANT = "IMRPhenomXP_NRTidalv2"

# The grid. The theta_jn start moved off 0.0 because the Sine prior has zero
# density there, so an injection at 0.0 sits where the posterior must vanish.
DL_GRID = np.linspace(50.0, 200.0, 10)
THETA_GRID = np.linspace(0.1745, 1.5708, 10)

# Tier boundaries on the network optimal SNR.
#   A  below the single-detector detection threshold. No GW trigger, so no
#      electromagnetic follow-up could ever happen. Not a weak case: an
#      unphysical one.
#   B  marginal to confident detection. This is where the degeneracy is
#      worst and where electromagnetic data helps most.
#   C  loud. GW170817 sat at network SNR 32.4.
TIERS = [("A", 0.0, 8.0), ("B", 8.0, 20.0), ("C", 20.0, float("inf"))]

# Default contour. Cells below this network SNR are not run.
DEFAULT_MIN_SNR = 8.0

# Runtime model, in hours on one AMD Milan vCPU.
#
#   iterations    = nlive * H
#   calls         = iterations * naccept / acceptance_rate
#   hours         = calls * seconds_per_call / 3600
#
# H is the information gain. It was measured at 15.72 for the faintest cell
# (network SNR 4.57) and grows roughly as the log of the SNR. The other
# constants come from the same completed run: 2.72 ms per likelihood call at
# duration=4 s and sampling_frequency=1024 Hz.
NLIVE = 600
NACCEPT = 60
ACCEPTANCE_RATE = 0.2
SECONDS_PER_CALL = 0.00272
H_REF, SNR_REF, H_SLOPE = 15.72, 4.57, 5.0


def hours_for(snr):
    """Estimated single-vCPU hours for one cell at the given network SNR."""
    information_gain = H_REF + H_SLOPE * np.log(max(snr, SNR_REF) / SNR_REF)
    calls = NLIVE * information_gain * NACCEPT / ACCEPTANCE_RATE
    return calls * SECONDS_PER_CALL / 3600.0

BASE_PARAMETERS = dict(
    mass_1=1.4,
    mass_2=1.3,
    a_1=0.05,
    a_2=0.03,
    tilt_1=0.5,
    tilt_2=1.0,
    phi_12=1.7,
    phi_jl=0.3,
    luminosity_distance=200.0,
    theta_jn=1.57,
    psi=2.659,
    phase=1.3,
    geocent_time=1126259642.413,
    ra=1.375,
    dec=-1.2108,
    lambda_1=300.0,
    lambda_2=550.0,
)


def tier_of(snr):
    for name, low, high in TIERS:
        if low <= snr < high:
            return name
    return TIERS[-1][0]


def build():
    """Builds the interferometers and the waveform generator once."""
    waveform_generator = bilby.gw.WaveformGenerator(
        duration=DURATION,
        sampling_frequency=SAMPLING_FREQUENCY,
        frequency_domain_source_model=bilby.gw.source.lal_binary_neutron_star,
        parameter_conversion=(
            bilby.gw.conversion.convert_to_lal_binary_neutron_star_parameters
        ),
        waveform_arguments=dict(
            waveform_approximant=APPROXIMANT,
            reference_frequency=REFERENCE_FREQUENCY,
            minimum_frequency=MINIMUM_FREQUENCY,
        ),
    )

    ifos = bilby.gw.detector.InterferometerList(["H1", "L1", "V1"])
    for ifo in ifos:
        ifo.minimum_frequency = MINIMUM_FREQUENCY
    # Design-sensitivity PSDs with no injected signal. The optimal SNR needs the
    # PSD and the frequency mask only, not the strain realisation.
    ifos.set_strain_data_from_power_spectral_densities(
        sampling_frequency=SAMPLING_FREQUENCY,
        duration=DURATION,
        start_time=BASE_PARAMETERS["geocent_time"] - 2,
    )
    return ifos, waveform_generator


def snr_for(ifos, waveform_generator, dl, theta_jn):
    """Returns the per-detector and network optimal SNR for one cell."""
    parameters = dict(BASE_PARAMETERS, luminosity_distance=dl, theta_jn=theta_jn)
    res = bilby.gw.conversion.generate_tidal_parameters(parameters)
    parameters = res[0] if isinstance(res, tuple) else res

    polarizations = waveform_generator.frequency_domain_strain(parameters)

    per_ifo = {}
    for ifo in ifos:
        signal = ifo.get_detector_response(polarizations, parameters)
        per_ifo[ifo.name] = float(np.real(ifo.optimal_snr_squared(signal)) ** 0.5)
    network = float(sum(v ** 2 for v in per_ifo.values()) ** 0.5)
    return per_ifo, network


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", default="benchmark/snr_grid.csv")
    parser.add_argument(
        "--cases-out",
        default="benchmark/cases.txt",
        help="one 'dl theta' line per selected cell, loudest first",
    )
    parser.add_argument("--min-snr", type=float, default=DEFAULT_MIN_SNR)
    args = parser.parse_args()

    ifos, waveform_generator = build()

    rows = []
    for dl in DL_GRID:
        for theta_jn in THETA_GRID:
            per_ifo, network = snr_for(ifos, waveform_generator, dl, theta_jn)
            rows.append(
                dict(
                    dl=round(float(dl), 4),
                    theta_jn=round(float(theta_jn), 4),
                    snr_h1=round(per_ifo["H1"], 3),
                    snr_l1=round(per_ifo["L1"], 3),
                    snr_v1=round(per_ifo["V1"], 3),
                    snr_net=round(network, 3),
                    tier=tier_of(network),
                    est_hours=round(hours_for(network), 2),
                    selected=int(network >= args.min_snr),
                )
            )

    with open(args.out, "w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)

    # Loudest first. The loudest cells take the longest, so starting them first
    # stops a straggler from setting the finish time of the whole sweep.
    chosen = sorted(
        (r for r in rows if r["selected"]),
        key=lambda r: -r["snr_net"],
    )
    with open(args.cases_out, "w") as handle:
        for r in chosen:
            handle.write(f"{r['dl']:.4f} {r['theta_jn']:.4f}\n")

    # A readable map, so the contour can be checked by eye before anything runs.
    print("network optimal SNR, tier, and estimated single-vCPU hours")
    print("  dL\\th " + "".join(f"{t:>12.3f}" for t in THETA_GRID))
    for dl in DL_GRID:
        cells = [r for r in rows if abs(r["dl"] - round(float(dl), 4)) < 1e-6]
        line = f"{dl:7.1f}"
        for cell in cells:
            mark = " " if cell["selected"] else "x"
            line += f"{cell['snr_net']:>7.1f}{cell['tier']}{cell['est_hours']:>3.0f}{mark}"
        print(line)
    print("  'x' marks a cell below the SNR contour. It is not run.")

    print()
    for name, _, _ in TIERS:
        members = [r["snr_net"] for r in rows if r["tier"] == name]
        if members:
            print(
                f"tier {name}: {len(members):3d} cells, "
                f"SNR {min(members):.1f} to {max(members):.1f}"
            )
        else:
            print(f"tier {name}:   0 cells")

    total_hours = sum(r["est_hours"] for r in chosen)
    print()
    print(f"contour      network SNR >= {args.min_snr}")
    print(f"selected     {len(chosen)} of {len(rows)} cells")
    print(f"vcpu hours   {total_hours:.0f} total, {total_hours / len(chosen):.2f} mean")
    for cores in (8, 16, 24, 32):
        print(f"  on {cores:3d} vCPU: {total_hours / cores:5.1f} h wall clock")
    print()
    print(f"wrote {args.out} and {args.cases_out}")


if __name__ == "__main__":
    main()
