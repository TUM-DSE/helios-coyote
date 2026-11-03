`timescale 1ns/1ps
// Fast channel-contract diagnostic, not a substitute for full d15 simulation.
module circuit_pair_probe #(parameter A_DIR=7,B_DIR=6)(input clk,reset,input [2:0] stage);
    localparam AW=11,ED=18,NC=12;
    wire [NC*ED-1:0] a_out,b_out,a_in,b_in;
    wire [ED-1:0] link_a,link_b;
    wire [NC-1:0] a_error,b_error;
    wire a_inc,b_inc,a_odd,b_odd,a_busy,b_busy,grown,is_boundary,is_error;
    wire [AW-1:0] a_root,b_root;
    genvar d;
    for(d=0;d<NC;d=d+1) begin
        assign a_in[d*ED+:ED]=(d==A_DIR)?link_a:{ED{1'b0}};
        assign b_in[d*ED+:ED]=(d==B_DIR)?link_b:{ED{1'b0}};
    end
    processing_unit #(.ADDRESS_WIDTH(AW),.NEIGHBOR_COUNT(NC),.ADDRESS(104)) a (
        .clk(clk),.reset(reset),.measurement(1'b1),.measurement_out(),.global_stage(stage),
        .neighbor_fully_grown(({NC{grown}})&(12'b1<<A_DIR)),.neighbor_increase(a_inc),
        .neighbor_is_boundary(12'b0),.neighbor_is_error(a_error),.input_data(a_in),.output_data(a_out),
        .odd(a_odd),.root(a_root),.busy(a_busy));
    processing_unit #(.ADDRESS_WIDTH(AW),.NEIGHBOR_COUNT(NC),.ADDRESS(240)) b (
        .clk(clk),.reset(reset),.measurement(1'b1),.measurement_out(),.global_stage(stage),
        .neighbor_fully_grown(({NC{grown}})&(12'b1<<B_DIR)),.neighbor_increase(b_inc),
        .neighbor_is_boundary(12'b0),.neighbor_is_error(b_error),.input_data(b_in),.output_data(b_out),
        .odd(b_odd),.root(b_root),.busy(b_busy));
    neighbor_link_internal #(.ADDRESS_WIDTH(AW),.MAX_WEIGHT(2)) link (
        .clk(clk),.reset(reset),.global_stage(stage),.fully_grown(grown),.is_boundary(is_boundary),
        .a_increase(a_inc),.b_increase(b_inc),.a_is_error_in(a_error[A_DIR]),.b_is_error_in(b_error[B_DIR]),
        .a_input_data(a_out[A_DIR*ED+:ED]),.b_input_data(b_out[B_DIR*ED+:ED]),
        .a_output_data(link_a),.b_output_data(link_b),.is_error(is_error),
        .weight_in(2'd2),.weight_out(),.boundary_condition_in(2'd0),.boundary_condition_out(),.is_error_systolic_in(1'b0));
    task check_merge;
        if(a_root!==104 || b_root!==104 || a_odd!==0 || b_odd!==0 || a_busy!==0 || b_busy!==0)
            $fatal(1,"pair merge failed directions%0d/%0d roots%0d/%0d odd%0d/%0d busy%0d/%0d",A_DIR,B_DIR,a_root,b_root,a_odd,b_odd,a_busy,b_busy);
    endtask
    task check_peel;
        if(a_busy!==0 || b_busy!==0 || is_error!==1)
            $fatal(1,"pair peel failed directions%0d/%0d busy%0d/%0d correction%0d",A_DIR,B_DIR,a_busy,b_busy,is_error);
    endtask
endmodule
module circuit_pair_channels_tb;
    reg clk=0,reset=1;
    always #2 clk=~clk;
    reg [2:0] stage=0;
    circuit_pair_probe #(.A_DIR(7),.B_DIR(6)) diagonal_ns(clk,reset,stage);
    circuit_pair_probe #(.A_DIR(8),.B_DIR(9)) diagonal_ew(clk,reset,stage);
    circuit_pair_probe #(.A_DIR(11),.B_DIR(10)) hook(clk,reset,stage);
    circuit_pair_probe #(.A_DIR(5),.B_DIR(4)) temporal(clk,reset,stage);
    initial begin
        repeat(5) @(negedge clk);reset=0;
        // Two transactions without reset protect measurement-loading recurrence.
        repeat(2) begin
            stage=6;repeat(3) @(negedge clk);
            stage=1;repeat(3) @(negedge clk);
            stage=2;@(negedge clk);
            stage=3;repeat(80) @(negedge clk);
            diagonal_ns.check_merge();diagonal_ew.check_merge();hook.check_merge();temporal.check_merge();
            stage=4;repeat(40) @(negedge clk);
            diagonal_ns.check_peel();diagonal_ew.check_peel();hook.check_peel();temporal.check_peel();
            stage=5;repeat(3) @(negedge clk);
            stage=0;repeat(3) @(negedge clk);
        end
        $display("CIRCUIT_PAIR_CHANNELS_PASS address11 exposed18 directions7/6,8/9,11/10,5/4 persistent2");
        $finish;
    end
endmodule
