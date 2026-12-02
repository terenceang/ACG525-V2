// Schedules RTC transactions for the displays and handles PC requests over UART.
module rtc_clock #(
    parameter [18:0] POLL_INTERVAL = 19'd499999,
    parameter [8:0] UART_BIT_CLOCKS = 9'd434,
    parameter [7:0] I2C_DIVIDER = 8'd250
) (
    input  wire        clk,
    input  wire        reset_n,
    input  wire        bus_ready,
    input  wire        scl,
    input  wire        sda,
    output wire        scl_low,
    output wire        sda_low,
    input  wire        uart_rx,
    output wire        uart_tx,
    output reg  [31:0] clock_value,   // Packed BCD: hours, minutes, seconds, hundredths
    output reg  [13:0] calendar_date, // Packed month (5), day (6), weekday (3)
    output wire        bus_busy,
    input  wire [2:0]  hdmi_status,
    input  wire [7:0]  ddr3_status,
    input  wire [7:0]  ethernet_status
);
    localparam [7:0] SET_REQUEST = 8'hA5, READ_REQUEST = 8'hA6, STATUS_REQUEST = 8'hA7,
                     RTC_REPLY = 8'h5A, ERROR_REPLY = 8'h15;
    localparam [7:0] DDR3_STATUS_REQUEST = 8'hA8, ETHERNET_STATUS_REQUEST = 8'hA9;
    localparam [18:0] LAST_HUNDREDTH_CYCLE = 19'd499999;
    localparam [19:0] UART_PACKET_TIMEOUT = 20'd999999; // About 20 ms between bytes

    wire [7:0] rx_data;
    wire rx_valid, tx_busy;
    reg [7:0] tx_data;
    reg tx_start;
    // Packet index tracks the command, data bytes, and checksum.
    // Reply count tracks how many bytes still need to go to the UART.
    reg [3:0] packet_index, reply_count;
    reg [7:0] checksum;
    reg [55:0] packet;
    reg [63:0] reply;
    reg [19:0] packet_timer;

    reg [18:0] poll_timer, hundredth_cycle;
    reg request_pending, request_write, host_operation;
    reg rtc_start, rtc_write, rtc_running, time_valid;
    wire rtc_done, rtc_failed;
    wire [55:0] rtc_read_data;

    // Normalize the seven RTC register bytes. Keep the voltage-low flag
    // separate so a low battery can mark the calendar invalid.
    wire [55:0] calendar_data = {
        rtc_read_data[55:48], 3'b000, rtc_read_data[44:40],
        5'b00000, rtc_read_data[34:32], 2'b00, rtc_read_data[29:24],
        2'b00, rtc_read_data[21:16], 1'b0, rtc_read_data[14:8],
        1'b0, rtc_read_data[6:0]
    };
    assign bus_busy = rtc_running;

    wire rtc_valid = !rtc_failed && !rtc_read_data[7] && valid_calendar(calendar_data);

    // Binary-coded decimal (BCD) stores one decimal digit per four bits.
    // Check both the field range and the low digit, which must be 0 through 9.
    function valid_bcd;
        input [7:0] value, minimum, maximum;
        begin
            valid_bcd = value[3:0] <= 4'd9 && value >= minimum && value <= maximum;
        end
    endfunction

    function valid_calendar;
        input [55:0] calendar;
        begin
            valid_calendar =
                valid_bcd(calendar[7:0],   8'h00, 8'h59) &&
                valid_bcd(calendar[15:8],  8'h00, 8'h59) &&
                valid_bcd(calendar[23:16], 8'h00, 8'h23) &&
                valid_bcd(calendar[31:24], 8'h01, 8'h31) &&
                calendar[39:32] <= 8'd6 &&
                valid_bcd(calendar[47:40], 8'h01, 8'h12) &&
                valid_bcd(calendar[55:48], 8'h00, 8'h99);
        end
    endfunction

    function [7:0] next_hundredth;
        input [7:0] pair;
        begin
            if (pair[3:0] == 4'd9)
                next_hundredth = {pair[7:4] + 4'd1, 4'd0};
            else
                next_hundredth = pair + 8'd1;
        end
    endfunction

    rtc_uart #(.BIT_CLOCKS(UART_BIT_CLOCKS)) serial (
        .clk(clk), .reset_n(reset_n), .rx(uart_rx), .tx(uart_tx),
        .rx_data(rx_data), .rx_valid(rx_valid),
        .tx_data(tx_data), .tx_start(tx_start), .tx_busy(tx_busy)
    );

    rtc_pcf8563 #(.I2C_DIVIDER(I2C_DIVIDER)) rtc (
        .clk(clk), .reset_n(reset_n), .scl(scl), .sda(sda),
        .scl_low(scl_low), .sda_low(sda_low),
        .start(rtc_start), .write_enable(rtc_write), .write_data(packet),
        .read_data(rtc_read_data), .done(rtc_done), .failed(rtc_failed)
    );

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            packet_index <= 4'd0;
            packet_timer <= 20'd0;
            packet <= 56'd0;
            checksum <= 8'd0;
            request_pending <= 1'b0;
            request_write <= 1'b0;
            host_operation <= 1'b0;
            tx_start <= 1'b0;
            tx_data <= 8'd0;
            reply <= 64'd0;
            reply_count <= 4'd0;
            rtc_start <= 1'b0;
            rtc_write <= 1'b0;
            rtc_running <= 1'b0;
            poll_timer <= 19'd0;
            hundredth_cycle <= 19'd0;
            time_valid <= 1'b0;
            clock_value <= 32'd0;
            calendar_date <= 14'd0;
        end else begin
            tx_start <= 1'b0;
            rtc_start <= 1'b0;
            if (packet_index != 4'd0 && packet_timer != 20'd0)
                packet_timer <= packet_timer - 20'd1;
            else
                packet_index <= 4'd0;

            // Set packet: A5, seven calendar bytes (seconds first), XOR of the bytes.
            // A6 requests a read. The reply is 5A plus seven bytes, or 15 on error.
            // A7 reports HDMI status, A8 DDR3 test status, and A9 Ethernet link status.
            if (rx_valid && !request_pending && !host_operation && reply_count == 4'd0) begin
                packet_timer <= UART_PACKET_TIMEOUT;
                if (packet_index == 4'd0 || packet_timer == 20'd0) begin
                    if (rx_data == SET_REQUEST) begin
                        packet_index <= 4'd1;
                        checksum <= 8'd0;
                    end else if (rx_data == READ_REQUEST) begin
                        request_pending <= 1'b1;
                        request_write <= 1'b0;
                    end else if (rx_data == STATUS_REQUEST) begin
                        reply <= {56'd0, 5'b11010, hdmi_status};
                        reply_count <= 4'd1;
                    end else if (rx_data == DDR3_STATUS_REQUEST) begin
                        reply <= {56'd0, ddr3_status};
                        reply_count <= 4'd1;
                    end else if (rx_data == ETHERNET_STATUS_REQUEST) begin
                        reply <= {56'd0, ethernet_status};
                        reply_count <= 4'd1;
                    end
                end else if (packet_index < 4'd8) begin
                    packet <= {rx_data, packet[55:8]};
                    checksum <= checksum ^ rx_data;
                    packet_index <= packet_index + 4'd1;
                end else begin
                    packet_index <= 4'd0;
                    if (checksum == rx_data && valid_calendar(packet)) begin
                        request_pending <= 1'b1;
                        request_write <= 1'b1;
                    end else begin
                        reply <= {56'd0, ERROR_REPLY};
                        reply_count <= 4'd1;
                    end
                end
            end

            // Send the low byte first. Wait until the UART is ready before
            // moving the following byte into position.
            if (reply_count != 4'd0 && !tx_busy && !tx_start) begin
                tx_data <= reply[7:0];
                tx_start <= 1'b1;
                reply <= {8'd0, reply[63:8]};
                reply_count <= reply_count - 4'd1;
            end

            // Poll about every 10 ms. A queued PC request takes the next free
            // bus slot ahead of a regular poll, but an active transfer finishes first.
            if (poll_timer != 19'd0)
                poll_timer <= poll_timer - 19'd1;
            if (bus_ready && !rtc_running && (request_pending || poll_timer == 19'd0)) begin
                rtc_start <= 1'b1;
                rtc_running <= 1'b1;
                rtc_write <= request_pending && request_write;
                host_operation <= request_pending;
                request_pending <= 1'b0;
                poll_timer <= POLL_INTERVAL;
            end

            if (rtc_done) begin
                // Keep the last valid date if a read fails. The weekday is
                // a binary number with Sunday = 0.
                if (rtc_valid)
                    calendar_date <= {calendar_data[44:40], calendar_data[29:24], calendar_data[34:32]};
                rtc_running <= 1'b0;
                host_operation <= 1'b0;
                if (host_operation) begin
                    reply <= rtc_valid ? {calendar_data, RTC_REPLY} : {56'd0, ERROR_REPLY};
                    reply_count <= rtc_valid ? 4'd8 : 4'd1;
                end
            end

            // The RTC supplies whole seconds. Interpolate hundredths from 50 MHz
            // and re-align on each observed RTC second. Hold at .99 if the next
            // valid RTC second is late, for example during an OLED refresh.
            if (rtc_done && rtc_valid &&
                (!time_valid || rtc_write || clock_value[31:8] != calendar_data[23:0])) begin
                clock_value <= {calendar_data[23:0], 8'd0};
                hundredth_cycle <= 19'd0;
                time_valid <= 1'b1;
            end else if (time_valid && clock_value[7:0] != 8'h99) begin
                if (hundredth_cycle == LAST_HUNDREDTH_CYCLE) begin
                    clock_value[7:0] <= next_hundredth(clock_value[7:0]);
                    hundredth_cycle <= 19'd0;
                end else begin
                    hundredth_cycle <= hundredth_cycle + 19'd1;
                end
            end
        end
    end
endmodule
