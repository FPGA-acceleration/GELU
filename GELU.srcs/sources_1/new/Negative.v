`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2025/10/16 21:04:23
// Module Name: Negative
//////////////////////////////////////////////////////////////////////////////////

module Negative #(
    parameter ParallelNum = 8
)(
    input wire aclk,
    input wire aresetn,

    input wire [16*ParallelNum-1:0] S_AXIS_TDATA,
    input wire S_AXIS_TVALID,
    output wire S_AXIS_TREADY,

    output wire [16*ParallelNum-1:0] M_AXIS_TDATA,
    output wire M_AXIS_TVALID,
    input wire M_AXIS_TREADY
    );

wire [ParallelNum-1:0] sign;
// Per-channel unpack and sign inversion
genvar i;
generate
    for (i = 0; i < ParallelNum; i = i + 1) begin: neg_inst
        // local wires for this channel
        wire s       = S_AXIS_TDATA[16*i + 15];
        wire [7:0] e = S_AXIS_TDATA[16*i + 14 -:8];
        wire [6:0] m = S_AXIS_TDATA[16*i + 6 -:7];

        assign M_AXIS_TDATA[16*i + 15]     = ~s;
        assign M_AXIS_TDATA[16*i + 14 -:8] = e;
        assign M_AXIS_TDATA[16*i + 6 -:7]  = m;
    end
endgenerate
assign S_AXIS_TREADY = M_AXIS_TREADY;
assign M_AXIS_TVALID = S_AXIS_TVALID;

endmodule
