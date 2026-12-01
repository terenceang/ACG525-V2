// Full-duplex 115200 baud, 8 data bits, no parity, one stop bit at 50 MHz.
module rtc_uart #(
    // Number of 50 MHz clocks per serial bit (50,000,000 / 115,200).
    parameter [8:0] BIT_CLOCKS = 9'd434
) (
    input  wire       clk,
    input  wire       reset_n,
    input  wire       rx,
    output wire       tx,
    output reg  [7:0] rx_data,
    output reg        rx_valid,
    input  wire [7:0] tx_data,
    input  wire       tx_start,
    output wire       tx_busy
);
    reg rx_meta, rx_sync, rx_active;
    reg [8:0] rx_count, tx_count;
    reg [3:0] rx_position, tx_remaining;
    reg [7:0] rx_shift;
    reg [9:0] tx_shift;

    assign tx = tx_shift[0];
    assign tx_busy = tx_remaining != 4'd0;

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            rx_meta <= 1'b1;
            rx_sync <= 1'b1;
            rx_active <= 1'b0;
            rx_count <= 9'd0;
            rx_position <= 4'd0;
            rx_shift <= 8'd0;
            rx_data <= 8'd0;
            rx_valid <= 1'b0;
            tx_count <= 9'd0;
            tx_remaining <= 4'd0;
            tx_shift <= 10'h3ff;
        end else begin
            // Synchronize the asynchronous pin, then look for the low start bit.
            rx_meta <= rx;
            rx_sync <= rx_meta;
            rx_valid <= 1'b0;
            if (!rx_active) begin
                if (!rx_sync) begin
                    rx_active <= 1'b1;
                    rx_position <= 4'd0;
                    // Sample halfway through the start bit to reject a short glitch.
                    rx_count <= (BIT_CLOCKS >> 1) - 9'd1;
                end
            end else if (rx_count != 9'd0) begin
                rx_count <= rx_count - 9'd1;
            end else begin
                rx_count <= BIT_CLOCKS - 9'd1;
                rx_position <= rx_position + 4'd1;
                if (rx_position == 4'd0) begin
                    rx_active <= !rx_sync;
                end else if (rx_position == 4'd9) begin
                    // A high stop bit completes the byte. rx_valid pulses for one clock.
                    rx_active <= 1'b0;
                    if (rx_sync) begin
                        rx_data <= rx_shift;
                        rx_valid <= 1'b1;
                    end
                end else begin
                    rx_shift <= {rx_sync, rx_shift[7:1]};
                end
            end

            // Put the start bit at bit 0. Shifting right sends the data
            // least significant bit first, followed by the high stop bit.
            if (!tx_busy) begin
                if (tx_start) begin
                    tx_shift <= {1'b1, tx_data, 1'b0};
                    tx_remaining <= 4'd10;
                    tx_count <= BIT_CLOCKS - 9'd1;
                end
            end else if (tx_count == 9'd0) begin
                tx_shift <= {1'b1, tx_shift[9:1]};
                tx_remaining <= tx_remaining - 4'd1;
                tx_count <= BIT_CLOCKS - 9'd1;
            end else begin
                tx_count <= tx_count - 9'd1;
            end
        end
    end
endmodule
