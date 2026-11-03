`timescale 1ns/1ps
module circuit_counter_wrap_tb;
    reg clk=0,reset=1;
    always #2 clk=~clk;
    reg [7:0] input_data=0;
    reg input_valid=0;
    wire input_ready;
    wire [7:0] output_data;
    wire output_valid;
    wire [2:0] stage;
    wire [111:0] measurements;
    reg [7:0] header [0:2];
    integer count=0;
    unified_controller #(.GRID_WIDTH_X(16),.GRID_WIDTH_Z(7),.GRID_WIDTH_U(15),
                         .ITERATION_COUNTER_WIDTH(8),.MAXIMUM_DELAY(3)) dut (
        .clk(clk),.reset(reset),.input_data(input_data),.input_valid(input_valid),.input_ready(input_ready),
        .output_data(output_data),.output_valid(output_valid),.output_ready(1'b1),
        .busy_status(1'b0),.odd_clusters_status(1'b0),.status_valid(1'b1),.status_stage(stage),
        .measurements(measurements),.correction(616'b0),.global_stage(stage));
    always @(posedge clk) if(!reset && output_valid) begin
        if(count<3) header[count]=output_data;
        count=count+1;
    end
    task automatic send(input [7:0] value);
        @(negedge clk);
        while(!input_ready) @(negedge clk);
        input_data=value;input_valid=1;
        @(negedge clk);input_valid=0;
    endtask
    task automatic request;
        send(8'h01);send(8'h02);
        repeat(210) send(8'h00);
    endtask
    initial begin
        repeat(5) @(negedge clk);
        reset=0;
        request();
        wait(count==1158);
        @(negedge clk);
        if({header[1],header[2]}!==dut.cycle_counter[15:0] || dut.cycle_counter>=65536)
            $fatal(1,"ordinary counter framing failed");
        count=0;
        request();
        wait(stage==3'd2);
        @(negedge clk);
        // Synthetic observation-only deposit: exercise native low16 wrap,
        // not an assertion that this empty syndrome naturally needs 65536 cycles.
        dut.cycle_counter=32'h0000ffff;
        wait(count==1158);
        @(negedge clk);
        if(dut.cycle_counter<65536 || {header[1],header[2]}!==dut.cycle_counter[15:0])
            $fatal(1,"low16 wrap framing failed full=%0d wire=%0d",dut.cycle_counter,{header[1],header[2]});
        $display("COUNTER_WRAP_PASS full=%0d wire=%0d overflow=%0d",dut.cycle_counter,{header[1],header[2]},|dut.cycle_counter[31:16]);
        $finish;
    end
    initial begin
        #100000;
        $fatal(1,"counter test timeout count=%0d",count);
    end
endmodule
