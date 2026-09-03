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
    output wire [DATA_WIDTH-1:0] result,
    output wire result_valid,
    output wire [INDEX_WIDTH-1:0] result_index
);

localparam integer TREE_DEPTH = $clog2(CHANNEL_COUNT);
localparam integer TREE_LEAVES = 1 << TREE_DEPTH;
localparam integer REGISTER_LEVEL = 2;
localparam integer REGISTER_NODES = TREE_LEAVES >> REGISTER_LEVEL;
localparam integer OUTPUT_DEPTH = TREE_DEPTH - REGISTER_LEVEL;

// Reduce four adjacent leaves through comparison levels 0 and 1, then carry
// every surviving value/valid/index tuple across the only pipeline boundary.
// The remaining levels complete the reduction after the register. Equal values
// always select the right operand, including across the registered boundary.
wire [REGISTER_LEVEL:0][TREE_LEAVES-1:0] input_tree_valid;
wire [REGISTER_LEVEL:0][TREE_LEAVES-1:0][DATA_WIDTH-1:0] input_tree_value;
wire [REGISTER_LEVEL:0][TREE_LEAVES-1:0][INDEX_WIDTH-1:0] input_tree_index;

reg [REGISTER_NODES-1:0] registered_valid;
reg [REGISTER_NODES-1:0][DATA_WIDTH-1:0] registered_value;
reg [REGISTER_NODES-1:0][INDEX_WIDTH-1:0] registered_index;

wire [OUTPUT_DEPTH:0][REGISTER_NODES-1:0] output_tree_valid;
wire [OUTPUT_DEPTH:0][REGISTER_NODES-1:0][DATA_WIDTH-1:0] output_tree_value;
wire [OUTPUT_DEPTH:0][REGISTER_NODES-1:0][INDEX_WIDTH-1:0] output_tree_index;

generate
    for (genvar leaf = 0; leaf < TREE_LEAVES; leaf = leaf + 1) begin: initialize_minimum
        if (leaf < CHANNEL_COUNT) begin
            assign input_tree_valid[0][leaf] = valids[leaf];
            assign input_tree_value[0][leaf] = values[leaf*DATA_WIDTH +: DATA_WIDTH];
            assign input_tree_index[0][leaf] = INDEX_WIDTH'(leaf);
        end else begin
            assign input_tree_valid[0][leaf] = 1'b0;
            assign input_tree_value[0][leaf] = '0;
            assign input_tree_index[0][leaf] = '0;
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
        end
    end

    for (genvar node = 0; node < REGISTER_NODES; node = node + 1) begin: register_minimum
        always@(posedge clk) begin
            if(clear) begin
                registered_valid[node] <= 1'b0;
                registered_value[node] <= '0;
                registered_index[node] <= '0;
            end else begin
                registered_valid[node] <= input_tree_valid[REGISTER_LEVEL][node];
                registered_value[node] <= input_tree_value[REGISTER_LEVEL][node];
                registered_index[node] <= input_tree_index[REGISTER_LEVEL][node];
            end
        end
    end

    for (genvar node = 0; node < REGISTER_NODES; node = node + 1) begin: connect_registered_minimum
        assign output_tree_valid[0][node] = registered_valid[node];
        assign output_tree_value[0][node] = registered_value[node];
        assign output_tree_index[0][node] = registered_index[node];
    end

    for (genvar level = 0; level < OUTPUT_DEPTH; level = level + 1) begin: output_minimum_level
        localparam integer LEVEL_NODES = REGISTER_NODES >> (level + 1);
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
        end
    end
endgenerate

assign result_valid = output_tree_valid[OUTPUT_DEPTH][0];
assign result = result_valid ? output_tree_value[OUTPUT_DEPTH][0] : '0;
assign result_index = result_valid ? output_tree_index[OUTPUT_DEPTH][0] : '0;

endmodule

    

