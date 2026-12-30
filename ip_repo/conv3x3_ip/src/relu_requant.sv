`timescale 1ns/1ps
module relu_requant (
    input logic clk, resetn, advance, in_valid,
    input logic [7:0] in_pos,
    input logic signed [18:0] acc,
    input logic signed [31:0] bias,
    input logic [4:0] shift,
    output logic out_valid,
    output logic [7:0] out_pos, value
);
    logic signed [32:0] biased;
    logic [7:0] pos;
    logic valid;
    // Append a fractional zero. After shifting, bit 0 is the round bit,
    // including shift==0. Preserve the carry when 127 rounds up to 128.
    wire [32:0] aligned = {biased[31:0],1'b0} >> shift;
    wire [7:0] rounded = {1'b0,aligned[7:1]} + {7'd0,aligned[0]};
    wire saturate = (|aligned[32:8]) || rounded[7];
    wire [7:0] scaled = biased[32] ? 8'd0 : (saturate ? 8'd127 : rounded);
    always_ff @(posedge clk) begin
        if (!resetn) begin
            valid <= 0;
            out_valid <= 0;
        end else if (advance) begin
            valid <= in_valid;
            out_valid <= valid;
        end
    end

    always_ff @(posedge clk) begin
        if (advance) begin
            if (in_valid) begin
                biased <= $signed({bias[31],bias}) + $signed({{14{acc[18]}},acc});
                pos <= in_pos;
            end
            if (valid) begin
                out_pos <= pos;
                value <= scaled;
            end
        end
    end
endmodule
