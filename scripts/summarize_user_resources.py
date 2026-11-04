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
            "CLB Registers":"registers","Registers":"registers",
            "Register as Flip Flop":"ff","Register as Latch":"latches"}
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


def parse_hierarchy(text):
    headers=None
    stack=[]
    result=[]
    for line in text.splitlines():
        raw=line.split("|")[1:-1]
        columns=[v.strip() for v in raw]
        if columns[:2]==["Instance","Module"]:
            headers=columns
            continue
        if not headers or len(columns)!=len(headers): continue
        values=dict(zip(headers,columns))
        if not values["Total LUTs"].isdigit() or values["Instance"].startswith("("): continue
        level=(len(raw[0])-len(raw[0].lstrip())-1)//2
        stack=stack[:level]+[values["Instance"]]
        metrics={key:int(values[label]) for key,label in
                 (("total_lut","Total LUTs"),("lut_logic","Logic LUTs"),("lut_ram","LUTRAMs"),
                  ("srl","SRLs"),("ff","FFs"),("ramb36","RAMB36"),("ramb18","RAMB18"))}
        metrics["lut_memory"]=metrics["lut_ram"]+metrics["srl"]
        assert metrics["total_lut"]==metrics["lut_logic"]+metrics["lut_memory"]
        result.append({"path":"/".join(stack),"module":values["Module"],**metrics})
    if not result: raise ValueError("empty hierarchy report")
    return result


def parse_black_boxes(text):
    block=re.search(r"\n10\. Black Boxes\n-+\n(.*?)\n11\. Instantiated Netlists",text,re.S)
    if not block: raise ValueError("missing explicit black-box section")
    result=[]
    for line in block.group(1).splitlines():
        columns=[v.strip() for v in line.split("|")[1:-1]]
        if len(columns)==2 and columns[1].isdigit():
            result.append({"reference":columns[0],"count":int(columns[1])})
    return result


def summarize(package,out):
    report=package/"reports/helios/user_utilization.rpt"
    hierarchy=package/"reports/helios/user_hierarchy.rpt"
    checkpoint=package/"checkpoints/config_0/user_synthed_c0_0.dcp"
    runtime=package/"helios/runtime-manifest.json"
    graph=package/"helios/graph-manifest.json"
    source=package/"helios/source-sha256.txt"
    scope=package/"reports/helios/scope.txt"
    cache=package/"helios/CMakeCache.txt"
    metrics=parse_report(report.read_text())
    hierarchy_metrics=parse_hierarchy(hierarchy.read_text())
    assert all(metrics[key]==hierarchy_metrics[0][key] for key in ("total_lut","lut_logic","lut_memory","ff"))
    result={"schema":"helios-user-synthesis-resources/1","metrics":metrics,
            "hierarchy_metrics":hierarchy_metrics,"unresolved_black_boxes":parse_black_boxes(report.read_text()),
            "netlist_top":re.search(r"\| Design\s*:\s*(\S+)",report.read_text()).group(1),
            "runtime":json.loads(runtime.read_text()),"graph":json.loads(graph.read_text()),
            "scope":scope.read_text().splitlines(),"package":str(package.resolve()),
            "shell_resources":"excluded; not zero and not estimated",
            "physical_claim":"synthesis only; no placement, routing or physical frequency evidence",
            "artifact_sha256":{str(p.relative_to(package)):digest(p) for p in
                               (report,hierarchy,checkpoint,runtime,graph,source,scope,cache)}}
    out.write_text(json.dumps(result,indent=2)+"\n")
    print(json.dumps(result["metrics"],indent=2))


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--package",type=Path,required=True)
    p.add_argument("--out",type=Path,required=True)
    a=p.parse_args(); summarize(a.package,a.out)
