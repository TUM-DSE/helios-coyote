`timescale 1ns / 1ps

import lynxTypes::*;

// Coyote stream ports for helios_qshell_window_adapter. The adapter decodes
// one window at a time and answers every accepted request with exactly one
// correction, so the stream ID of the request's first beat is returned with
// the correction.
module helios_qshell_window_wrapper #(
    parameter int GRID_WIDTH_X = 6,
    parameter int GRID_WIDTH_Z = 2,
    parameter int GRID_WIDTH_U = 10,
    parameter int COMMIT_LAYERS = GRID_WIDTH_U / 2,
    parameter int MAX_WEIGHT = 2
) (
    AXI4SR.s axis_in,
    AXI4SR.m axis_out,
    input  logic aclk,
    input  logic aresetn,
    output logic [2:0] stage
);

logic first_beat;
logic [PID_BITS-1:0] request_tid;

always_ff @(posedge aclk) begin
    if (!aresetn) begin
        first_beat <= 1'b1;
        request_tid <= '0;
    end else if (axis_in.tvalid && axis_in.tready) begin
        if (first_beat)
            request_tid <= axis_in.tid;
        first_beat <= axis_in.tlast;
    end
end

helios_qshell_window_adapter #(
    .GRID_WIDTH_X(GRID_WIDTH_X),
    .GRID_WIDTH_Z(GRID_WIDTH_Z),
    .GRID_WIDTH_U(GRID_WIDTH_U),
    .COMMIT_LAYERS(COMMIT_LAYERS),
    .MAX_WEIGHT(MAX_WEIGHT),
    .DATA_W(AXI_DATA_BITS)
) inst_adapter (
    .aclk(aclk),
    .aresetn(aresetn),
    .in_tdata(axis_in.tdata),
    .in_tkeep(axis_in.tkeep),
    .in_tlast(axis_in.tlast),
    .in_tvalid(axis_in.tvalid),
    .in_tready(axis_in.tready),
    .out_tdata(axis_out.tdata),
    .out_tkeep(axis_out.tkeep),
    .out_tlast(axis_out.tlast),
    .out_tvalid(axis_out.tvalid),
    .out_tready(axis_out.tready),
    .stage(stage),
    .native_response()
);

assign axis_out.tid = request_tid;

endmodule
