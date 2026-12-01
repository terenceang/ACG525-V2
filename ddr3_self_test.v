// Write the whole rank before reading it back. This catches addresses that
// accidentally point to the same cells. Repeat with the opposite data bits.
module ddr3_self_test #(
    parameter integer BURST_INDEX_BITS = 24
) (
    input  wire         clk,
    input  wire         reset,
    input  wire         calibrated,
    input  wire         command_ready,
    input  wire         write_ready,
    output wire [2:0]   command,
    output wire         command_enable,
    output wire [27:0]  address,
    output wire         write_enable,
    output wire [127:0] write_data,
    input  wire         read_valid,
    input  wire         read_end,
    input  wire [127:0] read_data,
    output wire         done,
    output wire         failed
);
    localparam [2:0] WAIT_CALIBRATION = 3'd0,
                     WRITE_BURST      = 3'd1,
                     READ_COMMAND     = 3'd2,
                     READ_RESPONSE    = 3'd3,
                     PASSED           = 3'd4,
                     FAILED           = 3'd5;

    reg [2:0] state;
    reg [BURST_INDEX_BITS-1:0] burst_index;
    reg inverted_pass;
    reg [19:0] idle_cycles;

    wire [23:0] burst_number = {{(24 - BURST_INDEX_BITS){1'b0}}, burst_index};
    wire final_burst = &burst_index;
    wire [31:0] word = {8'hA5, burst_number};
    wire [127:0] pattern = {word ^ 32'h6996_5AA5, ~word, word ^ 32'h3CC3_C33C, word};

    // Addresses count x16 words. The three low bits stay zero for an
    // eight-word burst. The high bit selects rank 0, the only fitted rank.
    assign address = {1'b0, burst_number, 3'b000};
    assign write_data = inverted_pass ? ~pattern : pattern;
    assign write_enable = state == WRITE_BURST && calibrated && command_ready && write_ready;
    assign command_enable = write_enable || (state == READ_COMMAND && calibrated && command_ready);
    assign command = state == WRITE_BURST ? 3'b000 : 3'b001;
    assign done = state == PASSED || state == FAILED;
    assign failed = state == FAILED;

    always @(posedge clk) begin
        if (reset) begin
            state <= WAIT_CALIBRATION;
            burst_index <= 0;
            inverted_pass <= 1'b0;
            idle_cycles <= 20'd0;
        end else begin
            case (state)
                WAIT_CALIBRATION: begin
                    if (calibrated)
                        state <= WRITE_BURST;
                end
                WRITE_BURST: begin
                    // BL8 on the 1:4 interface fits into one 128-bit beat.
                    // Accept the command and all write data on the same edge.
                    if (write_enable) begin
                        idle_cycles <= 20'd0;
                        burst_index <= burst_index + 1'b1;
                        if (final_burst)
                            state <= READ_COMMAND;
                    end
                end
                READ_COMMAND: begin
                    if (command_enable) begin
                        idle_cycles <= 20'd0;
                        state <= READ_RESPONSE;
                    end
                end
                READ_RESPONSE: begin
                    if (read_valid) begin
                        idle_cycles <= 20'd0;
                        burst_index <= burst_index + 1'b1;
                        if (!read_end || read_data != write_data)
                            state <= FAILED;
                        else if (!final_burst)
                            state <= READ_COMMAND;
                        else if (inverted_pass)
                            state <= PASSED;
                        else begin
                            inverted_pass <= 1'b1;
                            state <= WRITE_BURST;
                        end
                    end
                end
                default: begin end
            endcase

            // A stalled command or missing read response must report an error.
            // One million user clocks is about 21 ms at 50 MHz.
            if ((state == WRITE_BURST && !write_enable) ||
                (state == READ_COMMAND && !command_enable) ||
                (state == READ_RESPONSE && !read_valid)) begin
                idle_cycles <= idle_cycles + 20'd1;
                if (&idle_cycles)
                    state <= FAILED;
            end
        end
    end
endmodule
