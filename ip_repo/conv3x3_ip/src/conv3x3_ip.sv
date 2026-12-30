`timescale 1ns/1ps
module conv3x3_ip #(parameter integer LANES = 1) (
    input logic s_axi_aclk, s_axi_aresetn,
    input logic [11:0] s_axi_awaddr, s_axi_araddr,
    input logic [2:0] s_axi_awprot, s_axi_arprot,
    input logic s_axi_awvalid, s_axi_wvalid, s_axi_bready, s_axi_arvalid, s_axi_rready,
    input logic [31:0] s_axi_wdata,
    input logic [3:0] s_axi_wstrb,
    output logic s_axi_awready, s_axi_wready, s_axi_bvalid, s_axi_arready, s_axi_rvalid,
    output logic [1:0] s_axi_bresp, s_axi_rresp,
    output logic [31:0] s_axi_rdata
);
    // This standalone peripheral treats all AXI protection classes alike.
    wire _unused_protection = &{1'b0,s_axi_awprot,s_axi_arprot};
    if (LANES != 1 && LANES != 4) begin : invalid_lanes
        initial $fatal(1,"LANES must be 1 or 4");
    end
    localparam logic [11:0] CTRL=12'h000, STATUS=12'h004, CYCLES=12'h01c,
                            ID=12'h020, CAP=12'h024;
    localparam logic [5:0] SHIFT=6'h08, BIAS=6'h0c, W0=6'h10, W1=6'h14, W2=6'h18;
    logic wr, we_error, rd_error, start, busy, done, out_we, parallel;
    logic [11:0] wa;
    logic [31:0] wd, rd, cycles;
    logic [3:0] strobe;
    logic [LANES*5-1:0] shift;
    logic [LANES*32-1:0] bias;
    logic [LANES*72-1:0] weights;
    logic [31:0] frame [0:63];
    logic [31:0] result [0:12];
    logic [7:0] pixaddr;
    wire _unused_pixel_ready;
    logic [LANES*8-1:0] out_data;
    logic [5:0] out_addr;
    wire [7:0] pixel = frame[pixaddr[7:2]][8*pixaddr[1:0] +: 8];
    wire frame_write = wa[11:8] == 4'h1;
    wire [11:0] ra = s_axi_araddr;
    wire result_read = ra >= 12'h200 && ra <= 12'h230;
    // The first channel is shared by the legacy and HWC result views.
    wire [3:0] result_index = ra[8] ? ra[7:4] : ra[5:2];
    wire [31:0] result_word = result[result_index];
    wire [31:0] parallel_read_data;
    wire [31:0] command = wd & {{8{strobe[3]}},{8{strobe[2]}},{8{strobe[1]}},{8{strobe[0]}}};
    wire abort_cmd = wr && wa == CTRL && command == 32'd4;
    wire core_resetn = s_axi_aresetn && !abort_cmd;

    function automatic logic config_address(input logic [11:0] addr);
        config_address = addr[11:8] == 0 && (LANES == 4 || addr[7:6] == 0)
                      && addr[5:0] >= SHIFT && addr[5:0] <= W2 && addr[1:0] == 0;
    endfunction

    axi_lite_slave bus_i(
        .clk(s_axi_aclk), .resetn(s_axi_aresetn), .awaddr(s_axi_awaddr),
        .awvalid(s_axi_awvalid), .wvalid(s_axi_wvalid), .bready(s_axi_bready),
        .arvalid(s_axi_arvalid), .rready(s_axi_rready), .wdata(s_axi_wdata), .wstrb(s_axi_wstrb),
        .awready(s_axi_awready), .wready(s_axi_wready), .bvalid(s_axi_bvalid),
        .arready(s_axi_arready), .rvalid(s_axi_rvalid), .bresp(s_axi_bresp),
        .rresp(s_axi_rresp), .rdata(s_axi_rdata), .write_fire(wr), .write_addr(wa),
        .write_data(wd), .write_strb(strobe), .write_error(we_error),
        .read_error(rd_error), .read_data(rd)
    );
    always_comb begin
        we_error = wa[1:0] != 0 || (busy && !abort_cmd);
        if (wa == CTRL) begin
            case (command)
                0, 1, 4: ;  // zero is a WSTRB-safe no-op
                3: if (LANES != 4) we_error = 1;
                default: we_error = 1;
            endcase
        end else if (config_address(wa)) begin
            if (wa[5:0] == SHIFT && strobe[0] && wd[7:5] != 0) we_error = 1;
        end else if (!frame_write) we_error = 1;
    end
    assign start = wr && !we_error && wa == CTRL && strobe[0] && wd[0];
    always_ff @(posedge s_axi_aclk) begin
        if (wr && !we_error && frame_write)
            for (int i=0; i<4; i++)
                if (strobe[i]) frame[wa[7:2]][8*i +: 8] <= wd[8*i +: 8];
        for (int b=0; b<4; b++)
            if (core_resetn && out_we && out_addr[1:0] == 2'(b))
                result[out_addr[5:2]][8*b +: 8] <= out_data[7:0];
    end

    // Separate write enables avoid a dynamic wide bit-select in the register file.
    for (genvar k=0; k<LANES; k++) begin : cfg
        always_ff @(posedge s_axi_aclk) begin
            if (!s_axi_aresetn) begin
                weights[72*k +: 72] <= 0;
                bias[32*k +: 32] <= 0;
                shift[5*k +: 5] <= 0;
            end else if (wr && !we_error && config_address(wa) && wa[7:6] == k) begin
                for (int i=0; i<4; i++) begin
                    if (strobe[i]) begin
                        case (wa[5:0])
                            W0: weights[72*k+8*i +: 8] <= wd[8*i +: 8];
                            W1: weights[72*k+32+8*i +: 8] <= wd[8*i +: 8];
                            BIAS: bias[32*k+8*i +: 8] <= wd[8*i +: 8];
                            default: ;
                        endcase
                    end
                end
                if (wa[5:0] == W2 && strobe[0]) weights[72*k+64 +: 8] <= wd[7:0];
                if (wa[5:0] == SHIFT && strobe[0]) shift[5*k +: 5] <= wd[4:0];
            end
        end
    end
    if (LANES == 4) begin : packed_output
        // Only channels 1..3 consume extra storage.
        logic [23:0] bank [0:63];
        always_ff @(posedge s_axi_aclk)
            if (core_resetn && out_we && parallel) bank[out_addr] <= out_data[31:8];
        assign parallel_read_data = {bank[ra[7:2]],result_word[8*ra[3:2] +: 8]};
    end else begin : small_output
        assign parallel_read_data = 0;
    end

    always_comb begin
        rd_error = ra[1:0] != 0;
        rd = 0;
        case (ra)
            CTRL: rd = 0;
            STATUS: rd = {30'd0,done,busy};
            CYCLES: rd = cycles;
            ID: rd = 32'h43335831;
            CAP: rd = LANES;
            default: begin
                if (config_address(ra)) begin
                    for (int k=0; k<LANES; k++) begin
                        if (int'(ra[7:6]) == k) begin
                            case (ra[5:0])
                                SHIFT: rd = {27'd0,shift[5*k +: 5]};
                                BIAS: rd = bias[32*k +: 32];
                                W0: rd = weights[72*k +: 32];
                                W1: rd = weights[72*k+32 +: 32];
                                W2: rd = {24'd0,weights[72*k+64 +: 8]};
                                default: rd_error = 1;
                            endcase
                        end
                    end
                end else if (result_read && done) begin
                    rd = (ra == 12'h230) ? {24'd0,result_word[7:0]} : result_word;
                end else if (ra >= 12'h300 && ra <= 12'h3c0 && parallel && done)
                    rd = parallel_read_data;
                else rd_error = 1;
            end
        endcase
    end
    conv3x3_core #(.LANES(LANES)) core_i(
        .clk(s_axi_aclk), .resetn(core_resetn), .start(start), .parallel(wd[1]), .pixel(pixel),
        .parallel_active(parallel), .pixel_valid(1'b1), .wr_ready(1'b1),
        .pixel_ready(_unused_pixel_ready),
        .weights(weights), .bias(bias), .shift(shift), .pixel_addr(pixaddr),
        .busy(busy), .done(done), .cycles(cycles), .wr_valid(out_we), .wr_addr(out_addr),
        .wr_data(out_data)
    );
endmodule
