// QShell-connected Helios d3 vFPGA application.
// QShell remains resident in Coyote's dynamic layer; this application contains
// only the Helios decoder wrapper and kernel.

import lynxTypes::*;

logic dbg_rx_byte_valid;
logic dbg_rx_byte_ready;
logic dbg_tx_byte_valid;
logic dbg_tx_byte_ready;
logic [7:0] dbg_rx_byte;
logic [7:0] dbg_tx_byte;
logic [2:0] dbg_stage;

helios_qshell_wrapper inst_helios_qshell_link (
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

always_comb notify.tie_off_m();
always_comb sq_rd.tie_off_m();
always_comb sq_wr.tie_off_m();
always_comb cq_rd.tie_off_s();
always_comb cq_wr.tie_off_s();
always_comb axi_ctrl.tie_off_s();

`ifdef EN_MEM
for (genvar card = 0; card < N_CARD_AXI; card++) begin : gen_tie_off_card
    always_comb begin
        axis_card_send[card].tie_off_m();
        axis_card_recv[card].tready = 1'b1;
    end
end
`endif

`ifdef EN_RDMA
always_comb rq_rd.tie_off_s();
for (genvar rdma = 0; rdma < N_RDMA_AXI; rdma++) begin : gen_tie_off_rdma
    always_comb begin
        axis_rreq_send[rdma].tie_off_m();
        axis_rreq_recv[rdma].tready = 1'b1;
        axis_rrsp_send[rdma].tie_off_m();
        axis_rrsp_recv[rdma].tready = 1'b1;
    end
end
`endif

`ifdef EN_NET
always_comb rq_wr.tie_off_s();
`endif

`ifdef EN_TCP
for (genvar tcp = 0; tcp < N_TCP_AXI; tcp++) begin : gen_tie_off_tcp
    always_comb begin
        axis_tcp_send[tcp].tie_off_m();
        axis_tcp_recv[tcp].tready = 1'b1;
    end
end
`endif

`ifdef EN_SNIFFER
always_comb begin
    axis_rx_sniffer.tready = 1'b1;
    axis_tx_sniffer.tready = 1'b1;
    filter_config.tie_off_m();
end
`endif
