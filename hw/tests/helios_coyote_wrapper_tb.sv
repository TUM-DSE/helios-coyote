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

module Helios_single_FPGA #(
    parameter int GRID_WIDTH_X = 4,
    parameter int GRID_WIDTH_Z = 1,
    parameter int GRID_WIDTH_U = 3,
    parameter int MAX_WEIGHT = 2
) (
    input logic clk,
    input logic reset,
    input logic [7:0] input_data,
    input logic input_valid,
    output logic input_ready,
    output logic [7:0] output_data,
    output logic output_valid,
    input logic output_ready,
    output logic [2:0] debug_global_stage
);
    logic test_input_ready;
    logic [7:0] test_output_data;
    logic test_output_valid;
    logic [7:0] input_bytes [0:31];
    integer input_cycles [0:31];
    integer input_count;
    integer cycle_count;

    assign input_ready = test_input_ready;
    assign output_data = test_output_data;
    assign output_valid = test_output_valid;
    assign debug_global_stage = '0;

    always_ff @(posedge clk) begin
        if (reset) begin
            input_count <= 0;
            cycle_count <= 0;
        end else begin
            cycle_count <= cycle_count + 1;
            if (input_valid && input_ready) begin
                assert (input_count < 32);
                input_bytes[input_count] <= input_data;
                input_cycles[input_count] <= cycle_count;
                input_count <= input_count + 1;
            end
        end
    end
endmodule

`include "helios_coyote_wrapper.sv"

module helios_coyote_wrapper_tb;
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

    helios_coyote_wrapper #(
        .TX_FLUSH_IDLE_CYCLES(3)
    ) dut (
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

    always #1 aclk = ~aclk;

    integer axis_in_handshakes;
    integer axis_out_handshakes;

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            axis_in_handshakes <= 0;
            axis_out_handshakes <= 0;
        end else begin
            if (axis_in.tvalid && axis_in.tready) begin
                axis_in_handshakes <= axis_in_handshakes + 1;
            end
            if (axis_out.tvalid && axis_out.tready) begin
                axis_out_handshakes <= axis_out_handshakes + 1;
            end
        end
    end

    task automatic send_back_to_back_beats(
        input logic [511:0] first_data,
        input logic [63:0] first_keep,
        input logic [511:0] second_data,
        input logic [63:0] second_keep
    );
        @(negedge aclk);
        axis_in.tdata = first_data;
        axis_in.tkeep = first_keep;
        axis_in.tlast = 1'b0;
        axis_in.tvalid = 1'b1;
        do @(posedge aclk); while (!axis_in.tready);

        // Keep valid asserted and present the second beat immediately. It must
        // handshake on the same edge that serializes lane 63 of the first.
        @(negedge aclk);
        axis_in.tdata = second_data;
        axis_in.tkeep = second_keep;
        axis_in.tlast = 1'b1;
        do @(posedge aclk); while (!axis_in.tready);

        @(negedge aclk);
        axis_in.tvalid = 1'b0;
    endtask

    task automatic send_helios_output_run(
        input logic [7:0] first_value,
        input integer byte_count
    );
        @(negedge aclk);
        dut.helios_core.test_output_valid = 1'b1;
        for (integer index = 0; index < byte_count; index++) begin
            dut.helios_core.test_output_data = first_value + index[7:0];
            do @(posedge aclk); while (!dut.helios_output_ready);
            @(negedge aclk);
        end
        dut.helios_core.test_output_valid = 1'b0;
    endtask

    logic [511:0] first_data;
    logic [511:0] second_data;
    logic [511:0] held_data;
    logic [63:0] held_keep;
    logic held_last;
    logic [7:0] expected_input [0:7];

    initial begin
        axis_in.tdata = '0;
        axis_in.tkeep = '0;
        axis_in.tid = '0;
        axis_in.tlast = 1'b0;
        axis_in.tvalid = 1'b0;
        axis_out.tready = 1'b0;
        dut.helios_core.test_input_ready = 1'b1;
        dut.helios_core.test_output_data = '0;
        dut.helios_core.test_output_valid = 1'b0;

        first_data = '0;
        second_data = '0;
        for (integer lane = 0; lane < 64; lane++) begin
            first_data[lane*8 +: 8] = 8'h10 + lane[7:0];
            second_data[lane*8 +: 8] = 8'h80 + lane[7:0];
        end

        expected_input[0] = 8'h10;
        expected_input[1] = 8'h13;
        expected_input[2] = 8'h21;
        expected_input[3] = 8'h4f;
        expected_input[4] = 8'h80;
        expected_input[5] = 8'h81;
        expected_input[6] = 8'h87;
        expected_input[7] = 8'hbe;

        repeat (4) @(posedge aclk);
        @(negedge aclk);
        aresetn = 1'b1;
        repeat (2) @(posedge aclk);

        send_back_to_back_beats(
            first_data,
            64'h8000_0000_0002_0009,
            second_data,
            64'h4000_0000_0000_0083
        );

        while (dut.helios_core.input_count < 8) @(negedge aclk);
        assert (axis_in_handshakes == 2)
            else $fatal(1, "expected exactly two RX beat handshakes, got %0d",
                axis_in_handshakes);
        assert (dut.helios_core.input_count == 8);
        for (integer index = 0; index < 8; index++) begin
            assert (dut.helios_core.input_bytes[index] == expected_input[index])
                else $fatal(1, "RX byte %0d: expected %02x, got %02x",
                    index, expected_input[index], dut.helios_core.input_bytes[index]);
        end
        assert (dut.helios_core.input_cycles[4] ==
            dut.helios_core.input_cycles[3] + 1)
            else $fatal(1, "next beat lane zero did not follow lane 63 without a bubble");

        $display("RX sparse ordering and back-to-back capture passed");

        // An exact 64-byte response must terminate after the idle interval.
        // Hold it under backpressure and check every output field.
        send_helios_output_run(8'h40, 64);
        while (!axis_out.tvalid) @(negedge aclk);
        assert (axis_out.tkeep == '1);
        assert (axis_out.tlast);
        assert (axis_out.tid == '0);
        for (integer lane = 0; lane < 64; lane++) begin
            assert (axis_out.tdata[lane*8 +: 8] == 8'h40 + lane[7:0])
                else $fatal(1, "full TX byte %0d has wrong value", lane);
        end

        held_data = axis_out.tdata;
        held_keep = axis_out.tkeep;
        held_last = axis_out.tlast;
        repeat (4) begin
            @(negedge aclk);
            assert (axis_out.tvalid);
            assert (axis_out.tdata == held_data);
            assert (axis_out.tkeep == held_keep);
            assert (axis_out.tlast == held_last);
            assert (axis_out.tid == '0);
        end

        axis_out.tready = 1'b1;
        @(posedge aclk);
        @(negedge aclk);
        axis_out.tready = 1'b0;
        assert (!axis_out.tvalid);
        assert (axis_out_handshakes == 1);

        $display("TX exact-full-word framing and backpressure stability passed");

        // Five trailing bytes become a lane-zero-aligned partial word only
        // after the idle flush and fixed-end invalid padding complete.
        send_helios_output_run(8'hd0, 5);
        while (!axis_out.tvalid) @(negedge aclk);
        assert (axis_out.tkeep == 64'h0000_0000_0000_001f);
        assert (axis_out.tlast);
        assert (axis_out.tid == '0);
        for (integer lane = 0; lane < 5; lane++) begin
            assert (axis_out.tdata[lane*8 +: 8] == 8'hd0 + lane[7:0])
                else $fatal(1, "partial TX byte %0d has wrong value", lane);
        end
        for (integer lane = 5; lane < 64; lane++) begin
            assert (axis_out.tdata[lane*8 +: 8] == 8'h00)
                else $fatal(1, "partial TX padding lane %0d is nonzero", lane);
        end

        held_data = axis_out.tdata;
        held_keep = axis_out.tkeep;
        held_last = axis_out.tlast;
        repeat (3) begin
            @(negedge aclk);
            assert (axis_out.tvalid);
            assert (axis_out.tdata == held_data);
            assert (axis_out.tkeep == held_keep);
            assert (axis_out.tlast == held_last);
        end

        axis_out.tready = 1'b1;
        @(posedge aclk);
        @(negedge aclk);
        axis_out.tready = 1'b0;
        assert (!axis_out.tvalid);
        assert (axis_out_handshakes == 2);

        $display("TX partial idle flush, ordering, keep, and stability passed");

        // A producer that presents byte 65 without an idle gap proves that the
        // first full word is non-final. It must then resume after that word is
        // accepted and preserve all five trailing bytes in a final word.
        fork
            send_helios_output_run(8'h20, 69);
            begin
                while (!axis_out.tvalid) @(negedge aclk);
                assert (axis_out.tkeep == '1);
                assert (!axis_out.tlast);
                for (integer lane = 0; lane < 64; lane++) begin
                    assert (axis_out.tdata[lane*8 +: 8] == 8'h20 + lane[7:0])
                        else $fatal(1, "continued TX first-word byte %0d is wrong", lane);
                end
                @(negedge aclk);
                axis_out.tready = 1'b1;
                @(posedge aclk);
                @(negedge aclk);
                axis_out.tready = 1'b0;
            end
        join

        while (!axis_out.tvalid) @(negedge aclk);
        assert (axis_out.tkeep == 64'h0000_0000_0000_001f);
        assert (axis_out.tlast);
        for (integer lane = 0; lane < 5; lane++) begin
            assert (axis_out.tdata[lane*8 +: 8] == 8'h60 + lane[7:0])
                else $fatal(1, "continued TX final-word byte %0d is wrong", lane);
        end
        @(negedge aclk);
        axis_out.tready = 1'b1;
        @(posedge aclk);
        @(negedge aclk);
        axis_out.tready = 1'b0;
        assert (!axis_out.tvalid);
        assert (axis_out_handshakes == 4);

        $display("TX continued full-word framing and ordering passed");
        $display("helios_coyote_wrapper_tb: PASS");
        $finish;
    end

    initial begin
        #5000;
        $fatal(1, "helios_coyote_wrapper_tb timed out");
    end
endmodule
