`timescale 1ns / 1ps

`include "helios/helios_config.svh"

import qshell_pkg::*;

module helios_qshell_service #(
    parameter int DATA_W = 512,
    parameter int KEEP_W = DATA_W / 8,
    parameter int GRID_WIDTH_X = `HELIOS_GRID_WIDTH_X,
    parameter int GRID_WIDTH_Z = `HELIOS_GRID_WIDTH_Z,
    parameter int GRID_WIDTH_U = `HELIOS_GRID_WIDTH_U,
    parameter int MAX_WEIGHT   = 2,
    parameter int HEADER_BYTES  = QSHELL_PAYLOAD_LSB / 8,
    parameter int TX_FLUSH_IDLE_CYCLES = 32
) (
    input  logic              aclk,
    input  logic              aresetn,

    input  logic [DATA_W-1:0] s_tdata,
    input  logic [KEEP_W-1:0] s_tkeep,
    input  logic              s_tlast,
    input  logic              s_tvalid,
    output logic              s_tready,

    output logic [DATA_W-1:0] m_tdata,
    output logic [KEEP_W-1:0] m_tkeep,
    output logic              m_tlast,
    output logic              m_tvalid,
    input  logic              m_tready
);

    localparam int BYTE_IDX_W = $clog2(KEEP_W + 1);

    logic reset;
    always_ff @(posedge aclk) begin
        reset <= ~aresetn;
    end

    logic [DATA_W-1:0] request_header;
    logic header_valid;

    logic [DATA_W-1:0] rx_shift;
    logic [KEEP_W-1:0] rx_keep;
    logic [BYTE_IDX_W-1:0] rx_idx;
    logic rx_active;

    wire rx_have_payload_byte = rx_active && (rx_idx >= HEADER_BYTES[BYTE_IDX_W-1:0]) && rx_keep[rx_idx];
    wire [7:0] rx_curr_byte = rx_shift[rx_idx*8 +: 8];

    logic helios_input_ready;
    wire rx_lane_accepted = rx_active && (!rx_have_payload_byte || helios_input_ready);
    wire rx_lane_last = (rx_idx == KEEP_W - 1);

    assign s_tready = !rx_active || (rx_lane_accepted && rx_lane_last);

    always_ff @(posedge aclk) begin
        if (reset) begin
            request_header <= '0;
            header_valid <= 1'b0;
            rx_shift <= '0;
            rx_keep <= '0;
            rx_idx <= '0;
            rx_active <= 1'b0;
        end else begin
            if (!rx_active && s_tvalid && s_tready) begin
                request_header <= s_tdata;
                header_valid <= 1'b1;
                rx_shift <= s_tdata;
                rx_keep <= s_tkeep;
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

    logic [7:0] helios_input_data;
    logic helios_input_valid;
    logic [7:0] helios_output_data;
    logic helios_output_valid;
    logic helios_output_ready;
    logic [2:0] unused_helios_dbg_stage;

    assign helios_input_valid = rx_have_payload_byte;
    assign helios_input_data = rx_curr_byte;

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
        .debug_global_stage(unused_helios_dbg_stage)
    );

    logic [DATA_W-1:0] tx_data_reg;
    logic [KEEP_W-1:0] tx_keep_reg;
    logic [BYTE_IDX_W-1:0] tx_count;
    logic tx_word_valid;
    logic [$clog2(TX_FLUSH_IDLE_CYCLES+1)-1:0] tx_idle_ctr;

    wire tx_can_take_byte = header_valid && !tx_word_valid && (tx_count < KEEP_W);
    assign helios_output_ready = tx_can_take_byte;

    always_ff @(posedge aclk) begin
        if (reset) begin
            tx_data_reg <= '0;
            tx_keep_reg <= '0;
            tx_count <= HEADER_BYTES[BYTE_IDX_W-1:0];
            tx_word_valid <= 1'b0;
            tx_idle_ctr <= '0;
        end else begin
            if (tx_word_valid && m_tready) begin
                tx_word_valid <= 1'b0;
                tx_data_reg <= '0;
                tx_keep_reg <= '0;
                tx_count <= HEADER_BYTES[BYTE_IDX_W-1:0];
                tx_idle_ctr <= '0;
            end else begin
                if (header_valid && tx_count == HEADER_BYTES[BYTE_IDX_W-1:0] && tx_keep_reg == '0) begin
                    tx_data_reg <= request_header;
                    tx_data_reg[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] <=
                        request_header[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] | QSHELL_FLAG_CORRECTION;
                    tx_data_reg[QSHELL_ABI_LSB +: QSHELL_ABI_W] <= QSHELL_ABI_VERSION[QSHELL_ABI_W-1:0];
                    tx_keep_reg[HEADER_BYTES-1:0] <= '1;
                end

                if (helios_output_valid && helios_output_ready) begin
                    tx_data_reg[tx_count*8 +: 8] <= helios_output_data;
                    tx_keep_reg[tx_count] <= 1'b1;
                    tx_count <= tx_count + 1'b1;
                    tx_idle_ctr <= '0;
                    if (tx_count == KEEP_W - 1) begin
                        tx_word_valid <= 1'b1;
                    end
                end else if (tx_count != HEADER_BYTES[BYTE_IDX_W-1:0] && !tx_word_valid) begin
                    if (tx_idle_ctr == TX_FLUSH_IDLE_CYCLES-1) begin
                        tx_word_valid <= 1'b1;
                    end else begin
                        tx_idle_ctr <= tx_idle_ctr + 1'b1;
                    end
                end
            end
        end
    end

    assign m_tdata = tx_data_reg;
    assign m_tkeep = tx_keep_reg;
    assign m_tlast = tx_word_valid;
    assign m_tvalid = tx_word_valid;
endmodule
