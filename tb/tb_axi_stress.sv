`timescale 1ns/1ps
// Direct AXI endpoint test. Independent AW, W and AR streams with finite
// backpressure bursts. The scoreboard pairs requests strictly in acceptance order.
module tb_axi_stress;
    logic clk=0, resetn=0;
    always #5 clk=!clk;
    logic [11:0] awaddr, araddr, addr;
    logic [31:0] wdata, data, rdata;
    logic [3:0] wstrb, strb;
    logic awvalid, wvalid, arvalid, bready, rready;
    logic awready, wready, arready, bvalid, rvalid, wr;
    logic [1:0] bresp, rresp;
    wire write_error=addr[2] ^ data[16];
    wire read_error=araddr[2];
    wire [31:0] read_data={8'hba,araddr,~araddr};
    axi_lite_slave dut(
        .clk(clk),.resetn(resetn),.awaddr(awaddr),.awvalid(awvalid),.wvalid(wvalid),
        .bready(bready),.arvalid(arvalid),.rready(rready),.wdata(wdata),.wstrb(wstrb),
        .awready(awready),.wready(wready),.bvalid(bvalid),.arready(arready),.rvalid(rvalid),
        .bresp(bresp),.rresp(rresp),.rdata(rdata),.write_fire(wr),.write_addr(addr),
        .write_data(data),.write_strb(strb),.write_error(write_error),
        .read_error(read_error),.read_data(read_data)
    );
    assert property (@(posedge clk) disable iff (!resetn)
        bvalid && !bready |=> bvalid && $stable(bresp));
    assert property (@(posedge clk) disable iff (!resetn)
        rvalid && !rready |=> rvalid && $stable({rresp,rdata}));

    logic held_aw=0,held_w=0,expect_b=0,expect_r=0;
    logic [11:0] saved_aw;
    logic [31:0] saved_w,expected_read;
    logic [3:0] saved_mask;
    logic [1:0] expected_bresp, expected_rresp;
    bit got_aw,got_w,got_ar;
    int writes=0,reads=0,stalls_b=0,stalls_r=0,resets=0;
    int first_aw=0,first_w=0,same=0;
    always @(posedge clk) begin
        got_aw=awvalid && awready;
        got_w=wvalid && wready;
        got_ar=arvalid && arready;
        if (!resetn) begin
            held_aw=0; held_w=0; expect_b=0; expect_r=0;
            if (wr || got_aw || got_w || got_ar) $fatal(1,"transfer during reset");
            resets++;
        end else begin
            if (expect_b!==bvalid || expect_r!==rvalid) $fatal(1,"response accounting");
            if (bvalid && bresp!==expected_bresp) $fatal(1,"B payload");
            if (rvalid && {rresp,rdata}!=={expected_rresp,expected_read}) $fatal(1,"R payload");
            if (bvalid && bready) begin expect_b=0; writes++; end
            if (rvalid && rready) begin expect_r=0; reads++; end
            if (bvalid && !bready) stalls_b++;
            if (rvalid && !rready) stalls_r++;
            if (!held_aw && !held_w) begin
                if (got_aw && got_w) same++;
                else if (got_aw) first_aw++;
                else if (got_w) first_w++;
            end
            if (got_aw) begin
                if (held_aw) $fatal(1,"extra AW");
                held_aw=1; saved_aw=awaddr;
            end
            if (got_w) begin
                if (held_w) $fatal(1,"extra W");
                held_w=1; saved_w=wdata; saved_mask=wstrb;
            end
            if (wr !== (held_aw && held_w)) $fatal(1,"commit without request pair");
            if (wr) begin
                if ({addr,data,strb}!=={saved_aw,saved_w,saved_mask} || expect_b)
                    $fatal(1,"write pair corrupted");
                expect_b=1;
                expected_bresp=(saved_aw[2]^saved_w[16]) ? 2 : 0;
                held_aw=0; held_w=0;
            end
            if (got_ar) begin
                if (expect_r) $fatal(1,"extra AR");
                expect_r=1;
                expected_rresp=araddr[2] ? 2 : 0;
                expected_read=araddr[2] ? 0 : {8'hba,araddr,~araddr};
            end
        end
    end
    logic [31:0] random_state=32'h88024a1b;
    function automatic logic [31:0] draw();
        random_state=random_state^(random_state<<13);
        random_state=random_state^(random_state>>17);
        random_state=random_state^(random_state<<5);
        return random_state;
    endfunction
    initial begin
        awvalid=0; wvalid=0; arvalid=0; bready=0; rready=0;
        for (int i=0;i<100000;i++) begin
            @(negedge clk);
            if (!resetn || got_aw) awvalid=0;
            if (!resetn || got_w) wvalid=0;
            if (!resetn || got_ar) arvalid=0;
            resetn=(i%997)!=0;
            if (!resetn) begin
                awvalid=0; wvalid=0; arvalid=0;
            end else begin
                if (!awvalid && draw()%3==0) begin awaddr=12'(draw()); awvalid=1; end
                if (!wvalid && draw()%3==0) begin wdata=draw(); wstrb=4'(draw()); wvalid=1; end
                if (!arvalid && draw()%3==0) begin araddr=12'(draw()); arvalid=1; end
            end
            bready=(i%127>=23) && draw()%3!=0;
            rready=(i%113>=31) && draw()%3!=0;
        end
        @(negedge clk);
        resetn=0; awvalid=0; wvalid=0; arvalid=0;
        @(negedge clk);
        if (bvalid || rvalid || writes<5000 || reads<5000 ||
            first_aw<500 || first_w<500 || same<500) $fatal(1,"insufficient coverage");
        $display("PASS AXI 100000 clocks: completed writes=%0d reads=%0d B-stalls=%0d R-stalls=%0d",writes,reads,stalls_b,stalls_r);
        $display("AW-first=%0d W-first=%0d simultaneous=%0d reset clocks=%0d",first_aw,first_w,same,resets);
        $finish;
    end
endmodule
