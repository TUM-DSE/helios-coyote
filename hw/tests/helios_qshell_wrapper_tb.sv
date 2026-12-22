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

// Deterministic native-Helios stub. A six-byte request receives the historical
// eight-byte d3 fixture. A 145-byte request receives a 70-byte, two-beat sparse
// response. A 156-byte request receives the maximum 731-byte circuit-level d13
// response so the circuit package's complete response envelope is exercised.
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
    integer response_mode;
    integer response_offset;
    integer input_bytes;

    function automatic integer keep_bytes(input logic [63:0] keep);
        integer count;
        begin
            count = 0;
            for (int lane = 0; lane < 64; lane++) count += keep[lane];
            keep_bytes = count;
        end
    endfunction

    assign axis_in.tready = !response_valid;

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            response_valid <= 1'b0;
            response_mode <= 0;
            response_offset <= 0;
            input_bytes <= 0;
        end else begin
            if (axis_in.tvalid && axis_in.tready) begin
                if (axis_in.tlast) begin
                    assert (input_bytes + keep_bytes(axis_in.tkeep) == 6 ||
                        input_bytes + keep_bytes(axis_in.tkeep) == 145 ||
                        input_bytes + keep_bytes(axis_in.tkeep) == 156);
                    if (input_bytes + keep_bytes(axis_in.tkeep) == 156)
                        response_mode <= 2;
                    else if (input_bytes + keep_bytes(axis_in.tkeep) == 145)
                        response_mode <= 1;
                    else
                        response_mode <= 0;
                    response_valid <= 1'b1;
                    response_offset <= 0;
                    input_bytes <= 0;
                end else begin
                    assert (axis_in.tkeep == '1);
                    input_bytes <= input_bytes + 64;
                end
            end else if (axis_out.tvalid && axis_out.tready) begin
                if ((response_mode == 1 && response_offset == 0) ||
                    (response_mode == 2 && response_offset < 704)) begin
                    response_offset <= response_offset + 64;
                end else begin
                    response_valid <= 1'b0;
                    response_offset <= 0;
                end
            end
        end
    end

    always_comb begin
        axis_out.tdata = '0;
        axis_out.tkeep = '0;
        axis_out.tid = '0;
        axis_out.tlast = 1'b1;
        axis_out.tvalid = response_valid;
        if (response_mode == 0) begin
            axis_out.tdata[63:0] = 64'h3000_1000_0023_0002;
            axis_out.tkeep = 64'h0000_0000_0000_00ff;
        end else if (response_mode == 1 && response_offset == 0) begin
            for (int lane = 0; lane < 64; lane++) begin
                axis_out.tdata[lane*8 +: 8] = 8'h80 + lane;
            end
            axis_out.tkeep = '1;
            axis_out.tlast = 1'b0;
        end else if (response_mode == 1) begin
            for (int lane = 0; lane < 6; lane++) begin
                axis_out.tdata[lane*8 +: 8] = 8'hc0 + lane;
            end
            axis_out.tkeep = 64'h0000_0000_0000_003f;
        end else begin
            for (int lane = 0; lane < 64; lane++) begin
                if (response_offset + lane < 731) begin
                    axis_out.tdata[lane*8 +: 8] = response_offset + lane;
                    axis_out.tkeep[lane] = 1'b1;
                end
            end
            axis_out.tlast = response_offset >= 704;
        end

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

    helios_qshell_wrapper #(
        .GRID_WIDTH_X(14),
        .GRID_WIDTH_Z(6),
        .GRID_WIDTH_U(13)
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

    always #2 aclk = ~aclk;

    task automatic set_input_byte(input int lane, input logic [7:0] value);
        axis_in.tdata[lane*8 +: 8] = value;
    endtask

    task automatic send_input(
        input logic [511:0] data,
        input logic [63:0] keep,
        input logic last,
        input logic [5:0] tid
    );
        axis_in.tdata = data;
        axis_in.tkeep = keep;
        axis_in.tlast = last;
        axis_in.tid = tid;
        axis_in.tvalid = 1'b1;
        do @(posedge aclk); while (!axis_in.tready);
        @(negedge aclk);
        axis_in.tvalid = 1'b0;
    endtask

    task automatic make_header(input int payload_bytes);
        axis_in.tdata = '0;
        axis_in.tdata[31:0] = 32'h3248_5351;
        axis_in.tdata[39:32] = 8'd2;
        axis_in.tdata[47:40] = 8'd1;
        axis_in.tdata[63:48] = 16'h0001;
        axis_in.tdata[79:64] = 16'd48;
        axis_in.tdata[95:80] = 16'd0;
        axis_in.tdata[127:96] = payload_bytes;
        axis_in.tdata[159:128] = 32'h1234_5678;
        axis_in.tdata[191:160] = 32'h89ab_cdef;
        axis_in.tdata[223:192] = 32'h0001_0001;
        axis_in.tdata[255:224] = 32'h1111_1111;
        axis_in.tdata[287:256] = 32'h2222_2222;
        axis_in.tdata[319:288] = 32'h7777_7777;
        axis_in.tdata[351:320] = 32'h3333_3333;
        axis_in.tdata[383:352] = 32'h4444_4444;
    endtask

    logic [511:0] expected_data;
    logic [511:0] held_data;
    integer input_cycle = 0;
    integer last_input_fire_cycle = -2;
    integer consecutive_input_fires = 0;
    integer max_consecutive_input_fires = 0;

    always @(posedge aclk) begin
        input_cycle = input_cycle + 1;
        if (axis_in.tvalid && axis_in.tready) begin
            if (last_input_fire_cycle == input_cycle - 1)
                consecutive_input_fires = consecutive_input_fires + 1;
            else
                consecutive_input_fires = 1;
            if (consecutive_input_fires > max_consecutive_input_fires)
                max_consecutive_input_fires = consecutive_input_fires;
            last_input_fire_cycle = input_cycle;
        end
    end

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

        // A wrong-schema record is consumed and dropped.
        make_header(6);
        axis_in.tdata[223:192] = 32'h0001_ffff;
        for (int lane = 0; lane < 6; lane++) set_input_byte(48 + lane, lane + 1);
        send_input(axis_in.tdata, 64'h003f_ffff_ffff_ffff, 1'b1, 6'h15);
        assert (!dut.header_valid);
        assert (!axis_out.tvalid);

        $display("invalid framing passed");

        // Historical one-beat d3 framing remains supported.
        make_header(6);
        set_input_byte(48, 8'h01);
        set_input_byte(49, 8'h02);
        set_input_byte(50, 8'h01);
        set_input_byte(51, 8'h02);
        set_input_byte(52, 8'h03);
        set_input_byte(53, 8'h04);
        expected_data = axis_in.tdata;
        send_input(axis_in.tdata, 64'h003f_ffff_ffff_ffff, 1'b1, 6'h15);
        wait (axis_out.tvalid);
        $display("d3 response available");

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
        assert (axis_out.tlast);
        @(negedge aclk);
        axis_out.tready = 1'b1;
        @(posedge aclk);
        @(negedge aclk);
        axis_out.tready = 1'b0;

        $display("d3 framing passed");

        // A 145-byte d13 native request occupies four QSH2 beats. The adapter
        // must repack it into three native beats without exposing the header.
        make_header(145);
        set_input_byte(48, 8'h01);
        set_input_byte(49, 8'h02);
        for (int lane = 2; lane < 16; lane++) set_input_byte(48 + lane, lane);
        send_input(axis_in.tdata, '1, 1'b0, 6'h2a);

        axis_in.tdata = '0;
        for (int lane = 0; lane < 64; lane++) set_input_byte(lane, 16 + lane);
        send_input(axis_in.tdata, '1, 1'b0, 6'h2a);

        axis_in.tdata = '0;
        for (int lane = 0; lane < 64; lane++) set_input_byte(lane, 80 + lane);
        send_input(axis_in.tdata, '1, 1'b0, 6'h2a);

        axis_in.tdata = '0;
        set_input_byte(0, 8'd144);
        send_input(axis_in.tdata, 64'h1, 1'b1, 6'h2a);

        $display("d13 request submitted");
        wait (axis_out.tvalid);
        $display("d13 first response available");
        assert (!axis_out.tlast);
        assert (axis_out.tkeep == '1);
        assert (axis_out.tid == 6'h2a);
        assert (axis_out.tdata[127:96] == 32'd70);
        assert (axis_out.tdata[47:40] == 8'd2);
        assert (axis_out.tdata[223:192] == 32'h0001_0002);
        for (int lane = 0; lane < 16; lane++) begin
            assert (axis_out.tdata[(48 + lane)*8 +: 8] == 8'h80 + lane);
        end

        // Backpressure must retain the complete first response beat.
        held_data = axis_out.tdata;
        repeat (3) begin
            @(posedge aclk);
            assert (axis_out.tvalid && axis_out.tdata == held_data && axis_out.tkeep == '1);
        end
        @(negedge aclk);
        axis_out.tready = 1'b1;
        @(posedge aclk);
        @(negedge aclk);
        axis_out.tready = 1'b0;

        wait (axis_out.tvalid);
        $display("d13 second response available");
        assert (axis_out.tlast);
        assert (axis_out.tkeep == 64'h003f_ffff_ffff_ffff);
        for (int lane = 0; lane < 48; lane++) begin
            assert (axis_out.tdata[lane*8 +: 8] == 8'h90 + lane);
        end
        for (int lane = 0; lane < 6; lane++) begin
            assert (axis_out.tdata[(48 + lane)*8 +: 8] == 8'hc0 + lane);
        end
        @(negedge aclk);
        axis_out.tready = 1'b1;
        @(posedge aclk);
        @(negedge aclk);
        assert (axis_in.tready);
        assert (!dut.header_valid);

`ifdef HELIOS_NOISE_MODEL_CIRCUIT
        // Circuit-level d13 has 444 correction bits per round. Including the
        // three status bytes, its maximum response is 731 bytes and must fit
        // without truncation or native-side deadlock.
        axis_out.tready = 1'b0;
        make_header(156);
        for (int lane = 0; lane < 16; lane++)
            set_input_byte(48 + lane, lane);
        send_input(axis_in.tdata, '1, 1'b0, 6'h3b);

        axis_in.tdata = '0;
        for (int lane = 0; lane < 64; lane++)
            set_input_byte(lane, 16 + lane);
        send_input(axis_in.tdata, '1, 1'b0, 6'h3b);

        axis_in.tdata = '0;
        for (int lane = 0; lane < 64; lane++)
            set_input_byte(lane, 80 + lane);
        send_input(axis_in.tdata, '1, 1'b0, 6'h3b);

        axis_in.tdata = '0;
        for (int lane = 0; lane < 12; lane++)
            set_input_byte(lane, 144 + lane);
        send_input(axis_in.tdata, 64'h0000_0000_0000_0fff, 1'b1, 6'h3b);

        for (int beat = 0; beat < 13; beat++) begin
            wait (axis_out.tvalid);
            assert (axis_out.tid == 6'h3b);
            assert (axis_out.tlast == (beat == 12));
            if (beat < 12) begin
                assert (axis_out.tkeep == '1);
            end else begin
                assert (axis_out.tkeep == 64'h0000_0000_0000_07ff);
            end
            if (beat == 0) begin
                assert (axis_out.tdata[127:96] == 32'd731);
                assert (axis_out.tdata[223:192] == 32'h0001_0002);
                for (int lane = 0; lane < 16; lane++)
                    assert (axis_out.tdata[(48 + lane)*8 +: 8] == lane[7:0]);
            end else begin
                for (int lane = 0; lane < 64; lane++) begin
                    if (16 + (beat - 1) * 64 + lane < 731)
                        assert (axis_out.tdata[lane*8 +: 8] ==
                            ((16 + (beat - 1) * 64 + lane) & 8'hff));
                end
            end
            @(negedge aclk);
            axis_out.tready = 1'b1;
            @(posedge aclk);
            @(negedge aclk);
            axis_out.tready = 1'b0;
        end
        assert (axis_in.tready);
        assert (!dut.header_valid);
        $display("circuit d13 maximum response passed");
`endif

        // The four-beat request above must be accepted on consecutive clocks;
        // buffering may add latency but must not reduce the input beat II.
        assert (max_consecutive_input_fires >= 4)
            else $fatal(1, "QShell input beat initiation interval exceeded one");

        $display("helios_qshell_wrapper_tb: PASS");
        $finish;
    end

    initial begin
        #10000;
        $fatal(1,
            "helios_qshell_wrapper_tb timed out: state=%0d in_valid=%0b in_ready=%0b native_in_valid=%0b native_in_ready=%0b native_out_valid=%0b out_valid=%0b out_ready=%0b",
            dut.state,
            axis_in.tvalid,
            axis_in.tready,
            dut.helios_axis_in.tvalid,
            dut.helios_axis_in.tready,
            dut.helios_axis_out.tvalid,
            axis_out.tvalid,
            axis_out.tready);
    end
endmodule
