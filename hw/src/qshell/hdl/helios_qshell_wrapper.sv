`timescale 1ns / 1ps

`include "helios_config.svh"
`include "helios_qshell_request_capture.svh"

import lynxTypes::*;

// QSH2 envelope adapter for a Helios application. Word-wide circuit Helios
// uses helios_qshell_streaming_adapter. For byte-serial Helios, complete QSH2
// requests are buffered and validated before their payload is exposed to
// Helios, and native responses are buffered until their exact sparse payload
// size is known, then emitted as a correctly framed multi-beat correction
// record.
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
`include "helios_schema.svh"

`ifndef HELIOS_NATIVE_BYTE_IO
`ifdef HELIOS_NOISE_MODEL_CIRCUIT
`define HELIOS_NATIVE_WIDE_IO
`endif
`endif

`ifdef HELIOS_NATIVE_WIDE_IO
// Circuit-noise Helios takes whole native beats, so QSH2 framing streams
// through it in both directions. HELIOS_NATIVE_BYTE_IO selects the
// byte-serial native interface and the buffering adapter below instead.
helios_qshell_streaming_adapter #(
    .GRID_WIDTH_X(GRID_WIDTH_X),
    .GRID_WIDTH_Z(GRID_WIDTH_Z),
    .GRID_WIDTH_U(GRID_WIDTH_U),
    .MAX_WEIGHT(MAX_WEIGHT),
    .DATA_W($bits(axis_in.tdata)),
    .ID_W($bits(axis_in.tid))
) inst_streaming_adapter (
    .aclk(aclk),
    .aresetn(aresetn),
    .in_tdata(axis_in.tdata),
    .in_tkeep(axis_in.tkeep),
    .in_tid(axis_in.tid),
    .in_tlast(axis_in.tlast),
    .in_tvalid(axis_in.tvalid),
    .in_tready(axis_in.tready),
    .out_tdata(axis_out.tdata),
    .out_tkeep(axis_out.tkeep),
    .out_tid(axis_out.tid),
    .out_tlast(axis_out.tlast),
    .out_tvalid(axis_out.tvalid),
    .out_tready(axis_out.tready),
    .stage(dbg_stage)
);
assign dbg_rx_byte_valid = 1'b0;
assign dbg_rx_byte_ready = 1'b0;
assign dbg_tx_byte_valid = 1'b0;
assign dbg_tx_byte_ready = 1'b0;
assign dbg_rx_byte = '0;
assign dbg_tx_byte = '0;
`else
localparam int AXIS_DATA_W = $bits(axis_in.tdata);
localparam int AXIS_KEEP_W = $bits(axis_in.tkeep);
localparam int HEADER_BITS = QSHELL_HEADER_BYTES * 8;
localparam int FIRST_PAYLOAD_BYTES = AXIS_KEEP_W - QSHELL_HEADER_BYTES;
localparam int FIRST_PAYLOAD_BITS = FIRST_PAYLOAD_BYTES * 8;
localparam int MEASUREMENT_BYTES_PER_ROUND =
    (GRID_WIDTH_X * GRID_WIDTH_Z + 7) / 8;
localparam int MAX_REQUEST_BYTES =
    2 + (GRID_WIDTH_U + 1) * MEASUREMENT_BYTES_PER_ROUND;
localparam int BASE_CORRECTION_BITS_PER_ROUND =
    (GRID_WIDTH_X - 1) * GRID_WIDTH_Z +
    ((GRID_WIDTH_X - 1) * GRID_WIDTH_Z + 1) +
    GRID_WIDTH_X * GRID_WIDTH_Z;
localparam int CIRCUIT_DIAG_NS_BITS_PER_ROUND =
    (GRID_WIDTH_X - 2) * GRID_WIDTH_Z;
localparam int CIRCUIT_DIAG_EW_BITS_PER_ROUND =
    (GRID_WIDTH_X - 2) * GRID_WIDTH_Z - 1;
localparam int CIRCUIT_DIAG_HOOK_BITS_PER_ROUND =
    (GRID_WIDTH_X - 2) * (GRID_WIDTH_Z - 1);
`ifdef HELIOS_NOISE_MODEL_CIRCUIT
localparam int CORRECTION_BITS_PER_ROUND =
    BASE_CORRECTION_BITS_PER_ROUND +
    CIRCUIT_DIAG_NS_BITS_PER_ROUND +
    CIRCUIT_DIAG_EW_BITS_PER_ROUND +
    CIRCUIT_DIAG_HOOK_BITS_PER_ROUND;
`else
localparam int CORRECTION_BITS_PER_ROUND = BASE_CORRECTION_BITS_PER_ROUND;
`endif
localparam int CORRECTION_BYTES_PER_ROUND =
    (CORRECTION_BITS_PER_ROUND + 7) / 8;
localparam int MAX_RESPONSE_BYTES =
    3 + GRID_WIDTH_U * CORRECTION_BYTES_PER_ROUND;
localparam int REQUEST_BUFFER_BEATS =
    (MAX_REQUEST_BYTES + AXIS_KEEP_W - 1) / AXIS_KEEP_W + 1;
localparam int RESPONSE_BUFFER_BEATS =
    (MAX_RESPONSE_BYTES + AXIS_KEEP_W - 1) / AXIS_KEEP_W + 1;
localparam int MAX_OUTPUT_BEATS =
    (QSHELL_HEADER_BYTES + MAX_RESPONSE_BYTES + AXIS_KEEP_W - 1) /
        AXIS_KEEP_W;
localparam int REQUEST_COUNT_W = $clog2(MAX_REQUEST_BYTES + 1);
localparam int RESPONSE_COUNT_W = $clog2(MAX_RESPONSE_BYTES + 1);
localparam int BEAT_BYTE_COUNT_W = $clog2(AXIS_KEEP_W + 1);
localparam int REQUEST_BEAT_W = $clog2(REQUEST_BUFFER_BEATS);
localparam int RESPONSE_BEAT_W = $clog2(RESPONSE_BUFFER_BEATS);
localparam int OUTPUT_BEAT_W = MAX_OUTPUT_BEATS > 1 ?
    $clog2(MAX_OUTPUT_BEATS) : 1;
localparam int RESPONSE_ACCUM_W =
    $clog2(MAX_RESPONSE_BYTES + AXIS_KEEP_W + 1);

typedef enum logic [3:0] {
    ST_FIRST,
    ST_CAPTURE,
    ST_PREP_SUBMIT,
    ST_SUBMIT,
    ST_WAIT_RESPONSE,
    ST_PREP_EMIT,
    ST_EMIT,
    ST_DISCARD,
    ST_DISCARD_RESPONSE
} state_t;

state_t state;
AXI4SR #(.AXI4S_DATA_BITS(AXIS_DATA_W)) helios_axis_in (.*);
AXI4SR #(.AXI4S_DATA_BITS(AXIS_DATA_W)) helios_axis_out (.*);

logic [$bits(axis_in.tid)-1:0] request_tid;
logic header_valid;
logic request_capture_valid;
logic [AXIS_DATA_W-1:0] request_capture_data;
logic [AXIS_KEEP_W-1:0] request_capture_keep;
logic [$bits(axis_in.tid)-1:0] request_capture_id;
logic request_capture_last;
logic [REQUEST_BUFFER_BEATS-1:0][AXIS_DATA_W-1:0] request_beats;
wire [HEADER_BITS-1:0] request_header =
    request_beats[0][HEADER_BITS-1:0];
logic [REQUEST_COUNT_W-1:0] request_capture_remaining;
logic [REQUEST_COUNT_W-1:0] request_submit_remaining;
logic [REQUEST_BEAT_W-1:0] request_submit_beat;
logic [AXIS_DATA_W-1:0] response_beats [0:RESPONSE_BUFFER_BEATS-1];
logic [RESPONSE_COUNT_W-1:0] response_count;
logic [RESPONSE_COUNT_W-1:0] response_emit_remaining;
logic [RESPONSE_BEAT_W-1:0] response_capture_beat;
logic [OUTPUT_BEAT_W-1:0] output_beat;
logic [HEADER_BITS-1:0] correction_header;
logic [31:0] first_payload_bytes;
logic [RESPONSE_ACCUM_W-1:0] response_capture_count;
logic response_capture_over_bound;
logic [AXIS_DATA_W-1:0] native_response_data_reg;
logic [AXIS_KEEP_W-1:0] native_response_keep_reg;
logic native_response_last_reg;
logic native_response_valid_reg;
logic [BEAT_BYTE_COUNT_W-1:0] native_response_byte_count_reg;
logic native_response_malformed_reg;
logic native_response_over_bound_reg;
logic [BEAT_BYTE_COUNT_W-1:0] native_response_capture_byte_count;
logic [RESPONSE_ACCUM_W-1:0] native_response_capture_next_count;
logic native_response_capture_malformed;
logic native_response_capture_over_bound;
logic [RESPONSE_ACCUM_W-1:0] response_next_count;
logic [AXIS_DATA_W-1:0] native_request_data_reg;
logic [AXIS_KEEP_W-1:0] native_request_keep_reg;
logic [$bits(axis_in.tid)-1:0] native_request_tid_reg;
logic native_request_last_reg;
logic native_request_valid_reg;
logic [AXIS_DATA_W-1:0] correction_data_reg;
logic [AXIS_KEEP_W-1:0] correction_keep_reg;
logic [$bits(axis_out.tid)-1:0] correction_tid_reg;
logic correction_last_reg;
logic correction_valid_reg;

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

function automatic logic [BEAT_BYTE_COUNT_W-1:0] count_keep(
    input logic [AXIS_KEEP_W-1:0] keep
);
    logic [BEAT_BYTE_COUNT_W-1:0] count;
    begin
        count = '0;
        for (int lane = 0; lane < AXIS_KEEP_W; lane++) begin
            count = count + BEAT_BYTE_COUNT_W'(keep[lane]);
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
                HELIOS_SCHEMA_PHENOM_SYNDROME &&
            keep == keep_for_bytes(occupied_bytes) &&
            last == (occupied_bytes <= AXIS_KEEP_W);
    end
endfunction

wire request_ingress_active =
    state == ST_FIRST || state == ST_CAPTURE || state == ST_DISCARD;
wire request_capture_process =
    request_capture_valid && request_ingress_active;
wire input_fire = axis_in.tvalid && axis_in.tready;
wire native_request_fire = helios_axis_in.tvalid && helios_axis_in.tready;
wire native_response_capture_fire =
    helios_axis_out.tvalid && helios_axis_out.tready;
wire native_response_process = native_response_valid_reg &&
    (state == ST_WAIT_RESPONSE || state == ST_DISCARD_RESPONSE);
wire output_fire = axis_out.tvalid && axis_out.tready;
wire first_valid = first_beat_valid(
    request_capture_data,
    request_capture_keep,
    request_capture_last
);

helios_qshell_request_capture #(
    .DATA_W(AXIS_DATA_W),
    .KEEP_W(AXIS_KEEP_W),
    .ID_W($bits(axis_in.tid)),
    .BUFFER_BEATS(REQUEST_BUFFER_BEATS),
    .BEAT_INDEX_W(REQUEST_BEAT_W)
) inst_request_capture (
    .clk(aclk),
    .resetn(aresetn),
    .capture_fire(input_fire),
    .capture_consume(request_capture_process),
    .capture_data(axis_in.tdata),
    .capture_keep(axis_in.tkeep),
    .capture_id(axis_in.tid),
    .capture_last(axis_in.tlast),
    .captured_valid(request_capture_valid),
    .captured_data(request_capture_data),
    .captured_keep(request_capture_keep),
    .captured_id(request_capture_id),
    .captured_last(request_capture_last),
    .stored_beats(request_beats)
);

always_comb begin
    first_payload_bytes = request_capture_data[
        QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W
    ];

    // The only wide keep inspection is on the capture side of this elastic
    // register boundary. The response FSM consumes the registered byte count
    // and one-bit validity/bound metadata below, never the live native keep.
    native_response_capture_byte_count = count_keep(helios_axis_out.tkeep);
    if (response_capture_over_bound) begin
        native_response_capture_next_count = response_capture_count;
    end else begin
        native_response_capture_next_count = response_capture_count +
            RESPONSE_ACCUM_W'(native_response_capture_byte_count);
    end
    native_response_capture_malformed =
        native_response_capture_byte_count == 0 ||
        helios_axis_out.tkeep != keep_for_bytes(
            32'(native_response_capture_byte_count)
        ) ||
        (!helios_axis_out.tlast &&
            native_response_capture_byte_count !=
                BEAT_BYTE_COUNT_W'(AXIS_KEEP_W));
    native_response_capture_over_bound = response_capture_over_bound ||
        native_response_capture_next_count >
            RESPONSE_ACCUM_W'(MAX_RESPONSE_BYTES);
    response_next_count = RESPONSE_ACCUM_W'(response_count) +
        RESPONSE_ACCUM_W'(native_response_byte_count_reg);

    correction_header = request_header;
    correction_header[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W] =
        QSHELL_CLASS_CORRECTION;
    correction_header[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] =
        request_header[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] &
        QSHELL_FLAG_END_OF_ROUND;
    correction_header[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W] =
        QSHELL_PAYLOAD_BYTES_W'(response_count);
    correction_header[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] =
        HELIOS_SCHEMA_SPARSE_CORRECTION;
    correction_header[
        QSHELL_SOURCE_ENDPOINT_ID_LSB +: QSHELL_SOURCE_ENDPOINT_ID_W
    ] = request_header[
        QSHELL_DESTINATION_ENDPOINT_ID_LSB +: QSHELL_DESTINATION_ENDPOINT_ID_W
    ];
    correction_header[
        QSHELL_DESTINATION_ENDPOINT_ID_LSB +: QSHELL_DESTINATION_ENDPOINT_ID_W
    ] = request_header[
        QSHELL_SOURCE_ENDPOINT_ID_LSB +: QSHELL_SOURCE_ENDPOINT_ID_W
    ];
    correction_header[QSHELL_RECORD_SEQUENCE_LSB +: QSHELL_RECORD_SEQUENCE_W] = '0;

    // The ingress-facing ready path depends only on registered occupancy,
    // framing termination, and the local lifecycle state. Live header/keep
    // decode is downstream of the unconditional wide capture edge.
    axis_in.tready = request_ingress_active &&
        (!request_capture_valid || !request_capture_last);

    // Native beats are presented only from this held register. The register
    // is filled before valid rises and is replaced on a handshake, so stalls
    // cannot expose the request arrays or the live submit counters.
    helios_axis_in.tdata = native_request_data_reg;
    helios_axis_in.tkeep = native_request_keep_reg;
    helios_axis_in.tlast = native_request_last_reg;
    helios_axis_in.tid = native_request_tid_reg;
    helios_axis_in.tvalid = native_request_valid_reg;

    // The one-entry native beat buffer is replaced while its non-final beat
    // is processed, retaining one accepted beat per cycle. A held final beat
    // closes the current record before another native beat can be accepted.
    helios_axis_out.tready =
        (state == ST_WAIT_RESPONSE || state == ST_DISCARD_RESPONSE) &&
        (!native_response_valid_reg || !native_response_last_reg);

    // Correction beats are likewise prebuilt in a held register. Only this
    // register drives the QSH2 output, and a consumed continuation replaces it
    // in the same cycle to retain one beat per cycle after the initial fill.
    axis_out.tdata = correction_data_reg;
    axis_out.tkeep = correction_keep_reg;
    axis_out.tid = correction_tid_reg;
    axis_out.tlast = correction_last_reg;
    axis_out.tvalid = correction_valid_reg;
end

// Capture data and all framing decisions atomically. The independent capture
// count makes the end-bound bit final before the beat reaches the response
// state machine; it saturates after the first over-bound beat so malformed
// unterminated producers cannot wrap it back into range.
always_ff @(posedge aclk) begin
    if (!aresetn) begin
        response_capture_count <= '0;
        response_capture_over_bound <= 1'b0;
        native_response_data_reg <= '0;
        native_response_keep_reg <= '0;
        native_response_last_reg <= 1'b0;
        native_response_valid_reg <= 1'b0;
        native_response_byte_count_reg <= '0;
        native_response_malformed_reg <= 1'b0;
        native_response_over_bound_reg <= 1'b0;
    end else begin
        if (state != ST_WAIT_RESPONSE && state != ST_DISCARD_RESPONSE) begin
            native_response_valid_reg <= 1'b0;
        end else if (native_response_capture_fire) begin
            native_response_data_reg <= helios_axis_out.tdata;
            native_response_keep_reg <= helios_axis_out.tkeep;
            native_response_last_reg <= helios_axis_out.tlast;
            native_response_valid_reg <= 1'b1;
            native_response_byte_count_reg <=
                native_response_capture_byte_count;
            native_response_malformed_reg <=
                native_response_capture_malformed;
            native_response_over_bound_reg <=
                native_response_capture_over_bound;
        end else if (native_response_process) begin
            native_response_valid_reg <= 1'b0;
        end

        if (state == ST_SUBMIT && native_request_fire &&
            native_request_last_reg) begin
            response_capture_count <= '0;
            response_capture_over_bound <= 1'b0;
        end else if (native_response_capture_fire) begin
            response_capture_count <= native_response_capture_next_count;
            response_capture_over_bound <=
                native_response_capture_over_bound;
        end
    end
end

always_ff @(posedge aclk) begin
    if (!aresetn) begin
        state <= ST_FIRST;
        request_tid <= '0;
        header_valid <= 1'b0;
        request_capture_remaining <= '0;
        request_submit_remaining <= '0;
        request_submit_beat <= '0;
        response_count <= '0;
        response_emit_remaining <= '0;
        response_capture_beat <= '0;
        output_beat <= '0;
        native_request_valid_reg <= 1'b0;
        correction_valid_reg <= 1'b0;
    end else begin
        case (state)
            ST_FIRST: begin
                if (request_capture_process) begin
                    request_tid <= request_capture_id;
                    if (first_valid) begin
                        header_valid <= 1'b1;
                        request_capture_remaining <= REQUEST_COUNT_W'(
                            first_payload_bytes > FIRST_PAYLOAD_BYTES ?
                                first_payload_bytes - FIRST_PAYLOAD_BYTES : 0
                        );
                        request_submit_remaining <=
                            REQUEST_COUNT_W'(first_payload_bytes);
                        request_submit_beat <= '0;
                        response_count <= '0;
                        response_emit_remaining <= '0;
                        response_capture_beat <= '0;
                        output_beat <= '0;
                        state <= request_capture_last ?
                            ST_PREP_SUBMIT : ST_CAPTURE;
                    end else begin
                        header_valid <= 1'b0;
                        state <= request_capture_last ?
                            ST_FIRST : ST_DISCARD;
                    end
                end
            end

            ST_CAPTURE: begin
                if (request_capture_process) begin
                    if (request_capture_keep ==
                            keep_for_bytes(32'(request_capture_remaining)) &&
                        request_capture_last ==
                            (32'(request_capture_remaining) <= AXIS_KEEP_W)) begin
                        if (request_capture_last) begin
                            request_submit_beat <= '0;
                            state <= ST_PREP_SUBMIT;
                        end else begin
                            request_capture_remaining <= REQUEST_COUNT_W'(
                                32'(request_capture_remaining) - AXIS_KEEP_W
                            );
                        end
                    end else begin
                        header_valid <= 1'b0;
                        state <= request_capture_last ?
                            ST_FIRST : ST_DISCARD;
                    end
                end
            end

            ST_PREP_SUBMIT: begin
                // Payload byte 0 starts in lane 48 of the first QSH2 beat.
                // Register the 16/48-byte join before exposing native valid.
                native_request_data_reg <= {
                    request_beats[1][HEADER_BITS-1:0],
                    request_beats[0][AXIS_DATA_W-1:HEADER_BITS]
                };
                native_request_keep_reg <=
                    keep_for_bytes(32'(request_submit_remaining));
                native_request_last_reg <=
                    32'(request_submit_remaining) <= AXIS_KEEP_W;
                native_request_tid_reg <= request_tid;
                native_request_valid_reg <= 1'b1;
                state <= ST_SUBMIT;
            end

            ST_SUBMIT: begin
                if (native_request_fire) begin
                    if (native_request_last_reg) begin
                        native_request_valid_reg <= 1'b0;
                        response_count <= '0;
                        response_emit_remaining <= '0;
                        response_capture_beat <= '0;
                        state <= ST_WAIT_RESPONSE;
                    end else begin
                        // Replace a consumed beat directly from the next pair
                        // of stored QSH2 beats; valid stays high with no bubble.
                        native_request_data_reg <= {
                            request_beats[
                                request_submit_beat + REQUEST_BEAT_W'(2)
                            ][
                                HEADER_BITS-1:0
                            ],
                            request_beats[request_submit_beat + 1'b1][
                                AXIS_DATA_W-1:HEADER_BITS
                            ]
                        };
                        native_request_keep_reg <= keep_for_bytes(
                            32'(request_submit_remaining) - AXIS_KEEP_W
                        );
                        native_request_last_reg <=
                            32'(request_submit_remaining) - AXIS_KEEP_W <=
                                AXIS_KEEP_W;
                        request_submit_beat <= request_submit_beat + 1'b1;
                        request_submit_remaining <= REQUEST_COUNT_W'(
                            32'(request_submit_remaining) - AXIS_KEEP_W
                        );
                    end
                end
            end

            ST_WAIT_RESPONSE: begin
                if (native_response_process) begin
                    if (native_response_malformed_reg ||
                        native_response_over_bound_reg) begin
                        header_valid <= 1'b0;
                        response_count <= '0;
                        response_emit_remaining <= '0;
                        response_capture_beat <= '0;
                        state <= native_response_last_reg ?
                            ST_FIRST : ST_DISCARD_RESPONSE;
                    end else begin
                        response_beats[response_capture_beat] <=
                            native_response_data_reg;
                        response_count <= RESPONSE_COUNT_W'(response_next_count);
                        if (native_response_last_reg) begin
                            response_emit_remaining <=
                                RESPONSE_COUNT_W'(response_next_count);
                            output_beat <= '0;
                            state <= ST_PREP_EMIT;
                        end else begin
                            response_capture_beat <=
                                response_capture_beat + 1'b1;
                        end
                    end
                end
            end

            ST_PREP_EMIT: begin
                correction_data_reg <= {
                    response_beats[0][FIRST_PAYLOAD_BITS-1:0],
                    correction_header
                };
                correction_keep_reg <= keep_for_bytes(
                    QSHELL_HEADER_BYTES + 32'(response_emit_remaining)
                );
                correction_last_reg <=
                    32'(response_emit_remaining) <= FIRST_PAYLOAD_BYTES;
                correction_tid_reg <= request_tid;
                correction_valid_reg <= 1'b1;
                state <= ST_EMIT;
            end

            ST_EMIT: begin
                if (output_fire) begin
                    if (correction_last_reg) begin
                        correction_valid_reg <= 1'b0;
                        header_valid <= 1'b0;
                        state <= ST_FIRST;
                    end else begin
                        // A continuation carries 48 bytes from the previous
                        // native beat and 16 bytes from the next one. Build it
                        // into the output register as the current beat retires.
                        correction_data_reg <= {
                            response_beats[output_beat + 1'b1][
                                FIRST_PAYLOAD_BITS-1:0
                            ],
                            response_beats[output_beat][
                                AXIS_DATA_W-1:FIRST_PAYLOAD_BITS
                            ]
                        };
                        output_beat <= output_beat + 1'b1;
                        if (output_beat == '0) begin
                            correction_keep_reg <= keep_for_bytes(
                                32'(response_emit_remaining) -
                                    FIRST_PAYLOAD_BYTES
                            );
                            correction_last_reg <=
                                32'(response_emit_remaining) -
                                    FIRST_PAYLOAD_BYTES <= AXIS_KEEP_W;
                            response_emit_remaining <= RESPONSE_COUNT_W'(
                                32'(response_emit_remaining) -
                                    FIRST_PAYLOAD_BYTES
                            );
                        end else begin
                            correction_keep_reg <= keep_for_bytes(
                                32'(response_emit_remaining) - AXIS_KEEP_W
                            );
                            correction_last_reg <=
                                32'(response_emit_remaining) - AXIS_KEEP_W <=
                                    AXIS_KEEP_W;
                            response_emit_remaining <= RESPONSE_COUNT_W'(
                                32'(response_emit_remaining) - AXIS_KEEP_W
                            );
                        end
                    end
                end
            end

            ST_DISCARD_RESPONSE: begin
                if (native_response_process && native_response_last_reg)
                    state <= ST_FIRST;
            end

            ST_DISCARD: begin
                if (request_capture_process && request_capture_last)
                    state <= ST_FIRST;
            end

            default: begin
                native_request_valid_reg <= 1'b0;
                correction_valid_reg <= 1'b0;
                header_valid <= 1'b0;
                state <= ST_FIRST;
            end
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
    if (aresetn && native_response_process) begin
        assert (native_response_byte_count_reg ==
            count_keep(native_response_keep_reg))
            else $error("Native response byte-count metadata was not atomic");
        assert (native_response_malformed_reg ==
            (native_response_byte_count_reg == 0 ||
                native_response_keep_reg != keep_for_bytes(
                    32'(native_response_byte_count_reg)
                ) ||
                (!native_response_last_reg &&
                    native_response_byte_count_reg !=
                        BEAT_BYTE_COUNT_W'(AXIS_KEEP_W))))
            else $error("Native response shape metadata was not atomic");
    end
end
`endif

`endif

endmodule
