// Observational simulation instrumentation, excluded from USER synthesis.
// Boundary: first AXIS request-beat handshake through final AXIS response-beat
// handshake (tlast); inclusive edge count. No CLI polling/time inference.
`ifndef SYNTHESIS
reg [63:0] sim_clock_cycle = 0;
reg [63:0] sim_service_start = 0;
reg [63:0] sim_service_cycles = 0;
reg [63:0] sim_core_start = 0;
reg [63:0] sim_core_service_cycles = 0;
reg [31:0] sim_kernel_cycles = 0;
reg sim_kernel_low16_overflow = 0;
reg [31:0] sim_completed_requests = 0;
reg sim_service_active = 0;
reg sim_core_active = 0;
reg [31:0] sim_response_bytes = 0;
always @(posedge aclk) begin
    if(reset) begin
        sim_clock_cycle <= 0;
        sim_service_active <= 0;
        sim_core_active <= 0;
        sim_completed_requests <= 0;
        sim_response_bytes <= 0;
        sim_service_cycles <= 0;
        sim_core_service_cycles <= 0;
        sim_kernel_cycles <= 0;
        sim_kernel_low16_overflow <= 0;
    end else begin
        sim_clock_cycle <= sim_clock_cycle + 1;
        if(axis_in.tvalid && axis_in.tready && !sim_service_active) begin
            sim_service_start <= sim_clock_cycle;
            sim_service_active <= 1;
        end
        if(helios_input_valid && helios_input_ready && !sim_core_active) begin
            sim_core_start <= sim_clock_cycle;
            sim_core_active <= 1;
        end
        if(helios_output_valid && helios_output_ready) begin
            sim_response_bytes <= sim_response_bytes + 1;
            if(sim_response_bytes == 1157) begin
                sim_core_service_cycles <= sim_clock_cycle - sim_core_start + 1;
                sim_kernel_cycles <= helios_core.controller.cycle_counter;
                sim_kernel_low16_overflow <= |helios_core.controller.cycle_counter[31:16];
                sim_core_active <= 0;
            end
        end
        if(axis_out.tvalid && axis_out.tready && axis_out.tlast) begin
            if(!sim_service_active) $fatal(1,"response without active service request");
            sim_service_cycles <= sim_clock_cycle - sim_service_start + 1;
            sim_completed_requests <= sim_completed_requests + 1;
            sim_service_active <= 0;
            sim_response_bytes <= 0;
        end
    end
end
`endif
