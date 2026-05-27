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

logic reset;
always_ff @(posedge aclk) begin
    reset <= ~aresetn;
end

logic [AXIS_DATA_W-1:0] rx_shift;
logic [AXIS_KEEP_W-1:0] rx_keep;
logic [$clog2(AXIS_BYTES+1)-1:0] rx_idx;
logic rx_active;

wire rx_have_byte = rx_active && rx_keep[rx_idx];
wire [7:0] rx_curr_byte = rx_shift[rx_idx*8 +: 8];

logic helios_input_valid;
logic helios_input_ready;
logic [7:0] helios_input_data;

// Advance across all byte lanes in the captured AXIS word.
// If a lane is masked out by tkeep, skip it without waiting for downstream ready.
wire rx_lane_accepted = rx_active && (!rx_have_byte || helios_input_ready);
wire rx_lane_last = (rx_idx == AXIS_BYTES-1);

always_comb begin
    axis_in.tready = !rx_active || (rx_lane_accepted && rx_lane_last);
end

always_ff @(posedge aclk) begin
    if (reset) begin
        rx_shift <= '0;
        rx_keep <= '0;
        rx_idx <= '0;
        rx_active <= 1'b0;
    end else begin
        if (!rx_active && axis_in.tvalid && axis_in.tready) begin
            rx_shift <= axis_in.tdata;
            rx_keep <= axis_in.tkeep;
            rx_idx <= '0;
            rx_active <= 1'b1;
        end else if (rx_lane_accepted) begin
            if (rx_lane_last) begin
                rx_active <= 1'b0;
                rx_idx <= '0;
            end else begin
                rx_idx <= rx_idx + 1'b1;
            end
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
logic [$clog2(AXIS_BYTES+1)-1:0] tx_count;
logic tx_word_valid;
logic tx_word_last;
logic [$clog2(TX_FLUSH_IDLE_CYCLES+1)-1:0] tx_idle_ctr;

wire tx_can_take_byte = !tx_word_valid && (tx_count < AXIS_BYTES);
assign helios_output_ready = tx_can_take_byte;

always_ff @(posedge aclk) begin
    if (reset) begin
        tx_data_reg <= '0;
        tx_keep_reg <= '0;
        tx_count <= '0;
        tx_word_valid <= 1'b0;
        tx_word_last <= 1'b0;
        tx_idle_ctr <= '0;
    end else begin
        if (tx_word_valid && axis_out.tready) begin
            tx_word_valid <= 1'b0;
            tx_word_last <= 1'b0;
            tx_data_reg <= '0;
            tx_keep_reg <= '0;
            tx_count <= '0;
            tx_idle_ctr <= '0;
        end else begin
            if (helios_output_valid && helios_output_ready) begin
                tx_data_reg[tx_count*8 +: 8] <= helios_output_data;
                tx_keep_reg[tx_count] <= 1'b1;
                tx_count <= tx_count + 1'b1;
                tx_idle_ctr <= '0;

                if (tx_count == AXIS_BYTES-1) begin
                    tx_word_valid <= 1'b1;
                    tx_word_last <= 1'b0;
                end
            end else if (tx_count != 0 && !tx_word_valid) begin
                if (tx_idle_ctr == TX_FLUSH_IDLE_CYCLES-1) begin
                    tx_word_valid <= 1'b1;
                    tx_word_last <= 1'b1;
                end else begin
                    tx_idle_ctr <= tx_idle_ctr + 1'b1;
                end
            end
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
