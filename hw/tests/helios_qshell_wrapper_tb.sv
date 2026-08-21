`timescale 1ns / 1ps

package lynxTypes;
    parameter int AXI_DATA_BITS = 512;
    parameter int PID_BITS = 6;
endpackage

import lynxTypes::*;

interface AXI4SR #(
    parameter int AXI4S_DATA_BITS = AXI_DATA_BITS,
    parameter int AXI4S_ID_BITS = PID_BITS
) (
    input logic aclk,
    input logic aresetn
);
    logic [AXI4S_DATA_BITS-1:0] tdata;
    logic [AXI4S_DATA_BITS/8-1:0] tkeep;
    logic [AXI4S_ID_BITS-1:0] tid;
    logic tlast;
    logic tready;
    logic tvalid;

    modport m (
        input tready,
        output tdata, tkeep, tid, tlast, tvalid
    );

    modport s (
        input tdata, tkeep, tid, tlast, tvalid,
        output tready
    );
endinterface

// Deterministic native-Helios stub. It checks that QShell removed the header,
// then returns the known eight-byte d3 response used by the integration smoke.
module helios_coyote_wrapper #(
    parameter int GRID_WIDTH_X = 4,
    parameter int GRID_WIDTH_Z = 1,
    parameter int GRID_WIDTH_U = 3,
    parameter int MAX_WEIGHT = 2,
    parameter int TX_FLUSH_IDLE_CYCLES = 32
) (
    AXI4SR.s axis_in,
    AXI4SR.m axis_out,
    input logic aclk,
    input logic aresetn,
    output logic dbg_rx_byte_valid,
    output logic dbg_rx_byte_ready,
    output logic dbg_tx_byte_valid,
    output logic dbg_tx_byte_ready,
    output logic [7:0] dbg_rx_byte,
    output logic [7:0] dbg_tx_byte,
    output logic [2:0] dbg_stage
);
    logic response_valid;

    assign axis_in.tready = !response_valid;

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            response_valid <= 1'b0;
        end else begin
            if (axis_in.tvalid && axis_in.tready) begin
                assert (axis_in.tkeep == 64'h0000_0000_0000_003f);
                assert (axis_in.tdata[47:0] == 48'h0403_0201_0201);
                response_valid <= 1'b1;
            end else if (axis_out.tvalid && axis_out.tready) begin
                response_valid <= 1'b0;
            end
        end
    end

    always_comb begin
        axis_out.tdata = '0;
        axis_out.tdata[63:0] = 64'h3000_1000_0023_0002;
        axis_out.tkeep = 64'h0000_0000_0000_00ff;
        axis_out.tid = '0;
        axis_out.tlast = 1'b1;
        axis_out.tvalid = response_valid;

        dbg_rx_byte_valid = axis_in.tvalid;
        dbg_rx_byte_ready = axis_in.tready;
        dbg_tx_byte_valid = axis_out.tvalid;
        dbg_tx_byte_ready = axis_out.tready;
        dbg_rx_byte = axis_in.tdata[7:0];
        dbg_tx_byte = axis_out.tdata[7:0];
        dbg_stage = '0;
    end
endmodule

`include "helios_qshell_wrapper.sv"

module tb;
    logic aclk = 1'b0;
    logic aresetn = 1'b0;

    AXI4SR axis_in (.*);
    AXI4SR axis_out (.*);

    logic dbg_rx_byte_valid;
    logic dbg_rx_byte_ready;
    logic dbg_tx_byte_valid;
    logic dbg_tx_byte_ready;
    logic [7:0] dbg_rx_byte;
    logic [7:0] dbg_tx_byte;
    logic [2:0] dbg_stage;

    helios_qshell_wrapper dut (
        .axis_in(axis_in),
        .axis_out(axis_out),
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

    always #2 aclk = ~aclk;

    task automatic set_input_byte(input int lane, input logic [7:0] value);
        axis_in.tdata[lane*8 +: 8] = value;
    endtask

    logic [511:0] expected_data;

    initial begin
        axis_in.tdata = '0;
        axis_in.tkeep = '0;
        axis_in.tid = '0;
        axis_in.tlast = 1'b1;
        axis_in.tvalid = 1'b0;
        axis_out.tready = 1'b0;
        expected_data = '0;

        repeat (3) @(posedge aclk);
        @(negedge aclk);
        aresetn = 1'b1;
        @(posedge aclk);

        // QSH2 header followed by one six-byte native Helios d3 request.
        axis_in.tdata = '0;
        axis_in.tdata[31:0] = 32'h3248_5351;
        axis_in.tdata[39:32] = 8'd2;
        axis_in.tdata[47:40] = 8'd1;
        axis_in.tdata[63:48] = 16'h0001;
        axis_in.tdata[79:64] = 16'd48;
        axis_in.tdata[95:80] = 16'd0;
        axis_in.tdata[127:96] = 32'd6;
        axis_in.tdata[159:128] = 32'h1234_5678;
        axis_in.tdata[191:160] = 32'h89ab_cdef;
        axis_in.tdata[223:192] = 32'h0001_0001;
        axis_in.tdata[255:224] = 32'h1111_1111;
        axis_in.tdata[287:256] = 32'h2222_2222;
        axis_in.tdata[319:288] = 32'h7777_7777;
        axis_in.tdata[351:320] = 32'h3333_3333;
        axis_in.tdata[383:352] = 32'h4444_4444;
        set_input_byte(48, 8'h01);
        set_input_byte(49, 8'h02);
        set_input_byte(50, 8'h01);
        set_input_byte(51, 8'h02);
        set_input_byte(52, 8'h03);
        set_input_byte(53, 8'h04);
        axis_in.tkeep = 64'h003f_ffff_ffff_ffff;
        axis_in.tid = 6'h15;

        // A wrong schema is consumed and dropped without reaching Helios.
        axis_in.tdata[223:192] = 32'h0001_ffff;
        axis_in.tvalid = 1'b1;
        wait (axis_in.tready);
        @(posedge aclk);
        @(negedge aclk);
        axis_in.tvalid = 1'b0;
        assert (!dut.header_valid);
        assert (!axis_out.tvalid);

        // Submit the valid syndrome record.
        axis_in.tdata[223:192] = 32'h0001_0001;
        axis_in.tvalid = 1'b1;
        wait (axis_in.tready);
        @(posedge aclk);
        @(negedge aclk);
        axis_in.tvalid = 1'b0;
        assert (axis_out.tvalid);

        expected_data = axis_in.tdata;
        expected_data[47:40] = 8'd2;
        expected_data[63:48] = 16'h0001;
        expected_data[127:96] = 32'd8;
        expected_data[223:192] = 32'h0001_0002;
        expected_data[255:224] = 32'h2222_2222;
        expected_data[287:256] = 32'h1111_1111;
        expected_data[383:352] = 32'd0;
        expected_data[511:384] = '0;
        expected_data[447:384] = 64'h3000_1000_0023_0002;
        assert (axis_out.tdata == expected_data);
        assert (axis_out.tkeep == 64'h00ff_ffff_ffff_ffff);
        assert (axis_out.tid == 6'h15);
        assert (axis_out.tlast == 1'b1);

        axis_out.tready = 1'b1;
        @(posedge aclk);
        @(negedge aclk);
        axis_out.tready = 1'b0;
        assert (axis_in.tready == 1'b1);

        $display("helios_qshell_wrapper_tb: PASS");
        $finish;
    end

    initial begin
        #1000;
        $fatal(1,
            "helios_qshell_wrapper_tb timed out: resetn=%0b in_valid=%0b in_ready=%0b header_valid=%0b native_in_ready=%0b native_response_valid=%0b out_valid=%0b out_ready=%0b",
            aresetn,
            axis_in.tvalid,
            axis_in.tready,
            dut.header_valid,
            dut.helios_axis_in.tready,
            dut.inst_helios_native.response_valid,
            axis_out.tvalid,
            axis_out.tready);
    end
endmodule
