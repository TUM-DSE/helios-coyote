#!/usr/bin/env python3
"""Reject reintroduction of a combinational one-hot PU capture boundary."""

import re
import sys
from pathlib import Path


REQUIRED_PATTERNS = {
    "compact selected-index width": (
        r"localparam\s+ROOT_INDEX_WIDTH\s*=\s*NEIGHBOR_COUNT\s*>\s*1\s*\?"
        r"\s*\$clog2\(NEIGHBOR_COUNT\)\s*:\s*1\s*;"
    ),
    "scalar selected-valid register": r"\breg\s+root_selection_valid_q\s*;",
    "compact selected-index register": (
        r"\breg\s*\[\s*ROOT_INDEX_WIDTH\s*-\s*1\s*:\s*0\s*\]"
        r"\s*root_selection_index_q\s*;"
    ),
    "selected-result register": (
        r"\breg\s*\[\s*ADDRESS_WIDTH\s*-\s*1\s*:\s*0\s*\]"
        r"\s*root_selection_result_q\s*;"
    ),
    "selected-valid capture": (
        r"root_selection_valid_q\s*<=\s*root_selection_valid\s*;"
    ),
    "selected-index capture": (
        r"root_selection_index_q\s*<=\s*root_selection_index\s*;"
    ),
    "selected-result capture": (
        r"root_selection_result_q\s*<=\s*root_selection_result\s*;"
    ),
    "registered-valid pending decision": (
        r"root_update_pending\s*=\s*root_selection_valid_q\s*&&"
        r"\s*root_selection_result_q\s*<\s*root\s*;"
    ),
    "commit-time index decode": (
        r"parent_vector\s*<=.*?root_selection_index_q\s*;"
    ),
    "unused compatibility one-hot": r"\.output_valids\s*\(\s*\)",
}


def check_processing_unit(path: Path) -> None:
    source = path.read_text(encoding="utf-8")
    failures: list[str] = []

    if re.search(r"\bvalid_from_root_comparator(?:_q)?\b", source):
        failures.append("legacy combinational one-hot signal is still captured or consumed")

    if re.search(r"\.output_valids\s*\(\s*[^\s)]", source):
        failures.append("public comparator one-hot is connected inside the processing unit")

    for description, pattern in REQUIRED_PATTERNS.items():
        if not re.search(pattern, source, flags=re.DOTALL):
            failures.append(f"missing {description}")

    if failures:
        joined = "\n  - ".join(failures)
        raise SystemExit(f"{path}: compact root capture contract failed:\n  - {joined}")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        raise SystemExit(f"usage: {sys.argv[0]} PROCESSING_UNIT [PROCESSING_UNIT ...]")
    for argument in sys.argv[1:]:
        check_processing_unit(Path(argument))
    print(f"compact root capture structure: PASS ({len(sys.argv) - 1} processing units)")
