`timescale 1ns / 1ps

// QSH2 framing for word-wide Helios, streamed in both directions.
//
// Request: the header of the first beat is checked as it arrives. Each later
// beat is joined with the 16 payload bytes held from the previous one and
// passed to Helios one cycle after it arrives, so Helios starts as soon as
// the last request beat is in. A record whose header is not a complete Helios
// syndrome request is dropped whole, without a response.
//
// Response: Helios lays its response out behind a header-sized gap and
// releases each beat as soon as the round corrections it carries exist. The
// adapter fills the header into the first beat and forwards every beat
// through one register, so the correction record leaves while Helios is still
// reading out later rounds.
module helios_qshell_streaming_adapter #(
    parameter int GRID_WIDTH_X = 4,
    parameter int GRID_WIDTH_Z = 1,
    parameter int GRID_WIDTH_U = 3,
    parameter int MAX_WEIGHT = 2,
    parameter int DATA_W = 512,
    parameter int ID_W = 6
) (
    input  logic                aclk,
    input  logic                aresetn,

    input  logic [DATA_W-1:0]   in_tdata,
    input  logic [DATA_W/8-1:0] in_tkeep,
    input  logic [ID_W-1:0]     in_tid,
    input  logic                in_tlast,
    input  logic                in_tvalid,
    output logic                in_tready,

    output logic [DATA_W-1:0]   out_tdata,
    output logic [DATA_W/8-1:0] out_tkeep,
    output logic [ID_W-1:0]     out_tid,
    output logic                out_tlast,
    output logic                out_tvalid,
    input  logic                out_tready,

    output logic [2:0]          stage
);

`include "qshell_abi_generated.svh"
`include "helios_schema.svh"

localparam int KEEP_W = DATA_W / 8;
localparam int HEADER_BITS = QSHELL_HEADER_BYTES * 8;
localparam int CARRY_BYTES = KEEP_W - QSHELL_HEADER_BYTES;
localparam int CARRY_BITS = CARRY_BYTES * 8;

localparam int REQUEST_BYTES =
    2 + GRID_WIDTH_U * ((GRID_WIDTH_X * GRID_WIDTH_Z + 7) / 8);
localparam int CORRECTION_BITS_PER_ROUND =
    (GRID_WIDTH_X - 1) * GRID_WIDTH_Z +
    ((GRID_WIDTH_X - 1) * GRID_WIDTH_Z + 1) +
    GRID_WIDTH_X * GRID_WIDTH_Z +
    (GRID_WIDTH_X - 2) * GRID_WIDTH_Z +
    (GRID_WIDTH_X - 2) * GRID_WIDTH_Z - 1 +
    (GRID_WIDTH_X - 2) * (GRID_WIDTH_Z - 1);
localparam int RESPONSE_BYTES =
    3 + GRID_WIDTH_U * ((CORRECTION_BITS_PER_ROUND + 7) / 8);

function automatic logic [KEEP_W-1:0] keep_for_bytes(input int bytes);
    logic [KEEP_W-1:0] keep;
    begin
        keep = '0;
        for (int lane = 0; lane < KEEP_W; lane++)
            keep[lane] = lane < bytes;
        keep_for_bytes = keep;
    end
endfunction

// A first beat opens a Helios syndrome request of exactly the native size.
function automatic logic request_header_valid(
    input logic [DATA_W-1:0] data,
    input logic [KEEP_W-1:0] keep,
    input logic last
);
    int occupied_bytes;
    begin
        occupied_bytes = QSHELL_HEADER_BYTES + REQUEST_BYTES;
        request_header_valid =
            data[QSHELL_MAGIC_LSB +: QSHELL_MAGIC_W] == QSHELL_MAGIC &&
            data[QSHELL_ABI_VERSION_LSB +: QSHELL_ABI_VERSION_W] ==
                QSHELL_ABI_VERSION[7:0] &&
            data[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W] ==
                QSHELL_CLASS_SYNDROME &&
            data[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] ==
                QSHELL_FLAG_END_OF_ROUND &&
            data[QSHELL_HEADER_BYTES_LSB +: QSHELL_HEADER_BYTES_W] ==
                QSHELL_HEADER_BYTES[15:0] &&
            data[QSHELL_RESERVED_LSB +: QSHELL_RESERVED_W] == 0 &&
            data[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W] ==
                QSHELL_PAYLOAD_BYTES_W'(REQUEST_BYTES) &&
            data[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] ==
                HELIOS_SCHEMA_PHENOM_SYNDROME &&
            keep == keep_for_bytes(occupied_bytes) &&
            last == (occupied_bytes <= KEEP_W);
    end
endfunction

// ---------------------------------------------------------------- reset
// The decoder spans the whole slot, so its reset is distributed through two
// replicated register levels below one local copy (helios_reset releases
// three cycles after aresetn). The decoder level is limited to about a
// thousand loads per copy, which keeps the number of distinct reset nets
// (control sets) small; the level above fans out to those copies. Input is held off until the decoder has left
// reset, so no request beat reaches it while it is still in reset.
(* DONT_TOUCH = "yes" *) logic reset_local = 1'b1;
(* max_fanout = 8 *) logic reset_spread = 1'b1;
(* max_fanout = 1024 *) logic helios_reset = 1'b1;
(* DONT_TOUCH = "yes" *) logic helios_held = 1'b1;

always_ff @(posedge aclk) begin
    reset_local <= ~aresetn;
    reset_spread <= reset_local;
    helios_reset <= reset_spread;
    helios_held <= reset_spread;
end

// ------------------------------------------------------------ input stage
// Two-entry registered input: in_tready is a register and the request
// logic below sees registered beats (one cycle per request).
logic [DATA_W-1:0] rx_tdata, rx_skid_tdata;
logic [KEEP_W-1:0] rx_tkeep, rx_skid_tkeep;
logic [ID_W-1:0] rx_tid, rx_skid_tid;
logic rx_tlast, rx_skid_tlast;
logic rx_tvalid, rx_skid_valid;
logic rx_tready;

assign in_tready = !rx_skid_valid;

always_ff @(posedge aclk) begin
    if (!aresetn) begin
        rx_tvalid <= 1'b0;
        rx_skid_valid <= 1'b0;
    end else begin
        if (rx_tready || !rx_tvalid) begin
            if (rx_skid_valid) begin
                rx_tdata <= rx_skid_tdata;
                rx_tkeep <= rx_skid_tkeep;
                rx_tid <= rx_skid_tid;
                rx_tlast <= rx_skid_tlast;
                rx_tvalid <= 1'b1;
                rx_skid_valid <= 1'b0;
            end else begin
                rx_tdata <= in_tdata;
                rx_tkeep <= in_tkeep;
                rx_tid <= in_tid;
                rx_tlast <= in_tlast;
                rx_tvalid <= in_tvalid;
            end
        end else if (in_tvalid && !rx_skid_valid) begin
            rx_skid_tdata <= in_tdata;
            rx_skid_tkeep <= in_tkeep;
            rx_skid_tid <= in_tid;
            rx_skid_tlast <= in_tlast;
            rx_skid_valid <= 1'b1;
        end
    end
end

// ---------------------------------------------------------------- request
logic expect_first;   // the next input beat opens a record
logic dropping;       // the rest of the current record is discarded
logic [CARRY_BITS-1:0] carry_data;   // payload bytes held from the last beat
logic [CARRY_BYTES-1:0] carry_keep;
logic tail_pending;   // held payload bytes still form a final native beat
logic [HEADER_BITS-1:0] request_header;
logic [ID_W-1:0] request_tid;

logic native_valid;
logic [DATA_W-1:0] native_data;
logic [KEEP_W-1:0] native_keep;
logic native_last;
logic native_ready;

wire input_fire = rx_tvalid && rx_tready;
wire native_fire = native_valid && native_ready;
assign rx_tready = !native_valid && !tail_pending && !helios_held;

always_ff @(posedge aclk) begin
    if (!aresetn) begin
        expect_first <= 1'b1;
        dropping <= 1'b0;
        tail_pending <= 1'b0;
        native_valid <= 1'b0;
        native_last <= 1'b0;
        carry_keep <= '0;
    end else begin
        if (native_fire)
            native_valid <= 1'b0;

        if (tail_pending && (!native_valid || native_fire)) begin
            native_data <= DATA_W'(carry_data);
            native_keep <= KEEP_W'(carry_keep);
            native_last <= 1'b1;
            native_valid <= 1'b1;
            tail_pending <= 1'b0;
        end

        if (input_fire) begin
            if (expect_first) begin
                if (!request_header_valid(rx_tdata, rx_tkeep, rx_tlast)) begin
                    dropping <= !rx_tlast;
                    expect_first <= rx_tlast;
                end else begin
                    request_header <= rx_tdata[HEADER_BITS-1:0];
                    request_tid <= rx_tid;
                    carry_data <= rx_tdata[DATA_W-1 -: CARRY_BITS];
                    carry_keep <= rx_tkeep[KEEP_W-1 -: CARRY_BYTES];
                    if (rx_tlast) begin
                        native_data <= DATA_W'(rx_tdata[DATA_W-1 -: CARRY_BITS]);
                        native_keep <= KEEP_W'(rx_tkeep[KEEP_W-1 -: CARRY_BYTES]);
                        native_last <= 1'b1;
                        native_valid <= 1'b1;
                    end else begin
                        expect_first <= 1'b0;
                    end
                end
            end else if (dropping) begin
                if (rx_tlast) begin
                    dropping <= 1'b0;
                    expect_first <= 1'b1;
                end
            end else begin
                native_data <= {rx_tdata[HEADER_BITS-1:0], carry_data};
                native_keep <= {rx_tkeep[QSHELL_HEADER_BYTES-1:0], carry_keep};
                native_valid <= 1'b1;
                carry_data <= rx_tdata[DATA_W-1 -: CARRY_BITS];
                carry_keep <= rx_tkeep[KEEP_W-1 -: CARRY_BYTES];
                if (rx_tlast) begin
                    expect_first <= 1'b1;
                    native_last <= rx_tkeep[QSHELL_HEADER_BYTES] == 1'b0;
                    tail_pending <= rx_tkeep[QSHELL_HEADER_BYTES];
                end else begin
                    native_last <= 1'b0;
                end
            end
        end
    end
end

// ---------------------------------------------------------------- decoder
logic [DATA_W-1:0] helios_tdata;
logic [KEEP_W-1:0] helios_tkeep;
logic helios_tlast;
logic helios_tvalid;
logic helios_tready;


helios_native_wide_core #(
    .GRID_WIDTH_X(GRID_WIDTH_X),
    .GRID_WIDTH_Z(GRID_WIDTH_Z),
    .GRID_WIDTH_U(GRID_WIDTH_U),
    .MAX_WEIGHT(MAX_WEIGHT),
    .DATA_W(DATA_W),
    .RESPONSE_OFFSET_BYTES(QSHELL_HEADER_BYTES)
) inst_helios_native (
    .clk(aclk),
    .reset(helios_reset),
    .s_tdata(native_data),
    .s_tkeep(native_keep),
    .s_tlast(native_last),
    .s_tvalid(native_valid),
    .s_tready(native_ready),
    .m_tdata(helios_tdata),
    .m_tkeep(helios_tkeep),
    .m_tlast(helios_tlast),
    .m_tvalid(helios_tvalid),
    .m_tready(helios_tready),
    .stage(stage)
);

// --------------------------------------------------------------- response
// The header of the record Helios is answering. It is latched when the last
// native request beat is accepted; Helios accepts no further request until
// its response has left.
logic [HEADER_BITS-1:0] answered_header;
logic [ID_W-1:0] answered_tid;
logic response_first_beat;
logic [HEADER_BITS-1:0] correction_header;

// Latched one cycle after the last native beat is accepted: the request
// stage cannot open a new record before then (native_valid holds its ready
// low), and Helios cannot answer within one cycle.
logic answered_capture;

always_ff @(posedge aclk) begin
    if (!aresetn)
        answered_capture <= 1'b0;
    else
        answered_capture <= native_fire && native_last;
    if (answered_capture) begin
        answered_header <= request_header;
        answered_tid <= request_tid;
    end
end

always_comb begin
    correction_header = answered_header;
    correction_header[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W] =
        QSHELL_CLASS_CORRECTION;
    correction_header[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] =
        answered_header[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] &
        QSHELL_FLAG_END_OF_ROUND;
    correction_header[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W] =
        QSHELL_PAYLOAD_BYTES_W'(RESPONSE_BYTES);
    correction_header[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] =
        HELIOS_SCHEMA_SPARSE_CORRECTION;
    correction_header[
        QSHELL_SOURCE_ENDPOINT_ID_LSB +: QSHELL_SOURCE_ENDPOINT_ID_W
    ] = answered_header[
        QSHELL_DESTINATION_ENDPOINT_ID_LSB +: QSHELL_DESTINATION_ENDPOINT_ID_W
    ];
    correction_header[
        QSHELL_DESTINATION_ENDPOINT_ID_LSB +: QSHELL_DESTINATION_ENDPOINT_ID_W
    ] = answered_header[
        QSHELL_SOURCE_ENDPOINT_ID_LSB +: QSHELL_SOURCE_ENDPOINT_ID_W
    ];
    correction_header[QSHELL_RECORD_SEQUENCE_LSB +: QSHELL_RECORD_SEQUENCE_W] = '0;
end

assign helios_tready = !out_tvalid || out_tready;
wire helios_fire = helios_tvalid && helios_tready;

always_ff @(posedge aclk) begin
    if (!aresetn) begin
        out_tvalid <= 1'b0;
        out_tlast <= 1'b0;
        response_first_beat <= 1'b1;
    end else begin
        if (out_tvalid && out_tready)
            out_tvalid <= 1'b0;
        if (helios_fire) begin
            out_tdata <= response_first_beat ?
                {helios_tdata[DATA_W-1:HEADER_BITS], correction_header} :
                helios_tdata;
            out_tkeep <= helios_tkeep;
            out_tlast <= helios_tlast;
            out_tid <= answered_tid;
            out_tvalid <= 1'b1;
            response_first_beat <= helios_tlast;
        end
    end
end

`ifndef SYNTHESIS
initial begin
    assert (DATA_W == QSHELL_BEAT_BYTES * 8);
    assert (CARRY_BYTES > 0);
end
`endif

endmodule
