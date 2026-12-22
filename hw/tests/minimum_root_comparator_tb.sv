`timescale 1ns / 1ps

module minimum_root_comparator_tb #(
    parameter int DATA_WIDTH = 9,
    parameter int CHANNEL_COUNT = 12
);
    localparam int INDEX_WIDTH = CHANNEL_COUNT > 1 ? $clog2(CHANNEL_COUNT) : 1;

    logic clk = 1'b0;
    logic clear = 1'b1;
    logic [CHANNEL_COUNT*DATA_WIDTH-1:0] values = '0;
    logic [CHANNEL_COUNT-1:0] valids = '0;
    logic [DATA_WIDTH-1:0] reference_value = '0;
    logic [DATA_WIDTH-1:0] result;
    logic selected_valid;
    logic selected_less_than_reference;
    logic selected_less_than_reference_next;
    logic [DATA_WIDTH-1:0] selected_reference_value;
    logic [INDEX_WIDTH-1:0] selected_index;
    logic [CHANNEL_COUNT-1:0] output_valids;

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
        .reference_value(reference_value),
        .result(result),
        .selected_valid(selected_valid),
        .selected_less_than_reference(selected_less_than_reference),
        .selected_less_than_reference_next(selected_less_than_reference_next),
        .selected_reference_value(selected_reference_value),
        .selected_index(selected_index),
        .output_valids(output_valids)
    );

    task automatic tick;
        @(posedge clk);
        #1;
    endtask

    task automatic reference_minimum(
        output logic expected_valid,
        output logic [DATA_WIDTH-1:0] expected_result,
        output logic [INDEX_WIDTH-1:0] expected_index,
        output logic [CHANNEL_COUNT-1:0] expected_valids
    );
        expected_valid = 1'b0;
        expected_result = '0;
        expected_index = '0;
        expected_valids = '0;
        // Each tree node selects its right operand on equality. Scanning in
        // channel order with <= yields the same ordered winner.
        for (int channel = 0; channel < CHANNEL_COUNT; channel++) begin
            if (valids[channel] &&
                (!expected_valid ||
                 values[channel*DATA_WIDTH +: DATA_WIDTH] <= expected_result)) begin
                expected_valid = 1'b1;
                expected_result = values[channel*DATA_WIDTH +: DATA_WIDTH];
                expected_index = INDEX_WIDTH'(channel);
                expected_valids = '0;
                expected_valids[channel] = 1'b1;
            end
        end
    endtask

    task automatic check_outputs(
        input string label_text,
        input logic expected_valid,
        input logic [DATA_WIDTH-1:0] expected_result,
        input logic expected_less_than_reference,
        input logic [DATA_WIDTH-1:0] expected_reference_value,
        input logic [INDEX_WIDTH-1:0] expected_index,
        input logic [CHANNEL_COUNT-1:0] expected_valids
    );
        if (selected_valid !== expected_valid || result !== expected_result ||
            selected_less_than_reference !== expected_less_than_reference ||
            selected_reference_value !== expected_reference_value ||
            selected_index !== expected_index || output_valids !== expected_valids)
            $fatal(1,
                   "%s mismatch valid=%b/%b result=%0d/%0d less_ref=%b/%b snapshot=%0d/%0d live_reference=%0d index=%0d/%0d onehot=%b/%b",
                   label_text, selected_valid, expected_valid, result, expected_result,
                   selected_less_than_reference, expected_less_than_reference,
                   selected_reference_value, expected_reference_value, reference_value,
                   selected_index, expected_index, output_valids, expected_valids);
    endtask

    task automatic capture_and_check(input string label_text);
        logic expected_valid;
        logic [DATA_WIDTH-1:0] expected_result;
        logic [INDEX_WIDTH-1:0] expected_index;
        logic [CHANNEL_COUNT-1:0] expected_valids;
        logic [DATA_WIDTH-1:0] expected_reference;

        reference_minimum(expected_valid, expected_result, expected_index,
                          expected_valids);
        expected_reference = reference_value;
        repeat (2) tick();
        check_outputs(label_text, expected_valid, expected_result,
                      expected_valid && expected_result < expected_reference,
                      expected_valid ? expected_reference : '0,
                      expected_index, expected_valids);
    endtask

    task automatic capture_change_reference_and_check(
        input string label_text,
        input logic [DATA_WIDTH-1:0] stale_reference,
        input logic [DATA_WIDTH-1:0] output_reference
    );
        logic expected_valid;
        logic [DATA_WIDTH-1:0] expected_result;
        logic [INDEX_WIDTH-1:0] expected_index;
        logic [CHANNEL_COUNT-1:0] expected_valids;

        reference_minimum(expected_valid, expected_result, expected_index,
                          expected_valids);
        reference_value = stale_reference;
        tick();
        reference_value = output_reference;
        tick();
        check_outputs(label_text, expected_valid, expected_result,
                      expected_valid && expected_result < output_reference,
                      expected_valid ? output_reference : '0,
                      expected_index, expected_valids);
    endtask

    initial begin
        logic held_valid;
        logic held_less_than_reference;
        logic [DATA_WIDTH-1:0] held_result;
        logic [DATA_WIDTH-1:0] held_reference;
        logic [INDEX_WIDTH-1:0] held_index;
        logic [CHANNEL_COUNT-1:0] held_valids;
        int unsigned random_state = 32'h6d696474;

        if (CHANNEL_COUNT < 4)
            $fatal(1, "mid-tree comparator test requires at least four channels");

        repeat (2) tick();
        check_outputs("initial clear", 1'b0, '0, 1'b0, '0, '0, '0);
        clear = 1'b0;

        // Every legal index, including a non-power-of-two final group, must
        // cross the boundary with value and validity intact.
        for (int winner = 0; winner < CHANNEL_COUNT; winner++) begin
            values = '1;
            valids = '0;
            values[winner*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(winner + 3);
            valids[winner] = 1'b1;
            capture_and_check("single group winner");
        end

        // Equal minima within and across contiguous groups retain the
        // rightmost physical channel.  The less-than-reference predicate and
        // its reference snapshot are taken at the registered decision boundary,
        // not at the input group-capture edge.
        values = '1;
        valids = '1;
        reference_value = DATA_WIDTH'(7);
        values[1*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(7);
        values[(CHANNEL_COUNT/2)*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(7);
        values[(CHANNEL_COUNT-1)*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(7);
        capture_and_check("cross-group rightmost tie equal reference");
        if (selected_less_than_reference !== 1'b0)
            $fatal(1, "equal winner must not be less than reference");
        reference_value = DATA_WIDTH'(8);
        #1;
        check_outputs("same captured tie holds registered reference predicate",
                      1'b1, DATA_WIDTH'(7), 1'b0, DATA_WIDTH'(7),
                      INDEX_WIDTH'(CHANNEL_COUNT-1),
                      ({{(CHANNEL_COUNT-1){1'b0}}, 1'b1} << (CHANNEL_COUNT-1)));
        tick();
        check_outputs("same captured tie lower than changed reference after final boundary",
                      1'b1, DATA_WIDTH'(7), 1'b1, DATA_WIDTH'(8),
                      INDEX_WIDTH'(CHANNEL_COUNT-1),
                      ({{(CHANNEL_COUNT-1){1'b0}}, 1'b1} << (CHANNEL_COUNT-1)));
        if (selected_index !== INDEX_WIDTH'(CHANNEL_COUNT-1))
            $fatal(1, "rightmost tie selected channel %0d", selected_index);

        // A non-power-of-two final group must also contribute to the parallel
        // less-than-reference OR, and changing reference between the group
        // capture and final boundary must update only the predicate, not the
        // selected winner identity.
        values = '1;
        valids = '0;
        values[0*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(6);
        values[(CHANNEL_COUNT-1)*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(4);
        valids[0] = 1'b1;
        valids[CHANNEL_COUNT-1] = 1'b1;
        capture_change_reference_and_check("partial final group live reference",
                                           DATA_WIDTH'(0), DATA_WIDTH'(5));

        // Changes after an edge cannot leak through the post-register half.
        held_valid = selected_valid;
        held_less_than_reference = selected_less_than_reference;
        held_result = result;
        held_reference = selected_reference_value;
        held_index = selected_index;
        held_valids = output_valids;
        values = '0;
        valids = '0;
        #1;
        check_outputs("mid-cycle hold", held_valid, held_result,
                      held_less_than_reference, held_reference, held_index, held_valids);
        capture_and_check("all invalid");

        // A candidate sampled while clear is asserted must never become a
        // stale winner after clear is released.
        values = '1;
        valids = '0;
        values[(CHANNEL_COUNT-1)*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(1);
        valids[CHANNEL_COUNT-1] = 1'b1;
        clear = 1'b1;
        tick();
        check_outputs("clear rejects stale winner", 1'b0, '0, 1'b0, '0, '0, '0);
        values = '0;
        valids = '0;
        clear = 1'b0;
        capture_and_check("post-clear empty capture");

        for (int iteration = 0; iteration < 10000; iteration++) begin
            valids = CHANNEL_COUNT'($urandom(random_state));
            reference_value = DATA_WIDTH'($urandom(random_state));
            for (int channel = 0; channel < CHANNEL_COUNT; channel++)
                values[channel*DATA_WIDTH +: DATA_WIDTH] =
                    DATA_WIDTH'($urandom(random_state));

            if ((iteration % 31) == 0) begin
                valids = '1;
                values[1*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(5);
                values[(CHANNEL_COUNT/2)*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(5);
                values[(CHANNEL_COUNT-1)*DATA_WIDTH +: DATA_WIDTH] = DATA_WIDTH'(5);
            end

            capture_and_check("random ordered winner");

            if ((iteration % 257) == 0) begin
                clear = 1'b1;
                tick();
                check_outputs("random clear", 1'b0, '0, 1'b0, '0, '0, '0);
                clear = 1'b0;
            end
        end

        $display("MINIMUM_ROOT_COMPARATOR_PASS channels=%0d", CHANNEL_COUNT);
        $finish;
    end
endmodule
