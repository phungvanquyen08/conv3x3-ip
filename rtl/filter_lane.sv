`timescale 1ns/1ps
// One output channel. All active channels consume the same raster window.
module filter_lane (
    input logic clk, resetn, advance, window_valid,
    input logic [7:0] window_pos,
    input logic [71:0] taps, weights,
    input logic signed [31:0] bias,
    input logic [4:0] shift,
    output logic valid, last,
    output logic [7:0] data
);
    logic mac_valid, quant_valid;
    logic [7:0] mac_pos, quant_pos, quant_value;
    logic signed [18:0] acc;

    conv_mac9 mac_i (
        .clk(clk), .resetn(resetn), .advance(advance), .in_valid(window_valid), .in_pos(window_pos),
        .taps(taps), .weights(weights), .out_valid(mac_valid), .out_pos(mac_pos), .acc(acc)
    );
    relu_requant quant_i (
        .clk(clk), .resetn(resetn), .advance(advance), .in_valid(mac_valid), .in_pos(mac_pos),
        .acc(acc), .bias(bias), .shift(shift), .out_valid(quant_valid),
        .out_pos(quant_pos), .value(quant_value)
    );
    maxpool2x2 pool_i (
        .clk(clk), .resetn(resetn), .advance(advance), .in_valid(quant_valid), .row(quant_pos[7:4]),
        .col(quant_pos[3:0]), .value(quant_value), .out_valid(valid),
        .out_last(last), .pooled(data)
    );
endmodule
