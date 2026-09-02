`timescale 1ns / 1ps

// compare solver with tree structure combinational logic
// it will return the smallest number among `CHANNEL_COUNT` and the default value
// the longest path is O(log(CHANNEL_COUNT)), to fit into a single clock cycle as much as possible

module tree_compare_solver #(
    parameter DATA_WIDTH = 8,  // width of data to be compared
    parameter CHANNEL_COUNT = 6  // number of channels to be compared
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
    parameter CHANNEL_COUNT = 8  // number of channels to be compared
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
    parameter CHANNEL_COUNT = 8  // number of channels to be compared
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

module min_val_less_8x_with_index #(
    parameter DATA_WIDTH = 8,  // width of data to be compared
    parameter CHANNEL_COUNT = 6  // number of channels to be compared
) (
    input wire [(DATA_WIDTH * CHANNEL_COUNT)-1:0] values,
    input wire [CHANNEL_COUNT-1:0] valids,
    output wire [DATA_WIDTH-1:0] result,
    output wire [CHANNEL_COUNT-1:0] output_valids
);

localparam ALL_EXPAND_COUNT = 8;

wire [ALL_EXPAND_COUNT-1:0] level0_valid;
wire [ALL_EXPAND_COUNT-1:0][DATA_WIDTH-1:0] level0_value;
wire [ALL_EXPAND_COUNT-1:0][ALL_EXPAND_COUNT-1:0] level0_select;
wire [3:0] level1_valid;
wire [3:0][DATA_WIDTH-1:0] level1_value;
wire [3:0][ALL_EXPAND_COUNT-1:0] level1_select;
wire [1:0] level2_valid;
wire [1:0][DATA_WIDTH-1:0] level2_value;
wire [1:0][ALL_EXPAND_COUNT-1:0] level2_select;
wire level3_valid;
wire [DATA_WIDTH-1:0] level3_value;
wire [ALL_EXPAND_COUNT-1:0] level3_select;

generate
genvar i;
for (i = 0; i < ALL_EXPAND_COUNT; i = i + 1) begin: initialize_minimum
    if (i < CHANNEL_COUNT) begin
        assign level0_valid[i] = valids[i];
        assign level0_value[i] = values[i*DATA_WIDTH +: DATA_WIDTH];
        assign level0_select[i] = ALL_EXPAND_COUNT'(1 << i);
    end else begin
        assign level0_valid[i] = 1'b0;
        assign level0_value[i] = '0;
        assign level0_select[i] = '0;
    end
end

for (i = 0; i < 4; i = i + 1) begin: minimum_level1
    wire take_left = level0_valid[2*i] &&
                     (!level0_valid[2*i+1] ||
                      level0_value[2*i] < level0_value[2*i+1]);
    assign level1_valid[i] = level0_valid[2*i] || level0_valid[2*i+1];
    assign level1_value[i] = take_left ? level0_value[2*i] : level0_value[2*i+1];
    assign level1_select[i] = take_left ? level0_select[2*i] : level0_select[2*i+1];
end

for (i = 0; i < 2; i = i + 1) begin: minimum_level2
    wire take_left = level1_valid[2*i] &&
                     (!level1_valid[2*i+1] ||
                      level1_value[2*i] < level1_value[2*i+1]);
    assign level2_valid[i] = level1_valid[2*i] || level1_valid[2*i+1];
    assign level2_value[i] = take_left ? level1_value[2*i] : level1_value[2*i+1];
    assign level2_select[i] = take_left ? level1_select[2*i] : level1_select[2*i+1];
end
endgenerate

wire take_left = level2_valid[0] &&
                 (!level2_valid[1] || level2_value[0] < level2_value[1]);
assign level3_valid = level2_valid[0] || level2_valid[1];
assign level3_value = take_left ? level2_value[0] : level2_value[1];
assign level3_select = take_left ? level2_select[0] : level2_select[1];
assign result = level3_valid ? level3_value : '0;
assign output_valids = level3_valid ? level3_select[CHANNEL_COUNT-1:0] : '0;


endmodule

    

