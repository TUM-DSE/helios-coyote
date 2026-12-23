`timescale 1ns / 1ps

// Replays native requests through helios_native_wide_core (circuit d5
// geometry) and records the responses, for comparing decoder builds.
//
// +input=FILE: request count, then one request per line as a hexadecimal
// number whose least significant byte is the first request byte.
// +output=FILE: "<index> <hex>" per response, in the same byte order.
// The decoder is reset once; requests follow each other with a short gap.
module helios_native_replay_tb #(
    parameter int GRID_WIDTH_U = 10,
    parameter int WINDOW_ENDS = 0
);
    localparam int X = 6;
    localparam int Z = 2;
    localparam int DATA_W = 512;
    localparam int KEEP_W = DATA_W / 8;
    localparam int CORRECTION_BITS = (X - 1) * Z * 4 + X * Z - 2 * Z + (X - 2) * (Z - 1);
    localparam int RESPONSE_BYTES = 3 + GRID_WIDTH_U * ((CORRECTION_BITS + 7) / 8);
    localparam int RESPONSE_BEATS = (RESPONSE_BYTES + KEEP_W - 1) / KEEP_W;
    localparam int REQUEST_BYTES = 2 + GRID_WIDTH_U * ((X * Z + 7) / 8);

    logic clk = 1'b0;
    logic reset = 1'b1;
    always #2 clk = ~clk;

    logic [DATA_W-1:0] s_tdata;
    logic [KEEP_W-1:0] s_tkeep;
    logic s_tlast, s_tvalid, s_tready;
    logic [DATA_W-1:0] m_tdata;
    logic [KEEP_W-1:0] m_tkeep;
    logic m_tlast, m_tvalid;
    logic [2:0] stage;

    helios_native_wide_core #(
        .GRID_WIDTH_X(X),
        .GRID_WIDTH_Z(Z),
        .GRID_WIDTH_U(GRID_WIDTH_U),
        .DATA_W(DATA_W)
`ifndef HELIOS_NATIVE_REPLAY_WITHOUT_WINDOW_ENDS
        , .WINDOW_ENDS(WINDOW_ENDS)
`endif
    ) dut (
        .clk(clk), .reset(reset),
        .s_tdata(s_tdata), .s_tkeep(s_tkeep), .s_tlast(s_tlast),
        .s_tvalid(s_tvalid), .s_tready(s_tready),
        .m_tdata(m_tdata), .m_tkeep(m_tkeep), .m_tlast(m_tlast),
        .m_tvalid(m_tvalid), .m_tready(1'b1),
        .stage(stage)
    );

    initial begin
        string input_path, output_path;
        int in_file, out_file, count, beats;
        logic [DATA_W-1:0] request;
        logic [RESPONSE_BEATS*DATA_W-1:0] response;
        if (!$value$plusargs("input=%s", input_path) ||
            !$value$plusargs("output=%s", output_path))
            $fatal(1, "+input= and +output= are required");
        in_file = $fopen(input_path, "r");
        out_file = $fopen(output_path, "w");
        if (in_file == 0 || out_file == 0) $fatal(1, "cannot open files");
        if ($fscanf(in_file, "%d\n", count) != 1) $fatal(1, "bad count");
        s_tvalid = 1'b0;
        s_tdata = '0;
        s_tkeep = '0;
        s_tlast = 1'b0;
        repeat (8) @(posedge clk);
        reset = 1'b0;
        repeat (8) @(posedge clk);
        for (int index = 0; index < count; index++) begin
            request = '0;
            if ($fscanf(in_file, "%h\n", request) != 1) $fatal(1, "bad request %0d", index);
            @(negedge clk);
            s_tdata = request;
            s_tkeep = '0;
            for (int lane = 0; lane < KEEP_W; lane++) s_tkeep[lane] = lane < REQUEST_BYTES;
            s_tlast = 1'b1;
            s_tvalid = 1'b1;
            // Inputs change and handshakes are sampled at falling edges; a
            // handshake seen there completes at the next rising edge.
            #0;
            while (!s_tready) @(negedge clk);
            @(negedge clk);
            s_tvalid = 1'b0;
            beats = 0;
            response = '0;
            while (beats < RESPONSE_BEATS) begin
                @(negedge clk);
                if (m_tvalid) begin
                    response[beats*DATA_W +: DATA_W] = m_tdata;
                    beats++;
                end
            end
            $fwrite(out_file, "%0d ", index);
            for (int b = RESPONSE_BYTES - 1; b >= 0; b--)
                $fwrite(out_file, "%02x", response[b*8 +: 8]);
            $fwrite(out_file, "\n");
            repeat (4) @(posedge clk);
        end
        $fclose(out_file);
        $finish;
    end
endmodule
