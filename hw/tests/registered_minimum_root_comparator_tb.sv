`timescale 1ns / 1ps

module registered_minimum_root_comparator_tb #(
    parameter int DATA_WIDTH = 10,
    parameter int CHANNEL_COUNT = 12
);
    localparam int INDEX_WIDTH = CHANNEL_COUNT > 1 ? $clog2(CHANNEL_COUNT) : 1;

    logic clk = 1'b0;
    logic clear = 1'b1;
    logic [CHANNEL_COUNT*DATA_WIDTH-1:0] values = '0;
    logic [CHANNEL_COUNT-1:0] valids = '0;
    logic [DATA_WIDTH-1:0] result;
    logic result_valid;
    logic [INDEX_WIDTH-1:0] result_index;

    always #2 clk = ~clk;

    min_val_less_8x_with_index #(
        .DATA_WIDTH(DATA_WIDTH),
        .CHANNEL_COUNT(CHANNEL_COUNT),
        .INDEX_WIDTH(INDEX_WIDTH)
    ) dut (
        .clk(clk),
        .clear(clear),
        .values(values),
        .valids(valids),
        .result(result),
        .result_valid(result_valid),
        .result_index(result_index)
    );

    task automatic tick;
        @(posedge clk);
        #1;
    endtask

    task automatic reference_minimum(
        output logic expected_valid,
        output logic [DATA_WIDTH-1:0] expected_value,
        output logic [INDEX_WIDTH-1:0] expected_index
    );
        expected_valid = 1'b0;
        expected_value = '0;
        expected_index = '0;
        // Every comparison selects its right operand on equality. Scanning the
        // physical lanes low-to-high with <= yields the same surviving index.
        for (int channel = 0; channel < CHANNEL_COUNT; channel++) begin
            if (valids[channel] &&
                (!expected_valid ||
                 values[channel*DATA_WIDTH +: DATA_WIDTH] <= expected_value)) begin
                expected_valid = 1'b1;
                expected_value = values[channel*DATA_WIDTH +: DATA_WIDTH];
                expected_index = INDEX_WIDTH'(channel);
            end
        end
    endtask

    task automatic capture_and_check(input string label_text);
        logic expected_valid;
        logic [DATA_WIDTH-1:0] expected_value;
        logic [INDEX_WIDTH-1:0] expected_index;

        reference_minimum(expected_valid, expected_value, expected_index);
        tick();
        if (result_valid !== expected_valid || result !== expected_value ||
            result_index !== expected_index)
            $fatal(1,
                   "%s mismatch valids=%b valid=%b/%b value=%0d/%0d index=%0d/%0d",
                   label_text, valids, result_valid, expected_valid,
                   result, expected_value, result_index, expected_index);
    endtask

    initial begin
        logic [DATA_WIDTH-1:0] held_value;
        logic held_valid;
        logic [INDEX_WIDTH-1:0] held_index;
        int unsigned random_state = 32'h6d696474;

        if (CHANNEL_COUNT < 4)
            $fatal(1, "registered comparator requires at least four channels");

        repeat (2) tick();
        if (result_valid !== 1'b0 || result !== '0 || result_index !== '0)
            $fatal(1, "clear did not canonicalize the registered candidate");
        clear = 1'b0;

        // Every legal index, including the non-power-of-two edge, must cross
        // the value/valid/index register together.
        for (int winner = 0; winner < CHANNEL_COUNT; winner++) begin
            values = '1;
            valids = '0;
            values[winner*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(winner + 3);
            valids[winner] = 1'b1;
            capture_and_check("single winner");
        end

        // Equal minima on both sides of the register boundary retain the
        // rightmost physical lane.
        values = '1;
        valids = '1;
        values[0*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(7);
        values[(CHANNEL_COUNT/2)*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(7);
        values[(CHANNEL_COUNT-1)*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(7);
        capture_and_check("rightmost tie");
        if (result_index !== INDEX_WIDTH'(CHANNEL_COUNT-1))
            $fatal(1, "rightmost tie selected channel %0d", result_index);

        // Input changes between active edges must not leak through the second
        // half of the tree. Only the candidate sampled at the edge is visible.
        held_valid = result_valid;
        held_value = result;
        held_index = result_index;
        values = '0;
        valids = '0;
        #1;
        if (result_valid !== held_valid || result !== held_value ||
            result_index !== held_index)
            $fatal(1, "unsampled input change crossed the registered boundary");
        capture_and_check("all invalid");

        for (int iteration = 0; iteration < 10000; iteration++) begin
            valids = CHANNEL_COUNT'($urandom(random_state));
            for (int channel = 0; channel < CHANNEL_COUNT; channel++)
                values[channel*DATA_WIDTH +: DATA_WIDTH] =
                    DATA_WIDTH'($urandom(random_state));

            // Regular duplicate minima exercise ties within each four-leaf
            // group and between groups after the register.
            if ((iteration % 31) == 0) begin
                valids = '1;
                values[1*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(5);
                values[(CHANNEL_COUNT/2)*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(5);
                values[(CHANNEL_COUNT-1)*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(5);
            end

            capture_and_check("random candidate");

            if ((iteration % 257) == 0) begin
                clear = 1'b1;
                tick();
                if (result_valid !== 1'b0 || result !== '0 || result_index !== '0)
                    $fatal(1, "clear leaked candidate at iteration %0d", iteration);
                clear = 1'b0;
            end
        end

        $display("REGISTERED_MINIMUM_ROOT_COMPARATOR_PASS width=%0d channels=%0d",
                 DATA_WIDTH, CHANNEL_COUNT);
        $finish;
    end
endmodule
