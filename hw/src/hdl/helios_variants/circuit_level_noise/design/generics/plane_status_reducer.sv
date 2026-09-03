`timescale 1ns / 1ps

module helios_status_or_tree #(
    parameter integer INPUT_COUNT = 1
) (
    input  wire [INPUT_COUNT-1:0] busy_in,
    input  wire [INPUT_COUNT-1:0] odd_in,
    output wire                   busy_out,
    output wire                   odd_out
);

  localparam integer LEVEL_COUNT = (INPUT_COUNT > 1) ? $clog2(INPUT_COUNT) : 0;
  localparam integer PAD_COUNT = 1 << LEVEL_COUNT;

  wire [PAD_COUNT-1:0] busy_level[0:LEVEL_COUNT];
  wire [PAD_COUNT-1:0] odd_level [0:LEVEL_COUNT];

  genvar leaf;
  generate
    for (leaf = 0; leaf < PAD_COUNT; leaf = leaf + 1) begin : input_leaf
      if (leaf < INPUT_COUNT) begin : source
        assign busy_level[0][leaf] = busy_in[leaf];
        assign odd_level[0][leaf]  = odd_in[leaf];
      end else begin : padding
        assign busy_level[0][leaf] = 1'b0;
        assign odd_level[0][leaf]  = 1'b0;
      end
    end
  endgenerate

  genvar level;
  genvar node;
  generate
    for (level = 0; level < LEVEL_COUNT; level = level + 1) begin : tree_level
      for (node = 0; node < PAD_COUNT; node = node + 1) begin : tree_node
        if (node < (PAD_COUNT >> (level + 1))) begin : active
          assign busy_level[level + 1][node] =
                    busy_level[level][2 * node] | busy_level[level][2 * node + 1];
          assign odd_level[level+1][node] = odd_level[level][2*node] | odd_level[level][2*node+1];
        end else begin : inactive
          assign busy_level[level+1][node] = 1'b0;
          assign odd_level[level+1][node]  = 1'b0;
        end
      end
    end
  endgenerate

  assign busy_out = busy_level[LEVEL_COUNT][0];
  assign odd_out  = odd_level[LEVEL_COUNT][0];

endmodule

module helios_plane_status_register #(
    parameter integer SOURCE_COUNT = 1
) (
    input  wire                    clk,
    input  wire [SOURCE_COUNT-1:0] busy_in,
    input  wire [SOURCE_COUNT-1:0] odd_in,
    output reg                     busy_out,
    output reg                     odd_out
);

  wire reduced_busy;
  wire reduced_odd;

  helios_status_or_tree #(
      .INPUT_COUNT(SOURCE_COUNT)
  ) local_reduction (
      .busy_in (busy_in),
      .odd_in  (odd_in),
      .busy_out(reduced_busy),
      .odd_out (reduced_odd)
  );

  // Data registers intentionally have no reset. status_valid protects their
  // contents while the two-stage reduction pipeline fills after reset.
  always @(posedge clk) begin
    busy_out <= reduced_busy;
    odd_out  <= reduced_odd;
  end

endmodule

module helios_plane_status_reducer #(
    parameter integer PLANE_COUNT = 3,
    parameter integer SOURCES_PER_PLANE = 4,
    parameter integer STAGE_WIDTH = 3
) (
    input  wire                                       clk,
    input  wire                                       reset,
    input  wire [                    STAGE_WIDTH-1:0] global_stage,
    input  wire [(PLANE_COUNT*SOURCES_PER_PLANE)-1:0] busy_in,
    input  wire [(PLANE_COUNT*SOURCES_PER_PLANE)-1:0] odd_in,
    output reg                                        status_busy,
    output reg                                        status_odd,
    output reg                                        status_valid,
    output reg  [                    STAGE_WIDTH-1:0] status_stage
);

  wire [PLANE_COUNT-1:0] plane_busy;
  wire [PLANE_COUNT-1:0] plane_odd;

  genvar plane;
  generate
    for (plane = 0; plane < PLANE_COUNT; plane = plane + 1) begin : status_plane
      (* keep_hierarchy = "yes" *)
      helios_plane_status_register #(
          .SOURCE_COUNT(SOURCES_PER_PLANE)
      ) local_status (
          .clk(clk),
          .busy_in(busy_in[plane*SOURCES_PER_PLANE+:SOURCES_PER_PLANE]),
          .odd_in(odd_in[plane*SOURCES_PER_PLANE+:SOURCES_PER_PLANE]),
          .busy_out(plane_busy[plane]),
          .odd_out(plane_odd[plane])
      );
    end
  endgenerate

  wire reduced_busy;
  wire reduced_odd;
  reg sample_valid;
  reg [STAGE_WIDTH-1:0] sample_stage;

  helios_status_or_tree #(
      .INPUT_COUNT(PLANE_COUNT)
  ) plane_reduction (
      .busy_in (plane_busy),
      .odd_in  (plane_odd),
      .busy_out(reduced_busy),
      .odd_out (reduced_odd)
  );

  // Stage and valid pass through the same two register boundaries as status.
  // Only the valid bits use reset, keeping reset fanout out of the data trees.
  always @(posedge clk) begin
    if (reset) begin
      sample_valid <= 1'b0;
      status_valid <= 1'b0;
    end else begin
      sample_valid <= 1'b1;
      status_valid <= sample_valid;
      sample_stage <= global_stage;
      status_stage <= sample_stage;
      status_busy  <= reduced_busy;
      status_odd   <= reduced_odd;
    end
  end

endmodule
