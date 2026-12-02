// Board-specific RTL8211F/RGMII wiring. The V2 straps enable both PHY delays.
module ethernet_demo #(
    parameter [47:0] MAC_ADDRESS = 48'h02_00_00_05_25_02,
    parameter [31:0] IPV4_ADDRESS = 32'hc0_a8_00_02,
    parameter [15:0] UDP_PORT = 16'd5000
) (
    input  wire clk,
    input  wire reset_n,
    input  wire rx_clk,
    input  wire [3:0] rxd,
    input  wire rx_ctl,
    output wire tx_clk,
    output wire [3:0] txd,
    output wire tx_ctl,
    output wire phy_reset_n,
    output wire mdc,
    inout  wire mdio,
    output wire [7:0] status
);
    wire [3:0] link_status;
    reg packet_enable;
    reg [1:0] rx_running;
    wire [7:0] rx_byte, tx_byte;
    wire rx_valid, rx_ctl_fall, tx_valid;

    assign status = {4'hb, link_status};
    ethernet_phy phy (
        .clk(clk), .reset_n(reset_n), .phy_reset_n(phy_reset_n),
        .mdc(mdc), .mdio(mdio), .link_status(link_status)
    );

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n)
            packet_enable <= 0;
        else
            packet_enable <= link_status == 4'b1011;
    end

    // Use the PHY's 125 MHz RXC for both directions in this demo. The
    // forwarded TXC is edge-aligned with TXD at the pins. PHY TXDLY shifts
    // its sampling point internally. Release packet reset in the RX domain.
    always @(posedge rx_clk or negedge packet_enable) begin
        if (!packet_enable)
            rx_running <= 0;
        else
            rx_running <= {rx_running[0], 1'b1};
    end

    genvar lane;
    generate
        for (lane = 0; lane < 4; lane = lane + 1) begin : rgmii_lane
            IDDR capture (.CLK(rx_clk), .D(rxd[lane]), .Q0(rx_byte[lane]), .Q1(rx_byte[lane+4]));
            ODDR launch (.CLK(rx_clk), .D0(tx_byte[lane]), .D1(tx_byte[lane+4]),
                         .Q0(txd[lane]), .Q1(), .TX(1'b0));
        end
    endgenerate
    IDDR capture_ctl (.CLK(rx_clk), .D(rx_ctl), .Q0(rx_valid), .Q1(rx_ctl_fall));
    ODDR launch_ctl (.CLK(rx_clk), .D0(tx_valid), .D1(tx_valid),
                     .Q0(tx_ctl), .Q1(), .TX(1'b0));
    ODDR forward_clk (.CLK(rx_clk), .D0(1'b1), .D1(1'b0),
                       .Q0(tx_clk), .Q1(), .TX(1'b0));

    ethernet_echo #(.MAC_ADDRESS(MAC_ADDRESS), .IPV4_ADDRESS(IPV4_ADDRESS), .UDP_PORT(UDP_PORT)) echo (
        .clk(rx_clk), .reset_n(rx_running[1]),
        .rx_valid(rx_valid), .rx_error(rx_valid ^ rx_ctl_fall), .rx_byte(rx_byte),
        .tx_valid(tx_valid), .tx_byte(tx_byte)
    );
endmodule
