`timescale 1ns/1ps
// Local ready/valid pixel stream. One accepted start consumes 256 pixels.
// Hold weights, bias and shift stable until done. Parallel mode is sampled at start.
// A blocked output freezes every stage, including the window and both counters
// for spatial positions. The elapsed-time counter still counts wall clocks.
module conv3x3_core #(parameter integer LANES = 1) (
    input logic clk, resetn, start, parallel,
    input logic [7:0] pixel,
    input logic pixel_valid, wr_ready,
    output logic pixel_ready, parallel_active,
    input logic [LANES*72-1:0] weights,
    input logic [LANES*32-1:0] bias,
    input logic [LANES*5-1:0] shift,
    output logic [7:0] pixel_addr,
    output logic busy, done,
    output logic [31:0] cycles,
    output logic wr_valid,
    output logic [5:0] wr_addr,
    output logic [LANES*8-1:0] wr_data
);
    if (LANES != 1 && LANES != 4) begin : invalid_lanes
        initial $fatal(1,"LANES must be 1 or 4");
    end
    logic feeding, window_valid, last;
    wire advance = !wr_valid || wr_ready;
    assign pixel_ready = resetn && feeding && advance;
    wire pixel_fire = pixel_ready && pixel_valid;
    logic [LANES-1:0] lane_valid, lane_last;
    wire accept_start = start && !busy;
    logic [71:0] taps;
    logic [7:0] window_pos;
    window3x3 window_i (
        .clk(clk), .resetn(resetn), .advance(advance), .clear(accept_start), .pixel_valid(feeding && pixel_valid),
        .row(pixel_addr[7:4]), .col(pixel_addr[3:0]), .pixel(pixel),
        .window_valid(window_valid), .out_row(window_pos[7:4]),
        .out_col(window_pos[3:0]), .taps(taps)
    );
    for (genvar k=0; k<LANES; k++) begin : channels
        filter_lane lane_i (
            .clk(clk), .resetn(resetn), .advance(advance),
            .window_valid(window_valid && (k == 0 || parallel_active)),
            .window_pos(window_pos), .taps(taps), .weights(weights[k*72 +: 72]),
            .bias(bias[k*32 +: 32]), .shift(shift[k*5 +: 5]),
            .valid(lane_valid[k]), .last(lane_last[k]), .data(wr_data[k*8 +: 8])
        );
    end
    // Parallel channels have identical latency. Commit only on a complete tuple.
    assign wr_valid = resetn && busy && (parallel_active ? &lane_valid : lane_valid[0]);
    assign last = parallel_active ? &lane_last : lane_last[0];

    always_ff @(posedge clk) begin
        if (!resetn) begin
            parallel_active <= 0;
            feeding <= 0; busy <= 0; done <= 0;
            cycles <= 0; pixel_addr <= 0; wr_addr <= 0;
        end else if (accept_start) begin
            parallel_active <= (LANES == 4) && parallel;
            feeding <= 1; busy <= 1; done <= 0;
            cycles <= 0; pixel_addr <= 0; wr_addr <= 0;
        end else if (busy) begin
            cycles <= cycles + 1;
            if (pixel_fire) begin
                pixel_addr <= pixel_addr + 1'b1;
                if (pixel_addr == 255) feeding <= 0;
            end
            if (wr_valid && wr_ready) begin
                wr_addr <= wr_addr + 1'b1;
                if (last) begin
                    done <= 1;
                    busy <= 0;
                end
            end
        end
    end
endmodule
