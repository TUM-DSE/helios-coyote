`timescale 1ns / 1ps

// Sliding-window decoding service for QShell residual-syndrome forwarding.
//
// One request is one decoding window of GRID_WIDTH_U detector layers. Helios
// decodes it with a closed past face (edges into already committed layers
// are dropped) and, unless the window is the last of its stream, an open
// future face (edges beyond the window end are boundary edges). The adapter
// commits the corrections that touch the first COMMIT_LAYERS layers and
// returns them as a QShell `pauli_frame_xor` record: an X flip of frame bit 0
// (the memory experiment's logical observable) and the residual syndromes on
// the commit boundary, in the layout of the stream's next window request.
//
// Request payload (schema SYNDROME_SCHEMA, END_OF_ROUND):
//   u32 frame_generation | u16 window index (not interpreted) | u16 flags
//   detector bitmap from payload word 1: bit (t * X * Z + Z * i + j) is the
//   check at Helios coordinates (i, j) of window layer t, little-endian.
//   flags bit 0 FINAL: last window of the stream; closed future face and
//                      every layer committed.
//   flags bit 1 RESIDUALS: return the residual syndromes (ignored if FINAL).
//
// A committed edge that crosses the commit boundary flips the detector of
// its uncommitted end, which is layer 0 of the next window: bitmap bits
// 0 .. X*Z-1, i.e. payload words 1 .. RESIDUAL_WORDS.
//
// Correction header: as the request, with class CORRECTION, source and
// destination endpoints swapped and record_sequence zero.
//
// A request whose header or length does not match is dropped without a
// response. Requests are decoded one at a time.
module helios_qshell_window_adapter #(
    parameter int GRID_WIDTH_X = 6,
    parameter int GRID_WIDTH_Z = 2,
    parameter int GRID_WIDTH_U = 10,
    parameter int COMMIT_LAYERS = GRID_WIDTH_U / 2,
    parameter int MAX_WEIGHT = 2,
    parameter int DATA_W = 512,
    parameter logic [31:0] SYNDROME_SCHEMA = 32'h0001_0003
) (
    input  logic                aclk,
    input  logic                aresetn,

    input  logic [DATA_W-1:0]   in_tdata,
    input  logic [DATA_W/8-1:0] in_tkeep,
    input  logic                in_tlast,
    input  logic                in_tvalid,
    output logic                in_tready,

    output logic [DATA_W-1:0]   out_tdata,
    output logic [DATA_W/8-1:0] out_tkeep,
    output logic                out_tlast,
    output logic                out_tvalid,
    input  logic                out_tready,

    output logic [2:0]          stage,
    // The native Helios response of the last decoded window, for simulation
    // checks of the translation.
    output logic [((3 + GRID_WIDTH_U * ((((GRID_WIDTH_X - 1) * GRID_WIDTH_Z) * 4 +
                    GRID_WIDTH_X * GRID_WIDTH_Z - 2 * GRID_WIDTH_Z +
                    (GRID_WIDTH_X - 2) * (GRID_WIDTH_Z - 1) + 7) / 8) +
                   DATA_W / 8 - 1) / (DATA_W / 8)) * DATA_W - 1:0] native_response
);

`include "qshell_abi_generated.svh"
`include "parameters/parameters.sv"

localparam int KEEP_W = DATA_W / 8;
localparam int HEADER_BITS = QSHELL_HEADER_BYTES * 8;
localparam int X = GRID_WIDTH_X;
localparam int Z = GRID_WIDTH_Z;
localparam int U = GRID_WIDTH_U;
localparam int C = COMMIT_LAYERS;
localparam int PU = X * Z;

localparam int BITMAP_BYTES = (U * PU + 7) / 8;
localparam int REQUEST_PAYLOAD_BYTES = 8 + BITMAP_BYTES;
localparam int REQUEST_RECORD_BYTES = QSHELL_HEADER_BYTES + REQUEST_PAYLOAD_BYTES;
localparam int REQUEST_BEATS = (REQUEST_RECORD_BYTES + KEEP_W - 1) / KEEP_W;

localparam int NS = (X - 1) * Z;
localparam int EW = (X - 1) * Z + 1;
localparam int UD = X * Z;
localparam int DNS = (X - 1) * Z - Z;
localparam int DEW = (X - 1) * Z - (Z + 1);
localparam int HOOK = (X - 2) * (Z - 1);
localparam int CORRECTION_BITS = NS + EW + UD + DNS + DEW + HOOK;
localparam int CORRECTION_BYTES = (CORRECTION_BITS + 7) / 8;
localparam int CORRECTION_PADDED = CORRECTION_BYTES * 8;

localparam int BYTES_PER_ROUND = (PU + 7) / 8;
localparam int NATIVE_REQUEST_BYTES = 2 + U * BYTES_PER_ROUND;
localparam int NATIVE_REQUEST_BEATS = (NATIVE_REQUEST_BYTES + KEEP_W - 1) / KEEP_W;
localparam int NATIVE_RESPONSE_BYTES = 3 + U * CORRECTION_BYTES;
localparam int NATIVE_RESPONSE_BEATS = (NATIVE_RESPONSE_BYTES + KEEP_W - 1) / KEEP_W;

localparam int RESIDUAL_WORDS = (PU + 63) / 64;
localparam int RESIDUAL_FIRST_WORD = 1;
localparam int CORRECTION_PAYLOAD_MAX = 8 + 20 + 12 * RESIDUAL_WORDS;
localparam int CORRECTION_RECORD_MAX = QSHELL_HEADER_BYTES + CORRECTION_PAYLOAD_MAX;
localparam int CORRECTION_BEATS = (CORRECTION_RECORD_MAX + KEEP_W - 1) / KEEP_W;

localparam int BUFFER_BEATS = REQUEST_BEATS > NATIVE_REQUEST_BEATS ?
    REQUEST_BEATS : NATIVE_REQUEST_BEATS;
localparam int BEAT_W = $clog2(BUFFER_BEATS + NATIVE_RESPONSE_BEATS + CORRECTION_BEATS + 1);

function automatic logic [KEEP_W-1:0] keep_for_bytes(input int bytes);
    logic [KEEP_W-1:0] keep;
    begin
        keep = '0;
        for (int lane = 0; lane < KEEP_W; lane++)
            keep[lane] = lane < bytes;
        keep_for_bytes = keep;
    end
endfunction

// ------------------------------------------------- correction edge classes
// Per correction slot of a native response round (the order of the
// CORRECTION_* macros in single_FPGA_decoding_graph_dynamic_rsc):
//   SPATIAL  edge inside round r;
//   VERTICAL edge from round r-1 into round r (nothing in round 0);
//   FORWARD  diagonal or hook edge from round r into round r+1.
// OBSERVABLE marks the west boundary edges that flip the logical observable.
// TARGET is the node, Z*i + j, of a vertical or forward edge in its later
// round.
localparam int KIND_SPATIAL = 0;
localparam int KIND_VERTICAL = 1;
localparam int KIND_FORWARD = 2;
localparam int KIND_NONE = 3;

function automatic int slot_kind(input int slot);
    if (slot < NS + EW) slot_kind = KIND_SPATIAL;
    else if (slot < NS + EW + UD) slot_kind = KIND_VERTICAL;
    else if (slot < CORRECTION_BITS) slot_kind = KIND_FORWARD;
    else slot_kind = KIND_NONE;
endfunction

function automatic logic slot_observable(input int slot);
    slot_observable = 1'b0;
    for (int i = 1; i < X; i += 2)
        if (slot == NS + (i - 1) * Z) slot_observable = 1'b1;
endfunction

function automatic int slot_target(input int slot);
    slot_target = -1;
    for (int i = 0; i < X; i++)
        for (int j = 0; j < Z; j++)
            if (slot == NS + EW + i * Z + j) slot_target = Z * i + j;
    for (int i = 1; i < X; i++)
        for (int j = 1; j <= Z; j++) begin
            if (i % 2 == 1 && slot == NS + EW + UD + (i - 1) * Z + (j - i / 2) - 1)
                slot_target = Z * i + (j - 1);
            if (i % 2 == 0 && j < Z &&
                slot == NS + EW + UD + (i - 1) * Z + (j - (i - 1) / 2) - 1)
                slot_target = Z * i + j;
        end
    for (int i = 1; i < X; i++)
        for (int j = 0; j < Z; j++) begin
            if (i % 2 == 0 &&
                slot == NS + EW + UD + DNS + (i - 1) * Z + (j - (i - 1) / 2) - 1)
                slot_target = Z * i + j;
            if (i % 2 == 1 && j > 0 &&
                slot == NS + EW + UD + DNS + (i - 1) * Z + (j - i / 2) - 1)
                slot_target = Z * i + (j - 1);
        end
    for (int i = 1; i < X - 1; i++)
        for (int j = 1; j < Z; j++)
            if (slot == NS + EW + UD + DNS + DEW + (i - 1) * (Z - 1) + (j - 1))
                slot_target = Z * i + j;
endfunction

// Is the edge of this slot in response round r committed, and does it cross
// the commit boundary? A window commits every edge with an end in its first
// C layers; the final window commits everything.
function automatic logic slot_committed(input int r, input int slot, input logic final_window);
    int kind;
    kind = slot_kind(slot);
    if (kind == KIND_NONE) slot_committed = 1'b0;
    else if (final_window) slot_committed = 1'b1;
    else if (kind == KIND_VERTICAL) slot_committed = r >= 1 && r - 1 < C;
    else slot_committed = r < C;
endfunction

function automatic logic slot_crosses(input int r, input int slot);
    int kind;
    kind = slot_kind(slot);
    slot_crosses = (kind == KIND_VERTICAL && r == C) ||
                   (kind == KIND_FORWARD && r == C - 1);
endfunction

// ---------------------------------------------------------------- reset
logic helios_reset = 1'b1;
always_ff @(posedge aclk) helios_reset <= ~aresetn;

// ---------------------------------------------------------------- state
typedef enum logic [2:0] {
    S_RECEIVE, S_DROP, S_NATIVE_REQUEST, S_NATIVE_RESPONSE, S_TRANSLATE,
    S_SEND
} state_t;
state_t state;

logic [BUFFER_BEATS*DATA_W-1:0] request_buffer;
logic [NATIVE_RESPONSE_BEATS*DATA_W-1:0] response_buffer;
logic [CORRECTION_BEATS*DATA_W-1:0] correction_buffer;
logic [BEAT_W-1:0] beat;
logic request_ok;

wire [HEADER_BITS-1:0] request_header = request_buffer[HEADER_BITS-1:0];
wire [REQUEST_PAYLOAD_BYTES*8-1:0] request_payload =
    request_buffer[HEADER_BITS +: REQUEST_PAYLOAD_BYTES*8];
wire [31:0] frame_generation = request_payload[0 +: 32];
wire [15:0] request_flags = request_payload[48 +: 16];
wire final_window = request_flags[0];
wire return_residuals = request_flags[1] && !request_flags[0];
wire [U*PU-1:0] bitmap = request_payload[64 +: U*PU];

function automatic logic header_ok(input logic [DATA_W-1:0] data);
    header_ok =
        data[QSHELL_MAGIC_LSB +: QSHELL_MAGIC_W] == QSHELL_MAGIC &&
        data[QSHELL_ABI_VERSION_LSB +: QSHELL_ABI_VERSION_W] ==
            QSHELL_ABI_VERSION[7:0] &&
        data[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W] ==
            QSHELL_CLASS_SYNDROME &&
        data[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] == QSHELL_FLAG_END_OF_ROUND &&
        data[QSHELL_HEADER_BYTES_LSB +: QSHELL_HEADER_BYTES_W] ==
            QSHELL_HEADER_BYTES[15:0] &&
        data[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W] ==
            QSHELL_PAYLOAD_BYTES_W'(REQUEST_PAYLOAD_BYTES) &&
        data[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] == SYNDROME_SCHEMA;
endfunction

// ------------------------------------------------------------- decoder
logic [DATA_W-1:0] native_tdata;
logic [KEEP_W-1:0] native_tkeep;
logic native_tlast;
logic native_tvalid;
logic native_tready;
logic [DATA_W-1:0] helios_tdata;
logic [KEEP_W-1:0] helios_tkeep;
logic helios_tlast;
logic helios_tvalid;
logic helios_tready;

helios_native_wide_core #(
    .GRID_WIDTH_X(X),
    .GRID_WIDTH_Z(Z),
    .GRID_WIDTH_U(U),
    .MAX_WEIGHT(MAX_WEIGHT),
    .DATA_W(DATA_W),
    .WINDOW_ENDS(1)
) inst_helios_native (
    .clk(aclk),
    .reset(helios_reset),
    .s_tdata(native_tdata),
    .s_tkeep(native_tkeep),
    .s_tlast(native_tlast),
    .s_tvalid(native_tvalid),
    .s_tready(native_tready),
    .m_tdata(helios_tdata),
    .m_tkeep(helios_tkeep),
    .m_tlast(helios_tlast),
    .m_tvalid(helios_tvalid),
    .m_tready(helios_tready),
    .stage(stage)
);

// Native request: start byte with the face selection {future open, past
// closed}, measurement header, then one little-endian word per layer.
logic [NATIVE_REQUEST_BEATS*DATA_W-1:0] native_request;
always_comb begin
    native_request = '0;
    native_request[7:0] = START_DECODING_MSG |
        {4'd0, !final_window, 1'b1, 2'd0};
    native_request[15:8] = MEASUREMENT_DATA_HEADER;
    for (int t = 0; t < U; t++)
        native_request[16 + t*BYTES_PER_ROUND*8 +: PU] = bitmap[t*PU +: PU];
end

assign native_tdata = native_request[32'(beat)*DATA_W +: DATA_W];
assign native_tlast = 32'(beat) == NATIVE_REQUEST_BEATS - 1;
assign native_tkeep = native_tlast ?
    keep_for_bytes(NATIVE_REQUEST_BYTES - (NATIVE_REQUEST_BEATS - 1) * KEEP_W) : '1;
assign native_tvalid = state == S_NATIVE_REQUEST;
assign helios_tready = state == S_NATIVE_RESPONSE;

assign native_response = response_buffer;

// ------------------------------------------------------ translation
// Round r correction slot s from the native response (round corrections are
// left-aligned and most significant byte first).
function automatic logic correction_bit(
    input logic [NATIVE_RESPONSE_BEATS*DATA_W-1:0] response,
    input int r,
    input int slot
);
    int padded_bit;
    int byte_index;
    padded_bit = slot + CORRECTION_PADDED - CORRECTION_BITS;
    byte_index = 3 + r * CORRECTION_BYTES +
        (CORRECTION_PADDED - 1 - padded_bit) / 8;
    correction_bit = response[byte_index*8 + padded_bit % 8];
endfunction

logic flip;
logic [RESIDUAL_WORDS*64-1:0] residual;
always_comb begin
    flip = 1'b0;
    residual = '0;
    for (int r = 0; r < U; r++)
        for (int slot = 0; slot < CORRECTION_BITS; slot++)
            if (correction_bit(response_buffer, r, slot) &&
                slot_committed(r, slot, final_window)) begin
                if (slot_observable(slot))
                    flip = ~flip;
                if (!final_window && slot_crosses(r, slot) && slot_target(slot) >= 0)
                    residual[slot_target(slot)] = ~residual[slot_target(slot)];
            end
end

// Correction record.
logic [CORRECTION_BEATS*DATA_W-1:0] correction_record;
logic [31:0] correction_payload_bytes;
always_comb begin
    int offset;
    int residual_count;
    logic [HEADER_BITS-1:0] header;
    correction_record = '0;
    residual_count = 0;
    offset = 8;
    if (flip) begin
        correction_record[HEADER_BITS + offset*8 +: 32] = 32'd0;
        correction_record[HEADER_BITS + (offset + 4)*8 +: 64] = 64'd1;
        correction_record[HEADER_BITS + (offset + 12)*8 +: 64] = 64'd0;
        offset += 20;
    end
    for (int word = 0; word < RESIDUAL_WORDS; word++)
        if (return_residuals && residual[word*64 +: 64] != 0) begin
            correction_record[HEADER_BITS + offset*8 +: 32] =
                32'(RESIDUAL_FIRST_WORD + word);
            correction_record[HEADER_BITS + (offset + 4)*8 +: 64] =
                residual[word*64 +: 64];
            offset += 12;
            residual_count++;
        end
    correction_record[HEADER_BITS +: 32] = frame_generation;
    correction_record[HEADER_BITS + 32 +: 16] = flip ? 16'd1 : 16'd0;
    correction_record[HEADER_BITS + 48 +: 16] = 16'(residual_count);
    correction_payload_bytes = 32'(offset);

    header = request_header;
    header[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W] = QSHELL_CLASS_CORRECTION;
    header[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] = QSHELL_FLAG_END_OF_ROUND;
    header[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W] =
        QSHELL_PAYLOAD_BYTES_W'(offset);
    header[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] = QSHELL_SCHEMA_PAULI_FRAME_XOR;
    header[QSHELL_SOURCE_ENDPOINT_ID_LSB +: QSHELL_SOURCE_ENDPOINT_ID_W] =
        request_header[QSHELL_DESTINATION_ENDPOINT_ID_LSB +:
                       QSHELL_DESTINATION_ENDPOINT_ID_W];
    header[QSHELL_DESTINATION_ENDPOINT_ID_LSB +: QSHELL_DESTINATION_ENDPOINT_ID_W] =
        request_header[QSHELL_SOURCE_ENDPOINT_ID_LSB +: QSHELL_SOURCE_ENDPOINT_ID_W];
    header[QSHELL_RECORD_SEQUENCE_LSB +: QSHELL_RECORD_SEQUENCE_W] = '0;
    correction_record[HEADER_BITS-1:0] = header;
end

logic [31:0] correction_bytes;
wire [31:0] correction_beats = (correction_bytes + KEEP_W - 1) / KEEP_W;

assign in_tready = state == S_RECEIVE || state == S_DROP;
assign out_tvalid = state == S_SEND;
assign out_tdata = correction_buffer[32'(beat)*DATA_W +: DATA_W];
assign out_tlast = 32'(beat) + 1 == correction_beats;
assign out_tkeep = out_tlast ?
    keep_for_bytes(int'(correction_bytes) - (int'(correction_beats) - 1) * KEEP_W) :
    '1;

always_ff @(posedge aclk) begin
    if (!aresetn) begin
        state <= S_RECEIVE;
        beat <= '0;
        request_ok <= 1'b1;
    end else begin
        case (state)
            S_RECEIVE: if (in_tvalid) begin
                if (32'(beat) < REQUEST_BEATS)
                    request_buffer[32'(beat)*DATA_W +: DATA_W] <= in_tdata;
                if (beat == 0 && !header_ok(in_tdata)) begin
                    state <= in_tlast ? S_RECEIVE : S_DROP;
                end else if (in_tlast) begin
                    beat <= '0;
                    if (request_ok && 32'(beat) == REQUEST_BEATS - 1 &&
                        in_tkeep == keep_for_bytes(REQUEST_RECORD_BYTES -
                                                   (REQUEST_BEATS - 1) * KEEP_W))
                        state <= S_NATIVE_REQUEST;
                    request_ok <= 1'b1;
                end else begin
                    request_ok <= request_ok && in_tkeep == '1 &&
                                  32'(beat) < REQUEST_BEATS - 1;
                    if (32'(beat) < REQUEST_BEATS) beat <= beat + 1'b1;
                end
            end
            S_DROP: if (in_tvalid && in_tlast) begin
                beat <= '0;
                request_ok <= 1'b1;
                state <= S_RECEIVE;
            end
            S_NATIVE_REQUEST: if (native_tready) begin
                if (native_tlast) begin
                    beat <= '0;
                    state <= S_NATIVE_RESPONSE;
                end else begin
                    beat <= beat + 1'b1;
                end
            end
            S_NATIVE_RESPONSE: if (helios_tvalid) begin
                response_buffer[32'(beat)*DATA_W +: DATA_W] <= helios_tdata;
                if (helios_tlast) begin
                    beat <= '0;
                    state <= S_TRANSLATE;
                end else begin
                    beat <= beat + 1'b1;
                end
            end
            S_TRANSLATE: begin
                correction_buffer <= correction_record;
                correction_bytes <= QSHELL_HEADER_BYTES + correction_payload_bytes;
                state <= S_SEND;
            end
            S_SEND: if (out_tready) begin
                if (out_tlast) begin
                    beat <= '0;
                    state <= S_RECEIVE;
                end else begin
                    beat <= beat + 1'b1;
                end
            end
            default: state <= S_RECEIVE;
        endcase
    end
end

`ifndef SYNTHESIS
initial begin
    assert (DATA_W == QSHELL_BEAT_BYTES * 8);
    assert (C >= 1 && C < U);
    assert (Z >= 2);
end
`endif

endmodule
