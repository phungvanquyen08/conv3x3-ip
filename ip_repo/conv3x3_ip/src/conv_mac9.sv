`timescale 1ns/1ps
// Pipeline: nine signed products, three partial sums, final sum.
// Sum of nine int8 products fits in signed 19 bits; partial sums use 19 bits too.
module conv_mac9 (
    input logic clk, resetn, advance,
    input logic in_valid,
    input logic [7:0] in_pos,
    input logic [71:0] taps, weights,
    output logic out_valid,
    output logic [7:0] out_pos,
    output logic signed [18:0] acc
);
    logic signed [15:0] product [0:8];
    logic signed [18:0] partial [0:2];
    logic v1, v2;
    logic [7:0] pos1, pos2;

    function automatic logic signed [18:0] extend16(input logic signed [15:0] x);
        extend16 = {{3{x[15]}}, x};
    endfunction

    always_ff @(posedge clk) begin
        if (!resetn)
            {out_valid,v2,v1} <= '0;
        else if (advance)
            {out_valid,v2,v1} <= {v2,v1,in_valid};
    end

    always_ff @(posedge clk) begin
        if (advance) begin
            if (in_valid) begin
                pos1 <= in_pos;
                for (int i = 0; i < 9; i++)
                    product[i] <= $signed(taps[8*i +: 8]) * $signed(weights[8*i +: 8]);
            end
            if (v1) begin
                pos2 <= pos1;
                for (int g = 0; g < 3; g++)
                    partial[g] <= extend16(product[3*g]) + extend16(product[3*g+1])
                                + extend16(product[3*g+2]);
            end
            if (v2) begin
                out_pos <= pos2;
                acc <= partial[0] + partial[1] + partial[2];
            end
        end
    end
endmodule
