"""Extract qualified USER synthesis metrics, retaining raw reports and hashes."""
import argparse
import hashlib
import json
from pathlib import Path
import re


def digest(path):
    h=hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda:f.read(1024*1024),b""): h.update(block)
    return h.hexdigest()


def parse_report(text):
    labels={"CLB LUTs":"total_lut","LUT as Logic":"lut_logic","LUT as Memory":"lut_memory",
            "CLB Registers":"registers","Register as Flip Flop":"ff","Register as Latch":"latches"}
    found={}
    for line in text.splitlines():
        columns=[v.strip() for v in line.split("|")]
        if len(columns)<4: continue
        label=columns[1].rstrip("* ")
        if label not in labels: continue
        value=columns[2].replace(",","")
        if not re.fullmatch(r"\d+",value): continue
        key=labels[label]
        value=int(value)
        if key in found and found[key]!=value: raise ValueError(f"ambiguous utilization row: {label}")
        found[key]=value
    missing=set(labels.values())-set(found)
    if missing: raise ValueError(f"missing utilization rows: {sorted(missing)}")
    if found["total_lut"]!=found["lut_logic"]+found["lut_memory"]:
        raise ValueError("total LUT differs from logic + memory")
    if found["registers"]!=found["ff"]+found["latches"]:
        raise ValueError("register total differs from FF + latches")
    return found


def summarize(package,out):
    report=package/"reports/helios/user_utilization.rpt"
    hierarchy=package/"reports/helios/user_hierarchy.rpt"
    checkpoint=package/"checkpoints/config_0/user_synthed_c0_0.dcp"
    runtime=package/"helios/runtime-manifest.json"
    graph=package/"helios/graph-manifest.json"
    source=package/"helios/source-sha256.txt"
    scope=package/"reports/helios/scope.txt"
    result={"schema":"helios-user-synthesis-resources/1","metrics":parse_report(report.read_text()),
            "runtime":json.loads(runtime.read_text()),"graph":json.loads(graph.read_text()),
            "scope":scope.read_text().splitlines(),"package":str(package.resolve()),
            "shell_resources":"excluded; not zero and not estimated",
            "physical_claim":"synthesis only; no placement, routing or physical frequency evidence",
            "artifact_sha256":{str(p.relative_to(package)):digest(p) for p in
                               (report,hierarchy,checkpoint,runtime,graph,source,scope)}}
    out.write_text(json.dumps(result,indent=2)+"\n")
    print(json.dumps(result["metrics"],indent=2))


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--package",type=Path,required=True)
    p.add_argument("--out",type=Path,required=True)
    a=p.parse_args(); summarize(a.package,a.out)
