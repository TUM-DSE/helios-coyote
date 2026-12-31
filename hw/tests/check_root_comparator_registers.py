#!/usr/bin/env python3
"""Check the inferred root-comparator boundary and PU capture structure."""

from __future__ import annotations

import argparse
import json
import math
from pathlib import Path
import re


REGISTER_NETS = (
    "group_winner_valid_q",
    "group_winner_value_q",
    "group_winner_index_q",
    "group_winner_onehot_q",
    "selected_valid_q",
    "selected_less_than_reference_q",
    "selected_reference_value_q",
    "selected_value_q",
    "selected_index_q",
    "selected_onehot_q",
)


def inferred_register_outputs(module: dict) -> set[int]:
    outputs: set[int] = set()
    for cell in module.get("cells", {}).values():
        cell_type = cell.get("type", "")
        if "dff" not in cell_type.lower():
            continue
        directions = cell.get("port_directions", {})
        for port, bits in cell.get("connections", {}).items():
            if directions.get(port) != "output" and port not in {"Q", "QN"}:
                continue
            outputs.update(bit for bit in bits if isinstance(bit, int))
    return outputs


def named_net(module: dict, wanted: str) -> list[int]:
    matches = [
        details.get("bits", [])
        for name, details in module.get("netnames", {}).items()
        if name == wanted or name.endswith(f".{wanted}") or name.endswith(f"\\{wanted}")
    ]
    if len(matches) != 1:
        raise AssertionError(
            f"expected one generated net named {wanted}, found {len(matches)}"
        )
    return matches[0]


def check_netlist(label: str, path: Path, data_width: int, channel_count: int) -> None:
    design = json.loads(path.read_text(encoding="utf-8"))
    modules = design.get("modules", {})
    if len(modules) != 1:
        raise AssertionError(f"{label}: expected one top module, found {list(modules)}")
    module = next(iter(modules.values()))

    tree_depth = math.ceil(math.log2(channel_count))
    register_level = (tree_depth + 1) // 2
    group_count = (1 << tree_depth) >> register_level
    index_width = max(1, math.ceil(math.log2(channel_count)))
    expected_widths = {
        "group_winner_valid_q": group_count,
        "group_winner_value_q": group_count * data_width,
        "group_winner_index_q": group_count * index_width,
        "group_winner_onehot_q": group_count * channel_count,
        "selected_valid_q": 1,
        "selected_less_than_reference_q": 1,
        "selected_reference_value_q": data_width,
        "selected_value_q": data_width,
        "selected_index_q": index_width,
        "selected_onehot_q": channel_count,
    }

    register_outputs = inferred_register_outputs(module)
    for name in REGISTER_NETS:
        bits = named_net(module, name)
        expected_width = expected_widths[name]
        if len(bits) != expected_width:
            raise AssertionError(
                f"{label}: {name} width {len(bits)} != expected {expected_width}"
            )
        non_register_bits = [bit for bit in bits if bit not in register_outputs]
        if non_register_bits:
            raise AssertionError(
                f"{label}: {name} contains non-register outputs {non_register_bits}"
            )

    for forbidden in (
        "valid_from_root_comparator_q",
        "result_from_root_comparator_q",
        "root_selection_valid_q",
        "root_selection_index_q",
        "root_selection_result_q",
    ):
        if any(forbidden in name for name in module.get("netnames", {})):
            raise AssertionError(
                f"{label}: obsolete output capture {forbidden} was inferred"
            )

    print(
        f"{label}: generated {group_count} ordered group-winner registers "
        f"({register_level} levels before, {tree_depth - register_level} after)"
    )


def require_pattern(source: str, description: str, pattern: str) -> None:
    if not re.search(pattern, source, flags=re.DOTALL):
        raise AssertionError(f"missing {description}")


def check_processing_unit(path: Path) -> None:
    source = path.read_text(encoding="utf-8")
    for forbidden in (
        "valid_from_root_comparator_q",
        "result_from_root_comparator_q",
        "root_selection_valid_q",
        "root_selection_index_q",
        "root_selection_result_q",
    ):
        if re.search(rf"\b{forbidden}\b", source):
            raise AssertionError(
                f"{path}: obsolete full-tree capture {forbidden} remains"
            )

    required = {
        "midpoint clock": r"\.clk\s*\(\s*clk\s*\)",
        "stage-scoped comparator clear": (
            r"\.clear\s*\(\s*reset\s*\|\|\s*stage\s*!=\s*STAGE_MERGE\s*\)"
        ),
        "compact valid output": (r"\.selected_valid\s*\(\s*root_candidate_valid\s*\)"),
        "live reference input": (r"\.reference_value\s*\(\s*root\s*\)"),
        "registered less-than-snapshot output": (
            r"\.selected_less_than_reference\s*\(\s*root_candidate_less_than_snapshot\s*\)"
        ),
        "precommit less-than-reference output": (
            r"\.selected_less_than_reference_next\s*\(\s*root_candidate_less_than_root_next\s*\)"
        ),
        "decision reference snapshot output": (
            r"\.selected_reference_value\s*\(\s*root_candidate_snapshot\s*\)"
        ),
        "compact index output": (r"\.selected_index\s*\(\s*root_candidate_index\s*\)"),
        "compact one-hot output": (
            r"\.output_valids\s*\(\s*root_candidate_onehot\s*\)"
        ),
        "snapshot-predicate revalidated pending decision": (
            r"root_update_pending\s*=\s*root_candidate_valid\s*&&\s*"
            r"root_candidate_less_than_snapshot\s*&&\s*root_update_still_dominates\s*;"
        ),
        "monotonic commit revalidation": (
            r"root_update_still_dominates\s*=\s*root_candidate_value\s*<\s*root\s*;"
        ),
        "precommit busy predictor": (
            r"root_update_precommit_pending\s*=\s*root_candidate_less_than_root_next\s*;"
        ),
        "local root-update settle counter": (
            r"root_update_settle_counter\s*<=\s*ROOT_UPDATE_SETTLE_CYCLES"
        ),
        "local-root selected data path": (
            r"root_next\s*=.*?root_update_pending\s*\)\s*\?\s*"
            r"root_candidate_value\s*:\s*root"
        ),
        "direct directional-root commit": (
            r"root_to_neighbor_q\s*<=\s*root_candidate_value\s*;"
        ),
        "parent selected one-hot data path": (
            r"parent_vector_next\s*=.*?root_update_pending\s*\)\s*\?\s*"
            r"root_candidate_onehot\s*:\s*parent_vector"
        ),
        "unconditional local-root register update": r"root\s*<=\s*root_next\s*;",
        "unconditional parent register update": (
            r"parent_vector\s*<=\s*parent_vector_next\s*;"
        ),
        "plain root register declaration": (
            r"output\s+reg\s*\[\s*ADDRESS_WIDTH\s*-\s*1\s*:\s*0\s*\]\s*root"
        ),
        "plain parent register declaration": (
            r"reg\s*\[\s*NEIGHBOR_COUNT\s*-\s*1\s*:\s*0\s*\]\s*parent_vector"
        ),
    }
    forbidden_patterns = {
        "parent decode from selected index": r"<<\s*root_candidate_index",
        "comparator output decode from selected index": r"<<\s*selected_index",
        "serial valid-and-selected-min pending without snapshot predicate": (
            r"root_candidate_valid\s*&&\s*root_candidate_value"
        ),
        "per-neighbor live root capture compare": r"root_update_capture",
        "forced register preservation directive": r"DONT_TOUCH",
    }
    for description, pattern in forbidden_patterns.items():
        if re.search(pattern, source, flags=re.DOTALL):
            raise AssertionError(f"{path}: unexpected {description}")
    for description, pattern in required.items():
        try:
            require_pattern(source, description, pattern)
        except AssertionError as error:
            raise AssertionError(f"{path}: {error}") from error

    if re.search(r"root_candidate_(?:valid|value|index)\s*<=", source):
        raise AssertionError(
            f"{path}: processing unit still captures full-tree outputs"
        )

    print(f"{path}: direct midpoint-result commit structure verified")


def parse_netlist(value: str) -> tuple[str, Path, int, int]:
    try:
        label, path, data_width, channel_count = value.split(":", maxsplit=3)
    except ValueError as error:
        raise argparse.ArgumentTypeError(
            "netlist must be LABEL:PATH:DATA_WIDTH:CHANNEL_COUNT"
        ) from error
    return label, Path(path), int(data_width), int(channel_count)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--netlist", action="append", type=parse_netlist, required=True)
    parser.add_argument("--processing-unit", action="append", type=Path, required=True)
    args = parser.parse_args()

    for label, path, data_width, channel_count in args.netlist:
        check_netlist(label, path, data_width, channel_count)
    for path in args.processing_unit:
        check_processing_unit(path)

    print("root comparator generated-register structure: PASS")


if __name__ == "__main__":
    main()
