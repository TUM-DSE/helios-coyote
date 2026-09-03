`timescale 1ns / 1ps

module controller_status_reduction_tb #(
    parameter integer GRID_WIDTH_X = 10,
    parameter integer GRID_WIDTH_Z = 4,
    parameter integer GRID_WIDTH_U = 9
);
  localparam integer STAGE_WIDTH = 3;
  localparam integer SOURCES_PER_PLANE = GRID_WIDTH_X * GRID_WIDTH_Z;
  localparam integer PU_COUNT = SOURCES_PER_PLANE * GRID_WIDTH_U;
  localparam integer BYTES_PER_ROUND = (SOURCES_PER_PLANE + 7) / 8;
  localparam integer ALIGNED_PU_PER_ROUND = BYTES_PER_ROUND * 8;
  localparam integer NS_ERROR_COUNT_PER_ROUND = (GRID_WIDTH_X - 1) * GRID_WIDTH_Z;
  localparam integer EW_ERROR_COUNT_PER_ROUND = (GRID_WIDTH_X - 1) * GRID_WIDTH_Z + 1;
  localparam integer UD_ERROR_COUNT_PER_ROUND = GRID_WIDTH_X * GRID_WIDTH_Z;
  localparam integer DIAG_NS_ERROR_COUNT_PER_ROUND =
        ((GRID_WIDTH_X - 1) * GRID_WIDTH_Z) - GRID_WIDTH_Z;
  localparam integer DIAG_EW_ERROR_COUNT_PER_ROUND =
        ((GRID_WIDTH_X - 1) * GRID_WIDTH_Z) - (GRID_WIDTH_Z + 1);
  localparam integer DIAG_HOOK_ERROR_COUNT_PER_ROUND = (GRID_WIDTH_U > 3) ? GRID_WIDTH_U - 1 : 0;
  localparam integer CORRECTION_COUNT_PER_ROUND =
        NS_ERROR_COUNT_PER_ROUND + EW_ERROR_COUNT_PER_ROUND +
        UD_ERROR_COUNT_PER_ROUND + DIAG_NS_ERROR_COUNT_PER_ROUND +
        DIAG_EW_ERROR_COUNT_PER_ROUND + DIAG_HOOK_ERROR_COUNT_PER_ROUND;

  localparam logic [STAGE_WIDTH-1:0] STAGE_IDLE = 3'd0;
  localparam logic [STAGE_WIDTH-1:0] STAGE_MERGE = 3'd3;
  localparam logic [STAGE_WIDTH-1:0] STAGE_PEELING = 3'd4;
  localparam logic [7:0] START_DECODING_MSG = 8'h01;
  localparam logic [7:0] MEASUREMENT_DATA_HEADER = 8'h02;

  logic clk = 1'b0;
  logic reset = 1'b1;
  always #2 clk = ~clk;

  logic [STAGE_WIDTH-1:0] reduction_stage = STAGE_IDLE;
  logic [PU_COUNT-1:0] reduction_busy_in = '0;
  logic [PU_COUNT-1:0] reduction_odd_in = '0;
  wire reduction_busy;
  wire reduction_odd;
  wire reduction_valid;
  wire [STAGE_WIDTH-1:0] reduction_status_stage;

  helios_plane_status_reducer #(
      .PLANE_COUNT(GRID_WIDTH_U),
      .SOURCES_PER_PLANE(SOURCES_PER_PLANE),
      .STAGE_WIDTH(STAGE_WIDTH)
  ) reduction_dut (
      .clk(clk),
      .reset(reset),
      .global_stage(reduction_stage),
      .busy_in(reduction_busy_in),
      .odd_in(reduction_odd_in),
      .status_busy(reduction_busy),
      .status_odd(reduction_odd),
      .status_valid(reduction_valid),
      .status_stage(reduction_status_stage)
  );

  logic model_plane_busy;
  logic model_plane_odd;
  logic model_sample_valid;
  logic model_status_busy;
  logic model_status_odd;
  logic model_status_valid;
  logic [STAGE_WIDTH-1:0] model_sample_stage;
  logic [STAGE_WIDTH-1:0] model_status_stage;
  integer reduction_checks = 0;

  always @(posedge clk) begin
    model_plane_busy <= |reduction_busy_in;
    model_plane_odd  <= |reduction_odd_in;
    if (reset) begin
      model_sample_valid <= 1'b0;
      model_status_valid <= 1'b0;
    end else begin
      model_sample_valid <= 1'b1;
      model_status_valid <= model_sample_valid;
      model_sample_stage <= reduction_stage;
      model_status_stage <= model_sample_stage;
      model_status_busy  <= model_plane_busy;
      model_status_odd   <= model_plane_odd;
    end
  end

  always @(posedge clk) begin
    #1;
    if (reduction_valid !== model_status_valid)
      $fatal(1, "status valid misaligned: got %b expected %b", reduction_valid, model_status_valid);
    if (reduction_valid) begin
      if (reduction_status_stage !== model_status_stage)
        $fatal(
            1,
            "status stage misaligned: got %0d expected %0d",
            reduction_status_stage,
            model_status_stage
        );
      if (reduction_busy !== model_status_busy)
        $fatal(1, "busy reduction mismatch: got %b expected %b", reduction_busy, model_status_busy);
      if (reduction_odd !== model_status_odd)
        $fatal(1, "odd reduction mismatch: got %b expected %b", reduction_odd, model_status_odd);
      reduction_checks = reduction_checks + 1;
    end
  end

  logic [PU_COUNT-1:0] controller_busy_in = '0;
  logic [PU_COUNT-1:0] controller_odd_in = '0;
  wire controller_busy_status;
  wire controller_odd_status;
  wire controller_status_valid;
  wire [STAGE_WIDTH-1:0] controller_status_stage;
  wire [STAGE_WIDTH-1:0] controller_stage;

  helios_plane_status_reducer #(
      .PLANE_COUNT(GRID_WIDTH_U),
      .SOURCES_PER_PLANE(SOURCES_PER_PLANE),
      .STAGE_WIDTH(STAGE_WIDTH)
  ) controller_reduction (
      .clk(clk),
      .reset(reset),
      .global_stage(controller_stage),
      .busy_in(controller_busy_in),
      .odd_in(controller_odd_in),
      .status_busy(controller_busy_status),
      .status_odd(controller_odd_status),
      .status_valid(controller_status_valid),
      .status_stage(controller_status_stage)
  );

  logic [7:0] input_data = '0;
  logic input_valid = 1'b0;
  wire input_ready;
  wire [7:0] output_data;
  wire output_valid;
  logic output_ready = 1'b1;
  wire [ALIGNED_PU_PER_ROUND-1:0] measurements;
  logic [CORRECTION_COUNT_PER_ROUND-1:0] correction = '0;
  wire [STAGE_WIDTH-1:0] previous_global_stage;

  unified_controller #(
      .GRID_WIDTH_X(GRID_WIDTH_X),
      .GRID_WIDTH_Z(GRID_WIDTH_Z),
      .GRID_WIDTH_U(GRID_WIDTH_U),
      .ITERATION_COUNTER_WIDTH(8),
      .MAXIMUM_DELAY(3)
  ) controller_dut (
      .clk(clk),
      .reset(reset),
      .input_data(input_data),
      .input_valid(input_valid),
      .input_ready(input_ready),
      .output_data(output_data),
      .output_valid(output_valid),
      .output_ready(output_ready),
      .busy_status(controller_busy_status),
      .odd_clusters_status(controller_odd_status),
      .status_valid(controller_status_valid),
      .status_stage(controller_status_stage),
      .measurements(measurements),
      .correction(correction),
      .global_stage(controller_stage),
      .previous_global_stage(previous_global_stage)
  );

  task automatic tick;
    @(posedge clk);
    #1;
  endtask

  task automatic send_byte(input logic [7:0] value);
    while (!input_ready) tick();
    @(negedge clk);
    input_data  = value;
    input_valid = 1'b1;
    tick();
    @(negedge clk);
    input_valid = 1'b0;
  endtask

  task automatic wait_for_stage(input logic [STAGE_WIDTH-1:0] expected_stage, input integer limit);
    integer wait_cycle;
    begin
      for (wait_cycle = 0; wait_cycle < limit; wait_cycle = wait_cycle + 1) begin
        if (controller_stage == expected_stage) return;
        tick();
      end
      $fatal(1, "controller did not reach stage %0d (current %0d)", expected_stage,
             controller_stage);
    end
  endtask

  integer random_state;
  integer cycle;
  integer source;
  integer round_index;
  integer byte_index;
  integer release_wait;
  integer merge_busy_cycles;

  initial begin
    repeat (3) tick();
    @(negedge clk);
    reset = 1'b0;

    // Compare every registered result against a flat reference while stage
    // and source values change independently every cycle.
    for (cycle = 0; cycle < 160; cycle = cycle + 1) begin
      @(negedge clk);
      reduction_stage = cycle[STAGE_WIDTH-1:0];
      reduction_busy_in = '0;
      reduction_odd_in = '0;
      random_state = 32'h6d2b79f5 ^ cycle;
      for (source = 0; source < PU_COUNT; source = source + 1) begin
        random_state = (random_state >> 1) ^ ((0 - (random_state & 1)) & 32'hd0000001);
        reduction_busy_in[source] = (random_state & 32'h0000001f) == 32'h00000001;
        reduction_odd_in[source] = (random_state & 32'h0000003f) == 32'h00000002;
      end
      tick();
    end

    // Exercise every plane boundary and both ends of each local tree.
    for (cycle = 0; cycle < GRID_WIDTH_U; cycle = cycle + 1) begin
      @(negedge clk);
      reduction_stage = STAGE_MERGE;
      reduction_busy_in = '0;
      reduction_odd_in = '0;
      reduction_busy_in[cycle*SOURCES_PER_PLANE] = 1'b1;
      reduction_odd_in[(cycle+1)*SOURCES_PER_PLANE-1] = 1'b1;
      tick();
    end

    // A moving one-hot source is continuously busy even when it crosses
    // plane boundaries on every cycle.
    for (cycle = 0; cycle < (2 * GRID_WIDTH_U + 8); cycle = cycle + 1) begin
      @(negedge clk);
      reduction_stage = STAGE_MERGE;
      reduction_busy_in = '0;
      reduction_odd_in = '0;
      reduction_busy_in[(cycle*SOURCES_PER_PLANE)%PU_COUNT] = 1'b1;
      tick();
      if (reduction_valid && reduction_status_stage == STAGE_MERGE && !reduction_busy)
        $fatal(1, "continuous busy stream developed a false idle cycle");
    end

    @(negedge clk);
    reduction_busy_in = '0;
    reduction_odd_in  = '0;
    repeat (4) tick();

    // Restart both pipelines before exercising the real controller.
    @(negedge clk);
    reset = 1'b1;
    repeat (3) tick();
    @(negedge clk);
    reset = 1'b0;
    controller_busy_in = '0;
    controller_odd_in = '0;

    send_byte(START_DECODING_MSG);
    wait_for_stage(STAGE_IDLE, 8);
    send_byte(MEASUREMENT_DATA_HEADER);

    // Keep one source asserted before MERGE and rotate it continuously.
    controller_busy_in[0] = 1'b1;
    for (round_index = 0; round_index < GRID_WIDTH_U; round_index = round_index + 1) begin
      for (byte_index = 0; byte_index < BYTES_PER_ROUND; byte_index = byte_index + 1)
      send_byte(8'h00);
    end
    wait_for_stage(STAGE_MERGE, 12);

    merge_busy_cycles = 0;
    for (cycle = 0; cycle < (2 * GRID_WIDTH_U + 8); cycle = cycle + 1) begin
      @(negedge clk);
      controller_busy_in = '0;
      controller_busy_in[(cycle*SOURCES_PER_PLANE)%PU_COUNT] = 1'b1;
      tick();
      if (controller_stage != STAGE_MERGE)
        $fatal(1, "controller exited MERGE during continuous busy");
      merge_busy_cycles = merge_busy_cycles + 1;
    end

    // The controller must retain MERGE until the asserted sample has
    // crossed both reduction registers, then converge once zero arrives.
    @(negedge clk);
    controller_busy_in = '0;
    for (release_wait = 0; release_wait < 2; release_wait = release_wait + 1) begin
      tick();
      if (controller_stage != STAGE_MERGE)
        $fatal(1, "controller did not honor status drain latency");
    end
    wait_for_stage(STAGE_PEELING, 8);

    if (reduction_checks < 100)
      $fatal(1, "insufficient reduction equivalence checks: %0d", reduction_checks);

    $display("CONTROLLER_STATUS_REDUCTION_PASS d=%0d pu_count=%0d checks=%0d busy_cycles=%0d",
             GRID_WIDTH_U, PU_COUNT, reduction_checks, merge_busy_cycles);
    $finish;
  end
endmodule
