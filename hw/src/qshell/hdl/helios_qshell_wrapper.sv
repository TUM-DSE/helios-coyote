`timescale 1ns / 1ps

`include "helios_config.svh"

import lynxTypes::*;

// QSH2 envelope adapter for a phenomenological Helios application. Complete
// QSH2 requests are buffered and validated before their payload is exposed to
// Helios. Native responses are buffered until their exact sparse payload size
// is known, then emitted as a correctly framed multi-beat correction record.
module helios_qshell_wrapper #(
    parameter int GRID_WIDTH_X = `HELIOS_GRID_WIDTH_X,
    parameter int GRID_WIDTH_Z = `HELIOS_GRID_WIDTH_Z,
    parameter int GRID_WIDTH_U = `HELIOS_GRID_WIDTH_U,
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
localparam int FIRST_PAYLOAD_BYTES = AXIS_KEEP_W - QSHELL_HEADER_BYTES;
localparam int MEASUREMENT_BYTES_PER_ROUND =
    (GRID_WIDTH_X * GRID_WIDTH_Z + 7) / 8;
localparam int MAX_REQUEST_BYTES =
    2 + (GRID_WIDTH_U + 1) * MEASUREMENT_BYTES_PER_ROUND;
localparam int CORRECTION_BITS_PER_ROUND =
    (GRID_WIDTH_X - 1) * GRID_WIDTH_Z +
    ((GRID_WIDTH_X - 1) * GRID_WIDTH_Z + 1) +
    GRID_WIDTH_X * GRID_WIDTH_Z;
localparam int CORRECTION_BYTES_PER_ROUND =
    (CORRECTION_BITS_PER_ROUND + 7) / 8;
localparam int MAX_RESPONSE_BYTES =
    3 + GRID_WIDTH_U * CORRECTION_BYTES_PER_ROUND;
localparam int REQUEST_STORAGE_BYTES =
    ((MAX_REQUEST_BYTES + AXIS_KEEP_W - 1) / AXIS_KEEP_W) * AXIS_KEEP_W;
localparam int RESPONSE_STORAGE_BYTES =
    ((MAX_RESPONSE_BYTES + AXIS_KEEP_W - 1) / AXIS_KEEP_W) * AXIS_KEEP_W;
localparam int REQUEST_COUNT_W = $clog2(REQUEST_STORAGE_BYTES + 1);
localparam int RESPONSE_COUNT_W = $clog2(RESPONSE_STORAGE_BYTES + 1);
localparam int OUTPUT_BEAT_W = $clog2(
    ((QSHELL_HEADER_BYTES + MAX_RESPONSE_BYTES + AXIS_KEEP_W - 1) /
        AXIS_KEEP_W) + 1
);

typedef enum logic [2:0] {
    ST_FIRST,
    ST_CAPTURE,
    ST_SUBMIT,
    ST_WAIT_RESPONSE,
    ST_EMIT,
    ST_DISCARD
} state_t;

state_t state;
AXI4SR #(.AXI4S_DATA_BITS(AXIS_DATA_W)) helios_axis_in (.*);
AXI4SR #(.AXI4S_DATA_BITS(AXIS_DATA_W)) helios_axis_out (.*);

logic [HEADER_BITS-1:0] request_header;
logic [$bits(axis_in.tid)-1:0] request_tid;
logic header_valid;
logic [REQUEST_STORAGE_BYTES*8-1:0] request_payload;
logic [REQUEST_COUNT_W-1:0] request_bytes;
logic [REQUEST_COUNT_W-1:0] request_capture_count;
logic [REQUEST_COUNT_W-1:0] request_submit_count;
logic [RESPONSE_STORAGE_BYTES*8-1:0] response_payload;
logic [RESPONSE_COUNT_W-1:0] response_count;
logic [OUTPUT_BEAT_W-1:0] output_beat;
logic [31:0] first_payload_bytes;
logic [31:0] capture_remaining;
logic [31:0] submit_remaining;
logic [31:0] emit_payload_offset;
logic [31:0] emit_remaining;
logic [31:0] native_response_bytes;

function automatic logic [AXIS_KEEP_W-1:0] keep_for_bytes(input logic [31:0] bytes);
    logic [AXIS_KEEP_W:0] shifted;
    begin
        if (bytes >= AXIS_KEEP_W) begin
            keep_for_bytes = '1;
        end else begin
            shifted = ({(AXIS_KEEP_W + 1) {1'b1}} >>
                (AXIS_KEEP_W + 1 - bytes));
            keep_for_bytes = shifted[AXIS_KEEP_W-1:0];
        end
    end
endfunction

function automatic logic [31:0] count_keep(input logic [AXIS_KEEP_W-1:0] keep);
    logic [31:0] count;
    begin
        count = '0;
        for (int lane = 0; lane < AXIS_KEEP_W; lane++) begin
            count = count + {{31{1'b0}}, keep[lane]};
        end
        count_keep = count;
    end
endfunction

function automatic logic first_beat_valid(
    input logic [AXIS_DATA_W-1:0] data,
    input logic [AXIS_KEEP_W-1:0] keep,
    input logic last
);
    logic [15:0] flags;
    logic [31:0] payload_bytes;
    logic [31:0] occupied_bytes;
    begin
        flags = data[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W];
        payload_bytes = data[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W];
        occupied_bytes = QSHELL_HEADER_BYTES + payload_bytes;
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
            payload_bytes >= 2 && payload_bytes <= MAX_REQUEST_BYTES &&
            data[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] ==
                QSHELL_SCHEMA_HELIOS_PHENOM_SYNDROME &&
            keep == keep_for_bytes(occupied_bytes) &&
            last == (occupied_bytes <= AXIS_KEEP_W);
    end
endfunction

wire input_fire = axis_in.tvalid && axis_in.tready;
wire native_request_fire = helios_axis_in.tvalid && helios_axis_in.tready;
wire native_response_fire = helios_axis_out.tvalid && helios_axis_out.tready;
wire output_fire = axis_out.tvalid && axis_out.tready;
wire first_valid = first_beat_valid(axis_in.tdata, axis_in.tkeep, axis_in.tlast);

always_comb begin
    first_payload_bytes = axis_in.tdata[
        QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W
    ];
    capture_remaining = request_bytes - request_capture_count;
    submit_remaining = request_bytes - request_submit_count;
    native_response_bytes = count_keep(helios_axis_out.tkeep);

    axis_in.tready = state == ST_FIRST || state == ST_CAPTURE || state == ST_DISCARD;

    helios_axis_in.tdata = '0;
    helios_axis_in.tkeep = keep_for_bytes(submit_remaining);
    helios_axis_in.tlast = submit_remaining <= AXIS_KEEP_W;
    helios_axis_in.tid = request_tid;
    helios_axis_in.tvalid = state == ST_SUBMIT;
    for (int lane = 0; lane < AXIS_KEEP_W; lane++) begin
        if (request_submit_count + lane < request_bytes) begin
            helios_axis_in.tdata[lane*8 +: 8] =
                request_payload[(request_submit_count + lane)*8 +: 8];
        end
    end

    helios_axis_out.tready = state == ST_WAIT_RESPONSE &&
        response_count + native_response_bytes <= MAX_RESPONSE_BYTES;

    axis_out.tdata = '0;
    axis_out.tkeep = '0;
    axis_out.tid = request_tid;
    axis_out.tlast = 1'b0;
    axis_out.tvalid = state == ST_EMIT;

    emit_payload_offset = '0;
    emit_remaining = response_count;
    if (state == ST_EMIT) begin
        if (output_beat == 0) begin
            axis_out.tdata[HEADER_BITS-1:0] = request_header;
            axis_out.tdata[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W] =
                QSHELL_CLASS_CORRECTION;
            axis_out.tdata[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] =
                request_header[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] &
                QSHELL_FLAG_END_OF_ROUND;
            axis_out.tdata[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W] =
                response_count;
            axis_out.tdata[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] =
                QSHELL_SCHEMA_HELIOS_SPARSE_CORRECTION;
            axis_out.tdata[
                QSHELL_SOURCE_ENDPOINT_ID_LSB +: QSHELL_SOURCE_ENDPOINT_ID_W
            ] = request_header[
                QSHELL_DESTINATION_ENDPOINT_ID_LSB +: QSHELL_DESTINATION_ENDPOINT_ID_W
            ];
            axis_out.tdata[
                QSHELL_DESTINATION_ENDPOINT_ID_LSB +: QSHELL_DESTINATION_ENDPOINT_ID_W
            ] = request_header[
                QSHELL_SOURCE_ENDPOINT_ID_LSB +: QSHELL_SOURCE_ENDPOINT_ID_W
            ];
            axis_out.tdata[QSHELL_RECORD_SEQUENCE_LSB +: QSHELL_RECORD_SEQUENCE_W] = 0;
            for (int lane = 0; lane < FIRST_PAYLOAD_BYTES; lane++) begin
                if (lane < response_count) begin
                    axis_out.tdata[(QSHELL_HEADER_BYTES + lane)*8 +: 8] =
                        response_payload[lane*8 +: 8];
                end
            end
            axis_out.tkeep = keep_for_bytes(QSHELL_HEADER_BYTES + response_count);
            axis_out.tlast = response_count <= FIRST_PAYLOAD_BYTES;
        end else begin
            emit_payload_offset = FIRST_PAYLOAD_BYTES +
                (output_beat - 1) * AXIS_KEEP_W;
            emit_remaining = response_count - emit_payload_offset;
            for (int lane = 0; lane < AXIS_KEEP_W; lane++) begin
                if (emit_payload_offset + lane < response_count) begin
                    axis_out.tdata[lane*8 +: 8] =
                        response_payload[(emit_payload_offset + lane)*8 +: 8];
                end
            end
            axis_out.tkeep = keep_for_bytes(emit_remaining);
            axis_out.tlast = emit_remaining <= AXIS_KEEP_W;
        end
    end
end

always_ff @(posedge aclk) begin
    if (!aresetn) begin
        state <= ST_FIRST;
        request_header <= '0;
        request_tid <= '0;
        header_valid <= 1'b0;
        request_payload <= '0;
        request_bytes <= '0;
        request_capture_count <= '0;
        request_submit_count <= '0;
        response_payload <= '0;
        response_count <= '0;
        output_beat <= '0;
    end else begin
        case (state)
            ST_FIRST: begin
                if (input_fire) begin
                    if (first_valid) begin
                        request_header <= axis_in.tdata[HEADER_BITS-1:0];
                        request_tid <= axis_in.tid;
                        header_valid <= 1'b1;
                        request_payload <= '0;
                        request_bytes <= REQUEST_COUNT_W'(first_payload_bytes);
                        request_capture_count <= REQUEST_COUNT_W'(
                            first_payload_bytes < FIRST_PAYLOAD_BYTES ?
                                first_payload_bytes : FIRST_PAYLOAD_BYTES
                        );
                        request_submit_count <= '0;
                        response_payload <= '0;
                        response_count <= '0;
                        output_beat <= '0;
                        for (int lane = 0; lane < FIRST_PAYLOAD_BYTES; lane++) begin
                            if (lane < first_payload_bytes) begin
                                request_payload[lane*8 +: 8] <=
                                    axis_in.tdata[(QSHELL_HEADER_BYTES + lane)*8 +: 8];
                            end
                        end
                        state <= axis_in.tlast ? ST_SUBMIT : ST_CAPTURE;
                    end else begin
                        header_valid <= 1'b0;
                        state <= axis_in.tlast ? ST_FIRST : ST_DISCARD;
                    end
                end
            end

            ST_CAPTURE: begin
                if (input_fire) begin
                    if (axis_in.tkeep == keep_for_bytes(capture_remaining) &&
                        axis_in.tlast == (capture_remaining <= AXIS_KEEP_W)) begin
                        for (int lane = 0; lane < AXIS_KEEP_W; lane++) begin
                            if (request_capture_count + lane < request_bytes) begin
                                request_payload[(request_capture_count + lane)*8 +: 8] <=
                                    axis_in.tdata[lane*8 +: 8];
                            end
                        end
                        request_capture_count <= request_capture_count +
                            REQUEST_COUNT_W'(
                                capture_remaining < AXIS_KEEP_W ?
                                    capture_remaining : AXIS_KEEP_W
                            );
                        if (axis_in.tlast) begin
                            request_submit_count <= '0;
                            state <= ST_SUBMIT;
                        end
                    end else begin
                        header_valid <= 1'b0;
                        state <= axis_in.tlast ? ST_FIRST : ST_DISCARD;
                    end
                end
            end

            ST_SUBMIT: begin
                if (native_request_fire) begin
                    if (helios_axis_in.tlast) begin
                        response_payload <= '0;
                        response_count <= '0;
                        state <= ST_WAIT_RESPONSE;
                    end else begin
                        request_submit_count <= request_submit_count + AXIS_KEEP_W;
                    end
                end
            end

            ST_WAIT_RESPONSE: begin
                if (native_response_fire) begin
                    for (int lane = 0; lane < AXIS_KEEP_W; lane++) begin
                        if (helios_axis_out.tkeep[lane]) begin
                            response_payload[(response_count + lane)*8 +: 8] <=
                                helios_axis_out.tdata[lane*8 +: 8];
                        end
                    end
                    response_count <= response_count +
                        RESPONSE_COUNT_W'(native_response_bytes);
                    if (helios_axis_out.tlast) begin
                        output_beat <= '0;
                        state <= ST_EMIT;
                    end
                end
            end

            ST_EMIT: begin
                if (output_fire) begin
                    if (axis_out.tlast) begin
                        header_valid <= 1'b0;
                        state <= ST_FIRST;
                    end else begin
                        output_beat <= output_beat + 1'b1;
                    end
                end
            end

            ST_DISCARD: begin
                if (input_fire && axis_in.tlast) begin
                    state <= ST_FIRST;
                end
            end

            default: state <= ST_FIRST;
        endcase
    end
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

`ifndef SYNTHESIS
initial begin
    assert (AXIS_DATA_W == QSHELL_BEAT_BYTES * 8);
    assert (FIRST_PAYLOAD_BYTES == 16);
    assert (MAX_REQUEST_BYTES >= 2);
    assert (MAX_RESPONSE_BYTES >= 3);
end

always_ff @(posedge aclk) begin
    if (aresetn && native_response_fire) begin
        assert (native_response_bytes != 0)
            else $error("Helios emitted an empty native response beat");
        assert (helios_axis_out.tkeep == keep_for_bytes(native_response_bytes))
            else $error("Helios native response tkeep is not contiguous");
        assert (helios_axis_out.tlast || native_response_bytes == AXIS_KEEP_W)
            else $error("Helios emitted a partial non-final native response beat");
        assert (response_count + native_response_bytes <= MAX_RESPONSE_BYTES)
            else $error("Helios native response exceeds configured distance bound");
    end
end
`endif

endmodule
