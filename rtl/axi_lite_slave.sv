`timescale 1ns/1ps
// Single outstanding transaction per direction. Address and payload may arrive independently.
module axi_lite_slave (
    input logic clk, resetn,
    input logic [11:0] awaddr,
    input logic awvalid, wvalid, bready, arvalid, rready,
    input logic [31:0] wdata,
    input logic [3:0] wstrb,
    output logic awready, wready, bvalid, arready, rvalid,
    output logic [1:0] bresp, rresp,
    output logic [31:0] rdata,
    output logic write_fire,
    output logic [11:0] write_addr,
    output logic [31:0] write_data,
    output logic [3:0] write_strb,
    input logic write_error, read_error,
    input logic [31:0] read_data
);
    logic have_addr, have_data;
    assign awready = resetn && !have_addr && !bvalid;
    assign wready = resetn && !have_data && !bvalid;
    assign arready = resetn && !rvalid;
    // Only buffer a half transaction that must wait for its partner.
    // AXI outputs depend on registered state, never on incoming VALID.
    logic [11:0] saved_addr;
    logic [31:0] saved_data;
    logic [3:0] saved_strb;
    assign write_addr = have_addr ? saved_addr : awaddr;
    assign write_data = have_data ? saved_data : wdata;
    assign write_strb = have_data ? saved_strb : wstrb;
    assign write_fire = resetn && !bvalid && (have_addr || awvalid) && (have_data || wvalid);
    always_ff @(posedge clk) begin
        if (!resetn) begin
            have_addr <= 0; have_data <= 0; bvalid <= 0; rvalid <= 0;
            bresp <= 0; rresp <= 0; rdata <= 0;
        end else begin
            if (awvalid && awready) begin
                saved_addr <= awaddr;
                have_addr <= 1;
            end
            if (wvalid && wready) begin
                saved_data <= wdata;
                saved_strb <= wstrb;
                have_data <= 1;
            end
            if (write_fire) begin
                have_addr <= 0; have_data <= 0; bvalid <= 1;
                bresp <= write_error ? 2'b10 : 2'b00;
            end else if (bvalid && bready) bvalid <= 0;
            if (arvalid && arready) begin
                rvalid <= 1;
                rdata <= read_error ? 32'd0 : read_data;
                rresp <= read_error ? 2'b10 : 2'b00;
            end else if (rvalid && rready) rvalid <= 0;
        end
    end
endmodule
