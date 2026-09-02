`timescale 1ns / 1ps

`include "helios_config.svh"

import lynxTypes::*;

module helios_coyote_wrapper #(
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
localparam int AXIS_BYTES  = AXIS_DATA_W / 8;
localparam int AXIS_COUNT_W = $clog2(AXIS_BYTES+1);
localparam logic [AXIS_COUNT_W-1:0] AXIS_BYTE_COUNT =
    AXIS_COUNT_W'(AXIS_BYTES);
localparam logic [AXIS_COUNT_W-1:0] AXIS_LAST_LANE_COUNT =
    AXIS_COUNT_W'(AXIS_BYTES-1);

logic reset;
always_ff @(posedge aclk) begin
    reset <= ~aresetn;
end

logic [AXIS_DATA_W-1:0] rx_shift;
logic [AXIS_KEEP_W-1:0] rx_keep;
logic [AXIS_COUNT_W-1:0] rx_lanes_left;
logic rx_active;

wire rx_have_byte = rx_active && rx_keep[0];
wire [7:0] rx_curr_byte = rx_shift[7:0];

logic helios_input_valid;
logic helios_input_ready;
logic [7:0] helios_input_data;

// Consume only lane zero. Each accepted or masked lane shifts the next lane
// into that fixed position, avoiding a wide variable byte selector.
wire rx_lane_accepted = rx_active && (!rx_have_byte || helios_input_ready);
wire rx_lane_last = (rx_lanes_left == 1);
wire rx_axis_accepted = axis_in.tvalid && axis_in.tready;

always_comb begin
    axis_in.tready = !rx_active || (rx_lane_accepted && rx_lane_last);
end

always_ff @(posedge aclk) begin
    if (reset) begin
        rx_shift <= '0;
        rx_keep <= '0;
        rx_lanes_left <= '0;
        rx_active <= 1'b0;
    end else if (!rx_active) begin
        if (rx_axis_accepted) begin
            rx_shift <= axis_in.tdata;
            rx_keep <= axis_in.tkeep;
            rx_lanes_left <= AXIS_BYTE_COUNT;
            rx_active <= 1'b1;
        end
    end else if (rx_lane_accepted) begin
        if (rx_lane_last) begin
            if (rx_axis_accepted) begin
                // The next beat can handshake while lane 63 is consumed.
                rx_shift <= axis_in.tdata;
                rx_keep <= axis_in.tkeep;
                rx_lanes_left <= AXIS_BYTE_COUNT;
                rx_active <= 1'b1;
            end else begin
                rx_shift <= '0;
                rx_keep <= '0;
                rx_lanes_left <= '0;
                rx_active <= 1'b0;
            end
        end else begin
            rx_shift <= {8'b0, rx_shift[AXIS_DATA_W-1:8]};
            rx_keep <= {1'b0, rx_keep[AXIS_KEEP_W-1:1]};
            rx_lanes_left <= rx_lanes_left - 1'b1;
        end
    end
end

always_comb begin
    helios_input_valid = rx_have_byte;
    helios_input_data = rx_curr_byte;
end

logic [7:0] helios_output_data;
logic helios_output_valid;
logic helios_output_ready;
logic [2:0] helios_dbg_stage;

Helios_single_FPGA #(
    .GRID_WIDTH_X(GRID_WIDTH_X),
    .GRID_WIDTH_Z(GRID_WIDTH_Z),
    .GRID_WIDTH_U(GRID_WIDTH_U),
    .MAX_WEIGHT(MAX_WEIGHT)
) helios_core (
    .clk(aclk),
    .reset(reset),
    .input_data(helios_input_data),
    .input_valid(helios_input_valid),
    .input_ready(helios_input_ready),
    .output_data(helios_output_data),
    .output_valid(helios_output_valid),
    .output_ready(helios_output_ready),
    .debug_global_stage(helios_dbg_stage)
);

logic [AXIS_DATA_W-1:0] tx_data_reg;
logic [AXIS_KEEP_W-1:0] tx_keep_reg;
logic [AXIS_COUNT_W-1:0] tx_count;
logic tx_word_valid;
logic tx_word_last;
logic tx_padding;
localparam int TX_IDLE_CTR_W =
    (TX_FLUSH_IDLE_CYCLES < 2) ? 1 : $clog2(TX_FLUSH_IDLE_CYCLES+1);
localparam logic [TX_IDLE_CTR_W-1:0] TX_IDLE_CTR_LAST =
    TX_IDLE_CTR_W'(TX_FLUSH_IDLE_CYCLES-1);
logic [TX_IDLE_CTR_W-1:0] tx_idle_ctr;

wire tx_can_take_byte = !tx_word_valid && !tx_padding &&
                        tx_count < AXIS_BYTE_COUNT;
wire tx_byte_accepted = helios_output_valid && helios_output_ready;
assign helios_output_ready = tx_can_take_byte;

always_ff @(posedge aclk) begin
    if (reset) begin
        tx_data_reg <= '0;
        tx_keep_reg <= '0;
        tx_count <= '0;
        tx_word_valid <= 1'b0;
        tx_word_last <= 1'b0;
        tx_padding <= 1'b0;
        tx_idle_ctr <= '0;
    end else if (tx_word_valid && axis_out.tready) begin
        tx_data_reg <= '0;
        tx_keep_reg <= '0;
        tx_count <= '0;
        tx_word_valid <= 1'b0;
        tx_word_last <= 1'b0;
        tx_padding <= 1'b0;
        tx_idle_ctr <= '0;
    end else if (tx_word_valid) begin
        // Hold every AXIS output field stable until the word is accepted.
    end else if (tx_padding) begin
        // Shift invalid zero lanes in from the fixed high end until a partial
        // word is aligned to lane zero.
        tx_data_reg <= {8'b0, tx_data_reg[AXIS_DATA_W-1:8]};
        tx_keep_reg <= {1'b0, tx_keep_reg[AXIS_KEEP_W-1:1]};
        tx_count <= tx_count + 1'b1;
        if (tx_count == AXIS_LAST_LANE_COUNT) begin
            tx_word_valid <= 1'b1;
            tx_word_last <= 1'b1;
            tx_padding <= 1'b0;
        end
    end else if (tx_byte_accepted) begin
        // Insert at the fixed high end. After 64 shifts, the first byte is in
        // lane zero and no variable lane write or decoder is required.
        tx_data_reg <= {helios_output_data, tx_data_reg[AXIS_DATA_W-1:8]};
        tx_keep_reg <= {1'b1, tx_keep_reg[AXIS_KEEP_W-1:1]};
        tx_count <= tx_count + 1'b1;
        tx_idle_ctr <= '0;

    end else if (tx_count == AXIS_BYTE_COUNT) begin
        // A full word cannot be classified as final until either the producer
        // presents a continuation byte or the same idle interval used for a
        // partial word expires. This emits an exact 64-byte response with
        // tlast instead of waiting forever for a nonexistent partial word.
        if (helios_output_valid) begin
            tx_word_valid <= 1'b1;
            tx_word_last <= 1'b0;
            tx_idle_ctr <= '0;
        end else if (tx_idle_ctr == TX_IDLE_CTR_LAST) begin
            tx_word_valid <= 1'b1;
            tx_word_last <= 1'b1;
            tx_idle_ctr <= '0;
        end else begin
            tx_idle_ctr <= tx_idle_ctr + 1'b1;
        end
    end else if (tx_count != 0) begin
        if (tx_idle_ctr == TX_IDLE_CTR_LAST) begin
            tx_padding <= 1'b1;
            tx_idle_ctr <= '0;
        end else begin
            tx_idle_ctr <= tx_idle_ctr + 1'b1;
        end
    end
end

always_comb begin
    axis_out.tdata  = tx_data_reg;
    axis_out.tkeep  = tx_keep_reg;
    axis_out.tvalid = tx_word_valid;
    axis_out.tlast  = tx_word_last;
    axis_out.tid    = '0;
end

assign dbg_rx_byte_valid = helios_input_valid;
assign dbg_rx_byte_ready = helios_input_ready;
assign dbg_tx_byte_valid = helios_output_valid;
assign dbg_tx_byte_ready = helios_output_ready;
assign dbg_rx_byte = helios_input_data;
assign dbg_tx_byte = helios_output_data;
assign dbg_stage = helios_dbg_stage;

endmodule
