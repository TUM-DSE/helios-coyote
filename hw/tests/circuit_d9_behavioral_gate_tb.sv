`timescale 1ns / 1ps

module circuit_d9_behavioral_gate_tb;
    localparam int GRID_WIDTH_X = 10;
    localparam int GRID_WIDTH_Z = 4;
    localparam int GRID_WIDTH_U = 9;
    localparam int PU_COUNT_PER_ROUND = GRID_WIDTH_X * GRID_WIDTH_Z;
    localparam int BYTES_PER_ROUND = (PU_COUNT_PER_ROUND + 7) >> 3;
    localparam int INPUT_BYTES = 2 + GRID_WIDTH_U * BYTES_PER_ROUND;
    localparam int NS_ERROR_COUNT_PER_ROUND = (GRID_WIDTH_X - 1) * GRID_WIDTH_Z;
    localparam int EW_ERROR_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND + 1;
    localparam int UD_ERROR_COUNT_PER_ROUND = GRID_WIDTH_X * GRID_WIDTH_Z;
    localparam int DIAG_NS_ERROR_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND - GRID_WIDTH_Z;
    localparam int DIAG_EW_ERROR_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND - (GRID_WIDTH_Z + 1);
    localparam int DIAG_HOOK_ERROR_COUNT_PER_ROUND = GRID_WIDTH_U - 1;
    localparam int CORRECTION_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND +
        EW_ERROR_COUNT_PER_ROUND + UD_ERROR_COUNT_PER_ROUND +
        DIAG_NS_ERROR_COUNT_PER_ROUND + DIAG_EW_ERROR_COUNT_PER_ROUND +
        DIAG_HOOK_ERROR_COUNT_PER_ROUND;
    localparam int CORRECTION_BYTES = (CORRECTION_COUNT_PER_ROUND + 7) >> 3;
    localparam int OUTPUT_BYTES = 3 + GRID_WIDTH_U * CORRECTION_BYTES;

    localparam logic [7:0] START_DECODING_MSG = 8'h01;
    localparam logic [7:0] MEASUREMENT_DATA_HEADER = 8'h02;
    localparam logic [2:0] STAGE_IDLE = 3'd0;

    logic clk = 1'b0;
    logic reset = 1'b1;
    logic [7:0] input_data = '0;
    logic input_valid = 1'b0;
    wire input_ready;
    wire [7:0] output_data;
    wire output_valid;
    logic output_ready = 1'b0;
    wire [2:0] debug_global_stage;

    logic [7:0] request_bytes [0:INPUT_BYTES-1];
    logic [7:0] response_bytes [0:OUTPUT_BYTES-1];
    bit expected_syndrome [0:GRID_WIDTH_U-1][0:GRID_WIDTH_X-1][0:GRID_WIDTH_Z-1];
    bit reconstructed_syndrome [0:GRID_WIDTH_U-1][0:GRID_WIDTH_X-1][0:GRID_WIDTH_Z-1];

    int output_count = 0;
    int cycle = 0;
    int input_fire_count = 0;
    int last_input_fire_cycle = -2;
    int consecutive_input_fires = 0;
    int max_consecutive_input_fires = 0;
    int total_nonzero_requests = 0;
    int matching_zero_cycle_count = -1;
    bit holding_output = 1'b0;
    logic [7:0] held_output_data = '0;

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
                $fatal(1, "native d9 output byte changed while stalled: %02x -> %02x",
                       held_output_data, output_data);
            holding_output <= 1'b1;
            held_output_data <= output_data;
        end else if (output_valid && output_ready) begin
            holding_output <= 1'b0;
        end

        if (!reset && output_valid && output_ready) begin
            if (output_count >= OUTPUT_BYTES)
                $fatal(1, "native d9 emitted extra response byte %0d=%02x",
                       output_count, output_data);
            response_bytes[output_count] = output_data;
            output_count = output_count + 1;
        end
    end

    task automatic tick;
        @(posedge clk);
        #1;
    endtask

    task automatic drive_ready_pattern(input int salt);
        output_ready = ((cycle + salt) % 5 != 1) &&
            ((cycle + 2 * salt) % 11 != 7) && ((cycle % 17) != 3);
    endtask

    function automatic int pe_bit_index(input int i, input int j);
        pe_bit_index = i * GRID_WIDTH_Z + j;
    endfunction

    function automatic int corr_index_ns(input int i, input int j);
        corr_index_ns = (i - 1) * GRID_WIDTH_Z + (j - 1);
    endfunction

    function automatic int corr_index_ew(input int i, input int j);
        corr_index_ew = (i - 1) * GRID_WIDTH_Z + j + NS_ERROR_COUNT_PER_ROUND;
    endfunction

    function automatic int corr_index_ud(input int i, input int j);
        corr_index_ud = i * GRID_WIDTH_Z + j + NS_ERROR_COUNT_PER_ROUND +
            EW_ERROR_COUNT_PER_ROUND;
    endfunction

    function automatic int corr_index_diag_ns(input int i, input int j);
        corr_index_diag_ns = (i - 1) * GRID_WIDTH_Z + (j - 1) +
            NS_ERROR_COUNT_PER_ROUND + EW_ERROR_COUNT_PER_ROUND +
            UD_ERROR_COUNT_PER_ROUND;
    endfunction

    function automatic int corr_index_diag_ew(input int i, input int j);
        corr_index_diag_ew = (i - 1) * GRID_WIDTH_Z + (j - 1) +
            NS_ERROR_COUNT_PER_ROUND + EW_ERROR_COUNT_PER_ROUND +
            UD_ERROR_COUNT_PER_ROUND + DIAG_NS_ERROR_COUNT_PER_ROUND;
    endfunction

    function automatic int corr_index_diag_hook(input int i, input int j);
        corr_index_diag_hook = (i - 1) * (GRID_WIDTH_Z - 1) + (j - 1) +
            NS_ERROR_COUNT_PER_ROUND + EW_ERROR_COUNT_PER_ROUND +
            UD_ERROR_COUNT_PER_ROUND + DIAG_NS_ERROR_COUNT_PER_ROUND +
            DIAG_EW_ERROR_COUNT_PER_ROUND;
    endfunction

    function automatic bit corr_bit(input int record_index, input int correction_index);
        int base;
        int byte_index;
        int bit_index;
        begin
            base = 3 + record_index * CORRECTION_BYTES;
            byte_index = (CORRECTION_COUNT_PER_ROUND - 1 - correction_index) / 8;
            bit_index = correction_index % 8;
            corr_bit = response_bytes[base + byte_index][bit_index];
        end
    endfunction

    task automatic clear_expected;
        for (int k = 0; k < GRID_WIDTH_U; k++)
            for (int i = 0; i < GRID_WIDTH_X; i++)
                for (int j = 0; j < GRID_WIDTH_Z; j++) begin
                    expected_syndrome[k][i][j] = 1'b0;
                    reconstructed_syndrome[k][i][j] = 1'b0;
                end
    endtask

    task automatic set_measurement(input int k, input int i, input int j);
        int bit_index;
        int byte_index;
        begin
            bit_index = pe_bit_index(i, j);
            byte_index = 2 + k * BYTES_PER_ROUND + bit_index / 8;
            request_bytes[byte_index][bit_index % 8] = 1'b1;
            expected_syndrome[k][i][j] = !expected_syndrome[k][i][j];
        end
    endtask

    task automatic clear_request;
        clear_expected();
        for (int idx = 0; idx < INPUT_BYTES; idx++)
            request_bytes[idx] = 8'h00;
        request_bytes[0] = START_DECODING_MSG;
        request_bytes[1] = MEASUREMENT_DATA_HEADER;
    endtask

    task automatic toggle_reconstructed(input int k, input int i, input int j);
        if (k < 0 || k >= GRID_WIDTH_U || i < 0 || i >= GRID_WIDTH_X ||
            j < 0 || j >= GRID_WIDTH_Z)
            $fatal(1, "independent graph checker generated invalid endpoint k=%0d i=%0d j=%0d",
                   k, i, j);
        reconstructed_syndrome[k][i][j] = !reconstructed_syndrome[k][i][j];
    endtask

    task automatic apply_ns_edge(input int k, input int i, input int j);
        if (i % 2 == 1) begin
            toggle_reconstructed(k, i - 1, j - 1);
            toggle_reconstructed(k, i, j - 1);
        end else if (j < GRID_WIDTH_Z) begin
            toggle_reconstructed(k, i - 1, j - 1);
            toggle_reconstructed(k, i, j);
        end else begin
            toggle_reconstructed(k, i - 1, j - 1);
        end
    endtask

    task automatic apply_ew_edge(input int k, input int i, input int j);
        if (i == GRID_WIDTH_X - 1 && j == GRID_WIDTH_Z) begin
            toggle_reconstructed(k, i, j - 1);
        end else if (i % 2 == 0) begin
            toggle_reconstructed(k, i, j);
            toggle_reconstructed(k, i - 1, j);
        end else if (j == 0) begin
            toggle_reconstructed(k, i - 1, j);
        end else begin
            toggle_reconstructed(k, i, j - 1);
            toggle_reconstructed(k, i - 1, j);
        end
    endtask

    task automatic apply_ud_edge(input int k, input int i, input int j);
        if (k == 0) begin
            toggle_reconstructed(0, i, j);
        end else begin
            toggle_reconstructed(k - 1, i, j);
            toggle_reconstructed(k, i, j);
        end
    endtask

    task automatic apply_diag_hook_edge(input int k, input int i, input int j);
        toggle_reconstructed(k, i, j - 1);
        toggle_reconstructed(k + 1, i, j);
    endtask

    task automatic apply_diag_ns_edge(input int k, input int i, input int physical_j);
        if (i % 2 == 1) begin
            toggle_reconstructed(k, i - 1, physical_j - 1);
            toggle_reconstructed(k + 1, i, physical_j - 1);
        end else begin
            toggle_reconstructed(k, i - 1, physical_j - 1);
            toggle_reconstructed(k + 1, i, physical_j);
        end
    endtask

    task automatic apply_diag_ew_edge(input int k, input int i, input int physical_j);
        if (i % 2 == 0) begin
            toggle_reconstructed(k + 1, i, physical_j);
            toggle_reconstructed(k, i - 1, physical_j);
        end else begin
            toggle_reconstructed(k + 1, i, physical_j - 1);
            toggle_reconstructed(k, i - 1, physical_j);
        end
    endtask

    task automatic reconstruct_from_response(output int nonzero_bits,
                                             output int unsupported_diag_bits);
        int idx;
        int logical_j;
        bit handled_diag_ns [0:DIAG_NS_ERROR_COUNT_PER_ROUND-1];
        bit handled_diag_ew [0:DIAG_EW_ERROR_COUNT_PER_ROUND-1];
        begin
            for (int k = 0; k < GRID_WIDTH_U; k++)
                for (int i = 0; i < GRID_WIDTH_X; i++)
                    for (int j = 0; j < GRID_WIDTH_Z; j++)
                        reconstructed_syndrome[k][i][j] = 1'b0;
            nonzero_bits = 0;
            unsupported_diag_bits = 0;
            for (int k = 0; k < GRID_WIDTH_U; k++) begin
                for (int diag_idx = 0; diag_idx < DIAG_NS_ERROR_COUNT_PER_ROUND; diag_idx++)
                    handled_diag_ns[diag_idx] = 1'b0;
                for (int diag_idx = 0; diag_idx < DIAG_EW_ERROR_COUNT_PER_ROUND; diag_idx++)
                    handled_diag_ew[diag_idx] = 1'b0;

                for (int i = 1; i < GRID_WIDTH_X; i++) begin
                    for (int j = 1; j <= GRID_WIDTH_Z; j++) begin
                        idx = corr_index_ns(i, j);
                        if (corr_bit(k, idx)) begin
                            nonzero_bits++;
                            apply_ns_edge(k, i, j);
                        end
                    end
                end

                for (int i = 1; i < GRID_WIDTH_X; i++) begin
                    for (int j = 0; j < GRID_WIDTH_Z; j++) begin
                        idx = corr_index_ew(i, j);
                        if (corr_bit(k, idx)) begin
                            nonzero_bits++;
                            apply_ew_edge(k, i, j);
                        end
                    end
                end
                idx = corr_index_ew(GRID_WIDTH_X - 1, GRID_WIDTH_Z);
                if (corr_bit(k, idx)) begin
                    nonzero_bits++;
                    apply_ew_edge(k, GRID_WIDTH_X - 1, GRID_WIDTH_Z);
                end

                for (int i = 0; i < GRID_WIDTH_X; i++) begin
                    for (int j = 0; j < GRID_WIDTH_Z; j++) begin
                        idx = corr_index_ud(i, j);
                        if (corr_bit(k, idx)) begin
                            nonzero_bits++;
                            apply_ud_edge(k, i, j);
                        end
                    end
                end

                for (int i = 1; i < GRID_WIDTH_X - 1; i++) begin
                    for (int j = 1; j < GRID_WIDTH_Z; j++) begin
                        idx = corr_index_diag_hook(i, j);
                        if (idx < CORRECTION_COUNT_PER_ROUND && corr_bit(k, idx)) begin
                            nonzero_bits++;
                            apply_diag_hook_edge(k, i, j);
                        end
                    end
                end

                for (int i = 1; i < GRID_WIDTH_X; i++) begin
                    for (int physical_j = 1; physical_j <= GRID_WIDTH_Z; physical_j++) begin
                        if (i % 2 == 1) begin
                            logical_j = physical_j - (i / 2);
                        end else if (physical_j < GRID_WIDTH_Z) begin
                            logical_j = physical_j - ((i - 1) / 2);
                        end else begin
                            logical_j = -999;
                        end
                        if (logical_j != -999) begin
                            idx = corr_index_diag_ns(i, logical_j);
                            if (idx >= NS_ERROR_COUNT_PER_ROUND + EW_ERROR_COUNT_PER_ROUND +
                                UD_ERROR_COUNT_PER_ROUND &&
                                idx < NS_ERROR_COUNT_PER_ROUND + EW_ERROR_COUNT_PER_ROUND +
                                UD_ERROR_COUNT_PER_ROUND + DIAG_NS_ERROR_COUNT_PER_ROUND) begin
                                handled_diag_ns[idx - (NS_ERROR_COUNT_PER_ROUND +
                                    EW_ERROR_COUNT_PER_ROUND + UD_ERROR_COUNT_PER_ROUND)] = 1'b1;
                                if (corr_bit(k, idx)) begin
                                    nonzero_bits++;
                                    apply_diag_ns_edge(k, i, physical_j);
                                end
                            end
                        end
                    end
                end

                for (int i = 1; i < GRID_WIDTH_X; i++) begin
                    for (int physical_j = 0; physical_j < GRID_WIDTH_Z; physical_j++) begin
                        if (i % 2 == 0) begin
                            logical_j = physical_j - ((i - 1) / 2);
                        end else if (physical_j > 0) begin
                            logical_j = physical_j - (i / 2);
                        end else begin
                            logical_j = -999;
                        end
                        if (logical_j != -999) begin
                            idx = corr_index_diag_ew(i, logical_j);
                            if (idx >= NS_ERROR_COUNT_PER_ROUND + EW_ERROR_COUNT_PER_ROUND +
                                UD_ERROR_COUNT_PER_ROUND + DIAG_NS_ERROR_COUNT_PER_ROUND &&
                                idx < NS_ERROR_COUNT_PER_ROUND + EW_ERROR_COUNT_PER_ROUND +
                                UD_ERROR_COUNT_PER_ROUND + DIAG_NS_ERROR_COUNT_PER_ROUND +
                                DIAG_EW_ERROR_COUNT_PER_ROUND) begin
                                handled_diag_ew[idx - (NS_ERROR_COUNT_PER_ROUND +
                                    EW_ERROR_COUNT_PER_ROUND + UD_ERROR_COUNT_PER_ROUND +
                                    DIAG_NS_ERROR_COUNT_PER_ROUND)] = 1'b1;
                                if (corr_bit(k, idx)) begin
                                    nonzero_bits++;
                                    apply_diag_ew_edge(k, i, physical_j);
                                end
                            end
                        end
                    end
                end

                for (int diag_idx = 0; diag_idx < DIAG_NS_ERROR_COUNT_PER_ROUND; diag_idx++) begin
                    idx = NS_ERROR_COUNT_PER_ROUND + EW_ERROR_COUNT_PER_ROUND +
                        UD_ERROR_COUNT_PER_ROUND + diag_idx;
                    if (corr_bit(k, idx) && !handled_diag_ns[diag_idx]) begin
                        nonzero_bits++;
                        unsupported_diag_bits++;
                    end
                end
                for (int diag_idx = 0; diag_idx < DIAG_EW_ERROR_COUNT_PER_ROUND; diag_idx++) begin
                    idx = NS_ERROR_COUNT_PER_ROUND + EW_ERROR_COUNT_PER_ROUND +
                        UD_ERROR_COUNT_PER_ROUND + DIAG_NS_ERROR_COUNT_PER_ROUND + diag_idx;
                    if (corr_bit(k, idx) && !handled_diag_ew[diag_idx]) begin
                        nonzero_bits++;
                        unsupported_diag_bits++;
                    end
                end
            end
        end
    endtask

    task automatic assert_reconstructed_matches(input string label);
        int mismatches;
        int nonzero_bits;
        int unsupported_diag_bits;
        begin
            for (int k = 0; k < GRID_WIDTH_U; k++)
                for (int i = 0; i < GRID_WIDTH_X; i++)
                    for (int j = 0; j < GRID_WIDTH_Z; j++)
                        reconstructed_syndrome[k][i][j] = 1'b0;

            reconstruct_from_response(nonzero_bits, unsupported_diag_bits);
            if (unsupported_diag_bits != 0)
                $fatal(1, "%s used %0d diagonal NS/EW corrections outside this compact independent checker",
                       label, unsupported_diag_bits);

            mismatches = 0;
            for (int k = 0; k < GRID_WIDTH_U; k++) begin
                for (int i = 0; i < GRID_WIDTH_X; i++) begin
                    for (int j = 0; j < GRID_WIDTH_Z; j++) begin
                        if (reconstructed_syndrome[k][i][j] !== expected_syndrome[k][i][j]) begin
                            $display("%s syndrome mismatch k=%0d i=%0d j=%0d expected=%0b reconstructed=%0b",
                                     label, k, i, j, expected_syndrome[k][i][j],
                                     reconstructed_syndrome[k][i][j]);
                            mismatches++;
                        end
                    end
                end
            end
            if (mismatches != 0)
                $fatal(1, "%s emitted corrections do not reconstruct the input syndrome (%0d mismatches)",
                       label, mismatches);
            if (nonzero_bits == 0) begin
                bit any_expected = 1'b0;
                for (int k = 0; k < GRID_WIDTH_U; k++)
                    for (int i = 0; i < GRID_WIDTH_X; i++)
                        for (int j = 0; j < GRID_WIDTH_Z; j++)
                            any_expected |= expected_syndrome[k][i][j];
                if (any_expected)
                    $fatal(1, "%s nonzero syndrome emitted an all-zero correction", label);
            end
        end
    endtask

    task automatic send_current_request(input int salt);
        for (int idx = 0; idx < INPUT_BYTES; idx++) begin
            int timeout_cycles = 0;
            while (!input_ready) begin
                @(negedge clk);
                input_valid = 1'b0;
                drive_ready_pattern(salt);
                tick();
                timeout_cycles++;
                if (timeout_cycles > 500)
                    $fatal(1, "native d9 did not become ready for request byte %0d", idx);
            end
            @(negedge clk);
            input_data = request_bytes[idx];
            input_valid = 1'b1;
            drive_ready_pattern(salt);
            tick();
        end
        @(negedge clk);
        input_valid = 1'b0;
        input_data = '0;
    endtask

    task automatic wait_for_response(input string label, input int salt);
        int timeout_cycles = 0;
        begin
            while (output_count < OUTPUT_BYTES) begin
                @(negedge clk);
                drive_ready_pattern(salt);
                tick();
                timeout_cycles++;
                if (timeout_cycles > 8000)
                    $fatal(1, "%s timed out after %0d/%0d response bytes",
                           label, output_count, OUTPUT_BYTES);
            end
            if (response_bytes[0] == 8'h00)
                $fatal(1, "%s reported a zero iteration count", label);
            if (int'({response_bytes[1], response_bytes[2]}) == 0)
                $fatal(1, "%s reported a zero active cycle count", label);
        end
    endtask

    task automatic run_request(input string label, input int salt,
                               input bit expect_nonzero,
                               input int unique_record,
                               input int unique_corr_index);
        begin
            output_count = 0;
            send_current_request(salt);
            wait_for_response(label, salt);
            assert_reconstructed_matches(label);
            if (expect_nonzero)
                total_nonzero_requests++;
            if (unique_record >= 0 && !corr_bit(unique_record, unique_corr_index))
                $fatal(1, "%s did not set unique expected correction record=%0d index=%0d",
                       label, unique_record, unique_corr_index);
            while (debug_global_stage != STAGE_IDLE) tick();
        end
    endtask

    initial begin
        if (BYTES_PER_ROUND != 5 || INPUT_BYTES != 47 ||
            CORRECTION_BYTES != 23 || OUTPUT_BYTES != 210)
            $fatal(1, "native d9 behavioral gate geometry changed in=%0d corr_bytes=%0d out=%0d",
                   INPUT_BYTES, CORRECTION_BYTES, OUTPUT_BYTES);

        repeat (5) tick();
        @(negedge clk);
        reset = 1'b0;
        output_ready = 1'b1;
        tick();

        clear_request();
        run_request("zero-a", 1, 1'b0, -1, -1);
        matching_zero_cycle_count = int'({response_bytes[1], response_bytes[2]});

        clear_request();
        run_request("zero-b", 2, 1'b0, -1, -1);
        if (int'({response_bytes[1], response_bytes[2]}) != matching_zero_cycle_count)
            $fatal(1, "zero syndrome cycle count is not reproducible: first=%0d second=%0d",
                   matching_zero_cycle_count, int'({response_bytes[1], response_bytes[2]}));

        clear_request();
        set_measurement(2, 0, 0);
        set_measurement(2, 1, 0);
        run_request("ordinary-ns-spatial", 3, 1'b1, 2, corr_index_ns(1, 1));

        clear_request();
        set_measurement(3, 2, 1);
        set_measurement(3, 1, 1);
        run_request("ordinary-ew-spatial", 4, 1'b1, 3, corr_index_ew(2, 1));

        clear_request();
        set_measurement(4, 3, 2);
        set_measurement(5, 3, 2);
        run_request("temporal-ud", 5, 1'b1, 5, corr_index_ud(3, 2));

        clear_request();
        set_measurement(6, 1, GRID_WIDTH_Z - 1);
        run_request("spatial-boundary", 6, 1'b1, 6, corr_index_ns(2, GRID_WIDTH_Z));

        clear_request();
        set_measurement(0, 1, 0);
        set_measurement(1, 1, 1);
        run_request("diagonal-hook", 7, 1'b1, 0, corr_index_diag_hook(1, 1));

        clear_request();
        set_measurement(1, 0, 0);
        set_measurement(1, 1, 0);
        set_measurement(4, 2, 1);
        set_measurement(4, 1, 1);
        set_measurement(6, 1, 0);
        set_measurement(7, 1, 1);
        run_request("multiple-independent-corrections", 8, 1'b1, -1, -1);

        // Abort a response after a few bytes are visible. The next zero request
        // must not include stale correction bytes from the flushed epoch.
        clear_request();
        set_measurement(0, 1, 0);
        set_measurement(1, 1, 1);
        output_count = 0;
        send_current_request(9);
        while (output_count < 12) begin
            @(negedge clk);
            output_ready = 1'b1;
            tick();
        end
        @(negedge clk);
        reset = 1'b1;
        input_valid = 1'b0;
        output_ready = 1'b0;
        repeat (7) tick();
        if (output_valid)
            $fatal(1, "native d9 produced output while reset was asserted");
        @(negedge clk);
        reset = 1'b0;
        output_ready = 1'b1;
        output_count = 0;
        repeat (5) tick();
        if (debug_global_stage !== STAGE_IDLE)
            $fatal(1, "native d9 did not return to idle after response flush reset");
        clear_request();
        run_request("post-flush-zero", 10, 1'b0, -1, -1);

        if (max_consecutive_input_fires < BYTES_PER_ROUND)
            $fatal(1, "native d9 byte-stream initiation interval regressed: max consecutive fires %0d",
                   max_consecutive_input_fires);
        if (total_nonzero_requests < 6)
            $fatal(1, "behavioral gate did not execute all nonzero witnesses");

        $display("CIRCUIT_D9_BEHAVIORAL_GATE_PASS nonzero_requests=%0d max_input_burst=%0d zero_cycle_count=%0d output_bytes=%0d",
                 total_nonzero_requests, max_consecutive_input_fires,
                 matching_zero_cycle_count, OUTPUT_BYTES);
        $finish;
    end
endmodule
