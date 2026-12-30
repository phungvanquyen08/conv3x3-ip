`timescale 1ns/1ps
// Raster order, stride 1, valid padding. Tap 0 occupies the least significant byte.
module window3x3 (
    input logic clk, resetn, advance, clear, pixel_valid,
    input logic [3:0] row, col,
    input logic [7:0] pixel,
    output logic window_valid,
    output logic [3:0] out_row, out_col,
    output logic [71:0] taps
);
    logic [7:0] previous [0:15], older [0:15];
    logic [7:0] left2 [0:2], left1 [0:2];
    wire [7:0] column [0:2];
    assign column[0] = older[col];
    assign column[1] = previous[col];
    assign column[2] = pixel;

    always_ff @(posedge clk) begin
        if (!resetn || clear)
            window_valid <= 0;
        else if (advance)
            window_valid <= pixel_valid && row >= 2 && col >= 2;
    end

    always_ff @(posedge clk) begin
        if (advance && pixel_valid) begin
            older[col] <= previous[col];
            previous[col] <= pixel;
            for (int r = 0; r < 3; r++) begin
                taps[24*r +: 24] <= {column[r], left1[r], left2[r]};
                left2[r] <= left1[r];
                left1[r] <= column[r];
            end
            out_row <= row - 4'd2;
            out_col <= col - 4'd2;
        end
    end
endmodule
