`timescale 1ns / 1ps

module controller_root_convergence_tb;
    localparam int GRID_WIDTH_X = 10;
    localparam int GRID_WIDTH_Z = 4;
    localparam int GRID_WIDTH_U = 9;
    localparam int X_BIT_WIDTH = $clog2(GRID_WIDTH_X);
    localparam int Z_BIT_WIDTH = $clog2(GRID_WIDTH_Z);
    localparam int U_BIT_WIDTH = $clog2(GRID_WIDTH_U);
    localparam int ADDRESS_WIDTH = X_BIT_WIDTH + Z_BIT_WIDTH + U_BIT_WIDTH;
    localparam int NEIGHBOR_COUNT = 12;
    localparam int EXPOSED_DATA_SIZE = ADDRESS_WIDTH + 7;
    localparam int UNIT_COUNT = 4;
    localparam int RANDOM_CASES = 128;
    localparam int PU_COUNT_PER_ROUND = GRID_WIDTH_X * GRID_WIDTH_Z;
    localparam int PU_COUNT = PU_COUNT_PER_ROUND * GRID_WIDTH_U;
    localparam int BYTES_PER_ROUND = (PU_COUNT_PER_ROUND + 7) >> 3;
    localparam int ALIGNED_PU_PER_ROUND = BYTES_PER_ROUND << 3;
    localparam int NS_ERROR_COUNT_PER_ROUND = (GRID_WIDTH_X - 1) * GRID_WIDTH_Z;
    localparam int EW_ERROR_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND + 1;
    localparam int UD_ERROR_COUNT_PER_ROUND = GRID_WIDTH_X * GRID_WIDTH_Z;
    localparam int DIAG_NS_ERROR_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND - GRID_WIDTH_Z;
    localparam int DIAG_EW_ERROR_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND - (GRID_WIDTH_Z + 1);
    localparam int DIAG_HOOK_ERROR_COUNT_PER_ROUND = GRID_WIDTH_U - 1;
    localparam int CORRECTION_COUNT_PER_ROUND = NS_ERROR_COUNT_PER_ROUND +
        EW_ERROR_COUNT_PER_ROUND + UD_ERROR_COUNT_PER_ROUND +
        DIAG_NS_ERROR_COUNT_PER_ROUND + DIAG_EW_ERROR_COUNT_PER_ROUND +
        DIAG_HOOK_ERROR_COUNT_PER_ROUND;
    localparam logic [2:0] STAGE_IDLE = 3'd0;
    localparam logic [2:0] STAGE_MERGE = 3'd3;
    localparam logic [7:0] START_DECODING_MSG = 8'h01;
    localparam logic [7:0] MEASUREMENT_DATA_HEADER = 8'h02;

    logic clk = 1'b0;
    logic reset = 1'b1;

    logic [7:0] controller_input_data = '0;
    logic controller_input_valid = 1'b0;
    logic controller_input_ready;
    logic [7:0] controller_output_data;
    logic controller_output_valid;
    logic controller_output_ready = 1'b1;
    logic [PU_COUNT-1:0] busy_pe;
    logic [PU_COUNT-1:0] odd_clusters_pe = '0;
    logic [ALIGNED_PU_PER_ROUND-1:0] measurements;
    logic [CORRECTION_COUNT_PER_ROUND-1:0] correction = '0;
    logic [2:0] global_stage;
    logic [2:0] previous_global_stage;

    logic [UNIT_COUNT-1:0][NEIGHBOR_COUNT-1:0] link_masks = '0;
    logic [UNIT_COUNT-1:0][NEIGHBOR_COUNT-1:0] neighbor_fully_grown;
    logic [UNIT_COUNT-1:0][NEIGHBOR_COUNT-1:0] neighbor_is_boundary;
    logic [UNIT_COUNT-1:0][NEIGHBOR_COUNT*EXPOSED_DATA_SIZE-1:0] input_data;
    logic [UNIT_COUNT-1:0][NEIGHBOR_COUNT*EXPOSED_DATA_SIZE-1:0] output_data;
    logic [UNIT_COUNT-1:0][ADDRESS_WIDTH-1:0] root;
    logic [UNIT_COUNT-1:0] busy;

    always #2 clk = ~clk;

    always_comb begin
        busy_pe = '0;
        busy_pe[UNIT_COUNT-1:0] = busy;
        neighbor_fully_grown = '0;
        neighbor_is_boundary = '0;
        input_data = '0;

        // Each downstream unit sees its predecessor on a random nonempty set
        // of lanes. All other fully-grown lanes carry a lower decoy but are
        // boundaries and therefore must not enter the registered comparator.
        for (int unit_index = 1; unit_index < UNIT_COUNT; unit_index++) begin
            neighbor_fully_grown[unit_index] = '1;
            neighbor_is_boundary[unit_index] = ~link_masks[unit_index];
            for (int channel = 0; channel < NEIGHBOR_COUNT; channel++) begin
                if (link_masks[unit_index][channel])
                    input_data[unit_index][channel*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] =
                        root[unit_index-1];
                else
                    input_data[unit_index][channel*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] = '0;
            end
        end
    end

    for (genvar unit_index = 0; unit_index < UNIT_COUNT; unit_index++) begin : units
        localparam int UNIT_ADDRESS = unit_index == 0 ? 37 :
                                      unit_index == 1 ? 200 :
                                      unit_index == 2 ? 400 : 551;
        processing_unit #(
            .ADDRESS_WIDTH(ADDRESS_WIDTH),
            .NEIGHBOR_COUNT(NEIGHBOR_COUNT),
            .ADDRESS(UNIT_ADDRESS)
        ) dut (
            .clk(clk),
            .reset(reset),
            .measurement(1'b0),
            .measurement_out(),
            .global_stage(global_stage),
            .neighbor_fully_grown(neighbor_fully_grown[unit_index]),
            .neighbor_increase(),
            .neighbor_is_boundary(neighbor_is_boundary[unit_index]),
            .neighbor_is_error(),
            .input_data(input_data[unit_index]),
            .output_data(output_data[unit_index]),
            .odd(),
            .root(root[unit_index]),
            .busy(busy[unit_index])
        );
    end

    unified_controller #(
        .GRID_WIDTH_X(GRID_WIDTH_X),
        .GRID_WIDTH_Z(GRID_WIDTH_Z),
        .GRID_WIDTH_U(GRID_WIDTH_U),
        .ITERATION_COUNTER_WIDTH(8),
        .MAXIMUM_DELAY(3)
    ) controller (
        .clk(clk),
        .reset(reset),
        .input_data(controller_input_data),
        .input_valid(controller_input_valid),
        .input_ready(controller_input_ready),
        .output_data(controller_output_data),
        .output_valid(controller_output_valid),
        .output_ready(controller_output_ready),
        .busy_PE(busy_pe),
        .odd_clusters_PE(odd_clusters_pe),
        .measurements(measurements),
        .correction(correction),
        .global_stage(global_stage),
        .previous_global_stage(previous_global_stage)
    );

    task automatic tick;
        @(posedge clk);
        #1;
    endtask

    task automatic send_byte(input logic [7:0] value);
        int timeout_cycles = 0;
        while (!controller_input_ready) begin
            tick();
            timeout_cycles++;
            if (timeout_cycles > 20)
                $fatal(1, "controller did not become ready for an input byte");
        end
        controller_input_data = value;
        controller_input_valid = 1'b1;
        tick();
        controller_input_valid = 1'b0;
        controller_input_data = '0;
    endtask

    function automatic int rightmost_lane(
        input logic [NEIGHBOR_COUNT-1:0] mask
    );
        rightmost_lane = -1;
        for (int channel = 0; channel < NEIGHBOR_COUNT; channel++) begin
            if (mask[channel])
                rightmost_lane = channel;
        end
    endfunction

    task automatic start_request;
        controller_input_valid = 1'b0;
        controller_input_data = '0;
        reset = 1'b1;
        repeat (3) tick();
        reset = 1'b0;
        send_byte(START_DECODING_MSG);
        send_byte(MEASUREMENT_DATA_HEADER);
        for (int round_index = 0; round_index < GRID_WIDTH_U; round_index++) begin
            for (int byte_index = 0; byte_index < BYTES_PER_ROUND; byte_index++)
                send_byte(8'h00);
        end
    endtask

    initial begin
        logic [UNIT_COUNT-1:0][ADDRESS_WIDTH-1:0] previous_root;
        int unsigned random_state = 32'h636f6e76;
        int maximum_merge_cycles = 0;

        if (ADDRESS_WIDTH != 10)
            $fatal(1, "controller test must exercise the actual d9 address width");

        for (int trial = 0; trial < RANDOM_CASES; trial++) begin
            for (int unit_index = 1; unit_index < UNIT_COUNT; unit_index++) begin
                link_masks[unit_index] = NEIGHBOR_COUNT'($urandom(random_state));
                if (link_masks[unit_index] == '0)
                    link_masks[unit_index][trial % NEIGHBOR_COUNT] = 1'b1;
            end

            start_request();
            for (int timeout_cycles = 0; global_stage != STAGE_MERGE;
                 timeout_cycles++) begin
                tick();
                if (timeout_cycles > 20)
                    $fatal(1, "controller did not enter merge in trial %0d", trial);
            end

            if (root[0] !== 10'd37 || root[1] !== 10'd200 ||
                root[2] !== 10'd400 || root[3] !== 10'd551)
                $fatal(1, "measurement loading initialized wrong roots: %p", root);

            previous_root = root;
            for (int merge_cycles = 1; ; merge_cycles++) begin
                tick();
                for (int unit_index = 0; unit_index < UNIT_COUNT; unit_index++) begin
                    if (root[unit_index] > previous_root[unit_index])
                        $fatal(1,
                               "trial %0d root increased at unit %0d: %0d -> %0d",
                               trial, unit_index, previous_root[unit_index],
                               root[unit_index]);
                end
                previous_root = root;

                if (global_stage != STAGE_MERGE) begin
                    if (|busy)
                        $fatal(1,
                               "trial %0d controller left merge with an update in flight",
                               trial);
                    if (merge_cycles > maximum_merge_cycles)
                        maximum_merge_cycles = merge_cycles;
                    break;
                end
                if (merge_cycles > 40)
                    $fatal(1, "controller did not leave merge in trial %0d", trial);
            end

            if (root !== {UNIT_COUNT{10'd37}})
                $fatal(1, "trial %0d did not converge before merge exit: %p",
                       trial, root);
            for (int unit_index = 1; unit_index < UNIT_COUNT; unit_index++) begin
                int expected_parent = rightmost_lane(link_masks[unit_index]);
                for (int channel = 0; channel < NEIGHBOR_COUNT; channel++) begin
                    if (output_data[unit_index]
                            [channel*EXPOSED_DATA_SIZE + ADDRESS_WIDTH] !==
                        (channel == expected_parent))
                        $fatal(1,
                               "trial %0d unit %0d parent mismatch lane=%0d expected=%0d mask=%b",
                               trial, unit_index, channel, expected_parent,
                               link_masks[unit_index]);
                end
            end
        end

        $display("CONTROLLER_ROOT_CONVERGENCE_PASS cases=%0d max_merge_cycles=%0d",
                 RANDOM_CASES, maximum_merge_cycles);
        $finish;
    end
endmodule
