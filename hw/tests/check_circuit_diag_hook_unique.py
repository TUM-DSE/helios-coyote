#!/usr/bin/env python3
"""Check ownership uniqueness for circuit-noise diagonal hook PE directions.

The generated SystemVerilog creates diagonal-hook link instances from nested
indices. Each generated link must own one PE direction exactly once; duplicate
owners become linked-design multiple drivers after synthesis/opt.
"""

import argparse
from collections import defaultdict


HOOK_LEFT = 10
HOOK_RIGHT = 11


def hook_assignments(grid_width_x: int, grid_width_z: int, grid_width_u: int):
    assignments = defaultdict(list)

    def single(owner, i, j, k, direction):
        assignments[(i, j, k, direction)].append(owner)

    def internal(owner, ai, aj, ak, bi, bj, bk, adirection, bdirection):
        assignments[(ai, aj, ak, adirection)].append(owner + ("a",))
        assignments[(bi, bj, bk, bdirection)].append(owner + ("b",))

    for k in range(grid_width_u):
        for i in range(grid_width_x):
            for j in range(grid_width_z * 2):
                owner = ("diag_hook", k, i, j)
                if (
                    i > 0
                    and i < grid_width_x - 1
                    and j < grid_width_z
                    and j > 0
                    and k < grid_width_u - 1
                ):
                    internal(owner, i, j - 1, k, i, j, k + 1, HOOK_RIGHT, HOOK_LEFT)
                elif (i == 0 or i == grid_width_x - 1) and j % 2 == 0:
                    single(owner, i, j - j // 2, k, HOOK_LEFT)
                elif (i == 0 or i == grid_width_x - 1) and j % 2 == 1:
                    single(owner, i, j - (j // 2 + 1), k, HOOK_RIGHT)
                elif j == 0:
                    single(owner, i, j, k, HOOK_LEFT)
                elif j == grid_width_z:
                    single(owner, i, j - 1, k, HOOK_RIGHT)
                elif k == 0 and j > grid_width_z:
                    single(owner, i, j - grid_width_z, k, HOOK_LEFT)
                elif k == grid_width_u - 1 and j > grid_width_z:
                    single(owner, i, j - grid_width_z - 1, k, HOOK_RIGHT)

    return assignments


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--label", required=True)
    parser.add_argument("--grid-width-x", type=int, required=True)
    parser.add_argument("--grid-width-z", type=int, required=True)
    parser.add_argument("--grid-width-u", type=int, required=True)
    args = parser.parse_args()

    assignments = hook_assignments(
        args.grid_width_x, args.grid_width_z, args.grid_width_u
    )
    expected = {
        (i, j, k, direction)
        for i in range(args.grid_width_x)
        for j in range(args.grid_width_z)
        for k in range(args.grid_width_u)
        for direction in (HOOK_LEFT, HOOK_RIGHT)
    }
    duplicates = {
        key: owners for key, owners in assignments.items() if len(owners) != 1
    }
    missing = sorted(expected - set(assignments))
    unexpected = sorted(set(assignments) - expected)
    if duplicates or missing or unexpected:
        print(f"{args.label}: diagonal-hook PE-direction ownership mismatch")
        for key, owners in sorted(duplicates.items())[:32]:
            print(
                f"  duplicate PE(i={key[0]}, j={key[1]}, k={key[2]}) direction={key[3]} owners={owners}"
            )
        for key in missing[:32]:
            print(
                f"  missing PE(i={key[0]}, j={key[1]}, k={key[2]}) direction={key[3]}"
            )
        for key in unexpected[:32]:
            print(
                f"  unexpected PE(i={key[0]}, j={key[1]}, k={key[2]}) direction={key[3]}"
            )
        return 1

    print(f"{args.label}: {len(assignments)} unique diagonal-hook PE-direction owners")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
