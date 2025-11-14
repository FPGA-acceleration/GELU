module reciprocal_para #(
   parameter ParallelNum = 8
)(
    input  wire        aclk,
    input  wire        aresetn,

    input  wire [16*ParallelNum-1:0] S_AXIS_TDATA,
    input  wire        S_AXIS_TVALID,
    output wire        S_AXIS_TREADY,

    output wire [16*ParallelNum-1:0] M_AXIS_TDATA,
    output wire        M_AXIS_TVALID,
    input  wire        M_AXIS_TREADY
);

wire [ParallelNum-1:0] s_axis_tready;
wire [ParallelNum-1:0] m_axis_tvalid;

// 每通道 reciprocal 实例
genvar i;
generate
    for (i = 0; i < ParallelNum; i = i + 1) begin : reciprocal_inst
        reciprocal u_reciprocal (
            .aclk(aclk),
            .aresetn(aresetn),
            .S_AXIS_TDATA (S_AXIS_TDATA [16*i +: 16]),
            .S_AXIS_TVALID(S_AXIS_TVALID),
            .S_AXIS_TREADY(s_axis_tready[i]),
            .M_AXIS_TDATA (M_AXIS_TDATA [16*i +: 16]),
            .M_AXIS_TVALID(m_axis_tvalid[i]),
            .M_AXIS_TREADY(M_AXIS_TREADY)
        );
    end
endgenerate

// 汇总 ready/valid 信号
assign S_AXIS_TREADY = &s_axis_tready;
assign M_AXIS_TVALID = &m_axis_tvalid;

endmodule
