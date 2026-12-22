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

`include "helios_qshell_wrapper.sv"

module helios_qshell_real_d9_behavior_tb;
    `include "qshell_abi_generated.svh"
    `include "helios_schema.svh"

    localparam int GRID_WIDTH_X = 10;
    localparam int GRID_WIDTH_Z = 4;
    localparam int GRID_WIDTH_U = 9;
    localparam int AXIS_BYTES = 64;
    localparam int QSH_HEADER_BYTES = 48;
    localparam int PU_COUNT_PER_ROUND = GRID_WIDTH_X * GRID_WIDTH_Z;
    localparam int BYTES_PER_ROUND = (PU_COUNT_PER_ROUND + 7) >> 3;
    localparam int NATIVE_REQUEST_BYTES = 2 + GRID_WIDTH_U * BYTES_PER_ROUND;
    localparam int NS_ERROR_COUNT_PER_ROUND = (GRID_WIDTH_X - 1) * GRID_WIDTH_Z;
    localparam int EW_ERROR_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND + 1;
    localparam int UD_ERROR_COUNT_PER_ROUND = GRID_WIDTH_X * GRID_WIDTH_Z;
    localparam int DIAG_NS_ERROR_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND - GRID_WIDTH_Z;
    localparam int DIAG_EW_ERROR_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND - (GRID_WIDTH_Z + 1);
    localparam int DIAG_HOOK_ERROR_COUNT_PER_ROUND =
        (GRID_WIDTH_X - 2) * (GRID_WIDTH_Z - 1);
    localparam int CORRECTION_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND +
        EW_ERROR_COUNT_PER_ROUND + UD_ERROR_COUNT_PER_ROUND +
        DIAG_NS_ERROR_COUNT_PER_ROUND + DIAG_EW_ERROR_COUNT_PER_ROUND +
        DIAG_HOOK_ERROR_COUNT_PER_ROUND;
    localparam int CORRECTION_BYTES = (CORRECTION_COUNT_PER_ROUND + 7) >> 3;
    localparam int NATIVE_RESPONSE_BYTES = 3 + GRID_WIDTH_U * CORRECTION_BYTES;
    localparam int QSH_RESPONSE_BYTES = QSH_HEADER_BYTES + NATIVE_RESPONSE_BYTES;
    localparam int DIRECT_HOOK_CORRECTION_BIT = NS_ERROR_COUNT_PER_ROUND +
        EW_ERROR_COUNT_PER_ROUND + UD_ERROR_COUNT_PER_ROUND +
        DIAG_NS_ERROR_COUNT_PER_ROUND + DIAG_EW_ERROR_COUNT_PER_ROUND;
    localparam int DIRECT_HOOK_SERIALIZED_BYTE =
        (CORRECTION_COUNT_PER_ROUND - 1 - DIRECT_HOOK_CORRECTION_BIT) / 8;
    localparam int DIRECT_HOOK_SERIALIZED_BIT = DIRECT_HOOK_CORRECTION_BIT % 8;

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

    logic [7:0] payload_bytes [0:NATIVE_REQUEST_BYTES-1];
    logic [7:0] response_bytes [0:QSH_RESPONSE_BYTES-1];
    int response_count = 0;
    int cycle = 0;
    int input_fire_count = 0;
    int max_consecutive_input_beats = 0;
    int consecutive_input_beats = 0;
    int last_input_fire_cycle = -2;
    bit holding_output = 1'b0;
    logic [511:0] held_tdata = '0;
    logic [63:0] held_tkeep = '0;
    logic [5:0] held_tid = '0;
    logic held_tlast = 1'b0;

    helios_qshell_wrapper #(
        .GRID_WIDTH_X(GRID_WIDTH_X),
        .GRID_WIDTH_Z(GRID_WIDTH_Z),
        .GRID_WIDTH_U(GRID_WIDTH_U),
        .TX_FLUSH_IDLE_CYCLES(8)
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

    always @(posedge aclk) begin
        cycle <= cycle + 1;
        if (axis_in.tvalid && axis_in.tready) begin
            input_fire_count <= input_fire_count + 1;
            if (last_input_fire_cycle == cycle - 1)
                consecutive_input_beats <= consecutive_input_beats + 1;
            else
                consecutive_input_beats <= 1;
            if ((last_input_fire_cycle == cycle - 1 ? consecutive_input_beats + 1 : 1) >
                max_consecutive_input_beats)
                max_consecutive_input_beats <=
                    (last_input_fire_cycle == cycle - 1 ? consecutive_input_beats + 1 : 1);
            last_input_fire_cycle <= cycle;
        end

        if (aresetn && axis_out.tvalid && !axis_out.tready) begin
            if (holding_output &&
                (axis_out.tdata !== held_tdata || axis_out.tkeep !== held_tkeep ||
                 axis_out.tid !== held_tid || axis_out.tlast !== held_tlast))
                $fatal(1, "QSH2 response beat changed while stalled");
            holding_output <= 1'b1;
            held_tdata <= axis_out.tdata;
            held_tkeep <= axis_out.tkeep;
            held_tid <= axis_out.tid;
            held_tlast <= axis_out.tlast;
        end else if (axis_out.tvalid && axis_out.tready) begin
            holding_output <= 1'b0;
        end
    end

    task automatic tick;
        @(posedge aclk);
        #1;
    endtask

    task automatic drive_response_ready(input int salt);
        axis_out.tready = ((cycle + salt) % 3 != 1) && ((cycle + 2 * salt) % 7 != 4);
    endtask

    function automatic logic [63:0] keep_for_bytes(input int bytes);
        logic [63:0] keep;
        begin
            keep = '0;
            for (int lane = 0; lane < AXIS_BYTES; lane++)
                if (lane < bytes) keep[lane] = 1'b1;
            keep_for_bytes = keep;
        end
    endfunction

    task automatic set_measurement(input int k, input int i, input int j);
        int bit_index;
        int byte_index;
        begin
            bit_index = i * GRID_WIDTH_Z + j;
            byte_index = 2 + k * BYTES_PER_ROUND + bit_index / 8;
            payload_bytes[byte_index][bit_index % 8] = 1'b1;
        end
    endtask

    task automatic make_payload(input int kind);
        for (int idx = 0; idx < NATIVE_REQUEST_BYTES; idx++)
            payload_bytes[idx] = 8'h00;
        payload_bytes[0] = 8'h01;
        payload_bytes[1] = 8'h02;
        if (kind == 1) begin
            set_measurement(0, 1, 0);
            set_measurement(1, 1, 1);
        end else if (kind == 2) begin
            set_measurement(2, 0, 0);
            set_measurement(2, 1, 0);
            set_measurement(4, 3, 2);
            set_measurement(5, 3, 2);
        end
    endtask

    task automatic put_request_payload_byte(inout logic [511:0] beat,
                                            input int payload_index,
                                            input logic [7:0] value);
        int absolute_byte;
        begin
            absolute_byte = QSH_HEADER_BYTES + payload_index;
            if (absolute_byte >= 64)
                absolute_byte -= 64;
            beat[absolute_byte * 8 +: 8] = value;
        end
    endtask

    task automatic make_header(output logic [511:0] beat,
                               input int payload_count,
                               input int source_endpoint,
                               input int destination_endpoint);
        begin
            beat = '0;
            beat[QSHELL_MAGIC_LSB +: QSHELL_MAGIC_W] = QSHELL_MAGIC;
            beat[QSHELL_ABI_VERSION_LSB +: QSHELL_ABI_VERSION_W] = QSHELL_ABI_VERSION[7:0];
            beat[QSHELL_RECORD_CLASS_LSB +: QSHELL_RECORD_CLASS_W] = QSHELL_CLASS_SYNDROME;
            beat[QSHELL_FLAGS_LSB +: QSHELL_FLAGS_W] = QSHELL_FLAG_END_OF_ROUND;
            beat[QSHELL_HEADER_BYTES_LSB +: QSHELL_HEADER_BYTES_W] = QSHELL_HEADER_BYTES[15:0];
            beat[QSHELL_PAYLOAD_BYTES_LSB +: QSHELL_PAYLOAD_BYTES_W] = payload_count;
            beat[QSHELL_SCHEMA_ID_LSB +: QSHELL_SCHEMA_ID_W] = HELIOS_SCHEMA_PHENOM_SYNDROME;
            beat[QSHELL_SOURCE_ENDPOINT_ID_LSB +: QSHELL_SOURCE_ENDPOINT_ID_W] = source_endpoint;
            beat[QSHELL_DESTINATION_ENDPOINT_ID_LSB +: QSHELL_DESTINATION_ENDPOINT_ID_W] = destination_endpoint;
        end
    endtask

    task automatic send_beat(input logic [511:0] data,
                             input logic [63:0] keep,
                             input logic last,
                             input logic [5:0] tid,
                             input int salt);
        int timeout_cycles;
        begin
            timeout_cycles = 0;
            @(negedge aclk);
            axis_in.tdata = data;
            axis_in.tkeep = keep;
            axis_in.tlast = last;
            axis_in.tid = tid;
            axis_in.tvalid = 1'b1;
            while (!axis_in.tready) begin
                drive_response_ready(salt);
                tick();
                timeout_cycles++;
                if (timeout_cycles > 200)
                    $fatal(1, "QSH2 d9 input beat did not become ready");
                @(negedge aclk);
            end
            drive_response_ready(salt);
            tick();
            @(negedge aclk);
            axis_in.tvalid = 1'b0;
            axis_in.tdata = '0;
            axis_in.tkeep = '0;
            axis_in.tlast = 1'b0;
        end
    endtask

    task automatic send_record(input int kind, input logic [5:0] tid, input int salt);
        logic [511:0] first;
        logic [511:0] second;
        begin
            make_payload(kind);
            make_header(first, NATIVE_REQUEST_BYTES, 32'h1000 + 32'(tid), 32'h2000 + 32'(tid));
            second = '0;
            for (int idx = 0; idx < NATIVE_REQUEST_BYTES; idx++) begin
                if (QSH_HEADER_BYTES + idx < 64)
                    put_request_payload_byte(first, idx, payload_bytes[idx]);
                else
                    put_request_payload_byte(second, idx, payload_bytes[idx]);
            end
            send_beat(first, '1, 1'b0, tid, salt);
            send_beat(second, keep_for_bytes(QSH_HEADER_BYTES + NATIVE_REQUEST_BYTES - 64),
                      1'b1, tid, salt);
        end
    endtask

    task automatic wait_ingress_idle(input string label);
        int timeout_cycles;
        begin
            timeout_cycles = 0;
            while (!axis_in.tready || axis_out.tvalid) begin
                @(negedge aclk);
                axis_out.tready = 1'b0;
                tick();
                timeout_cycles++;
                if (timeout_cycles > 300)
                    $fatal(1, "%s did not return to an idle ingress boundary", label);
            end
        end
    endtask

    task automatic collect_response(input string label,
                                    input logic [5:0] tid,
                                    input int salt);
        int timeout_cycles;
        int beat_payload_bytes;
        bit saw_last;
        begin
            timeout_cycles = 0;
            response_count = 0;
            saw_last = 1'b0;
            while (!saw_last) begin
                @(negedge aclk);
                drive_response_ready(salt);
                if (axis_out.tvalid && axis_out.tready) begin
                    if (axis_out.tid !== tid)
                        $fatal(1, "%s response tid mismatch got=%0d expected=%0d",
                               label, axis_out.tid, tid);
                    beat_payload_bytes = 0;
                    for (int lane = 0; lane < AXIS_BYTES; lane++) begin
                        if (axis_out.tkeep[lane]) begin
                            if (response_count >= QSH_RESPONSE_BYTES)
                                $fatal(1, "%s emitted too many response bytes", label);
                            response_bytes[response_count] = axis_out.tdata[lane * 8 +: 8];
                            response_count++;
                            beat_payload_bytes++;
                        end
                    end
                    if (axis_out.tlast) begin
                        saw_last = 1'b1;
                        if (axis_out.tkeep !== keep_for_bytes(beat_payload_bytes))
                            $fatal(1, "%s final response keep is not contiguous", label);
                    end else if (axis_out.tkeep !== '1) begin
                        $fatal(1, "%s non-final response keep is not full", label);
                    end
                end
                tick();
                timeout_cycles++;
                if (timeout_cycles > 10000)
                    $fatal(1, "%s timed out waiting for QSH2 response", label);
            end
            if (response_count != QSH_RESPONSE_BYTES)
                $fatal(1, "%s response byte count %0d expected %0d",
                       label, response_count, QSH_RESPONSE_BYTES);
        end
    endtask

    function automatic logic [31:0] read_u32(input int byte_offset);
        read_u32 = {response_bytes[byte_offset + 3], response_bytes[byte_offset + 2],
                    response_bytes[byte_offset + 1], response_bytes[byte_offset]};
    endfunction

    function automatic logic [15:0] read_u16(input int byte_offset);
        read_u16 = {response_bytes[byte_offset + 1], response_bytes[byte_offset]};
    endfunction

    task automatic check_response_header(input string label,
                                         input int source_endpoint,
                                         input int destination_endpoint);
        begin
            if (read_u32(0) != QSHELL_MAGIC)
                $fatal(1, "%s bad QSH2 magic", label);
            if (response_bytes[4] != QSHELL_ABI_VERSION[7:0])
                $fatal(1, "%s bad QSH2 ABI version", label);
            if (response_bytes[5] != QSHELL_CLASS_CORRECTION)
                $fatal(1, "%s response class is not correction", label);
            if (read_u16(6) != QSHELL_FLAG_END_OF_ROUND)
                $fatal(1, "%s response flags changed", label);
            if (int'(read_u16(8)) != QSH_HEADER_BYTES)
                $fatal(1, "%s response header size changed", label);
            if (read_u32(12) != NATIVE_RESPONSE_BYTES)
                $fatal(1, "%s response payload byte count changed: %0d", label, read_u32(12));
            if (read_u32(24) != HELIOS_SCHEMA_SPARSE_CORRECTION)
                $fatal(1, "%s response schema is not sparse correction", label);
            if (read_u32(28) != destination_endpoint || read_u32(32) != source_endpoint)
                $fatal(1, "%s response endpoints were not atomically swapped", label);
            if (read_u32(44) != 0)
                $fatal(1, "%s response record sequence was not reset", label);
        end
    endtask

    function automatic bit native_corr_bit(input int record_index, input int correction_index);
        int payload_base;
        int byte_index;
        int bit_index;
        begin
            payload_base = QSH_HEADER_BYTES + 3 + record_index * CORRECTION_BYTES;
            byte_index = (CORRECTION_COUNT_PER_ROUND - 1 - correction_index) / 8;
            bit_index = correction_index % 8;
            native_corr_bit = response_bytes[payload_base + byte_index][bit_index];
        end
    endfunction

    task automatic check_zero_payload(input string label);
        begin
            if (response_bytes[QSH_HEADER_BYTES] == 8'h00)
                $fatal(1, "%s native iteration count was zero", label);
            if ({response_bytes[QSH_HEADER_BYTES + 1], response_bytes[QSH_HEADER_BYTES + 2]} == 16'h0000)
                $fatal(1, "%s native cycle count was zero", label);
            for (int idx = QSH_HEADER_BYTES + 3; idx < QSH_RESPONSE_BYTES; idx++) begin
                if (response_bytes[idx] != 8'h00)
                    $fatal(1, "%s zero record carried stale/nonzero correction byte %0d=%02x",
                           label, idx - QSH_HEADER_BYTES - 3, response_bytes[idx]);
            end
        end
    endtask

    task automatic check_direct_hook_payload(input string label);
        bit saw_any;
        begin
            saw_any = 1'b0;
            for (int idx = QSH_HEADER_BYTES + 3; idx < QSH_RESPONSE_BYTES; idx++)
                saw_any |= |response_bytes[idx];
            if (!saw_any)
                $fatal(1, "%s nonzero hook record emitted all-zero correction payload", label);
            if (!native_corr_bit(0, DIRECT_HOOK_CORRECTION_BIT))
                $fatal(1, "%s missing serialized unique diagonal-hook correction", label);
        end
    endtask

    initial begin
        if (NATIVE_REQUEST_BYTES != 47 || NATIVE_RESPONSE_BYTES != 228 ||
            QSH_RESPONSE_BYTES != 276)
            $fatal(1, "QShell d9 behavioral geometry changed req=%0d resp=%0d qsh=%0d",
                   NATIVE_REQUEST_BYTES, NATIVE_RESPONSE_BYTES, QSH_RESPONSE_BYTES);

        axis_in.tdata = '0;
        axis_in.tkeep = '0;
        axis_in.tid = '0;
        axis_in.tlast = 1'b0;
        axis_in.tvalid = 1'b0;
        axis_out.tready = 1'b0;

        repeat (5) tick();
        @(negedge aclk);
        aresetn = 1'b1;
        repeat (3) tick();

        send_record(0, 6'h11, 1);
        collect_response("qsh-zero", 6'h11, 1);
        check_response_header("qsh-zero", 32'h1011, 32'h2011);
        check_zero_payload("qsh-zero");
        wait_ingress_idle("qsh-zero");

        send_record(1, 6'h12, 2);
        collect_response("qsh-hook", 6'h12, 2);
        check_response_header("qsh-hook", 32'h1012, 32'h2012);
        check_direct_hook_payload("qsh-hook");
        wait_ingress_idle("qsh-hook");

        // Start a second nonzero record and flush while its response epoch is
        // visible. The following zero response must not contain hook bytes from
        // the flushed epoch and must carry the new TID/header endpoints.
        send_record(2, 6'h13, 3);
        response_count = 0;
        while (response_count < 80) begin
            @(negedge aclk);
            axis_out.tready = 1'b1;
            if (axis_out.tvalid && axis_out.tready) begin
                for (int lane = 0; lane < AXIS_BYTES; lane++) begin
                    if (axis_out.tkeep[lane]) begin
                        if (response_count < QSH_RESPONSE_BYTES)
                            response_bytes[response_count] = axis_out.tdata[lane * 8 +: 8];
                        response_count++;
                    end
                end
            end
            tick();
        end
        @(negedge aclk);
        aresetn = 1'b0;
        axis_in.tvalid = 1'b0;
        axis_out.tready = 1'b0;
        repeat (8) tick();
        if (axis_out.tvalid)
            $fatal(1, "QShell d9 wrapper emitted a response during reset");
        @(negedge aclk);
        aresetn = 1'b1;
        response_count = 0;
        repeat (6) tick();

        send_record(0, 6'h14, 4);
        collect_response("qsh-post-flush-zero", 6'h14, 4);
        check_response_header("qsh-post-flush-zero", 32'h1014, 32'h2014);
        check_zero_payload("qsh-post-flush-zero");
        wait_ingress_idle("qsh-post-flush-zero");

        if (max_consecutive_input_beats < 1)
            $fatal(1, "QSH2 d9 input never handshook a request beat");
        if (input_fire_count < 8)
            $fatal(1, "QSH2 d9 test did not submit all request beats");

        $display("HELIOS_QSHELL_REAL_D9_BEHAVIOR_PASS responses=3 input_beats=%0d max_input_burst=%0d native_response_bytes=%0d",
                 input_fire_count, max_consecutive_input_beats,
                 NATIVE_RESPONSE_BYTES);
        $finish;
    end
endmodule
