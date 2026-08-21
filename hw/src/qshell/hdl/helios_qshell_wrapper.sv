`timescale 1ns / 1ps

import lynxTypes::*;

// Current QShell decoder-service adapter for the d3 phenomenological Helios
// application. One QSH2 syndrome record carries the complete native Helios
// request in the 16 payload bytes available after the 48-byte header. The
// response follows the same one-beat envelope and swaps endpoint ownership as
// required for a correction record.
module helios_qshell_wrapper #(
    parameter int MAX_WEIGHT = 2,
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

`include "qshell_abi_generated.svh"

localparam int AXIS_DATA_W = $bits(axis_in.tdata);
localparam int AXIS_KEEP_W = $bits(axis_in.tkeep);
localparam int HEADER_BITS = QSHELL_HEADER_BYTES * 8;
localparam int PAYLOAD_BITS = AXIS_DATA_W - HEADER_BITS;
localparam int PAYLOAD_BYTES = AXIS_KEEP_W - QSHELL_HEADER_BYTES;

AXI4SR #(.AXI4S_DATA_BITS(AXIS_DATA_W)) helios_axis_in (.*);
AXI4SR #(.AXI4S_DATA_BITS(AXIS_DATA_W)) helios_axis_out (.*);

logic [HEADER_BITS-1:0] request_header;
logic [$bits(axis_in.tid)-1:0] request_tid;
logic header_valid;
logic [31:0] response_payload_bytes;

function automatic logic [AXIS_KEEP_W-1:0] record_keep(input logic [31:0] payload_bytes);
    logic [AXIS_KEEP_W:0] shifted;
    begin
        shifted = ({(AXIS_KEEP_W + 1) {1'b1}} >>
            (AXIS_KEEP_W + 1 - (QSHELL_HEADER_BYTES + payload_bytes)));
        record_keep = shifted[AXIS_KEEP_W-1:0];
    end
endfunction

function automatic logic first_beat_valid(
    input logic [AXIS_DATA_W-1:0] data,
    input logic [AXIS_KEEP_W-1:0] keep,
    input logic last
);
    logic [15:0] flags;
    logic [31:0] payload_bytes;
    begin
        flags = data[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W];
        payload_bytes = data[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W];
        first_beat_valid =
            data[QSHELL_MAGIC_LSB +: QSHELL_MAGIC_W] == QSHELL_MAGIC &&
            data[QSHELL_ABI_VERSION_LSB +: QSHELL_ABI_VERSION_W] ==
                QSHELL_ABI_VERSION[7:0] &&
            data[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W] ==
                QSHELL_CLASS_SYNDROME &&
            flags == QSHELL_FLAG_END_OF_ROUND &&
            data[QSHELL_HEADER_BYTES_LSB +: QSHELL_HEADER_BYTES_W] ==
                QSHELL_HEADER_BYTES[15:0] &&
            data[QSHELL_RESERVED_LSB +: QSHELL_RESERVED_W] == 0 &&
            payload_bytes >= 2 && payload_bytes <= PAYLOAD_BYTES &&
            data[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] ==
                QSHELL_SCHEMA_HELIOS_PHENOM_SYNDROME &&
            keep == record_keep(payload_bytes) && last;
    end
endfunction

wire request_well_formed = first_beat_valid(axis_in.tdata, axis_in.tkeep, axis_in.tlast);
wire request_fire = axis_in.tvalid && axis_in.tready;
wire valid_request_fire = request_fire && request_well_formed;
wire response_fire = axis_out.tvalid && axis_out.tready;
wire response_overflow = |helios_axis_out.tkeep[AXIS_KEEP_W-1:PAYLOAD_BYTES];

always_ff @(posedge aclk) begin
    if (!aresetn) begin
        request_header <= '0;
        request_tid <= '0;
        header_valid <= 1'b0;
    end else begin
        if (valid_request_fire) begin
            request_header <= axis_in.tdata[HEADER_BITS-1:0];
            request_tid <= axis_in.tid;
            header_valid <= 1'b1;
        end else if (response_fire) begin
            header_valid <= 1'b0;
        end
    end
end

// Strip the QSH2 header before invoking the unchanged Helios wrapper. Invalid
// application records are consumed and dropped rather than reaching the core.
always_comb begin
    helios_axis_in.tdata = '0;
    helios_axis_in.tdata[PAYLOAD_BITS-1:0] = axis_in.tdata[AXIS_DATA_W-1:HEADER_BITS];
    helios_axis_in.tkeep = '0;
    helios_axis_in.tkeep[PAYLOAD_BYTES-1:0] =
        axis_in.tkeep[AXIS_KEEP_W-1:QSHELL_HEADER_BYTES];
    helios_axis_in.tlast = 1'b1;
    helios_axis_in.tid = axis_in.tid;
    helios_axis_in.tvalid = axis_in.tvalid && !header_valid && request_well_formed;
    axis_in.tready = !header_valid &&
        (!axis_in.tvalid || !request_well_formed || helios_axis_in.tready);
end

helios_coyote_wrapper #(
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

always_comb begin
    response_payload_bytes = '0;
    for (int lane = 0; lane < PAYLOAD_BYTES; lane++) begin
        response_payload_bytes = response_payload_bytes +
            {{31{1'b0}}, helios_axis_out.tkeep[lane]};
    end
end

// Preserve request identity and route generation, swap source/destination,
// select the Helios correction schema, and report the exact payload length.
always_comb begin
    axis_out.tdata = '0;
    axis_out.tdata[HEADER_BITS-1:0] = request_header;
    axis_out.tdata[HEADER_BITS +: PAYLOAD_BITS] =
        helios_axis_out.tdata[PAYLOAD_BITS-1:0];
    axis_out.tdata[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W] =
        QSHELL_CLASS_CORRECTION;
    axis_out.tdata[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] =
        request_header[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] & QSHELL_FLAG_END_OF_ROUND;
    axis_out.tdata[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W] =
        response_payload_bytes;
    axis_out.tdata[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] =
        QSHELL_SCHEMA_HELIOS_SPARSE_CORRECTION;
    axis_out.tdata[QSHELL_SOURCE_ENDPOINT_ID_LSB +: QSHELL_SOURCE_ENDPOINT_ID_W] =
        request_header[QSHELL_DESTINATION_ENDPOINT_ID_LSB +: QSHELL_DESTINATION_ENDPOINT_ID_W];
    axis_out.tdata[QSHELL_DESTINATION_ENDPOINT_ID_LSB +: QSHELL_DESTINATION_ENDPOINT_ID_W] =
        request_header[QSHELL_SOURCE_ENDPOINT_ID_LSB +: QSHELL_SOURCE_ENDPOINT_ID_W];
    axis_out.tdata[QSHELL_RECORD_SEQUENCE_LSB +: QSHELL_RECORD_SEQUENCE_W] = 32'd0;

    axis_out.tkeep = '0;
    axis_out.tkeep[QSHELL_HEADER_BYTES-1:0] = '1;
    axis_out.tkeep[QSHELL_HEADER_BYTES +: PAYLOAD_BYTES] =
        helios_axis_out.tkeep[PAYLOAD_BYTES-1:0];
    axis_out.tlast = 1'b1;
    axis_out.tid = request_tid;
    axis_out.tvalid = header_valid && helios_axis_out.tvalid;
    helios_axis_out.tready = header_valid && axis_out.tready;
end

`ifndef SYNTHESIS
initial begin
    assert (AXIS_DATA_W == QSHELL_BEAT_BYTES * 8);
    assert (PAYLOAD_BYTES == 16);
end

always_ff @(posedge aclk) begin
    if (aresetn && header_valid && helios_axis_out.tvalid) begin
        assert (!response_overflow)
            else $error("Helios QSH2 d3 response exceeds one record beat");
        assert (helios_axis_out.tkeep[PAYLOAD_BYTES-1:0] ==
            ((1 << response_payload_bytes) - 1))
            else $error("Helios QSH2 response tkeep is not contiguous");
        assert (helios_axis_out.tlast)
            else $error("Helios QSH2 d3 response is not a complete native record");
    end
end
`endif

endmodule
