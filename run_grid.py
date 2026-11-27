"""
Local driver for the Phase 2 grid sweep.

Runs the 10x10 grid of cases through bilby_cbc_param_estimation.py, a few at a
time. The cloud sweep uses benchmark/run_case.sh instead, but both must use the
same grid, so keep THETAS and DISTANCES in step with benchmark/snr_grid.py.

    python run_grid.py [--max-concurrent 3] [--npool 1]
"""
import argparse
import itertools
import os
import subprocess
import sys
import time

import numpy as np

DISTANCES = np.linspace(50.0, 200.0, 10)

# The grid starts at 0.1745 rad (10 degrees), not 0.0.
#
# The theta_jn prior is Sine, whose density is sin(theta)/2. That is exactly
# zero at theta = 0, so an injection at 0.0 sits where the posterior must
# vanish. In the unit cube dynesty samples, u = (1 - cos(theta)) / 2, so
# theta = 0 maps to u = 0, the cube wall. Proposals that cross the wall are
# discarded, which drives the acceptance rate toward zero and the chain length
# toward the maxmcmc cap.
#
# 10 degrees is still inside a short gamma-ray burst jet, whose half-opening
# angle is 6 to 17 degrees, so the face-on physics the study needs is kept.
THETAS = np.linspace(0.1745, 1.5708, 10)

LOG_DIR = "logs"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--max-concurrent", type=int, default=3)
    parser.add_argument("--npool", type=int, default=1)
    args = parser.parse_args()

    # bilby does not create this, and an open() on a missing directory killed
    # the sweep on the first case.
    os.makedirs(LOG_DIR, exist_ok=True)

    cases = list(itertools.product(DISTANCES, THETAS))
    print(f"{len(cases)} cases, {args.max_concurrent} at a time, npool={args.npool}")

    running = []
    for dl, theta in cases:
        while len(running) >= args.max_concurrent:
            running = [p for p in running if p.poll() is None]
            time.sleep(10)

        path = os.path.join(LOG_DIR, f"dl{int(dl)}_th{theta:.2f}.log")
        logfile = open(path, "w")
        print(f"start dl={dl:.1f} theta={theta:.4f} -> {path}")
        running.append(
            subprocess.Popen(
                [
                    sys.executable,
                    "bilby_cbc_param_estimation.py",
                    "--dl", str(dl),
                    "--theta", str(theta),
                    "--npool", str(args.npool),
                ],
                stdout=logfile,
                stderr=subprocess.STDOUT,
            )
        )

    for p in running:
        p.wait()

    print("grid sweep complete")


if __name__ == "__main__":
    main()
