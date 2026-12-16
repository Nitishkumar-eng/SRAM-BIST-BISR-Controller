`timescale 1ns/1ps
module test;
    parameter AW=4, DW=8, SPARES=2;
    localparam N=1<<AW, P=N+SPARES;
    reg clk=0, rst=1, start=0, req=0, wr=0;
    reg [AW-1:0] addr;
    reg [DW-1:0] wdata, dout;
    wire [DW-1:0] rdata, din, first_mask;
    wire [AW:0] phys, first_addr;
    wire [SPARES-1:0] bad_spare, mapped;
    wire [SPARES*AW-1:0] tags;
    wire busy, ready, done, passed, overflow, verify_fail, detected, rvalid, en, we;
    sram_bisr #(.AW(AW),.DW(DW),.SPARES(SPARES)) dut(.*);
    always #5 clk=~clk;

    // Permanent faults live on the physical side of the remapper.
    reg [DW-1:0] mem[0:P-1], zero[0:P-1], one[0:P-1], rise[0:P-1], fall[0:P-1];
    integer op, real_row, coupling, alias_row, late;
    always @(posedge clk) if (en) begin
        if (phys>=P || ^phys===1'bx) $fatal(1,"bad physical address");
        real_row = alias_row && phys==1 ? 0 : phys;
        if (we) begin
            mem[real_row] <= ((din & ~(rise[real_row] & ~mem[real_row])) |
                              (fall[real_row] & mem[real_row]) | one[real_row]) & ~zero[real_row];
            if (coupling && phys==2 && din[0] && !mem[2][0])
                mem[3][0] <= ~mem[3][0];
        end else begin
            if (^mem[real_row]===1'bx) $fatal(1,"uninitialized read");
            dout <= mem[real_row] ^ (late && op==10*(P+N)-1 && phys==N-1 ? 1 : 0);
        end
    end

    integer target[0:N-1], cycles, cases=0, fd, trace_case=0;
    integer expected_first, expected_bits;
    task automatic clear_faults;
        integer i;
        begin
            req=0; wr=0; coupling=0; alias_row=0; late=0;
            expected_first=-1; expected_bits=0;
            for(i=0;i<P;i=i+1) begin
                zero[i]=0; one[i]=0; rise[i]=0; fall[i]=0;
                mem[i]=0;
                if(i<N) target[i]=i;
            end
        end
    endtask

    // Decode the operation index independently of the RTL phase and row counters.
    task automatic check_op(input integer index, input integer size, input bit remap);
        integer a, pair_id;
        reg write_cmd, value;
        begin
            write_cmd=0; value=0;
            if(index<size) begin a=index; write_cmd=1; end
            else if(index<9*size) begin
                pair_id=(index-size)/(2*size);
                a=((index-size)/2)%size;
                if(pair_id>=2) a=size-1-a;
                write_cmd=(index-size)%2;
                value=!pair_id[0];
            end else a=index-9*size;
            if(remap) a=target[a];
            if(phys!==a || we!==write_cmd || (we && din!=={DW{value}}))
                $fatal(1,"case %0d operation %0d expected address %0d got %0d",cases,index,a,phys);
        end
    endtask

    task automatic run_case(input integer bad, input integer nmap, input bit exhaust, input bit residual);
        integer i, count;
        reg [DW-1:0] pattern;
        begin
            cases=cases+1;
            start=1; req=1; wr=1; addr=0; wdata='1;
            #1;
            if(ready || en) $fatal(1,"start priority");
            @(negedge clk); start=0;
            op=0; cycles=0;
            if(!busy) $fatal(1,"start ignored");
            while(!done) begin
                if(!busy || ready || rvalid || cycles>40*P) $fatal(1,"busy/timeout");
                start=(cycles==3);
                if(trace_case) $fdisplay(fd,"%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d",
                    cycles,en,we,phys,dut.row,dut.verify,detected,mapped,bad_spare);
                if(en) begin
                    if(op<10*P) check_op(op,P,0);
                    else check_op(op-10*P,N,1);
                end
                @(posedge clk);
                if(en) op<=op+1;
                @(negedge clk);
                cycles=cycles+1;
            end
            req=0; start=0; #1;
            if(op!==10*(P+(exhaust?0:N)) || busy || passed!==(exhaust==0 && residual==0)
               || ready!==passed || overflow!==exhaust || verify_fail!==residual || bad_spare!==bad)
                $fatal(1,"status case %0d op %0d overflow %b verify_fail %b",cases,op,overflow,verify_fail);
            if(detected!==(nmap!=0 || exhaust || residual || bad!=0)) $fatal(1,"detection");
            if(expected_first>=0 && (first_addr!==expected_first || first_mask!==expected_bits))
                $fatal(1,"diagnosis %0d %h",first_addr,first_mask);
            count=0;
            for(i=0;i<SPARES;i=i+1) begin
                if(mapped[i]) begin
                    count=count+1;
                    if(bad_spare[i] || target[tags[i*AW+:AW]]!=N+i) $fatal(1,"wrong spare");
                end
            end
            if(count!=nmap) $fatal(1,"map count");
            if(!exhaust && cycles!=15*(P+N)+nmap+2) $fatal(1,"latency");
            if(passed) begin
                // Write every logical row before reading any, exposing aliases.
                for(i=0;i<N;i=i+1) begin
                    addr=i; req=1; wr=1; wdata=(i*37)^'ha5; #1;
                    if(!en || !we || phys!==target[i]) $fatal(1,"host write");
                    @(negedge clk);
                    if(done || rvalid) $fatal(1,"pulse");
                end
                for(i=0;i<N;i=i+1) begin
                    addr=i; wr=0; pattern=(i*37)^'ha5; #1;
                    if(!en || we || phys!==target[i]) $fatal(1,"host read");
                    @(negedge clk);
                    if(!rvalid || rdata!==pattern) $fatal(1,"data case %0d row %0d",cases,i);
                end
            end else begin
                req=1; #1;
                if(en || ready) $fatal(1,"failed memory exposed");
            end
            req=0; @(negedge clk);
            if(done || rvalid) $fatal(1,"stale response");
        end
    endtask

    integer i,j,f,x,y,baseline;
    initial begin
        @(negedge clk); rst=0; clear_faults();
        if(ready) $fatal(1,"premature ready");
        start=1; repeat(6) @(negedge clk);
        rst=1; start=0; @(negedge clk);
        if(busy || en || ready || done) $fatal(1,"reset abort");
        rst=0;
        run_case(0,0,0,0);
        $display("PASS clean %0dx%0d spares=%0d cycles=%0d",N,DW,SPARES,cycles);
        if($test$plusargs("smoke")) begin
            clear_faults(); zero[N-1]=1; target[N-1]=N;
            run_case(0,1,0,0);
            $display("PASS last-row repair cycles=%0d",cycles);
            $finish;
        end
        for(f=0;f<4;f=f+1) begin
            baseline=cases;
            for(i=0;i<P;i=i+1) for(j=0;j<DW;j=j+1) begin
                clear_faults();
                case(f)
                    0: zero[i][j]=1;
                    1: one[i][j]=1;
                    2: rise[i][j]=1;
                    3: fall[i][j]=1;
                endcase
                expected_first=i; expected_bits=1<<j;
                if(i<N) begin target[i]=N; run_case(0,1,0,0); end
                else run_case(1<<(i-N),0,0,0);
            end
            $display("PASS fault class %0d detected=%0d primary repaired=%0d spare excluded=%0d",
                f,cases-baseline,N*DW,SPARES*DW);
        end
        baseline=cases;
        for(x=0;x<N;x=x+1) for(y=x+1;y<N;y=y+1) begin
            clear_faults(); zero[x]=1; zero[y]=2; target[x]=N; target[y]=N+1;
            run_case(0,2,0,0);
        end
        $display("PASS two-row combinations=%0d",cases-baseline);
        clear_faults(); one[2]=3; zero[2]=4; target[2]=N;
        run_case(0,1,0,0);
        clear_faults(); one[N]=1; zero[2]=1; target[2]=N+1;
        fd=$fopen("build/trace.csv","w");
        $fdisplay(fd,"cycle,en,we,physical,logical,verify,detected,map,bad");
        trace_case=1;
        if($test$plusargs("trace")) begin
            $dumpfile("build/repair.vcd"); $dumpvars(0,dut);
        end
        run_case(1,1,0,0);
        if($test$plusargs("trace")) $dumpoff;
        trace_case=0; $fclose(fd);
        $display("PASS bad first spare, row 2 redirected to %0d cycles=%0d",N+1,cycles);
        clear_faults(); zero[1]=1; zero[3]=2; zero[5]=4; run_case(0,0,1,0);
        clear_faults(); one[N]=1; zero[1]=1; zero[2]=2; run_case(1,0,1,0);
        clear_faults(); late=1; expected_first=N-1; expected_bits=1; run_case(0,0,0,1);
        clear_faults(); coupling=1; target[3]=N; run_case(0,1,0,0);
        clear_faults(); alias_row=1; target[1]=N; target[0]=N+1; run_case(0,2,0,0);
        clear_faults(); run_case(0,0,0,0);
        $display("PASS deduplication, exhaustion, residual fault, coupling, alias, restart");
        $display("PASS total completed tests=%0d",cases);
        $finish;
    end
endmodule
