`timescale 1ns / 1ps

module processing_unit_root_pipeline_tb #(
    parameter int NEIGHBOR_COUNT = 6,
    parameter int ADDRESS_WIDTH = 6
);
    localparam int EXPOSED_DATA_SIZE = ADDRESS_WIDTH + 7;
    localparam logic [2:0] STAGE_IDLE = 3'd0;
    localparam logic [2:0] STAGE_MEASUREMENT_LOADING = 3'd1;
    localparam logic [2:0] STAGE_MERGE = 3'd3;
    localparam logic [ADDRESS_WIDTH-1:0] LOCAL_ADDRESS = ADDRESS_WIDTH'(45);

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
    logic odd;
    logic [ADDRESS_WIDTH-1:0] root;
    logic busy;

    always #2 clk = ~clk;

    processing_unit #(
        .ADDRESS_WIDTH(ADDRESS_WIDTH),
        .NEIGHBOR_COUNT(NEIGHBOR_COUNT),
        .ADDRESS(LOCAL_ADDRESS)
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

    task automatic set_neighbor_root(input int channel, input logic [ADDRESS_WIDTH-1:0] value);
        input_data[channel*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] = value;
    endtask

    task automatic tick;
        @(posedge clk);
        #1;
    endtask

    task automatic check_root_outputs(input int iteration, input int cycle);
        for (int channel = 0; channel < NEIGHBOR_COUNT; channel++) begin
            if (output_data[channel*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] !== root)
                $fatal(1,
                       "directional root copy mismatch iteration=%0d cycle=%0d channel=%0d local=%0d output=%0d",
                       iteration, cycle, channel, root,
                       output_data[channel*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH]);
        end
    endtask

    function automatic logic [NEIGHBOR_COUNT-1:0] read_parent_vector;
        logic [NEIGHBOR_COUNT-1:0] value;
        value = '0;
        for (int channel = 0; channel < NEIGHBOR_COUNT; channel++)
            value[channel] = output_data[channel*EXPOSED_DATA_SIZE + ADDRESS_WIDTH];
        return value;
    endfunction

    function automatic logic [31:0] next_random(input logic [31:0] value);
        logic [31:0] mixed;
        mixed = value;
        mixed = mixed ^ (mixed << 13);
        mixed = mixed ^ (mixed >> 17);
        mixed = mixed ^ (mixed << 5);
        return mixed;
    endfunction

    initial begin
        logic [31:0] random_state;
        logic found;
        logic [ADDRESS_WIDTH-1:0] candidate;
        logic [ADDRESS_WIDTH-1:0] expected_root;
        logic [NEIGHBOR_COUNT-1:0] expected_parent;
        logic [NEIGHBOR_COUNT-1:0] observed_parent;

        set_neighbor_root(0, ADDRESS_WIDTH'(40));
        set_neighbor_root(1, ADDRESS_WIDTH'(12));
        set_neighbor_root(2, ADDRESS_WIDTH'(7));
        set_neighbor_root(3, ADDRESS_WIDTH'(30));
        set_neighbor_root(4, ADDRESS_WIDTH'(7));
        set_neighbor_root(5, ADDRESS_WIDTH'(50));
        neighbor_fully_grown = '0;
        neighbor_fully_grown[5:0] = '1;

        repeat (2) tick();
        reset = 0;
        global_stage = STAGE_MEASUREMENT_LOADING;
        repeat (2) tick();
        if (root !== LOCAL_ADDRESS)
            $fatal(1, "measurement loading did not initialize root: %0d", root);
        if (read_parent_vector() !== '0)
            $fatal(1, "measurement loading did not clear parent vector");
        check_root_outputs(-1, 0);

        global_stage = STAGE_MERGE;
        repeat (2) begin
            tick();
            check_root_outputs(-1, 1);
            if (read_parent_vector() !== '0)
                $fatal(1, "parent changed before the registered commit boundary");
        end
        if (root !== LOCAL_ADDRESS)
            $fatal(1, "root changed before registered minimum was available: %0d", root);
        tick();
        check_root_outputs(-1, 2);
        if (root !== ADDRESS_WIDTH'(7))
            $fatal(1, "registered minimum did not propagate: %0d", root);
        if (read_parent_vector() !== (NEIGHBOR_COUNT'(1) << 4))
            $fatal(1, "root and decoded rightmost parent did not commit atomically");

        set_neighbor_root(1, ADDRESS_WIDTH'(3));
        repeat (2) begin
            tick();
            check_root_outputs(-1, 3);
        end
        if (root !== ADDRESS_WIDTH'(3))
            $fatal(1, "subsequent iterative minimum did not propagate: %0d", root);
        if (read_parent_vector() !== (NEIGHBOR_COUNT'(1) << 1))
            $fatal(1, "subsequent decoded parent did not commit with root");

        repeat (2) tick();
        if (busy !== 1'b0)
            $fatal(1, "processing unit did not converge after the pipeline drained");

        if (NEIGHBOR_COUNT == 12) begin
            random_state = 32'h6d2b79f5;
            for (int iteration = 0; iteration < 2048; iteration++) begin
                global_stage = STAGE_MEASUREMENT_LOADING;
                repeat (2) tick();
                check_root_outputs(iteration, 0);
                if (root !== LOCAL_ADDRESS)
                    $fatal(1, "random recurrence did not reload root iteration=%0d root=%0d",
                           iteration, root);

                input_data = '0;
                random_state = next_random(random_state);
                neighbor_fully_grown = random_state[NEIGHBOR_COUNT-1:0];
                random_state = next_random(random_state);
                neighbor_is_boundary = random_state[NEIGHBOR_COUNT-1:0];
                found = 1'b0;
                expected_root = LOCAL_ADDRESS;
                expected_parent = '0;
                for (int channel = 0; channel < NEIGHBOR_COUNT; channel++) begin
                    random_state = next_random(random_state);
                    candidate = random_state[ADDRESS_WIDTH-1:0];
                    set_neighbor_root(channel, candidate);
                    if (neighbor_fully_grown[channel] && !neighbor_is_boundary[channel] &&
                        (!found || candidate <= expected_root)) begin
                        found = 1'b1;
                        expected_root = candidate;
                        expected_parent = '0;
                        expected_parent[channel] = 1'b1;
                    end
                end
                if (!found || expected_root >= LOCAL_ADDRESS) begin
                    expected_root = LOCAL_ADDRESS;
                    expected_parent = '0;
                end

                global_stage = STAGE_MERGE;
                tick();
                check_root_outputs(iteration, 1);
                if (root !== LOCAL_ADDRESS)
                    $fatal(1, "random recurrence changed one cycle early iteration=%0d", iteration);
                tick();
                check_root_outputs(iteration, 2);
                if (root !== LOCAL_ADDRESS)
                    $fatal(1, "random recurrence bypassed comparator register iteration=%0d", iteration);
                if (expected_root < LOCAL_ADDRESS && busy !== 1'b1)
                    $fatal(1, "MERGE busy missed comparator capture iteration=%0d", iteration);

                tick();
                check_root_outputs(iteration, 3);
                if (root !== expected_root)
                    $fatal(1,
                           "random recurrence mismatch iteration=%0d root=%0d expected=%0d",
                           iteration, root, expected_root);
                observed_parent = read_parent_vector();
                if (observed_parent !== expected_parent)
                    $fatal(1,
                           "random parent mismatch iteration=%0d parent=%b expected=%b",
                           iteration, observed_parent, expected_parent);
                if (expected_root < LOCAL_ADDRESS && busy !== 1'b1)
                    $fatal(1, "MERGE busy dropped on root commit iteration=%0d", iteration);

                tick();
                check_root_outputs(iteration, 4);
                if (expected_root < LOCAL_ADDRESS && busy !== 1'b1)
                    $fatal(1, "MERGE busy dropped before drain iteration=%0d", iteration);
                tick();
                check_root_outputs(iteration, 5);
                if (busy !== 1'b0)
                    $fatal(1, "MERGE busy did not drain iteration=%0d", iteration);
            end
        end

        $display("PROCESSING_UNIT_ROOT_PIPELINE_PASS channels=%0d", NEIGHBOR_COUNT);
        $finish;
    end
endmodule
