`timescale 1ns/1ps
// Check transition points with a wide, division-based oracle independent of RTL shifts.
module tb_quant;
    logic clk=0, resetn=0, in_valid=0, out_valid;
    logic signed [31:0] bias;
    logic signed [18:0] acc;
    logic [4:0] shift;
    logic [7:0] in_pos, out_pos, value;
    int checked=0, gaps=0;
    always #5 clk=!clk;
    wire advance=1'b1;
    relu_requant dut(.*);

    task automatic verify(input longint signed total, input int s);
        longint signed divisor, expected, residual;
        if (total >= -64'sd2147483648-146304 && total <= 64'sd2147483647+147456) begin
            divisor=64'sd1 << s;
            expected=(total<=0) ? 0 : (total+divisor/2)/divisor;
            if (expected>127) expected=127;
            if (total>2147483647) residual=total-2147483647;
            else if (total< -64'sd2147483648) residual=total+64'sd2147483648;
            else residual=0;
            acc=19'(residual);
            bias=32'(total-residual);
            shift=5'(s);
            in_pos=8'(checked);
            in_valid=1;
            @(negedge clk);
            if (out_valid) $fatal(1,"early valid");
            in_valid=0;
            @(negedge clk);
            if (!out_valid || value!==8'(expected) || out_pos!==in_pos)
                $fatal(1,"s=%0d total=%0d expected=%0d got=%0d",s,total,expected,value);
            checked++;
            repeat(1+checked%3) begin
                @(negedge clk);
                if (out_valid) $fatal(1,"stale valid");
                gaps++;
            end
        end
    endtask

    initial begin
        repeat(3) @(negedge clk);
        resetn=1;
        for (int s=0; s<32; s++) begin
            verify(-64'sd2147483648-146304,s);
            verify(-1,s);
            verify(0,s);
            verify(1,s);
            verify(64'sd2147483647+147456,s);
            for (int q=1; q<=128; q++)
                for (longint d=-1; d<=1; d++)
                    verify((longint'(q)<<s)-((64'sd1<<s)/2)+d,s);
        end
        $display("PASS requant: shifts 0..31, %0d reachable boundary cases, %0d invalid cycles",checked,gaps);
        $finish;
    end
endmodule
