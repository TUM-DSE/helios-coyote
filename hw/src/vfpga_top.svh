/**
 * This file is part of the Coyote <https://github.com/fpgasystems/Coyote>
 *
 * MIT Licence
 * Copyright (c) 2025, Systems Group, ETH Zurich
 * All rights reserved.
 */

import lynxTypes::*;

logic dbg_rx_byte_valid;
logic dbg_rx_byte_ready;
logic dbg_tx_byte_valid;
logic dbg_tx_byte_ready;
logic [7:0] dbg_rx_byte;
logic [7:0] dbg_tx_byte;
logic [2:0] dbg_stage;

// Host stream path -> Helios -> host stream
helios_coyote_wrapper inst_helios_host_link (
    .axis_in(axis_host_recv[0]),
    .axis_out(axis_host_send[0]),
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

// Card stream path disabled for this migration milestone. Guard this block so
// the same user top also compiles when EN_MEM=0 and Coyote omits axis_card_*.
`ifdef EN_MEM
always_comb begin
    axis_card_send[0].tdata  = '0;
    axis_card_send[0].tkeep  = '0;
    axis_card_send[0].tlast  = 1'b0;
    axis_card_send[0].tvalid = 1'b0;
    axis_card_send[0].tid    = '0;
    axis_card_recv[0].tready = 1'b1;
end
`endif

// Tie-off unused signals to avoid synthesis problems
always_comb notify.tie_off_m();
always_comb sq_rd.tie_off_m();
always_comb sq_wr.tie_off_m();
always_comb cq_rd.tie_off_s();
always_comb cq_wr.tie_off_s();
always_comb axi_ctrl.tie_off_s();

// Integrated Logic Analyzer (ILA) for bring-up/debug
ila_perf_host inst_ila_perf_host (
    .clk(aclk),
    .probe0(axis_host_recv[0].tvalid),
    .probe1(axis_host_recv[0].tready),
    .probe2(axis_host_send[0].tvalid),
    .probe3(axis_host_send[0].tready),
    .probe4(dbg_rx_byte_valid),
    .probe5(dbg_rx_byte_ready),
    .probe6(dbg_tx_byte_valid),
    .probe7({
        489'd0,
        dbg_stage,
        dbg_tx_byte,
        dbg_rx_byte,
        dbg_tx_byte_ready,
        dbg_rx_byte_valid,
        dbg_rx_byte_ready,
        dbg_tx_byte_valid
    })
);
