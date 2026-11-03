`timescale 1ns/1ps
module circuit_serializer_framing_tb;
    reg clk=0,reset=1,original_valid=0,adapted_valid=0;
    always #2 clk=~clk;
    wire original_ready,adapted_ready,original_out_valid,adapted_out_valid;
    wire [7:0] original_byte,adapted_byte;
    integer original_count=0,adapted_count=0;
    serializer #(.HUB_FIFO_WIDTH(602),.HUB_FIFO_PHYSICAL_WIDTH(8)) original (
        .clk(clk),.reset(reset),.wide_fifo_data((602'b1<<601)|602'b1),
        .wide_fifo_valid(original_valid),.wide_fifo_ready(original_ready),
        .narrow_fifo_valid(original_out_valid),.narrow_fifo_ready(1'b1),.narrow_fifo_data(original_byte));
    serializer #(.HUB_FIFO_WIDTH(616),.HUB_FIFO_PHYSICAL_WIDTH(8)) adapted (
        .clk(clk),.reset(reset),.wide_fifo_data((616'b1<<615)|616'b1),
        .wide_fifo_valid(adapted_valid),.wide_fifo_ready(adapted_ready),
        .narrow_fifo_valid(adapted_out_valid),.narrow_fifo_ready(1'b1),.narrow_fifo_data(adapted_byte));
    always @(posedge clk) if(!reset) begin
        if(original_out_valid) begin
            if(original_byte !== (original_count==0 ? 8'h80 : original_count==75 ? 8'h40 : 8'h00))
                $fatal(1,"original serializer byte%0d=%02x",original_count,original_byte);
            original_count=original_count+1;
        end
        if(adapted_out_valid) begin
            if(adapted_byte !== (adapted_count==0 ? 8'h80 : adapted_count==76 ? 8'h01 : 8'h00))
                $fatal(1,"adapted serializer byte%0d=%02x",adapted_count,adapted_byte);
            adapted_count=adapted_count+1;
        end
    end
    initial begin
        repeat(4) @(negedge clk);
        reset=0;original_valid=1;adapted_valid=1;
        @(negedge clk);
        original_valid=0;adapted_valid=0;
        repeat(85) @(negedge clk);
        if(original_count!=76 || adapted_count!=77) $fatal(1,"incorrect plane byte count");
        $display("CIRCUIT_SERIALIZER_FRAMING_PASS original602bits76bytes_lowpad6 adapted616bits77bytes_lowpad0");
        $finish;
    end
endmodule
