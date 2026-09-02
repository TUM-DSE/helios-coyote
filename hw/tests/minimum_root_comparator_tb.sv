`timescale 1ns / 1ps

module minimum_root_comparator_tb;
    localparam int DATA_WIDTH = 8;
    localparam int CHANNEL_COUNT = 6;

    logic [CHANNEL_COUNT*DATA_WIDTH-1:0] values;
    logic [CHANNEL_COUNT-1:0] valids;
    logic [DATA_WIDTH-1:0] result;
    logic [CHANNEL_COUNT-1:0] output_valids;

    min_val_less_8x_with_index #(
        .DATA_WIDTH(DATA_WIDTH),
        .CHANNEL_COUNT(CHANNEL_COUNT)
    ) dut (
        .values(values),
        .valids(valids),
        .result(result),
        .output_valids(output_valids)
    );

    initial begin
        logic found;
        logic [DATA_WIDTH-1:0] expected;
        logic [CHANNEL_COUNT-1:0] expected_valids;

        for (int iteration = 0; iteration < 2000; iteration++) begin
            values = {$urandom, $urandom};
            valids = $urandom;
            #1;

            found = 0;
            expected = 0;
            expected_valids = 0;
            for (int channel = 0; channel < CHANNEL_COUNT; channel++) begin
                if (valids[channel] &&
                    (!found || values[channel*DATA_WIDTH +: DATA_WIDTH] <= expected)) begin
                    found = 1;
                    expected = values[channel*DATA_WIDTH +: DATA_WIDTH];
                    expected_valids = CHANNEL_COUNT'(1 << channel);
                end
            end

            if (result !== expected || output_valids !== expected_valids)
                $fatal(1,
                       "minimum mismatch iteration=%0d valids=%b result=%0d/%0d selected=%b/%b",
                       iteration, valids, result, expected,
                       output_valids, expected_valids);
        end

        $display("MINIMUM_ROOT_COMPARATOR_PASS");
        $finish;
    end
endmodule
