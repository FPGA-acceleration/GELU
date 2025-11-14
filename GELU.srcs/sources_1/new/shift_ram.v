`timescale 1ns / 1ps

module shift_ram #(
    parameter ParallelNum = 8,
    parameter LATENCY = 28
)(
    input wire aclk,
    input wire aresetn,

    input wire [16*ParallelNum-1:0] S_AXIS_tdata,
    input wire        S_AXIS_tvalid,
    output wire       S_AXIS_tready,

    output reg [16*ParallelNum-1:0] M_AXIS_tdata,
    output reg        M_AXIS_tvalid,
    input wire        M_AXIS_tready
    );
    
    // LATENCY级移位寄存器（延迟队列）
    reg [16*ParallelNum-1:0] delay_fifo [0:LATENCY-1];

    // 有效数据指示器，用于跟踪数据有效性
    reg [LATENCY-1:0] valid_bits;

    // 计数器，用于跟踪初始填充状态
    reg [31:0] fill_count; // 使用足够宽度的计数器
    integer i;
    integer j;

    // 输入端永远准备好接收数据
    assign S_AXIS_tready = 1'b1;
    
    // 主处理逻辑
    always @(posedge aclk) begin
        if (!aresetn) begin
            // 复位逻辑
            valid_bits <= 18'b0;
            fill_count <= 5'd0;
            M_AXIS_tvalid <= 1'b0;
            
            // 清空FIFO
            for (i = 0; i < LATENCY; i = i + 1) begin
                delay_fifo[i] <= {(16*ParallelNum){1'b0}};
            end
        end
        else begin
            // 数据移位（即使没有新数据进来，之前的数据也会继续移位）
            for (j = LATENCY-1; j > 0; j = j - 1) begin
                delay_fifo[j] <= delay_fifo[j-1];
            end
            
            // 输入数据进入队列头部
            if (S_AXIS_tvalid) begin
                delay_fifo[0] <= S_AXIS_tdata;
                
                // 更新有效位（向左移位并在最低位追加1）
                if (LATENCY > 1)
                    valid_bits <= {valid_bits[LATENCY-2:0], 1'b1};
                else
                    valid_bits <= 1'b1;

                // 填充计数
                if (fill_count < (LATENCY-1)) begin
                    fill_count <= fill_count + 1;
                end
            end
            else begin
                // 无数据输入时，移入无效位
                if (LATENCY > 1)
                    valid_bits <= {valid_bits[LATENCY-2:0], 1'b0};
                else
                    valid_bits <= 1'b0;
                delay_fifo[0] <= {(16*ParallelNum){1'b0}}; // 可选：无数据时填充0
            end

            // 输出逻辑 - 当FIFO填满 LATENCY 个位置后开始输出（或 MSB 有效）
            if (fill_count == (LATENCY-1) || valid_bits[LATENCY-1]) begin
                M_AXIS_tdata <= delay_fifo[LATENCY-1];
                M_AXIS_tvalid <= valid_bits[LATENCY-1]; // 只有当数据有效时才置有效位
            end
            else begin
                M_AXIS_tvalid <= 1'b0;
            end
        end
    end
    
endmodule
