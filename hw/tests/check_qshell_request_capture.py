#!/usr/bin/env python3
"""Check the synthesized QSH2 request-capture timing boundary."""

from __future__ import annotations

import argparse
from collections import Counter
import json
from pathlib import Path
import re
from typing import Any


def module_port_bits(module: dict[str, Any], name: str) -> list[int]:
    try:
        bits = module["ports"][name]["bits"]
    except KeyError as error:
        raise AssertionError(f"missing module port {name}") from error
    if not all(isinstance(bit, int) for bit in bits):
        raise AssertionError(f"port {name} contains constant bits")
    return bits


def named_bits(module: dict[str, Any], wanted: str) -> list[int]:
    matches = [
        details.get("bits", [])
        for name, details in module.get("netnames", {}).items()
        if name == wanted or name.endswith(f".{wanted}") or name.endswith(f"\\{wanted}")
    ]
    if len(matches) != 1:
        raise AssertionError(f"expected one net named {wanted}, found {len(matches)}")
    if not all(isinstance(bit, int) for bit in matches[0]):
        raise AssertionError(f"net {wanted} contains constant bits")
    return matches[0]


def sequential_type(cell_type: str) -> bool:
    return "dff" in cell_type.lower()


def enabled_type(cell_type: str) -> bool:
    return "dffe" in cell_type.lower()


def output_ports(cell: dict[str, Any]) -> set[str]:
    directions = cell.get("port_directions", {})
    return {
        port
        for port in cell.get("connections", {})
        if directions.get(port) == "output" or port in {"Q", "QN"}
    }


def driver_map(
    module: dict[str, Any],
) -> dict[int, tuple[str, dict[str, Any], str, int]]:
    drivers: dict[int, tuple[str, dict[str, Any], str, int]] = {}
    for cell_name, cell in module.get("cells", {}).items():
        for port in output_ports(cell):
            for offset, bit in enumerate(cell["connections"].get(port, [])):
                if not isinstance(bit, int):
                    continue
                if bit in drivers:
                    raise AssertionError(f"bit {bit} has multiple cell drivers")
                drivers[bit] = (cell_name, cell, port, offset)
    return drivers


def input_bit_at(cell: dict[str, Any], port: str, offset: int) -> int | str:
    bits = cell.get("connections", {}).get(port)
    if bits is None:
        raise AssertionError(f"cell {cell.get('type')} has no {port} port")
    if len(bits) == 1:
        return bits[0]
    if offset >= len(bits):
        raise AssertionError(
            f"cell {cell.get('type')} {port} width {len(bits)} cannot map Q bit {offset}"
        )
    return bits[offset]


def check_netlist(path: Path, data_width: int, buffer_beats: int) -> None:
    design = json.loads(path.read_text(encoding="utf-8"))
    modules = design.get("modules", {})
    if len(modules) != 1:
        raise AssertionError(f"expected one capture module, found {list(modules)}")
    module = next(iter(modules.values()))
    drivers = driver_map(module)

    live_data = module_port_bits(module, "capture_data")
    captured_data = module_port_bits(module, "captured_data")
    stored_beats = module_port_bits(module, "stored_beats")
    store_enable = named_bits(module, "store_enable_q")

    if len(live_data) != data_width or len(captured_data) != data_width:
        raise AssertionError("capture payload width does not match the timing contract")
    if len(stored_beats) != data_width * buffer_beats:
        raise AssertionError(
            "wide storage width does not match the configured beat count"
        )
    if len(store_enable) != buffer_beats:
        raise AssertionError("storage does not have one enable token per beat")

    capture_cells: set[str] = set()
    for offset, bit in enumerate(captured_data):
        try:
            cell_name, cell, port, cell_offset = drivers[bit]
        except KeyError as error:
            raise AssertionError(
                f"captured_data[{offset}] is not registered"
            ) from error
        cell_type = cell.get("type", "")
        if not sequential_type(cell_type) or enabled_type(cell_type):
            raise AssertionError(
                f"captured_data[{offset}] uses {cell_type}, not an unconditional DFF"
            )
        if any(
            name in cell.get("connections", {}) for name in ("EN", "E", "SRST", "ARST")
        ):
            raise AssertionError(
                f"captured_data[{offset}] has enable/reset control on the wide boundary"
            )
        if input_bit_at(cell, "D", cell_offset) != live_data[offset]:
            raise AssertionError(
                f"captured_data[{offset}] does not sample capture_data[{offset}] directly"
            )
        capture_cells.add(cell_name)

    enable_register_cells: set[str] = set()
    for offset, bit in enumerate(store_enable):
        try:
            cell_name, cell, _port, _cell_offset = drivers[bit]
        except KeyError as error:
            raise AssertionError(
                f"store_enable_q[{offset}] is not registered"
            ) from error
        if not sequential_type(cell.get("type", "")):
            raise AssertionError(f"store_enable_q[{offset}] is combinational")
        enable_register_cells.add(cell_name)

    enable_fanout: Counter[int] = Counter()
    storage_cells: set[str] = set()
    captured_set = set(captured_data)
    live_set = set(live_data)
    for output_offset, bit in enumerate(stored_beats):
        try:
            cell_name, cell, _port, cell_offset = drivers[bit]
        except KeyError as error:
            raise AssertionError(
                f"stored_beats[{output_offset}] is not registered"
            ) from error
        cell_type = cell.get("type", "")
        if not enabled_type(cell_type):
            raise AssertionError(
                f"stored_beats[{output_offset}] uses {cell_type}, not an enabled DFF"
            )
        enables = cell.get("connections", {}).get("EN")
        if enables is None:
            enables = cell.get("connections", {}).get("E")
        if enables is None or len(enables) != 1 or enables[0] not in store_enable:
            raise AssertionError(
                f"stored_beats[{output_offset}] CE is not a direct registered one-hot token"
            )
        enable_fanout[enables[0]] += 1

        data_bit = input_bit_at(cell, "D", cell_offset)
        expected_data_bit = captured_data[output_offset % data_width]
        if data_bit != expected_data_bit:
            raise AssertionError(
                f"stored_beats[{output_offset}] does not consume the registered payload"
            )
        if data_bit in live_set or data_bit not in captured_set:
            raise AssertionError(
                f"stored_beats[{output_offset}] retains a live payload path"
            )
        storage_cells.add(cell_name)

    expected_fanout = {bit: data_width for bit in store_enable}
    if dict(enable_fanout) != expected_fanout:
        raise AssertionError(
            f"registered CE fanout {dict(enable_fanout)} != {expected_fanout}"
        )

    # No wide storage CE may be a primary input or combinational result. The
    # direct equality above makes every CE-to-control path cross this register.
    primary_inputs = {
        bit
        for name, details in module.get("ports", {}).items()
        if details.get("direction") == "input" and name != "clk"
        for bit in details.get("bits", [])
        if isinstance(bit, int)
    }
    if set(enable_fanout) & primary_inputs:
        raise AssertionError("a live module input directly controls wide storage CE")

    print(
        "request capture netlist: "
        f"{data_width} unconditional payload DFFs in {len(capture_cells)} cell(s), "
        f"{buffer_beats} registered CE tokens in {len(enable_register_cells)} cell(s), "
        f"{len(stored_beats)} private storage DFFEs in {len(storage_cells)} cell(s)"
    )


def require_pattern(source: str, description: str, pattern: str) -> None:
    if not re.search(pattern, source, flags=re.DOTALL):
        raise AssertionError(f"missing {description}")


def check_sources(capture_path: Path, wrapper_path: Path) -> None:
    capture = capture_path.read_text(encoding="utf-8")
    wrapper = wrapper_path.read_text(encoding="utf-8")
    synthesis_wrapper = wrapper.split("`ifndef SYNTHESIS", 1)[0]

    require_pattern(
        capture,
        "unconditional wide capture block",
        r"always_ff\s*@\(posedge\s+clk\)\s*begin\s*"
        r"captured_data\s*<=\s*capture_data\s*;\s*end",
    )
    require_pattern(
        capture,
        "registered one-hot storage enable",
        r"store_enable_q\[capture_beat_q\]\s*<=\s*1'b1",
    )
    require_pattern(
        capture,
        "wide storage driven only by registered token",
        r"if\s*\(store_enable_q\[beat\]\)\s*"
        r"stored_beats\[beat\]\s*<=\s*captured_data",
    )
    require_pattern(
        synthesis_wrapper,
        "request capture instance",
        r"helios_qshell_request_capture\s*#\(.*?\)\s*"
        r"inst_request_capture\s*\(.*?"
        r"\.capture_fire\s*\(input_fire\).*?"
        r"\.capture_consume\s*\(request_capture_process\).*?"
        r"\.stored_beats\s*\(request_beats\)",
    )

    if re.search(r"request_beats\s*\[[^]]+\]\s*<=", synthesis_wrapper):
        raise AssertionError("wrapper still writes wide request storage from its FSM")

    state_machine = synthesis_wrapper.split("case (state)", 1)
    if len(state_machine) != 2:
        raise AssertionError("wrapper request state machine was not found")
    request_states = state_machine[1].split("ST_PREP_SUBMIT:", 1)[0]
    for live_signal in (
        "axis_in.tdata",
        "axis_in.tkeep",
        "axis_in.tid",
        "axis_in.tlast",
        "input_fire",
    ):
        if live_signal in request_states:
            raise AssertionError(
                f"live ingress signal remains in request validation FSM: {live_signal}"
            )
    for captured_signal in (
        "request_capture_data",
        "request_capture_keep",
        "request_capture_id",
        "request_capture_last",
    ):
        if captured_signal not in synthesis_wrapper:
            raise AssertionError(f"wrapper does not consume {captured_signal}")

    print(
        "request capture source boundary: no wrapper FSM write or live ingress decode"
    )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--netlist", type=Path, required=True)
    parser.add_argument("--capture-source", type=Path, required=True)
    parser.add_argument("--wrapper-source", type=Path, required=True)
    parser.add_argument("--data-width", type=int, default=512)
    parser.add_argument("--buffer-beats", type=int, default=4)
    args = parser.parse_args()

    check_netlist(args.netlist, args.data_width, args.buffer_beats)
    check_sources(args.capture_source, args.wrapper_source)
    print("QSH2 request-capture timing contract: PASS")


if __name__ == "__main__":
    main()
