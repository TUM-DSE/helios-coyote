`timescale 1ns / 1ps

module processing_unit_root_chain_tb #(
    parameter int NEIGHBOR_COUNT = 6,
    parameter int ADDRESS_WIDTH = 6
);
    localparam int EXPOSED_DATA_SIZE = ADDRESS_WIDTH + 7;
    localparam logic [2:0] STAGE_IDLE = 3'd0;
    localparam logic [2:0] STAGE_MEASUREMENT_LOADING = 3'd1;
    localparam logic [2:0] STAGE_MERGE = 3'd3;
    localparam logic [ADDRESS_WIDTH-1:0] ROOT_0 = ADDRESS_WIDTH'(1);
    localparam logic [ADDRESS_WIDTH-1:0] ROOT_1 = ADDRESS_WIDTH'(20);
    localparam logic [ADDRESS_WIDTH-1:0] ROOT_2 = ADDRESS_WIDTH'(45);

    logic clk = 0;
    logic reset = 1;
    logic [2:0] global_stage = STAGE_IDLE;
    logic [2:0][ADDRESS_WIDTH-1:0] root;
    logic [2:0] busy;
    logic [2:0][NEIGHBOR_COUNT*EXPOSED_DATA_SIZE-1:0] input_data;
    logic [2:0][NEIGHBOR_COUNT*EXPOSED_DATA_SIZE-1:0] output_data;

    always #2 clk = ~clk;

    always_comb begin
        input_data = '0;
        input_data[0][0*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] =
            output_data[1][0*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH];
        input_data[1][0*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] =
            output_data[0][0*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH];
        input_data[1][1*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] =
            output_data[2][0*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH];
        input_data[2][0*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] =
            output_data[1][1*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH];
    end

    for (genvar unit_index = 0; unit_index < 3; unit_index++) begin : units
        localparam int UNIT_ADDRESS = unit_index == 0 ? 1 :
                                      unit_index == 1 ? 20 : 45;
        localparam logic [NEIGHBOR_COUNT-1:0] FULLY_GROWN =
            unit_index == 1 ? NEIGHBOR_COUNT'(3) : NEIGHBOR_COUNT'(1);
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
            .neighbor_fully_grown(FULLY_GROWN),
            .neighbor_increase(),
            .neighbor_is_boundary('0),
            .neighbor_is_error(),
            .input_data(input_data[unit_index]),
            .output_data(output_data[unit_index]),
            .odd(),
            .root(root[unit_index]),
            .busy(busy[unit_index])
        );
    end

    task automatic tick;
        @(posedge clk);
        #1;
    endtask

    task automatic check_state(
        input int cycle,
        input logic [ADDRESS_WIDTH-1:0] expected_0,
        input logic [ADDRESS_WIDTH-1:0] expected_1,
        input logic [ADDRESS_WIDTH-1:0] expected_2
    );
        logic [2:0][ADDRESS_WIDTH-1:0] expected;
        expected[0] = expected_0;
        expected[1] = expected_1;
        expected[2] = expected_2;
        for (int unit_index = 0; unit_index < 3; unit_index++) begin
            if (root[unit_index] !== expected[unit_index])
                $fatal(1,
                       "chain latency mismatch cycle=%0d unit=%0d root=%0d expected=%0d",
                       cycle, unit_index, root[unit_index], expected[unit_index]);
            for (int channel = 0; channel < NEIGHBOR_COUNT; channel++) begin
                if (output_data[unit_index][channel*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] !==
                    root[unit_index])
                    $fatal(1,
                           "chain directional copy mismatch cycle=%0d unit=%0d channel=%0d",
                           cycle, unit_index, channel);
            end
        end
    endtask

    initial begin
        int first_hop_cycle;
        int full_converge_cycle;
        int drain_cycle;
        repeat (2) tick();
        reset = 0;
        global_stage = STAGE_MEASUREMENT_LOADING;
        repeat (2) tick();
        check_state(-1, ROOT_0, ROOT_1, ROOT_2);

        first_hop_cycle = -1;
        full_converge_cycle = -1;
        drain_cycle = -1;
        global_stage = STAGE_MERGE;
        for (int merge_cycle = 1; merge_cycle <= 12; merge_cycle++) begin
            tick();
            if (merge_cycle <= 2) begin
                check_state(merge_cycle, ROOT_0, ROOT_1, ROOT_2);
            end else if (root[1] === ROOT_0 && root[2] === ROOT_2) begin
                $fatal(1, "chain propagated through the first hop without the downstream root epoch");
            end else if (root[1] === ROOT_0 && root[2] !== ROOT_0) begin
                check_state(merge_cycle, ROOT_0, ROOT_0, ROOT_1);
                if (first_hop_cycle < 0)
                    first_hop_cycle = merge_cycle;
            end else if (root[1] === ROOT_0 && root[2] === ROOT_0) begin
                check_state(merge_cycle, ROOT_0, ROOT_0, ROOT_0);
                if (full_converge_cycle < 0)
                    full_converge_cycle = merge_cycle;
                if (!(|busy)) begin
                    drain_cycle = merge_cycle;
                    break;
                end
            end else begin
                check_state(merge_cycle, ROOT_0, ROOT_1, ROOT_2);
            end

            if (merge_cycle <= 2 && !(|busy))
                $fatal(1, "MERGE busy missed candidate capture cycle=%0d", merge_cycle);
            if (root[2] !== ROOT_0 && !(|busy))
                $fatal(1, "MERGE busy dropped before chain convergence cycle=%0d", merge_cycle);
        end

        if (first_hop_cycle < 0)
            $fatal(1, "chain did not propagate the first root hop");
        if (full_converge_cycle < 0)
            $fatal(1, "chain did not converge to the minimum root");
        if (drain_cycle < 0)
            $fatal(1, "global busy did not drain after chain convergence");

        $display("PROCESSING_UNIT_ROOT_CHAIN_PASS channels=%0d first_hop_cycle=%0d converge_cycle=%0d drain_cycle=%0d",
                 NEIGHBOR_COUNT, first_hop_cycle, full_converge_cycle, drain_cycle);
        $finish;
    end
endmodule
