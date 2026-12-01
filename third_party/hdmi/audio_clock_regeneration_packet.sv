// Implementation of HDMI audio clock regeneration packet
// By Sameer Puri https://github.com/sameer

// N and CTS tell the display how to recover the audio sample clock from
// the pixel clock. In this mode Fs = pixel clock × N / (128 × CTS).
// See HDMI 1.4b Section 5.3.3
module audio_clock_regeneration_packet
#(
    parameter real VIDEO_RATE = 25.2E6,
    parameter int AUDIO_RATE = 48e3
)
(
    input logic clk_pixel,
    input logic reset,
    input logic audio_sample_valid,
    output logic clk_audio_counter_wrap,
    output logic [23:0] header,
    output logic [55:0] sub [3:0]
);

// See Section 7.2.3, values derived from "Other" row in Tables 7-1, 7-2, 7-3.
localparam bit [19:0] N = AUDIO_RATE % 125 == 0 ? 20'(16 * AUDIO_RATE / 125) : AUDIO_RATE % 225 == 0 ? 20'(32 * AUDIO_RATE / 225) : 20'(AUDIO_RATE * 16 / 125);

localparam int CLK_AUDIO_COUNTER_WIDTH = $clog2(N / 128);
localparam bit [CLK_AUDIO_COUNTER_WIDTH-1:0] CLK_AUDIO_COUNTER_END = CLK_AUDIO_COUNTER_WIDTH'(N / 128 - 1);
logic [CLK_AUDIO_COUNTER_WIDTH-1:0] clk_audio_counter = CLK_AUDIO_COUNTER_WIDTH'(0);
always_ff @(posedge clk_pixel)
begin
    if (reset)
    begin
        clk_audio_counter <= CLK_AUDIO_COUNTER_WIDTH'(0);
        clk_audio_counter_wrap <= 1'b0;
    end
    else if (audio_sample_valid)
    begin
        if (clk_audio_counter == CLK_AUDIO_COUNTER_END)
        begin
            clk_audio_counter <= CLK_AUDIO_COUNTER_WIDTH'(0);
            clk_audio_counter_wrap <= !clk_audio_counter_wrap;
        end
        else
            clk_audio_counter <= clk_audio_counter + 1'd1;
    end
end

// The sample cadence is derived from the same pixel clock, so CTS is fixed.
localparam bit [19:0] CYCLE_TIME_STAMP = 20'(int'(VIDEO_RATE * int'(N) / 128 / AUDIO_RATE));

// "An HDMI Sink shall ignore bytes HB1 and HB2 of the Audio Clock Regeneration Packet header."
`ifdef MODEL_TECH
assign header = {8'd0, 8'd0, 8'd1};
`else
assign header = {8'dX, 8'dX, 8'd1};
`endif

// "The four Subpackets each contain the same Audio Clock regeneration Subpacket."
genvar i;
generate
    for (i = 0; i < 4; i++)
    begin: same_packet
        assign sub[i] = {N[7:0], N[15:8], {4'd0, N[19:16]}, CYCLE_TIME_STAMP[7:0], CYCLE_TIME_STAMP[15:8], {4'd0, CYCLE_TIME_STAMP[19:16]}, 8'd0};
    end
endgenerate

endmodule
