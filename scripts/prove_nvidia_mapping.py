"""Prove circuit-record/graph/observable identities; never sample or infer."""
import argparse
import collections
import hashlib
import importlib.util
import json
from pathlib import Path
import sys

import numpy as np
import stim

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "python"))
from helios_circuit import Geometry, detector_pu


def sha(raw): return hashlib.sha256(raw).hexdigest()


def prove(bundle, generator, output):
    raw = generator.read_bytes()
    if sha(raw) != "fc04d7ee895470216e2796887e13dc1f81efdd6686ff43349357135d1e411b66":
        raise ValueError("unexpected NVIDIA b116 source")
    spec = importlib.util.spec_from_file_location("nvidia_memory", generator)
    nv = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(nv)
    code = nv.SurfaceCode(15, "X", "V")
    with np.load(bundle, allow_pickle=False) as data:
        circuit_text=data["circuit_text"].item()
        dem_text=data["dem_text"].item()
        syndromes=data["residual_detectors"] if "residual_detectors" in data else None
    circuit=stim.Circuit(circuit_text)
    dem=stim.DetectorErrorModel(dem_text)
    geometry=Geometry(15)
    h,rounds=112,15
    rows=[]
    for did in range(circuit.num_detectors):
        if did<h: family,t,s,terminal="X",0,did,False
        elif did<h+2*h*(rounds-1):
            t,local=divmod(did-h,2*h)
            t+=1
            family,s,terminal=("X" if local<h else "Z"),local%h,False
        else: family,t,s,terminal="X",rounds,did-(h+2*h*(rounds-1)),True
        q=int((code.xcheck_qubits if family=="X" else code.zcheck_qubits)[s])
        entry=(code.xcheck_qubits_dict if family=="X" else code.zcheck_qubits_dict)[q]
        row={"detector":did,"family":family,"time":t,"ancilla":q,"terminal":terminal,
             "plaquette":entry["coord"],"support":[int(q) for q in entry["plaquette"]["qubit_id"] if q!=-1]}
        row["pu"]=detector_pu(row["plaquette"],t) if family=="X" and not terminal else None
        rows.append(row)
    records=[]
    detectors=[]
    observables=[]
    seen=collections.Counter()
    for ins in circuit.flattened():
        if ins.name in ("MRX","MR","MX","M"):
            basis="X" if ins.name.endswith("X") else "Z"
            for target in ins.targets_copy():
                q=target.value
                records.append((q,basis,seen[q])); seen[q]+=1
        elif ins.name=="DETECTOR":
            detectors.append([records[len(records)+target.value] for target in ins.targets_copy()])
        elif ins.name=="OBSERVABLE_INCLUDE":
            assert ins.gate_args_copy()==[0]
            observables.append([records[len(records)+target.value] for target in ins.targets_copy()])
    assert len(detectors)==len(rows)==3360
    for row,actual in zip(rows,detectors):
        t,q=row["time"],row["ancilla"]
        if row["terminal"]:
            expected=[(q,"X",rounds-1)]+[(dq,"X",0) for dq in row["support"]]
        else:
            expected=[(q,row["family"],t)]+([(q,row["family"],t-1)] if t else [])
        assert sorted(actual)==sorted(expected),(row,actual,expected)
        row["records"]=actual
    assert observables==[[(q,"X",0) for q in range(15)]]
    relevant={r["detector"]:tuple(r["pu"]) for r in rows if r["pu"] is not None}
    assert len(set(relevant.values()))==1680
    whole=set(); components=set(); terminal_activity=set(); logical_only=0
    for ins in dem.flattened():
        if ins.type!="error": continue
        parts=[(set(),0)]
        for target in ins.targets_copy():
            ds,mask=parts[-1]
            if target.is_separator(): parts.append((set(),0))
            elif target.is_relative_detector_id():
                if target.val in ds: ds.remove(target.val)
                else: ds.add(target.val)
            elif target.is_logical_observable_id(): parts[-1]=(ds,mask^(1<<target.val))
        all_ds=set(); all_mask=0
        for ds,mask in parts:
            all_ds.symmetric_difference_update(ds); all_mask^=mask
            terminal_activity.update(d for d in ds if rows[d]["terminal"])
            xs=tuple(sorted(relevant[d] for d in ds if d in relevant))
            assert len(xs)<=2
            if xs: components.add((xs,mask))
            elif mask: logical_only+=1
        xs=tuple(sorted(relevant[d] for d in all_ds if d in relevant))
        assert len(xs)<=2
        if xs: whole.add((xs,all_mask))
        else: assert all_mask==0
    assert not terminal_activity
    assert logical_only==0
    native=set(geometry.graph())
    missing=whole-native; extra=native-whole
    if missing or extra:
        raise ValueError(f"graph mismatch: missing {len(missing)} extra {len(extra)}; examples {sorted(missing)[:3]} / {sorted(extra)[:3]}")
    assert whole==components
    manifest=geometry.manifest()
    mapping={"schema":"helios-nvidia-detector-map/1","distance":15,
             "nvidia_revision":"b116beb98e3b0980540cb0e8062ddcb4cab1aa1e",
             "nvidia_source_sha256":sha(raw),"circuit_text_sha256":sha(circuit_text.encode()),
             "dem_text_sha256":sha(dem_text.encode()),"graph_sha256":manifest["graph_sha256"],
             "detectors":rows,"observable_records":observables,
             "fixture_provenance":"Historical generator identity unproven; b116 reconstruction ASSUMED. Nominal p from filename; from_single_p is not SI1000. Existing raw residuals and cached Ising only; no inference.",
             "proof":{"validated_detector_parities":3360,"relevant_vertices":1680,
                      "terminal_isolates":112,"masked_edges":len(native),"missing":0,"extra":0,
                      "scope":"masked X-marginal edge-set equality only; not probabilities/correlations"}}
    output.mkdir(parents=True,exist_ok=True)
    (output/"detector-map.json").write_text(json.dumps(mapping,separators=(",",":"))+"\n")
    (output/"manifest.json").write_text(json.dumps(manifest,indent=2)+"\n")
    print(json.dumps(mapping["proof"],indent=2))


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--bundle",type=Path,required=True)
    p.add_argument("--generator",type=Path,required=True)
    p.add_argument("--out",type=Path,required=True)
    a=p.parse_args()
    prove(a.bundle,a.generator,a.out)
