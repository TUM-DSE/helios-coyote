`timescale 1ns / 1ps

`include "helios_config.svh"

import lynxTypes::*;
import qshell_pkg::*;

// Minimal QShell decoder-service adapter for Helios.
//
// The current MVP accepts one QShell record in one 512-bit Coyote host-stream
// beat. It removes the 12-byte QShell header, passes the opaque payload to the
// existing Helios/Coyote wrapper, and prepends the saved header to the Helios
// response. Only the d3 service is packaged through this adapter, so its native
// response fits in the remaining 52 bytes of one output beat.
module helios_qshell_wrapper #(
    parameter int GRID_WIDTH_X = `HELIOS_GRID_WIDTH_X,
    parameter int GRID_WIDTH_Z = `HELIOS_GRID_WIDTH_Z,
    parameter int GRID_WIDTH_U = `HELIOS_GRID_WIDTH_U,
    parameter int MAX_WEIGHT   = 2,
    parameter int TX_FLUSH_IDLE_CYCLES = 32
) (
    AXI4SR.s axis_in,
    AXI4SR.m axis_out,
    input  logic aclk,
    input  logic aresetn,

    output logic dbg_rx_byte_valid,
    output logic dbg_rx_byte_ready,
    output logic dbg_tx_byte_valid,
    output logic dbg_tx_byte_ready,
    output logic [7:0] dbg_rx_byte,
    output logic [7:0] dbg_tx_byte,
    output logic [2:0] dbg_stage
);

localparam int AXIS_DATA_W = $bits(axis_in.tdata);
localparam int AXIS_KEEP_W = $bits(axis_in.tkeep);
localparam int HEADER_BITS = QSHELL_PAYLOAD_LSB;
localparam int HEADER_BYTES = HEADER_BITS / 8;
localparam int PAYLOAD_BITS = AXIS_DATA_W - HEADER_BITS;
localparam int PAYLOAD_BYTES = AXIS_KEEP_W - HEADER_BYTES;

AXI4SR #(.AXI4S_DATA_BITS(AXIS_DATA_W)) helios_axis_in (.*);
AXI4SR #(.AXI4S_DATA_BITS(AXIS_DATA_W)) helios_axis_out (.*);

logic [HEADER_BITS-1:0] request_header;
logic header_valid;

wire request_fire = axis_in.tvalid && axis_in.tready;
wire response_fire = axis_out.tvalid && axis_out.tready;
wire response_overflow = |helios_axis_out.tkeep[AXIS_KEEP_W-1:PAYLOAD_BYTES];

always_ff @(posedge aclk) begin
    if (!aresetn) begin
        request_header <= '0;
        header_valid <= 1'b0;
    end else begin
        if (request_fire) begin
            request_header <= axis_in.tdata[HEADER_BITS-1:0];
            header_valid <= 1'b1;
        end else if (response_fire) begin
            header_valid <= 1'b0;
        end
    end
end

// Strip the common QShell header before invoking the unchanged Helios wrapper.
always_comb begin
    helios_axis_in.tdata = '0;
    helios_axis_in.tdata[PAYLOAD_BITS-1:0] = axis_in.tdata[AXIS_DATA_W-1:HEADER_BITS];
    helios_axis_in.tkeep = '0;
    helios_axis_in.tkeep[PAYLOAD_BYTES-1:0] = axis_in.tkeep[AXIS_KEEP_W-1:HEADER_BYTES];
    helios_axis_in.tlast = 1'b1;
    helios_axis_in.tid = axis_in.tid;
    helios_axis_in.tvalid = axis_in.tvalid && !header_valid;
    axis_in.tready = helios_axis_in.tready && !header_valid;
end

helios_coyote_wrapper #(
    .GRID_WIDTH_X(GRID_WIDTH_X),
    .GRID_WIDTH_Z(GRID_WIDTH_Z),
    .GRID_WIDTH_U(GRID_WIDTH_U),
    .MAX_WEIGHT(MAX_WEIGHT),
    .TX_FLUSH_IDLE_CYCLES(TX_FLUSH_IDLE_CYCLES)
) inst_helios_native (
    .axis_in(helios_axis_in),
    .axis_out(helios_axis_out),
    .aclk(aclk),
    .aresetn(aresetn),
    .dbg_rx_byte_valid(dbg_rx_byte_valid),
    .dbg_rx_byte_ready(dbg_rx_byte_ready),
    .dbg_tx_byte_valid(dbg_tx_byte_valid),
    .dbg_tx_byte_ready(dbg_tx_byte_ready),
    .dbg_rx_byte(dbg_rx_byte),
    .dbg_tx_byte(dbg_tx_byte),
    .dbg_stage(dbg_stage)
);

// Reattach the request identity, mark the record as a correction, and return
// one QShell response beat. The native d3 response is at most 52 bytes.
always_comb begin
    axis_out.tdata = '0;
    axis_out.tdata[HEADER_BITS-1:0] = request_header;
    axis_out.tdata[HEADER_BITS +: PAYLOAD_BITS] = helios_axis_out.tdata[PAYLOAD_BITS-1:0];
    axis_out.tdata[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] =
        request_header[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] | QSHELL_FLAG_CORRECTION;
    axis_out.tdata[QSHELL_ABI_LSB +: QSHELL_ABI_W] = QSHELL_ABI_VERSION[QSHELL_ABI_W-1:0];

    axis_out.tkeep = '0;
    axis_out.tkeep[HEADER_BYTES-1:0] = '1;
    axis_out.tkeep[HEADER_BYTES +: PAYLOAD_BYTES] = helios_axis_out.tkeep[PAYLOAD_BYTES-1:0];
    axis_out.tlast = 1'b1;
    axis_out.tid = '0;
    axis_out.tvalid = header_valid && helios_axis_out.tvalid;
    helios_axis_out.tready = header_valid && axis_out.tready;
end

`ifndef SYNTHESIS
initial begin
    assert (HEADER_BITS % 8 == 0);
    assert (AXIS_DATA_W > HEADER_BITS);
end

always_ff @(posedge aclk) begin
    if (aresetn && request_fire) begin
        assert (&axis_in.tkeep[HEADER_BYTES-1:0])
            else $error("Helios QShell request is missing one or more header bytes");
    end
    if (aresetn && header_valid && helios_axis_out.tvalid) begin
        assert (!response_overflow)
            else $error("Helios QShell d3 response exceeds one record beat");
    end
end
`endif

endmodule
