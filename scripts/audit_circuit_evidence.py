"""Audit retained raw circuit exchanges; never start/adopt a simulator."""
import argparse
import collections
import hashlib
import json
from pathlib import Path
import sys

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"python"))
from helios_circuit import CircuitCodec


def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()


def audit(mapping_path,fixtures_path,evidence_dir,baseline_path,out):
    codec=CircuitCodec.from_file(mapping_path)
    fixtures=json.loads(fixtures_path.read_text())
    evidence_path=evidence_dir/"evidence.json"
    evidence=json.loads(evidence_path.read_text())
    assert evidence["passed"] is True
    assert evidence["fixture_sha256"]==sha(fixtures_path)
    assert evidence["mapping_sha256"]==sha(mapping_path)
    assert fixtures["circuit_sha256"]==codec.mapping["circuit_text_sha256"]
    assert fixtures["dem_sha256"]==codec.mapping["dem_text_sha256"]
    assert evidence["manifest"]==json.loads(json.dumps(codec.geometry.manifest()))
    assert len(evidence["cases"])==fixtures["case_count"]
    assert [r["id"] for r in evidence["cases"]]==[r["id"] for r in fixtures["cases"]]
    by_id={}
    families=collections.Counter()
    kernel=collections.Counter()
    rounds=set()
    snapshots=[]
    for index,(case,record) in enumerate(zip(fixtures["cases"],evidence["cases"])):
        detectors=[0]*len(codec.mapping["detectors"])
        for did in case["detector_ids"]: detectors[did]^=1
        request=evidence_dir/f"{index:03d}.request.bin"
        response=evidence_dir/f"{index:03d}.response.bin"
        assert request.read_bytes()==codec.encode(detectors),(case["id"],"request mismatch")
        parsed=codec.validate_response(response.read_bytes(),detectors)
        assert parsed["prediction"]==case["expected_residual_observable"]
        assert all(record[k]==v for k,v in json.loads(json.dumps(parsed)).items()),case["id"]
        status=record["observer"]
        assert status["sim_completed_requests"]==index+1
        assert parsed["cycles_mod65536"]==status["sim_kernel_cycles"]%65536
        assert status["sim_kernel_low16_overflow"]==int(status["sim_kernel_cycles"]>=65536)
        assert status["sim_service_cycles"]>=status["sim_core_service_cycles"]>=status["sim_kernel_cycles"]
        assert status["sim_core_service_cycles"]<2**32
        kernel[status["sim_kernel_cycles"]]+=1
        for k,value in enumerate(parsed["correction_planes"]):
            while value:
                low=value & -value
                families[codec.channels[low.bit_length()-1].family]+=1
                rounds.add(k)
                value^=low
        snapshots.append({"id":case["id"],"request_sha256":sha(request),"response_sha256":sha(response)})
        by_id[case["id"]]=record
    assert len(by_id)==fixtures["case_count"],"duplicate fixture identifiers"
    categories={json.dumps(c["category"],sort_keys=True) for c in fixtures["cases"] if "category" in c}
    assert len(categories)==fixtures["category_count"]
    baseline=json.loads(baseline_path.read_text())
    assert baseline["passed"] is True
    comparison=[]
    for old in baseline["cases"]:
        new=by_id[old["id"]]
        keys=("sim_kernel_cycles","sim_core_service_cycles","sim_service_cycles")
        deltas={k:new["observer"][k]-old["observer"][k] for k in keys}
        assert new["prediction"]==old["prediction"]
        comparison.append({"id":old["id"],"observer_delta":deltas})
    summary={"schema":"helios-circuit-raw-evidence-audit/1","passed":True,
             "scope":"directed stored-DEM mechanisms, not corpus LER or weighted DEM equivalence",
             "case_count":len(by_id),"fixture_categories":fixtures["category_count"],
             "logical_one_cases":sum(r["prediction"] for r in evidence["cases"]),
             "correction_families":dict(families),"nonzero_correction_rounds":sorted(rounds),
             "kernel_cycle_counts":dict(kernel),"all_boundaries_equal_input":True,
             "all_expected_observables_equal":True,"wire_vs_native32_equal":True,
             "observed_low16_overflows":sum(r["observer"]["sim_kernel_low16_overflow"] for r in evidence["cases"]),
             "baseline_comparison":comparison,
             "baseline_observer_equivalent":all(all(v==0 for v in r["observer_delta"].values()) for r in comparison),
             "evidence_sha256":sha(evidence_path),"baseline_sha256":sha(baseline_path),
             "fixture_sha256":sha(fixtures_path),"mapping_sha256":sha(mapping_path),
             "codec_sha256":sha(Path(__file__).resolve().parents[1]/"python/helios_circuit.py"),
             "graph_sha256":codec.mapping["graph_sha256"],"raw_exchanges":snapshots}
    out.write_text(json.dumps(summary,indent=2)+"\n")
    print(json.dumps({k:v for k,v in summary.items() if k not in ("raw_exchanges","baseline_comparison")},indent=2))


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--mapping",type=Path,required=True)
    p.add_argument("--fixtures",type=Path,required=True)
    p.add_argument("--evidence",type=Path,required=True)
    p.add_argument("--baseline",type=Path,required=True)
    p.add_argument("--out",type=Path,required=True)
    a=p.parse_args();audit(a.mapping,a.fixtures,a.evidence,a.baseline,a.out)
