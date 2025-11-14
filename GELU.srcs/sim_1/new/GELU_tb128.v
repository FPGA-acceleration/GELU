`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2025/10/26 13:02:30
// Design Name: 
// Module Name: GELU_tb128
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


module GELU_tb128();
// Configuration
    parameter integer ParallelNum  = 16;                 // 8 lanes of bf16
    parameter integer DATA_WIDTH   = 16*ParallelNum;    // 
    parameter integer CLK_PERIOD   = 10;                // 100 MHz
    parameter integer NUM_ELEMENTS = 64*768;            // number of scalar BF16 inputs

    // Clock and reset
    reg aclk    = 1'b0;
    reg aresetn = 1'b0;
    always #(CLK_PERIOD/2) aclk = ~aclk;

    // AXIS inputs (vectorized BF16)
    reg  [DATA_WIDTH-1:0] S_AXIS_0_tdata;
    reg                   S_AXIS_0_tvalid;
    wire                  S_AXIS_0_tready;

    // Optional second input (keep for compatibility with prior BD)
    reg  [DATA_WIDTH-1:0] S_AXIS_A_0_tdata;
    reg                   S_AXIS_A_0_tvalid;
    wire                  S_AXIS_A_0_tready;

    // AXIS outputs (vectorized BF16)
    wire [DATA_WIDTH-1:0] M_AXIS_RESULT_0_tdata;
    wire                  M_AXIS_RESULT_0_tvalid;
    reg                   M_AXIS_RESULT_0_tready = 1'b1;

    // DUT: Block design wrapper (update the instance if your wrapper name/ports differ)
    GELU_v1_wrapper u_gelu (
        .M_AXIS_0_tdata(M_AXIS_RESULT_0_tdata),
        .M_AXIS_0_tready(M_AXIS_RESULT_0_tready),
        .M_AXIS_0_tvalid(M_AXIS_RESULT_0_tvalid),
        .S_AXIS_0_tdata(S_AXIS_0_tdata),
        .S_AXIS_0_tready(S_AXIS_0_tready),
        .S_AXIS_0_tvalid(S_AXIS_0_tvalid),
        .S_AXIS_1_tdata(S_AXIS_A_0_tdata),
        .S_AXIS_1_tready(S_AXIS_A_0_tready),
        .S_AXIS_1_tvalid(S_AXIS_A_0_tvalid),
        .aclk_0(aclk),
        .aresetn_0(aresetn)
    );

    // Storage
    reg [15:0] in_mem  [0:NUM_ELEMENTS-1];   // scalar BF16 inputs
    integer fd_in;
    integer fd_out;
    integer nbytes;
    integer i;
    // Load input file and fix endianness if needed
    initial begin
        fd_in  = $fopen("X_test_tensor_bf16.bin", "rb");
        if (fd_in == 0) begin
            $display("ERROR: cannot open input file X_test_tensor_bf16.bin");
            $finish;
        end
        nbytes = $fread(in_mem, fd_in);
        $fclose(fd_in);
        // Swap bytes per prior flow
        for (i = 0; i < NUM_ELEMENTS; i = i + 1) begin
            in_mem[i] = {in_mem[i][7:0], in_mem[i][15:8]};
        end
        $display("%0d bytes loaded from X_test_tensor_bf16.bin", nbytes);
    end

    initial begin
        fd_out = $fopen("result_vec.txt", "wb");
        if (fd_out == 0) begin
            $display("ERROR: cannot open output file result_vec.txt");
            $finish;
        end
        $display("result file opened");
    end

    // Drive inputs lane-packed; capture outputs and write bytes low->high per lane
    integer idx;
    integer beats;
    integer sent_elems;
    reg [15:0] v[0:ParallelNum-1];
    integer l;
    integer src_i;
    initial begin
        // init
        S_AXIS_0_tvalid   = 1'b0;
        S_AXIS_A_0_tvalid = 1'b0;
        S_AXIS_0_tdata    = {DATA_WIDTH{1'b0}};
        S_AXIS_A_0_tdata  = {DATA_WIDTH{1'b0}};
        aresetn           = 1'b0;

        // reset
        repeat(10) @(posedge aclk);
        aresetn = 1'b1;
        repeat(5) @(posedge aclk);

        beats = (NUM_ELEMENTS + ParallelNum - 1) / ParallelNum;
        sent_elems = 0;
        for (idx = 0; idx < beats; idx = idx + 1) begin
            // fetch up to 8 elements (pad with zeros at tail)
            for (l = 0; l < ParallelNum; l = l + 1) begin
                src_i = idx*ParallelNum + l;
                v[l] = (src_i < NUM_ELEMENTS) ? in_mem[src_i] : 16'h0000;
            end
            // Pack lanes into vector bus according to ParallelNum
            S_AXIS_0_tdata = {DATA_WIDTH{1'b0}};
            for (l = 0; l < ParallelNum; l = l + 1) begin
                S_AXIS_0_tdata[16*l +: 16] = v[l];
            end
            S_AXIS_A_0_tdata  = S_AXIS_0_tdata; // mirror to second stream if present
            S_AXIS_0_tvalid   = 1'b1;
            S_AXIS_A_0_tvalid = 1'b1;

            // wait until ready, then advance one cycle to transfer
            // wait (S_AXIS_0_tready && S_AXIS_A_0_tready);
            @(posedge aclk);
            S_AXIS_0_tvalid   = 1'b0;
            S_AXIS_A_0_tvalid = 1'b0;
            // @(posedge aclk);
        end

        // allow pipeline flush
        repeat(2000) @(posedge aclk);
        $display("Input stream completed");
        $finish;
    end

    // Output capture: write each lane as 2 bytes (low, high)
    integer l2;
    integer out_count;
    reg [15:0] y;
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            out_count <= 0;
        end else begin
            if (M_AXIS_RESULT_0_tvalid && M_AXIS_RESULT_0_tready) begin
                for (l2 = 0; l2 < ParallelNum; l2 = l2 + 1) begin
                    y = M_AXIS_RESULT_0_tdata[16*l2 +: 16];
                    $fwrite(fd_out, "%c", y[7:0]);
                    $fwrite(fd_out, "%c", y[15:8]);
                    out_count <= out_count + 1;
                end
            end
        end
    end

    // Close when done
    always @(posedge aclk) begin
        if (aresetn && (out_count >= NUM_ELEMENTS)) begin
            $display("All outputs captured (>= %0d), closing file", NUM_ELEMENTS);
            $fclose(fd_out);
            $stop;
        end
    end

    // Always ready (can add backpressure if needed)
    initial begin
        M_AXIS_RESULT_0_tready = 1'b1;
    end

    // Timeout guard
    initial begin
        #10000000; // 10 ms
        $display("Simulation timeout!");
        $fclose(fd_out);
        $finish;
    end

endmodule
