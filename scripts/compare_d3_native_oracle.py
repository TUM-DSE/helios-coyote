#!/usr/bin/env python3
"""Fail-closed comparison of paired actual QSH2 d3 application RTL fixtures."""

import sys
from pathlib import Path

COUNT = 4096
REQUEST_FRAME_BYTES = 48 + 5
RESPONSE_FRAME_BYTES = 48 + 9
ROW_BYTES = REQUEST_FRAME_BYTES + RESPONSE_FRAME_BYTES


def load(path: Path) -> list[tuple[int, bytes]]:
    rows = []
    for number, line in enumerate(path.read_text().splitlines(), 1):
        fields = line.split()
        if len(fields) != ROW_BYTES + 9:
            raise SystemExit(
                f"{path}:{number}: expected identity, handshakes, framing, and {ROW_BYTES} bytes"
            )
        syndrome, request_tid, response_tid, request_cycle, response_cycle = map(
            int, fields[:5]
        )
        request_keep, request_last = int(fields[5], 16), int(fields[6])
        response_keep, response_last = int(fields[7], 16), int(fields[8])
        if request_tid != (syndrome & 0x3F) or response_tid != request_tid:
            raise SystemExit(f"{path}:{number}: transport identity mismatch")
        if request_keep != (1 << REQUEST_FRAME_BYTES) - 1 or request_last != 1:
            raise SystemExit(f"{path}:{number}: request framing mismatch")
        if response_keep != (1 << RESPONSE_FRAME_BYTES) - 1 or response_last != 1:
            raise SystemExit(f"{path}:{number}: response framing mismatch")
        if response_cycle < request_cycle:
            raise SystemExit(f"{path}:{number}: response precedes request handshake")
        row = bytes(int(value, 16) for value in fields[9:])
        rows.append((syndrome, row))
    if len(rows) != COUNT or [i for i, _ in rows] != list(range(COUNT)):
        raise SystemExit(f"{path}: expected ordered exhaustive inputs 0..{COUNT - 1}")
    return rows


def main() -> None:
    native_path, serial_path, report_path = map(Path, sys.argv[1:4])
    native, serial = load(native_path), load(serial_path)
    correction_mismatches = []
    iteration_mismatches = []
    cycle_mismatches = []
    native_corrections = set()
    nonzero_corrections = 0
    syndrome_round_tuples = set()
    for (idx, n), (serial_idx, s) in zip(native, serial, strict=True):
        if idx != serial_idx:
            raise SystemExit("fixture order mismatch")
        if n[:REQUEST_FRAME_BYTES] != s[:REQUEST_FRAME_BYTES]:
            raise SystemExit(f"paired QSH2 requests differ at syndrome {idx}")
        native_payload = n[48:53]
        expected = bytes(
            (
                0x01,
                0x02,
                idx & 0x0F,
                (idx >> 4) & 0x0F,
                (idx >> 8) & 0x0F,
            )
        )
        if native_payload != expected:
            raise SystemExit(
                f"request payload is not the expected syndrome at index {idx}"
            )
        rounds = tuple(value & 0x0F for value in native_payload[2:])
        if any(value & 0xF0 for value in native_payload[2:]):
            raise SystemExit(f"nonzero padding bits in syndrome rounds at index {idx}")
        decoded_index = rounds[0] | (rounds[1] << 4) | (rounds[2] << 8)
        if decoded_index != idx:
            raise SystemExit(f"round tuple does not map bijectively to syndrome {idx}")
        if rounds in syndrome_round_tuples:
            raise SystemExit(
                f"duplicate 3-round syndrome tuple at index {idx}: {rounds}"
            )
        syndrome_round_tuples.add(rounds)
        nr = n[REQUEST_FRAME_BYTES:]
        sr = s[REQUEST_FRAME_BYTES:]
        if nr[:48] != sr[:48]:
            raise SystemExit(f"QSH2 identity/header mismatch at syndrome {idx}")
        native_corrections.add(nr[51:57])
        nonzero_corrections += any(nr[51:57])
        if nr[51:57] != sr[51:57]:
            correction_mismatches.append(idx)
        if nr[48] != sr[48]:
            iteration_mismatches.append(idx)
        if nr[49:51] != sr[49:51]:
            cycle_mismatches.append((idx, nr[49:51].hex(), sr[49:51].hex()))
    if correction_mismatches or iteration_mismatches:
        raise SystemExit(
            f"RTL divergence: correction mismatches={correction_mismatches[:8]}, "
            f"iteration mismatches={iteration_mismatches[:8]}"
        )
    if len(syndrome_round_tuples) != COUNT:
        raise SystemExit(
            f"expected {COUNT} unique 3-round 4-bit tuples, got {len(syndrome_round_tuples)}"
        )
    if syndrome_round_tuples != {
        (index & 0x0F, (index >> 4) & 0x0F, (index >> 8) & 0x0F)
        for index in range(COUNT)
    }:
        raise SystemExit("syndrome tuple set is not a bijection over 0..4095")
    if nonzero_corrections == 0 or len(native_corrections) < 2:
        raise SystemExit(
            "vacuous correction set: expected nonzero and distinct outputs"
        )
    report = [
        "d3 QSH2 application RTL comparison",
        f"inputs={COUNT} unique_3x4bit_round_tuples={len(syndrome_round_tuples)} request_bytes=5 native_response_bytes=9 serial_response_bytes=9",
        f"correction_payload_bytes=6 mismatches=0 nonzero={nonzero_corrections} distinct={len(native_corrections)}",
        f"iteration_byte_mismatches={len(iteration_mismatches)}",
        f"cycle_counter_byte_mismatches={len(cycle_mismatches)}",
    ]
    if cycle_mismatches:
        report.append(
            "cycle_counter_first_differences="
            + ",".join(
                f"{idx}:native={native_hex}:serial={serial_hex}"
                for idx, native_hex, serial_hex in cycle_mismatches[:16]
            )
        )
        report.append(
            "cycle counters are reported as distinct RTL observables; this fixture "
            "does not claim full-response equivalence when they differ"
        )
    else:
        report.append("cycle_counter_bytes=identical")
    report_path.write_text("\n".join(report) + "\n")
    print("\n".join(report))


if __name__ == "__main__":
    main()
