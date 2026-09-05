`timescale 1ns / 1ps

// compare solver with tree structure combinational logic
// it will return the smallest number among `CHANNEL_COUNT` and the default value
// the longest path is O(log(CHANNEL_COUNT)), to fit into a single clock cycle as much as possible

module tree_compare_solver #(
    parameter DATA_WIDTH = 8,  // width of data to be compared
    parameter CHANNEL_COUNT = 10  // number of channels to be compared
) (
    input wire [DATA_WIDTH-1:0] default_value,
    input wire [(DATA_WIDTH * CHANNEL_COUNT)-1:0] values,
    input wire [CHANNEL_COUNT-1:0] valids,
    output wire [DATA_WIDTH-1:0] result
);

localparam DEPTH = $clog2(CHANNEL_COUNT);
localparam EXPAND_COUNT = 2 ** DEPTH;
localparam ALL_EXPAND_COUNT = 2 * EXPAND_COUNT - 1;  // 8 + 4 + 2 + 1 = 2 * 8 - 1

wire [ALL_EXPAND_COUNT-1:0] expanded_valids;
wire [(DATA_WIDTH * ALL_EXPAND_COUNT)-1:0] expanded_values;
`define expanded_value(i) expanded_values[((i+1) * DATA_WIDTH) - 1 : (i * DATA_WIDTH)]
`define original_value(i) values[((i+1) * DATA_WIDTH) - 1 : (i * DATA_WIDTH)]

generate
genvar i;
// connect input valid to expended valids
for (i=0; i < EXPAND_COUNT; i=i+1) begin: initialization
    if (i < CHANNEL_COUNT) begin
        assign `expanded_value(i) = `original_value(i);
        assign expanded_valids[i] = valids[i];
    end else begin
        assign expanded_valids[i] = 0;  // not valid
    end
end
// build the tree
`define LAYER_WIDTH (2 ** (DEPTH - 1 - i))
`define LAYERT_IDX (2 ** (DEPTH + 1) - 2 ** (DEPTH - i))
`define LAST_LAYERT_IDX (2 ** (DEPTH + 1) - 2 ** (DEPTH + 1 - i))
`define CURRENT_IDX (`LAYERT_IDX + j)
`define CHILD_1_IDX (`LAST_LAYERT_IDX + 2 * j)
`define CHILD_2_IDX (`CHILD_1_IDX + 1)

for (i=0; i < DEPTH; i=i+1) begin: election
    genvar j;
    for (j=0; j < `LAYER_WIDTH; j=j+1) begin: layer_election
        assign expanded_valids[`CURRENT_IDX] = expanded_valids[`CHILD_1_IDX] || expanded_valids[`CHILD_2_IDX];
        assign `expanded_value(`CURRENT_IDX) = expanded_valids[`CHILD_1_IDX] ? 
            (expanded_valids[`CHILD_2_IDX] ? (
                `expanded_value(`CHILD_1_IDX) < `expanded_value(`CHILD_2_IDX) ? `expanded_value(`CHILD_1_IDX) : `expanded_value(`CHILD_2_IDX)
            ) : (`expanded_value(`CHILD_1_IDX))):
            (expanded_valids[`CHILD_2_IDX] ? (`expanded_value(`CHILD_2_IDX)) : (0));
    end
end
endgenerate

localparam ROOT_IDX = ALL_EXPAND_COUNT - 1;
assign result = expanded_valids[ROOT_IDX] ? (
    `expanded_value(ROOT_IDX) < default_value ? `expanded_value(ROOT_IDX) : default_value
) : (default_value);

endmodule




module min_val_with_index #(
    parameter DATA_WIDTH = 8,  // width of data to be compared
    parameter CHANNEL_COUNT = 10  // number of channels to be compared
) (
  input [DATA_WIDTH-1:0] val1, 
  input [DATA_WIDTH-1:0] val2,
  input [CHANNEL_COUNT - 1 :0] valid1, 
  input [CHANNEL_COUNT - 1 :0] valid2,
  output reg [2*CHANNEL_COUNT - 1 :0] valid,
  output reg [DATA_WIDTH-1:0] min_val
);

  always@(*) begin
    if ((|valid1) && (|valid2)) begin
      if (val1 < val2) begin
        min_val = val1;
        valid[CHANNEL_COUNT-1:0] = valid1[CHANNEL_COUNT-1:0];
        valid[2*CHANNEL_COUNT-1:CHANNEL_COUNT] = {(CHANNEL_COUNT){1'b0}};
      end else begin
        min_val = val2;
        valid[CHANNEL_COUNT-1:0] = {(CHANNEL_COUNT){1'b0}};
        valid[2*CHANNEL_COUNT-1:CHANNEL_COUNT] = valid2[CHANNEL_COUNT-1:0];
      end
    end
    else if (|valid1) begin
      min_val = val1;
      valid[CHANNEL_COUNT-1:0] = valid1[CHANNEL_COUNT-1:0];
      valid[2*CHANNEL_COUNT-1:CHANNEL_COUNT] = {(CHANNEL_COUNT){1'b0}};
    end else if (|valid2) begin
      min_val = val2;
      valid[CHANNEL_COUNT-1:0] = {(CHANNEL_COUNT){1'b0}};
      valid[2*CHANNEL_COUNT-1:CHANNEL_COUNT] = valid2[CHANNEL_COUNT-1:0];
    end else begin
      min_val = val2;
      valid[CHANNEL_COUNT-1:0] = {(CHANNEL_COUNT){1'b0}};
      valid[2*CHANNEL_COUNT-1:CHANNEL_COUNT] = {(CHANNEL_COUNT){1'b0}};
    end
  end
endmodule

module min_val_4x_with_index #(
    parameter DATA_WIDTH = 8,  // width of data to be compared
    parameter CHANNEL_COUNT = 8  // number of channels to be compared
) (
    input [4*DATA_WIDTH-1:0] val, 
    input [4*CHANNEL_COUNT - 1 :0] valid,
    output [DATA_WIDTH-1:0] min_val,
    output [4*CHANNEL_COUNT - 1 :0] min_valid
);

    wire [2*DATA_WIDTH-1:0] min_val_1;
    wire [4*CHANNEL_COUNT - 1 :0] min_valid_1;

    min_val_with_index #(
        .DATA_WIDTH(DATA_WIDTH),
        .CHANNEL_COUNT(CHANNEL_COUNT)
    ) min_val_with_index_1 (
        .val1(val[0*DATA_WIDTH+DATA_WIDTH-1:0*DATA_WIDTH]),
        .val2(val[1*DATA_WIDTH+DATA_WIDTH-1:1*DATA_WIDTH]),
        .valid1(valid[0*CHANNEL_COUNT+CHANNEL_COUNT-1:0*CHANNEL_COUNT]),
        .valid2(valid[1*CHANNEL_COUNT+CHANNEL_COUNT-1:1*CHANNEL_COUNT]),
        .valid(min_valid_1[0*CHANNEL_COUNT+2*CHANNEL_COUNT-1:0*CHANNEL_COUNT]),
        .min_val(min_val_1[0*DATA_WIDTH+DATA_WIDTH-1:0*DATA_WIDTH])
    );
    
    min_val_with_index #(
        .DATA_WIDTH(DATA_WIDTH),
        .CHANNEL_COUNT(CHANNEL_COUNT)
    ) min_val_with_index_2 (
        .val1(val[2*DATA_WIDTH+DATA_WIDTH-1:2*DATA_WIDTH]),
        .val2(val[3*DATA_WIDTH+DATA_WIDTH-1:3*DATA_WIDTH]),
        .valid1(valid[2*CHANNEL_COUNT+CHANNEL_COUNT-1:2*CHANNEL_COUNT]),
        .valid2(valid[3*CHANNEL_COUNT+CHANNEL_COUNT-1:3*CHANNEL_COUNT]),
        .valid(min_valid_1[2*CHANNEL_COUNT+2*CHANNEL_COUNT-1:2*CHANNEL_COUNT]),
        .min_val(min_val_1[1*DATA_WIDTH+DATA_WIDTH-1:1*DATA_WIDTH])
    );
    
    min_val_with_index #(
        .DATA_WIDTH(DATA_WIDTH),
        .CHANNEL_COUNT(2*CHANNEL_COUNT)
    ) min_val_with_index_3 (
        .val1(min_val_1[0*DATA_WIDTH+DATA_WIDTH-1:0*DATA_WIDTH]),
        .val2(min_val_1[1*DATA_WIDTH+DATA_WIDTH-1:1*DATA_WIDTH]),
        .valid1(min_valid_1[0*CHANNEL_COUNT+2*CHANNEL_COUNT-1:0*CHANNEL_COUNT]),
        .valid2(min_valid_1[2*CHANNEL_COUNT+2*CHANNEL_COUNT-1:2*CHANNEL_COUNT]),
        .valid(min_valid),
        .min_val(min_val)
    );

endmodule

module min_val_8x_with_index #(
    parameter DATA_WIDTH = 8,  // width of data to be compared
    parameter CHANNEL_COUNT = 10  // number of channels to be compared
) (
    input [8*DATA_WIDTH-1:0] val, 
    input [8*CHANNEL_COUNT - 1 :0] valid,
    output [DATA_WIDTH-1:0] min_val,
    output [8*CHANNEL_COUNT - 1 :0] min_valid
);

    wire [2*DATA_WIDTH-1:0] min_val_1;
    wire [8*CHANNEL_COUNT - 1 :0] min_valid_1;

    min_val_4x_with_index #(
        .DATA_WIDTH(DATA_WIDTH),
        .CHANNEL_COUNT(CHANNEL_COUNT)
    ) min_val_4x_with_index_1 (
        .val(val[0*4*DATA_WIDTH+4*DATA_WIDTH-1:0*4*DATA_WIDTH]),
        .valid(valid[0*4*CHANNEL_COUNT+4*CHANNEL_COUNT-1:0*4*CHANNEL_COUNT]),
        .min_val(min_val_1[0*DATA_WIDTH+DATA_WIDTH-1:0*DATA_WIDTH]),
        .min_valid(min_valid_1[0*4*CHANNEL_COUNT+4*CHANNEL_COUNT-1:0*4*CHANNEL_COUNT])
    );

    min_val_4x_with_index #(
        .DATA_WIDTH(DATA_WIDTH),
        .CHANNEL_COUNT(CHANNEL_COUNT)
    ) min_val_4x_with_index_2 (
        .val(val[1*4*DATA_WIDTH+4*DATA_WIDTH-1:1*4*DATA_WIDTH]),
        .valid(valid[1*4*CHANNEL_COUNT+4*CHANNEL_COUNT-1:1*4*CHANNEL_COUNT]),
        .min_val(min_val_1[1*DATA_WIDTH+DATA_WIDTH-1:1*DATA_WIDTH]),
        .min_valid(min_valid_1[1*4*CHANNEL_COUNT+4*CHANNEL_COUNT-1:1*4*CHANNEL_COUNT])
    );

    min_val_with_index #(
        .DATA_WIDTH(DATA_WIDTH),
        .CHANNEL_COUNT(4*CHANNEL_COUNT)
    ) min_val_with_index_3 (
        .val1(min_val_1[0*DATA_WIDTH+DATA_WIDTH-1:0*DATA_WIDTH]),
        .val2(min_val_1[1*DATA_WIDTH+DATA_WIDTH-1:1*DATA_WIDTH]),
        .valid1(min_valid_1[0*CHANNEL_COUNT+4*CHANNEL_COUNT-1:0*CHANNEL_COUNT]),
        .valid2(min_valid_1[4*CHANNEL_COUNT+4*CHANNEL_COUNT-1:4*CHANNEL_COUNT]),
        .valid(min_valid),
        .min_val(min_val)
    );

endmodule

module min_val_8x_twice #(
    parameter DATA_WIDTH = 8,  // width of data to be compared
    parameter CHANNEL_COUNT = 10  // number of channels to be compared
) (
    input [16*DATA_WIDTH-1:0] val, 
    input [16*CHANNEL_COUNT - 1 :0] valid,
    output [DATA_WIDTH-1:0] min_val,
    output [16*CHANNEL_COUNT - 1 :0] min_valid
);

    wire [2*DATA_WIDTH-1:0] min_val_1;
    wire [16*CHANNEL_COUNT - 1 :0] min_valid_1;

    min_val_8x_with_index #(
        .DATA_WIDTH(DATA_WIDTH),
        .CHANNEL_COUNT(CHANNEL_COUNT)
    ) min_val_8x_with_index_1 (
        .val(val[0*8*DATA_WIDTH+8*DATA_WIDTH-1:0*8*DATA_WIDTH]),
        .valid(valid[0*8*CHANNEL_COUNT+8*CHANNEL_COUNT-1:0*8*CHANNEL_COUNT]),
        .min_val(min_val_1[0*DATA_WIDTH+DATA_WIDTH-1:0*DATA_WIDTH]),
        .min_valid(min_valid_1[0*8*CHANNEL_COUNT+8*CHANNEL_COUNT-1:0*8*CHANNEL_COUNT])
    );

    min_val_8x_with_index #(
        .DATA_WIDTH(DATA_WIDTH),
        .CHANNEL_COUNT(CHANNEL_COUNT)
    ) min_val_8x_with_index_2 (
        .val(val[1*8*DATA_WIDTH+8*DATA_WIDTH-1:1*8*DATA_WIDTH]),
        .valid(valid[1*8*CHANNEL_COUNT+8*CHANNEL_COUNT-1:1*8*CHANNEL_COUNT]),
        .min_val(min_val_1[1*DATA_WIDTH+DATA_WIDTH-1:1*DATA_WIDTH]),
        .min_valid(min_valid_1[1*8*CHANNEL_COUNT+8*CHANNEL_COUNT-1:1*8*CHANNEL_COUNT])
    );

    min_val_with_index #(
        .DATA_WIDTH(DATA_WIDTH),
        .CHANNEL_COUNT(8*CHANNEL_COUNT)
    ) min_val_with_index_4 (
        .val1(min_val_1[0*DATA_WIDTH+DATA_WIDTH-1:0*DATA_WIDTH]),
        .val2(min_val_1[1*DATA_WIDTH+DATA_WIDTH-1:1*DATA_WIDTH]),
        .valid1(min_valid_1[0*CHANNEL_COUNT+8*CHANNEL_COUNT-1:0*CHANNEL_COUNT]),
        .valid2(min_valid_1[8*CHANNEL_COUNT+8*CHANNEL_COUNT-1:8*CHANNEL_COUNT]),
        .valid(min_valid),
        .min_val(min_val)
    );

endmodule

module min_val_less_8x_with_index #(
    parameter DATA_WIDTH = 8,  // width of data to be compared
    parameter CHANNEL_COUNT = 6,  // number of channels to be compared
    parameter INDEX_WIDTH = CHANNEL_COUNT > 1 ? $clog2(CHANNEL_COUNT) : 1
) (
    input wire clk,
    input wire clear,
    input wire [(DATA_WIDTH * CHANNEL_COUNT)-1:0] values,
    input wire [CHANNEL_COUNT-1:0] valids,
    input wire [DATA_WIDTH-1:0] reference_value,
    output wire [DATA_WIDTH-1:0] result,
    output wire selected_valid,
    output wire selected_less_than_reference,
    output wire selected_less_than_reference_next,
    output wire [DATA_WIDTH-1:0] selected_reference_value,
    output wire [INDEX_WIDTH-1:0] selected_index,
    output wire [CHANNEL_COUNT-1:0] output_valids
);

localparam integer TREE_DEPTH = $clog2(CHANNEL_COUNT);
localparam integer TREE_LEAVES = 1 << TREE_DEPTH;
localparam integer REGISTER_LEVEL = (TREE_DEPTH + 1) / 2;
localparam integer GROUP_COUNT = TREE_LEAVES >> REGISTER_LEVEL;
localparam integer OUTPUT_DEPTH = TREE_DEPTH - REGISTER_LEVEL;

// Select one ordered winner from each contiguous input group before crossing
// the only pipeline boundary. Every comparison takes the right operand on an
// equal value, so reducing the registered group winners in the same order
// preserves the rightmost-equal channel across and within groups.
wire [REGISTER_LEVEL:0][TREE_LEAVES-1:0] input_tree_valid;
wire [REGISTER_LEVEL:0][TREE_LEAVES-1:0][DATA_WIDTH-1:0] input_tree_value;
wire [REGISTER_LEVEL:0][TREE_LEAVES-1:0][INDEX_WIDTH-1:0] input_tree_index;
wire [REGISTER_LEVEL:0][TREE_LEAVES-1:0][CHANNEL_COUNT-1:0] input_tree_onehot;

reg [GROUP_COUNT-1:0] group_winner_valid_q;
reg [GROUP_COUNT-1:0][DATA_WIDTH-1:0] group_winner_value_q;
reg [GROUP_COUNT-1:0][INDEX_WIDTH-1:0] group_winner_index_q;
reg [GROUP_COUNT-1:0][CHANNEL_COUNT-1:0] group_winner_onehot_q;

wire [OUTPUT_DEPTH:0][GROUP_COUNT-1:0] output_tree_valid;
wire [OUTPUT_DEPTH:0][GROUP_COUNT-1:0][DATA_WIDTH-1:0] output_tree_value;
wire [OUTPUT_DEPTH:0][GROUP_COUNT-1:0][INDEX_WIDTH-1:0] output_tree_index;
wire [OUTPUT_DEPTH:0][GROUP_COUNT-1:0][CHANNEL_COUNT-1:0] output_tree_onehot;
wire [GROUP_COUNT-1:0] group_winner_less_than_reference;
reg selected_valid_q;
reg selected_less_than_reference_q;
reg [DATA_WIDTH-1:0] selected_reference_value_q;
reg [DATA_WIDTH-1:0] selected_value_q;
reg [INDEX_WIDTH-1:0] selected_index_q;
reg [CHANNEL_COUNT-1:0] selected_onehot_q;

generate
    for (genvar leaf = 0; leaf < TREE_LEAVES; leaf = leaf + 1) begin: initialize_minimum
        if (leaf < CHANNEL_COUNT) begin
            assign input_tree_valid[0][leaf] = valids[leaf];
            assign input_tree_value[0][leaf] = values[leaf*DATA_WIDTH +: DATA_WIDTH];
            assign input_tree_index[0][leaf] = INDEX_WIDTH'(leaf);
            assign input_tree_onehot[0][leaf] =
                ({{(CHANNEL_COUNT-1){1'b0}}, 1'b1} << leaf);
        end else begin
            assign input_tree_valid[0][leaf] = 1'b0;
            assign input_tree_value[0][leaf] = '0;
            assign input_tree_index[0][leaf] = '0;
            assign input_tree_onehot[0][leaf] = '0;
        end
    end

    for (genvar level = 0; level < REGISTER_LEVEL; level = level + 1) begin: input_minimum_level
        localparam integer LEVEL_NODES = TREE_LEAVES >> (level + 1);
        for (genvar node = 0; node < LEVEL_NODES; node = node + 1) begin: minimum_node
            wire take_left;
            assign take_left = input_tree_valid[level][2*node] &&
                (!input_tree_valid[level][2*node+1] ||
                 input_tree_value[level][2*node] < input_tree_value[level][2*node+1]);
            assign input_tree_valid[level+1][node] =
                input_tree_valid[level][2*node] || input_tree_valid[level][2*node+1];
            assign input_tree_value[level+1][node] = take_left ?
                input_tree_value[level][2*node] : input_tree_value[level][2*node+1];
            assign input_tree_index[level+1][node] = take_left ?
                input_tree_index[level][2*node] : input_tree_index[level][2*node+1];
            assign input_tree_onehot[level+1][node] = take_left ?
                input_tree_onehot[level][2*node] : input_tree_onehot[level][2*node+1];
        end
    end

    for (genvar node = 0; node < GROUP_COUNT; node = node + 1) begin: register_group_winner
        // Validity is the complete public state of an empty tree boundary.
        // Clear only that bit; result, selected_index, and output_valids all
        // mask the payload whenever it is invalid.  Keeping the payload on
        // unconditional local D paths removes clear from every value/index
        // register without adding an enable or changing the capture edge.
        always@(posedge clk) begin
            if(clear) begin
                group_winner_valid_q[node] <= 1'b0;
            end else begin
                group_winner_valid_q[node] <= input_tree_valid[REGISTER_LEVEL][node];
            end
        end

        always@(posedge clk) begin
            group_winner_value_q[node] <= input_tree_value[REGISTER_LEVEL][node];
            group_winner_index_q[node] <= input_tree_index[REGISTER_LEVEL][node];
            group_winner_onehot_q[node] <= input_tree_onehot[REGISTER_LEVEL][node];
        end
    end

    for (genvar node = 0; node < GROUP_COUNT; node = node + 1) begin: compare_group_winner_reference
        assign group_winner_less_than_reference[node] =
            group_winner_valid_q[node] &&
            (group_winner_value_q[node] < reference_value);
    end

    for (genvar node = 0; node < GROUP_COUNT; node = node + 1) begin: connect_group_winner
        assign output_tree_valid[0][node] = group_winner_valid_q[node];
        assign output_tree_value[0][node] = group_winner_value_q[node];
        assign output_tree_index[0][node] = group_winner_index_q[node];
        assign output_tree_onehot[0][node] = group_winner_onehot_q[node];
    end

    for (genvar level = 0; level < OUTPUT_DEPTH; level = level + 1) begin: output_minimum_level
        localparam integer LEVEL_NODES = GROUP_COUNT >> (level + 1);
        for (genvar node = 0; node < LEVEL_NODES; node = node + 1) begin: minimum_node
            wire take_left;
            assign take_left = output_tree_valid[level][2*node] &&
                (!output_tree_valid[level][2*node+1] ||
                 output_tree_value[level][2*node] < output_tree_value[level][2*node+1]);
            assign output_tree_valid[level+1][node] =
                output_tree_valid[level][2*node] || output_tree_valid[level][2*node+1];
            assign output_tree_value[level+1][node] = take_left ?
                output_tree_value[level][2*node] : output_tree_value[level][2*node+1];
            assign output_tree_index[level+1][node] = take_left ?
                output_tree_index[level][2*node] : output_tree_index[level][2*node+1];
            assign output_tree_onehot[level+1][node] = take_left ?
                output_tree_onehot[level][2*node] : output_tree_onehot[level][2*node+1];
        end
    end
endgenerate

always@(posedge clk) begin
    if(clear) begin
        selected_valid_q <= 1'b0;
        selected_less_than_reference_q <= 1'b0;
    end else begin
        selected_valid_q <= output_tree_valid[OUTPUT_DEPTH][0];
        selected_less_than_reference_q <= |group_winner_less_than_reference;
    end
end

always@(posedge clk) begin
    selected_reference_value_q <= reference_value;
    selected_value_q <= output_tree_value[OUTPUT_DEPTH][0];
    selected_index_q <= output_tree_index[OUTPUT_DEPTH][0];
    selected_onehot_q <= output_tree_onehot[OUTPUT_DEPTH][0];
end

assign selected_valid = selected_valid_q;
assign selected_less_than_reference = selected_less_than_reference_q;
assign selected_less_than_reference_next = |group_winner_less_than_reference;
assign selected_reference_value = selected_valid_q ? selected_reference_value_q : '0;
assign result = selected_valid_q ? selected_value_q : '0;
assign selected_index = selected_valid_q ? selected_index_q : '0;
assign output_valids = selected_valid_q ? selected_onehot_q : '0;

endmodule

    

