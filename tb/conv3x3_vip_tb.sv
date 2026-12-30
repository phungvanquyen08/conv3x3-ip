`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Kiem tra IP conv3x3_ip bang AXI Verification IP cua Xilinx (theo Lab 8).
// AXI VIP dong vai master, thay cho CPU: ghi anh va he so, ra lenh START,
// hoi STATUS roi doc ket qua. VIP tu kiem tra giao thuc AXI trong luc chay.
// Block design: axi_vip_0 (MASTER, AXI4LITE) -> conv3x3_ip_0 (LANES = 4),
// dia chi goc 0x4000_0000 giong tren kit.
//////////////////////////////////////////////////////////////////////////////////
import axi_vip_pkg::*;
import design_1_axi_vip_0_0_pkg::*;
import digit_vectors_pkg::*;

module conv3x3_vip_tb();

  localparam bit [31:0] BASE = 32'h4000_0000;
  // Offset thanh ghi
  localparam bit [31:0] CTRL = 32'h000, STATUS = 32'h004, SHIFT = 32'h008,
                        BIAS = 32'h00C, W0 = 32'h010, CYCLES = 32'h01C,
                        ID = 32'h020, CAP = 32'h024,
                        IMAGE = 32'h100, RESULT = 32'h200, HWC = 32'h300;
  localparam bit [1:0] OKAY = 2'b00, SLVERR = 2'b10;

  bit aclk = 0;
  bit aresetn = 0;
  xil_axi_prot_t prot = 0;
  xil_axi_resp_t resp;
  bit [31:0] rdata;
  int checks = 0;
  int errors = 0;

  always #5ns aclk = ~aclk;   // 100 MHz

  design_1_wrapper DUT (.aclk_0(aclk), .aresetn_0(aresetn));

  design_1_axi_vip_0_0_mst_t master_agent;

  // ---------------------------------------------------------------- tien ich
  task automatic check(input string name, input bit [31:0] actual, input bit [31:0] expected);
    checks++;
    if (actual !== expected) begin
      errors++;
      $display("  FAIL %s: nhan %08h, mong doi %08h (t = %0t)", name, actual, expected, $time);
    end
  endtask

  // Ghi mot tu va kiem tra ma phan hoi BRESP
  task automatic wr(input bit [31:0] offset, input bit [31:0] data, input bit [1:0] exp_resp = OKAY);
    master_agent.AXI4LITE_WRITE_BURST(BASE + offset, prot, data, resp);
    check($sformatf("BRESP ghi 0x%03h", offset), 32'(resp), 32'(exp_resp));
  endtask

  // Doc mot tu va kiem tra ma phan hoi RRESP
  task automatic rd(input bit [31:0] offset, input bit [1:0] exp_resp = OKAY);
    master_agent.AXI4LITE_READ_BURST(BASE + offset, prot, rdata, resp);
    check($sformatf("RRESP doc 0x%03h", offset), 32'(resp), 32'(exp_resp));
  endtask

  task automatic rd_check(input bit [31:0] offset, input bit [31:0] expected);
    rd(offset);
    check($sformatf("doc 0x%03h", offset), rdata, expected);
  endtask

  // Hoi STATUS cho toi khi DONE, giong driver C
  task automatic wait_done();
    int polls = 0;
    do begin
      rd(STATUS);
      polls++;
    end while (rdata[1:0] != 2'b10 && polls < 1000);
    check("STATUS = DONE", rdata, 32'd2);
    $display("  DONE sau %0d lan doc STATUS", polls);
  endtask

  task automatic section(input string name, input int errors_before);
    $display("%s: %s", (errors == errors_before) ? "PASS" : "FAIL", name);
  endtask

  // ---------------------------------------------------------------- kich ban
  initial begin
    int e;
    master_agent = new("master vip agent", DUT.design_1_i.axi_vip_0.inst.IF);
    master_agent.set_agent_tag("Master VIP");
    master_agent.set_verbosity(0);
    master_agent.start_master();

    repeat (20) @(posedge aclk);     // giu reset >= 16 chu ky theo khuyen nghi AXI
    @(negedge aclk) aresetn = 1;
    repeat (5) @(posedge aclk);

    $display("=== KIEM TRA conv3x3_ip BANG AXI VIP ===");

    // [1] Nhan dang IP
    e = errors;
    rd_check(ID, 32'h4333_5831);     // "C3X1"
    rd_check(CAP, 32'd4);            // 4 lane
    rd_check(STATUS, 32'd0);         // dang ranh
    section("[1] ID, CAP, STATUS sau reset", e);

    // [2] Ghi roi doc lai he so cua ca 4 lane
    e = errors;
    for (int k = 0; k < 4; k++) begin
      wr(64*k + SHIFT, COEF_SHIFT[k]);
      wr(64*k + BIAS, COEF_BIAS[k]);
      for (int i = 0; i < 3; i++) wr(64*k + W0 + 4*i, COEF_W[3*k + i]);
    end
    for (int k = 0; k < 4; k++) begin
      rd_check(64*k + SHIFT, COEF_SHIFT[k]);
      rd_check(64*k + BIAS, COEF_BIAS[k]);
      for (int i = 0; i < 3; i++) rd_check(64*k + W0 + 4*i, COEF_W[3*k + i]);
    end
    section("[2] Ghi va doc lai 20 thanh ghi he so", e);

    // [3] Truy cap sai phai bi tu choi bang SLVERR
    e = errors;
    wr(CTRL, 32'd2, SLVERR);         // ma lenh khong ton tai
    wr(ID, 32'd0, SLVERR);           // thanh ghi chi doc
    wr(SHIFT, 32'd32, SLVERR);       // shift chi tu 0 den 31
    rd(RESULT, SLVERR);              // chua chay nen chua co ket qua
    rd(IMAGE, SLVERR);               // vung anh chi ghi
    rd_check(SHIFT, COEF_SHIFT[0]);  // gia tri cu khong bi hong
    section("[3] Truy cap sai tra ve SLVERR", e);

    // [4] Bon bo loc song song tren anh chu so, trong so da huan luyen
    e = errors;
    for (int i = 0; i < 64; i++) wr(IMAGE + 4*i, DIGIT_IMAGE[i]);
    wr(CTRL, 32'd3);
    wr(W0, 32'hDEAD_BEEF, SLVERR);   // ghi khi loi dang chay phai bi tu choi
    wait_done();
    rd_check(CYCLES, 32'd263);
    for (int i = 0; i < 49; i++) rd_check(HWC + 4*i, DIGIT_GOLD[i]);
    section("[4] 4 bo loc: 196 dac trung khop Python, 263 chu ky", e);

    // [5] Mot bo loc Identity tren anh doc, tinh tay duoc
    e = errors;
    wr(SHIFT, 32'd0);
    wr(BIAS, 32'd0);
    wr(W0, 32'd0);
    wr(W0 + 4, 32'd1);               // K[1][1] = 1
    wr(W0 + 8, 32'd0);
    for (int i = 0; i < 64; i++) wr(IMAGE + 4*i, RAMP_IMAGE[i]);
    wr(CTRL, 32'd1);
    wait_done();
    rd_check(CYCLES, 32'd263);
    for (int i = 0; i < 13; i++) rd_check(RESULT + 4*i, RAMP_GOLD[i]);
    rd(HWC, SLVERR);                 // chay 1 bo loc thi vung 4 kenh bi khoa
    section("[5] Identity: 49 gia tri dung, dau = 10, cuoi = 70", e);

    // [6] Huy lenh roi chay lai, anh va he so van con
    e = errors;
    wr(CTRL, 32'd1);
    wr(CTRL, 32'd4);                 // ABORT
    rd_check(STATUS, 32'd0);
    wr(CTRL, 32'd1);
    wait_done();
    rd_check(RESULT, RAMP_GOLD[0]);
    rd_check(RESULT + 32'h30, RAMP_GOLD[12]);
    section("[6] ABORT roi chay lai", e);

    repeat (10) @(posedge aclk);
    $display("=== %0d phep kiem tra, %0d loi ===", checks, errors);
    if (errors == 0) $display("PASS: conv3x3_ip dung chuc nang va dung giao thuc qua AXI VIP");
    else             $display("FAIL: xem cac dong FAIL o tren");
    $finish;
  end

  // Chan treo mo phong
  initial begin
    #2ms;
    $display("FAIL: qua thoi gian mo phong");
    $finish;
  end

endmodule
