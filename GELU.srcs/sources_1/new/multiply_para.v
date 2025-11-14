`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2025/10/26 03:53:11
// Design Name: 
// Module Name: multiply_para
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module multiply_para #(
    parameter ParallelNum = 8
)(
    input  wire                          aclk,
    input  wire                          aresetn,

    input  wire [16*ParallelNum-1:0]     S_AXIS_A_TDATA,
    input  wire                          S_AXIS_A_TVALID,
    output wire                          S_AXIS_A_TREADY,
    input  wire [16*ParallelNum-1:0]     S_AXIS_B_TDATA,
    input  wire                          S_AXIS_B_TVALID,
    output wire                          S_AXIS_B_TREADY,

    output wire [16*ParallelNum-1:0]     M_AXIS_TDATA,
    output wire                          M_AXIS_TVALID,
    input  wire                          M_AXIS_TREADY
    );
wire [ParallelNum-1:0]s_axis_a_tready;
wire [ParallelNum-1:0]s_axis_b_tready;
assign S_AXIS_A_TREADY = &s_axis_a_tready;
assign S_AXIS_B_TREADY = &s_axis_b_tready;

wire [ParallelNum-1:0]m_axis_result_tvalid;
assign M_AXIS_TVALID = &m_axis_result_tvalid;

genvar i;
generate
    for (i = 0; i < ParallelNum; i = i + 1) begin : multiply_inst
        bf16_mul u_multiply (
            .aclk(aclk),
            .aresetn(aresetn),
            .s_axis_a_tdata(S_AXIS_A_TDATA[16*i +: 16]),
            .s_axis_a_tvalid(S_AXIS_A_TVALID),
            .s_axis_a_tready(s_axis_a_tready[i]),
            .s_axis_b_tdata(S_AXIS_B_TDATA[16*i +: 16]),
            .s_axis_b_tvalid(S_AXIS_B_TVALID),
            .s_axis_b_tready(s_axis_b_tready[i]),
            .m_axis_result_tdata(M_AXIS_TDATA[16*i +: 16]),
            .m_axis_result_tvalid(m_axis_result_tvalid[i]),
            .m_axis_result_tready(M_AXIS_TREADY)
        );
    end
endgenerate

endmodule
