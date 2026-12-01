// Draws the RTC calendar card on the 128×64 OLED.
// Generates display bytes on demand from a date snapshot.
module oled_display #(
    parameter [17:0] STARTUP_TICKS = 18'd19999
) (
    input wire clk,
    input wire reset_n,
    input wire scl,
    input wire sda,
    input wire [13:0] calendar_date, // BCD month, BCD day, binary weekday
    input wire rtc_busy,
    output reg scl_low,
    output reg sda_low,
    output wire bus_released
);
    // Wire-level states clock out each byte and wait for the ninth-bit ACK.
    localparam [3:0] WAIT_BUS     = 4'd0,
                     BIT_LOW      = 4'd1,
                     BIT_SETUP    = 4'd2,
                     BIT_HIGH     = 4'd3,
                     BIT_HOLD     = 4'd4,
                     STOP_LOW     = 4'd5,
                     STOP_SETUP   = 4'd6,
                     STOP_HIGH    = 4'd7,
                     STOP_RELEASE = 4'd8,
                     RECOVER_LOW  = 4'd9,
                     RECOVER_HIGH = 4'd10,
                     RECOVER_HOLD = 4'd11;

    // An OLED frame is eight pages of 128 columns. Set the page and column
    // address, then stream that page’s data as a separate I²C transfer.
    localparam [2:0] INIT       = 3'd0,
                     PAGE_SETUP = 3'd1,
                     PAGE_DATA  = 3'd2,
                     DISPLAY_ON = 3'd3,
                     DONE       = 3'd4;

    reg [3:0] state, bit_index;
    reg [2:0] transfer, page;
    reg [7:0] byte_index;
    reg [7:0] shift_byte;
    reg [7:0] divider;
    reg [17:0] delay_ticks;
    reg alternate_address, nack;
    reg recovery_attempted, recovering;
    reg [3:0] recovery_pulses;
    reg panel_ready;
    reg [13:0] frame_date; // Keep one date for the whole frame, even at midnight
    wire refresh_pending = panel_ready && calendar_date != frame_date;
    // Byte 0 is the device address and byte 1 is the control byte.
    wire [7:0] last_byte = (transfer == INIT)       ? 8'd14 :
                           (transfer == PAGE_SETUP) ? 8'd4 :
                           (transfer == PAGE_DATA)  ? 8'd129 : 8'd2;

    // Reserve the next idle bus slot before the RTC can start another poll.
    assign bus_released = transfer == DONE && !refresh_pending;

    // Five columns per glyph, with the top pixel in bit zero.
    function [39:0] glyph;
        input [7:0] character;
        case (character)
            "-": glyph = 40'h0808080808;
            "0": glyph = 40'h3E4141413E;
            "1": glyph = 40'h00427F4000;
            "2": glyph = 40'h4261514946;
            "3": glyph = 40'h2141454B31;
            "4": glyph = 40'h1814127F10;
            "5": glyph = 40'h2745454539;
            "6": glyph = 40'h3C4A494930;
            "7": glyph = 40'h0171090503;
            "8": glyph = 40'h3649494936;
            "9": glyph = 40'h064949291E;
            "A": glyph = 40'h7E1111117E;
            "B": glyph = 40'h7F49494936;
            "C": glyph = 40'h3E41414122;
            "D": glyph = 40'h7F4141221C;
            "E": glyph = 40'h7F49494941;
            "F": glyph = 40'h7F09090901;
            "G": glyph = 40'h3E4149497A;
            "H": glyph = 40'h7F0808087F;
            "I": glyph = 40'h00417F4100;
            "J": glyph = 40'h2040413F01;
            "K": glyph = 40'h7F08142241;
            "L": glyph = 40'h7F40404040;
            "M": glyph = 40'h7F020C027F;
            "N": glyph = 40'h7F0408107F;
            "O": glyph = 40'h3E4141413E;
            "P": glyph = 40'h7F09090906;
            "Q": glyph = 40'h3E4151215E;
            "R": glyph = 40'h7F09192946;
            "S": glyph = 40'h2649494932;
            "T": glyph = 40'h01017F0101;
            "U": glyph = 40'h3F4040403F;
            "V": glyph = 40'h1F2040201F;
            "W": glyph = 40'h3F4038403F;
            "X": glyph = 40'h6314081463;
            "Y": glyph = 40'h0708700807;
            "Z": glyph = 40'h6151494543;
            default: glyph = 40'd0;
        endcase
    endfunction

    // Labels carry their length ahead of nine left-aligned ASCII characters.
    function [75:0] month_label;
        input [4:0] month;
        case (month)
            5'h01: month_label = {4'd7, "JANUARY  "};
            5'h02: month_label = {4'd8, "FEBRUARY "};
            5'h03: month_label = {4'd5, "MARCH    "};
            5'h04: month_label = {4'd5, "APRIL    "};
            5'h05: month_label = {4'd3, "MAY      "};
            5'h06: month_label = {4'd4, "JUNE     "};
            5'h07: month_label = {4'd4, "JULY     "};
            5'h08: month_label = {4'd6, "AUGUST   "};
            5'h09: month_label = {4'd9, "SEPTEMBER"};
            5'h10: month_label = {4'd7, "OCTOBER  "};
            5'h11: month_label = {4'd8, "NOVEMBER "};
            5'h12: month_label = {4'd8, "DECEMBER "};
            default: month_label = {4'd8, "CALENDAR "};
        endcase
    endfunction

    function [75:0] weekday_label;
        input [2:0] weekday;
        case (weekday)
            3'd0: weekday_label = {4'd6, "SUNDAY   "};
            3'd1: weekday_label = {4'd6, "MONDAY   "};
            3'd2: weekday_label = {4'd7, "TUESDAY  "};
            3'd3: weekday_label = {4'd9, "WEDNESDAY"};
            3'd4: weekday_label = {4'd8, "THURSDAY "};
            3'd5: weekday_label = {4'd6, "FRIDAY   "};
            3'd6: weekday_label = {4'd8, "SATURDAY "};
            default: weekday_label = {4'd7, "SET RTC  "};
        endcase
    endfunction

    // Center the label in 8-pixel cells. Select one glyph and then one of
    // its five drawn columns. The remaining columns provide spacing.
    function [7:0] label_column;
        input [75:0] label;
        input [7:0] column;
        reg [7:0] width, left_edge, offset;
        reg [39:0] letters;
        begin
            width = {1'b0, label[75:72], 3'b000};
            left_edge = 8'd64 - (width >> 1);
            offset = column - left_edge;
            letters = glyph(label[71 - {offset[6:3], 3'b000} -: 8]);
            label_column = 8'd0;
            if (column >= left_edge && offset < width && offset[2:0] >= 3'd1 && offset[2:0] <= 3'd5)
                label_column = letters[(3'd5 - offset[2:0]) * 8 +: 8];
        end
    endfunction

    // Enlarge the date digits four times in both directions. A single digit
    // is centered on its own. A zero day is the placeholder for an unset RTC.
    function [7:0] day_column;
        input [5:0] day;
        input [2:0] current_page;
        input [7:0] column;
        reg [7:0] offset, character, pixels;
        reg [39:0] digit;
        reg [31:0] tall_pixels;
        begin
            offset = 8'd0;
            character = " ";
            if (day == 6'd0 || day[5:4] != 2'd0) begin
                if (column >= 8'd41 && column < 8'd61) begin
                    offset = column - 8'd41;
                    character = day == 6'd0 ? "-" : "0" + {6'd0, day[5:4]};
                end else if (column >= 8'd67 && column < 8'd87) begin
                    offset = column - 8'd67;
                    character = day == 6'd0 ? "-" : "0" + {4'd0, day[3:0]};
                end
            end else if (column >= 8'd54 && column < 8'd74) begin
                offset = column - 8'd54;
                character = "0" + {4'd0, day[3:0]};
            end
            digit = glyph(character);
            pixels = digit[(3'd4 - offset[4:2]) * 8 +: 8];
            tall_pixels = {2'b00, {4{pixels[6]}}, {4{pixels[5]}}, {4{pixels[4]}},
                           {4{pixels[3]}}, {4{pixels[2]}}, {4{pixels[1]}}, {4{pixels[0]}}, 2'b00};
            day_column = tall_pixels[(current_page - 3'd2) * 8 +: 8];
        end
    endfunction

    // A page byte contains eight vertical pixels. Pages 0–1 form the banner,
    // pages 2–5 hold the large date, and page 6 holds the weekday.
    function [7:0] page_pixels;
        input [2:0] current_page;
        input [7:0] column;
        input [13:0] date;
        reg [75:0] weekday_text;
        begin
            weekday_text = date[8:3] == 6'd0 ? {4'd7, "SET RTC  "} : weekday_label(date[2:0]);
            page_pixels = 8'd0;
            if (column >= 8'd4 && column <= 8'd123) begin
                case (current_page)
                    3'd0: page_pixels = column == 8'd4 || column == 8'd123 ? 8'hE0 : 8'hF0;
                    3'd1: page_pixels = ~(label_column(month_label(date[13:9]), column));
                    3'd7: page_pixels = column == 8'd4 || column == 8'd123 ? 8'h1F : 8'h20;
                    default: begin
                        if (column == 8'd4 || column == 8'd123)
                            page_pixels = 8'hFF;
                        else if (current_page == 3'd6)
                            page_pixels = label_column(weekday_text, column) << 1;
                        else
                            page_pixels = day_column(date[8:3], current_page, column);
                    end
                endcase
            end
        end
    endfunction

    function [7:0] packet_byte;
        input [2:0] kind, current_page;
        input [7:0] position;
        input [13:0] date;
        begin
            // SSD1306 control byte 0x00 selects commands, 0x40 selects pixels.
            if (position == 8'd1) begin
                packet_byte = (kind == PAGE_DATA) ? 8'h40 : 8'h00;
            end else if (kind == PAGE_DATA) begin
                packet_byte = page_pixels(current_page, position - 8'd2, date);
            end else if (kind == PAGE_SETUP) begin
                case (position)
                    8'd2: packet_byte = {5'b10110, current_page};
                    8'd3: packet_byte = 8'h00;
                    default: packet_byte = 8'h10;
                endcase
            end else if (kind == DISPLAY_ON) begin
                packet_byte = 8'hAF;
            end else begin
                case (position)
                    8'd2:  packet_byte = 8'hAE;
                    8'd3:  packet_byte = 8'h8D; // SSD1306 charge pump
                    8'd4:  packet_byte = 8'h14;
                    8'd5:  packet_byte = 8'hAD; // SH1106 DC-DC converter
                    8'd6:  packet_byte = 8'h8B;
                    8'd7:  packet_byte = 8'h81;
                    8'd8:  packet_byte = 8'h30;
                    8'd9:  packet_byte = 8'h20; // SSD1306 page addressing
                    8'd10: packet_byte = 8'h02;
                    8'd11: packet_byte = 8'hA1;
                    8'd12: packet_byte = 8'hC8;
                    8'd13: packet_byte = 8'hA4; // Use display RAM
                    default: packet_byte = 8'hA6;
                endcase
            end
        end
    endfunction

    // Four 5 us phases per bit at 50 MHz give a 50 kHz I2C clock.
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            divider <= 8'd0;
            delay_ticks <= STARTUP_TICKS;
            state <= WAIT_BUS;
            transfer <= INIT;
            page <= 3'd0;
            scl_low <= 1'b0;
            sda_low <= 1'b0;
            shift_byte <= 8'd0;
            byte_index <= 8'd0;
            bit_index <= 4'd0;
            alternate_address <= 1'b0;
            nack <= 1'b0;
            recovery_attempted <= 1'b0;
            recovering <= 1'b0;
            recovery_pulses <= 4'd0;
            panel_ready <= 1'b0;
            frame_date <= 14'd0;
        end else if (divider == 8'd249) begin
            divider <= 8'd0;
            case (state)
                WAIT_BUS: begin
                    if (delay_ticks != 18'd0) begin
                        delay_ticks <= delay_ticks - 18'd1;
                    end else if (transfer == DONE) begin
                        // Wait for the RTC to finish and for both lines to be high
                        // before taking the bus and capturing the next date.
                        if (refresh_pending && !rtc_busy && scl && sda) begin
                            frame_date <= calendar_date;
                            page <= 3'd0;
                            transfer <= PAGE_SETUP;
                        end
                    end else if (scl && sda) begin
                        sda_low <= 1'b1;
                        shift_byte <= {6'b011110, alternate_address, 1'b0};
                        byte_index <= 8'd0;
                        bit_index <= 4'd0;
                        nack <= 1'b0;
                        state <= BIT_LOW;
                    end else if (!recovery_attempted) begin
                        // An SRAM reload can interrupt an RTC read and leave SDA held low.
                        recovery_attempted <= 1'b1;
                        recovering <= 1'b1;
                        recovery_pulses <= 4'd0;
                        state <= RECOVER_LOW;
                    end else begin
                        transfer <= DONE;
                    end
                end
                BIT_LOW: begin
                    scl_low <= 1'b1;
                    state <= BIT_SETUP;
                end
                BIT_SETUP: begin
                    // Release SDA on the ninth clock so the OLED can ACK.
                    sda_low <= bit_index < 4'd8 && !shift_byte[7];
                    state <= BIT_HIGH;
                end
                BIT_HIGH: begin
                    scl_low <= 1'b0;
                    state <= BIT_HOLD;
                end
                BIT_HOLD: begin
                    if (scl) begin
                        if (bit_index < 4'd8) begin
                            shift_byte <= {shift_byte[6:0], 1'b0};
                            bit_index <= bit_index + 4'd1;
                            state <= BIT_LOW;
                        end else if (sda) begin
                            nack <= 1'b1;
                            state <= STOP_LOW;
                        end else if (byte_index == last_byte) begin
                            state <= STOP_LOW;
                        end else begin
                            byte_index <= byte_index + 8'd1;
                            bit_index <= 4'd0;
                            shift_byte <= packet_byte(transfer, page, byte_index + 8'd1, frame_date);
                            state <= BIT_LOW;
                        end
                    end
                end
                STOP_LOW: begin
                    scl_low <= 1'b1;
                    state <= STOP_SETUP;
                end
                STOP_SETUP: begin
                    sda_low <= 1'b1;
                    state <= STOP_HIGH;
                end
                STOP_HIGH: begin
                    scl_low <= 1'b0;
                    state <= STOP_RELEASE;
                end
                STOP_RELEASE: begin
                    if (scl) begin
                        sda_low <= 1'b0;
                        if (recovering) begin
                            recovering <= 1'b0;
                        end else if (nack) begin
                            if (panel_ready) begin
                                // Release the bus if the panel disappears during a refresh.
                                transfer <= DONE;
                            end else begin
                                // If startup gets no ACK at 0x3C, retry at 0x3D.
                                alternate_address <= ~alternate_address;
                                transfer <= alternate_address ? DONE : INIT;
                                page <= 3'd0;
                                delay_ticks <= STARTUP_TICKS;
                            end
                        end else begin
                            case (transfer)
                                INIT: transfer <= PAGE_SETUP;
                                PAGE_SETUP: transfer <= PAGE_DATA;
                                PAGE_DATA: begin
                                    if (page == 3'd7) begin
                                        transfer <= panel_ready ? DONE : DISPLAY_ON;
                                    end else begin
                                        page <= page + 3'd1;
                                        transfer <= PAGE_SETUP;
                                    end
                                end
                                DISPLAY_ON: begin
                                    panel_ready <= 1'b1;
                                    transfer <= DONE;
                                end
                                default: transfer <= DONE;
                            endcase
                        end
                        state <= WAIT_BUS;
                    end
                end
                RECOVER_LOW: begin
                    scl_low <= 1'b1;
                    state <= RECOVER_HIGH;
                end
                RECOVER_HIGH: begin
                    scl_low <= 1'b0;
                    state <= RECOVER_HOLD;
                end
                RECOVER_HOLD: begin
                    if (!scl) begin
                        recovering <= 1'b0;
                        transfer <= DONE;
                        state <= WAIT_BUS;
                    end else if (recovery_pulses == 4'd8) begin
                        state <= STOP_LOW;
                    end else begin
                        recovery_pulses <= recovery_pulses + 4'd1;
                        state <= RECOVER_LOW;
                    end
                end
                default: state <= WAIT_BUS;
            endcase
        end else begin
            divider <= divider + 8'd1;
        end
    end
endmodule
