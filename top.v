// Board top level for the peripheral demos.
// DISPLAY_TEXT is an optional fixed test pattern for the seven-segment display.
module top #(
    parameter [127:0] DISPLAY_TEXT = ""
) (
    input  wire clk,      // 50 MHz board oscillator
    input  wire reset_n,  // Active-low reset
    input  wire key1_n,
    input  wire key2_n,
    output wire ds,       // 74HC595 serial data
    output wire sh_cp,    // 74HC595 shift clock
    output wire st_cp,    // 74HC595 output latch clock
    output wire [3:0] user_led, // Active-high LEDs D0 through D3
    inout  wire oled_scl,
    inout  wire oled_sda,
    input  wire uart_rx,
    output wire uart_tx,
    input  wire hdmi_hpd,
    output wire hdmi_clk_p,
    output wire hdmi_clk_n,
    output wire [2:0] hdmi_data_p,
    output wire [2:0] hdmi_data_n,
    input  wire eth_rx_clk,
    input  wire [3:0] eth_rxd,
    input  wire eth_rx_ctl,
    output wire eth_tx_clk,
    output wire [3:0] eth_txd,
    output wire eth_tx_ctl,
    output wire eth_reset_n,
    output wire eth_mdc,
    inout  wire eth_mdio
`ifdef ACG525_DDR3
    ,
    output wire [13:0]  ddr_addr,
    output wire [2:0]   ddr_bank,
    output wire         ddr_cs_n,
    output wire         ddr_ras_n,
    output wire         ddr_cas_n,
    output wire         ddr_we_n,
    output wire         ddr_ck,
    output wire         ddr_ck_n,
    output wire         ddr_cke,
    output wire         ddr_odt,
    output wire         ddr_reset_n,
    output wire [1:0]   ddr_dm,
    inout  wire [15:0]  ddr_dq,
    inout  wire [1:0]   ddr_dqs,
    inout  wire [1:0]   ddr_dqs_n
`endif
);
    // The decimal points divide the time into HH.MM.SS.hh.
    localparam [7:0] CLOCK_POINTS = 8'b0101_0100;
    wire [31:0] clock_value;
    wire oled_scl_low, oled_sda_low, oled_bus_released;
    wire rtc_scl_low, rtc_sda_low, rtc_bus_busy;
    wire [13:0] calendar_date;
    wire [1:0] hdmi_clock_status;
    reg [2:0] hdmi_status_meta, hdmi_status;
    wire [3:0] sweep_led;
    wire [2:0] keys_pressed;
    reg [18:0] key2_debounce_count;
    reg key2_stable_pressed;
    reg hdmi_muted;
    wire [7:0] ddr3_status;
    wire [7:0] ethernet_status;

    // A pressed button lights its matching LED. With all buttons up, show the sweep.
    assign user_led = (|keys_pressed) ? {1'b0, keys_pressed} : sweep_led;

    // Sample HDMI status twice before reporting it on the board-clock UART.
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            hdmi_status_meta <= 3'd0;
            hdmi_status <= 3'd0;
        end else begin
            hdmi_status_meta <= {hdmi_clock_status, hdmi_hpd};
            hdmi_status <= hdmi_status_meta;
        end
    end

    // 500,000 clocks at 50 MHz give 10 ms. Any bounce back to the old state
    // restarts the count. Accept both transitions but toggle mute only on a press.
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            key2_debounce_count <= 19'd0;
            key2_stable_pressed <= 1'b0;
            hdmi_muted <= 1'b0;
        end else if (keys_pressed[2] == key2_stable_pressed) begin
            key2_debounce_count <= 19'd0;
        end else if (key2_debounce_count == 19'd499999) begin
            key2_debounce_count <= 19'd0;
            key2_stable_pressed <= keys_pressed[2];
            if (keys_pressed[2])
                hdmi_muted <= !hdmi_muted;
        end else begin
            key2_debounce_count <= key2_debounce_count + 19'd1;
        end
    end

    // I²C is open drain. Either controller may pull a line low. When both
    // release it with high impedance (Z), the board's pull-up makes it high.
    assign oled_scl = (oled_scl_low || rtc_scl_low) ? 1'b0 : 1'bz;
    assign oled_sda = (oled_sda_low || rtc_sda_low) ? 1'b0 : 1'bz;

    // Pack eight hexadecimal digits into bits 31:0 and their points into bits 39:32.
    // Verilog packs the rightmost character into the lowest byte, so a period
    // is encountered before the digit it belongs to.
    function [39:0] display_7seg;
        input [127:0] display_text;
        integer char_index;
        integer digit_index;
        reg [7:0] character;
        reg [3:0] digit;
        reg point;
        begin
            display_7seg = 40'd0;
            digit_index = 0;
            point = 1'b0;
            for (char_index = 0; char_index < 16; char_index = char_index + 1) begin
                character = display_text[char_index * 8 +: 8];
                if (character == ".") begin
                    point = 1'b1;
                end else if (character != 8'd0 && digit_index < 8) begin
                    if (character >= "0" && character <= "9")
                        digit = character[3:0];
                    else if ((character | 8'h20) >= "a" && (character | 8'h20) <= "f")
                        digit = character[3:0] + 4'd9;
                    else
                        digit = 4'd0;

                    display_7seg[digit_index * 4 +: 4] = digit;
                    display_7seg[32 + digit_index] = point;
                    digit_index = digit_index + 1;
                    point = 1'b0;
                end
            end
        end
    endfunction

    // The test string is a parameter, so conversion happens at build time.
    localparam [39:0] DISPLAY_FRAME = display_7seg(DISPLAY_TEXT);

    buttons user_buttons (
        .clk(clk),
        .key0_n(reset_n),
        .key1_n(key1_n),
        .key2_n(key2_n),
        .pressed(keys_pressed)
    );

    led_sweep scanner (
        .clk(clk),
        .reset_n(reset_n),
        .user_led(sweep_led)
    );

    // The OLED initializes first. The drivers use bus_released and bus_busy
    // to take turns on the shared bus after startup.
    oled_display panel (
        .clk(clk),
        .reset_n(reset_n),
        .scl(oled_scl),
        .sda(oled_sda),
        .scl_low(oled_scl_low),
        .sda_low(oled_sda_low),
        .calendar_date(calendar_date),
        .rtc_busy(rtc_bus_busy),
        .bus_released(oled_bus_released)
    );

    rtc_clock wall_clock (
        .clk(clk),
        .reset_n(reset_n),
        .bus_ready(oled_bus_released),
        .scl(oled_scl),
        .sda(oled_sda),
        .scl_low(rtc_scl_low),
        .sda_low(rtc_sda_low),
        .uart_rx(uart_rx),
        .uart_tx(uart_tx),
        .clock_value(clock_value),
        .calendar_date(calendar_date),
        .bus_busy(rtc_bus_busy),
        .hdmi_status(hdmi_status),
        .ddr3_status(ddr3_status),
        .ethernet_status(ethernet_status)
    );

    seven_segment display (
        .clk(clk),
        .reset_n(reset_n),
        .value(DISPLAY_TEXT == 0 ? clock_value : DISPLAY_FRAME[31:0]),
        .decimal_points(DISPLAY_TEXT == 0 ? CLOCK_POINTS : DISPLAY_FRAME[39:32]),
        .ds(ds),
        .sh_cp(sh_cp),
        .st_cp(st_cp)
    );

    // The DDR3 build adds the memory pins, PHY, and startup test.
`ifdef ACG525_DDR3
    ddr3_demo memory (
        .clk(clk),
        .reset_n(reset_n),
        .status(ddr3_status),
        .ddr_addr(ddr_addr),
        .ddr_bank(ddr_bank),
        .ddr_cs_n(ddr_cs_n),
        .ddr_ras_n(ddr_ras_n),
        .ddr_cas_n(ddr_cas_n),
        .ddr_we_n(ddr_we_n),
        .ddr_ck(ddr_ck),
        .ddr_ck_n(ddr_ck_n),
        .ddr_cke(ddr_cke),
        .ddr_odt(ddr_odt),
        .ddr_reset_n(ddr_reset_n),
        .ddr_dm(ddr_dm),
        .ddr_dq(ddr_dq),
        .ddr_dqs(ddr_dqs),
        .ddr_dqs_n(ddr_dqs_n)
    );
`else
    assign ddr3_status = 8'hEF; // DDR3 build option disabled
`endif

    hdmi_demo hdmi_output (
        .clk(clk),
        .reset_n(reset_n),
        .audio_muted(hdmi_muted),
        .tmds_clk_p(hdmi_clk_p),
        .tmds_clk_n(hdmi_clk_n),
        .tmds_data_p(hdmi_data_p),
        .tmds_data_n(hdmi_data_n),
        .status(hdmi_clock_status)
    );

    ethernet_demo ethernet (
        .clk(clk), .reset_n(reset_n),
        .rx_clk(eth_rx_clk), .rxd(eth_rxd), .rx_ctl(eth_rx_ctl),
        .tx_clk(eth_tx_clk), .txd(eth_txd), .tx_ctl(eth_tx_ctl),
        .phy_reset_n(eth_reset_n), .mdc(eth_mdc), .mdio(eth_mdio),
        .status(ethernet_status)
    );
endmodule
