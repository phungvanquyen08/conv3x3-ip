`timescale 1ns/1ps
module maxpool2x2 (
    input logic clk, resetn, advance, in_valid,
    input logic [3:0] row, col,
    input logic [7:0] value,
    output logic out_valid, out_last,
    output logic [7:0] pooled
);
    logic [7:0] left, above [0:6];
    wire [7:0] pair_max = left > value ? left : value;
    always_ff @(posedge clk) begin
        if (!resetn) begin
            out_valid <= 0;
            out_last <= 0;
        end else if (advance) begin
            out_valid <= in_valid && row[0] && col[0];
            out_last <= in_valid && row == 13 && col == 13;
        end
    end

    always_ff @(posedge clk) begin
        if (advance && in_valid) begin
            if (!col[0]) left <= value;
            else if (!row[0]) above[col[3:1]] <= pair_max;
            else pooled <= above[col[3:1]] > pair_max ? above[col[3:1]] : pair_max;
        end
    end
endmodule
