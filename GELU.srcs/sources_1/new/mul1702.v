`timescale 1ns / 1ps

module mul1702 #(
    parameter integer ParallelNum = 8
)(
    input  wire aclk,
    input  wire aresetn,

    input  wire [ParallelNum*16-1:0] S_AXIS_TDATA, // 每路16位bf16
    input  wire                      S_AXIS_TVALID,
    output wire                      S_AXIS_TREADY,

    output wire [ParallelNum*16-1:0] M_AXIS_TDATA, // 每路16位结果
    output wire                      M_AXIS_TVALID,
    input  wire                      M_AXIS_TREADY
);

wire [ParallelNum-1:0] s_axis_tready;
wire [ParallelNum-1:0] m_axis_tvalid;

genvar i;
generate
    for (i = 0; i < ParallelNum; i = i + 1) begin : gen_mul1702
       bf16_mul u_mul1702_single (
            .aclk(aclk),
            .aresetn(aresetn),

            .s_axis_a_tdata   (S_AXIS_TDATA[16*i +: 16]),
            .s_axis_a_tvalid  (S_AXIS_TVALID),
            .s_axis_a_tready  (s_axis_tready[i]),

            .s_axis_b_tdata   (16'h3FD9),       // bf16(1.702)
            .s_axis_b_tvalid  (S_AXIS_TVALID),  // 保持握手同步
            .s_axis_b_tready  (),

            .m_axis_result_tdata (M_AXIS_TDATA[16*i +: 16]),
            .m_axis_result_tvalid(m_axis_tvalid[i]),
            .m_axis_result_tready(M_AXIS_TREADY)
        );
    end
endgenerate

assign S_AXIS_TREADY = &s_axis_tready;
assign M_AXIS_TVALID = &m_axis_tvalid;

endmodule