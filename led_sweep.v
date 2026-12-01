// Sweeps one lit LED back and forth across D0 through D3.
module led_sweep (
    input  wire       clk,
    input  wire       reset_n,
    output reg  [3:0] user_led
);
    localparam [22:0] LAST_LED_CYCLE = 23'd6249999;

    reg [22:0] led_cycle;
    reg toward_led3;

    // At 50 MHz, step every 125 ms and reverse at each end without pausing.
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            led_cycle <= 23'd0;
            user_led <= 4'b0001;
            toward_led3 <= 1'b1;
        end else if (led_cycle == LAST_LED_CYCLE) begin
            led_cycle <= 23'd0;
            // The output pattern is also the current position. At an end,
            // step inward and remember the new direction for the next tick.
            case (user_led)
                4'b0001: begin
                    user_led <= 4'b0010;
                    toward_led3 <= 1'b1;
                end
                4'b1000: begin
                    user_led <= 4'b0100;
                    toward_led3 <= 1'b0;
                end
                default: user_led <= toward_led3 ? user_led << 1 : user_led >> 1;
            endcase
        end else begin
            led_cycle <= led_cycle + 23'd1;
        end
    end
endmodule
