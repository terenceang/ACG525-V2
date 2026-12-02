// Clause 22 management of the carrier's RTL8211F.
module ethernet_phy #(
    parameter RESET_CYCLES = 1_000_000,
    parameter STARTUP_CYCLES = 5_000_000,
    parameter POLL_CYCLES = 500_000
) (
    input  wire clk,
    input  wire reset_n,
    output reg  phy_reset_n,
    output reg  mdc,
    inout  wire mdio,
    output reg  [3:0] link_status
);
    localparam STARTUP_END = RESET_CYCLES + STARTUP_CYCLES;
    reg [$clog2(STARTUP_END+1)-1:0] startup_count;
    reg [$clog2(POLL_CYCLES+1)-1:0] poll_count;
    reg [5:0] divider;
    reg [5:0] bit_index;
    reg busy, reading, acknowledged;
    reg [15:0] read_data;

    // Address 0 is the RTL8211F's broadcast address. It is unambiguous
    // on the carrier's dedicated bus and works regardless of strap address.
    // Send 32 preamble ones and release MDIO for read turnaround and data.
    wire [31:0] command = reading ? {2'b01, 2'b10, 5'd0, 5'h1a, 18'd0}
                                  : {2'b01, 2'b01, 5'd0, 5'h1f, 2'b10, 16'h0a43};
    assign mdio = busy && !(reading && bit_index < 18)
                ? (bit_index >= 32 || command[bit_index[4:0]]) : 1'bz;

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            startup_count <= 0;
            poll_count <= 0;
            divider <= 0;
            bit_index <= 0;
            busy <= 0;
            mdc <= 0;
            phy_reset_n <= 0;
            reading <= 0;
            acknowledged <= 0;
            read_data <= 0;
            link_status <= 0;
        end else if (startup_count < STARTUP_END) begin
            startup_count <= startup_count + 1'b1;
            if (startup_count == RESET_CYCLES - 1)
                phy_reset_n <= 1;
        end else if (!busy) begin
            if (poll_count != 0) begin
                poll_count <= poll_count - 1'b1;
            end else begin
                busy <= 1;
                bit_index <= 63;
                acknowledged <= 0;
            end
        end else if (divider == 49) begin
            // 500 kHz MDC gives the carrier's 4.7 k pull-up time to settle.
            // Sample on the rising edge and change bits at the falling edge.
            divider <= 0;
            mdc <= !mdc;
            if (!mdc) begin
                if (reading && bit_index == 16)
                    acknowledged <= !mdio;
                if (reading && bit_index < 16)
                    read_data <= {read_data[14:0], mdio};
            end else if (bit_index != 0) begin
                bit_index <= bit_index - 1'b1;
            end else begin
                busy <= 0;
                reading <= !reading;
                if (reading) begin
                    // PHYSR bits 5:2 hold speed, duplex and live link.
                    link_status <= acknowledged ? read_data[5:2] : 4'hf;
                    poll_count <= POLL_CYCLES;
                end
            end
        end else begin
            divider <= divider + 1'b1;
        end
    end
endmodule
