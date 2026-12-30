`timescale 1ns/1ps
// Self-contained first experiment. No Python, AXI master, vendor library or board.
// P(r,c)=4*r+c, center coefficient 1. First pooled value = P(2,2)=10.
module tb_core #(parameter integer LANES=1);
    logic clk=0, resetn=0, start=0, parallel=0;
    logic [7:0] pixel=0, pixel_addr;
    logic pixel_valid=0, pixel_ready, wr_valid, wr_ready=0, parallel_active;
    logic [LANES*72-1:0] weights;
    logic [LANES*32-1:0] bias;
    logic [LANES*5-1:0] shift;
    logic busy,done;
    logic [31:0] cycles;
    logic [5:0] wr_addr;
    logic [LANES*8-1:0] wr_data;
    always #5 clk=~clk;
    conv3x3_core #(.LANES(LANES)) dut(.*);

    function automatic int sample(input int frame, n);
        if (frame==0) return 4*(n/16)+n%16;
        return ((n*73+frame*37+11)%256)-128;
    endfunction
    // Independent scalar oracle: one signed tap at different positions per lane.
    function automatic int expected(input int frame, index, k);
        int r,c,t,v,best;
        t=(4+2*k)%9;
        best=0;
        for(int i=0;i<4;i++) begin
            r=2*(index/7)+i/2+t/3;
            c=2*(index%7)+i%2+t%3;
            v=sample(frame,16*r+c)*(k%2==0 ? 1 : -2)+k*7;
            if(v>0 && k>0) v=(v+(1<<(k-1)))>>k;
            if(v>best) best=v;
        end
        return best>127 ? 127 : best;
    endfunction

    task automatic run_frame(input int frame, input bit stalls, cancel);
        int sent, received, elapsed, gaps, blocked, tail, target;
        bit pending, held;
        logic [LANES*8-1:0] saved_word;
        logic [5:0] saved_addr;
        sent=0; received=0; elapsed=0; gaps=0; blocked=0; tail=0;
        pending=0; held=0;
        weights='0; bias='0; shift='0;
        for(int k=0;k<LANES;k++) begin
            weights[72*k+8*((4+2*k)%9)+:8]=(k%2==0) ? 8'h01 : 8'hfe;
            bias[32*k+:32]=k*7;
            shift[5*k+:5]=5'(k);
        end
        parallel=(LANES==4);
        start=1;
        @(negedge clk);
        start=0; parallel=0; // mode must have been sampled at START
        if (!busy || done || cycles!=0 || parallel_active!=(LANES==4)) $fatal(1,"start");
        while(!done) begin
            // Preserve an unaccepted pixel exactly. Gap schedule is deterministic.
            if (!pending && sent<256 && (!stalls || (elapsed+frame)%5!=2)) begin
                pixel=8'(sample(frame,sent));
                pending=1;
            end
            pixel_valid=pending;
            wr_ready=!stalls || ((elapsed+3*frame)%7>=3);
            if(stalls && wr_valid && wr_addr==48 && tail<12) begin
                wr_ready=0;
                tail++;
            end
            start=stalls && elapsed==92; // busy START must be ignored
            @(posedge clk);
            if(!busy || done) $fatal(1,"unexpected control state");
            if(held && (!wr_valid || saved_addr!==wr_addr || saved_word!==wr_data))
                $fatal(1,"output changed during backpressure");
            held=wr_valid && !wr_ready;
            if(held) begin
                if(pixel_ready) $fatal(1,"accepted input with frozen pipeline");
                saved_addr=wr_addr; saved_word=wr_data; blocked++;
            end else if(pixel_ready && !pixel_valid) gaps++;
            if(pixel_ready && pixel_valid) begin
                if(sent>=256 || pixel_addr!==8'(sent)) $fatal(1,"raster address");
                sent++; pending=0;
            end
            if(wr_valid && wr_ready) begin
                if(received>=49 || wr_addr!==6'(received)) $fatal(1,"output address");
                for(int k=0;k<LANES;k++) begin
                    target=expected(frame,received,k);
                    if(wr_data[8*k+:8]!==8'(target)) $fatal(1,"data frame %0d pos %0d lane %0d",frame,received,k);
                end
                if(frame==0 && (received==0 || received==48))
                    $display("TRACE cycle=%0d index=%0d lane0=%0d",elapsed+1,received,wr_data[7:0]);
                received++;
            end
            elapsed++;
            @(negedge clk);
            if(cancel && held) begin
                resetn=0; pixel_valid=0; start=0;
                @(negedge clk);
                if (wr_valid || busy || cycles!=0 || done || pixel_ready) $fatal(1,"reset while blocked");
                resetn=1;
                return;
            end
            if(elapsed>2000) $fatal(1,"watchdog");
        end
        if(cancel || sent!=256 || received!=49 || busy || cycles!==elapsed ||
           elapsed!=263+gaps+blocked || (stalls && (tail!=12 || gaps==0)))
            $fatal(1,"frame accounting, elapsed=%0d gaps=%0d blocked=%0d",elapsed,gaps,blocked);
        pixel_valid=0; wr_ready=0; start=0;
        if(frame==0) $display("PASS identity kernel 16x16 to 7x7 in %0d cycles",elapsed);
    endtask
    initial begin
        repeat(3) @(negedge clk);
        resetn=1;
        run_frame(0,0,0);
        run_frame(1,1,1);
        for(int n=1;n<=64;n++) run_frame(n,1,0);
        $display("PASS streaming LANES=%0d 64 stalled frames + reset while blocked + exact cycle accounting",LANES);
        $finish;
    end
endmodule
