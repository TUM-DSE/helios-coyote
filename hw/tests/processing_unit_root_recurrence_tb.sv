`timescale 1ns / 1ps

module processing_unit_root_recurrence_tb #(
    parameter int ADDRESS_WIDTH = 10,
    parameter int NEIGHBOR_COUNT = 12,
    parameter int UNIT_ADDRESS = 900
);
    localparam int EXPOSED_DATA_SIZE = ADDRESS_WIDTH + 7;
    localparam int INDEX_WIDTH = NEIGHBOR_COUNT > 1 ? $clog2(NEIGHBOR_COUNT) : 1;
    localparam int RANDOM_CASES = 4096;
    localparam logic [2:0] STAGE_IDLE = 3'd0;
    localparam logic [2:0] STAGE_MEASUREMENT_LOADING = 3'd1;
    localparam logic [2:0] STAGE_MERGE = 3'd3;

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
    logic [NEIGHBOR_COUNT-1:0] observed_parent;
    logic odd;
    logic [ADDRESS_WIDTH-1:0] root;
    logic busy;

    logic [ADDRESS_WIDTH-1:0] model_root;
    logic [NEIGHBOR_COUNT-1:0] model_parent;
    logic model_candidate_valid;
    logic [ADDRESS_WIDTH-1:0] model_candidate_value;
    logic [INDEX_WIDTH-1:0] model_candidate_index;
    logic model_update_hold;
    logic model_touching_boundary;
    int update_count = 0;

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

    task automatic tick;
        @(posedge clk);
        #1;
    endtask

    task automatic set_neighbor_root(
        input int channel,
        input logic [ADDRESS_WIDTH-1:0] value
    );
        input_data[channel*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] = value;
    endtask

    task automatic reference_minimum(
        output logic candidate_valid,
        output logic [ADDRESS_WIDTH-1:0] candidate_value,
        output logic [INDEX_WIDTH-1:0] candidate_index
    );
        candidate_valid = 1'b0;
        candidate_value = '0;
        candidate_index = '0;
        for (int channel = 0; channel < NEIGHBOR_COUNT; channel++) begin
            if (neighbor_fully_grown[channel] && !neighbor_is_boundary[channel] &&
                (!candidate_valid ||
                 input_data[channel*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] <=
                    candidate_value)) begin
                candidate_valid = 1'b1;
                candidate_value =
                    input_data[channel*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH];
                candidate_index = INDEX_WIDTH'(channel);
            end
        end
    endtask

    task automatic reload_root;
        input_data = '0;
        neighbor_fully_grown = '0;
        neighbor_is_boundary = '0;
        global_stage = STAGE_IDLE;
        reset = 1'b1;
        repeat (2) tick();
        reset = 1'b0;
        global_stage = STAGE_MEASUREMENT_LOADING;
        repeat (2) tick();

        model_root = ADDRESS_WIDTH'(UNIT_ADDRESS);
        model_parent = '0;
        model_candidate_valid = 1'b0;
        model_candidate_value = '0;
        model_candidate_index = '0;
        model_update_hold = 1'b0;
        model_touching_boundary = 1'b0;

        global_stage = STAGE_MERGE;
        tick();
        if (root !== model_root || observed_parent !== model_parent || busy !== 1'b0)
            $fatal(1,
                   "reload mismatch root=%0d/%0d parent=%b/%b busy=%b",
                   root, model_root, observed_parent, model_parent, busy);
    endtask

    // This is the cycle-level recurrence of the registered source: the root
    // consumes the previously sampled candidate while the comparator samples
    // the current inputs. Moving the register within the tree must not alter it.
    task automatic model_step(input string label_text);
        logic input_candidate_valid;
        logic [ADDRESS_WIDTH-1:0] input_candidate_value;
        logic [INDEX_WIDTH-1:0] input_candidate_index;
        logic update_pending;
        logic capture_pending;
        logic expected_busy;
        logic next_touching_boundary;

        reference_minimum(input_candidate_valid, input_candidate_value,
                          input_candidate_index);
        update_pending = model_candidate_valid &&
                         model_candidate_value < model_root;
        capture_pending = input_candidate_valid &&
                          input_candidate_value < model_root;
        next_touching_boundary = |neighbor_is_boundary;
        expected_busy = capture_pending || update_pending || model_update_hold ||
                        next_touching_boundary != model_touching_boundary;

        if (update_pending) begin
            model_root = model_candidate_value;
            model_parent = NEIGHBOR_COUNT'(1) << model_candidate_index;
            update_count++;
        end
        model_candidate_valid = input_candidate_valid;
        model_candidate_value = input_candidate_value;
        model_candidate_index = input_candidate_index;
        model_update_hold = update_pending;
        model_touching_boundary = next_touching_boundary;

        tick();
        if (root !== model_root || observed_parent !== model_parent)
            $fatal(1,
                   "%s recurrence mismatch root=%0d/%0d parent=%b/%b",
                   label_text, root, model_root, observed_parent, model_parent);
        if (busy !== expected_busy)
            $fatal(1, "%s busy mismatch busy=%b expected=%b",
                   label_text, busy, expected_busy);
    endtask

    task automatic randomize_candidate(input int unsigned case_index,
                                       inout int unsigned random_state);
        int forced_channel;
        logic [ADDRESS_WIDTH-1:0] tie_value;

        input_data = '0;
        neighbor_fully_grown = NEIGHBOR_COUNT'($urandom(random_state));
        neighbor_is_boundary = NEIGHBOR_COUNT'($urandom(random_state));
        forced_channel = case_index % NEIGHBOR_COUNT;
        neighbor_fully_grown[forced_channel] = 1'b1;
        neighbor_is_boundary[forced_channel] = 1'b0;
        for (int channel = 0; channel < NEIGHBOR_COUNT; channel++)
            set_neighbor_root(channel, ADDRESS_WIDTH'($urandom(random_state)));

        // Force regular ties in separate four-lane groups so value, validity,
        // and index all have to stay aligned across the midpoint register.
        if ((case_index % 17) == 0) begin
            tie_value = ADDRESS_WIDTH'(case_index % UNIT_ADDRESS);
            neighbor_fully_grown[1] = 1'b1;
            neighbor_fully_grown[NEIGHBOR_COUNT/2] = 1'b1;
            neighbor_fully_grown[NEIGHBOR_COUNT-1] = 1'b1;
            neighbor_is_boundary[1] = 1'b0;
            neighbor_is_boundary[NEIGHBOR_COUNT/2] = 1'b0;
            neighbor_is_boundary[NEIGHBOR_COUNT-1] = 1'b0;
            set_neighbor_root(1, tie_value);
            set_neighbor_root(NEIGHBOR_COUNT/2, tie_value);
            set_neighbor_root(NEIGHBOR_COUNT-1, tie_value);
        end
    endtask

    initial begin
        int unsigned random_state = 32'h72656375;

        if (ADDRESS_WIDTH != 10 || NEIGHBOR_COUNT != 12)
            $fatal(1, "recurrence test must exercise the actual d9 shape");

        // Directed latency and tie case: capture on one edge, commit exactly on
        // the next edge, and select the rightmost equal minimum.
        reload_root();
        input_data = '0;
        neighbor_fully_grown = '1;
        neighbor_is_boundary = '0;
        for (int channel = 0; channel < NEIGHBOR_COUNT; channel++)
            set_neighbor_root(channel, ADDRESS_WIDTH'(700 + channel));
        set_neighbor_root(1, ADDRESS_WIDTH'(77));
        set_neighbor_root(6, ADDRESS_WIDTH'(77));
        set_neighbor_root(10, ADDRESS_WIDTH'(77));
        model_step("directed capture");
        if (root !== ADDRESS_WIDTH'(UNIT_ADDRESS) || observed_parent !== '0)
            $fatal(1, "candidate committed on its capture edge");
        neighbor_fully_grown = '0;
        neighbor_is_boundary = '0;
        model_step("directed commit");
        if (root !== ADDRESS_WIDTH'(77) ||
            observed_parent !== (NEIGHBOR_COUNT'(1) << 10))
            $fatal(1, "rightmost registered candidate was not committed");
        model_step("directed hold drain");
        model_step("directed idle drain");
        if (busy !== 1'b0)
            $fatal(1, "busy did not drain after the directed update");

        // Two independent randomized candidates are presented on consecutive
        // cycles in every case. The model proves one-cycle total propagation,
        // back-to-back throughput, strict-lower updates, metadata alignment,
        // boundary filtering, and exact busy/hold drain behavior.
        for (int iteration = 0; iteration < RANDOM_CASES; iteration++) begin
            reload_root();
            randomize_candidate(iteration, random_state);
            model_step("random first capture");
            randomize_candidate(iteration + RANDOM_CASES, random_state);
            model_step("random first commit and second capture");

            input_data = '0;
            neighbor_fully_grown = '0;
            neighbor_is_boundary = '0;
            model_step("random second commit");
            model_step("random hold drain");
            model_step("random final drain");
            if (busy !== 1'b0)
                $fatal(1, "busy did not drain in randomized case %0d", iteration);
        end

        if (update_count < RANDOM_CASES)
            $fatal(1, "insufficient randomized update coverage: %0d", update_count);

        $display("PROCESSING_UNIT_ROOT_RECURRENCE_PASS cases=%0d updates=%0d",
                 RANDOM_CASES, update_count);
        $finish;
    end
endmodule
