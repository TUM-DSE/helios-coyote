`timescale 1ns / 1ps

module circuit_d3_controller_stage_tb;
    localparam int GRID_WIDTH_X = 4;
    localparam int GRID_WIDTH_Z = 1;
    localparam int GRID_WIDTH_U = 3;
    localparam int PU_COUNT_PER_ROUND = GRID_WIDTH_X * GRID_WIDTH_Z;
    localparam int PU_COUNT = PU_COUNT_PER_ROUND * GRID_WIDTH_U;
    localparam int BYTES_PER_ROUND = (PU_COUNT_PER_ROUND + 7) >> 3;
    localparam int ALIGNED_PU_PER_ROUND = BYTES_PER_ROUND << 3;
    localparam int NS_ERROR_COUNT_PER_ROUND =
        (GRID_WIDTH_X - 1) * GRID_WIDTH_Z;
    localparam int EW_ERROR_COUNT_PER_ROUND =
        NS_ERROR_COUNT_PER_ROUND + 1;
    localparam int UD_ERROR_COUNT_PER_ROUND =
        GRID_WIDTH_X * GRID_WIDTH_Z;
    localparam int DIAG_NS_ERROR_COUNT_PER_ROUND =
        NS_ERROR_COUNT_PER_ROUND - GRID_WIDTH_Z;
    localparam int DIAG_EW_ERROR_COUNT_PER_ROUND =
        NS_ERROR_COUNT_PER_ROUND - (GRID_WIDTH_Z + 1);
    localparam int DIAG_HOOK_ERROR_COUNT_PER_ROUND = 0;
    localparam int CORRECTION_COUNT_PER_ROUND =
        NS_ERROR_COUNT_PER_ROUND + EW_ERROR_COUNT_PER_ROUND +
        UD_ERROR_COUNT_PER_ROUND + DIAG_NS_ERROR_COUNT_PER_ROUND +
        DIAG_EW_ERROR_COUNT_PER_ROUND + DIAG_HOOK_ERROR_COUNT_PER_ROUND;
    localparam int CORRECTION_BYTES =
        (CORRECTION_COUNT_PER_ROUND + 7) >> 3;

    localparam logic [2:0] STAGE_IDLE = 3'd0;
    localparam logic [2:0] STAGE_GROW = 3'd2;
    localparam logic [2:0] STAGE_MERGE = 3'd3;
    localparam logic [2:0] STAGE_PEELING = 3'd4;
    localparam logic [2:0] STAGE_RESULT_VALID = 3'd5;
    localparam logic [7:0] START_DECODING_MSG = 8'h01;
    localparam logic [7:0] MEASUREMENT_DATA_HEADER = 8'h02;

    logic clk = 1'b0;
    logic reset = 1'b1;
    logic [7:0] input_data = '0;
    logic input_valid = 1'b0;
    logic input_ready;
    logic [7:0] output_data;
    logic output_valid;
    logic output_ready = 1'b1;
    logic busy_status = 1'b0;
    logic odd_clusters_status = 1'b0;
    logic status_valid = 1'b1;
    logic [ALIGNED_PU_PER_ROUND-1:0] measurements;
    logic [CORRECTION_COUNT_PER_ROUND-1:0] correction = 14'h2bcd;
    logic [2:0] global_stage;

    int output_count = 0;
    logic [7:0] output_bytes [0:8];

    always #2 clk = ~clk;

    always @(posedge clk) begin
        if (!reset && output_valid && output_ready) begin
            if (output_count >= 9)
                $fatal(1, "controller emitted more than one d3 result frame");
            output_bytes[output_count] = output_data;
            output_count = output_count + 1;
        end
    end

    unified_controller #(
        .GRID_WIDTH_X(GRID_WIDTH_X),
        .GRID_WIDTH_Z(GRID_WIDTH_Z),
        .GRID_WIDTH_U(GRID_WIDTH_U),
        .ITERATION_COUNTER_WIDTH(8),
        .MAXIMUM_DELAY(3)
    ) dut (
        .clk(clk),
        .reset(reset),
        .input_data(input_data),
        .input_valid(input_valid),
        .input_ready(input_ready),
        .output_data(output_data),
        .output_valid(output_valid),
        .output_ready(output_ready),
        .busy_status(busy_status),
        .odd_clusters_status(odd_clusters_status),
        .status_valid(status_valid),
        .status_stage(global_stage),
        .measurements(measurements),
        .correction(correction),
        .global_stage(global_stage)
    );

    task automatic tick;
        logic [2:0] stage_before_edge;
        stage_before_edge = global_stage;
        @(posedge clk);
        #1;
        if (!reset && dut.global_stage_previous !== stage_before_edge)
            $fatal(1,
                   "controller stage history lost one-cycle recurrence: %0d != %0d",
                   dut.global_stage_previous, stage_before_edge);
    endtask

    task automatic send_byte(input logic [7:0] value);
        int timeout_cycles = 0;
        while (!input_ready) begin
            tick();
            timeout_cycles++;
            if (timeout_cycles > 20)
                $fatal(1, "controller did not become ready for input");
        end
        input_data = value;
        input_valid = 1'b1;
        tick();
        input_valid = 1'b0;
        input_data = '0;
    endtask

    task automatic wait_for_stage(input logic [2:0] expected_stage);
        int timeout_cycles = 0;
        while (global_stage != expected_stage) begin
            tick();
            timeout_cycles++;
            if (timeout_cycles > 40)
                $fatal(1, "controller did not reach stage %0d from %0d",
                       expected_stage, global_stage);
        end
    endtask

    initial begin
        int timeout_cycles;

        if (CORRECTION_COUNT_PER_ROUND != 14 || CORRECTION_BYTES != 2)
            $fatal(1, "circuit-d3 correction geometry changed");

        repeat (3) tick();
        reset = 1'b0;
        tick();

        send_byte(START_DECODING_MSG);
        send_byte(MEASUREMENT_DATA_HEADER);

        // Keep MERGE active after the exact three one-byte d3 rounds load.
        busy_status = 1'b1;
        odd_clusters_status = 1'b1;
        for (int round_index = 0; round_index < GRID_WIDTH_U; round_index++)
            send_byte(8'(round_index + 1));

        wait_for_stage(STAGE_MERGE);
        if (dut.iteration_counter !== 8'd1)
            $fatal(1, "initial GROW iteration count changed");
        repeat (6) begin
            tick();
            if (global_stage != STAGE_MERGE)
                $fatal(1, "controller left MERGE while aligned busy was asserted");
        end

        // An odd converged cluster recurs through one GROW cycle, preserving
        // the existing iteration boundary and then returning to MERGE.
        busy_status = 1'b0;
        wait_for_stage(STAGE_GROW);
        tick();
        if (global_stage != STAGE_MERGE || dut.iteration_counter !== 8'd2)
            $fatal(1, "odd-cluster GROW recurrence changed");

        odd_clusters_status = 1'b0;
        wait_for_stage(STAGE_PEELING);

        // PEELING has the same convergence hold: it may drain only after the
        // registered busy reduction has cleared.
        busy_status = 1'b1;
        repeat (6) begin
            tick();
            if (global_stage != STAGE_PEELING)
                $fatal(1, "controller left PEELING while aligned busy was asserted");
        end
        busy_status = 1'b0;
        wait_for_stage(STAGE_RESULT_VALID);

        timeout_cycles = 0;
        while (output_count < 3 + GRID_WIDTH_U * CORRECTION_BYTES) begin
            tick();
            timeout_cycles++;
            if (timeout_cycles > 80)
                $fatal(1, "controller did not emit the complete d3 result frame");
        end
        if (output_count != 9 || output_bytes[0] !== 8'd2)
            $fatal(1, "d3 result framing or iteration metadata changed");
        wait_for_stage(STAGE_IDLE);

        $display("CIRCUIT_D3_CONTROLLER_STAGE_PASS outputs=%0d", output_count);
        $finish;
    end
endmodule
