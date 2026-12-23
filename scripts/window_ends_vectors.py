"""Native d5 circuit-noise Helios requests and response checks for the
selectable temporal faces (WINDOW_ENDS).

generate: random requests whose syndromes come from random sets of graph
          edges, as lines for hw/tests/helios_native_replay_tb.sv.
verify:   every response's corrections, read through the edge of each native
          correction slot, must reproduce its request's syndrome. With an open
          future face the future vertical edges are not read out, so the last
          layer is not compared.

The edge of each slot follows the CORRECTION_* macros of
single_FPGA_decoding_graph_dynamic_rsc.sv (circuit-level noise variant).
"""

import argparse
import random
import sys

X, Z, U = 6, 2, 10
PU = X * Z
NS = (X - 1) * Z
EW = (X - 1) * Z + 1
UD = X * Z
DNS = (X - 1) * Z - Z
DEW = (X - 1) * Z - (Z + 1)
HOOK = (X - 2) * (Z - 1)
BITS = NS + EW + UD + DNS + DEW + HOOK
FRAME_BYTES = (BITS + 7) // 8
PADDING = FRAME_BYTES * 8 - BITS
FACES = {"legacy": 0x01, "closed-closed": 0x05, "closed-open": 0x0D}


def node(t, i, j):
    return t * PU + Z * i + j


def slot_edges():
    """slot -> function(round) -> list of node indices, or None."""
    edges = {}
    for i in range(1, X):
        for j in range(1, Z + 1):
            if i % 2:
                edges[(i - 1) * Z + j - 1] = lambda r, i=i, j=j: [node(r, i - 1, j - 1), node(r, i, j - 1)]
            elif j < Z:
                edges[(i - 1) * Z + j - 1] = lambda r, i=i, j=j: [node(r, i - 1, j - 1), node(r, i, j)]
            else:
                edges[(i - 1) * Z + j - 1] = lambda r, i=i, j=j: [node(r, i - 1, j - 1)]
    for i in range(1, X):
        for j in range(Z):
            s = NS + (i - 1) * Z + j
            if i % 2 == 0:
                edges[s] = lambda r, i=i, j=j: [node(r, i - 1, j), node(r, i, j)]
            elif j == 0:
                edges[s] = lambda r, i=i: [node(r, i - 1, 0)]
            else:
                edges[s] = lambda r, i=i, j=j: [node(r, i - 1, j), node(r, i, j - 1)]
    edges[NS + EW - 1] = lambda r: [node(r, X - 1, Z - 1)]
    for i in range(X):
        for j in range(Z):
            edges[NS + EW + i * Z + j] = (
                lambda r, i=i, j=j: [node(r - 1, i, j), node(r, i, j)] if r > 0 else [node(0, i, j)]
            )
    base = NS + EW + UD
    for i in range(1, X):
        for j in range(1, Z + 1):
            if i % 2:
                edges[base + (i - 1) * Z + (j - i // 2) - 1] = (
                    lambda r, i=i, j=j: [node(r, i - 1, j - 1), node(r + 1, i, j - 1)])
            elif j < Z:
                edges[base + (i - 1) * Z + (j - (i - 1) // 2) - 1] = (
                    lambda r, i=i, j=j: [node(r, i - 1, j - 1), node(r + 1, i, j)])
    base += DNS
    for i in range(1, X):
        for j in range(Z):
            if i % 2 == 0:
                edges[base + (i - 1) * Z + (j - (i - 1) // 2) - 1] = (
                    lambda r, i=i, j=j: [node(r, i - 1, j), node(r + 1, i, j)])
            elif j > 0:
                edges[base + (i - 1) * Z + (j - i // 2) - 1] = (
                    lambda r, i=i, j=j: [node(r, i - 1, j), node(r + 1, i, j - 1)])
    base += DEW
    for i in range(1, X - 1):
        for j in range(1, Z):
            edges[base + (i - 1) * (Z - 1) + (j - 1)] = (
                lambda r, i=i, j=j: [node(r, i, j - 1), node(r + 1, i, j)])
    assert sorted(edges) == list(range(BITS)), "slot map is not a bijection"
    return edges


EDGES = slot_edges()


def graph_edges(faces):
    """All edges of the decoding graph for a face selection."""
    out = []
    for r in range(U):
        for slot, edge in EDGES.items():
            kind_vertical = NS + EW <= slot < NS + EW + UD
            kind_forward = slot >= NS + EW + UD
            if kind_vertical and r == 0 and faces != "legacy":
                continue  # closed past face
            if kind_forward and r == U - 1:
                continue
            out.append(edge(r))
    if faces == "closed-open":
        out += [[node(U - 1, i, j)] for i in range(X) for j in range(Z)]
    return out


def generate(args):
    rng = random.Random(args.seed)
    edges = graph_edges(args.faces)
    print(args.count)
    for _ in range(args.count):
        syndrome = 0
        for edge in rng.sample(edges, rng.randint(0, 8)):
            for n in edge:
                syndrome ^= 1 << n
        request = bytes([FACES[args.faces], 0x02])
        for t in range(U):
            request += ((syndrome >> (t * PU)) & ((1 << PU) - 1)).to_bytes(2, "little")
        print(f"{int.from_bytes(request, 'little'):0{2 * len(request)}x}")


def verify(args):
    requests = open(args.requests).read().split()
    count = int(requests[0])
    responses = open(args.responses).read().splitlines()
    if len(responses) != count:
        sys.exit(f"{len(responses)} responses for {count} requests")
    for index, line in enumerate(responses):
        number, encoded = line.split()
        if int(number) != index:
            sys.exit(f"response {number} out of order")
        raw = int(encoded, 16).to_bytes(len(encoded) // 2, "big")[::-1]
        request = int(requests[1 + index], 16).to_bytes(2 + 2 * U, "little")
        faces = {v: k for k, v in FACES.items()}[request[0]]
        syndrome = 0
        for t in range(U):
            syndrome |= int.from_bytes(request[2 + 2 * t: 4 + 2 * t], "little") << (t * PU)
        explained = 0
        for r in range(U):
            frame = int.from_bytes(raw[3 + r * FRAME_BYTES: 3 + (r + 1) * FRAME_BYTES], "big")
            if frame & ((1 << PADDING) - 1):
                sys.exit(f"request {index}: nonzero padding in round {r}")
            frame >>= PADDING
            for slot in range(BITS):
                if frame >> slot & 1:
                    vertical = NS + EW <= slot < NS + EW + UD
                    forward = slot >= NS + EW + UD
                    if (vertical and r == 0 and faces != "legacy") or (forward and r == U - 1):
                        sys.exit(f"request {index}: correction on a missing edge, round {r} slot {slot}")
                    for n in EDGES[slot](r):
                        explained ^= 1 << n
        compared = (1 << ((U - 1 if faces == "closed-open" else U) * PU)) - 1
        if (explained ^ syndrome) & compared:
            sys.exit(f"request {index} ({faces}): corrections do not explain the syndrome")
    print(f"PASS {count} responses explain their syndromes")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    g = sub.add_parser("generate")
    g.add_argument("--count", type=int, default=1000)
    g.add_argument("--seed", type=int, default=1)
    g.add_argument("--faces", choices=sorted(FACES), default="legacy")
    v = sub.add_parser("verify")
    v.add_argument("requests")
    v.add_argument("responses")
    args = parser.parse_args()
    generate(args) if args.command == "generate" else verify(args)


if __name__ == "__main__":
    main()
