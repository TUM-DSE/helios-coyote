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
        logic [ADDRESS_WIDTH-1:0] last_root_seen;
        logic [NEIGHBOR_COUNT-1:0] expected_parent_seen;
        bit saw_tie_commit;
        bit saw_final_commit;
        int middle_channel = NEIGHBOR_COUNT / 2;
        int last_channel = NEIGHBOR_COUNT - 1;

        if (NEIGHBOR_COUNT < 6)
            $fatal(1, "boundary test requires at least six neighbors");

        parent_a = parent_for(1);
        parent_b = parent_for(middle_channel);
        parent_c = parent_for(last_channel);

        // A lower value sampled while MERGE is not active is discarded even if
        // MERGE starts immediately afterward.  This is the stale-entry case:
        // the comparator's registered payload was sampled in IDLE and must not
        // commit after the stage transition.  A value held through a true MERGE
        // sampling edge is tested below by the tie/descending cases.
        reset_and_load();
        set_neighbor(last_channel, ADDRESS_WIDTH'(9));
        tick();
        check_atomic_state("idle stale candidate rejected", LOCAL_ADDRESS, '0);
        clear_neighbors();
        global_stage = STAGE_MERGE;
        repeat (4) begin
            tick();
            check_atomic_state("no stale merge-entry commit", LOCAL_ADDRESS, '0);
        end
        if (busy !== 1'b0)
            $fatal(1, "stale merge-entry candidate kept busy asserted");

        // Ties span contiguous pre-register groups; the rightmost equal lane
        // is the parent committed with the root and every directional copy.
        set_neighbor(1, ADDRESS_WIDTH'(17));
        set_neighbor(middle_channel, ADDRESS_WIDTH'(17));
        set_neighbor(last_channel, ADDRESS_WIDTH'(17));
        tick();
        check_atomic_state("tie capture edge", LOCAL_ADDRESS, '0);
        if (busy !== 1'b1)
            $fatal(1, "capture pending was not visible on the tie capture edge");
        clear_neighbors();
        saw_tie_commit = 1'b0;
        for (int wait_cycle = 0; wait_cycle < 6; wait_cycle++) begin
            tick();
            if (root === ADDRESS_WIDTH'(17)) begin
                check_atomic_state("tie commit/drain", ADDRESS_WIDTH'(17), parent_c);
                saw_tie_commit = 1'b1;
            end else begin
                check_atomic_state("tie waiting", LOCAL_ADDRESS, '0);
            end
            if (saw_tie_commit && busy === 1'b0)
                break;
        end
        if (!saw_tie_commit)
            $fatal(1, "tie winner did not commit");
        if (busy !== 1'b0)
            $fatal(1, "tie update did not drain");

        // Descending winners sampled on successive active MERGE clocks commit
        // in monotonic order and retain the matching parent bit at every public
        // root value.  The local candidate/publication split may insert bubbles,
        // but it cannot reorder or drop a lower winner.
        reset_and_load();
        enter_merge_empty();
        set_neighbor(0, ADDRESS_WIDTH'(40));
        set_neighbor(1, ADDRESS_WIDTH'(40));
        tick();
        clear_neighbors();
        set_neighbor(2, ADDRESS_WIDTH'(30));
        set_neighbor(middle_channel, ADDRESS_WIDTH'(30));
        tick();
        clear_neighbors();
        set_neighbor(last_channel - 1, ADDRESS_WIDTH'(20));
        set_neighbor(last_channel, ADDRESS_WIDTH'(20));
        tick();
        clear_neighbors();

        last_root_seen = LOCAL_ADDRESS;
        saw_final_commit = 1'b0;
        for (int wait_cycle = 0; wait_cycle < 14; wait_cycle++) begin
            tick();
            if (root > last_root_seen)
                $fatal(1, "root increased during descending commits: %0d -> %0d",
                       last_root_seen, root);
            last_root_seen = root;
            if (root === LOCAL_ADDRESS) begin
                expected_parent_seen = '0;
            end else if (root === ADDRESS_WIDTH'(40)) begin
                expected_parent_seen = parent_a;
            end else if (root === ADDRESS_WIDTH'(30)) begin
                expected_parent_seen = parent_b;
            end else if (root === ADDRESS_WIDTH'(20)) begin
                expected_parent_seen = parent_c;
                saw_final_commit = 1'b1;
            end else begin
                $fatal(1, "unexpected intermediate root during descending commits: %0d", root);
            end
            check_atomic_state("descending commit/drain", root, expected_parent_seen);
            if (saw_final_commit && busy === 1'b0)
                break;
            if (!saw_final_commit && busy !== 1'b1)
                $fatal(1, "busy dropped before descending updates reached the minimum");
        end
        if (!saw_final_commit)
            $fatal(1, "descending updates did not reach the minimum root");
        if (busy !== 1'b0)
            $fatal(1, "descending updates did not drain");

        // A MERGE exit clears an uncommitted local candidate.  Root/parent state
        // may only publish while MERGE is active; re-entry without a fresh
        // candidate must remain stale-free.
        reset_and_load();
        enter_merge_empty();
        set_neighbor(1, ADDRESS_WIDTH'(33));
        tick();
        check_atomic_state("exit A capture", LOCAL_ADDRESS, '0);

        clear_neighbors();
        set_neighbor(last_channel, ADDRESS_WIDTH'(11));
        global_stage = STAGE_IDLE;
        tick();
        check_atomic_state("pending cleared on merge exit", LOCAL_ADDRESS, '0);

        clear_neighbors();
        tick();
        check_atomic_state("transition capture discarded", LOCAL_ADDRESS, '0);
        global_stage = STAGE_MERGE;
        repeat (4) begin
            tick();
            check_atomic_state("stale-free merge re-entry", LOCAL_ADDRESS, '0);
        end
        if (busy !== 1'b0)
            $fatal(1, "busy did not clear after stale-free merge re-entry");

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
