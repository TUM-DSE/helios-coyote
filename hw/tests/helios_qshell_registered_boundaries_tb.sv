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

package helios_qshell_boundary_values;
    function automatic logic [7:0] request_byte(
        input int record_index,
        input int byte_index
    );
        if (byte_index == 0)
            request_byte = 8'h01;
        else if (byte_index == 1)
            request_byte = 8'h02;
        else
            request_byte = 8'(
                8'h31 * record_index + 8'h17 + 7 * byte_index
            );
    endfunction

    function automatic logic [7:0] response_byte(
        input int record_index,
        input int byte_index
    );
        response_byte = 8'(
            8'h53 * record_index + 8'h29 + 11 * byte_index
        );
    endfunction
endpackage

// A deterministic native producer/consumer used to exercise the QSH2 adapter
// at the exact circuit-level distance bounds. The testbench controls native
// request readiness hierarchically so every held field can be checked.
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
    import helios_qshell_boundary_values::*;

    localparam int MEASUREMENT_BYTES_PER_ROUND =
        (GRID_WIDTH_X * GRID_WIDTH_Z + 7) / 8;
    localparam int REQUEST_BYTES =
        2 + (GRID_WIDTH_U + 1) * MEASUREMENT_BYTES_PER_ROUND;
    localparam int CORRECTION_BITS_PER_ROUND =
        (GRID_WIDTH_X - 1) * GRID_WIDTH_Z +
        ((GRID_WIDTH_X - 1) * GRID_WIDTH_Z + 1) +
        GRID_WIDTH_X * GRID_WIDTH_Z +
        (GRID_WIDTH_X - 2) * GRID_WIDTH_Z +
        ((GRID_WIDTH_X - 2) * GRID_WIDTH_Z - 1) +
        (GRID_WIDTH_U > 3 ? GRID_WIDTH_U - 1 : 0);
    localparam int CORRECTION_BYTES_PER_ROUND =
        (CORRECTION_BITS_PER_ROUND + 7) / 8;
    localparam int RESPONSE_BYTES =
        3 + GRID_WIDTH_U * CORRECTION_BYTES_PER_ROUND;

    logic request_ready_enable = 1'b0;
    logic response_active;
    integer request_offset;
    integer request_records;
    integer response_offset;
    integer response_record;
    integer response_records;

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

    assign axis_in.tready = request_ready_enable && !response_active;

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            response_active <= 1'b0;
            request_offset <= 0;
            request_records <= 0;
            response_offset <= 0;
            response_record <= 0;
            response_records <= 0;
        end else begin
            if (axis_in.tvalid && axis_in.tready) begin
                assert (axis_in.tid == 6'(6'h10 + request_records));
                assert (axis_in.tkeep == keep_for_bytes(
                    REQUEST_BYTES - request_offset
                ));
                assert (axis_in.tlast ==
                    (REQUEST_BYTES - request_offset <= 64));
                for (int lane = 0; lane < 64; lane++) begin
                    if (axis_in.tkeep[lane]) begin
                        assert (axis_in.tdata[lane*8 +: 8] ==
                            request_byte(
                                request_records,
                                request_offset + lane
                            ));
                    end
                end

                if (axis_in.tlast) begin
                    response_active <= 1'b1;
                    response_offset <= 0;
                    response_record <= request_records;
                    request_records <= request_records + 1;
                    request_offset <= 0;
                end else begin
                    request_offset <= request_offset + 64;
                end
            end

            if (axis_out.tvalid && axis_out.tready) begin
                if (axis_out.tlast) begin
                    response_active <= 1'b0;
                    response_offset <= 0;
                    response_records <= response_records + 1;
                end else begin
                    response_offset <= response_offset + 64;
                end
            end
        end
    end

    always_comb begin
        axis_out.tdata = '0;
        axis_out.tkeep = keep_for_bytes(RESPONSE_BYTES - response_offset);
        axis_out.tid = '0;
        axis_out.tlast = RESPONSE_BYTES - response_offset <= 64;
        axis_out.tvalid = response_active;
        for (int lane = 0; lane < 64; lane++) begin
            if (axis_out.tkeep[lane]) begin
                axis_out.tdata[lane*8 +: 8] = response_byte(
                    response_record,
                    response_offset + lane
                );
            end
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

module helios_qshell_registered_boundaries_tb #(
    parameter int CODE_DISTANCE = 9
);
    import helios_qshell_boundary_values::*;

    `include "qshell_abi_generated.svh"
    `include "helios_schema.svh"

    localparam int GRID_WIDTH_X = CODE_DISTANCE + 1;
    localparam int GRID_WIDTH_Z = (CODE_DISTANCE - 1) / 2;
    localparam int GRID_WIDTH_U = CODE_DISTANCE;
    localparam int MEASUREMENT_BYTES_PER_ROUND =
        (GRID_WIDTH_X * GRID_WIDTH_Z + 7) / 8;
    localparam int REQUEST_BYTES =
        2 + (GRID_WIDTH_U + 1) * MEASUREMENT_BYTES_PER_ROUND;
    localparam int CORRECTION_BITS_PER_ROUND =
        (GRID_WIDTH_X - 1) * GRID_WIDTH_Z +
        ((GRID_WIDTH_X - 1) * GRID_WIDTH_Z + 1) +
        GRID_WIDTH_X * GRID_WIDTH_Z +
        (GRID_WIDTH_X - 2) * GRID_WIDTH_Z +
        ((GRID_WIDTH_X - 2) * GRID_WIDTH_Z - 1) +
        (GRID_WIDTH_U > 3 ? GRID_WIDTH_U - 1 : 0);
    localparam int CORRECTION_BYTES_PER_ROUND =
        (CORRECTION_BITS_PER_ROUND + 7) / 8;
    localparam int RESPONSE_BYTES =
        3 + GRID_WIDTH_U * CORRECTION_BYTES_PER_ROUND;
    localparam int NATIVE_REQUEST_BEATS = (REQUEST_BYTES + 63) / 64;
    localparam int CORRECTION_BEATS =
        (QSHELL_HEADER_BYTES + RESPONSE_BYTES + 63) / 64;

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
    integer native_fire_count;
    integer native_fire_cycles [0:31];
    integer native_monitor_record;
    integer native_monitor_beat;
    integer correction_fire_count;
    integer correction_fire_cycles [0:63];
    integer correction_monitor_record;
    integer correction_monitor_beat;
    integer correction_records;
    integer native_response_beat;
    integer previous_native_response_cycle;
    logic [31:0] stall_lfsr;
    logic random_stalls_enabled;
    logic native_request_was_stalled;
    logic [511:0] held_native_request_data;
    logic [63:0] held_native_request_keep;
    logic [5:0] held_native_request_tid;
    logic held_native_request_last;
    logic correction_was_stalled;
    logic [511:0] held_correction_data;
    logic [63:0] held_correction_keep;
    logic [5:0] held_correction_tid;
    logic held_correction_last;

    always #2 aclk = ~aclk;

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

    function automatic logic [QSHELL_HEADER_BYTES*8-1:0] syndrome_header(
        input int payload_bytes,
        input int record_index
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
                32'h1000_0000 + record_index;
            header[QSHELL_ROUND_ID_LSB +: QSHELL_ROUND_ID_W] =
                32'h2000_0000 + record_index;
            header[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] =
                HELIOS_SCHEMA_PHENOM_SYNDROME;
            header[
                QSHELL_SOURCE_ENDPOINT_ID_LSB +:
                    QSHELL_SOURCE_ENDPOINT_ID_W
            ] = 32'h3000_0000 + record_index;
            header[
                QSHELL_DESTINATION_ENDPOINT_ID_LSB +:
                    QSHELL_DESTINATION_ENDPOINT_ID_W
            ] = 32'h4000_0000 + record_index;
            header[
                QSHELL_ROUTE_CAPABILITY_ID_LSB +:
                    QSHELL_ROUTE_CAPABILITY_ID_W
            ] = 32'h5000_0000 + record_index;
            header[QSHELL_ROUTE_VERSION_LSB +: QSHELL_ROUTE_VERSION_W] =
                32'h6000_0000 + record_index;
            header[
                QSHELL_RECORD_SEQUENCE_LSB +: QSHELL_RECORD_SEQUENCE_W
            ] = 32'h7000_0000 + record_index;
            syndrome_header = header;
        end
    endfunction

    function automatic logic [QSHELL_HEADER_BYTES*8-1:0] correction_header(
        input int record_index
    );
        logic [QSHELL_HEADER_BYTES*8-1:0] header;
        begin
            header = syndrome_header(REQUEST_BYTES, record_index);
            header[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W] =
                QSHELL_CLASS_CORRECTION;
            header[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W] =
                32'(RESPONSE_BYTES);
            header[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] =
                HELIOS_SCHEMA_SPARSE_CORRECTION;
            header[
                QSHELL_SOURCE_ENDPOINT_ID_LSB +:
                    QSHELL_SOURCE_ENDPOINT_ID_W
            ] = 32'h4000_0000 + record_index;
            header[
                QSHELL_DESTINATION_ENDPOINT_ID_LSB +:
                    QSHELL_DESTINATION_ENDPOINT_ID_W
            ] = 32'h3000_0000 + record_index;
            header[
                QSHELL_RECORD_SEQUENCE_LSB +: QSHELL_RECORD_SEQUENCE_W
            ] = '0;
            correction_header = header;
        end
    endfunction

    task automatic check_correction_beat(
        input int record_index,
        input int beat_index
    );
        logic [QSHELL_HEADER_BYTES*8-1:0] expected_header;
        logic [7:0] expected_byte;
        integer total_bytes;
        integer global_byte;
        begin
            expected_header = correction_header(record_index);
            total_bytes = QSHELL_HEADER_BYTES + RESPONSE_BYTES;
            assert (axis_out.tkeep == keep_for_bytes(
                total_bytes - beat_index * 64
            ));
            assert (axis_out.tlast == (beat_index == CORRECTION_BEATS - 1));
            assert (axis_out.tid == 6'(6'h10 + record_index));

            for (int lane = 0; lane < 64; lane++) begin
                if (axis_out.tkeep[lane]) begin
                    global_byte = beat_index * 64 + lane;
                    if (global_byte < QSHELL_HEADER_BYTES)
                        expected_byte = expected_header[global_byte*8 +: 8];
                    else
                        expected_byte = response_byte(
                            record_index,
                            global_byte - QSHELL_HEADER_BYTES
                        );
                    assert (axis_out.tdata[lane*8 +: 8] == expected_byte);
                end
            end
        end
    endtask

    always @(negedge aclk) begin
        if (aresetn && random_stalls_enabled) begin
            stall_lfsr = {
                stall_lfsr[30:0],
                stall_lfsr[31] ^ stall_lfsr[21] ^
                    stall_lfsr[1] ^ stall_lfsr[0]
            };
            dut.inst_helios_native.request_ready_enable =
                stall_lfsr[0] || stall_lfsr[7];
            axis_out.tready = stall_lfsr[2] || stall_lfsr[11];
        end
    end

    always @(posedge aclk) begin
        if (!aresetn) begin
            cycle_number = 0;
            native_fire_count = 0;
            native_monitor_record = 0;
            native_monitor_beat = 0;
            correction_fire_count = 0;
            correction_monitor_record = 0;
            correction_monitor_beat = 0;
            correction_records = 0;
            native_response_beat = 0;
            previous_native_response_cycle = -1;
            native_request_was_stalled = 1'b0;
            correction_was_stalled = 1'b0;
        end else begin
            cycle_number = cycle_number + 1;

            if (native_request_was_stalled) begin
                assert (dut.helios_axis_in.tvalid);
                assert (dut.helios_axis_in.tdata == held_native_request_data);
                assert (dut.helios_axis_in.tkeep == held_native_request_keep);
                assert (dut.helios_axis_in.tid == held_native_request_tid);
                assert (dut.helios_axis_in.tlast == held_native_request_last);
            end
            native_request_was_stalled = dut.helios_axis_in.tvalid &&
                !dut.helios_axis_in.tready;
            if (native_request_was_stalled) begin
                held_native_request_data = dut.helios_axis_in.tdata;
                held_native_request_keep = dut.helios_axis_in.tkeep;
                held_native_request_tid = dut.helios_axis_in.tid;
                held_native_request_last = dut.helios_axis_in.tlast;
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

            if (dut.helios_axis_out.tvalid &&
                dut.helios_axis_out.tready) begin
                if (native_response_beat != 0)
                    assert (cycle_number ==
                        previous_native_response_cycle + 1);
                previous_native_response_cycle = cycle_number;
                if (dut.helios_axis_out.tlast) begin
                    native_response_beat = 0;
                    previous_native_response_cycle = -1;
                end else begin
                    native_response_beat = native_response_beat + 1;
                end
            end

            if (dut.helios_axis_in.tvalid && dut.helios_axis_in.tready) begin
                native_fire_cycles[native_fire_count] = cycle_number;
                native_fire_count = native_fire_count + 1;
                if (dut.helios_axis_in.tlast) begin
                    native_monitor_record = native_monitor_record + 1;
                    native_monitor_beat = 0;
                end else begin
                    native_monitor_beat = native_monitor_beat + 1;
                end
            end

            if (axis_out.tvalid && axis_out.tready) begin
                check_correction_beat(
                    correction_monitor_record,
                    correction_monitor_beat
                );
                correction_fire_cycles[correction_fire_count] = cycle_number;
                correction_fire_count = correction_fire_count + 1;
                if (axis_out.tlast) begin
                    correction_monitor_record = correction_monitor_record + 1;
                    correction_monitor_beat = 0;
                    correction_records = correction_records + 1;
                end else begin
                    correction_monitor_beat = correction_monitor_beat + 1;
                end
            end

            // No QSH2 prefix may escape while a native response record is
            // incomplete, even when its beats arrive on consecutive cycles.
            if (dut.helios_axis_out.tvalid &&
                !dut.helios_axis_out.tlast)
                assert (!axis_out.tvalid);
        end
    end

    task automatic send_record(
        input int payload_bytes,
        input int record_index,
        input bit pause_before_final
    );
        logic [511:0] beat_data;
        logic [QSHELL_HEADER_BYTES*8-1:0] header;
        integer beat_count;
        integer total_bytes;
        integer global_byte;
        integer previous_handshake_time;
        begin
            header = syndrome_header(payload_bytes, record_index);
            total_bytes = QSHELL_HEADER_BYTES + payload_bytes;
            beat_count = (total_bytes + 63) / 64;
            previous_handshake_time = -1;

            for (int beat = 0; beat < beat_count; beat++) begin
                if (pause_before_final && beat == beat_count - 1) begin
                    @(negedge aclk);
                    axis_in.tvalid = 1'b0;
                    repeat (3) begin
                        @(posedge aclk);
                        assert (!dut.helios_axis_in.tvalid);
                        assert (!axis_out.tvalid);
                    end
                end

                @(negedge aclk);
                beat_data = '0;
                if (beat == 0)
                    beat_data[QSHELL_HEADER_BYTES*8-1:0] = header;
                for (int lane = 0; lane < 64; lane++) begin
                    global_byte = beat * 64 + lane;
                    if (global_byte >= QSHELL_HEADER_BYTES &&
                        global_byte < total_bytes)
                        beat_data[lane*8 +: 8] = request_byte(
                            record_index,
                            global_byte - QSHELL_HEADER_BYTES
                        );
                end
                axis_in.tdata = beat_data;
                axis_in.tkeep = keep_for_bytes(total_bytes - beat * 64);
                axis_in.tlast = beat == beat_count - 1;
                axis_in.tid = 6'(6'h10 + record_index);
                axis_in.tvalid = 1'b1;
                do @(posedge aclk); while (!axis_in.tready);
                if (!pause_before_final && previous_handshake_time >= 0)
                    assert ($time - previous_handshake_time == 4);
                previous_handshake_time = $time;
            end

            @(negedge aclk);
            axis_in.tvalid = 1'b0;
        end
    endtask

    task automatic assert_native_held(input int cycles);
        logic [511:0] held_data;
        logic [63:0] held_keep;
        logic [5:0] held_tid;
        logic held_last;
        begin
            wait (dut.helios_axis_in.tvalid);
            held_data = dut.helios_axis_in.tdata;
            held_keep = dut.helios_axis_in.tkeep;
            held_tid = dut.helios_axis_in.tid;
            held_last = dut.helios_axis_in.tlast;
            repeat (cycles) begin
                @(posedge aclk);
                assert (dut.helios_axis_in.tvalid);
                assert (!dut.helios_axis_in.tready);
                assert (dut.helios_axis_in.tdata == held_data);
                assert (dut.helios_axis_in.tkeep == held_keep);
                assert (dut.helios_axis_in.tid == held_tid);
                assert (dut.helios_axis_in.tlast == held_last);
            end
        end
    endtask

    task automatic assert_correction_held(input int cycles);
        logic [511:0] held_data;
        logic [63:0] held_keep;
        logic [5:0] held_tid;
        logic held_last;
        begin
            wait (axis_out.tvalid);
            held_data = axis_out.tdata;
            held_keep = axis_out.tkeep;
            held_tid = axis_out.tid;
            held_last = axis_out.tlast;
            repeat (cycles) begin
                @(posedge aclk);
                assert (axis_out.tvalid);
                assert (!axis_out.tready);
                assert (axis_out.tdata == held_data);
                assert (axis_out.tkeep == held_keep);
                assert (axis_out.tid == held_tid);
                assert (axis_out.tlast == held_last);
            end
        end
    endtask

    integer native_start;
    integer correction_start;

    initial begin
        assert (CODE_DISTANCE == 9 || CODE_DISTANCE == 13);
        assert (REQUEST_BYTES == (CODE_DISTANCE == 9 ? 52 : 156));
        assert (RESPONSE_BYTES == (CODE_DISTANCE == 9 ? 210 : 653));

        axis_in.tdata = '0;
        axis_in.tkeep = '0;
        axis_in.tid = '0;
        axis_in.tlast = 1'b0;
        axis_in.tvalid = 1'b0;
        axis_out.tready = 1'b0;
        stall_lfsr = CODE_DISTANCE == 9 ? 32'h91e1_0da5 : 32'hd13c_0ffe;
        random_stalls_enabled = 1'b0;

        repeat (3) @(posedge aclk);
        @(negedge aclk);
        aresetn = 1'b1;
        dut.inst_helios_native.request_ready_enable = 1'b1;
        @(posedge aclk);

        // A record one byte beyond the distance-specific bound is discarded
        // completely and never becomes a native prefix.
        send_record(REQUEST_BYTES + 1, 2, 1'b0);
        repeat (3) @(posedge aclk);
        assert (dut.inst_helios_native.request_records == 0);
        assert (!dut.helios_axis_in.tvalid);
        assert (!axis_out.tvalid);

        // First exact-bound record: pause before its final QSH2 beat, stall the
        // held first native beat and (for d13) its second beat, then stall two
        // separately prebuilt correction beats.
        dut.inst_helios_native.request_ready_enable = 1'b0;
        native_start = native_fire_count;
        correction_start = correction_fire_count;
        send_record(REQUEST_BYTES, 0, 1'b1);
        assert_native_held(3);
        @(negedge aclk);
        dut.inst_helios_native.request_ready_enable = 1'b1;
        wait (native_fire_count == native_start + 1);

        if (NATIVE_REQUEST_BEATS > 1) begin
            @(negedge aclk);
            dut.inst_helios_native.request_ready_enable = 1'b0;
            assert_native_held(2);
            @(negedge aclk);
            dut.inst_helios_native.request_ready_enable = 1'b1;
        end

        wait (dut.inst_helios_native.request_records == 1);
        assert_correction_held(3);
        @(negedge aclk);
        axis_out.tready = 1'b1;
        wait (correction_fire_count == correction_start + 1);

        if (CORRECTION_BEATS > 1) begin
            @(negedge aclk);
            axis_out.tready = 1'b0;
            assert_correction_held(2);
            @(negedge aclk);
            axis_out.tready = 1'b1;
        end

        wait (correction_records == 1);
        @(negedge aclk);
        axis_out.tready = 1'b0;
        assert (native_fire_count - native_start == NATIVE_REQUEST_BEATS);
        assert (correction_fire_count - correction_start == CORRECTION_BEATS);

        // Second exact-bound record: every QSH2 input beat, native request
        // beat, and correction beat handshakes on consecutive cycles. This
        // proves one-beat/cycle replacement after each registered fill.
        dut.inst_helios_native.request_ready_enable = 1'b1;
        axis_out.tready = 1'b1;
        native_start = native_fire_count;
        correction_start = correction_fire_count;
        send_record(REQUEST_BYTES, 1, 1'b0);
        wait (correction_records == 2);
        @(negedge aclk);
        axis_out.tready = 1'b0;

        assert (native_fire_count - native_start == NATIVE_REQUEST_BEATS);
        assert (correction_fire_count - correction_start == CORRECTION_BEATS);
        for (int beat = 1; beat < NATIVE_REQUEST_BEATS; beat++) begin
            assert (native_fire_cycles[native_start + beat] ==
                native_fire_cycles[native_start + beat - 1] + 1);
        end
        for (int beat = 1; beat < CORRECTION_BEATS; beat++) begin
            assert (correction_fire_cycles[correction_start + beat] ==
                correction_fire_cycles[correction_start + beat - 1] + 1);
        end

        assert (dut.inst_helios_native.request_records == 2);
        assert (dut.inst_helios_native.response_records == 2);

        // A third exact-bound record uses deterministic pseudo-random native
        // request and QSH2 correction backpressure. Every stalled beat remains
        // stable and every native response still enters on consecutive cycles.
        @(negedge aclk);
        random_stalls_enabled = 1'b1;
        native_start = native_fire_count;
        correction_start = correction_fire_count;
        send_record(REQUEST_BYTES, 2, 1'b0);
        wait (correction_records == 3);
        @(negedge aclk);
        random_stalls_enabled = 1'b0;
        dut.inst_helios_native.request_ready_enable = 1'b1;
        axis_out.tready = 1'b0;

        assert (native_fire_count - native_start == NATIVE_REQUEST_BEATS);
        assert (correction_fire_count - correction_start == CORRECTION_BEATS);
        assert (dut.inst_helios_native.request_records == 3);
        assert (dut.inst_helios_native.response_records == 3);
        assert (!dut.header_valid);
        assert (axis_in.tready);
        $display(
            "helios_qshell_registered_boundaries_tb: PASS d%0d request=%0d response=%0d randomized-stalls",
            CODE_DISTANCE,
            REQUEST_BYTES,
            RESPONSE_BYTES
        );
        $finish;
    end

    initial begin
        #20000;
        $fatal(1,
            "registered boundary test timed out: d=%0d state=%0d native=%0d correction=%0d",
            CODE_DISTANCE,
            dut.state,
            native_fire_count,
            correction_fire_count);
    end
endmodule
