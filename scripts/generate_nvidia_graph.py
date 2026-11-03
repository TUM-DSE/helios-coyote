"""Emit opt-in schedule graph, sharing Helios's existing PU/link/UF algorithm."""
import argparse
import json
from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"python"))
from helios_circuit import Geometry


def generate(distance,output):
    g=Geometry(distance)
    channels=g.channels()
    x,z,u,n=g.x,g.z,g.rounds,g.correction_bits
    pu=x*z*u
    aw=(x-1).bit_length()+(z-1).bit_length()+(u-1).bit_length()
    exposed=aw+7
    lines=[f'''// Generated NVIDIA-XV schedule graph; {g.manifest()['graph_sha256']}
// Uniform edge weight 2. Graph adaptation, not the original published graph.
module single_FPGA_decoding_graph_dynamic_rsc #(
 parameter GRID_WIDTH_X={x}, GRID_WIDTH_Z={z}, GRID_WIDTH_U={u},
 parameter MAX_WEIGHT=2, CIRCUIT_NOISE=1
)(input clk, reset, input [{x*z-1}:0] measurements,
 output odd_clusters, output [{aw*pu-1}:0] roots,
 output busy, status_valid, output [2:0] status_stage,
 input [2:0] global_stage, output [{n-1}:0] correction);
initial begin
 if(GRID_WIDTH_X!={x} || GRID_WIDTH_Z!={z} || GRID_WIDTH_U!={u} || CIRCUIT_NOISE!=1 || MAX_WEIGHT!=2)
   $fatal(1,"generated NVIDIA-XV graph geometry/weight mismatch");
end
wire [{pu-1}:0] odd_sources, busy_sources, increase, measurement_out;
wire [11:0] grown [0:{pu-1}], boundary [0:{pu-1}], error [0:{pu-1}];
wire [{12*exposed-1}:0] from_pu [0:{pu-1}], to_pu [0:{pu-1}];
wire [{n-1}:0] errors [0:{u}];
assign errors[{u}] = '0;
assign correction = errors[0];
''']
    def idx(i,j,k): return i*z+j+k*x*z
    for k in range(u):
        for i in range(x):
            for j in range(z):
                p=idx(i,j,k)
                address=(k<<((x-1).bit_length()+(z-1).bit_length()))+(i<<(z-1).bit_length())+j
                m=f"measurements[{i*z+j}]" if k==u-1 else f"measurement_out[{idx(i,j,k+1)}]"
                lines.append(f'''processing_unit #(.ADDRESS_WIDTH({aw}),.NEIGHBOR_COUNT(12),.ADDRESS({address})) pu_{p} (
.clk(clk),.reset(reset),.global_stage(global_stage),.measurement({m}),.measurement_out(measurement_out[{p}]),
.neighbor_fully_grown(grown[{p}]),.neighbor_increase(increase[{p}]),.neighbor_is_boundary(boundary[{p}]),
.neighbor_is_error(error[{p}]),.input_data(to_pu[{p}]),.output_data(from_pu[{p}]),
.odd(odd_sources[{p}]),.root(roots[{p*aw} +: {aw}]),.busy(busy_sources[{p}]));''')
    lines.append(f'''helios_plane_status_reducer #(.PLANE_COUNT({u}),.SOURCES_PER_PLANE({x*z}),.STAGE_WIDTH(3)) status_reducer (
.clk(clk),.reset(reset),.global_stage(global_stage),.busy_in(busy_sources),.odd_in(odd_sources),
.status_busy(busy),.status_odd(odd_clusters),.status_valid(status_valid),.status_stage(status_stage));''')
    occupied=set()
    def connect(name,a,b,ci,k):
        ap,ad=a
        key=(ap,ad)
        assert key not in occupied,key
        occupied.add(key)
        if b:
            bp,bd=b
            assert (bp,bd) not in occupied,(bp,bd)
            occupied.add((bp,bd))
        def field(p,d): return f"[{p}][{d*exposed} +: {exposed}]"
        # Unused terminal directions are constants, not stateful fake links.
        if ci is None:
            lines.append(f"assign grown[{ap}][{ad}]=1'b0; assign boundary[{ap}][{ad}]=1'b0; assign to_pu{field(ap,ad)}='0;")
            return
        bports=(f".b_increase(increase[{bp}]),.b_is_error_in(error[{bp}][{bd}]),.b_input_data(from_pu{field(bp,bd)}),.b_output_data(to_pu{field(bp,bd)})," if b else ".b_increase(1'b0),.b_is_error_in(1'b0),.b_input_data('0),.b_output_data(),")
        lines.append(f'''begin: {name}
wire fully_grown,is_boundary;
neighbor_link_internal #(.ADDRESS_WIDTH({aw}),.MAX_WEIGHT(2)) link (
.clk(clk),.reset(reset),.global_stage(global_stage),.fully_grown(fully_grown),.is_boundary(is_boundary),
.a_increase(increase[{ap}]),.a_is_error_in(error[{ap}][{ad}]),
.a_input_data(from_pu{field(ap,ad)}),.a_output_data(to_pu{field(ap,ad)}),
{bports}
.is_error(errors[{k}][{ci}]),.is_error_systolic_in(errors[{k+1}][{ci}]),
.weight_in(2'd2),.boundary_condition_in(2'd{0 if b else 1}),.weight_out(),.boundary_condition_out());
assign grown[{ap}][{ad}]=fully_grown; assign boundary[{ap}][{ad}]=is_boundary;''')
        if b:
            lines.append(f"assign grown[{bp}][{bd}]=fully_grown; assign boundary[{bp}][{bd}]=is_boundary;")
        lines.append("end")
    lines.append("generate")
    for k in range(u):
        for ci,c in enumerate(channels):
            if c.b and k+c.b[2]>=u:
                lines.append(f"assign errors[{k}][{ci}]=1'b0;")
                continue
            i,j,t=c.a
            a=(idx(i,j,k+t),c.directions[0])
            b=(idx(c.b[0],c.b[1],k+c.b[2]),c.directions[1]) if c.b else None
            connect(f"edge_{k}_{ci}",a,b,ci,k)
    for p in range(pu):
        for d in range(12):
            if (p,d) not in occupied: connect("unused",(p,d),None,None,None)
    assert len(occupied)==pu*12
    lines.extend(["endgenerate","endmodule"])
    output.mkdir(parents=True,exist_ok=True)
    (output/"single_FPGA_decoding_graph_dynamic_rsc.sv").write_text("\n".join(lines)+"\n")
    (output/"graph-manifest.json").write_text(json.dumps(g.manifest(),indent=2)+"\n")


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--distance",type=int,default=15)
    p.add_argument("--out",type=Path,required=True)
    a=p.parse_args();generate(a.distance,a.out)
