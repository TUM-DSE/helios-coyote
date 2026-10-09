`timescale 1ns/1ps
module circuit_correction_serialization_case #(
    parameter integer GRID_WIDTH_X = 6,
    parameter integer GRID_WIDTH_Z = 2,
    parameter integer GRID_WIDTH_U = 5,
    parameter integer EXPECTED_BITS = 52
) (
    input logic clk,
    input logic reset,
    output logic done
);
    localparam integer EXPECTED_BYTES = (EXPECTED_BITS + 7) / 8;
    localparam integer RESPONSE_BYTES = 3 + GRID_WIDTH_U * EXPECTED_BYTES;
    localparam integer MEASUREMENT_BYTES = (GRID_WIDTH_X * GRID_WIDTH_Z + 7) / 8;
    logic [EXPECTED_BITS-1:0] correction;
    logic [7:0] output_data;
    logic output_valid;
    logic [2:0] global_stage;
    logic [MEASUREMENT_BYTES*8-1:0] measurements;
    logic input_ready;
    logic [7:0] input_data = 0;
    logic input_valid = 0;
    integer received = 0;

    // Model a quiescent graph through its public status/correction ports.
    // Do not force the controller FSM or bypass its request protocol.
    unified_controller #(
        .GRID_WIDTH_X(GRID_WIDTH_X), .GRID_WIDTH_Z(GRID_WIDTH_Z),
        .GRID_WIDTH_U(GRID_WIDTH_U)
    ) dut (
        .clk(clk), .reset(reset),
        .input_data(input_data), .input_valid(input_valid), .input_ready(input_ready),
        .output_data(output_data), .output_valid(output_valid), .output_ready(1'b1),
        .busy_status(1'b0), .odd_clusters_status(1'b0),
        .status_valid(1'b1), .status_stage(global_stage),
        .measurements(measurements), .correction(correction), .global_stage(global_stage)
    );

    task automatic send_byte(input logic [7:0] value);
        @(negedge clk);
        input_data = value;
        input_valid = 1;
        do @(posedge clk); while (!input_ready);
        @(negedge clk);
        input_valid = 0;
    endtask

    always @(posedge clk) begin
        if (!reset && output_valid) begin
            if (received >= RESPONSE_BYTES)
                $fatal(1, "d%0d emitted excess response bytes", GRID_WIDTH_U);
            if (received >= 3) begin
                if ((received - 3) % EXPECTED_BYTES == 0) begin
                    if (output_data !== 8'h80)
                        $fatal(1, "d%0d highest correction bit missing/reordered at byte %0d: %02x",
                               GRID_WIDTH_U, received, output_data);
                end else if (output_data !== 8'h00) begin
                    $fatal(1, "d%0d unexpected correction byte %0d: %02x",
                           GRID_WIDTH_U, received, output_data);
                end
            end
            received = received + 1;
        end
    end

    initial begin
        done = 0;
        correction = '0;
        correction[EXPECTED_BITS-1] = 1;
        wait (!reset);
        send_byte(8'h01);
        send_byte(8'h02);
        repeat (GRID_WIDTH_U * MEASUREMENT_BYTES) send_byte(8'h00);
        wait (received == RESPONSE_BYTES);
        // Verify the complete response boundary, not merely a prefix.
        repeat (20) @(negedge clk);
        done = 1;
    end
endmodule

module circuit_correction_serialization_tb;
    logic clk = 0;
    logic reset = 1;
    logic d5_done, d9_done;
    always #2 clk = !clk;
    initial begin
        repeat (3) @(negedge clk);
        reset = 0;
    end
    circuit_correction_serialization_case #(
        .GRID_WIDTH_X(6), .GRID_WIDTH_Z(2), .GRID_WIDTH_U(5), .EXPECTED_BITS(52)
    ) d5 (.clk(clk), .reset(reset), .done(d5_done));
    circuit_correction_serialization_case #(
        .GRID_WIDTH_X(10), .GRID_WIDTH_Z(4), .GRID_WIDTH_U(9), .EXPECTED_BITS(200)
    ) d9 (.clk(clk), .reset(reset), .done(d9_done));
    initial begin
        wait (d5_done && d9_done);
        $display("CIRCUIT_CORRECTION_SERIALIZATION_PASS d5=38bytes d9=228bytes highest-hook-bit");
        $finish;
    end
    initial begin
        #50000;
        $fatal(1, "correction serialization timed out");
    end
endmodule
