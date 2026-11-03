`timescale 1ns/1ps
module observer_controller_probe;
    reg [31:0] cycle_counter=32'd7;
endmodule
module observer_core_probe;
    observer_controller_probe controller();
endmodule
module circuit_service_observer_tb;
    reg aclk=0,reset=1;
    always #2 aclk=~aclk;
    typedef struct packed {bit tvalid,tready,tlast;} stream_probe;
    stream_probe axis_in,axis_out;
    reg helios_input_valid=0,helios_input_ready=1;
    reg helios_output_valid=0,helios_output_ready=1;
    observer_core_probe helios_core();
    `include "circuit_service_observer.svh"
    reg [63:0] axis_start,core_start,core_expected,axis_expected;
    initial begin
        axis_in='0;axis_out='0;
        repeat(4) @(negedge aclk);
        reset=0;
        repeat(2) begin
            @(negedge aclk);
            axis_start=sim_clock_cycle;
            axis_in.tvalid=1;axis_in.tready=1;
            @(negedge aclk);
            axis_in.tvalid=0;
            @(negedge aclk);
            core_start=sim_clock_cycle;
            helios_input_valid=1;
            @(negedge aclk);
            helios_input_valid=0;
            repeat(3) @(negedge aclk);
            helios_output_valid=1;
            repeat(1158) @(negedge aclk);
            helios_output_valid=0;
            core_expected=sim_clock_cycle-core_start;
            if(sim_core_service_cycles!==core_expected || sim_kernel_cycles!==7 || sim_kernel_low16_overflow!==0)
                $fatal(1,"core/algorithm observer mismatch got%0d expected%0d",sim_core_service_cycles,core_expected);
            repeat(4) @(negedge aclk);
            axis_out.tvalid=1;axis_out.tready=1;axis_out.tlast=1;
            @(negedge aclk);
            axis_out.tvalid=0;
            axis_expected=sim_clock_cycle-axis_start;
            if(sim_service_cycles!==axis_expected || sim_service_active!==0 || sim_response_bytes!==0)
                $fatal(1,"AXIS observer mismatch got%0d expected%0d",sim_service_cycles,axis_expected);
        end
        if(sim_completed_requests!==2) $fatal(1,"observer transaction count mismatch");
        $display("SERVICE_OBSERVER_PASS inclusive_AXIS=%0d inclusive_core=%0d kernel=%0d requests=%0d",sim_service_cycles,sim_core_service_cycles,sim_kernel_cycles,sim_completed_requests);
        $finish;
    end
endmodule
