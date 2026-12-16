// One logical word per repairable row. Active-high synchronous reset.
// SRAM reads return data during the cycle following an enabled read edge.
module sram_bisr #(
    parameter integer AW = 8, DW = 32, SPARES = 2
) (
    input wire clk, rst, start,
    output wire busy, ready,
    output reg done, passed, overflow, verify_fail,
    output reg [SPARES-1:0] bad_spare, mapped,
    output reg [SPARES*AW-1:0] tags,
    output reg [AW:0] first_addr,
    output reg [DW-1:0] first_mask,
    output reg detected,
    input wire req, wr,
    input wire [AW-1:0] addr,
    input wire [DW-1:0] wdata,
    output reg rvalid,
    output wire [DW-1:0] rdata,
    output wire en, we,
    output wire [AW:0] phys,
    output wire [DW-1:0] din,
    input wire [DW-1:0] dout
);
    localparam integer N = 1 << AW;
    localparam integer CW = $clog2(SPARES+1);
    localparam [AW:0] RAW_END = (AW+1)'(N+SPARES-1);
    localparam [2:0] IDLE=0, ISSUE=1, CHECK=2, WRITE=3, NEXT_MAP=4, FINISH=5;
    reg [2:0] state, phase;
    reg [AW:0] row;
    reg verify;
    reg [CW-1:0] count, assigned;
    reg [SPARES*AW-1:0] failures;
    wire down = phase==3 || phase==4;
    wire [AW:0] last = verify ? {1'b0,{AW{1'b1}}} : RAW_END;
    wire [DW-1:0] expected = {DW{phase==2 || phase==4}};
    wire [DW-1:0] mismatch = dout ^ expected;
    wire [AW-1:0] logical_row = busy ? row[AW-1:0] : addr;
    integer i;
    reg seen;
    reg [AW:0] translated;
    reg [SPARES-1:0] choose;
    always @* begin
        translated = {1'b0,logical_row};
        seen = 0;
        choose = 0;
        for (i=0; i<SPARES; i=i+1) begin
            if (mapped[i] && tags[i*AW+:AW]==logical_row)
                translated = (AW+1)'(N+i);
            if (i<count && failures[i*AW+:AW]==row[AW-1:0])
                seen = 1;
            if (!mapped[i] && !bad_spare[i] && !(|choose))
                choose[i] = 1;
        end
    end
    assign busy = state!=IDLE;
    assign ready = !rst && !busy && passed && !start;
    assign en = !rst && (state==ISSUE || state==WRITE || (ready && req));
    assign we = en && (busy ? (state==WRITE || phase==0) : wr);
    assign phys = busy && !verify ? row : translated;
    assign din = busy ? {DW{phase==1 || phase==3}} : wdata;
    assign rdata = dout;

    // Called after a write, or after checking the final read-only element.
    task automatic advance;
        begin
            state <= ISSUE;
            if (down ? row==0 : row==last) begin
                row <= (phase==2 || phase==3) ? last : 0;
                if (phase==5) state <= verify ? FINISH : NEXT_MAP;
                else phase <= phase+1'b1;
            end else row <= down ? row-1'b1 : row+1'b1;
        end
    endtask

    integer k;
    always @(posedge clk) begin
        done <= 0;
        rvalid <= ready && req && !wr;
        if (rst || (!busy && start)) begin
            state <= rst ? IDLE : ISSUE;
            verify <= 0;
            passed <= 0;
            detected <= 0;
            overflow <= 0;
            verify_fail <= 0;
            first_addr <= 0;
            first_mask <= 0;
            bad_spare <= 0;
            mapped <= 0;
            tags <= 0;
            failures <= 0;
            count <= 0;
            assigned <= 0;
            row <= 0;
            phase <= 0;
        end else case (state)
            IDLE: state <= IDLE;
            ISSUE: if (phase==0) advance(); else state <= CHECK;
            CHECK: begin
                if (|mismatch) begin
                    detected <= 1;
                    if (!detected) begin
                        first_addr <= row;
                        first_mask <= mismatch;
                    end
                    if (verify) verify_fail <= 1;
                    else if (row[AW]) begin
                        for (k=0;k<SPARES;k=k+1)
                            if (row==(AW+1)'(N+k)) bad_spare[k] <= 1;
                    end else if (!seen) begin
                        if (count==CW'(SPARES)) overflow <= 1;
                        else begin
                            for (k=0;k<SPARES;k=k+1)
                                if (count==CW'(k)) failures[k*AW+:AW] <= row[AW-1:0];
                            count <= count+1'b1;
                        end
                    end
                end
                if (phase==5) advance(); else state <= WRITE;
            end
            WRITE: advance();
            NEXT_MAP: begin
                if (overflow || (assigned<count && !(|choose))) begin
                    overflow <= 1;
                    mapped <= 0;
                    state <= FINISH;
                end else if (assigned==count) begin
                    verify <= 1;
                    phase <= 0;
                    row <= 0;
                    state <= ISSUE;
                end else begin
                    mapped <= mapped | choose;
                    for (k=0;k<SPARES;k=k+1)
                        if (choose[k]) tags[k*AW+:AW] <= failures[assigned*AW+:AW];
                    assigned <= assigned+1'b1;
                end
            end
            FINISH: begin
                passed <= !(overflow || verify_fail);
                done <= 1;
                state <= IDLE;
            end
            default: begin
                passed <= 0;
                state <= IDLE;
            end
        endcase
    end
endmodule
