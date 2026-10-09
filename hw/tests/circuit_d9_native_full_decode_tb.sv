`timescale 1ns / 1ps

module circuit_d9_native_full_decode_tb;
    localparam int GRID_WIDTH_X = 10;
    localparam int GRID_WIDTH_Z = 4;
    localparam int GRID_WIDTH_U = 9;
    localparam int PU_COUNT_PER_ROUND = GRID_WIDTH_X * GRID_WIDTH_Z;
    localparam int BYTES_PER_ROUND = (PU_COUNT_PER_ROUND + 7) >> 3;
    localparam int NS_ERROR_COUNT_PER_ROUND = (GRID_WIDTH_X - 1) * GRID_WIDTH_Z;
    localparam int EW_ERROR_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND + 1;
    localparam int UD_ERROR_COUNT_PER_ROUND = GRID_WIDTH_X * GRID_WIDTH_Z;
    localparam int DIAG_NS_ERROR_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND - GRID_WIDTH_Z;
    localparam int DIAG_EW_ERROR_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND - (GRID_WIDTH_Z + 1);
    localparam int DIAG_HOOK_ERROR_COUNT_PER_ROUND = (GRID_WIDTH_X - 2) * (GRID_WIDTH_Z - 1);
    localparam int CORRECTION_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND +
        EW_ERROR_COUNT_PER_ROUND + UD_ERROR_COUNT_PER_ROUND +
        DIAG_NS_ERROR_COUNT_PER_ROUND + DIAG_EW_ERROR_COUNT_PER_ROUND +
        DIAG_HOOK_ERROR_COUNT_PER_ROUND;
    localparam int CORRECTION_BYTES = (CORRECTION_COUNT_PER_ROUND + 7) >> 3;
    localparam int INPUT_BYTES = 2 + GRID_WIDTH_U * BYTES_PER_ROUND;
    localparam int OUTPUT_BYTES = 3 + GRID_WIDTH_U * CORRECTION_BYTES;
    localparam int DIRECT_HOOK_CORRECTION_BIT = NS_ERROR_COUNT_PER_ROUND +
        EW_ERROR_COUNT_PER_ROUND + UD_ERROR_COUNT_PER_ROUND +
        DIAG_NS_ERROR_COUNT_PER_ROUND + DIAG_EW_ERROR_COUNT_PER_ROUND;
    localparam int DIRECT_HOOK_SERIALIZED_BYTE =
        (CORRECTION_COUNT_PER_ROUND - 1 - DIRECT_HOOK_CORRECTION_BIT) / 8;
    localparam int DIRECT_HOOK_SERIALIZED_BIT_IN_BYTE = DIRECT_HOOK_CORRECTION_BIT % 8;

    localparam logic [2:0] STAGE_IDLE = 3'd0;
    localparam logic [7:0] START_DECODING_MSG = 8'h01;
    localparam logic [7:0] MEASUREMENT_DATA_HEADER = 8'h02;

    logic clk = 1'b0;
    logic reset = 1'b1;
    logic [7:0] input_data = '0;
    logic input_valid = 1'b0;
    wire input_ready;
    wire [7:0] output_data;
    wire output_valid;
    logic output_ready = 1'b0;
    wire [2:0] debug_global_stage;

    logic [7:0] output_bytes [0:OUTPUT_BYTES-1];
    int output_count = 0;
    int input_fire_count = 0;
    int last_input_fire_cycle = -2;
    int consecutive_input_fires = 0;
    int max_consecutive_input_fires = 0;
    int cycle = 0;
    bit holding_output = 0;
    logic [7:0] held_output_data;
    bit saw_direct_hook_error = 0;

    always #2 clk = ~clk;

    Helios_single_FPGA #(
        .GRID_WIDTH_X(GRID_WIDTH_X),
        .GRID_WIDTH_Z(GRID_WIDTH_Z),
        .GRID_WIDTH_U(GRID_WIDTH_U),
        .MAX_WEIGHT(2),
        .CIRCUIT_NOISE(1)
    ) dut (
        .clk(clk),
        .reset(reset),
        .input_data(input_data),
        .input_valid(input_valid),
        .input_ready(input_ready),
        .output_data(output_data),
        .output_valid(output_valid),
        .output_ready(output_ready),
        .debug_global_stage(debug_global_stage)
    );

    always @(posedge clk) begin
        cycle <= cycle + 1;
        if (!reset && input_valid && input_ready) begin
            input_fire_count <= input_fire_count + 1;
            if (last_input_fire_cycle == cycle - 1)
                consecutive_input_fires <= consecutive_input_fires + 1;
            else
                consecutive_input_fires <= 1;
            if ((last_input_fire_cycle == cycle - 1 ? consecutive_input_fires + 1 : 1) >
                max_consecutive_input_fires)
                max_consecutive_input_fires <=
                    (last_input_fire_cycle == cycle - 1 ? consecutive_input_fires + 1 : 1);
            last_input_fire_cycle <= cycle;
        end

        if (!reset && output_valid && !output_ready) begin
            if (holding_output && output_data !== held_output_data)
                $fatal(1, "output byte changed while stalled: %02x -> %02x",
                       held_output_data, output_data);
            holding_output <= 1'b1;
            held_output_data <= output_data;
        end else if (output_valid && output_ready) begin
            holding_output <= 1'b0;
        end
    end

    always @(posedge clk) begin
        if (!reset &&
            dut.decoding_graph_rsc.circuit_noise_links.diag_hook_k[0].diag_hook_i[1].diag_hook_j[1].genblk1.neighbor_link.is_error) begin
            saw_direct_hook_error <= 1'b1;
        end

        if (!reset && output_valid && output_ready) begin
            if (output_count >= OUTPUT_BYTES)
                $fatal(1, "native d9 emitted extra output byte %0d=%02x",
                       output_count, output_data);
            output_bytes[output_count] = output_data;
            output_count = output_count + 1;
        end
    end

    task automatic tick;
        @(posedge clk);
        #1;
    endtask

    task automatic drive_ready_pattern;
        output_ready = ((cycle % 7) != 2) && ((cycle % 11) != 5);
    endtask

    task automatic send_byte(input logic [7:0] value);
        int timeout_cycles = 0;
        while (!input_ready) begin
            @(negedge clk);
            input_valid = 1'b0;
            drive_ready_pattern();
            tick();
            timeout_cycles++;
            if (timeout_cycles > 400)
                $fatal(1, "native d9 did not become ready for input byte %02x", value);
        end
        @(negedge clk);
        input_data = value;
        input_valid = 1'b1;
        drive_ready_pattern();
        tick();
        @(negedge clk);
        input_valid = 1'b0;
        input_data = '0;
    endtask

    task automatic send_payload_request(input bit hook_pair);
        send_byte(START_DECODING_MSG);
        send_byte(MEASUREMENT_DATA_HEADER);
        for (int round_index = 0; round_index < GRID_WIDTH_U; round_index++) begin
            for (int byte_index = 0; byte_index < BYTES_PER_ROUND; byte_index++) begin
                logic [7:0] value = 8'h00;
                int timeout_cycles = 0;
                if (hook_pair && byte_index == 0) begin
                    if (round_index == 0) value[4] = 1'b1;  // PE(1,0,0)
                    if (round_index == 1) value[5] = 1'b1;  // PE(1,1,1)
                end
                while (!input_ready) begin
                    @(negedge clk);
                    input_valid = 1'b0;
                    drive_ready_pattern();
                    tick();
                    timeout_cycles++;
                    if (timeout_cycles > 400)
                        $fatal(1, "native d9 did not become ready for payload byte r%0d b%0d",
                               round_index, byte_index);
                end
                @(negedge clk);
                input_data = value;
                input_valid = 1'b1;
                drive_ready_pattern();
                tick();
            end
        end
        @(negedge clk);
        input_valid = 1'b0;
        input_data = '0;
    endtask

    task automatic wait_for_outputs(input int expected_base_count);
        int timeout_cycles = 0;
        while (output_count < expected_base_count + OUTPUT_BYTES) begin
            @(negedge clk);
            drive_ready_pattern();
            tick();
            timeout_cycles++;
            if (timeout_cycles > 6000)
                $fatal(1, "native d9 timed out after %0d/%0d output bytes",
                       output_count - expected_base_count, OUTPUT_BYTES);
        end
    endtask

    initial begin
        if (BYTES_PER_ROUND != 5 || CORRECTION_BYTES != 25 ||
            INPUT_BYTES != 47 || OUTPUT_BYTES != 228)
            $fatal(1, "native d9 public payload geometry changed: in=%0d out=%0d corr_bytes=%0d",
                   INPUT_BYTES, OUTPUT_BYTES, CORRECTION_BYTES);

        repeat (4) tick();
        @(negedge clk);
        reset = 1'b0;
        output_ready = 1'b1;
        tick();

        // Abort a partially captured d9 request and prove reset returns the
        // full graph/native wrapper to an idle, non-emitting state.
        send_byte(START_DECODING_MSG);
        send_byte(MEASUREMENT_DATA_HEADER);
        send_byte(8'ha5);
        send_byte(8'h5a);
        @(negedge clk);
        reset = 1'b1;
        input_valid = 1'b0;
        output_ready = 1'b0;
        repeat (5) tick();
        if (output_valid)
            $fatal(1, "native d9 produced output during reset");
        @(negedge clk);
        reset = 1'b0;
        output_ready = 1'b1;
        repeat (4) tick();
        if (debug_global_stage !== STAGE_IDLE || output_count != 0)
            $fatal(1, "native d9 did not reset to idle cleanly");

        send_payload_request(1'b0);
        if (input_fire_count < INPUT_BYTES)
            $fatal(1, "native d9 input did not sustain byte-level transfers");
        wait_for_outputs(0);

        if (output_bytes[0] !== 8'd1)
            $fatal(1, "native d9 zero syndrome iteration count changed: %0d", output_bytes[0]);
        for (int byte_index = 3; byte_index < OUTPUT_BYTES; byte_index++) begin
            if (output_bytes[byte_index] !== 8'h00)
                $fatal(1, "native d9 zero syndrome correction byte %0d is %02x",
                       byte_index - 3, output_bytes[byte_index]);
        end
        if (max_consecutive_input_fires < BYTES_PER_ROUND)
            $fatal(1, "native d9 byte input II regressed: max burst %0d",
                   max_consecutive_input_fires);

        while (debug_global_stage != STAGE_IDLE) tick();

        output_count = 0;
        send_payload_request(1'b1);
        wait_for_outputs(0);
        begin
            bit saw_serialized_hook_correction = 1'b0;
            bit saw_any_nonzero_correction = 1'b0;
            if (dut.decoding_graph_rsc.pu_k[0].pu_i[1].pu_j[0].pu.m !== 1'b1 ||
                dut.decoding_graph_rsc.pu_k[1].pu_i[1].pu_j[1].pu.m !== 1'b1)
                $fatal(1, "native d9 nonzero hook-pair stimulus did not set both endpoint measurements");
            if (dut.decoding_graph_rsc.pu_k[0].pu_i[1].pu_j[0].pu.root !==
                dut.decoding_graph_rsc.pu_k[1].pu_i[1].pu_j[1].pu.root ||
                !dut.decoding_graph_rsc.pu_k[1].pu_i[1].pu_j[1].pu.parent_vector[10])
                $fatal(1, "native d9 nonzero hook-pair did not converge over the direct hook edge");
            if (!saw_direct_hook_error)
                $fatal(1, "native d9 nonzero hook-pair did not materialize the direct hook edge error");
            for (int record_index = 0; record_index < GRID_WIDTH_U; record_index++) begin
                int base = 3 + record_index * CORRECTION_BYTES;
                saw_serialized_hook_correction |=
                    output_bytes[base + DIRECT_HOOK_SERIALIZED_BYTE][DIRECT_HOOK_SERIALIZED_BIT_IN_BYTE];
                for (int byte_index = 0; byte_index < CORRECTION_BYTES; byte_index++) begin
                    saw_any_nonzero_correction |= |output_bytes[base + byte_index];
                end
            end
            if (!saw_serialized_hook_correction) begin
                for (int record_index = 0; record_index < GRID_WIDTH_U; record_index++) begin
                    int base = 3 + record_index * CORRECTION_BYTES;
                    for (int byte_index = 0; byte_index < CORRECTION_BYTES; byte_index++) begin
                        if (|output_bytes[base + byte_index])
                            $display("nonzero hook-pair correction record=%0d byte=%0d value=%02x",
                                     record_index, byte_index, output_bytes[base + byte_index]);
                    end
                end
                $fatal(1, "native d9 nonzero hook-pair did not serialize the expected diagonal-hook correction bit");
            end
            if (!saw_any_nonzero_correction)
                $fatal(1, "native d9 nonzero hook-pair emitted an all-zero correction payload");
        end
        while (debug_global_stage != STAGE_IDLE) tick();

        $display("CIRCUIT_D9_NATIVE_FULL_DECODE_PASS input_bytes=%0d output_bytes=%0d max_input_burst=%0d zero_cycle_count=%0d%02x nonzero_hook=1",
                 INPUT_BYTES, OUTPUT_BYTES, max_consecutive_input_fires,
                 output_bytes[1], output_bytes[2]);
        $finish;
    end
endmodule
