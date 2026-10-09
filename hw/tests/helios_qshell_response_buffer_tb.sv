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

package helios_qshell_response_buffer_values;
    function automatic int response_bytes(input int record_index);
        case (record_index)
            0: response_bytes = 64;
            1: response_bytes = 65;
            2: response_bytes = 69;
            3: response_bytes = 66;
            4: response_bytes = 654;
            default: response_bytes = 64;
        endcase
    endfunction

    function automatic logic [7:0] request_byte(
        input int record_index,
        input int byte_index
    );
        if (byte_index == 0)
            request_byte = 8'h01;
        else if (byte_index == 1)
            request_byte = 8'h02;
        else
            request_byte = 8'(8'h37 * record_index + 13 * byte_index);
    endfunction

    function automatic logic [7:0] response_byte(
        input int record_index,
        input int byte_index
    );
        response_byte = 8'(8'h59 * record_index + 17 * byte_index);
    endfunction
endpackage

// The fourth response has a sparse terminal keep and the fifth is one byte
// over the configured d13 bound. Both records must be drained without exposing
// a correction prefix; the following legal record proves isolation recovery.
module helios_coyote_wrapper #(
    parameter int GRID_WIDTH_X = 14,
    parameter int GRID_WIDTH_Z = 6,
    parameter int GRID_WIDTH_U = 13,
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
    import helios_qshell_response_buffer_values::*;

    localparam int MEASUREMENT_BYTES_PER_ROUND =
        (GRID_WIDTH_X * GRID_WIDTH_Z + 7) / 8;
    localparam int REQUEST_BYTES =
        2 + (GRID_WIDTH_U + 1) * MEASUREMENT_BYTES_PER_ROUND;

    logic request_ready_enable;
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
                assert (axis_in.tid == 6'(6'h08 + request_records));
                assert (axis_in.tkeep == keep_for_bytes(
                    REQUEST_BYTES - request_offset
                ));
                assert (axis_in.tlast ==
                    (REQUEST_BYTES - request_offset <= 64));
                for (int lane = 0; lane < 64; lane++) begin
                    if (axis_in.tkeep[lane]) begin
                        assert (axis_in.tdata[lane*8 +: 8] == request_byte(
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
        axis_out.tkeep = keep_for_bytes(
            response_bytes(response_record) - response_offset
        );
        axis_out.tid = 6'h2d;
        axis_out.tlast =
            response_bytes(response_record) - response_offset <= 64;
        axis_out.tvalid = response_active;

        if (response_record == 3 && response_offset != 0) begin
            axis_out.tkeep = 64'h0000_0000_0000_0005;
        end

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

module helios_qshell_response_buffer_tb;
    import helios_qshell_response_buffer_values::*;

    `include "qshell_abi_generated.svh"
    `include "helios_schema.svh"

    localparam int GRID_WIDTH_X = 14;
    localparam int GRID_WIDTH_Z = 6;
    localparam int GRID_WIDTH_U = 13;
    localparam int MEASUREMENT_BYTES_PER_ROUND =
        (GRID_WIDTH_X * GRID_WIDTH_Z + 7) / 8;
    localparam int REQUEST_BYTES =
        2 + (GRID_WIDTH_U + 1) * MEASUREMENT_BYTES_PER_ROUND;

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
    integer native_response_records;
    integer native_response_beats;
    integer previous_native_fire_cycle;
    integer correction_records;
    integer correction_record;
    integer correction_beat;
    logic [31:0] stall_lfsr;
    logic random_stalls_enabled;
    logic output_was_stalled;
    logic [511:0] held_output_data;
    logic [63:0] held_output_keep;
    logic [5:0] held_output_tid;
    logic held_output_last;
    logic native_request_was_stalled;
    logic [511:0] held_native_request_data;
    logic [63:0] held_native_request_keep;
    logic [5:0] held_native_request_tid;
    logic held_native_request_last;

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
                32'(REQUEST_BYTES);
            header[QSHELL_CONTEXT_ID_LSB +: QSHELL_CONTEXT_ID_W] =
                32'h1100_0000 + record_index;
            header[QSHELL_ROUND_ID_LSB +: QSHELL_ROUND_ID_W] =
                32'h2200_0000 + record_index;
            header[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] =
                HELIOS_SCHEMA_PHENOM_SYNDROME;
            header[
                QSHELL_SOURCE_ENDPOINT_ID_LSB +:
                    QSHELL_SOURCE_ENDPOINT_ID_W
            ] = 32'h3300_0000 + record_index;
            header[
                QSHELL_DESTINATION_ENDPOINT_ID_LSB +:
                    QSHELL_DESTINATION_ENDPOINT_ID_W
            ] = 32'h4400_0000 + record_index;
            header[
                QSHELL_ROUTE_CAPABILITY_ID_LSB +:
                    QSHELL_ROUTE_CAPABILITY_ID_W
            ] = 32'h5500_0000 + record_index;
            header[QSHELL_ROUTE_VERSION_LSB +: QSHELL_ROUTE_VERSION_W] =
                32'h6600_0000 + record_index;
            header[
                QSHELL_RECORD_SEQUENCE_LSB +: QSHELL_RECORD_SEQUENCE_W
            ] = 32'h7700_0000 + record_index;
            syndrome_header = header;
        end
    endfunction

    function automatic logic [QSHELL_HEADER_BYTES*8-1:0] correction_header(
        input int record_index
    );
        logic [QSHELL_HEADER_BYTES*8-1:0] header;
        begin
            header = syndrome_header(record_index);
            header[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W] =
                QSHELL_CLASS_CORRECTION;
            header[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W] =
                32'(response_bytes(record_index));
            header[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] =
                HELIOS_SCHEMA_SPARSE_CORRECTION;
            header[
                QSHELL_SOURCE_ENDPOINT_ID_LSB +:
                    QSHELL_SOURCE_ENDPOINT_ID_W
            ] = 32'h4400_0000 + record_index;
            header[
                QSHELL_DESTINATION_ENDPOINT_ID_LSB +:
                    QSHELL_DESTINATION_ENDPOINT_ID_W
            ] = 32'h3300_0000 + record_index;
            header[
                QSHELL_RECORD_SEQUENCE_LSB +: QSHELL_RECORD_SEQUENCE_W
            ] = '0;
            correction_header = header;
        end
    endfunction

    function automatic int expected_record(input int output_index);
        case (output_index)
            0: expected_record = 0;
            1: expected_record = 1;
            2: expected_record = 2;
            default: expected_record = 5;
        endcase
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
            total_bytes = QSHELL_HEADER_BYTES + response_bytes(record_index);
            assert (axis_out.tkeep == keep_for_bytes(
                total_bytes - beat_index * 64
            ));
            assert (axis_out.tlast ==
                (total_bytes - beat_index * 64 <= 64));
            assert (axis_out.tid == 6'(6'h08 + record_index));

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

    task automatic send_record(input int record_index);
        logic [511:0] beat_data;
        logic [QSHELL_HEADER_BYTES*8-1:0] header;
        integer total_bytes;
        integer beat_count;
        integer global_byte;
        begin
            header = syndrome_header(record_index);
            total_bytes = QSHELL_HEADER_BYTES + REQUEST_BYTES;
            beat_count = (total_bytes + 63) / 64;
            for (int beat = 0; beat < beat_count; beat++) begin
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
                axis_in.tid = 6'(6'h08 + record_index);
                axis_in.tlast = beat == beat_count - 1;
                axis_in.tvalid = 1'b1;
                do @(posedge aclk); while (!axis_in.tready);
            end
            @(negedge aclk);
            axis_in.tvalid = 1'b0;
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
                stall_lfsr[0] || stall_lfsr[5];
            axis_out.tready = stall_lfsr[2] || stall_lfsr[9];
        end
    end

    always @(posedge aclk) begin
        if (!aresetn) begin
            cycle_number = 0;
            native_response_records = 0;
            native_response_beats = 0;
            previous_native_fire_cycle = -1;
            correction_records = 0;
            correction_record = 0;
            correction_beat = 0;
            output_was_stalled = 1'b0;
            native_request_was_stalled = 1'b0;
        end else begin
            cycle_number = cycle_number + 1;

            if (output_was_stalled) begin
                assert (axis_out.tvalid);
                assert (axis_out.tdata == held_output_data);
                assert (axis_out.tkeep == held_output_keep);
                assert (axis_out.tid == held_output_tid);
                assert (axis_out.tlast == held_output_last);
            end
            output_was_stalled = axis_out.tvalid && !axis_out.tready;
            if (output_was_stalled) begin
                held_output_data = axis_out.tdata;
                held_output_keep = axis_out.tkeep;
                held_output_tid = axis_out.tid;
                held_output_last = axis_out.tlast;
            end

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

            if (dut.helios_axis_out.tvalid &&
                dut.helios_axis_out.tready) begin
                if (native_response_beats != 0)
                    assert (cycle_number ==
                        previous_native_fire_cycle + 1);
                previous_native_fire_cycle = cycle_number;
                native_response_beats = native_response_beats + 1;
                if (dut.helios_axis_out.tlast) begin
                    assert (native_response_beats ==
                        (response_bytes(native_response_records) + 63) / 64);
                    native_response_records = native_response_records + 1;
                    native_response_beats = 0;
                    previous_native_fire_cycle = -1;
                end
            end

            if (axis_out.tvalid && axis_out.tready) begin
                correction_record = expected_record(correction_records);
                check_correction_beat(correction_record, correction_beat);
                if (axis_out.tlast) begin
                    correction_records = correction_records + 1;
                    correction_beat = 0;
                end else begin
                    correction_beat = correction_beat + 1;
                end
            end

            if (dut.helios_axis_out.tvalid &&
                !dut.helios_axis_out.tlast)
                assert (!axis_out.tvalid);
        end
    end

    initial begin
        assert (REQUEST_BYTES == 156);

        axis_in.tdata = '0;
        axis_in.tkeep = '0;
        axis_in.tid = '0;
        axis_in.tlast = 1'b0;
        axis_in.tvalid = 1'b0;
        axis_out.tready = 1'b0;
        stall_lfsr = 32'h6d2b_79f5;
        random_stalls_enabled = 1'b0;
        dut.inst_helios_native.request_ready_enable = 1'b0;

        repeat (3) @(posedge aclk);
        @(negedge aclk);
        aresetn = 1'b1;
        random_stalls_enabled = 1'b1;

        for (int record_index = 0; record_index < 6; record_index++)
            send_record(record_index);

        wait (dut.inst_helios_native.response_records == 6);
        wait (correction_records == 4);
        @(negedge aclk);
        random_stalls_enabled = 1'b0;
        dut.inst_helios_native.request_ready_enable = 1'b1;
        axis_out.tready = 1'b1;
        repeat (3) @(posedge aclk);

        assert (native_response_records == 6);
        assert (dut.inst_helios_native.request_records == 6);
        assert (dut.inst_helios_native.response_records == 6);
        assert (correction_records == 4);
        assert (!dut.header_valid);
        assert (!axis_out.tvalid);
        assert (axis_in.tready);
        $display(
            "helios_qshell_response_buffer_tb: PASS exact=64/65/69 malformed=66 over-bound=654"
        );
        $finish;
    end

    initial begin
        #30000;
        $fatal(1,
            "response buffer test timed out: state=%0d native_records=%0d corrections=%0d",
            dut.state,
            native_response_records,
            correction_records);
    end
endmodule
