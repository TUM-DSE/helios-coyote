"""Exercise the production CLI/protocol/transport against a device-free DMA fixture."""
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    fixture = root / "response.bin"
    capture = root / "capture.bin"
    # Legacy native correction schema, reset pass-through identity, complete d9 geometry.
    header = struct.pack("<IBBHHH9I", 0x32485351, 2, 2, 1, 48, 0,
                         210, 0, 0, 0x10002, 0, 0, 0, 0, 0)
    assert len(header) == 48
    wire = header + bytes([1, 0, 15]) + bytes(207)
    fixture.write_bytes(wire)
    env = dict(os.environ, MOCK_RX_FILE=str(fixture))
    args = [sys.argv[1], "--qshell", "--distance", "9", "--noise-model", "circuit",
            "--route-version", "0", "--input-hex", "00" * 45,
            "--output-file", str(capture), "--verbose"]
    def run(extra=(), good=True):
        result = subprocess.run(args + list(extra), env=env, capture_output=True, text=True)
        assert (result.returncode == 0) == good, result.stdout + result.stderr
        return result
    result = run()
    assert capture.read_bytes() == wire
    assert "TX bytes: 95" in result.stdout
    assert "rx_descriptor_bytes=258" in result.stderr
    assert "correction_bytes=207" in result.stdout
    run(["--rx-window", "320"], good=False)
    run(["--rx-window", "258"])
    # Route zero is not universal: nonzero expected identity must reject it.
    run(["--route-version", "1"], good=False)
    broken = bytearray(wire)
    broken[0] = 0
    fixture.write_bytes(broken)
    run(good=False)
    assert capture.read_bytes() == broken, "raw parse-failure evidence lost"
    short_payload = bytearray(wire)
    short_payload[12:16] = (209).to_bytes(4, 'little')
    fixture.write_bytes(short_payload)
    result = run(good=False)
    assert 'Incomplete correction' in result.stderr
    fixture.write_bytes(wire[:-1])
    result = run()  # Sentinel is diagnostic, not proof of a byte-count register.
    assert capture.read_bytes()[-1] == 0xa5
    assert "rx_sentinel=0xa5" in result.stderr
print("production host CLI exact geometry, schemas, route identity and raw diagnostics PASS")
