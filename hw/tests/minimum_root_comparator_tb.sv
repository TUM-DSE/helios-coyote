`timescale 1ns / 1ps

module minimum_root_comparator_tb #(
    parameter int DATA_WIDTH = 9,
    parameter int CHANNEL_COUNT = 12
);
    localparam int INDEX_WIDTH = CHANNEL_COUNT > 1 ? $clog2(CHANNEL_COUNT) : 1;

    logic [CHANNEL_COUNT*DATA_WIDTH-1:0] values;
    logic [CHANNEL_COUNT-1:0] valids;
    logic [DATA_WIDTH-1:0] result;
    logic selected_valid;
    logic [INDEX_WIDTH-1:0] selected_index;
    logic [CHANNEL_COUNT-1:0] output_valids;

    min_val_less_8x_with_index #(
        .DATA_WIDTH(DATA_WIDTH),
        .CHANNEL_COUNT(CHANNEL_COUNT)
    ) dut (
        .values(values),
        .valids(valids),
        .result(result),
        .selected_valid(selected_valid),
        .selected_index(selected_index),
        .output_valids(output_valids)
    );

    task automatic check_result;
        logic found;
        logic [DATA_WIDTH-1:0] expected;
        logic [INDEX_WIDTH-1:0] expected_index;
        logic [CHANNEL_COUNT-1:0] expected_valids;
        found = 1'b0;
        expected = '0;
        expected_index = '0;
        expected_valids = '0;
        // The original comparator selects the right operand on equality, so
        // scanning low to high with <= gives the exact surviving channel.
        for (int channel = 0; channel < CHANNEL_COUNT; channel++) begin
            if (valids[channel] &&
                (!found || values[channel*DATA_WIDTH +: DATA_WIDTH] <= expected)) begin
                found = 1'b1;
                expected = values[channel*DATA_WIDTH +: DATA_WIDTH];
                expected_index = INDEX_WIDTH'(channel);
                expected_valids = '0;
                expected_valids[channel] = 1'b1;
            end
        end
        #1;
        if (selected_valid !== found || result !== expected ||
            selected_index !== expected_index || output_valids !== expected_valids)
            $fatal(1,
                   "minimum mismatch channels=%0d valids=%b valid=%b/%b result=%0d/%0d index=%0d/%0d onehot=%b/%b",
                   CHANNEL_COUNT, valids, selected_valid, found, result, expected,
                   selected_index, expected_index, output_valids, expected_valids);
    endtask

    initial begin
        values = '0;
        valids = '0;
        check_result();

        // Highest legal channel and non-power-of-two padding boundary.
        values[(CHANNEL_COUNT-1)*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(3);
        valids[CHANNEL_COUNT-1] = 1'b1;
        check_result();

        // Duplicate minima must retain the historical rightmost-on-tie rule.
        values = '1;
        valids = '1;
        values[0*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(7);
        values[(CHANNEL_COUNT/2)*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(7);
        values[(CHANNEL_COUNT-1)*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(7);
        check_result();
        if (!selected_valid || selected_index != INDEX_WIDTH'(CHANNEL_COUNT-1) ||
            !output_valids[CHANNEL_COUNT-1])
            $fatal(1, "rightmost duplicate minimum index was not selected");

        for (int iteration = 0; iteration < 10000; iteration++) begin
            valids = CHANNEL_COUNT'($urandom);
            for (int channel = 0; channel < CHANNEL_COUNT; channel++)
                values[channel*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'($urandom);
            check_result();
        end

        $display("MINIMUM_ROOT_COMPARATOR_PASS channels=%0d", CHANNEL_COUNT);
        $finish;
    end
endmodule
