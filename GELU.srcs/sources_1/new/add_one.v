`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module: add_one
// Description:
//   Streaming bf16 add-one (x + 1.0) with normalization and
//   round-to-nearest-even. Handles NaN quieting, Inf, zero, subnormals.
//   Fixes: result sign selection for subtraction cases and exponent
//   adjustment on carry (addition path). Ensures +0/-0 + 1 -> +1.
//////////////////////////////////////////////////////////////////////////////////

module add_one #(
    parameter integer ParallelNum = 8
)(
    input  wire                          aclk,
    input  wire                          aresetn,

    input  wire [16*ParallelNum-1:0]     S_AXIS_TDATA,
    input  wire                          S_AXIS_TVALID,
    output wire                          S_AXIS_TREADY,

    output wire [16*ParallelNum-1:0]     M_AXIS_TDATA,
    output wire                          M_AXIS_TVALID,
    input  wire                          M_AXIS_TREADY
);

localparam integer APPROX_FAST = 1;   // 1: enable simple pass-through for large magnitudes
localparam integer LATENCY     = 10;  // total cycles from input accept to output valid (>=1)
localparam SIG_W = 11; // 1 (hidden) + 7 (frac) + 3 (GRS)
localparam SUM_W = SIG_W + 1; // allow carry

// Pipeline implementation
generate
if (LATENCY == 10) begin : g_lat10 // True 10-stage compute pipeline
    // Ready/valid chain for 10 stages
    reg  [9:0] valid;
    wire [9:0] ready;
    assign ready[9] = !valid[9] || M_AXIS_TREADY;
    assign ready[8] = !valid[8] || ready[9];
    assign ready[7] = !valid[7] || ready[8];
    assign ready[6] = !valid[6] || ready[7];
    assign ready[5] = !valid[5] || ready[6];
    assign ready[4] = !valid[4] || ready[5];
    assign ready[3] = !valid[3] || ready[4];
    assign ready[2] = !valid[2] || ready[3];
    assign ready[1] = !valid[1] || ready[2];
    assign ready[0] = !valid[0] || ready[1];
    assign S_AXIS_TREADY = ready[0];

    // Stage 0: unpack and classify
    reg [15:0] s0_a      [0:ParallelNum-1];
    reg        s0_is_nan [0:ParallelNum-1];
    reg        s0_is_inf [0:ParallelNum-1];
    reg        s0_is_zero[0:ParallelNum-1];
    reg        s0_approx [0:ParallelNum-1];
    reg        s0_sa     [0:ParallelNum-1];
    reg [7:0]  s0_ea     [0:ParallelNum-1];
    reg [6:0]  s0_fa     [0:ParallelNum-1];

    integer l0;
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            valid[0] <= 1'b0;
        end else if (ready[0]) begin
            if (S_AXIS_TVALID) begin
                for (l0 = 0; l0 < ParallelNum; l0 = l0 + 1) begin
                    s0_a[l0]       <= S_AXIS_TDATA[16*l0 +: 16];
                    s0_sa[l0]      <= S_AXIS_TDATA[16*l0 + 15];
                    s0_ea[l0]      <= S_AXIS_TDATA[16*l0 + 14 -: 8];
                    s0_fa[l0]      <= S_AXIS_TDATA[16*l0 + 7  -: 7];
                    s0_is_nan[l0]  <= (S_AXIS_TDATA[16*l0 + 14 -: 8] == 8'hFF) && (S_AXIS_TDATA[16*l0 + 6 -: 7] != 7'd0);
                    s0_is_inf[l0]  <= (S_AXIS_TDATA[16*l0 + 14 -: 8] == 8'hFF) && (S_AXIS_TDATA[16*l0 + 6 -: 7] == 7'd0);
                    s0_is_zero[l0] <= (S_AXIS_TDATA[16*l0 + 14 -: 8] == 8'd0)   && (S_AXIS_TDATA[16*l0 + 6 -: 7] == 7'd0);
                    s0_approx[l0]  <= (APPROX_FAST && (S_AXIS_TDATA[16*l0 + 15] == 1'b0) &&
                                        (S_AXIS_TDATA[16*l0 + 14 -: 8] >= 8'd135) &&
                                        (S_AXIS_TDATA[16*l0 + 14 -: 8] != 8'hFF));
                end
                valid[0] <= 1'b1;
            end else begin
                valid[0] <= 1'b0;
            end
        end
    end

    // Stage 1: effective exponents and significands
    reg [7:0]  s1_ea_eff [0:ParallelNum-1];
    reg [10:0] s1_ma_ext [0:ParallelNum-1];
    reg        s1_sa     [0:ParallelNum-1];
    // carry forward flags and a
    reg [15:0] s1_a      [0:ParallelNum-1];
    reg        s1_is_nan [0:ParallelNum-1];
    reg        s1_is_inf [0:ParallelNum-1];
    reg        s1_is_zero[0:ParallelNum-1];
    reg        s1_approx [0:ParallelNum-1];
    integer l1;
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            valid[1] <= 1'b0;
        end else if (ready[1]) begin
            if (valid[0]) begin
                for (l1 = 0; l1 < ParallelNum; l1 = l1 + 1) begin
                    s1_sa[l1] <= s0_sa[l1];
                    if (s0_ea[l1] == 8'd0) begin
                        s1_ea_eff[l1] <= 8'd1;
                        s1_ma_ext[l1] <= {1'b0, s0_fa[l1], 3'b000};
                    end else begin
                        s1_ea_eff[l1] <= s0_ea[l1];
                        s1_ma_ext[l1] <= {1'b1, s0_fa[l1], 3'b000};
                    end
                    s1_a[l1]       <= s0_a[l1];
                    s1_is_nan[l1]  <= s0_is_nan[l1];
                    s1_is_inf[l1]  <= s0_is_inf[l1];
                    s1_is_zero[l1] <= s0_is_zero[l1];
                    s1_approx[l1]  <= s0_approx[l1];
                end
                valid[1] <= 1'b1;
            end else begin
                valid[1] <= 1'b0;
            end
        end
    end

    // Stage 2: choose big/small and their signs
    reg [7:0]  s2_e_big  [0:ParallelNum-1];
    reg [10:0] s2_m_big  [0:ParallelNum-1];
    reg        s2_s_big  [0:ParallelNum-1];
    reg [7:0]  s2_e_small[0:ParallelNum-1];
    reg [10:0] s2_m_small[0:ParallelNum-1];
    reg        s2_s_small[0:ParallelNum-1];
    // carry forward
    reg [15:0] s2_a      [0:ParallelNum-1];
    reg        s2_is_nan [0:ParallelNum-1];
    reg        s2_is_inf [0:ParallelNum-1];
    reg        s2_is_zero[0:ParallelNum-1];
    reg        s2_approx [0:ParallelNum-1];
    integer l2;
    reg [7:0]  eb_eff;
    reg [10:0] mb_ext;
    reg a_bigger;
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            valid[2] <= 1'b0;
        end else if (ready[2]) begin
            if (valid[1]) begin
                for (l2 = 0; l2 < ParallelNum; l2 = l2 + 1) begin
                    // constant for +1.0
                    eb_eff = 8'd127;
                    mb_ext = {1'b1, 7'd0, 3'b000};
                    if (s1_ea_eff[l2] > eb_eff) a_bigger = 1'b1;
                    else if (s1_ea_eff[l2] < eb_eff) a_bigger = 1'b0;
                    else a_bigger = (s1_ma_ext[l2][10:3] >= mb_ext[10:3]);

                    if (a_bigger) begin
                        s2_e_big[l2]   <= s1_ea_eff[l2];
                        s2_m_big[l2]   <= s1_ma_ext[l2];
                        s2_s_big[l2]   <= s1_sa[l2];
                        s2_e_small[l2] <= eb_eff;
                        s2_m_small[l2] <= mb_ext;
                        s2_s_small[l2] <= 1'b0;
                    end else begin
                        s2_e_big[l2]   <= eb_eff;
                        s2_m_big[l2]   <= mb_ext;
                        s2_s_big[l2]   <= 1'b0;
                        s2_e_small[l2] <= s1_ea_eff[l2];
                        s2_m_small[l2] <= s1_ma_ext[l2];
                        s2_s_small[l2] <= s1_sa[l2];
                    end
                    s2_a[l2]       <= s1_a[l2];
                    s2_is_nan[l2]  <= s1_is_nan[l2];
                    s2_is_inf[l2]  <= s1_is_inf[l2];
                    s2_is_zero[l2] <= s1_is_zero[l2];
                    s2_approx[l2]  <= s1_approx[l2];
                end
                valid[2] <= 1'b1;
            end else begin
                valid[2] <= 1'b0;
            end
        end
    end

    // Stage 3: shift amount
    reg [3:0]  s3_sh     [0:ParallelNum-1];
    // carry forward
    reg [7:0]  s3_e_big  [0:ParallelNum-1];
    reg [10:0] s3_m_big  [0:ParallelNum-1];
    reg        s3_s_big  [0:ParallelNum-1];
    reg [7:0]  s3_e_small[0:ParallelNum-1];
    reg [10:0] s3_m_small[0:ParallelNum-1];
    reg        s3_s_small[0:ParallelNum-1];
    reg [15:0] s3_a      [0:ParallelNum-1];
    reg        s3_is_nan [0:ParallelNum-1];
    reg        s3_is_inf [0:ParallelNum-1];
    reg        s3_is_zero[0:ParallelNum-1];
    reg        s3_approx [0:ParallelNum-1];
    integer l3;
    reg [7:0] delta;
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            valid[3] <= 1'b0;
        end else if (ready[3]) begin
            if (valid[2]) begin
                for (l3 = 0; l3 < ParallelNum; l3 = l3 + 1) begin
                    s3_e_big[l3]    <= s2_e_big[l3];
                    s3_m_big[l3]    <= s2_m_big[l3];
                    s3_s_big[l3]    <= s2_s_big[l3];
                    s3_e_small[l3]  <= s2_e_small[l3];
                    s3_m_small[l3]  <= s2_m_small[l3];
                    s3_s_small[l3]  <= s2_s_small[l3];
                    // shift amount saturate
                    if (s2_e_big[l3] > s2_e_small[l3]) begin
                        // Avoid part-select on expression to silence tool warnings
                        // Compute delta locally then clamp to 11
                        delta = s2_e_big[l3] - s2_e_small[l3];
                        if (delta >= 8'd11)
                            s3_sh[l3] <= 4'd11;
                        else
                            s3_sh[l3] <= delta[3:0];
                    end else begin
                        s3_sh[l3] <= 4'd0;
                    end
                    s3_a[l3]       <= s2_a[l3];
                    s3_is_nan[l3]  <= s2_is_nan[l3];
                    s3_is_inf[l3]  <= s2_is_inf[l3];
                    s3_is_zero[l3] <= s2_is_zero[l3];
                    s3_approx[l3]  <= s2_approx[l3];
                end
                valid[3] <= 1'b1;
            end else begin
                valid[3] <= 1'b0;
            end
        end
    end

    // Stage 4: align smaller mantissa with sticky
    reg [10:0] s4_m_small_shift[0:ParallelNum-1];
    // carry forward
    reg [7:0]  s4_e_big  [0:ParallelNum-1];
    reg [10:0] s4_m_big  [0:ParallelNum-1];
    reg        s4_s_big  [0:ParallelNum-1];
    reg        s4_s_small[0:ParallelNum-1];
    reg [3:0]  s4_sh     [0:ParallelNum-1];
    reg [15:0] s4_a      [0:ParallelNum-1];
    reg        s4_is_nan [0:ParallelNum-1];
    reg        s4_is_inf [0:ParallelNum-1];
    reg        s4_is_zero[0:ParallelNum-1];
    reg        s4_approx [0:ParallelNum-1];
    integer l4;
    reg [10:0] tmp_shift;
    reg lost_nonzero;
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            valid[4] <= 1'b0;
        end else if (ready[4]) begin
            if (valid[3]) begin
                for (l4 = 0; l4 < ParallelNum; l4 = l4 + 1) begin
                   
                    s4_e_big[l4]   <= s3_e_big[l4];
                    s4_m_big[l4]   <= s3_m_big[l4];
                    s4_s_big[l4]   <= s3_s_big[l4];
                    s4_s_small[l4] <= s3_s_small[l4];
                    s4_sh[l4]      <= s3_sh[l4];
                    if (s3_sh[l4] == 0) begin
                        s4_m_small_shift[l4] <= s3_m_small[l4];
                    end else if (s3_sh[l4] >= 4'd11) begin
                        s4_m_small_shift[l4] <= 11'd0;
                        if (s3_m_small[l4] != 11'd0)
                            s4_m_small_shift[l4][0] <= 1'b1; // sticky
                    end else begin
                        tmp_shift   = s3_m_small[l4] >> s3_sh[l4];
                        lost_nonzero = |(s3_m_small[l4] & ((11'd1 << s3_sh[l4]) - 11'd1));
                        if (lost_nonzero)
                            tmp_shift[0] = 1'b1;
                        s4_m_small_shift[l4] <= tmp_shift;
                    end
                    s4_a[l4]       <= s3_a[l4];
                    s4_is_nan[l4]  <= s3_is_nan[l4];
                    s4_is_inf[l4]  <= s3_is_inf[l4];
                    s4_is_zero[l4] <= s3_is_zero[l4];
                    s4_approx[l4]  <= s3_approx[l4];
                end
                valid[4] <= 1'b1;
            end else begin
                valid[4] <= 1'b0;
            end
        end
    end

    // Stage 5: add/sub
    reg [11:0] s5_sum_ext [0:ParallelNum-1];
    reg [7:0]  s5_e_eff   [0:ParallelNum-1];
    reg        s5_sign_res[0:ParallelNum-1];
    reg        s5_addpath [0:ParallelNum-1];
    reg        s5_early_zero[0:ParallelNum-1];
    // carry forward
    reg [15:0] s5_a      [0:ParallelNum-1];
    reg        s5_is_nan [0:ParallelNum-1];
    reg        s5_is_inf [0:ParallelNum-1];
    reg        s5_is_zero[0:ParallelNum-1];
    reg        s5_approx [0:ParallelNum-1];
    integer l5;
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            valid[5] <= 1'b0;
        end else if (ready[5]) begin
            if (valid[4]) begin
                for (l5 = 0; l5 < ParallelNum; l5 = l5 + 1) begin
                    if (s4_s_big[l5] == s4_s_small[l5]) begin
                        s5_sum_ext[l5]  <= {1'b0, s4_m_big[l5]} + {1'b0, s4_m_small_shift[l5]};
                        s5_sign_res[l5] <= s4_s_big[l5];
                        s5_e_eff[l5]    <= s4_e_big[l5];
                        s5_addpath[l5]  <= 1'b1;
                        s5_early_zero[l5] <= 1'b0;
                    end else begin
                        s5_addpath[l5] <= 1'b0;
                        if (s4_m_big[l5] >= s4_m_small_shift[l5]) begin
                            s5_sum_ext[l5]  <= {1'b0, (s4_m_big[l5] - s4_m_small_shift[l5])};
                            s5_sign_res[l5] <= s4_s_big[l5];
                        end else begin
                            s5_sum_ext[l5]  <= {1'b0, (s4_m_small_shift[l5] - s4_m_big[l5])};
                            s5_sign_res[l5] <= s4_s_small[l5];
                        end
                        s5_e_eff[l5]    <= s4_e_big[l5];
                        s5_early_zero[l5] <= (s4_m_big[l5] == s4_m_small_shift[l5]);
                    end
                    s5_a[l5]       <= s4_a[l5];
                    s5_is_nan[l5]  <= s4_is_nan[l5];
                    s5_is_inf[l5]  <= s4_is_inf[l5];
                    s5_is_zero[l5] <= s4_is_zero[l5];
                    s5_approx[l5]  <= s4_approx[l5];
                end
                valid[5] <= 1'b1;
            end else begin
                valid[5] <= 1'b0;
            end
        end
    end

    // Stage 6: normalization
    reg [11:0] s6_sum_ext [0:ParallelNum-1];
    reg [7:0]  s6_e_eff   [0:ParallelNum-1];
    reg        s6_sign_res[0:ParallelNum-1];
    reg        s6_zero    [0:ParallelNum-1];
    // carry forward specials
    reg [15:0] s6_a      [0:ParallelNum-1];
    reg        s6_is_nan [0:ParallelNum-1];
    reg        s6_is_inf [0:ParallelNum-1];
    reg        s6_is_zero[0:ParallelNum-1];
    reg        s6_approx [0:ParallelNum-1];
    integer l6, it6;
    reg [11:0] sum_ext;
    reg [7:0]  e_eff;
    reg        old_lsb;
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            valid[6] <= 1'b0;
        end else if (ready[6]) begin
            if (valid[5]) begin
                for (l6 = 0; l6 < ParallelNum; l6 = l6 + 1) begin
                    
                    sum_ext = s5_sum_ext[l6];
                    e_eff   = s5_e_eff[l6];
                    if (s5_addpath[l6]) begin
                        if (sum_ext[11]) begin
                            old_lsb = sum_ext[0];
                            sum_ext = {1'b0, sum_ext[11:1]};
                            sum_ext[0] = sum_ext[0] | old_lsb;
                            e_eff = e_eff + 8'd1;
                        end
                        s6_zero[l6] <= 1'b0;
                    end else begin
                        if (s5_early_zero[l6]) begin
                            sum_ext = 12'd0;
                            s6_zero[l6] <= 1'b1;
                        end else begin
                            s6_zero[l6] <= 1'b0;
                            for (it6 = 0; it6 < 12; it6 = it6 + 1) begin
                                if ((sum_ext[10] == 1'b0) && (e_eff > 8'd1) && (sum_ext[10:0] != 11'd0)) begin
                                    sum_ext = {sum_ext[10:0], 1'b0};
                                    e_eff   = e_eff - 8'd1;
                                end
                            end
                        end
                    end
                    s6_sum_ext[l6]  <= sum_ext;
                    s6_e_eff[l6]    <= e_eff;
                    s6_sign_res[l6] <= s5_sign_res[l6];
                    s6_a[l6]        <= s5_a[l6];
                    s6_is_nan[l6]   <= s5_is_nan[l6];
                    s6_is_inf[l6]   <= s5_is_inf[l6];
                    s6_is_zero[l6]  <= s5_is_zero[l6];
                    s6_approx[l6]   <= s5_approx[l6];
                end
                valid[6] <= 1'b1;
            end else begin
                valid[6] <= 1'b0;
            end
        end
    end

    // Stage 7: e_field and GRS extraction
    reg [7:0]  s7_e_field[0:ParallelNum-1];
    reg [6:0]  s7_frac_pre[0:ParallelNum-1];
    reg        s7_guard  [0:ParallelNum-1];
    reg        s7_round  [0:ParallelNum-1];
    reg        s7_sticky [0:ParallelNum-1];
    reg        s7_sign   [0:ParallelNum-1];
    // carry forward specials
    reg [15:0] s7_a      [0:ParallelNum-1];
    reg        s7_is_nan [0:ParallelNum-1];
    reg        s7_is_inf [0:ParallelNum-1];
    reg        s7_is_zero[0:ParallelNum-1];
    reg        s7_approx [0:ParallelNum-1];
    integer l7;
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            valid[7] <= 1'b0;
        end else if (ready[7]) begin
            if (valid[6]) begin
                for (l7 = 0; l7 < ParallelNum; l7 = l7 + 1) begin
                    s7_e_field[l7] <= (s6_sum_ext[l7][10] == 1'b1) ? s6_e_eff[l7] : 8'd0;
                    s7_frac_pre[l7]<= s6_sum_ext[l7][9:3];
                    s7_guard[l7]   <= s6_sum_ext[l7][2];
                    s7_round[l7]   <= s6_sum_ext[l7][1];
                    s7_sticky[l7]  <= s6_sum_ext[l7][0];
                    s7_sign[l7]    <= s6_sign_res[l7];
                    s7_a[l7]       <= s6_a[l7];
                    s7_is_nan[l7]  <= s6_is_nan[l7];
                    s7_is_inf[l7]  <= s6_is_inf[l7];
                    s7_is_zero[l7] <= s6_is_zero[l7];
                    s7_approx[l7]  <= s6_approx[l7];
                end
                valid[7] <= 1'b1;
            end else begin
                valid[7] <= 1'b0;
            end
        end
    end

    // Stage 8: rounding
    reg [7:0]  s8_frac_round_ext[0:ParallelNum-1];
    reg [7:0]  s8_e_field      [0:ParallelNum-1];
    reg        s8_sign         [0:ParallelNum-1];
    // carry forward specials
    reg [15:0] s8_a      [0:ParallelNum-1];
    reg        s8_is_nan [0:ParallelNum-1];
    reg        s8_is_inf [0:ParallelNum-1];
    reg        s8_is_zero[0:ParallelNum-1];
    reg        s8_approx [0:ParallelNum-1];
    integer l8;
    reg inc;
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            valid[8] <= 1'b0;
        end else if (ready[8]) begin
            if (valid[7]) begin
                for (l8 = 0; l8 < ParallelNum; l8 = l8 + 1) begin
                   
                    inc = s7_guard[l8] & (s7_round[l8] | s7_sticky[l8] | s7_frac_pre[l8][0]);
                    s8_frac_round_ext[l8] <= {1'b0, s7_frac_pre[l8]} + {7'd0, inc};
                    s8_e_field[l8]        <= s7_e_field[l8];
                    s8_sign[l8]           <= s7_sign[l8];
                    s8_a[l8]              <= s7_a[l8];
                    s8_is_nan[l8]         <= s7_is_nan[l8];
                    s8_is_inf[l8]         <= s7_is_inf[l8];
                    s8_is_zero[l8]        <= s7_is_zero[l8];
                    s8_approx[l8]         <= s7_approx[l8];
                end
                valid[8] <= 1'b1;
            end else begin
                valid[8] <= 1'b0;
            end
        end
    end

    // Stage 9: exponent carry, special/approx override, pack
    reg [16*ParallelNum-1:0] out_bus;
    integer l9;
    reg [7:0] e_field;
    reg [7:0] frac_round_ext;
    reg       frac_carry;
    reg [15:0] packed;
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            valid[9] <= 1'b0;
            out_bus  <= {16*ParallelNum{1'b0}};
        end else if (ready[9]) begin
            if (valid[8]) begin
                for (l9 = 0; l9 < ParallelNum; l9 = l9 + 1) begin
                    
                    e_field        = s8_e_field[l9];
                    frac_round_ext = s8_frac_round_ext[l9];
                    frac_carry     = frac_round_ext[7];
                    if (frac_carry) begin
                        if (e_field == 8'd0) begin
                            e_field        = 8'd1;
                            frac_round_ext = 8'd0;
                        end else begin
                            e_field        = e_field + 8'd1;
                            frac_round_ext = 8'd0;
                        end
                    end
                    if (e_field >= 8'hFF) begin
                        packed = {s8_sign[l9], 8'hFF, 7'd0};
                    end else begin
                        packed = {s8_sign[l9], e_field, frac_round_ext[6:0]};
                    end
                    // Special / approx overrides
                    if (s8_is_nan[l9]) begin
                        out_bus[16*l9 +: 16] <= {1'b0, 8'hFF, 7'b1000000};
                    end else if (s8_is_inf[l9]) begin
                        out_bus[16*l9 +: 16] <= s8_a[l9];
                    end else if (s8_is_zero[l9]) begin
                        out_bus[16*l9 +: 16] <= 16'h3F80; // 1.0
                    end else if (s8_approx[l9]) begin
                        out_bus[16*l9 +: 16] <= s8_a[l9];
                    end else begin
                        out_bus[16*l9 +: 16] <= packed;
                    end
                end
                valid[9] <= 1'b1;
            end else begin
                valid[9] <= 1'b0;
            end
        end
    end

    assign M_AXIS_TDATA  = out_bus;
    assign M_AXIS_TVALID = valid[9];
end
endgenerate

endmodule
