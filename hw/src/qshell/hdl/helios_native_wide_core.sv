`timescale 1ns / 1ps

// Circuit-noise Helios with a word-wide native interface.
//
// The request and response byte formats are those of the byte-serial
// controller (START, MEASUREMENT_DATA_HEADER, one little-endian measurement
// word per round; iteration count, 16-bit cycle count, then each round's
// correction serialized most significant byte first). Only the transport is
// wider: a request arrives as whole stream beats and is loaded one round per
// cycle, and each response beat leaves as soon as every round correction it
// carries is captured. The decoding stages, their sequencing and the cycle
// counter are unchanged, so corrections and cycle counts are identical.
//
// RESPONSE_OFFSET_BYTES leaves that many zero bytes ahead of the response in
// its first beat, so an enclosing record format can place its header there
// and forward the beats without realigning them.
//
// A request whose length or leading bytes differ from the complete
// START/MEASUREMENT_DATA_HEADER form is dropped without a response.
//
// With WINDOW_ENDS, the start byte may also carry the temporal face selection
// of the request in bits 3:2 (see single_FPGA_decoding_graph_dynamic_rsc).
module helios_native_wide_core #(
    parameter int GRID_WIDTH_X = 4,
    parameter int GRID_WIDTH_Z = 1,
    parameter int GRID_WIDTH_U = 3,
    parameter int MAX_WEIGHT = 2,
    parameter int DATA_W = 512,
    parameter int MAXIMUM_DELAY = 3,
    parameter int RESPONSE_OFFSET_BYTES = 0,
    parameter int WINDOW_ENDS = 0
) (
    input  logic                clk,
    input  logic                reset,

    input  logic [DATA_W-1:0]   s_tdata,
    input  logic [DATA_W/8-1:0] s_tkeep,
    input  logic                s_tlast,
    input  logic                s_tvalid,
    output logic                s_tready,

    output logic [DATA_W-1:0]   m_tdata,
    output logic [DATA_W/8-1:0] m_tkeep,
    output logic                m_tlast,
    output logic                m_tvalid,
    input  logic                m_tready,

    output logic [2:0]          stage
);

`include "parameters/parameters.sv"

localparam int KEEP_W = DATA_W / 8;
localparam int BEAT_COUNT_W = $clog2(KEEP_W + 1);

localparam int PU_COUNT_PER_ROUND = GRID_WIDTH_X * GRID_WIDTH_Z;
localparam int BYTES_PER_ROUND = (PU_COUNT_PER_ROUND + 7) / 8;
localparam int ALIGNED_PU_PER_ROUND = BYTES_PER_ROUND * 8;

localparam int NS_ERROR_COUNT_PER_ROUND = (GRID_WIDTH_X-1) * GRID_WIDTH_Z;
localparam int EW_ERROR_COUNT_PER_ROUND = (GRID_WIDTH_X-1) * GRID_WIDTH_Z + 1;
localparam int UD_ERROR_COUNT_PER_ROUND = GRID_WIDTH_X * GRID_WIDTH_Z;
localparam int DIAG_NS_ERROR_COUNT_PER_ROUND = ((GRID_WIDTH_X-1) * GRID_WIDTH_Z) - GRID_WIDTH_Z;
localparam int DIAG_EW_ERROR_COUNT_PER_ROUND = ((GRID_WIDTH_X-1) * GRID_WIDTH_Z) - (GRID_WIDTH_Z + 1);
localparam int DIAG_HOOK_ERROR_COUNT_PER_ROUND = (GRID_WIDTH_X-2) * (GRID_WIDTH_Z-1);
localparam int CORRECTION_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND +
    EW_ERROR_COUNT_PER_ROUND + UD_ERROR_COUNT_PER_ROUND +
    DIAG_NS_ERROR_COUNT_PER_ROUND + DIAG_EW_ERROR_COUNT_PER_ROUND +
    DIAG_HOOK_ERROR_COUNT_PER_ROUND;
localparam int CORRECTION_BYTES_PER_ROUND = (CORRECTION_COUNT_PER_ROUND + 7) / 8;
localparam int CORRECTION_PADDED_BITS = CORRECTION_BYTES_PER_ROUND * 8;

localparam int REQUEST_BYTES = 2 + GRID_WIDTH_U * BYTES_PER_ROUND;
localparam int REQUEST_BEATS = (REQUEST_BYTES + KEEP_W - 1) / KEEP_W;
localparam int REQUEST_LAST_BYTES = REQUEST_BYTES - (REQUEST_BEATS - 1) * KEEP_W;
localparam int RESPONSE_BYTES = 3 + GRID_WIDTH_U * CORRECTION_BYTES_PER_ROUND;
localparam int RESPONSE_SPAN_BYTES = RESPONSE_OFFSET_BYTES + RESPONSE_BYTES;
localparam int RESPONSE_BEATS = (RESPONSE_SPAN_BYTES + KEEP_W - 1) / KEEP_W;
localparam int RESPONSE_LAST_BYTES =
    RESPONSE_SPAN_BYTES - (RESPONSE_BEATS - 1) * KEEP_W;
localparam int ROUND_W = GRID_WIDTH_U <= 1 ? 1 : $clog2(GRID_WIDTH_U + 1);
localparam int REQUEST_BEAT_W = $clog2(REQUEST_BEATS + 1);
localparam int RESPONSE_BEAT_W = $clog2(RESPONSE_BEATS + 1);

function automatic logic [KEEP_W-1:0] keep_for_bytes(input int bytes);
    logic [KEEP_W-1:0] keep;
    begin
        keep = '0;
        for (int lane = 0; lane < KEEP_W; lane++)
            keep[lane] = lane < bytes;
        keep_for_bytes = keep;
    end
endfunction

// ---------------------------------------------------------------- decoder
logic [STAGE_WIDTH-1:0] global_stage;
logic [STAGE_WIDTH-1:0] global_stage_previous;
logic [PU_COUNT_PER_ROUND-1:0] measurements;
logic [CORRECTION_COUNT_PER_ROUND-1:0] correction;
logic odd_clusters;
logic busy_status;
logic status_valid;
logic [STAGE_WIDTH-1:0] status_stage;
logic [(($clog2(GRID_WIDTH_X) + $clog2(GRID_WIDTH_Z) + $clog2(GRID_WIDTH_U)) *
        PU_COUNT_PER_ROUND * GRID_WIDTH_U)-1:0] roots;

// Face selection of the request being decoded.
logic [1:0] window_ends;

single_FPGA_decoding_graph_dynamic_rsc #(
    .GRID_WIDTH_X(GRID_WIDTH_X),
    .GRID_WIDTH_Z(GRID_WIDTH_Z),
    .GRID_WIDTH_U(GRID_WIDTH_U),
    .MAX_WEIGHT(MAX_WEIGHT),
    .CIRCUIT_NOISE(1),
    .WINDOW_ENDS(WINDOW_ENDS)
) decoding_graph_rsc (
    .clk(clk),
    .reset(reset),
    .window_ends(window_ends),
    .measurements(measurements),
    .odd_clusters(odd_clusters),
    .roots(roots),
    .correction(correction),
    .busy(busy_status),
    .status_valid(status_valid),
    .status_stage(status_stage),
    .global_stage(global_stage)
);

assign stage = global_stage;

logic [RESPONSE_BEATS*DATA_W-1:0] response_bytes;
logic [RESPONSE_BEAT_W-1:0] response_beat;
logic response_valid;
logic response_done;

// --------------------------------------------------------- request capture
logic [REQUEST_BEATS*DATA_W-1:0] request_bytes;
logic [REQUEST_BEAT_W-1:0] request_beat;
logic request_ready;   // a complete, well-formed request awaits decoding
logic response_pending; // the response of the current request is not yet sent
logic [GRID_WIDTH_U*ALIGNED_PU_PER_ROUND-1:0] round_words;

wire request_fire = s_tvalid && s_tready;
assign s_tready = !request_ready && !response_pending &&
                  global_stage == STAGE_IDLE;

wire last_beat_shape_ok =
    32'(request_beat) == REQUEST_BEATS - 1 && s_tlast &&
    s_tkeep == keep_for_bytes(REQUEST_LAST_BYTES);
wire inner_beat_shape_ok =
    32'(request_beat) < REQUEST_BEATS - 1 && !s_tlast && s_tkeep == '1;

logic request_shape_ok; // every beat of the current request had the expected shape

wire request_start_ok = request_bytes[7:0] == START_DECODING_MSG ||
    (WINDOW_ENDS != 0 && request_bytes[7:4] == 4'd0 &&
     request_bytes[1:0] == START_DECODING_MSG[1:0]);

always_ff @(posedge clk) begin
    if (reset) begin
        request_beat <= '0;
        request_ready <= 1'b0;
        request_shape_ok <= 1'b1;
    end else begin
        if (request_fire) begin
            if (32'(request_beat) < REQUEST_BEATS)
                request_bytes[32'(request_beat)*DATA_W +: DATA_W] <= s_tdata;
            if (s_tlast) begin
                request_beat <= '0;
                request_shape_ok <= 1'b1;
                request_ready <= request_shape_ok && last_beat_shape_ok;
            end else begin
                if (32'(request_beat) < REQUEST_BEATS)
                    request_beat <= request_beat + 1'b1;
                request_shape_ok <= request_shape_ok && inner_beat_shape_ok;
            end
        end else if (request_ready && global_stage == STAGE_IDLE &&
                     (!request_start_ok ||
                      request_bytes[15:8] != MEASUREMENT_DATA_HEADER)) begin
            request_ready <= 1'b0;
        end else if (global_stage == STAGE_PARAMETERS_LOADING) begin
            request_ready <= 1'b0;
        end
    end
end

wire request_accepted = request_ready && global_stage == STAGE_IDLE &&
    request_start_ok &&
    request_bytes[15:8] == MEASUREMENT_DATA_HEADER;

always_ff @(posedge clk) begin
    if (reset)
        window_ends <= 2'b00;
    else if (request_accepted)
        window_ends <= WINDOW_ENDS != 0 ? request_bytes[3:2] : 2'b00;
end

// --------------------------------------------------------- stage sequencing
// Identical decoding-stage behavior to the byte-serial controller; only the
// measurement path is word-wide. START selects PARAMETERS_LOADING, which
// returns to IDLE for one cycle before measurement loading begins, exactly as
// the byte-serial controller does when the header byte follows START.
logic [7:0] iteration_counter;
logic [31:0] cycle_counter;
logic [ROUND_W-1:0] measurement_rounds;
logic measurement_start; // IDLE cycle after PARAMETERS_LOADING
logic [$clog2(MAXIMUM_DELAY + 1)-1:0] delay_counter;
logic [1:0] merge_quiesce_counter;
logic peeling_capture_complete;
localparam logic [1:0] MERGE_QUIESCE_CYCLES = 2'd2;

wire status_drain_pending = !status_valid || status_stage != global_stage;
wire busy = status_drain_pending || busy_status;

always_ff @(posedge clk) begin
    if (reset) begin
        cycle_counter <= 0;
    end else if (global_stage == STAGE_MEASUREMENT_LOADING) begin
        cycle_counter <= 1;
    end else if (global_stage == STAGE_GROW || global_stage == STAGE_MERGE ||
                 global_stage == STAGE_PEELING) begin
        cycle_counter <= cycle_counter + 1;
    end
end

always_ff @(posedge clk) begin
    if (reset) global_stage_previous <= STAGE_IDLE;
    else global_stage_previous <= global_stage;
end

always_ff @(posedge clk) begin
    if (reset) begin
        iteration_counter <= 0;
    end else if (global_stage == STAGE_MEASUREMENT_LOADING) begin
        iteration_counter <= 0;
    end else if (global_stage == STAGE_GROW &&
                 global_stage_previous != STAGE_GROW) begin
        iteration_counter <= iteration_counter + 1;
    end
end

// Correction capture, one round per RESULT_VALID cycle in round order.
logic [CORRECTION_PADDED_BITS-1:0] round_correction [GRID_WIDTH_U];
logic [ROUND_W-1:0] rounds_captured; // round corrections of this response held

always_ff @(posedge clk) begin
    if (reset) begin
        global_stage <= STAGE_IDLE;
        delay_counter <= 0;
        merge_quiesce_counter <= 2'd0;
        peeling_capture_complete <= 1'b0;
        measurement_rounds <= '0;
        measurement_start <= 1'b0;
        response_pending <= 1'b0;
    end else begin
        if (response_done)
            response_pending <= 1'b0;
        case (global_stage)
            STAGE_IDLE: begin
                if (measurement_start) begin
                    measurement_start <= 1'b0;
                    measurement_rounds <= '0;
                    global_stage <= STAGE_MEASUREMENT_PREPARING;
                    delay_counter <= 0;
                end else if (request_accepted) begin
                    global_stage <= STAGE_PARAMETERS_LOADING;
                    delay_counter <= 0;
                    response_pending <= 1'b1;
                end
            end

            STAGE_PARAMETERS_LOADING: begin
                global_stage <= STAGE_IDLE;
                measurement_rounds <= '0;
                measurement_start <= 1'b1;
            end

            STAGE_MEASUREMENT_PREPARING: begin
                measurements <= round_words[
                    32'(measurement_rounds)*ALIGNED_PU_PER_ROUND +:
                    PU_COUNT_PER_ROUND];
                measurement_rounds <= measurement_rounds + 1'b1;
                global_stage <= STAGE_MEASUREMENT_LOADING;
                delay_counter <= 0;
            end

            STAGE_MEASUREMENT_LOADING: begin
                if (32'(measurement_rounds) < GRID_WIDTH_U) begin
                    global_stage <= STAGE_MEASUREMENT_PREPARING;
                end else begin
                    global_stage <= STAGE_GROW;
                end
                delay_counter <= 0;
            end

            STAGE_GROW: begin
                global_stage <= STAGE_MERGE;
                delay_counter <= 0;
                measurement_rounds <= '0;
                merge_quiesce_counter <= 2'd0;
            end

            STAGE_MERGE: begin
                if (32'(delay_counter) >= MAXIMUM_DELAY) begin
                    if (busy) begin
                        merge_quiesce_counter <= 2'd0;
                    end else if (merge_quiesce_counter != MERGE_QUIESCE_CYCLES) begin
                        merge_quiesce_counter <= merge_quiesce_counter + 1'b1;
                    end else begin
                        merge_quiesce_counter <= 2'd0;
                        delay_counter <= 0;
                        if (!odd_clusters) begin
                            global_stage <= STAGE_PEELING;
                            peeling_capture_complete <= 1'b0;
                        end else begin
                            global_stage <= STAGE_GROW;
                        end
                    end
                end else begin
                    delay_counter <= delay_counter + 1'b1;
                    merge_quiesce_counter <= 2'd0;
                end
            end

            STAGE_PEELING: begin
                if (32'(delay_counter) >= MAXIMUM_DELAY) begin
                    if (busy) begin
                        peeling_capture_complete <= 1'b0;
                    end else if (!peeling_capture_complete) begin
                        peeling_capture_complete <= 1'b1;
                    end else begin
                        global_stage <= STAGE_RESULT_VALID;
                        delay_counter <= 0;
                        peeling_capture_complete <= 1'b0;
                    end
                end else begin
                    delay_counter <= delay_counter + 1'b1;
                    peeling_capture_complete <= 1'b0;
                end
            end

            STAGE_RESULT_VALID: begin
                measurement_rounds <= measurement_rounds + 1'b1;
                if (32'(measurement_rounds) >= GRID_WIDTH_U - 1)
                    global_stage <= STAGE_IDLE;
                delay_counter <= 0;
            end

            default: global_stage <= STAGE_IDLE;
        endcase
    end
end

// The correction of each round is registered in its RESULT_VALID cycle and
// written to its response slot one cycle later, so the decoding graph and the
// stage register drive only the capture register. A response beat therefore
// becomes ready one cycle after its last round leaves the decoder.
logic capture_valid;
logic [ROUND_W-1:0] capture_round;
logic [CORRECTION_COUNT_PER_ROUND-1:0] capture_correction;

always_ff @(posedge clk) begin
    capture_correction <= correction;
    capture_round <= measurement_rounds;
    if (reset)
        capture_valid <= 1'b0;
    else
        capture_valid <= global_stage == STAGE_RESULT_VALID;
end

always_ff @(posedge clk) begin
    if (reset) begin
        rounds_captured <= '0;
    end else if (capture_valid) begin
        rounds_captured <= capture_round + 1'b1;
    end else if (request_accepted) begin
        rounds_captured <= '0;
    end
end

always_ff @(posedge clk)
    if (capture_valid)
        round_correction[capture_round] <=
            CORRECTION_PADDED_BITS'(capture_correction) <<
                (CORRECTION_PADDED_BITS - CORRECTION_COUNT_PER_ROUND);

// Measurement words sit at fixed request offsets: round r occupies bytes
// 2 + r*BYTES_PER_ROUND onward, least significant byte first.
assign round_words = request_bytes[16 +: GRID_WIDTH_U*ALIGNED_PU_PER_ROUND];

// ---------------------------------------------------------------- response

localparam int R0 = RESPONSE_OFFSET_BYTES;

always_comb begin
    response_bytes = '0;
    response_bytes[R0*8 +: 8] = iteration_counter;
    response_bytes[(R0 + 1)*8 +: 8] = cycle_counter[15:8];
    response_bytes[(R0 + 2)*8 +: 8] = cycle_counter[7:0];
    for (int r = 0; r < GRID_WIDTH_U; r++)
        for (int b = 0; b < CORRECTION_BYTES_PER_ROUND; b++)
            response_bytes[(R0 + 3 + r*CORRECTION_BYTES_PER_ROUND + b)*8 +: 8] =
                round_correction[r][CORRECTION_PADDED_BITS - 8*b - 1 -: 8];
end

// Round corrections a response beat needs: the rounds up to the one holding
// its last byte. Iteration and cycle counts are final once results are valid.
function automatic int rounds_needed(input int beat);
    int last_byte;
    begin
        last_byte = (beat + 1) * KEEP_W - 1;
        if (last_byte > RESPONSE_SPAN_BYTES - 1)
            last_byte = RESPONSE_SPAN_BYTES - 1;
        last_byte = last_byte - R0 - 3;
        rounds_needed = last_byte < 0 ? 0 :
            last_byte / CORRECTION_BYTES_PER_ROUND + 1;
    end
endfunction

logic beat_ready [RESPONSE_BEATS];
always_comb
    for (int b = 0; b < RESPONSE_BEATS; b++)
        beat_ready[b] = 32'(rounds_captured) >= rounds_needed(b);

wire response_fire = m_tvalid && m_tready;
assign response_done = response_fire && m_tlast;

// A response streams from the first RESULT_VALID cycle until its last beat.
always_ff @(posedge clk) begin
    if (reset) begin
        response_valid <= 1'b0;
        response_beat <= '0;
    end else if (capture_valid && capture_round == '0) begin
        response_valid <= 1'b1;
        response_beat <= '0;
    end else if (response_fire) begin
        if (m_tlast) begin
            response_valid <= 1'b0;
            response_beat <= '0;
        end else begin
            response_beat <= response_beat + 1'b1;
        end
    end
end

always_comb begin
    m_tvalid = response_valid && beat_ready[response_beat];
    m_tdata = response_bytes[32'(response_beat)*DATA_W +: DATA_W];
    m_tlast = 32'(response_beat) == RESPONSE_BEATS - 1;
    m_tkeep = m_tlast ? keep_for_bytes(RESPONSE_LAST_BYTES) : '1;
end

`ifndef SYNTHESIS
initial begin
    assert (DATA_W % 8 == 0);
    assert (REQUEST_BEATS >= 1 && RESPONSE_BEATS >= 1);
end
`endif

endmodule
