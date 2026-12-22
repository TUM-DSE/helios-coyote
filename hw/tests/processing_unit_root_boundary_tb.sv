`timescale 1ns / 1ps

module processing_unit_root_boundary_tb #(
    parameter int NEIGHBOR_COUNT = 6,
    parameter int ADDRESS_WIDTH = 6
);
    localparam int EXPOSED_DATA_SIZE = ADDRESS_WIDTH + 7;
    localparam logic [2:0] STAGE_IDLE = 3'd0;
    localparam logic [2:0] STAGE_MEASUREMENT_LOADING = 3'd1;
    localparam logic [2:0] STAGE_MERGE = 3'd3;
    localparam logic [ADDRESS_WIDTH-1:0] LOCAL_ADDRESS =
        {ADDRESS_WIDTH{1'b1}} - ADDRESS_WIDTH'(5);

    logic clk = 1'b0;
    logic reset = 1'b1;
    logic measurement = 1'b0;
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

    task automatic tick;
        @(posedge clk);
        #1;
    endtask

    task automatic clear_neighbors;
        input_data = '0;
        neighbor_fully_grown = '0;
        neighbor_is_boundary = '0;
    endtask

    task automatic set_neighbor(
        input int channel,
        input logic [ADDRESS_WIDTH-1:0] value
    );
        input_data[channel*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] = value;
        neighbor_fully_grown[channel] = 1'b1;
    endtask

    function automatic logic [NEIGHBOR_COUNT-1:0] parent_at_outputs;
        logic [NEIGHBOR_COUNT-1:0] value;
        value = '0;
        for (int channel = 0; channel < NEIGHBOR_COUNT; channel++)
            value[channel] = output_data[channel*EXPOSED_DATA_SIZE + ADDRESS_WIDTH];
        return value;
    endfunction

    function automatic logic [NEIGHBOR_COUNT-1:0] parent_for(input int channel);
        logic [NEIGHBOR_COUNT-1:0] value;
        value = '0;
        value[channel] = 1'b1;
        return value;
    endfunction

    task automatic check_atomic_state(
        input string label_text,
        input logic [ADDRESS_WIDTH-1:0] expected_root,
        input logic [NEIGHBOR_COUNT-1:0] expected_parent
    );
        if (root !== expected_root || parent_at_outputs() !== expected_parent)
            $fatal(1,
                   "%s root/parent mismatch root=%0d/%0d parent=%b/%b",
                   label_text, root, expected_root, parent_at_outputs(), expected_parent);
        for (int channel = 0; channel < NEIGHBOR_COUNT; channel++) begin
            if (output_data[channel*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] !== root)
                $fatal(1,
                       "%s directional copy %0d is not atomic with root (%0d/%0d)",
                       label_text, channel,
                       output_data[channel*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH], root);
        end
    endtask

    task automatic reset_and_load;
        clear_neighbors();
        global_stage = STAGE_IDLE;
        reset = 1'b1;
        repeat (2) tick();
        reset = 1'b0;
        global_stage = STAGE_MEASUREMENT_LOADING;
        repeat (2) tick();
        check_atomic_state("measurement load", LOCAL_ADDRESS, '0);
        if (busy !== 1'b0)
            $fatal(1, "reset did not clear busy");
    endtask

    task automatic enter_merge_empty;
        clear_neighbors();
        global_stage = STAGE_MERGE;
        tick();
        check_atomic_state("merge entry alignment", LOCAL_ADDRESS, '0);
        tick();
        check_atomic_state("merge entry empty capture", LOCAL_ADDRESS, '0);
        if (busy !== 1'b0)
            $fatal(1, "empty merge entry asserted busy");
    endtask

    initial begin
        logic [NEIGHBOR_COUNT-1:0] parent_a;
        logic [NEIGHBOR_COUNT-1:0] parent_b;
        logic [NEIGHBOR_COUNT-1:0] parent_c;
        int middle_channel = NEIGHBOR_COUNT / 2;
        int last_channel = NEIGHBOR_COUNT - 1;
        int drain_cycles;

        if (NEIGHBOR_COUNT < 6)
            $fatal(1, "boundary test requires at least six neighbors");

        parent_a = parent_for(1);
        parent_b = parent_for(middle_channel);
        parent_c = parent_for(last_channel);

        // A lower value present before MERGE is repeatedly cleared and cannot
        // leak into the first recurrence. A value sampled once MERGE is active
        // commits on exactly the following edge.
        reset_and_load();
        set_neighbor(last_channel, ADDRESS_WIDTH'(9));
        global_stage = STAGE_MERGE;
        tick();
        check_atomic_state("pre-merge candidate rejected", LOCAL_ADDRESS, '0);
        clear_neighbors();
        tick();
        tick();
        check_atomic_state("no stale merge-entry commit", LOCAL_ADDRESS, '0);
        if (busy !== 1'b0)
            $fatal(1, "stale merge-entry candidate kept busy asserted");

        // Ties span contiguous pre-register groups; the rightmost equal lane
        // is the parent committed with the root and every directional copy.
        set_neighbor(1, ADDRESS_WIDTH'(17));
        set_neighbor(middle_channel, ADDRESS_WIDTH'(17));
        set_neighbor(last_channel, ADDRESS_WIDTH'(17));
        tick();
        check_atomic_state("tie group-capture edge", LOCAL_ADDRESS, '0);
        if (busy !== 1'b0)
            $fatal(1, "busy asserted before the registered decision boundary");
        clear_neighbors();
        tick();
        check_atomic_state("tie decision edge", LOCAL_ADDRESS, '0);
        if (busy !== 1'b1)
            $fatal(1, "registered decision was not reported busy before commit");
        tick();
        check_atomic_state("tie commit edge", ADDRESS_WIDTH'(17), parent_c);
        if (busy !== 1'b1)
            $fatal(1, "pending update was not busy on the tie commit edge");
        for (drain_cycles = 0; drain_cycles < 8 && busy !== 1'b0; drain_cycles++)
            tick();
        if (busy !== 1'b0)
            $fatal(1, "settle drain did not end within the declared bound");

        // Three descending winners are accepted on consecutive clocks. Each
        // result commits one edge after its own capture without a bubble.
        reset_and_load();
        enter_merge_empty();
        set_neighbor(0, ADDRESS_WIDTH'(40));
        set_neighbor(1, ADDRESS_WIDTH'(40));
        tick();
        check_atomic_state("consecutive A group capture", LOCAL_ADDRESS, '0);
        if (busy !== 1'b0)
            $fatal(1, "consecutive A asserted busy before decision boundary");

        clear_neighbors();
        set_neighbor(2, ADDRESS_WIDTH'(30));
        set_neighbor(middle_channel, ADDRESS_WIDTH'(30));
        tick();
        check_atomic_state("consecutive A decision B group capture", LOCAL_ADDRESS,
                           '0);
        if (busy !== 1'b1)
            $fatal(1, "consecutive A decision was not reported busy before commit");

        clear_neighbors();
        set_neighbor(last_channel - 1, ADDRESS_WIDTH'(20));
        set_neighbor(last_channel, ADDRESS_WIDTH'(20));
        tick();
        check_atomic_state("consecutive A commit B decision C group capture",
                           ADDRESS_WIDTH'(40), parent_a);
        if (busy !== 1'b1)
            $fatal(1, "busy dropped on consecutive A commit");

        clear_neighbors();
        tick();
        check_atomic_state("consecutive B commit C decision", ADDRESS_WIDTH'(30),
                           parent_b);
        if (busy !== 1'b1)
            $fatal(1, "busy dropped on consecutive B commit");

        tick();
        check_atomic_state("consecutive C commit", ADDRESS_WIDTH'(20), parent_c);
        if (busy !== 1'b1)
            $fatal(1, "busy dropped on consecutive C commit");
        for (drain_cycles = 0; drain_cycles < 8 && busy !== 1'b0; drain_cycles++)
            tick();
        if (busy !== 1'b0)
            $fatal(1, "consecutive update settle drain did not finish within the declared bound");

        // On an adversarial MERGE exit, an already pending winner commits on
        // the existing edge. A different input captured on that transition is
        // then cleared outside MERGE and cannot reappear after re-entry.
        reset_and_load();
        enter_merge_empty();
        set_neighbor(1, ADDRESS_WIDTH'(33));
        tick();
        check_atomic_state("exit A group capture", LOCAL_ADDRESS, '0);
        tick();
        check_atomic_state("exit A decision", LOCAL_ADDRESS, '0);

        clear_neighbors();
        set_neighbor(last_channel, ADDRESS_WIDTH'(11));
        global_stage = STAGE_IDLE;
        tick();
        check_atomic_state("pending commit on merge exit", ADDRESS_WIDTH'(33),
                           parent_a);

        clear_neighbors();
        tick();
        check_atomic_state("transition capture discarded", ADDRESS_WIDTH'(33),
                           parent_a);
        global_stage = STAGE_MERGE;
        tick();
        tick();
        tick();
        check_atomic_state("stale-free merge re-entry", ADDRESS_WIDTH'(33),
                           parent_a);
        if (busy !== 1'b0)
            $fatal(1, "busy did not clear after stale-free merge re-entry");
        tick();
        check_atomic_state("stale-free extra recurrence", ADDRESS_WIDTH'(33),
                           parent_a);

        // Reset and measurement loading restore the same public root, parent,
        // directional-copy, and empty-pipeline state after adversarial traffic.
        reset_and_load();
        enter_merge_empty();
        tick();
        check_atomic_state("post-reset empty recurrence", LOCAL_ADDRESS, '0);
        if (busy !== 1'b0)
            $fatal(1, "post-reset comparator pipeline was not empty");

        $display("PROCESSING_UNIT_ROOT_BOUNDARY_PASS channels=%0d", NEIGHBOR_COUNT);
        $finish;
    end
endmodule
