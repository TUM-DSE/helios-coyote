`timescale 1ns / 1ps

package lynxTypes;
    parameter int AXI_DATA_BITS = 512;
    parameter int PID_BITS = 6;
endpackage

import lynxTypes::*;

interface AXI4SR #(
    parameter int AXI4S_DATA_BITS = AXI_DATA_BITS,
    parameter int AXI4S_ID_BITS = PID_BITS
) (input logic aclk, input logic aresetn);
    logic [AXI4S_DATA_BITS-1:0] tdata;
    logic [AXI4S_DATA_BITS/8-1:0] tkeep;
    logic [AXI4S_ID_BITS-1:0] tid;
    logic tlast, tready, tvalid;
    modport m(input tready, output tdata, tkeep, tid, tlast, tvalid);
    modport s(input tdata, tkeep, tid, tlast, tvalid, output tready);
endinterface

`include "helios_qshell_wrapper.sv"

module helios_qshell_native_d3_oracle_tb;
    `include "qshell_abi_generated.svh"
    `include "helios_schema.svh"

    localparam int INPUTS = 4096;
    localparam int REQUEST_BYTES = 5;
    localparam int RESPONSE_BYTES = 9;
    localparam int HEADER_BYTES = 48;
    localparam logic [63:0] REQUEST_KEEP = 64'h001f_ffff_ffff_ffff;

    logic aclk = 1'b0;
    logic aresetn = 1'b0;
    AXI4SR axis_in(.*);
    AXI4SR axis_out(.*);
    logic dbg_rx_byte_valid, dbg_rx_byte_ready;
    logic dbg_tx_byte_valid, dbg_tx_byte_ready;
    logic [7:0] dbg_rx_byte, dbg_tx_byte;
    logic [2:0] dbg_stage;
    integer output_fd;
    integer timeout_cycles;
    integer stall_cycles;
    integer total_stall_cycles;
    logic output_was_stalled;
    logic [511:0] stalled_data;
    logic [63:0] stalled_keep;
    logic [5:0] stalled_id;
    logic stalled_last;
    logic [511:0] request_record;
    logic [511:0] response_record;
    logic [511:0] reset_reference_record;
    integer input_index;
    integer response_count;
    integer input_limit;
    logic [5:0] response_tid;
    logic [63:0] response_keep;
    logic response_last;
    integer cycle_count = 0;
    integer request_accept_cycle;
    integer response_accept_cycle;
    integer b;
    string output_path;

    function automatic logic [63:0] keep_for_bytes(input integer byte_count);
        logic [63:0] keep;
        begin
            keep = '0;
            for (int lane = 0; lane < 64; lane++) keep[lane] = lane < byte_count;
            keep_for_bytes = keep;
        end
    endfunction

    always #5 aclk = ~aclk;

    always @(posedge aclk) begin
        cycle_count <= cycle_count + 1;
        if (!aresetn) begin
            output_was_stalled <= 1'b0;
        end else begin
            if (output_was_stalled) begin
                assert (axis_out.tvalid && axis_out.tdata == stalled_data &&
                    axis_out.tkeep == stalled_keep && axis_out.tid == stalled_id &&
                    axis_out.tlast == stalled_last)
                    else $fatal(1, "QSH2 output changed while backpressured");
            end
            output_was_stalled <= axis_out.tvalid && !axis_out.tready;
            if (axis_out.tvalid && !axis_out.tready) begin
                stalled_data <= axis_out.tdata;
                stalled_keep <= axis_out.tkeep;
                stalled_id <= axis_out.tid;
                stalled_last <= axis_out.tlast;
            end
        end
    end

    helios_qshell_wrapper #(
        .GRID_WIDTH_X(4), .GRID_WIDTH_Z(1), .GRID_WIDTH_U(3)
    ) dut (
        .axis_in(axis_in), .axis_out(axis_out), .aclk(aclk), .aresetn(aresetn),
        .dbg_rx_byte_valid(dbg_rx_byte_valid),
        .dbg_rx_byte_ready(dbg_rx_byte_ready),
        .dbg_tx_byte_valid(dbg_tx_byte_valid),
        .dbg_tx_byte_ready(dbg_tx_byte_ready),
        .dbg_rx_byte(dbg_rx_byte), .dbg_tx_byte(dbg_tx_byte), .dbg_stage(dbg_stage)
    );

    task automatic send_one(input integer syndrome, input bit retain_fixture);
        integer sent;
        integer waited;
        integer lane;
        begin
            request_record = '0;
            request_record[QSHELL_MAGIC_LSB +: QSHELL_MAGIC_W] = QSHELL_MAGIC;
            request_record[QSHELL_ABI_VERSION_LSB +: QSHELL_ABI_VERSION_W] = QSHELL_ABI_VERSION;
            request_record[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W] = QSHELL_CLASS_SYNDROME;
            request_record[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] = QSHELL_FLAG_END_OF_ROUND;
            request_record[QSHELL_HEADER_BYTES_LSB +: QSHELL_HEADER_BYTES_W] = QSHELL_HEADER_BYTES;
            request_record[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W] = REQUEST_BYTES;
            request_record[QSHELL_CONTEXT_ID_LSB +: QSHELL_CONTEXT_ID_W] = 32'hc07e0001;
            request_record[QSHELL_ROUND_ID_LSB +: QSHELL_ROUND_ID_W] = 0;
            request_record[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] = HELIOS_SCHEMA_PHENOM_SYNDROME;
            request_record[QSHELL_SOURCE_ENDPOINT_ID_LSB +: QSHELL_SOURCE_ENDPOINT_ID_W] = 32'h11110000 + syndrome;
            request_record[QSHELL_DESTINATION_ENDPOINT_ID_LSB +: QSHELL_DESTINATION_ENDPOINT_ID_W] = 32'h22220002;
            request_record[QSHELL_ROUTE_CAPABILITY_ID_LSB +: QSHELL_ROUTE_CAPABILITY_ID_W] = 32'h33330003;
            request_record[QSHELL_ROUTE_VERSION_LSB +: QSHELL_ROUTE_VERSION_W] = 32'h44440004;
            request_record[QSHELL_RECORD_SEQUENCE_LSB +: QSHELL_RECORD_SEQUENCE_W] = 0;
            request_record[HEADER_BYTES*8 +: 8] = 8'h01;
            request_record[(HEADER_BYTES+1)*8 +: 8] = 8'h02;
            request_record[(HEADER_BYTES+2)*8 +: 8] = {4'h0, syndrome[3:0]};
            request_record[(HEADER_BYTES+3)*8 +: 8] = {4'h0, syndrome[7:4]};
            request_record[(HEADER_BYTES+4)*8 +: 8] = {4'h0, syndrome[11:8]};

            @(negedge aclk);
            axis_in.tdata = request_record;
            axis_in.tkeep = REQUEST_KEEP; // exactly 48 + 5 occupied bytes
            axis_in.tid = syndrome[5:0];
            axis_in.tlast = 1'b1;
            axis_in.tvalid = 1'b1;
            sent = 0;
            while (!sent) begin
                @(posedge aclk);
                if (axis_in.tvalid && axis_in.tready) begin
                    sent = 1;
                    request_accept_cycle = cycle_count;
                end
            end
            @(negedge aclk);
            axis_in.tvalid = 1'b0;
            axis_in.tdata = '0;
            axis_in.tkeep = '0;
            response_record = '0;
            response_count = 0;
            waited = 0;
            stall_cycles = 0;
            axis_out.tready = 1'b0;
            while (response_count == 0) begin
                @(negedge aclk);
                waited++;
                if (waited > 20000) $fatal(1, "timeout syndrome=%0d stage=%0d", syndrome, dbg_stage);
                // Stall four actual clock edges after the response becomes valid.
                axis_out.tready = ((syndrome % 7) != 0) ||
                    (axis_out.tvalid && stall_cycles >= 4);
                if (axis_out.tvalid && !axis_out.tready) stall_cycles++;
                @(posedge aclk);
                if (axis_out.tvalid && axis_out.tready) begin
                    response_accept_cycle = cycle_count;
                    response_tid = axis_out.tid;
                    response_keep = axis_out.tkeep;
                    response_last = axis_out.tlast;
                    if (!axis_out.tlast || axis_out.tkeep != keep_for_bytes(HEADER_BYTES + RESPONSE_BYTES))
                        $fatal(1, "d3 response framing/keep mismatch");
                    for (lane = 0; lane < 64; lane++) begin
                        if (axis_out.tkeep[lane]) begin
                            response_record[response_count*8 +: 8] = axis_out.tdata[lane*8 +: 8];
                            response_count++;
                        end
                    end
                end
            end
            @(negedge aclk);
            axis_out.tready = 1'b0;
            repeat (2) @(posedge aclk);
            if (axis_out.tvalid) $fatal(1, "duplicate or trailing response beat syndrome=%0d", syndrome);
            if (response_count != HEADER_BYTES + RESPONSE_BYTES)
                $fatal(1, "response length syndrome=%0d got=%0d", syndrome, response_count);
            if (response_record[QSHELL_MAGIC_LSB +: QSHELL_MAGIC_W] != QSHELL_MAGIC ||
                response_record[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W] != QSHELL_CLASS_CORRECTION ||
                response_record[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W] != RESPONSE_BYTES ||
                response_record[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] != HELIOS_SCHEMA_SPARSE_CORRECTION ||
                response_record[QSHELL_SOURCE_ENDPOINT_ID_LSB +: QSHELL_SOURCE_ENDPOINT_ID_W] != 32'h22220002 ||
                response_record[QSHELL_DESTINATION_ENDPOINT_ID_LSB +: QSHELL_DESTINATION_ENDPOINT_ID_W] != 32'h11110000 + syndrome ||
                response_record[QSHELL_CONTEXT_ID_LSB +: QSHELL_CONTEXT_ID_W] != 32'hc07e0001 ||
                response_record[QSHELL_ROUTE_CAPABILITY_ID_LSB +: QSHELL_ROUTE_CAPABILITY_ID_W] != 32'h33330003 ||
                response_record[QSHELL_ROUTE_VERSION_LSB +: QSHELL_ROUTE_VERSION_W] != 32'h44440004 ||
                response_record[QSHELL_ROUND_ID_LSB +: QSHELL_ROUND_ID_W] != 0 ||
                response_record[QSHELL_RECORD_SEQUENCE_LSB +: QSHELL_RECORD_SEQUENCE_W] != 0 ||
                response_record[QSHELL_ABI_VERSION_LSB +: QSHELL_ABI_VERSION_W] != QSHELL_ABI_VERSION ||
                response_record[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] != QSHELL_FLAG_END_OF_ROUND ||
                response_record[QSHELL_HEADER_BYTES_LSB +: QSHELL_HEADER_BYTES_W] != QSHELL_HEADER_BYTES)
                $fatal(1, "QSH2 identity/schema mismatch syndrome=%0d magic=%h class=%h len=%0d schema=%h src=%h dst=%h ctx=%h round=%0d seq=%h", syndrome, response_record[QSHELL_MAGIC_LSB +: QSHELL_MAGIC_W], response_record[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W], response_record[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W], response_record[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W], response_record[QSHELL_SOURCE_ENDPOINT_ID_LSB +: QSHELL_SOURCE_ENDPOINT_ID_W], response_record[QSHELL_DESTINATION_ENDPOINT_ID_LSB +: QSHELL_DESTINATION_ENDPOINT_ID_W], response_record[QSHELL_CONTEXT_ID_LSB +: QSHELL_CONTEXT_ID_W], response_record[QSHELL_ROUND_ID_LSB +: QSHELL_ROUND_ID_W], response_record[QSHELL_RECORD_SEQUENCE_LSB +: QSHELL_RECORD_SEQUENCE_W]);
            total_stall_cycles = total_stall_cycles + stall_cycles;
            if (response_tid != syndrome[5:0])
                $fatal(1, "transport identity changed syndrome=%0d tid=%0d", syndrome, response_tid);
            if (retain_fixture) begin
                $fwrite(output_fd, "%0d %0d %0d %0d %0d %016h 1 %016h %0d", syndrome, syndrome[5:0], response_tid, request_accept_cycle, response_accept_cycle, REQUEST_KEEP, response_keep, response_last);
                for (b = 0; b < HEADER_BYTES + REQUEST_BYTES; b++)
                    $fwrite(output_fd, " %02x", request_record[b*8 +: 8]);
                for (b = 0; b < HEADER_BYTES + RESPONSE_BYTES; b++)
                    $fwrite(output_fd, " %02x", response_record[b*8 +: 8]);
                $fwrite(output_fd, "\n");
            end
            if ((syndrome + 1) % 512 == 0)
                $display("D3_ORACLE_PROGRESS records=%0d stalled_cycles=%0d", syndrome + 1, total_stall_cycles);
        end
    endtask

    // Abort a valid decode, prove no aborted response leaks, then check recovery
    // with a fresh valid request after reset deassertion.
    task automatic reset_during_transaction;
        integer sent;
        begin
            request_record = '0;
            request_record[QSHELL_MAGIC_LSB +: QSHELL_MAGIC_W] = QSHELL_MAGIC;
            request_record[QSHELL_ABI_VERSION_LSB +: QSHELL_ABI_VERSION_W] = QSHELL_ABI_VERSION;
            request_record[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W] = QSHELL_CLASS_SYNDROME;
            request_record[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] = QSHELL_FLAG_END_OF_ROUND;
            request_record[QSHELL_HEADER_BYTES_LSB +: QSHELL_HEADER_BYTES_W] = QSHELL_HEADER_BYTES;
            request_record[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W] = REQUEST_BYTES;
            request_record[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] = HELIOS_SCHEMA_PHENOM_SYNDROME;
            request_record[HEADER_BYTES*8 +: 40] = 40'h0000000201;
            @(negedge aclk);
            axis_in.tdata = request_record;
            axis_in.tkeep = 64'h001f_ffff_ffff_ffff;
            axis_in.tid = 6'h3f;
            axis_in.tlast = 1'b1;
            axis_in.tvalid = 1'b1;
            sent = 0;
            while (!sent) begin
                @(posedge aclk);
                if (axis_in.tvalid && axis_in.tready) sent = 1;
            end
            @(negedge aclk); axis_in.tvalid = 1'b0;
            repeat (8) @(posedge aclk);
            @(negedge aclk); aresetn = 1'b0;
            repeat (4) @(posedge aclk);
            @(negedge aclk); aresetn = 1'b1;
            repeat (4) @(posedge aclk);
            if (axis_out.tvalid) $fatal(1, "reset leaked an aborted response");
        end
    endtask

    initial begin
        if (!$value$plusargs("output=%s", output_path)) $fatal(1, "missing +output=PATH");
        input_limit = INPUTS;
        void'($value$plusargs("count=%d", input_limit));
        if (input_limit < 1 || input_limit > INPUTS) $fatal(1, "invalid input count");
        output_fd = $fopen(output_path, "w");
        if (!output_fd) $fatal(1, "cannot open fixture output");
        axis_in.tdata = '0; axis_in.tkeep = '0; axis_in.tid = '0;
        axis_in.tlast = 1'b0; axis_in.tvalid = 1'b0;
        axis_out.tready = 1'b0;
        total_stall_cycles = 0;
        repeat (4) @(posedge aclk);
        aresetn = 1'b1;
        repeat (4) @(posedge aclk);
        for (input_index = 0; input_index < input_limit; input_index++)
            send_one(input_index, 1'b1);
        send_one(12'hA5B, 1'b0);
        reset_reference_record = response_record;
        reset_during_transaction();
        repeat (20000) begin
            @(posedge aclk);
            if (axis_out.tvalid) $fatal(1, "reset leaked an aborted response");
        end
        send_one(12'hA5B, 1'b0);
        if (response_record !== reset_reference_record)
            $fatal(1, "reset recovery changed the complete correction record");
        $display("D3_RESET_RECOVERY_PASS syndrome=0xa5b response_bytes=%0d", RESPONSE_BYTES);
        if (total_stall_cycles == 0) $fatal(1, "egress backpressure was not exercised");
        $fclose(output_fd);
        $display("D3_NATIVE_ORACLE_PASS records=%0d output_bytes=%0d stalled_cycles=%0d", input_limit, RESPONSE_BYTES, total_stall_cycles);
        $finish;
    end
endmodule
