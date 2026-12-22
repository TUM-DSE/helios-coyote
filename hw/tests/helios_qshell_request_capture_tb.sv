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

package helios_qshell_request_capture_values;
    function automatic int valid_payload_bytes(input logic [5:0] tid);
        case (tid)
            6'h11: valid_payload_bytes = 6;
            6'h12: valid_payload_bytes = 17;
            6'h13: valid_payload_bytes = 156;
            6'h14: valid_payload_bytes = 52;
            6'h15: valid_payload_bytes = 80;
            6'h16: valid_payload_bytes = 80;
            default: valid_payload_bytes = -1;
        endcase
    endfunction

    function automatic logic [7:0] request_byte(
        input logic [5:0] tid,
        input int byte_index
    );
        if (byte_index == 0)
            request_byte = 8'h01;
        else if (byte_index == 1)
            request_byte = 8'h02;
        else
            request_byte = 8'(32'h39 + 13 * 32'(tid) + 7 * byte_index);
    endfunction

    function automatic logic [63:0] keep_for_bytes(input int bytes);
        logic [63:0] keep;
        begin
            keep = '0;
            for (int lane = 0; lane < 64; lane++) begin
                if (lane < bytes) keep[lane] = 1'b1;
            end
            keep_for_bytes = keep;
        end
    endfunction
endpackage

// A byte-checking native endpoint. Unsupported IDs are malformed QSH2 records
// and must never be published here. Every accepted request receives one sparse
// three-byte response so another QSH2 request can eventually enter.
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
    import helios_qshell_request_capture_values::*;

    logic request_ready_enable = 1'b0;
    logic response_valid;
    logic [5:0] response_tid;
    integer request_offset;
    integer request_records;
    integer request_beats;
    integer expected_bytes;

    assign axis_in.tready = request_ready_enable && !response_valid;

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            response_valid <= 1'b0;
            response_tid <= '0;
            request_offset <= 0;
            request_records <= 0;
            request_beats <= 0;
        end else begin
            if (axis_in.tvalid && axis_in.tready) begin
                expected_bytes = valid_payload_bytes(axis_in.tid);
                assert (expected_bytes >= 2)
                    else $fatal(1, "malformed request reached native endpoint: tid=%0h",
                        axis_in.tid);
                assert (axis_in.tkeep == keep_for_bytes(
                    expected_bytes - request_offset
                ));
                assert (axis_in.tlast ==
                    (expected_bytes - request_offset <= 64));
                for (int lane = 0; lane < 64; lane++) begin
                    if (axis_in.tkeep[lane]) begin
                        assert (axis_in.tdata[lane*8 +: 8] ==
                            request_byte(axis_in.tid, request_offset + lane))
                            else $fatal(1,
                                "native request byte mismatch: tid=%0h byte=%0d got=%0h",
                                axis_in.tid,
                                request_offset + lane,
                                axis_in.tdata[lane*8 +: 8]);
                    end
                end

                request_beats <= request_beats + 1;
                if (axis_in.tlast) begin
                    response_valid <= 1'b1;
                    response_tid <= axis_in.tid;
                    request_offset <= 0;
                    request_records <= request_records + 1;
                end else begin
                    request_offset <= request_offset + 64;
                end
            end

            if (axis_out.tvalid && axis_out.tready)
                response_valid <= 1'b0;
        end
    end

    always_comb begin
        axis_out.tdata = '0;
        axis_out.tdata[7:0] = 8'hc0 ^ {2'b00, response_tid};
        axis_out.tdata[15:8] = 8'h5a + {2'b00, response_tid};
        axis_out.tdata[23:16] = 8'ha5 - {2'b00, response_tid};
        axis_out.tkeep = 64'h7;
        axis_out.tid = response_tid;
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

module helios_qshell_request_capture_tb;
    import helios_qshell_request_capture_values::*;

    `include "qshell_abi_generated.svh"
    `include "helios_schema.svh"

    localparam int GRID_WIDTH_X = 14;
    localparam int GRID_WIDTH_Z = 6;
    localparam int GRID_WIDTH_U = 13;
    localparam int MAX_REQUEST_BYTES = 156;
    localparam int MAX_REQUEST_BEATS = 4;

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
        .GRID_WIDTH_X(GRID_WIDTH_X),
        .GRID_WIDTH_Z(GRID_WIDTH_Z),
        .GRID_WIDTH_U(GRID_WIDTH_U)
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

    integer cycle_number;
    integer input_fires;
    integer input_stall_cycles;
    integer correction_records;
    logic random_backpressure;
    logic [31:0] backpressure_lfsr;
    logic [31:0] source_lfsr;
    logic source_was_stalled;
    logic [511:0] held_source_data;
    logic [63:0] held_source_keep;
    logic [5:0] held_source_tid;
    logic held_source_last;
    logic native_was_stalled;
    logic [511:0] held_native_data;
    logic [63:0] held_native_keep;
    logic [5:0] held_native_tid;
    logic held_native_last;
    logic correction_was_stalled;
    logic [511:0] held_correction_data;
    logic [63:0] held_correction_keep;
    logic [5:0] held_correction_tid;
    logic held_correction_last;

    always #2 aclk = ~aclk;

    function automatic logic [QSHELL_HEADER_BYTES*8-1:0] syndrome_header(
        input int payload_bytes,
        input logic [5:0] tid
    );
        logic [QSHELL_HEADER_BYTES*8-1:0] header;
        begin
            header = '0;
            header[QSHELL_MAGIC_LSB +: QSHELL_MAGIC_W] = QSHELL_MAGIC;
            header[QSHELL_ABI_VERSION_LSB +: QSHELL_ABI_VERSION_W] =
                QSHELL_ABI_VERSION[7:0];
            header[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W] =
                QSHELL_CLASS_SYNDROME;
            header[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] =
                QSHELL_FLAG_END_OF_ROUND;
            header[QSHELL_HEADER_BYTES_LSB +: QSHELL_HEADER_BYTES_W] =
                QSHELL_HEADER_BYTES[15:0];
            header[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W] =
                32'(payload_bytes);
            header[QSHELL_CONTEXT_ID_LSB +: QSHELL_CONTEXT_ID_W] =
                32'h1000_0000 + 32'(tid);
            header[QSHELL_ROUND_ID_LSB +: QSHELL_ROUND_ID_W] =
                32'h2000_0000 + 32'(tid);
            // Fixed wire value: independent of the adapter's schema definition.
            header[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] = 32'h0001_0001;
            header[
                QSHELL_SOURCE_ENDPOINT_ID_LSB +:
                    QSHELL_SOURCE_ENDPOINT_ID_W
            ] = 32'h3000_0000 + 32'(tid);
            header[
                QSHELL_DESTINATION_ENDPOINT_ID_LSB +:
                    QSHELL_DESTINATION_ENDPOINT_ID_W
            ] = 32'h4000_0000 + 32'(tid);
            header[
                QSHELL_ROUTE_CAPABILITY_ID_LSB +:
                    QSHELL_ROUTE_CAPABILITY_ID_W
            ] = 32'h5000_0000 + 32'(tid);
            header[QSHELL_ROUTE_VERSION_LSB +: QSHELL_ROUTE_VERSION_W] =
                32'h6000_0000 + 32'(tid);
            header[
                QSHELL_RECORD_SEQUENCE_LSB +: QSHELL_RECORD_SEQUENCE_W
            ] = 32'h7000_0000 + 32'(tid);
            syndrome_header = header;
        end
    endfunction

    function automatic logic [QSHELL_HEADER_BYTES*8-1:0] expected_correction_header(
        input logic [5:0] tid
    );
        logic [QSHELL_HEADER_BYTES*8-1:0] header;
        begin
            header = syndrome_header(valid_payload_bytes(tid), tid);
            header[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W] =
                QSHELL_CLASS_CORRECTION;
            header[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W] = 32'd3;
            header[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] = 32'h0001_0002;
            header[
                QSHELL_SOURCE_ENDPOINT_ID_LSB +:
                    QSHELL_SOURCE_ENDPOINT_ID_W
            ] = 32'h4000_0000 + 32'(tid);
            header[
                QSHELL_DESTINATION_ENDPOINT_ID_LSB +:
                    QSHELL_DESTINATION_ENDPOINT_ID_W
            ] = 32'h3000_0000 + 32'(tid);
            header[
                QSHELL_RECORD_SEQUENCE_LSB +: QSHELL_RECORD_SEQUENCE_W
            ] = '0;
            expected_correction_header = header;
        end
    endfunction

    function automatic logic [5:0] expected_correction_tid(input int index);
        case (index)
            0: expected_correction_tid = 6'h11;
            1: expected_correction_tid = 6'h12;
            2: expected_correction_tid = 6'h14;
            3: expected_correction_tid = 6'h15;
            4: expected_correction_tid = 6'h13;
            5: expected_correction_tid = 6'h16;
            default: expected_correction_tid = 'x;
        endcase
    endfunction

    task automatic check_correction(input int index);
        logic [5:0] tid;
        logic [QSHELL_HEADER_BYTES*8-1:0] header;
        begin
            assert (index < 6);
            tid = expected_correction_tid(index);
            header = expected_correction_header(tid);
            assert (axis_out.tvalid);
            assert (axis_out.tlast);
            assert (axis_out.tkeep == keep_for_bytes(QSHELL_HEADER_BYTES + 3));
            assert (axis_out.tid == tid);
            assert (axis_out.tdata[QSHELL_HEADER_BYTES*8-1:0] == header)
                else $fatal(1, "correction header changed while next request waited");
            assert (axis_out.tdata[48*8 +: 8] ==
                (8'hc0 ^ {2'b00, tid}));
            assert (axis_out.tdata[49*8 +: 8] ==
                8'h5a + {2'b00, tid});
            assert (axis_out.tdata[50*8 +: 8] ==
                8'ha5 - {2'b00, tid});
        end
    endtask

    always @(negedge aclk) begin
        if (aresetn && random_backpressure) begin
            backpressure_lfsr = {
                backpressure_lfsr[30:0],
                backpressure_lfsr[31] ^ backpressure_lfsr[21] ^
                    backpressure_lfsr[1] ^ backpressure_lfsr[0]
            };
            dut.inst_helios_native.request_ready_enable =
                backpressure_lfsr[0] || backpressure_lfsr[5];
            axis_out.tready =
                backpressure_lfsr[2] || backpressure_lfsr[11];
        end
    end

    always @(posedge aclk) begin
        if (!aresetn) begin
            cycle_number = 0;
            input_fires = 0;
            input_stall_cycles = 0;
            correction_records = 0;
            source_was_stalled = 1'b0;
            native_was_stalled = 1'b0;
            correction_was_stalled = 1'b0;
        end else begin
            cycle_number = cycle_number + 1;

            if (source_was_stalled) begin
                assert (axis_in.tvalid);
                assert (axis_in.tdata == held_source_data);
                assert (axis_in.tkeep == held_source_keep);
                assert (axis_in.tid == held_source_tid);
                assert (axis_in.tlast == held_source_last);
            end
            source_was_stalled = axis_in.tvalid && !axis_in.tready;
            if (source_was_stalled) begin
                input_stall_cycles = input_stall_cycles + 1;
                held_source_data = axis_in.tdata;
                held_source_keep = axis_in.tkeep;
                held_source_tid = axis_in.tid;
                held_source_last = axis_in.tlast;
            end
            if (axis_in.tvalid && axis_in.tready)
                input_fires = input_fires + 1;

            if (native_was_stalled) begin
                assert (dut.helios_axis_in.tvalid);
                assert (dut.helios_axis_in.tdata == held_native_data);
                assert (dut.helios_axis_in.tkeep == held_native_keep);
                assert (dut.helios_axis_in.tid == held_native_tid);
                assert (dut.helios_axis_in.tlast == held_native_last);
            end
            native_was_stalled = dut.helios_axis_in.tvalid &&
                !dut.helios_axis_in.tready;
            if (native_was_stalled) begin
                held_native_data = dut.helios_axis_in.tdata;
                held_native_keep = dut.helios_axis_in.tkeep;
                held_native_tid = dut.helios_axis_in.tid;
                held_native_last = dut.helios_axis_in.tlast;
            end

            if (correction_was_stalled) begin
                assert (axis_out.tvalid);
                assert (axis_out.tdata == held_correction_data);
                assert (axis_out.tkeep == held_correction_keep);
                assert (axis_out.tid == held_correction_tid);
                assert (axis_out.tlast == held_correction_last);
            end
            correction_was_stalled = axis_out.tvalid && !axis_out.tready;
            if (correction_was_stalled) begin
                held_correction_data = axis_out.tdata;
                held_correction_keep = axis_out.tkeep;
                held_correction_tid = axis_out.tid;
                held_correction_last = axis_out.tlast;
            end

            if (axis_out.tvalid && axis_out.tready) begin
                check_correction(correction_records);
                correction_records = correction_records + 1;
            end
        end
    end

    task automatic make_record_beat(
        input int payload_bytes,
        input logic [5:0] tid,
        input int beat_index,
        output logic [511:0] data
    );
        logic [QSHELL_HEADER_BYTES*8-1:0] header;
        integer total_bytes;
        integer global_byte;
        begin
            header = syndrome_header(payload_bytes, tid);
            total_bytes = QSHELL_HEADER_BYTES + payload_bytes;
            data = '0;
            if (beat_index == 0)
                data[QSHELL_HEADER_BYTES*8-1:0] = header;
            for (int lane = 0; lane < 64; lane++) begin
                global_byte = beat_index * 64 + lane;
                if (global_byte >= QSHELL_HEADER_BYTES &&
                    global_byte < total_bytes) begin
                    data[lane*8 +: 8] = request_byte(
                        tid,
                        global_byte - QSHELL_HEADER_BYTES
                    );
                end
            end
        end
    endtask

    task automatic drive_beat(
        input logic [511:0] data,
        input logic [63:0] keep,
        input logic last,
        input logic [5:0] tid,
        input int idle_cycles,
        output time handshake_time
    );
        begin
            repeat (idle_cycles) begin
                @(negedge aclk);
                axis_in.tvalid = 1'b0;
            end
            @(negedge aclk);
            axis_in.tdata = data;
            axis_in.tkeep = keep;
            axis_in.tlast = last;
            axis_in.tid = tid;
            axis_in.tvalid = 1'b1;
            do @(posedge aclk); while (!axis_in.tready);
            handshake_time = $time;
        end
    endtask

    task automatic stop_input;
        begin
            @(negedge aclk);
            axis_in.tvalid = 1'b0;
        end
    endtask

    task automatic send_record(
        input int payload_bytes,
        input logic [5:0] tid,
        input bit random_source_stalls,
        input bit stop_after,
        input bit require_consecutive
    );
        logic [511:0] data;
        integer total_bytes;
        integer beat_count;
        integer idle_cycles;
        time handshake_time;
        time previous_handshake_time;
        begin
            total_bytes = QSHELL_HEADER_BYTES + payload_bytes;
            beat_count = (total_bytes + 63) / 64;
            previous_handshake_time = 0;
            for (int beat = 0; beat < beat_count; beat++) begin
                make_record_beat(payload_bytes, tid, beat, data);
                if (random_source_stalls) begin
                    source_lfsr = source_lfsr ^ (source_lfsr << 13);
                    source_lfsr = source_lfsr ^ (source_lfsr >> 17);
                    source_lfsr = source_lfsr ^ (source_lfsr << 5);
                    idle_cycles = 32'(source_lfsr[2:1]);
                end else begin
                    idle_cycles = 0;
                end
                drive_beat(
                    data,
                    keep_for_bytes(total_bytes - beat * 64),
                    beat == beat_count - 1,
                    tid,
                    idle_cycles,
                    handshake_time
                );
                if (require_consecutive && previous_handshake_time != 0)
                    assert (handshake_time == previous_handshake_time + 4)
                        else $fatal(1,
                            "QSH2 ingress II exceeded one: payload=%0d beat=%0d",
                            payload_bytes,
                            beat);
                previous_handshake_time = handshake_time;
            end
            if (stop_after) stop_input();
        end
    endtask

    task automatic settle_dropped_record(input int expected_native_records);
        begin
            repeat (6) @(posedge aclk);
            assert (dut.inst_helios_native.request_records ==
                expected_native_records);
            assert (!dut.helios_axis_in.tvalid);
            assert (!axis_out.tvalid);
            assert (axis_in.tready);
        end
    endtask

    task automatic wait_for_corrections(input int expected_records);
        begin
            wait (correction_records == expected_records);
            @(negedge aclk);
        end
    endtask

    logic [511:0] beat_data;
    time ignored_handshake_time;
    integer native_before;
    integer stall_before;
    integer fire_before;

    initial begin
        assert (MAX_REQUEST_BYTES ==
            2 + (GRID_WIDTH_U + 1) *
                ((GRID_WIDTH_X * GRID_WIDTH_Z + 7) / 8));
        assert (MAX_REQUEST_BEATS ==
            (QSHELL_HEADER_BYTES + MAX_REQUEST_BYTES + 63) / 64);

        axis_in.tdata = '0;
        axis_in.tkeep = '0;
        axis_in.tid = '0;
        axis_in.tlast = 1'b0;
        axis_in.tvalid = 1'b0;
        axis_out.tready = 1'b1;
        random_backpressure = 1'b0;
        backpressure_lfsr = 32'hd9ca_7e51;
        source_lfsr = 32'h51a7_d9c3;

        repeat (3) @(posedge aclk);
        @(negedge aclk);
        aresetn = 1'b1;
        dut.inst_helios_native.request_ready_enable = 1'b1;
        @(posedge aclk);

        // Reset while a valid non-final beat occupies the capture boundary.
        // Its delayed private storage write may occur, but it must never gain a
        // publication token after reset or contaminate the next request.
        make_record_beat(MAX_REQUEST_BYTES, 6'h13, 0, beat_data);
        drive_beat(
            beat_data,
            '1,
            1'b0,
            6'h13,
            0,
            ignored_handshake_time
        );
        @(negedge aclk);
        axis_in.tvalid = 1'b0;
        aresetn = 1'b0;
        repeat (2) @(posedge aclk);
        @(negedge aclk);
        aresetn = 1'b1;
        dut.inst_helios_native.request_ready_enable = 1'b1;
        axis_out.tready = 1'b1;
        @(posedge aclk);
        assert (dut.inst_helios_native.request_records == 0);
        assert (!dut.request_capture_valid);
        assert (axis_in.tready);

        // One-beat malformed headers are dropped without exposing a prefix.
        make_record_beat(6, 6'h30, 0, beat_data);
        beat_data[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] = 32'hffff_ffff;
        drive_beat(
            beat_data,
            keep_for_bytes(QSHELL_HEADER_BYTES + 6),
            1'b1,
            6'h30,
            0,
            ignored_handshake_time
        );
        stop_input();
        settle_dropped_record(0);

        send_record(1, 6'h31, 1'b0, 1'b1, 1'b1);
        settle_dropped_record(0);

        // Valid one- and two-QSH2-beat records are byte exact. The second
        // record exercises consume+capture on consecutive ingress edges.
        fire_before = input_fires;
        send_record(6, 6'h11, 1'b0, 1'b1, 1'b1);
        wait_for_corrections(1);
        assert (input_fires == fire_before + 1);
        assert (dut.inst_helios_native.request_records == 1);

        fire_before = input_fires;
        send_record(17, 6'h12, 1'b0, 1'b1, 1'b1);
        wait_for_corrections(2);
        assert (input_fires == fire_before + 2);
        assert (dut.inst_helios_native.request_records == 2);

        // A valid first beat followed by sparse continuation keep is rejected
        // atomically and drained through the later tlast.
        native_before = dut.inst_helios_native.request_records;
        make_record_beat(MAX_REQUEST_BYTES, 6'h32, 0, beat_data);
        drive_beat(beat_data, '1, 1'b0, 6'h32, 0, ignored_handshake_time);
        make_record_beat(MAX_REQUEST_BYTES, 6'h32, 1, beat_data);
        drive_beat(
            beat_data,
            64'hffff_ffff_ffff_fffd,
            1'b0,
            6'h32,
            0,
            ignored_handshake_time
        );
        make_record_beat(MAX_REQUEST_BYTES, 6'h32, 2, beat_data);
        drive_beat(beat_data, '1, 1'b1, 6'h32, 0, ignored_handshake_time);
        stop_input();
        settle_dropped_record(native_before);

        // Two valid records are offered without dropping tvalid between them.
        // The second header remains held while the first request/response uses
        // stored data, then its continuation still enters with II one.
        stall_before = input_stall_cycles;
        send_record(52, 6'h14, 1'b0, 1'b0, 1'b1);
        send_record(80, 6'h15, 1'b0, 1'b1, 1'b1);
        wait_for_corrections(4);
        assert (input_stall_cycles > stall_before);
        assert (dut.inst_helios_native.request_records == 4);

        // Early continuation tlast must discard the complete buffered prefix.
        native_before = dut.inst_helios_native.request_records;
        make_record_beat(MAX_REQUEST_BYTES, 6'h33, 0, beat_data);
        drive_beat(beat_data, '1, 1'b0, 6'h33, 0, ignored_handshake_time);
        make_record_beat(MAX_REQUEST_BYTES, 6'h33, 1, beat_data);
        drive_beat(beat_data, '1, 1'b1, 6'h33, 0, ignored_handshake_time);
        stop_input();
        settle_dropped_record(native_before);

        // Missing final tlast enters drain mode; the following terminator must
        // reset capture ownership before another record can be considered.
        make_record_beat(17, 6'h34, 0, beat_data);
        drive_beat(beat_data, '1, 1'b0, 6'h34, 0, ignored_handshake_time);
        make_record_beat(17, 6'h34, 1, beat_data);
        drive_beat(beat_data, 64'h1, 1'b0, 6'h34, 0, ignored_handshake_time);
        beat_data = {8{64'h34de_adbe_ef00_0001}};
        drive_beat(beat_data, '1, 1'b1, 6'h34, 0, ignored_handshake_time);
        stop_input();
        settle_dropped_record(native_before);

        // An over-bound declaration is drained for more beats than private
        // storage contains. Saturation must prevent index wrap or publication.
        fire_before = input_fires;
        send_record(300, 6'h35, 1'b0, 1'b1, 1'b1);
        settle_dropped_record(native_before);
        assert (input_fires == fire_before + 6);

        // The exact maximum request uses all four storage banks. Unique bytes
        // in its sparse final beat prove that storage is visible before native
        // publication, and all four input handshakes must remain consecutive.
        fire_before = input_fires;
        send_record(MAX_REQUEST_BYTES, 6'h13, 1'b0, 1'b1, 1'b1);
        wait_for_corrections(5);
        assert (input_fires == fire_before + MAX_REQUEST_BEATS);
        assert (dut.inst_helios_native.request_records == 5);

        // Exercise malformed drain and valid recovery with deterministic
        // pseudo-random source gaps, native stalls, and QSH2 output stalls.
        @(negedge aclk);
        random_backpressure = 1'b1;
        native_before = dut.inst_helios_native.request_records;
        make_record_beat(MAX_REQUEST_BYTES, 6'h36, 0, beat_data);
        drive_beat(beat_data, '1, 1'b0, 6'h36, 2, ignored_handshake_time);
        make_record_beat(MAX_REQUEST_BYTES, 6'h36, 1, beat_data);
        drive_beat(
            beat_data,
            64'hffff_fffe_ffff_ffff,
            1'b0,
            6'h36,
            1,
            ignored_handshake_time
        );
        make_record_beat(MAX_REQUEST_BYTES, 6'h36, 2, beat_data);
        drive_beat(beat_data, '1, 1'b0, 6'h36, 3, ignored_handshake_time);
        make_record_beat(MAX_REQUEST_BYTES, 6'h36, 3, beat_data);
        drive_beat(
            beat_data,
            keep_for_bytes(12),
            1'b1,
            6'h36,
            1,
            ignored_handshake_time
        );
        send_record(80, 6'h16, 1'b1, 1'b1, 1'b0);
        wait_for_corrections(6);
        @(negedge aclk);
        random_backpressure = 1'b0;
        dut.inst_helios_native.request_ready_enable = 1'b1;
        axis_out.tready = 1'b1;
        repeat (3) @(posedge aclk);

        assert (dut.inst_helios_native.request_records == native_before + 1);
        assert (dut.inst_helios_native.request_records == 6);
        assert (correction_records == 6);
        assert (!dut.header_valid);
        assert (!dut.request_capture_valid);
        assert (axis_in.tready);
        assert (!axis_out.tvalid);
        $display(
            "helios_qshell_request_capture_tb: PASS one/two/max back-to-back malformed/drain reset random-stall II1"
        );
        $finish;
    end

    initial begin
        #50000;
        $fatal(1,
            "request capture test timed out: state=%0d native=%0d corrections=%0d input=%0d",
            dut.state,
            dut.inst_helios_native.request_records,
            correction_records,
            input_fires);
    end
endmodule