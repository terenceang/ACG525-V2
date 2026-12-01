// Board wrapper for Gowin's generated DDR3 controller and PHY.
module ddr3_demo (
    input  wire         clk,       // 50 MHz oscillator and management clock
    input  wire         reset_n,
    output wire [7:0]   status,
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
);
    wire memory_clk, user_clk, user_reset;
    wire primitive_lock, pll_locked, pll_reset, pll_stop;
    wire init_inc, adapter_inc;
    wire [1:0] init_op, adapter_op;
    wire [7:0] init_data, adapter_data, pll_read_data;
    reg [1:0] reset_sync = 2'b00;
    reg pll_initialized = 1'b0;
    reg pll_stop_meta, pll_stop_sync, pll_stop_previous;
    wire calibrated, test_done, test_failed;
    wire command_ready, command_enable, write_ready, write_enable, read_valid, read_end;
    wire [2:0] command;
    wire [27:0] address;
    wire [127:0] write_data, read_data;
    reg [2:0] status_meta, status_sync;
    reg [26:0] calibration_ticks;
    reg calibration_failed;

    // The controller expects reset release synchronized to its reference clock.
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            reset_sync <= 2'b00;
            pll_initialized <= 1'b0;
            pll_stop_meta <= 1'b1;
            pll_stop_sync <= 1'b1;
            pll_stop_previous <= 1'b1;
            status_meta <= 3'd0;
            status_sync <= 3'd0;
            calibration_ticks <= 27'd0;
            calibration_failed <= 1'b0;
        end else begin
            reset_sync <= {reset_sync[0], 1'b1};
            if (pll_locked)
                pll_initialized <= 1'b1;
            pll_stop_meta <= pll_stop;
            pll_stop_sync <= pll_stop_meta;
            pll_stop_previous <= pll_stop_sync;

            status_meta <= {test_failed, test_done, calibrated};
            status_sync <= status_meta;
            if (!status_sync[0] && !calibration_failed) begin
                if (calibration_ticks == 27'd99999999)
                    calibration_failed <= 1'b1;
                else
                    calibration_ticks <= calibration_ticks + 27'd1;
            end
        end
    end

    // The UART can report a two-second calibration timeout even if the
    // memory clock never starts. The low bits otherwise mean fail/done/calibrated.
    assign status = calibration_failed ? 8'hE6 : {5'b11100, status_sync};

    PLL_INIT #(.CLK_PERIOD(20), .MULTI_FAC(16)) start_pll (
        .I_RST(!reset_sync[1]), .I_MD_CLK(clk), .O_RST(pll_reset),
        .O_MD_INC(init_inc), .O_MD_OPC(init_op), .O_MD_WR_DATA(init_data),
        .I_MD_RD_DATA(pll_read_data), .I_LOCK(primitive_lock), .O_LOCK(pll_locked),
        .PLL_INIT_BYPASS(1'b0), .MDRDO(), .MDOPC(2'b00), .MDAINC(1'b0), .MDWDI(8'd0)
    );

    // Give the startup helper control of mDRP until it reports lock. The
    // reference-design adapter then toggles CLKOUT2 when pll_stop changes.
    pll_mDRP_intf clock_control (
        .clk(clk), .rst_n(reset_sync[1]), .pll_lock(pll_initialized && primitive_lock),
        .wr(pll_initialized && (pll_stop_sync ^ pll_stop_previous)),
        .mdrp_inc(adapter_inc), .mdrp_op(adapter_op),
        .mdrp_wdata(adapter_data), .mdrp_rdata(pll_read_data)
    );

    // 50 MHz × 16 / 4 = 200 MHz. DDR transfers on both edges, so the
    // memory transfers at 400 MT/s. The PHY takes its clock from CLKOUT2.
    PLLA memory_pll (
        .CLKIN(clk), .CLKFB(1'b0), .LOCK(primitive_lock), .RESET(pll_reset),
        .CLKOUT0(), .CLKOUT1(), .CLKOUT2(memory_clk), .CLKOUT3(),
        .CLKOUT4(), .CLKOUT5(), .CLKOUT6(), .CLKFBOUT(),
        .PLLPWD(1'b0), .RESET_I(1'b0), .RESET_O(1'b0),
        .PSSEL(3'b000), .PSDIR(1'b0), .PSPULSE(1'b0),
        .SSCPOL(1'b0), .SSCON(1'b0), .SSCMDSEL(7'd0), .SSCMDSEL_FRAC(3'd0),
        .MDCLK(clk), .MDRDO(pll_read_data),
        .MDAINC(pll_initialized ? adapter_inc : init_inc),
        .MDOPC(pll_initialized ? adapter_op : init_op),
        .MDWDI(pll_initialized ? adapter_data : init_data)
    );
    defparam memory_pll.FCLKIN = "50";
    defparam memory_pll.IDIV_SEL = 1;
    defparam memory_pll.FBDIV_SEL = 1;
    defparam memory_pll.MDIV_SEL = 16;
    defparam memory_pll.ODIV2_SEL = 4;
    defparam memory_pll.CLKFB_SEL = "INTERNAL";
    defparam memory_pll.CLKOUT0_EN = "FALSE";
    defparam memory_pll.CLKOUT1_EN = "FALSE";
    defparam memory_pll.CLKOUT2_EN = "TRUE";
    defparam memory_pll.CLKOUT3_EN = "FALSE";
    defparam memory_pll.CLKOUT4_EN = "FALSE";
    defparam memory_pll.CLKOUT5_EN = "FALSE";
    defparam memory_pll.CLKOUT6_EN = "FALSE";
    defparam memory_pll.ICP_SEL = 6'bxxxxxx;
    defparam memory_pll.LPF_RES = 3'bxxx;
    defparam memory_pll.LPF_CAP = 2'b00;

    // The PHY handles initialization, calibration, pin timing, and auto-refresh.
    DDR3_Memory_Interface_Top controller (
        .clk(clk), .memory_clk(memory_clk), .pll_lock(pll_initialized && primitive_lock),
        .rst_n(reset_sync[1]), .pll_stop(pll_stop),
        .clk_out(user_clk), .ddr_rst(user_reset), .init_calib_complete(calibrated),
        .cmd_ready(command_ready), .cmd(command), .cmd_en(command_enable), .addr(address),
        .wr_data_rdy(write_ready), .wr_data_en(write_enable), .wr_data_end(write_enable),
        .wr_data(write_data), .wr_data_mask(16'd0),
        .rd_data_valid(read_valid), .rd_data_end(read_end), .rd_data(read_data),
        .sr_req(1'b0), .ref_req(1'b0), .sr_ack(), .ref_ack(), .burst(1'b0),
        .O_ddr_addr(ddr_addr),
        .O_ddr_ba(ddr_bank),
        .O_ddr_cs_n(ddr_cs_n),
        .O_ddr_ras_n(ddr_ras_n),
        .O_ddr_cas_n(ddr_cas_n),
        .O_ddr_we_n(ddr_we_n),
        .O_ddr_clk(ddr_ck),
        .O_ddr_clk_n(ddr_ck_n),
        .O_ddr_cke(ddr_cke),
        .O_ddr_odt(ddr_odt),
        .O_ddr_reset_n(ddr_reset_n),
        .O_ddr_dqm(ddr_dm),
        .IO_ddr_dq(ddr_dq),
        .IO_ddr_dqs(ddr_dqs),
        .IO_ddr_dqs_n(ddr_dqs_n)
    );

    ddr3_self_test memory_test (
        .clk(user_clk), .reset(user_reset), .calibrated(calibrated),
        .command_ready(command_ready), .command(command), .command_enable(command_enable),
        .address(address), .write_ready(write_ready), .write_enable(write_enable),
        .write_data(write_data), .read_valid(read_valid), .read_end(read_end),
        .read_data(read_data), .done(test_done), .failed(test_failed)
    );
endmodule
