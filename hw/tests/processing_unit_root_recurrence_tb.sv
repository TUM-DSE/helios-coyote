`timescale 1ns / 1ps

module processing_unit_root_recurrence_tb #(
    parameter int ADDRESS_WIDTH = 10,
    parameter int NEIGHBOR_COUNT = 12,
    parameter int UNIT_ADDRESS = 900
);
    localparam int EXPOSED_DATA_SIZE = ADDRESS_WIDTH + 7;
    localparam logic [2:0] STAGE_IDLE = 3'd0;
    localparam logic [2:0] STAGE_MEASUREMENT_LOADING = 3'd1;
    localparam logic [2:0] STAGE_MERGE = 3'd3;

    logic clk = 0;
    logic reset = 1;
    logic measurement = 0;
    logic measurement_out;
    logic [2:0] global_stage = STAGE_IDLE;
    logic [NEIGHBOR_COUNT-1:0] neighbor_fully_grown = '0;
    logic neighbor_increase;
    logic [NEIGHBOR_COUNT-1:0] neighbor_is_boundary = '0;
    logic [NEIGHBOR_COUNT-1:0] neighbor_is_error;
    logic [NEIGHBOR_COUNT*EXPOSED_DATA_SIZE-1:0] input_data = '0;
    logic [NEIGHBOR_COUNT*EXPOSED_DATA_SIZE-1:0] output_data;
    logic [NEIGHBOR_COUNT-1:0] observed_parent;
    logic odd;
    logic [ADDRESS_WIDTH-1:0] root;
    logic busy;

    logic [ADDRESS_WIDTH-1:0] expected_root;
    logic [NEIGHBOR_COUNT-1:0] expected_parent;

    always #2 clk = ~clk;

    for (genvar channel = 0; channel < NEIGHBOR_COUNT; channel++) begin : parent_outputs
        assign observed_parent[channel] =
            output_data[channel*EXPOSED_DATA_SIZE + ADDRESS_WIDTH];
    end

    processing_unit #(
        .ADDRESS_WIDTH(ADDRESS_WIDTH),
        .NEIGHBOR_COUNT(NEIGHBOR_COUNT),
        .ADDRESS(UNIT_ADDRESS)
    ) dut (
        .clk(clk),
        .reset(reset),
        .measurement(measurement),
        .measurement_out(measurement_out),
        .global_stage(global_stage),
        .neighbor_fully_grown(neighbor_fully_grown),
        .neighbor_increase(neighbor_increase),
        .neighbor_is_boundary(neighbor_is_boundary),
        .neighbor_is_error(neighbor_is_error),
        .input_data(input_data),
        .output_data(output_data),
        .odd(odd),
        .root(root),
        .busy(busy)
    );

    task automatic set_neighbor_root(
        input int channel,
        input logic [ADDRESS_WIDTH-1:0] value
    );
        input_data[channel*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] = value;
    endtask

    task automatic tick;
        @(posedge clk);
        #1;
    endtask

    task automatic reload_root;
        input_data = '0;
        neighbor_fully_grown = '0;
        neighbor_is_boundary = '0;
        global_stage = STAGE_MEASUREMENT_LOADING;
        repeat (2) tick();
        global_stage = STAGE_MERGE;
        tick();

        expected_root = ADDRESS_WIDTH'(UNIT_ADDRESS);
        expected_parent = '0;
        if (root !== expected_root || observed_parent !== expected_parent)
            $fatal(1,
                   "measurement loading mismatch root=%0d/%0d parent=%b/%b",
                   root, expected_root, observed_parent, expected_parent);
    endtask

    task automatic reference_minimum(
        output logic found,
        output logic [ADDRESS_WIDTH-1:0] minimum,
        output logic [NEIGHBOR_COUNT-1:0] selected_parent
    );
        found = 1'b0;
        minimum = '0;
        selected_parent = '0;
        // The canonical reducer selects the right operand on equality.
        // Scanning all physical lanes low-to-high with <= is equivalent.
        for (int channel = 0; channel < NEIGHBOR_COUNT; channel++) begin
            if (neighbor_fully_grown[channel] &&
                !neighbor_is_boundary[channel] &&
                (!found ||
                 input_data[channel*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] <= minimum)) begin
                found = 1'b1;
                minimum = input_data[channel*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH];
                selected_parent = '0;
                selected_parent[channel] = 1'b1;
            end
        end
    endtask

    task automatic check_merge_step(
        input string label_text,
        input logic check_exact_busy
    );
        logic found;
        logic update_expected;
        logic [ADDRESS_WIDTH-1:0] minimum;
        logic [NEIGHBOR_COUNT-1:0] selected_parent;

        reference_minimum(found, minimum, selected_parent);
        update_expected = found && minimum < expected_root;
        if (update_expected) begin
            expected_root = minimum;
            expected_parent = selected_parent;
        end

        tick();
        if (root !== expected_root || observed_parent !== expected_parent)
            $fatal(1,
                   "%s recurrence mismatch root=%0d/%0d parent=%b/%b",
                   label_text, root, expected_root,
                   observed_parent, expected_parent);
        if (check_exact_busy && busy !== update_expected)
            $fatal(1, "%s busy mismatch busy=%b expected=%b",
                   label_text, busy, update_expected);
    endtask

    initial begin
        logic [NEIGHBOR_COUNT-1:0] selected_lanes;
        selected_lanes = '0;

        repeat (2) tick();
        reset = 0;

        // Every one of the 12 circuit-level lanes can become the parent. The
        // root and parent must consume that cycle's reduction on the first
        // active merge edge, and busy must drain on the immediately following
        // stable edge rather than retaining a pipeline hold.
        for (int winner = 0; winner < NEIGHBOR_COUNT; winner++) begin
            reload_root();
            neighbor_fully_grown = '1;
            for (int channel = 0; channel < NEIGHBOR_COUNT; channel++)
                set_neighbor_root(channel, ADDRESS_WIDTH'(700 + channel));
            set_neighbor_root(winner, ADDRESS_WIDTH'(100 + winner));

            check_merge_step("directed lane update", 1'b1);
            if (!observed_parent[winner])
                $fatal(1, "lane %0d was not selected as parent", winner);
            selected_lanes[winner] = 1'b1;

            check_merge_step("stable busy drain", 1'b1);
        end
        if (selected_lanes !== '1)
            $fatal(1, "not every circuit lane was selected: %b", selected_lanes);

        // A strict-lower update chooses the rightmost duplicate minimum.
        reload_root();
        neighbor_fully_grown = '1;
        for (int channel = 0; channel < NEIGHBOR_COUNT; channel++)
            set_neighbor_root(channel, ADDRESS_WIDTH'(600 + channel));
        set_neighbor_root(1, ADDRESS_WIDTH'(77));
        set_neighbor_root(6, ADDRESS_WIDTH'(77));
        set_neighbor_root(10, ADDRESS_WIDTH'(77));
        check_merge_step("rightmost tie", 1'b1);
        if (observed_parent !== (NEIGHBOR_COUNT'(1) << 10))
            $fatal(1, "rightmost tie selected wrong parent: %b", observed_parent);

        // Equality with the current root is not an update. Even if the current
        // reduction would select another rightmost lane, the canonical strict
        // recurrence retains the established parent and does not hold busy.
        for (int channel = 0; channel < NEIGHBOR_COUNT; channel++)
            set_neighbor_root(channel, ADDRESS_WIDTH'(500 + channel));
        set_neighbor_root(2, ADDRESS_WIDTH'(77));
        set_neighbor_root(11, ADDRESS_WIDTH'(77));
        check_merge_step("strict equal root", 1'b1);
        if (observed_parent !== (NEIGHBOR_COUNT'(1) << 10))
            $fatal(1, "equal root changed the established parent: %b", observed_parent);

        // A later strictly lower tied root updates both fields together.
        set_neighbor_root(3, ADDRESS_WIDTH'(33));
        set_neighbor_root(8, ADDRESS_WIDTH'(33));
        set_neighbor_root(11, ADDRESS_WIDTH'(33));
        check_merge_step("lower rightmost tie", 1'b1);
        if (observed_parent !== (NEIGHBOR_COUNT'(1) << 11))
            $fatal(1, "lower tie selected wrong parent: %b", observed_parent);
        check_merge_step("lower tie busy drain", 1'b1);

        reload_root();
        neighbor_fully_grown = '0;
        check_merge_step("all invalid", 1'b1);

        // Differentially compare the complete d9-width recurrence against a
        // direct canonical model, including disabled and boundary lanes.
        for (int iteration = 0; iteration < 10000; iteration++) begin
            reload_root();
            input_data = '0;
            neighbor_fully_grown = NEIGHBOR_COUNT'($urandom);
            neighbor_is_boundary = NEIGHBOR_COUNT'($urandom);
            for (int channel = 0; channel < NEIGHBOR_COUNT; channel++)
                set_neighbor_root(channel, ADDRESS_WIDTH'($urandom));
            check_merge_step("random differential", 1'b0);
        end

        $display("PROCESSING_UNIT_ROOT_RECURRENCE_PASS width=%0d lanes=%0d",
                 ADDRESS_WIDTH, NEIGHBOR_COUNT);
        $finish;
    end
endmodule
