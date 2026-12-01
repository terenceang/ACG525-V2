// Board HDMI transmitter. Generates clocks, builds symbols, and sends them
// out on the four differential pairs at J1.
module hdmi_demo (
    input  wire       clk,
    input  wire       reset_n,
    input  wire       audio_muted,
    output wire       tmds_clk_p,
    output wire       tmds_clk_n,
    output wire [2:0] tmds_data_p,
    output wire [2:0] tmds_data_n,
    output wire [1:0] status
);
    wire reference_clk, reference_locked, pll_locked;
    wire pll_serial_clk, serial_clk, pixel_clk, audio_sample_valid;
    wire [11:0] pixel_x;
    wire [23:0] rgb;
    wire [15:0] pcm;
    wire [15:0] stereo_pcm [1:0];
    wire [9:0] symbols [2:0];
    wire [3:0] serial_lane;
    wire [9:0] lane_word [3:0];
    reg [1:0] clock_ready = 2'b00;
    reg [1:0] video_ready;
    reg [1:0] mute_sync;
    reg [9:0] pll_startup = 10'd0;
    wire pll_reset = !pll_startup[9];
    wire enable_video = reset_n && pll_locked;
    wire video_reset = !video_ready[1];
    assign status = {pll_locked, video_ready[1]};

    // Hold the reference PLL in reset for 512 board-clock cycles at startup
    // and after S0. The counter stops when bit 9 goes high.
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n)
            pll_startup <= 10'd0;
        else if (pll_reset)
            pll_startup <= pll_startup + 10'd1;
    end

    // The first PLL produces 50 × 22 / 20 = 55 MHz. Once it locks, the second
    // produces 55 × 27 / 2 = 742.5 MHz. Dividing by five gives 148.5 MHz.
    hdmi_pll #(.INPUT_FREQ("50"), .IDIV(1), .MDIV(22), .ODIV(20)) reference_pll (
        .management_clk(clk), .clock_in(clk), .pll_reset(pll_reset),
        .clock_out(reference_clk), .pll_locked(reference_locked)
    );

    hdmi_pll #(.INPUT_FREQ("55"), .IDIV(2), .MDIV(27), .ODIV(1)) serial_pll (
        .management_clk(clk), .clock_in(reference_clk), .pll_reset(!reference_locked),
        .clock_out(pll_serial_clk), .pll_locked(pll_locked)
    );

    // Release the asynchronous I/O resets with both clocks stopped.
    // The high-speed clock gate opens two board-clock cycles later.
    always @(posedge clk or negedge enable_video) begin
        if (!enable_video)
            clock_ready <= 2'b00;
        else
            clock_ready <= {clock_ready[0], 1'b1};
    end

    DHCE serial_clock_gate (
        .CLKIN(pll_serial_clk), .CEN(!clock_ready[1]), .CLKOUT(serial_clk)
    );

    CLKDIV #(.DIV_MODE("5")) pixel_divider (
        .HCLKIN(serial_clk), .RESETN(enable_video), .CALIB(1'b1), .CLKOUT(pixel_clk)
    );

    // Once the pixel clock runs, wait two edges before releasing the encoder
    // and pattern generator from reset in their own clock domain.
    always @(posedge pixel_clk or negedge enable_video) begin
        if (!enable_video)
            video_ready <= 2'b00;
        else
            video_ready <= {video_ready[0], 1'b1};
    end

    hdmi_pattern pattern (
        .pixel_clk(pixel_clk), .reset(video_reset), .pixel_x(pixel_x),
        .rgb(rgb), .audio_sample_valid(audio_sample_valid), .audio_sample(pcm)
    );
    // Cross the mute state to the pixel clock and send silence at the normal sample cadence.
    always @(posedge pixel_clk) begin
        if (video_reset)
            mute_sync <= 2'b00;
        else
            mute_sync <= {mute_sync[0], audio_muted};
    end

    // Both channels use the same tone. Muting substitutes a zero sample.
    assign stereo_pcm[0] = mute_sync[1] ? 16'd0 : pcm;
    assign stereo_pcm[1] = stereo_pcm[0];

    // VIC 16 is 1920×1080p60. The encoder provides the x coordinate for the
    // pattern and schedules audio packets during horizontal blanking.
    hdmi #(
        .VIDEO_ID_CODE(16), .VIDEO_REFRESH_RATE(60.0),
        .AUDIO_RATE(48000), .AUDIO_BIT_WIDTH(16)
    ) encoder (
        .clk_pixel(pixel_clk), .audio_sample_valid(audio_sample_valid), .reset(video_reset),
        .rgb(rgb), .audio_sample_word(stereo_pcm),
        .tmds_internal(symbols), .cx(pixel_x), .cy(),
        .frame_width(), .frame_height(), .screen_width(), .screen_height()
    );

    assign lane_word[0] = symbols[0];
    assign lane_word[1] = symbols[1];
    assign lane_word[2] = symbols[2];
    // Five high bits followed by five low bits reproduce the pixel clock
    // on the fourth pair with the same serializer delay as the data lanes.
    assign lane_word[3] = 10'b0000011111;

    // OSER10 loads one word per pixel and shifts two bits per fast clock.
    for (genvar lane = 0; lane < 4; lane = lane + 1) begin : serialize
        OSER10 output_shift (
            .PCLK(pixel_clk), .FCLK(serial_clk), .RESET(!enable_video),
            .D0(lane_word[lane][0]), .D1(lane_word[lane][1]), .D2(lane_word[lane][2]),
            .D3(lane_word[lane][3]), .D4(lane_word[lane][4]), .D5(lane_word[lane][5]),
            .D6(lane_word[lane][6]), .D7(lane_word[lane][7]), .D8(lane_word[lane][8]),
            .D9(lane_word[lane][9]), .Q(serial_lane[lane])
        );
    end

    for (genvar lane = 0; lane < 3; lane = lane + 1) begin : data_pair
        TLVDS_OBUF output_pair (
            .I(serial_lane[lane]), .O(tmds_data_p[lane]), .OB(tmds_data_n[lane])
        );
    end
    TLVDS_OBUF clock_pair (.I(serial_lane[3]), .O(tmds_clk_p), .OB(tmds_clk_n));
endmodule

// Wrap the Gowin PLL primitive and its vendor initialization sequencer.
module hdmi_pll #(
    parameter INPUT_FREQ = "50",
    parameter integer IDIV = 1,
    parameter integer MDIV = 22,
    parameter integer ODIV = 20
) (
    input  wire management_clk,
    input  wire clock_in,
    input  wire pll_reset,
    output wire clock_out,
    output wire pll_locked
);
    wire primitive_lock, pll_reset_out, pll_md_inc;
    wire [1:0] pll_md_op;
    wire [7:0] pll_md_write, pll_md_read;

    // PLL_INIT uses the 50 MHz management clock to configure the PLL and
    // reports lock once its startup sequence has completed.
    PLL_INIT #(.CLK_PERIOD(20), .MULTI_FAC(MDIV)) pll_init (
        .I_RST(pll_reset), .I_MD_CLK(management_clk), .O_RST(pll_reset_out),
        .O_MD_INC(pll_md_inc), .O_MD_OPC(pll_md_op), .O_MD_WR_DATA(pll_md_write),
        .I_MD_RD_DATA(pll_md_read), .I_LOCK(primitive_lock), .O_LOCK(pll_locked),
        .PLL_INIT_BYPASS(1'b0), .MDRDO(), .MDOPC(2'b00), .MDAINC(1'b0), .MDWDI(8'd0)
    );

    PLLA pll (
        .LOCK(primitive_lock), .CLKOUT0(clock_out), .CLKOUT1(), .CLKOUT2(),
        .CLKOUT3(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6(), .CLKFBOUT(), .MDRDO(pll_md_read), .CLKIN(clock_in),
        .CLKFB(1'b0), .RESET(pll_reset_out), .PLLPWD(1'b0), .RESET_I(1'b0), .RESET_O(1'b0),
        .PSSEL(3'b000), .PSDIR(1'b0), .PSPULSE(1'b0),
        .SSCPOL(1'b0), .SSCON(1'b0), .SSCMDSEL(7'd0), .SSCMDSEL_FRAC(3'd0),
        .MDCLK(management_clk), .MDOPC(pll_md_op), .MDAINC(pll_md_inc), .MDWDI(pll_md_write)
    );
    defparam pll.FCLKIN = INPUT_FREQ;
    defparam pll.IDIV_SEL = IDIV;
    defparam pll.FBDIV_SEL = 1;
    defparam pll.MDIV_SEL = MDIV;
    defparam pll.ODIV0_SEL = ODIV;
    defparam pll.CLKFB_SEL = "INTERNAL";
    defparam pll.CLKOUT0_EN = "TRUE";
    defparam pll.CLKOUT1_EN = "FALSE";
    defparam pll.CLKOUT2_EN = "FALSE";
    defparam pll.CLKOUT3_EN = "FALSE";
    defparam pll.CLKOUT4_EN = "FALSE";
    defparam pll.CLKOUT5_EN = "FALSE";
    defparam pll.CLKOUT6_EN = "FALSE";
    defparam pll.ICP_SEL = 6'bxxxxxx;
    defparam pll.LPF_RES = 3'bxxx;
    defparam pll.LPF_CAP = 2'b00;
endmodule
