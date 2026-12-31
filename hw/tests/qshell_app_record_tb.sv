`timescale 1ns / 1ps

// Generic QSH2 ABI-2 record-level testbench for a QShell vFPGA application.
//
// The DUT is the module that the region's vfpga_top.svh connects between
// axis_host_recv[0] and axis_host_send[0]:
//   * Helios regions: helios_qshell_wrapper (geometry from helios_config.svh)
//   * loopback region (+define+LOOPBACK): qshell_service_slot_0
//
// Requests are read from a wire-order hex file (one payload per line, '#'
// comments and blank lines ignored). Each payload is wrapped in a 48-byte QSH2
// syndrome header and driven as 64-byte beats (keep = occupied low lanes,
// TLAST on the last beat) with random ingress valid gaps. Output is drained
// with random tready backpressure; stability of held output beats is checked.
// Every response header is checked (magic, ABI, class, flags, header size,
// reserved, payload length, schema, endpoint swap, context/round/capability/
// route preserved, record_sequence zeroed, TID preserved for Helios). The
// response payload (bytes after the 48-byte header) is written in wire order,
// one line per record, to +output=PATH.

package lynxTypes;
    parameter int AXI_DATA_BITS = 512;
    parameter int PID_BITS = 6;
endpackage

import lynxTypes::*;

interface AXI4SR #(
    parameter int AXI4S_DATA_BITS = AXI_DATA_BITS,
    parameter int AXI4S_ID_BITS = PID_BITS
) (input logic aclk, input logic aresetn);
    logic [AXI4S_DATA_BITS-1:0] tdata;
    logic [AXI4S_DATA_BITS/8-1:0] tkeep;
    logic [AXI4S_ID_BITS-1:0] tid;
    logic tlast, tready, tvalid;
    modport m(input tready, output tdata, tkeep, tid, tlast, tvalid);
    modport s(input tdata, tkeep, tid, tlast, tvalid, output tready);
endinterface

`ifndef LOOPBACK
`include "helios_config.svh"
`endif

module qshell_app_record_tb;
    `include "qshell_abi_generated.svh"

`ifdef LOOPBACK
    localparam int REQUEST_BYTES = 64;
    localparam int RESPONSE_BYTES = 64;
    localparam logic [31:0] REQUEST_SCHEMA = QSHELL_SCHEMA_OPAQUE_LOOPBACK;
    localparam logic [31:0] RESPONSE_SCHEMA = QSHELL_SCHEMA_OPAQUE_LOOPBACK;
`else
    `include "helios_schema.svh"
    localparam int X = `HELIOS_GRID_WIDTH_X;
    localparam int Z = `HELIOS_GRID_WIDTH_Z;
    localparam int U = `HELIOS_GRID_WIDTH_U;
    localparam int CORR_BITS = (X - 1) * Z + ((X - 1) * Z + 1) + X * Z +
        (X - 2) * Z + (X - 2) * Z - 1 + (X - 2) * (Z - 1);
    localparam int REQUEST_BYTES = 2 + U * ((X * Z + 7) / 8);
    localparam int RESPONSE_BYTES = 3 + U * ((CORR_BITS + 7) / 8);
    localparam logic [31:0] REQUEST_SCHEMA = HELIOS_SCHEMA_PHENOM_SYNDROME;
    localparam logic [31:0] RESPONSE_SCHEMA = HELIOS_SCHEMA_SPARSE_CORRECTION;
`endif
    localparam int HB = 48;
    localparam int MAXB = 4096;

    logic aclk = 1'b0;
    logic aresetn = 1'b0;
    AXI4SR axis_in(.*);
    AXI4SR axis_out(.*);
    always #2 aclk = ~aclk;

`ifdef LOOPBACK
    qshell_service_slot_0 #(.DATA_W(512), .KEEP_W(64)) dut (
        .aclk(aclk), .aresetn(aresetn),
        .s_tdata(axis_in.tdata), .s_tkeep(axis_in.tkeep),
        .s_tlast(axis_in.tlast), .s_tvalid(axis_in.tvalid),
        .s_tready(axis_in.tready),
        .m_tdata(axis_out.tdata), .m_tkeep(axis_out.tkeep),
        .m_tlast(axis_out.tlast), .m_tvalid(axis_out.tvalid),
        .m_tready(axis_out.tready)
    );
    assign axis_out.tid = '0; // as in the region's vfpga_top.svh
`else
    logic dbg_rx_byte_valid, dbg_rx_byte_ready, dbg_tx_byte_valid, dbg_tx_byte_ready;
    logic [7:0] dbg_rx_byte, dbg_tx_byte;
    logic [2:0] dbg_stage;
    // Instantiated exactly as in vfpga_top.svh (default parameters).
    helios_qshell_wrapper dut (
        .axis_in(axis_in), .axis_out(axis_out), .aclk(aclk), .aresetn(aresetn),
        .dbg_rx_byte_valid(dbg_rx_byte_valid), .dbg_rx_byte_ready(dbg_rx_byte_ready),
        .dbg_tx_byte_valid(dbg_tx_byte_valid), .dbg_tx_byte_ready(dbg_tx_byte_ready),
        .dbg_rx_byte(dbg_rx_byte), .dbg_tx_byte(dbg_tx_byte), .dbg_stage(dbg_stage)
    );
`endif

    // ---------------------------------------------------------- parameters
    integer endpoint = 3, source_ep = 100, capability = 303, context_id = 403;
    integer route_version = 1, seed = 1, stall_pct = 40, gap_pct = 25;
    integer max_records = 1 << 30;
    string input_path, output_path, report_path;
    integer in_fd, out_fd, rep_fd;

    // --------------------------------------------------------- output check
    logic out_was_stalled;
    logic [511:0] st_data; logic [63:0] st_keep; logic [5:0] st_id; logic st_last;
    integer cycle = 0;
    bit trace = 0;
    always @(posedge aclk) if (trace) begin
        if (axis_in.tvalid && axis_in.tready)
            $display("TRACE %0d IN  keep=%h last=%0d tid=%0d data=%h", cycle, axis_in.tkeep, axis_in.tlast, axis_in.tid, axis_in.tdata);
        if (axis_out.tvalid && axis_out.tready)
            $display("TRACE %0d OUT keep=%h last=%0d tid=%0d data=%h", cycle, axis_out.tkeep, axis_out.tlast, axis_out.tid, axis_out.tdata);
    end
    integer total_stalls = 0;
    always @(posedge aclk) begin
        cycle <= cycle + 1;
        if (!aresetn) out_was_stalled <= 1'b0;
        else begin
            if (out_was_stalled)
                if (!(axis_out.tvalid && axis_out.tdata == st_data &&
                      axis_out.tkeep == st_keep && axis_out.tid == st_id &&
                      axis_out.tlast == st_last))
                    $fatal(1, "output beat changed while backpressured");
            out_was_stalled <= axis_out.tvalid && !axis_out.tready;
            if (axis_out.tvalid && !axis_out.tready) begin
                total_stalls <= total_stalls + 1;
                st_data <= axis_out.tdata; st_keep <= axis_out.tkeep;
                st_id <= axis_out.tid; st_last <= axis_out.tlast;
            end
        end
    end

    // ---------------------------------------------------------- record I/O
    byte unsigned req[MAXB];
    byte unsigned rsp[MAXB];
    integer req_len, rsp_len;
    integer errors = 0;
    logic [5:0] req_tid;

    function automatic logic [63:0] keep_for(input integer n);
        logic [63:0] k = '0;
        for (int i = 0; i < 64; i++) k[i] = i < n;
        return k;
    endfunction

    function automatic logic [31:0] hdr32(input integer lsb_bits);
        integer o = lsb_bits / 8;
        return {rsp[o+3], rsp[o+2], rsp[o+1], rsp[o]};
    endfunction

    task automatic put32(input integer lsb_bits, input logic [31:0] v);
        integer o = lsb_bits / 8;
        for (int i = 0; i < 4; i++) req[o+i] = v[i*8 +: 8];
    endtask

    task automatic drive_request;
        integer total, beat, nbeats, n, i;
        logic fire;
        begin
            total = HB + req_len;
            nbeats = (total + 63) / 64;
            @(negedge aclk);
            for (beat = 0; beat < nbeats; beat++) begin
                while (($urandom % 100) < gap_pct) @(negedge aclk);
                n = total - beat * 64; if (n > 64) n = 64;
                axis_in.tdata = '0;
                for (i = 0; i < n; i++) axis_in.tdata[i*8 +: 8] = req[beat*64 + i];
                axis_in.tkeep = keep_for(n);
                axis_in.tid = req_tid;
                axis_in.tlast = (beat == nbeats - 1);
                axis_in.tvalid = 1'b1;
                // Handshake decided from values settled before the edge
                // (TB drives at negedge, DUT updates at posedge).
                forever begin
                    #1;
                    fire = axis_in.tready;
                    @(posedge aclk);
                    @(negedge aclk);
                    if (fire) break;
                end
                axis_in.tvalid = 1'b0;
                axis_in.tdata = '0;
                axis_in.tkeep = '0;
                axis_in.tlast = 1'b0;
            end
        end
    endtask

    task automatic collect_response(input integer idx);
        integer waited, lane, beats;
        logic done, gap, fire, o_last;
        logic [511:0] o_data; logic [63:0] o_keep; logic [5:0] o_tid;
        begin
            rsp_len = 0; waited = 0; done = 0; beats = 0; gap = 0;
            while (!done) begin
                @(negedge aclk);
                axis_out.tready = ($urandom % 100) >= stall_pct;
                #1;
                fire = axis_out.tvalid && axis_out.tready;
                o_data = axis_out.tdata; o_keep = axis_out.tkeep;
                o_last = axis_out.tlast; o_tid = axis_out.tid;
                @(posedge aclk);
                waited++;
                if (waited > 2000000) $fatal(1, "timeout record=%0d", idx);
                if (fire) begin
                    if (gap) begin
                        $display("ERROR record=%0d keep hole before last beat", idx);
                        errors++;
                    end
                    if (o_tid != (
`ifdef LOOPBACK
                        6'd0
`else
                        req_tid
`endif
                        )) begin
                        $display("ERROR record=%0d tid=%0d expected %0d", idx, o_tid, req_tid);
                        errors++;
                    end
                    if (!o_last && o_keep != '1) begin
                        $display("ERROR record=%0d non-final beat with partial keep %h", idx, o_keep);
                        errors++;
                    end
                    if (o_keep != keep_for($countones(o_keep))) begin
                        $display("ERROR record=%0d non-contiguous keep %h", idx, o_keep);
                        errors++;
                    end
                    for (lane = 0; lane < 64; lane++)
                        if (o_keep[lane] && rsp_len < MAXB) begin
                            rsp[rsp_len] = o_data[lane*8 +: 8];
                            rsp_len++;
                        end
                    beats++;
                    done = o_last;
                end
            end
            @(negedge aclk);
            axis_out.tready = 1'b0;
            $fwrite(rep_fd, "record=%0d response_beats=%0d record_bytes=%0d\n", idx, beats, rsp_len);
        end
    endtask

    task automatic check_header(input integer idx, input integer round_id, input integer seq);
        begin
            `define HCHK(name, got, exp) \
                if ((got) !== (exp)) begin \
                    $display("ERROR record=%0d header %s got=%h expected=%h", idx, name, got, exp); \
                    $fwrite(rep_fd, "record=%0d HEADER_MISMATCH %s got=%h expected=%h\n", idx, name, got, exp); \
                    errors++; \
                end
            `HCHK("record_bytes", rsp_len, HB + RESPONSE_BYTES)
            `HCHK("magic", hdr32(QSHELL_MAGIC_LSB), QSHELL_MAGIC)
            `HCHK("abi_version", rsp[QSHELL_ABI_VERSION_LSB/8], 8'(QSHELL_ABI_VERSION))
            `HCHK("record_class", rsp[QSHELL_RECORD_CLASS_LSB/8], QSHELL_CLASS_CORRECTION)
            `HCHK("flags", {rsp[QSHELL_FLAGS_LSB/8+1], rsp[QSHELL_FLAGS_LSB/8]}, QSHELL_FLAG_END_OF_ROUND)
            `HCHK("header_bytes", {rsp[QSHELL_HEADER_BYTES_LSB/8+1], rsp[QSHELL_HEADER_BYTES_LSB/8]}, 16'(HB))
            `HCHK("reserved", {rsp[QSHELL_RESERVED_LSB/8+1], rsp[QSHELL_RESERVED_LSB/8]}, 16'h0)
            `HCHK("payload_bytes", hdr32(QSHELL_PAYLOAD_BYTES_LSB), 32'(RESPONSE_BYTES))
            `HCHK("context_id", hdr32(QSHELL_CONTEXT_ID_LSB), 32'(context_id))
            `HCHK("round_id", hdr32(QSHELL_ROUND_ID_LSB), 32'(round_id))
            `HCHK("schema_id", hdr32(QSHELL_SCHEMA_ID_LSB), RESPONSE_SCHEMA)
            `HCHK("source_endpoint", hdr32(QSHELL_SOURCE_ENDPOINT_ID_LSB), 32'(endpoint))
            `HCHK("destination_endpoint", hdr32(QSHELL_DESTINATION_ENDPOINT_ID_LSB), 32'(source_ep))
            `HCHK("route_capability", hdr32(QSHELL_ROUTE_CAPABILITY_ID_LSB), 32'(capability))
            `HCHK("route_version", hdr32(QSHELL_ROUTE_VERSION_LSB), 32'(route_version))
            `HCHK("record_sequence", hdr32(QSHELL_RECORD_SEQUENCE_LSB), 32'h0)
            `undef HCHK
        end
    endtask

    function automatic integer hexval(input byte c);
        if (c >= "0" && c <= "9") return c - "0";
        if (c >= "a" && c <= "f") return c - "a" + 10;
        if (c >= "A" && c <= "F") return c - "A" + 10;
        return -1;
    endfunction

    // ---------------------------------------------------------------- main
    initial begin
        string line;
        integer idx, i, hi, lo, n, nchar;
        if (!$value$plusargs("input=%s", input_path)) $fatal(1, "missing +input=");
        if (!$value$plusargs("output=%s", output_path)) $fatal(1, "missing +output=");
        if (!$value$plusargs("report=%s", report_path)) $fatal(1, "missing +report=");
        void'($value$plusargs("endpoint=%d", endpoint));
        void'($value$plusargs("source=%d", source_ep));
        void'($value$plusargs("capability=%d", capability));
        void'($value$plusargs("context=%d", context_id));
        void'($value$plusargs("route_version=%d", route_version));
        void'($value$plusargs("seed=%d", seed));
        void'($value$plusargs("stall_pct=%d", stall_pct));
        void'($value$plusargs("gap_pct=%d", gap_pct));
        void'($value$plusargs("count=%d", max_records));
        trace = $test$plusargs("trace");
        void'($urandom(seed));
        in_fd = $fopen(input_path, "r");
        out_fd = $fopen(output_path, "w");
        rep_fd = $fopen(report_path, "w");
        if (in_fd == 0 || out_fd == 0 || rep_fd == 0) $fatal(1, "file open failed");
        $fwrite(rep_fd, "dut=%s request_bytes=%0d response_bytes=%0d endpoint=%0d source=%0d capability=%0d context=%0d seed=%0d stall_pct=%0d gap_pct=%0d\n",
`ifdef LOOPBACK
            "qshell_service_slot_0",
`else
            "helios_qshell_wrapper",
`endif
            REQUEST_BYTES, RESPONSE_BYTES, endpoint, source_ep, capability, context_id, seed, stall_pct, gap_pct);

        axis_in.tdata = '0; axis_in.tkeep = '0; axis_in.tid = '0;
        axis_in.tlast = 1'b0; axis_in.tvalid = 1'b0;
        axis_out.tready = 1'b0;
        repeat (8) @(posedge aclk);
        @(negedge aclk) aresetn = 1'b1;
        repeat (16) @(posedge aclk);

        idx = 0;
        while (idx < max_records && $fgets(line, in_fd)) begin
            // strip, skip comments/blank lines
            nchar = 0;
            for (i = 0; i < line.len(); i++) if (hexval(line[i]) >= 0) nchar++;
            if (line.len() == 0 || line[0] == "#" || nchar == 0) continue;
            if (nchar % 2 != 0) $fatal(1, "odd hex digit count on record %0d", idx);
            n = 0; hi = -1;
            for (i = 0; i < line.len(); i++) begin
                lo = hexval(line[i]);
                if (lo < 0) continue;
                if (hi < 0) hi = lo;
                else begin req[HB + n] = 8'(hi * 16 + lo); n++; hi = -1; end
            end
            req_len = n;
            if (req_len != REQUEST_BYTES)
                $fatal(1, "record %0d has %0d payload bytes, region expects %0d", idx, req_len, REQUEST_BYTES);
            for (i = 0; i < HB; i++) req[i] = 8'h00;
            put32(QSHELL_MAGIC_LSB, QSHELL_MAGIC);
            req[QSHELL_ABI_VERSION_LSB/8] = 8'(QSHELL_ABI_VERSION);
            req[QSHELL_RECORD_CLASS_LSB/8] = QSHELL_CLASS_SYNDROME;
            req[QSHELL_FLAGS_LSB/8] = QSHELL_FLAG_END_OF_ROUND[7:0];
            req[QSHELL_HEADER_BYTES_LSB/8] = 8'(HB);
            put32(QSHELL_PAYLOAD_BYTES_LSB, 32'(req_len));
            put32(QSHELL_CONTEXT_ID_LSB, 32'(context_id));
            put32(QSHELL_ROUND_ID_LSB, 32'(idx));
            put32(QSHELL_SCHEMA_ID_LSB, REQUEST_SCHEMA);
            put32(QSHELL_SOURCE_ENDPOINT_ID_LSB, 32'(source_ep));
            put32(QSHELL_DESTINATION_ENDPOINT_ID_LSB, 32'(endpoint));
            put32(QSHELL_ROUTE_CAPABILITY_ID_LSB, 32'(capability));
            put32(QSHELL_ROUTE_VERSION_LSB, 32'(route_version));
            put32(QSHELL_RECORD_SEQUENCE_LSB, 32'(idx + 1)); // must be zeroed in the response
            req_tid = 6'((idx * 7 + 5) % 64);

            fork
                drive_request();
                collect_response(idx);
            join
            check_header(idx, idx, idx + 1);
            for (i = HB; i < rsp_len; i++) $fwrite(out_fd, "%02x", rsp[i]);
            $fwrite(out_fd, "\n");
            idx++;
        end
        repeat (64) @(posedge aclk);
        if (axis_out.tvalid) begin
            $display("ERROR trailing output beat after last record");
            errors++;
        end
        if (total_stalls == 0) begin
            $display("ERROR output backpressure was never exercised");
            errors++;
        end
        $fwrite(rep_fd, "records=%0d header_errors=%0d output_stall_cycles=%0d\n", idx, errors, total_stalls);
        $fclose(out_fd); $fclose(rep_fd); $fclose(in_fd);
        if (errors != 0) $fatal(1, "RECORD_TB_FAIL records=%0d errors=%0d", idx, errors);
        $display("RECORD_TB_DONE records=%0d stall_cycles=%0d", idx, total_stalls);
        $finish;
    end
endmodule
