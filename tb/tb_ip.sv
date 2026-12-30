`timescale 1ns/1ps
module tb_ip #(parameter integer LANES=1);
    logic clk=0, rst=0;
    always #5 clk = !clk;
    logic [11:0] aw,ar;
    logic [31:0] wd,rd;
    logic [3:0] ws;
    logic av=0,wv=0,br=0,rv=0,rr=0,ay,wy,bv,ry,rvalid;
    logic [1:0] bp,rp;
    conv3x3_ip #(.LANES(LANES)) dut(.s_axi_aclk(clk),.s_axi_aresetn(rst),.s_axi_awaddr(aw),.s_axi_araddr(ar),
        .s_axi_awprot(3'd0),.s_axi_arprot(3'd0),.s_axi_awvalid(av),.s_axi_wvalid(wv),
        .s_axi_bready(br),.s_axi_arvalid(rv),.s_axi_rready(rr),.s_axi_wdata(wd),.s_axi_wstrb(ws),
        .s_axi_awready(ay),.s_axi_wready(wy),.s_axi_bvalid(bv),.s_axi_arready(ry),
        .s_axi_rvalid(rvalid),.s_axi_bresp(bp),.s_axi_rresp(rp),.s_axi_rdata(rd));

    int tx=0;
    task automatic write_bus(input int addr, data, mask=15, expected=0);
        int da, dw;
        da=tx%3; dw=(tx/3)%3; tx++;
        fork
            begin
                repeat(da) @(negedge clk);
                aw=12'(addr); av=1;
                do @(posedge clk); while(!ay);
                @(negedge clk); av=0;
            end
            begin
                repeat(dw) @(negedge clk);
                wd=data; ws=4'(mask); wv=1;
                do @(posedge clk); while(!wy);
                @(negedge clk); wv=0;
            end
        join
        while(!bv) @(negedge clk);
        repeat(tx%3+1) begin
            if(!bv || bp !== 2'(expected)) $fatal(1,"B response addr=%h",addr);
            @(negedge clk);
        end
        br=1; @(negedge clk); br=0;
    endtask

    task automatic read_bus(input int addr, output int data, input int expected=0);
        ar=12'(addr); rv=1;
        do @(posedge clk); while(!ry);
        @(negedge clk); rv=0;
        while(!rvalid) @(negedge clk);
        data=rd;
        repeat(2) begin
            if(!rvalid || rd !== data || rp !== 2'(expected)) $fatal(1,"R addr=%h",addr);
            @(negedge clk);
        end
        rr=1; @(negedge clk); rr=0;
    endtask

    int image_data[256], kernel[9], raw[196], quant[196], pool[49];
    int nw,nm,nq,np;
    bit checking=0;
    string name, path;
    always @(posedge clk) begin : scoreboard
        int row,col;
        if (rst && checking) begin
            if (dut.core_i.window_valid) begin
                row=nw/14; col=nw%14;
                if (nw>=196 || dut.core_i.window_pos !== {4'(row),4'(col)}) $fatal(1,"window pos");
                for(int i=0;i<9;i++)
                    if(dut.core_i.taps[8*i+:8] !== 8'(image_data[(row+i/3)*16+col+i%3]))
                        $fatal(1,"%s window %0d tap %0d",name,nw,i);
                nw++;
            end
            if(dut.core_i.channels[0].lane_i.mac_valid) begin
                if(nm>=196 || dut.core_i.channels[0].lane_i.acc !== 19'(raw[nm])) $fatal(1,"%s mac %0d",name,nm);
                nm++;
            end
            if(dut.core_i.channels[0].lane_i.quant_valid) begin
                row=nq/14; col=nq%14;
                if(nq>=196 || dut.core_i.channels[0].lane_i.quant_pos !== {4'(row),4'(col)} ||
                   dut.core_i.channels[0].lane_i.quant_value !== 8'(quant[nq])) $fatal(1,"%s quant %0d",name,nq);
                nq++;
            end
            if(dut.out_we) begin
                if(np>=49 || !dut.busy || dut.done || dut.out_addr !== 6'(np) ||
                   dut.out_data[7:0] !== 8'(pool[np])) $fatal(1,"%s pool %0d",name,np);
                np++;
            end
            if(dut.done && np!=49) $fatal(1,"early done");
        end
    end

    // Count clocks independently of the DUT counter. Ignore aborted work.
    int elapsed;
    always @(posedge clk) begin
        if (!rst || dut.abort_cmd || dut.start) elapsed=0;
        else if (dut.busy) elapsed++;
        if (rst && dut.done && !dut.start && !dut.abort_cmd && elapsed!=263) $fatal(1,"bad measured latency %0d",elapsed);
        if (rst && dut.busy && dut.done) $fatal(1,"busy and done");
        if (rst && dut.out_we && dut.parallel && dut.core_i.lane_valid !== '1)
            $fatal(1,"channels lost synchronization");
    end

    task automatic stress_registers;
        int current, payload, address, response, bits;
        for (int k=0; k<LANES; k++) begin
            for (int regno=0; regno<5; regno++) begin
                address=64*k+8+4*regno;
                current=0;
                write_bus(address,0);
                for (int mask=0; mask<16; mask++) begin
                    payload=32'h9e3779b9*(1+mask+16*k+64*regno);
                    if (regno==0) payload &= 32'hffffff1f;
                    write_bus(address,payload,mask);
                    for (int b=0; b<4; b++) begin
                        bits=255<<(8*b);
                        if ((mask & (1<<b))!=0) current=(current & ~bits) | (payload & bits);
                    end
                    if (regno==0 || regno==4) current &= 255;
                    read_bus(address,response);
                    if (response!==current) $fatal(1,"WSTRB %0d addr %h",mask,address);
                end
                if (regno==0) begin
                    write_bus(address,32,1,2);
                    read_bus(address,response);
                    if (response!==current) $fatal(1,"illegal shift changed configuration");
                end
            end
        end
        write_bus('h101,3,15,2);
        write_bus('h300,3,15,2);
        read_bus('h100,response,2);
        read_bus('h3c4,response,2);
        read_bus('h300,response,2);
        write_bus(0,5,15,2);
        write_bus(0,2,15,2);
        write_bus(0,8,15,2);
        write_bus(0,32'h80000001,15,2);
        write_bus(0,32'h00000104,15,2);
        write_bus(0,32'h00000100,2,2);
        write_bus(0,32'hffffff00,1);
        write_bus(0,32'h00000003,14);
        read_bus(4,response); if (response!==0) $fatal(1,"illegal CTRL side effect");
        if (LANES==1) begin
            write_bus(0,3,15,2);
            write_bus('h48,1,15,2);
            read_bus('h48,response,2);
        end
    endtask

    task automatic check_abort;
        int status_word;
        for (int i=0; i<64; i++) write_bus('h100+4*i,32'h01010101);
        for (int k=0;k<LANES;k++) begin
            write_bus(64*k+8,0);
            write_bus(64*k+12,k+1);
            for (int w=0; w<3; w++) write_bus(64*k+16+4*w,32'h01010101);
        end
        for (int attempt=0; attempt<4; attempt++) begin
            write_bus(0,LANES==4 ? 3 : 1);
            case (attempt)
                0: repeat(8) @(negedge clk);
                1: repeat(64) @(negedge clk);
                2: repeat(186) @(negedge clk);
                3: while(dut.cycles<256) @(negedge clk);
            endcase
            if (!dut.busy) $fatal(1,"abort setup");
            if (attempt==0) begin
                write_bus(0,32'h80000004,15,2);
                if (!dut.busy) $fatal(1,"reserved bits aborted frame");
            end
            write_bus(0,4);
            read_bus(4,status_word); if(status_word!=0) $fatal(1,"abort failed");
            read_bus('h1c,status_word); if(status_word!=0) $fatal(1,"abort cycles");
            read_bus('h200,status_word,2);
            read_bus('h300,status_word,2);
        end
        // Retry using only START. Coefficients and image must have survived.
        write_bus(0,LANES==4 ? 3 : 1);
        do read_bus(4,status_word); while(status_word==1);
        if (status_word!=2) $fatal(1,"retry");
        if (LANES==4) begin
            for (int i=0; i<49; i++) begin
                read_bus('h300+4*i,status_word);
                if (status_word!==32'h0d0c0b0a) $fatal(1,"retry output %0d",i);
            end
        end
        read_bus('h230,status_word); if(status_word!=10) $fatal(1,"last byte");
    endtask

    int fd, count, bias, shift, word_data, value;
    function automatic int next_int();
        int tmp;
        if($fscanf(fd,"%d",tmp)!=1) $fatal(1,"invalid vector");
        return tmp;
    endfunction
    bit check_all=0;
    int all_raw[4][196], all_quant[4][196], all_pool[4][49];
    int mc[4], qc[4], pc[4];
    // Elaboration-time channel selection also works when LANES=1.
    for (genvar g=0; g<LANES; g++) begin : monitor
        always @(posedge clk) if (rst && check_all) begin
            if (dut.core_i.channels[g].lane_i.mac_valid) begin
                if (mc[g]>=196 || dut.core_i.channels[g].lane_i.acc !== 19'(all_raw[g][mc[g]]))
                    $fatal(1,"%s parallel MAC lane=%0d index=%0d",name,g,mc[g]);
                mc[g]++;
            end
            if (dut.core_i.channels[g].lane_i.quant_valid) begin
                if (qc[g]>=196 || dut.core_i.channels[g].lane_i.quant_value !== 8'(all_quant[g][qc[g]]) ||
                    dut.core_i.channels[g].lane_i.quant_pos !== {4'(qc[g]/14),4'(qc[g]%14)})
                    $fatal(1,"%s parallel quant lane=%0d index=%0d",name,g,qc[g]);
                qc[g]++;
            end
            if (dut.out_we) begin
                if (pc[g]>=49 || dut.out_addr!==6'(pc[g]) ||
                    dut.out_data[8*g+:8]!==8'(all_pool[g][pc[g]]))
                    $fatal(1,"%s parallel pool lane=%0d index=%0d",name,g,pc[g]);
                pc[g]++;
            end
        end
    end
    task automatic parallel_frames;
        int groups, v, x;
        groups=next_int();
        if (groups<33) $fatal(1,"missing parallel section");
        for (int j=0; j<groups; j++) begin
            if ($fscanf(fd,"%s",name)!=1) $fatal(1,"parallel vector name");
            for (int w=0;w<64;w++) begin
                for (int b=0;b<4;b++) v[8*b+:8]=8'(next_int());
                write_bus('h100+4*w,v);
            end
            for (int k=0;k<4;k++) begin
                x=next_int(); write_bus(64*k+12,x);
                x=next_int(); write_bus(64*k+8,x);
                for (int w=0;w<3;w++) begin
                    v=0;
                    for (int b=0;b<4;b++) if (4*w+b<9) v[8*b+:8]=8'(next_int());
                    write_bus(64*k+16+w*4,v);
                end
                for (int n=0;n<196;n++) all_raw[k][n]=next_int();
                for (int n=0;n<196;n++) all_quant[k][n]=next_int();
                for (int n=0;n<49;n++) all_pool[k][n]=next_int();
                mc[k]=0; qc[k]=0; pc[k]=0;
            end
            check_all=1;
            write_bus(0,3);
            read_bus('h300,x,2);
            do read_bus(4,x); while(x==1);
            if (x!==2) $fatal(1,"parallel status");
            check_all=0;
            read_bus('h1c,x); if(x!==263) $fatal(1,"parallel latency");
            for (int k=0;k<4;k++)
                if(mc[k]!=196 || qc[k]!=196 || pc[k]!=49) $fatal(1,"parallel counts");
            for (int w=0;w<49;w++) begin
                read_bus('h300+w*4,x);
                for (int k=0;k<4;k++)
                    if(x[8*k+:8]!==8'(all_pool[k][w])) $fatal(1,"HWC view");
            end
            for (int w=0;w<13;w++) begin
                read_bus('h200+w*4,x);
                v=0;
                for(int b=0;b<4;b++) if(4*w+b<49) v[8*b+:8]=8'(all_pool[0][4*w+b]);
                if(x!==v) $fatal(1,"lane 0 alias or zero padding");
            end
        end
        $display("PASS START=3 %0d frames, all four MAC/quant/pool lanes and both AXI views",groups);
    endtask

    initial begin
        repeat(4) @(negedge clk); rst=1;
        read_bus('h20,value); if(value!='h43335831) $fatal;
        read_bus('h200,value,2); read_bus('h003,value,2);
        write_bus('h04,1,15,2); write_bus('h08,32,15,2);
        write_bus('h0c,'h12345678); write_bus('h0c,'hcafed00d,5);
        read_bus('h0c,value); if(value!='h12fe560d) $fatal;
        // Read while only AW has been accepted; the old value must be visible.
        aw=12'h00c; av=1; @(negedge clk); av=0;
        read_bus('h0c,value); if(value!='h12fe560d || bv) $fatal;
        wd=32'h10203040; ws=4'hf; wv=1; @(negedge clk); wv=0;
        while(!bv) @(negedge clk);
        // B is backpressured; an independent AR transaction still completes.
        read_bus('h0c,value); if(value!='h10203040 || !bv || bp!=0) $fatal;
        br=1; @(negedge clk); br=0;
        // Discard an orphan W on reset; the next write supplies a fresh payload.
        wd=32'hffffffff; ws=4'hf; wv=1; @(negedge clk); wv=0;
        rst=0; repeat(2) @(negedge clk); rst=1;
        write_bus('h0c,77); read_bus('h0c,value); if(value!=77) $fatal;
        write_bus('h00,1,0); read_bus('h04,value); if(value!=0) $fatal;
        // Abort a live frame. Stale line and pooling storage must never leak into the next frame.
        write_bus(0,1); repeat(80) @(negedge clk); rst=0; repeat(2) @(negedge clk); rst=1;
        read_bus(4,value); if(value!=0) $fatal;
        read_bus('h24,value); if(value!=LANES) $fatal(1,"capability");
        stress_registers();
        check_abort();
        if(!$value$plusargs("VECTORS=%s",path)) path="vectors.txt";
        fd=$fopen(path,"r"); if(fd==0) $fatal(1,"open vector file");
        count=next_int(); if(count<=0) $fatal(1,"empty regression");
        for(int c=0;c<count;c++) begin
            if($fscanf(fd,"%s",name)!=1) $fatal;
            bias=next_int(); shift=next_int();
            foreach(image_data[i]) image_data[i]=next_int();
            foreach(kernel[i]) kernel[i]=next_int();
            foreach(raw[i]) raw[i]=next_int();
            foreach(quant[i]) quant[i]=next_int();
            foreach(pool[i]) pool[i]=next_int();
            write_bus(8,shift); write_bus(12,bias);
            for(int w=0;w<3;w++) begin
                word_data=0;
                for(int b=0;b<4;b++) if(4*w+b<9) word_data[8*b+:8]=8'(kernel[4*w+b]);
                write_bus(16+w*4,word_data);
            end
            for(int w=0;w<64;w++) begin
                for(int b=0;b<4;b++) word_data[8*b+:8]=8'(image_data[4*w+b]);
                if(w==0) begin
                    write_bus('h100,~word_data);
                    write_bus('h100,word_data,5);
                    write_bus('h100,word_data,10);
                end else write_bus('h100+4*w,word_data);
            end
            nw=0; nm=0; nq=0; np=0;
            write_bus(0,1); checking=1;
            write_bus(0,1,15,2); write_bus(12,123,15,2); write_bus('h100,0,15,2);
            read_bus('h200,value,2);
            do read_bus(4,value); while(value==1);
            if(value!=2 || nw!=196 || nm!=196 || nq!=196 || np!=49) $fatal(1,"%s counts",name);
            read_bus('h1c,value); if(value!=263) $fatal(1,"unexpected cycles %0d",value);
            for(int w=0;w<13;w++) begin
                read_bus('h200+4*w,value);
                for(int b=0;b<4;b++) begin
                    word_data=0;
                    if(4*w+b<49) word_data=pool[4*w+b];
                    if(value[8*b+:8] !== 8'(word_data)) $fatal(1,"%s packed output %0d",name,w);
                end
            end
            if(c==0) read_bus('h300,value,2);
            checking=0;
        end
        if (LANES==4) parallel_frames();
        $fclose(fd);
        $display("PASS LANES=%0d register masks, abort, retry and independent clock count",LANES);
        $display("PASS %0d frames: taps, coordinates, MAC, quantization, pooling, AXI and 263 cycles/frame",count);
        $finish;
    end
    initial begin repeat(4_000_000) @(posedge clk); $fatal(1,"watchdog"); end
endmodule
