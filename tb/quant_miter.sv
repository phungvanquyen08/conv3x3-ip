`timescale 1ns/1ps
// Reference uses a wider add before the shift. Compare the actual two-stage RTL.
// Both paths use the shift present in stage 2 (stable for a frame at the IP level).
module quant_miter(
    input wire clk,resetn,in_valid,advance,
    input wire [7:0] in_pos,
    input wire signed [18:0] acc,
    input wire signed [31:0] bias,
    input wire [4:0] shift,
    output wire mismatch
);
    wire out_valid;
    wire [7:0] out_pos,value;
    relu_requant dut(.*);
    reg signed [32:0] sum;
    reg [7:0] pos1,pos2,expected;
    reg v1,v2;
    wire [33:0] addend = shift == 0 ? 0 : (34'd1 << (shift-1));
    wire [33:0] quotient = ({1'b0,sum} + addend) >> shift;
    always @(posedge clk) begin
        if (!resetn) begin
            v1 <= 0;
            v2 <= 0;
        end else if (advance) begin
            v1 <= in_valid;
            v2 <= v1;
            pos1 <= in_pos;
            pos2 <= pos1;
            sum <= $signed(acc) + $signed(bias);
            expected <= sum[32] ? 8'd0 : (quotient > 127 ? 8'd127 : quotient[7:0]);
        end
    end
    assign mismatch = (v2 != out_valid) || (v2 && ({pos2,expected}!={out_pos,value}));
endmodule
