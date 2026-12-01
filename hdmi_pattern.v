// Generates one RGB pixel per pixel clock and signed PCM samples on a clock enable.
module hdmi_pattern (
    input  wire        pixel_clk,
    input  wire        reset,
    input  wire [11:0] pixel_x,
    output reg  [23:0] rgb,
    output reg         audio_sample_valid,
    output reg  [15:0] audio_sample
);
    reg [11:0] sample_clock_count;
    reg [1:0] sample_interval;
    reg [4:0] tone_phase;
    reg tone_negative;
    // Reflect the positive half-period around its peak, then use a separate sign
    // bit for the negative half. The lookup table needs only 13 entries.
    wire [4:0] sine_index = (tone_phase <= 5'd12) ? tone_phase : 5'd24 - tone_phase;
    wire [15:0] amplitude = sine_magnitude(sine_index);

    // Entry n is round(1536 × sin(2πn / 48)). Hardware reads integer samples.
    function [15:0] sine_magnitude;
        input [4:0] index;
        case (index)
            5'd0:    sine_magnitude = 16'd0;
            5'd1:    sine_magnitude = 16'd200;
            5'd2:    sine_magnitude = 16'd398;
            5'd3:    sine_magnitude = 16'd588;
            5'd4:    sine_magnitude = 16'd768;
            5'd5:    sine_magnitude = 16'd935;
            5'd6:    sine_magnitude = 16'd1086;
            5'd7:    sine_magnitude = 16'd1219;
            5'd8:    sine_magnitude = 16'd1330;
            5'd9:    sine_magnitude = 16'd1419;
            5'd10:   sine_magnitude = 16'd1484;
            5'd11:   sine_magnitude = 16'd1523;
            5'd12:   sine_magnitude = 16'd1536;
            default: sine_magnitude = 16'd0;
        endcase
    endfunction

    // Eight bars of 240 pixels cover the 1920 active pixels. The register aligns
    // RGB with the encoder’s one-cycle delay for its video data enable.
    always @(posedge pixel_clk) begin
        if (reset)                     rgb <= 24'h000000;
        else if (pixel_x < 12'd240)    rgb <= 24'hffffff;
        else if (pixel_x < 12'd480)    rgb <= 24'hffff00;
        else if (pixel_x < 12'd720)    rgb <= 24'h00ffff;
        else if (pixel_x < 12'd960)    rgb <= 24'h00ff00;
        else if (pixel_x < 12'd1200)   rgb <= 24'hff00ff;
        else if (pixel_x < 12'd1440)   rgb <= 24'hff0000;
        else if (pixel_x < 12'd1680)   rgb <= 24'h0000ff;
        else                           rgb <= 24'h000000;
    end

    // At 148.5 MHz, one 3093-cycle interval and three 3094-cycle intervals
    // produce four samples every 12,375 cycles, exactly 48 kHz on average.
    // The encoder captures a sample when audio_sample_valid pulses.
    always @(posedge pixel_clk) begin
        if (reset) begin
            sample_clock_count <= 12'd0;
            sample_interval <= 2'd0;
            audio_sample_valid <= 1'b0;
            tone_phase <= 5'd0;
            tone_negative <= 1'b0;
            audio_sample <= 16'd0;
        end else begin
            audio_sample_valid <= 1'b0;
            if (sample_clock_count == (sample_interval == 2'd0 ? 12'd3092 : 12'd3093)) begin
                sample_clock_count <= 12'd0;
                sample_interval <= sample_interval + 2'd1;
                audio_sample_valid <= 1'b1;
                audio_sample <= tone_negative ? -amplitude : amplitude;

                // Two 24-sample halves at 48 kHz form one 1 kHz period.
                if (tone_phase == 5'd23) begin
                    tone_phase <= 5'd0;
                    tone_negative <= !tone_negative;
                end else begin
                    tone_phase <= tone_phase + 5'd1;
                end
            end else begin
                sample_clock_count <= sample_clock_count + 12'd1;
            end
        end
    end
endmodule
