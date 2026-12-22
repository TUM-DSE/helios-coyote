`ifndef HELIOS_QSHELL_REQUEST_CAPTURE_SVH
`define HELIOS_QSHELL_REQUEST_CAPTURE_SVH

// Capture QSH2 ingress data independently of record validation. The wide input
// register has neither reset nor clock enable, and each stored beat is enabled
// only by a one-hot register from the preceding capture edge. Malformed records
// may overwrite private storage, but captured_valid is the only publication
// token consumed by the wrapper.
module helios_qshell_request_capture #(
    parameter int DATA_W = 512,
    parameter int KEEP_W = DATA_W / 8,
    parameter int ID_W = 6,
    parameter int BUFFER_BEATS = 2,
    parameter int BEAT_INDEX_W = BUFFER_BEATS > 1 ?
        $clog2(BUFFER_BEATS) : 1
) (
    input  logic clk,
    input  logic resetn,
    input  logic capture_fire,
    input  logic capture_consume,
    input  logic [DATA_W-1:0] capture_data,
    input  logic [KEEP_W-1:0] capture_keep,
    input  logic [ID_W-1:0] capture_id,
    input  logic capture_last,
    output logic captured_valid,
    output logic [DATA_W-1:0] captured_data,
    output logic [KEEP_W-1:0] captured_keep,
    output logic [ID_W-1:0] captured_id,
    output logic captured_last,
    output logic [BUFFER_BEATS-1:0][DATA_W-1:0] stored_beats
);

logic [BEAT_INDEX_W-1:0] capture_beat_q;
logic [BUFFER_BEATS-1:0] store_enable_q;

// This is the timing boundary for the wide ingress payload. It intentionally
// samples every cycle; captured_valid makes samples without a handshake private.
always_ff @(posedge clk) begin
    captured_data <= capture_data;
end

// Keep framing and storage ownership narrow. A simultaneous consume/capture
// replaces the current beat so continuation traffic retains one beat/cycle.
always_ff @(posedge clk) begin
    if (!resetn) begin
        captured_valid <= 1'b0;
        capture_beat_q <= '0;
        store_enable_q <= '0;
    end else begin
        store_enable_q <= '0;

        if (capture_consume)
            captured_valid <= 1'b0;

        if (capture_fire) begin
            captured_valid <= 1'b1;
            captured_keep <= capture_keep;
            captured_id <= capture_id;
            captured_last <= capture_last;
            store_enable_q[capture_beat_q] <= 1'b1;

            if (capture_last) begin
                capture_beat_q <= '0;
            end else if (capture_beat_q <
                    BEAT_INDEX_W'(BUFFER_BEATS - 1)) begin
                capture_beat_q <= capture_beat_q + 1'b1;
            end
        end
    end
end

// The only enables on wide record storage are registered one-hot capture
// tokens. Header/keep validation and the wrapper state machine are downstream.
for (genvar beat = 0; beat < BUFFER_BEATS; beat++) begin : beat_storage
    always_ff @(posedge clk) begin
        if (store_enable_q[beat])
            stored_beats[beat] <= captured_data;
    end
end

`ifndef SYNTHESIS
initial begin
    assert (DATA_W > 0);
    assert (KEEP_W * 8 == DATA_W);
    assert (BUFFER_BEATS > 0);
end

always_ff @(posedge clk) begin
    if (resetn) begin
        assert (!capture_consume || captured_valid)
            else $error("QSH2 request capture consumed an empty boundary");
        assert (32'(capture_beat_q) < BUFFER_BEATS)
            else $error("QSH2 request capture index exceeded storage");
    end
end
`endif

endmodule

`endif
