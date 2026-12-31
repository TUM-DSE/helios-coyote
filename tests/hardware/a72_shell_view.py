#!/usr/bin/env python3
"""The A72's view of a QShell V80 shell: expected values and console results.

  a72_shell_view.py expected EXPORT.cmake PREFIX
      PREFIX.registers  the shell registers 0x00-0x60 (Coyote shell_slave,
                        computed from the shell's export.cmake as the RTL
                        encodes them) and QShell's control magic and version
                        word, as the A72 reads them
      PREFIX.identity   the first three shell registers as 32-bit words, as
                        the host reads them through BAR4 before the driver
  a72_shell_view.py registers LOG PREFIX
      PREFIX.registers  the SHELL/QSHELL lines of a console copy
      PREFIX.json       the slot TLB windows read alongside, reported only
  a72_shell_view.py poll-started LOG PREFIX
      PREFIX.status     the poller's start line
  a72_shell_view.py poll LOG PREFIX
      PREFIX.result     per polled address: still running when collected,
                        stopped by the collector, read errors, and for the
                        shell register its value through the whole poll
      PREFIX.json       reads, value changes and read latency per address

The A72 sees host BAR4 offset x at 0x4_0000_0000 + x.
"""

import json
import re
import sys
from pathlib import Path

A72_BAR4 = 0x4_0000_0000
SHELL_REGS = 13  # 0x00-0x60
QSHELL_CONTROL_MAGIC = 0x31435351  # "QSC1"
QSHELL_CONTROL_ABI_VERSION = 1
QSHELL_COMMAND_BYTES = 64
QSHELL_RESPONSE_BYTES = 64


def cmake(path):
    values = {}
    for line in Path(path).read_text().splitlines():
        m = re.fullmatch(r'\s*set\((\w+)\s+"?([^")]*)"?\)\s*', line)
        if m:
            values[m.group(1)] = m.group(2)
    return values


def shell_registers(c):
    """Coyote shell_slave's read values of registers 0-12 for this configuration."""
    i = lambda k: int(c[k], 0)  # noqa: E731
    if any(
        k.startswith("EN_") and "R5_PROVIDER" in k and c[k] not in ("0", "OFF")
        for k in c
    ):
        sys.exit("a shell with an R5 provider moves the resident control aperture")
    control = i("EN_EXTERNAL_DYNAMIC_SERVICE_CONTROL")
    ctrl_cnfg = (
        i("EN_AVX")
        | 1 << 1  # BPSS
        | i("EN_WB") << 3
        | i("TLBS_S") << 4
        | i("TLBS_A") << 8
        | i("TLBL_S") << 12
        | i("TLBL_A") << 16
        | i("TLBS_BITS") << 20
        | i("TLBL_BITS") << 26
    )
    block_mem = 0  # Versal block HBM implementation needs EN_MEM
    if i("EN_MEM"):
        sys.exit("shells with card memory report the HBM implementation in MEM_CNFG")
    mem_cnfg = (
        i("EN_STRM") | i("EN_MEM") << 1 | i("N_STRM_AXI") << 2 | i("N_CARD_AXI") << 8
    )
    mem_cnfg |= block_mem << 14
    service = 0
    base = 0
    if control:
        service = (
            1
            | i("EXTERNAL_DYNAMIC_SERVICE_CONTROL_INTERFACE_VERSION") << 8
            | i("EXTERNAL_DYNAMIC_SERVICE_CONTROL_ADDR_BITS") << 16
            | i("EXTERNAL_DYNAMIC_SERVICE_CONTROL_DATA_BITS") << 24
            | i("EXTERNAL_DYNAMIC_SERVICE_CONTROL_BYTES") << 32
        )
        base = i("EXTERNAL_DYNAMIC_SERVICE_CONTROL_BASE")
    return [
        i("SHELL_PROBE"),
        i("N_CHAN"),
        i("N_REGIONS"),
        ctrl_cnfg,
        mem_cnfg,
        i("EN_PR"),
        i("EN_SHELL_PBLOCK"),
        i("EN_RDMA") | i("QSFP") << 1,
        i("EN_TCP") | i("QSFP") << 1,
        0,  # decouple set: write-only
        0,  # decouple clear: write-only
        service,
        base,
    ], base


def qshell_words(c, base):
    # qshell_dynamic_service_packed instantiates the control target with
    # PACKED_HOST_RETURN_CAPABLE = 1.
    packed = c.get("EXTERNAL_DYNAMIC_SERVICE_TOP", "").endswith("_packed")
    version = (
        (0x81 if packed else 0x01) << 56
        | 1 << 48
        | QSHELL_RESPONSE_BYTES << 32
        | QSHELL_COMMAND_BYTES << 16
        | QSHELL_CONTROL_ABI_VERSION
    )
    return [(base, QSHELL_CONTROL_MAGIC), (base + 8, version)]


def line(kind, address, value, bits=64):
    return f"{kind} {A72_BAR4 + address:#011x} 0x{value:0{bits // 4}X}\n"


def expected(export, prefix):
    c = cmake(export)
    regs, base = shell_registers(c)
    if not base:
        sys.exit("the shell has no QShell control aperture")
    text = "".join(line("SHELL", 8 * n, v) for n, v in enumerate(regs))
    text += "".join(line("QSHELL", a, v) for a, v in qshell_words(c, base))
    Path(prefix + ".registers").write_text(text)
    words = []
    for v in regs[:3]:
        words += [v & 0xFFFFFFFF, v >> 32]
    Path(prefix + ".identity").write_text(",".join(f"{w:08x}" for w in words) + "\n")


def console_lines(log, tag):
    out = []
    for l in Path(log).read_text().splitlines():
        f = l.split()
        if len(f) == 3 and f[0] == tag:
            out.append(f)
    return out


def registers(log, prefix):
    text = ""
    for tag in ("SHELL", "QSHELL"):
        for _, a, v in console_lines(log, tag):
            text += f"{tag} {int(a, 0):#011x} 0x{int(v, 0):016X}\n"
    Path(prefix + ".registers").write_text(text)
    tlbs = {
        f"{int(a, 0):#011x}": f"0x{int(v, 0):08X}"
        for _, a, v in console_lines(log, "TLB")
    }
    Path(prefix + ".json").write_text(
        json.dumps({"slot_tlb_windows": tlbs}, indent=1) + "\n"
    )


def poll_started(log, prefix):
    lines = [
        l for l in Path(log).read_text().splitlines() if l.startswith("POLL_STARTED")
    ]
    Path(prefix + ".status").write_text("".join(l + "\n" for l in lines))


def poll(log, prefix):
    text = Path(log).read_text().splitlines()
    running = next(
        (l.split()[1] for l in text if l.startswith("POLL_RUNNING_AT_COLLECT ")), "?"
    )
    result = [f"running-at-collect {running}\n"]
    report = {}
    for l in text:
        if not l.startswith("POLL "):
            continue
        f = dict(x.split("=", 1) for x in l.split()[1:] if "=" in x)
        addr = f"{int(f['addr'], 0):#011x}"
        entry = f"poll {addr} stopped={f['stopped']} errors={f['errors']}"
        if f.get("expect"):
            entry += f" value={f['first']} changed={f['changed']}"
        result.append(entry + "\n")
        report[addr] = {
            k: (int(v, 0) if re.fullmatch(r"(0x)?[0-9a-fA-F]+", v) else v)
            for k, v in f.items()
            if k != "addr"
        }
    Path(prefix + ".result").write_text("".join(result))
    Path(prefix + ".json").write_text(json.dumps({"poll": report}, indent=1) + "\n")


if __name__ == "__main__":
    mode, *rest = sys.argv[1:]
    {
        "expected": expected,
        "registers": registers,
        "poll-started": poll_started,
        "poll": poll,
    }[mode](*rest)
