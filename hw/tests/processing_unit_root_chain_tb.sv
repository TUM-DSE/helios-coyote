`timescale 1ns / 1ps

module processing_unit_root_chain_tb #(
    parameter int ADDRESS_WIDTH = 6,
    parameter int NEIGHBOR_COUNT = 6
);
    localparam int EXPOSED_DATA_SIZE = ADDRESS_WIDTH + 7;
    localparam logic [2:0] STAGE_IDLE = 3'd0;
    localparam logic [2:0] STAGE_MEASUREMENT_LOADING = 3'd1;
    localparam logic [2:0] STAGE_MERGE = 3'd3;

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
        input_data[0][0*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] = root[1];
        input_data[1][0*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] = root[0];
        input_data[1][1*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] = root[2];
        input_data[2][0*EXPOSED_DATA_SIZE +: ADDRESS_WIDTH] = root[1];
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

    initial begin
        logic saw_busy;
        logic converged;
        saw_busy = 0;
        converged = 0;

        repeat (2) tick();
        reset = 0;
        global_stage = STAGE_MEASUREMENT_LOADING;
        repeat (2) tick();
        if (root[0] !== ADDRESS_WIDTH'(1) ||
            root[1] !== ADDRESS_WIDTH'(20) ||
            root[2] !== ADDRESS_WIDTH'(45))
            $fatal(1, "measurement loading initialized wrong roots: %0d %0d %0d",
                   root[0], root[1], root[2]);

        global_stage = STAGE_MERGE;
        for (int cycle = 0; cycle < 20; cycle++) begin
            tick();
            if (|busy) saw_busy = 1;
            if (saw_busy && root[2] != ADDRESS_WIDTH'(1) && !(|busy))
                $fatal(1, "global busy dropped during pipelined root propagation");
            if (root[2] == ADDRESS_WIDTH'(1)) begin
                converged = 1;
                break;
            end
        end
        if (!converged)
            $fatal(1, "three-unit root chain did not converge");

        repeat (4) tick();
        if (|busy)
            $fatal(1, "global busy did not drain after chain convergence");

        $display("PROCESSING_UNIT_ROOT_CHAIN_PASS");
        $finish;
    end
endmodule
