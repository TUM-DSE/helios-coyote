`timescale 1ns / 1ps

import lynxTypes::*;
import coyote_peer_pkg::*;

// Device-free decode over the Coyote peer link with Helios as the decoder:
//
//   partner -> Aurora transport -> link model -> Aurora transport ->
//   QShell peer ingress -> dispatcher -> Helios (QSH2 adapter + native core)
//   -> correction router -> QShell peer egress -> transport -> partner
//
// The partner sends the syndrome payloads of +REQUESTS (one hex line per
// shot) as QSH2 records of +CONTEXTS admitted contexts, shot i on context
// i % CONTEXTS in round i / CONTEXTS, with at most +WINDOW records per context
// outstanding. Every correction must return over the link with its context,
// round, schema and endpoints; its payload is written to +RESPONSES as
// "<shot> <hex>" in shot order for comparison with the native reference.
module helios_qshell_peer_tb;
    `include "qshell_abi_generated.svh"

    localparam logic [31:0] PEER_ENDPOINT = 32'h8000_0001;
    localparam logic [31:0] DECODER_ENDPOINT = 32'h0000_0040;
    localparam logic [31:0] SYNDROME_SCHEMA = 32'h0001_0001;
    localparam logic [31:0] CORRECTION_SCHEMA = 32'h0001_0002;
    localparam logic [31:0] CAPABILITY_BASE = 32'h0000_00c0;
    localparam logic [31:0] CONTEXT_BASE = 32'h0000_0010;
    localparam int MAX_CONTEXTS = 4;

    int contexts = 4;
    int window = 2;
    int shots = 0;
    string requests_path, responses_path;

    logic aclk = 1'b0;
    logic init_clk = 1'b0;
    logic uclk_a = 1'b0, uclk_b = 1'b0;
    always #2.0 aclk = !aclk;
    always #5.0 init_clk = !init_clk;
    always #1.2412 uclk_a = !uclk_a;
    always #1.2413 uclk_b = !uclk_b;
    logic aresetn = 1'b0;
    logic sys_reset = 1'b1;

    // ------------------------------------------------------------------
    // Link: transport A (partner) <-> transport B (QShell)
    // ------------------------------------------------------------------
    logic a_pma, a_rpb, b_pma, b_rpb;
    logic [255:0] a_tx_d, a_rx_d, b_tx_d, b_rx_d;
    logic [31:0]  a_tx_k, a_rx_k, b_tx_k, b_rx_k;
    logic a_tx_l, a_tx_v, a_tx_r, a_rx_l, a_rx_v;
    logic b_tx_l, b_tx_v, b_tx_r, b_rx_l, b_rx_v;
    logic [15:0] a_nfc_d, b_nfc_d;
    logic a_nfc_v, a_nfc_r, b_nfc_v, b_nfc_r;
    logic a_ch, b_ch, a_he, b_he, a_se, b_se, a_cv, a_cp, b_cv, b_cp;

    peer_aurora_link_model #(.WIRE_NS(60.0), .LINK_UP_NS(300.0), .CRC_LATENCY(2), .CC_INTERVAL(997))
    inst_link (
        .a_user_clk(uclk_a), .a_pma_init(a_pma), .a_reset_pb(a_rpb),
        .a_tx_tdata(a_tx_d), .a_tx_tkeep(a_tx_k), .a_tx_tlast(a_tx_l), .a_tx_tvalid(a_tx_v), .a_tx_tready(a_tx_r),
        .a_rx_tdata(a_rx_d), .a_rx_tkeep(a_rx_k), .a_rx_tlast(a_rx_l), .a_rx_tvalid(a_rx_v),
        .a_nfc_tdata(a_nfc_d), .a_nfc_tvalid(a_nfc_v), .a_nfc_tready(a_nfc_r),
        .a_channel_up(a_ch), .a_hard_err(a_he), .a_soft_err(a_se), .a_crc_valid(a_cv), .a_crc_pass(a_cp),
        .b_user_clk(uclk_b), .b_pma_init(b_pma), .b_reset_pb(b_rpb),
        .b_tx_tdata(b_tx_d), .b_tx_tkeep(b_tx_k), .b_tx_tlast(b_tx_l), .b_tx_tvalid(b_tx_v), .b_tx_tready(b_tx_r),
        .b_rx_tdata(b_rx_d), .b_rx_tkeep(b_rx_k), .b_rx_tlast(b_rx_l), .b_rx_tvalid(b_rx_v),
        .b_nfc_tdata(b_nfc_d), .b_nfc_tvalid(b_nfc_v), .b_nfc_tready(b_nfc_r),
        .b_channel_up(b_ch), .b_hard_err(b_he), .b_soft_err(b_se), .b_crc_valid(b_cv), .b_crc_pass(b_cp),
        .cable_cut(1'b0), .corrupt_a_to_b(1'b0), .corrupt_b_to_a(1'b0),
        .hard_err_a(1'b0), .soft_err_b(1'b0)
    );

    logic [511:0] a_s_d, a_m_d, b_s_d, b_m_d;
    logic [63:0] a_s_k, a_m_k, b_s_k, b_m_k;
    logic a_s_l, a_s_v, a_s_r, a_m_l, a_m_v, a_m_r;
    logic b_s_l, b_s_v, b_s_r, b_m_l, b_m_v, b_m_r;
    peer_link_status_t st_a;
    peer_link_status_t [0:0] st_b;
    peer_link_control_t [0:0] ctl_b;

    `define PEER_TRANSPORT(side, ctl_s, st_s) \
    peer_aurora_transport #( \
        .RX_FIFO_DEPTH(128), .RX_PAUSE_THRESHOLD(64), .TX_FIFO_DEPTH(64), \
        .COMMIT_DEPTH(256), .MAX_FRAME_BEATS(80), \
        .INIT_PMA_CYCLES(20), .INIT_RESET_CYCLES(40), .RETRAIN_HOLD_CYCLES(64), \
        .OPERATIONAL_DELAY(64), .NFC_REFRESH_CYCLES(16), .VERDICT_DELAY(5) \
    ) inst_transport_``side ( \
        .init_clk(init_clk), .sys_reset(sys_reset), \
        .core_pma_init(side``_pma), .core_reset_pb(side``_rpb), .core_phy_ready(1'b1), \
        .user_clk(uclk_``side), \
        .core_tx_tdata(side``_tx_d), .core_tx_tkeep(side``_tx_k), .core_tx_tlast(side``_tx_l), \
        .core_tx_tvalid(side``_tx_v), .core_tx_tready(side``_tx_r), \
        .core_rx_tdata(side``_rx_d), .core_rx_tkeep(side``_rx_k), .core_rx_tlast(side``_rx_l), \
        .core_rx_tvalid(side``_rx_v), \
        .core_nfc_tdata(side``_nfc_d), .core_nfc_tvalid(side``_nfc_v), .core_nfc_tready(side``_nfc_r), \
        .core_channel_up(side``_ch), .core_lane_up({4{side``_ch}}), .core_hard_err(side``_he), \
        .core_soft_err(side``_se), .core_crc_valid(side``_cv), .core_crc_pass(side``_cp), \
        .aclk(aclk), .aresetn(aresetn), \
        .s_send_tdata(side``_s_d), .s_send_tkeep(side``_s_k), .s_send_tlast(side``_s_l), \
        .s_send_tvalid(side``_s_v), .s_send_tready(side``_s_r), \
        .m_recv_tdata(side``_m_d), .m_recv_tkeep(side``_m_k), .m_recv_tlast(side``_m_l), \
        .m_recv_tvalid(side``_m_v), .m_recv_tready(side``_m_r), \
        .status(st_s), .control(ctl_s) \
    );

    `PEER_TRANSPORT(a, '0, st_a)
    `PEER_TRANSPORT(b, ctl_b[0], st_b[0])

    // ------------------------------------------------------------------
    // QShell peer service with Helios in slot 0
    // ------------------------------------------------------------------
    AXI4L control(aclk, aresetn);
    AXI4S host_in_shell[1](aclk, aresetn);
    AXI4S host_in_user[1](aclk, aresetn);
    AXI4S host_out_user[1](aclk, aresetn);
    AXI4S host_out_shell[1](aclk, aresetn);
    AXI4S peer_recv[1](aclk, aresetn);
    AXI4S peer_send[1](aclk, aresetn);
    logic [0:0] slot_decoupled = 1'b0;

    qshell_peer_dynamic_service #(.PEER_ENDPOINT_ID(PEER_ENDPOINT)) dut (
        .s_axi_ctrl(control),
        .s_axis_host_in(host_in_shell),
        .m_axis_host_in(host_in_user),
        .s_axis_host_out(host_out_user),
        .m_axis_host_out(host_out_shell),
        .s_slot_decoupled(slot_decoupled),
        .s_axis_peer_recv(peer_recv),
        .m_axis_peer_send(peer_send),
        .peer_status(st_b),
        .peer_control(ctl_b),
        .aclk(aclk),
        .aresetn(aresetn)
    );

    assign peer_recv[0].tdata = b_m_d;
    assign peer_recv[0].tkeep = b_m_k;
    assign peer_recv[0].tlast = b_m_l;
    assign peer_recv[0].tvalid = b_m_v;
    assign b_m_r = peer_recv[0].tready;
    assign b_s_d = peer_send[0].tdata;
    assign b_s_k = peer_send[0].tkeep;
    assign b_s_l = peer_send[0].tlast;
    assign b_s_v = peer_send[0].tvalid;
    assign peer_send[0].tready = b_s_r;

    // No host traffic in this test.
    assign host_in_shell[0].tdata = '0;
    assign host_in_shell[0].tkeep = '0;
    assign host_in_shell[0].tlast = 1'b0;
    assign host_in_shell[0].tvalid = 1'b0;
    assign host_out_shell[0].tready = 1'b1;

    // The application sees the gateway stream as Coyote's AXI4SR host
    // stream (vfpga_top.svh: axis_host_recv[0] / axis_host_send[0]).
    AXI4SR helios_in(aclk, aresetn);
    AXI4SR helios_out(aclk, aresetn);
    assign helios_in.tdata = host_in_user[0].tdata;
    assign helios_in.tkeep = host_in_user[0].tkeep;
    assign helios_in.tlast = host_in_user[0].tlast;
    assign helios_in.tvalid = host_in_user[0].tvalid;
    assign helios_in.tid = '0;
    assign host_in_user[0].tready = helios_in.tready;
    assign host_out_user[0].tdata = helios_out.tdata;
    assign host_out_user[0].tkeep = helios_out.tkeep;
    assign host_out_user[0].tlast = helios_out.tlast;
    assign host_out_user[0].tvalid = helios_out.tvalid;
    assign helios_out.tready = host_out_user[0].tready;

    logic dbg_rx_v, dbg_rx_r, dbg_tx_v, dbg_tx_r;
    logic [7:0] dbg_rx, dbg_tx;
    logic [2:0] dbg_stage;
    helios_qshell_wrapper inst_helios (
        .axis_in(helios_in),
        .axis_out(helios_out),
        .aclk(aclk),
        .aresetn(aresetn),
        .dbg_rx_byte_valid(dbg_rx_v),
        .dbg_rx_byte_ready(dbg_rx_r),
        .dbg_tx_byte_valid(dbg_tx_v),
        .dbg_tx_byte_ready(dbg_tx_r),
        .dbg_rx_byte(dbg_rx),
        .dbg_tx_byte(dbg_tx),
        .dbg_stage(dbg_stage)
    );

    // ------------------------------------------------------------------
    // Records
    // ------------------------------------------------------------------
    typedef struct {
        logic [7:0] bytes[$];
    } frame_t;

    function automatic int hex_digit(input byte c);
        if (c >= "0" && c <= "9") return c - "0";
        if (c >= "a" && c <= "f") return c - "a" + 10;
        if (c >= "A" && c <= "F") return c - "A" + 10;
        return -1;
    endfunction

    function automatic frame_t make_syndrome(input int ctx, input int unsigned round_id,
                                             input string payload_hex);
        frame_t f;
        logic [383:0] h;
        int payload_bytes;
        payload_bytes = payload_hex.len() / 2;
        h = '0;
        h[QSHELL_MAGIC_LSB +: 32] = QSHELL_MAGIC;
        h[QSHELL_ABI_VERSION_LSB +: 8] = QSHELL_ABI_VERSION[7:0];
        h[QSHELL_RECORD_CLASS_LSB +: 8] = QSHELL_CLASS_SYNDROME;
        h[QSHELL_FLAGS_LSB +: 16] = QSHELL_FLAG_END_OF_ROUND;
        h[QSHELL_HEADER_BYTES_LSB +: 16] = QSHELL_HEADER_BYTES[15:0];
        h[QSHELL_PAYLOAD_BYTES_LSB +: 32] = payload_bytes;
        h[QSHELL_CONTEXT_ID_LSB +: 32] = CONTEXT_BASE + ctx;
        h[QSHELL_ROUND_ID_LSB +: 32] = round_id;
        h[QSHELL_SCHEMA_ID_LSB +: 32] = SYNDROME_SCHEMA;
        h[QSHELL_SOURCE_ENDPOINT_ID_LSB +: 32] = PEER_ENDPOINT;
        h[QSHELL_ROUTE_CAPABILITY_ID_LSB +: 32] = CAPABILITY_BASE + ctx;
        for (int i = 0; i < 48; i++) f.bytes.push_back(h[8*i +: 8]);
        for (int i = 0; i < payload_bytes; i++)
            f.bytes.push_back(8'(hex_digit(payload_hex[2*i]) * 16 + hex_digit(payload_hex[2*i + 1])));
        return f;
    endfunction

    function automatic logic [31:0] field32(ref logic [7:0] b[$], input int lsb);
        return {b[lsb/8 + 3], b[lsb/8 + 2], b[lsb/8 + 1], b[lsb/8]};
    endfunction

    // ------------------------------------------------------------------
    // Partner driver (transport A send)
    // ------------------------------------------------------------------
    frame_t partner_queue[$];
    frame_t partner_frame;
    int partner_offset = 0;
    logic partner_busy = 1'b0;
    always @(posedge aclk) begin
        if (partner_busy && a_s_v && a_s_r) begin
            if (a_s_l) partner_busy <= 1'b0;
            else partner_offset <= partner_offset + 64;
        end else if (!partner_busy && partner_queue.size() != 0) begin
            partner_frame <= partner_queue.pop_front();
            partner_offset <= 0;
            partner_busy <= 1'b1;
        end
    end
    always_comb begin
        a_s_d = '0; a_s_k = '0;
        for (int i = 0; i < 64; i++)
            if (partner_busy && partner_offset + i < partner_frame.bytes.size()) begin
                a_s_d[8*i +: 8] = partner_frame.bytes[partner_offset + i];
                a_s_k[i] = 1'b1;
            end
        a_s_l = partner_offset + 64 >= partner_frame.bytes.size();
        a_s_v = partner_busy;
    end

    // ------------------------------------------------------------------
    // Partner receiver: corrections returned over the link
    // ------------------------------------------------------------------
    int sent[MAX_CONTEXTS];
    int unsigned next_round_rx[MAX_CONTEXTS];
    string responses[int];
    int errors = 0;
    int corrections = 0;
    frame_t partner_rx;
    logic [31:0] rx_rng = 32'h1357_9bdf;

    function automatic logic [31:0] lfsr(input logic [31:0] s);
        logic [31:0] x;
        x = s;
        x ^= x << 13; x ^= x >> 17; x ^= x << 5;
        return x;
    endfunction

    always @(posedge aclk) begin
        rx_rng <= lfsr(rx_rng);
        a_m_r <= rx_rng[1:0] != 2'b00;
        if (a_m_v && a_m_r) begin
            for (int i = 0; i < 64; i++)
                if (a_m_k[i]) partner_rx.bytes.push_back(a_m_d[8*i +: 8]);
            if (a_m_l) begin
                logic [31:0] ctx, dst, src, schema, round_id, payload_bytes;
                int index, shot;
                string hex;
                ctx = field32(partner_rx.bytes, QSHELL_CONTEXT_ID_LSB);
                dst = field32(partner_rx.bytes, QSHELL_DESTINATION_ENDPOINT_ID_LSB);
                src = field32(partner_rx.bytes, QSHELL_SOURCE_ENDPOINT_ID_LSB);
                schema = field32(partner_rx.bytes, QSHELL_SCHEMA_ID_LSB);
                round_id = field32(partner_rx.bytes, QSHELL_ROUND_ID_LSB);
                payload_bytes = field32(partner_rx.bytes, QSHELL_PAYLOAD_BYTES_LSB);
                index = int'(ctx - CONTEXT_BASE);
                if (index < 0 || index >= contexts) begin
                    $display("ERROR unexpected correction context %h", ctx);
                    errors++;
                end else begin
                    if (partner_rx.bytes[5] != QSHELL_CLASS_CORRECTION || dst != PEER_ENDPOINT ||
                        src != DECODER_ENDPOINT || schema != CORRECTION_SCHEMA ||
                        round_id != next_round_rx[index] ||
                        payload_bytes != partner_rx.bytes.size() - 48) begin
                        $display("ERROR correction header ctx=%h class=%h dst=%h src=%h schema=%h round=%0d/%0d bytes=%0d/%0d",
                                 ctx, partner_rx.bytes[5], dst, src, schema, round_id, next_round_rx[index],
                                 payload_bytes, partner_rx.bytes.size() - 48);
                        errors++;
                    end
                    shot = int'(round_id) * contexts + index;
                    hex = "";
                    for (int i = 48; i < partner_rx.bytes.size(); i++)
                        hex = {hex, $sformatf("%02x", partner_rx.bytes[i])};
                    if (responses.exists(shot)) begin
                        $display("ERROR duplicate correction for shot %0d", shot);
                        errors++;
                    end
                    responses[shot] = hex;
                    next_round_rx[index] <= next_round_rx[index] + 1;
                    corrections++;
                end
                partner_rx.bytes.delete();
            end
        end
    end

    // ------------------------------------------------------------------
    // Control
    // ------------------------------------------------------------------
    logic [511:0] command;
    logic [63:0] value;

    task automatic write64(input logic [63:0] address, input logic [63:0] data);
        logic aw_done, w_done;
        @(negedge aclk);
        control.awaddr = address;
        control.awprot = 3'b000;
        control.awvalid = 1'b1;
        control.wdata = data;
        control.wstrb = 8'hff;
        control.wvalid = 1'b1;
        aw_done = 1'b0;
        w_done = 1'b0;
        while (!(aw_done && w_done)) begin
            @(posedge aclk);
            if (control.awvalid && control.awready) aw_done = 1'b1;
            if (control.wvalid && control.wready) w_done = 1'b1;
            @(negedge aclk);
            if (aw_done) control.awvalid = 1'b0;
            if (w_done) control.wvalid = 1'b0;
        end
        control.bready = 1'b1;
        while (!control.bvalid) @(negedge aclk);
        if (control.bresp != 2'b00)
            $fatal(1, "write failed at %h", address);
        @(posedge aclk);
        @(negedge aclk);
        control.bready = 1'b0;
    endtask

    task automatic read64(input logic [63:0] address, output logic [63:0] data);
        @(negedge aclk);
        control.araddr = address;
        control.arprot = 3'b000;
        control.arvalid = 1'b1;
        while (!control.arready) @(negedge aclk);
        @(posedge aclk);
        @(negedge aclk);
        control.arvalid = 1'b0;
        control.rready = 1'b1;
        while (!control.rvalid) @(negedge aclk);
        if (control.rresp != 2'b00)
            $fatal(1, "read failed at %h", address);
        data = control.rdata;
        @(posedge aclk);
        @(negedge aclk);
        control.rready = 1'b0;
    endtask

    task automatic initialize_command(input logic [15:0] opcode, input logic [31:0] request_id,
                                      input logic [15:0] body_bytes);
        command = '0;
        command[QSHELL_CONTROL_HEADER_OPCODE_LSB +: 16] = opcode;
        command[QSHELL_CONTROL_HEADER_REQUEST_ID_LSB +: 32] = request_id;
        command[QSHELL_CONTROL_HEADER_BODY_VERSION_LSB +: 16] = 16'd1;
        command[QSHELL_CONTROL_HEADER_BODY_BYTES_LSB +: 16] = body_bytes;
    endtask

    task automatic submit(input logic [15:0] bytes, input logic [31:0] request_id,
                          input logic [15:0] expected_result);
        for (int word = 0; word < 8; word++)
            write64(64'h100 + word * 8, command[word * 64 +: 64]);
        write64(64'h018, 64'h8000_0000_0000_0000 | bytes);
        do read64(64'h010, value); while (!value[2]);
        read64(64'h028, value);
        if (value[15:0] != expected_result || value[63:32] != request_id)
            $fatal(1, "command response mismatch: %h", value);
        write64(64'h020, 64'h8000_0000_0000_0000 | request_id);
    endtask

    int unsigned request_id = 32'h100;

    task automatic set_service_state(input logic [31:0] endpoint, input logic available);
        request_id++;
        initialize_command(16'd16, request_id, QSHELL_SET_SERVICE_STATE_BYTES);
        command[128 +: 32] = endpoint;
        command[160 +: 8] = {7'd0, available};
        command[168 +: 8] = 8'd0;
        submit(16 + QSHELL_SET_SERVICE_STATE_BYTES, request_id, 16'd0);
    endtask

    // The host's peer-admit: bounded shared scheduling on the decoder.
    task automatic set_scheduler(input logic [31:0] endpoint);
        request_id++;
        initialize_command(16'd18, request_id, QSHELL_SERVICE_SCHEDULER_POLICY_BYTES);
        command[128 + QSHELL_SERVICE_SCHEDULER_POLICY_ENDPOINT_ID_LSB +: 32] = endpoint;
        command[128 + QSHELL_SERVICE_SCHEDULER_POLICY_MODE_LSB +: 8] = QSHELL_SCHEDULER_MODE_BOUNDED;
        command[128 + QSHELL_SERVICE_SCHEDULER_POLICY_MAX_STREAMS_LSB +: 32] = contexts + 1;
        command[128 + QSHELL_SERVICE_SCHEDULER_POLICY_MAX_RECORDS_PER_STREAM_LSB +: 32] = window;
        command[128 + QSHELL_SERVICE_SCHEDULER_POLICY_MAX_RECORD_BEATS_LSB +: 32] = 65;
        command[128 + QSHELL_SERVICE_SCHEDULER_POLICY_SERVICE_INTERVAL_CYCLES_LSB +: 32] = 1;
        submit(16 + QSHELL_SERVICE_SCHEDULER_POLICY_BYTES, request_id, 16'd0);
    endtask

    task automatic install_route(input int ctx);
        request_id++;
        initialize_command(16'd1, request_id, QSHELL_INSTALL_ROUTE_BYTES);
        command[128 + QSHELL_INSTALL_ROUTE_CAPABILITY_ID_LSB +: 32] = CAPABILITY_BASE + ctx;
        command[128 + QSHELL_INSTALL_ROUTE_CONTEXT_ID_LSB +: 32] = CONTEXT_BASE + ctx;
        command[128 + QSHELL_INSTALL_ROUTE_SOURCE_ENDPOINT_ID_LSB +: 32] = PEER_ENDPOINT;
        command[128 + QSHELL_INSTALL_ROUTE_DECODER_ENDPOINT_ID_LSB +: 32] = DECODER_ENDPOINT;
        command[128 + QSHELL_INSTALL_ROUTE_CORRECTION_ENDPOINT_ID_LSB +: 32] = PEER_ENDPOINT;
        command[128 + QSHELL_INSTALL_ROUTE_SYNDROME_SCHEMA_ID_LSB +: 32] = SYNDROME_SCHEMA;
        command[128 + QSHELL_INSTALL_ROUTE_CORRECTION_SCHEMA_ID_LSB +: 32] = CORRECTION_SCHEMA;
        command[128 + QSHELL_INSTALL_ROUTE_INITIAL_ROUND_ID_LSB +: 32] = 32'd0;
        command[128 + QSHELL_INSTALL_ROUTE_INITIAL_ROUTE_VERSION_LSB +: 32] = 32'd7;
        command[128 + QSHELL_INSTALL_ROUTE_OUTPUT_WINDOW_ROUNDS_LSB +: 32] = 32'd2;
        command[128 + QSHELL_INSTALL_ROUTE_QUEUE_LIMIT_RECORDS_LSB +: 32] = window;
        submit(16 + QSHELL_INSTALL_ROUTE_BYTES, request_id, 16'd0);
    endtask

    localparam logic [63:0] PEER_REGS = 64'h800;

    task automatic peer_ingress_enable(input logic enable);
        logic [63:0] readback;
        write64(PEER_REGS + 64'h080, {55'd0, enable, 8'd0});
        read64(PEER_REGS + 64'h080, readback);
        if (readback != {55'd0, enable, 8'd0})
            $fatal(1, "peer control readback %h after writing ingress %0d", readback, enable);
    endtask

    task automatic wait_link();
        int t;
        t = 0;
        while (!(st_a.link_up && st_b[0].link_up)) begin
            @(posedge aclk);
            t++;
            if (t > 400000) $fatal(1, "timeout waiting for the link");
        end
    endtask

    // ------------------------------------------------------------------
    // Test
    // ------------------------------------------------------------------
    string payloads[$];

    initial begin
        int fd, out_fd, t;
        string line;
        control.araddr = '0; control.arprot = '0; control.arqos = '0; control.arregion = '0;
        control.arvalid = 1'b0; control.awaddr = '0; control.awprot = '0; control.awqos = '0;
        control.awregion = '0; control.awvalid = 1'b0; control.bready = 1'b0; control.rready = 1'b0;
        control.wdata = '0; control.wstrb = '0; control.wvalid = 1'b0;

        if (!$value$plusargs("REQUESTS=%s", requests_path)) $fatal(1, "+REQUESTS=<file> is required");
        if (!$value$plusargs("RESPONSES=%s", responses_path)) $fatal(1, "+RESPONSES=<file> is required");
        void'($value$plusargs("SHOTS=%d", shots));
        void'($value$plusargs("CONTEXTS=%d", contexts));
        void'($value$plusargs("WINDOW=%d", window));
        if (contexts < 1 || contexts > MAX_CONTEXTS || window < 1)
            $fatal(1, "invalid geometry contexts=%0d window=%0d", contexts, window);
        fd = $fopen(requests_path, "r");
        if (fd == 0) $fatal(1, "cannot open %s", requests_path);
        while (!$feof(fd) && (shots == 0 || payloads.size() < shots)) begin
            if ($fscanf(fd, "%s", line) == 1 && line.len() > 0) payloads.push_back(line);
        end
        $fclose(fd);
        shots = payloads.size();
        for (int c = 0; c < MAX_CONTEXTS; c++) begin
            sent[c] = 0;
            next_round_rx[c] = 0;
        end

        repeat (20) @(posedge init_clk);
        sys_reset = 1'b0;
        @(negedge aclk);
        aresetn = 1'b1;
        wait_link();
        read64(PEER_REGS, value);
        if (value[31:0] != PEER_ENDPOINT || value[47:32] != 16'(PEER_INTERFACE_VERSION))
            $fatal(1, "peer identity register %h", value);

        set_service_state(DECODER_ENDPOINT, 1'b0);
        set_scheduler(DECODER_ENDPOINT);
        set_service_state(DECODER_ENDPOINT, 1'b1);
        for (int c = 0; c < contexts; c++) install_route(c);
        peer_ingress_enable(1'b1);
        $display("PHASE admitted contexts=%0d window=%0d shots=%0d", contexts, window, shots);

        for (int shot = 0; shot < shots; shot++) begin
            int ctx;
            ctx = shot % contexts;
            t = 0;
            while (sent[ctx] - int'(next_round_rx[ctx]) >= window) begin
                @(posedge aclk);
                t++;
                if (t > 2000000)
                    $fatal(1, "window of context %0d did not open (shot %0d, corrections %0d)", ctx, shot,
                           corrections);
            end
            @(negedge aclk);
            sent[ctx] = sent[ctx] + 1;
            partner_queue.push_back(make_syndrome(ctx, shot / contexts, payloads[shot]));
        end
        t = 0;
        while (corrections < shots) begin
            @(posedge aclk);
            t++;
            if (t > 4000000) $fatal(1, "timeout: corrections %0d/%0d", corrections, shots);
        end
        repeat (2000) @(posedge aclk);

        out_fd = $fopen(responses_path, "w");
        for (int shot = 0; shot < shots; shot++) begin
            if (!responses.exists(shot)) begin
                $display("ERROR shot %0d has no correction", shot);
                errors++;
            end else
                $fdisplay(out_fd, "%0d %s", shot, responses[shot]);
        end
        $fclose(out_fd);
        $display("SUMMARY shots=%0d corrections=%0d ingress_records=%0d egress_records=%0d link_faults=%h",
                 shots, corrections, dut.ingress_records, dut.egress_records, st_b[0].fault);
        if (errors != 0 || st_b[0].fault != 0)
            $fatal(1, "helios_qshell_peer_tb FAILED with %0d errors", errors);
        $display("PASS helios_qshell_peer_tb");
        $finish;
    end
endmodule
