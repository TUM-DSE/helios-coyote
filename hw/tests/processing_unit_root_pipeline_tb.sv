`timescale 1ns / 1ps

module processing_unit_root_pipeline_tb #(
    parameter int ADDRESS_WIDTH = 6,
    parameter int NEIGHBOR_COUNT = 6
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
    logic odd;
    logic [ADDRESS_WIDTH-1:0] root;
    logic busy;

    always #2 clk = ~clk;

    processing_unit #(
        .ADDRESS_WIDTH(ADDRESS_WIDTH),
        .NEIGHBOR_COUNT(NEIGHBOR_COUNT),
        .ADDRESS(ADDRESS_WIDTH'(45))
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

    initial begin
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
        if (root !== ADDRESS_WIDTH'(45))
            $fatal(1, "measurement loading did not initialize root: %0d", root);

        global_stage = STAGE_MERGE;
        repeat (2) tick();
        if (root !== ADDRESS_WIDTH'(45))
            $fatal(1, "root changed before registered minimum was available: %0d", root);
        tick();
        if (root !== ADDRESS_WIDTH'(7))
            $fatal(1, "registered minimum did not propagate: %0d", root);
        if (output_data[4*EXPOSED_DATA_SIZE + ADDRESS_WIDTH] !== 1'b1)
            $fatal(1, "tie-breaking parent selection was not retained");

        set_neighbor_root(1, ADDRESS_WIDTH'(3));
        repeat (2) tick();
        if (root !== ADDRESS_WIDTH'(3))
            $fatal(1, "subsequent iterative minimum did not propagate: %0d", root);

        repeat (2) tick();
        if (busy !== 1'b0)
            $fatal(1, "processing unit did not converge after the pipeline drained");

        $display("PROCESSING_UNIT_ROOT_PIPELINE_PASS");
        $finish;
    end
endmodule
