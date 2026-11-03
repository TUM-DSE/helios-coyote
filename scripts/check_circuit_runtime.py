"""Replay directed stored-DEM fixtures using qerror's public packet transport.

Run in the pinned qerror xsim shell. Owns one fresh session; no inference.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"python"))
from helios_circuit import CircuitCodec
from qerror.backends import XdbConfig, XdbTransport


def observe(transport,path,output):
    names=("sim_service_cycles","sim_core_service_cycles","sim_kernel_cycles",
           "sim_kernel_low16_overflow","sim_completed_requests")
    script="list "+" ".join(f"[get_value -radix unsigned {path}/{name}]" for name in names)
    argv=[transport.config.executable,"sim","tcl",script,"--session",transport.config.session]
    result=subprocess.run(argv,cwd=transport.config.root,env=transport.env,capture_output=True,
                          text=True,timeout=transport.config.command_timeout_s,check=True)
    output.write_text(json.dumps({"argv":argv,"stdout":result.stdout,"stderr":result.stderr},indent=2))
    data=json.loads(result.stdout)
    values=[int(v) for v in data["result"].split()]
    return dict(zip(names,values))


def snapshot_failure(transport,path,output):
    """Read this still-owned poisoned session without advancing/resetting it."""
    names=("sim_clock_cycle","sim_service_start","sim_core_start","sim_response_bytes",
           "sim_service_active","sim_core_active","helios_dbg_stage",
           "helios_core/controller/cycle_counter","helios_core/controller/measurement_rounds",
           "helios_core/busy","helios_core/odd_clusters","helios_core/status_valid",
           "helios_core/status_stage","helios_input_valid","helios_input_ready",
           "helios_output_valid","helios_output_ready")
    script="list "+" ".join(f"[list {name} [get_value -radix unsigned {path}/{name}]]" for name in names)
    argv=[transport.config.executable,"sim","tcl",script,"--session",transport.config.session]
    try:
        result=subprocess.run(argv,cwd=transport.config.root,env=transport.env,capture_output=True,
                              text=True,timeout=transport.config.command_timeout_s,check=False)
        output.write_text(json.dumps({"argv":argv,"returncode":result.returncode,
                                     "stdout":result.stdout,"stderr":result.stderr},indent=2))
    except Exception as error:
        output.write_text(json.dumps({"argv":argv,"error":str(error)},indent=2))


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--config",type=Path,required=True)
    p.add_argument("--mapping",type=Path,required=True)
    p.add_argument("--fixtures",type=Path,required=True)
    p.add_argument("--out",type=Path,required=True)
    p.add_argument("--all",action="store_true",help="default: empty plus four nonempty physical faults")
    p.add_argument("--observer",default="/tb_user/inst_DUT/inst_helios_host_link")
    args=p.parse_args()
    codec=CircuitCodec.from_file(args.mapping)
    fixture=json.loads(args.fixtures.read_text())
    assert fixture["circuit_sha256"]==codec.mapping["circuit_text_sha256"]
    assert fixture["dem_sha256"]==codec.mapping["dem_text_sha256"]
    pilot={"empty","dem-event-7","dem-event-1870","dem-event-11","dem-event-117"}
    cases=fixture["cases"] if args.all else [c for c in fixture["cases"] if c["id"] in pilot]
    assert len(cases)==(fixture["case_count"] if args.all else 5)
    args.out.mkdir(parents=True,exist_ok=False)
    records=[]
    evidence={"manifest":codec.geometry.manifest(),"fixture_sha256":hashlib.sha256(args.fixtures.read_bytes()).hexdigest(),
              "mapping_sha256":hashlib.sha256(args.mapping.read_bytes()).hexdigest(),"cases":records}
    try:
        with XdbTransport(XdbConfig.from_file(args.config)) as transport:
            evidence["transport"]=transport.metadata
            for index,case in enumerate(cases):
                bits=[0]*len(codec.mapping["detectors"])
                for did in case["detector_ids"]: bits[did]^=1
                packet=codec.encode(bits)
                try:
                    response=transport.exchange(packet,codec.geometry.response_bytes)
                except Exception:
                    evidence["failed_case"]=case["id"]
                    snapshot_failure(transport,args.observer,args.out/f"{index:03d}.failure-observer.json")
                    raise
                (args.out/f"{index:03d}.request.bin").write_bytes(packet)
                (args.out/f"{index:03d}.response.bin").write_bytes(response)
                parsed=codec.validate_response(response,bits)
                record={"id":case["id"],"expected":case["expected_residual_observable"],**parsed,
                        "exchange":transport.last_exchange}
                records.append(record)
                assert parsed["prediction"]==case["expected_residual_observable"],(case["id"],"prediction mismatch")
                status=observe(transport,args.observer,args.out/f"{index:03d}.observer.json")
                record["observer"]=status
                assert status["sim_completed_requests"]==index+1
                assert parsed["cycles_mod65536"]==status["sim_kernel_cycles"]%65536
                assert status["sim_kernel_low16_overflow"]==int(status["sim_kernel_cycles"]>=65536)
                assert status["sim_service_cycles"]>=status["sim_core_service_cycles"]>=status["sim_kernel_cycles"]
                # The counter starts after core service begins: this independent
                # 64bit interval excludes a possible internal32bit wrap.
                assert status["sim_core_service_cycles"]<2**32
                print(case["id"],parsed["prediction"],status,flush=True)
            evidence["passed"]=True
    finally:
        (args.out/"evidence.json").write_text(json.dumps(evidence,indent=2)+"\n")


if __name__=="__main__": main()
