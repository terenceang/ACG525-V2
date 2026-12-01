// Multiplexes the ACG525-V2's eight digits through two cascaded 74HC595s.
module seven_segment (
    input  wire        clk,
    input  wire        reset_n,
    input  wire [31:0] value,
    input  wire [7:0]  decimal_points,
    output reg         ds,
    output reg         sh_cp,
    output reg         st_cp
);
    // At 50 MHz, each digit gets a 1 ms slot and a full scan takes 8 ms.
    localparam [15:0] LAST_DIGIT_CYCLE = 16'd49999;

    reg [15:0] scan_cycle;
    reg [2:0] digit_index;
    reg [15:0] shift_word;
    reg [31:0] scan_value;
    reg [7:0] scan_points;

    // Active-low segment order from bit 6 to bit 0 is g, f, e, d, c, b, a.
    function [6:0] segments_n;
        input [3:0] hex_digit;
        begin
            case (hex_digit)
                4'h0: segments_n = 7'b1000000;
                4'h1: segments_n = 7'b1111001;
                4'h2: segments_n = 7'b0100100;
                4'h3: segments_n = 7'b0110000;
                4'h4: segments_n = 7'b0011001;
                4'h5: segments_n = 7'b0010010;
                4'h6: segments_n = 7'b0000010;
                4'h7: segments_n = 7'b1111000;
                4'h8: segments_n = 7'b0000000;
                4'h9: segments_n = 7'b0010000;
                4'hA: segments_n = 7'b0001000;
                4'hB: segments_n = 7'b0000011;
                4'hC: segments_n = 7'b1000110;
                4'hD: segments_n = 7'b0100001;
                4'hE: segments_n = 7'b0000110;
                4'hF: segments_n = 7'b0001110;
                default: segments_n = 7'b1111111;
            endcase
        end
    endfunction

    // The upper byte controls the active-low segments (0 lights a segment).
    // The lower byte selects one digit. Shift the frame most significant bit first.
    function [15:0] display_frame;
        input [31:0] display_value;
        input [7:0] points;
        input [2:0] position;
        reg [3:0] digit;
        reg [7:0] digit_select;
        begin
            // The lowest four bits belong to digit 0. Each next digit uses four more bits.
            digit = display_value[{position, 2'b00} +: 4];
            digit_select = 8'b0000_0001 << position;
            display_frame = {~points[position], segments_n(digit), digit_select};
        end
    endfunction

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            scan_cycle <= 16'd0;
            digit_index <= 3'd0;
            shift_word <= 16'd0;
            scan_value <= 32'd0;
            scan_points <= 8'd0;
            ds <= 1'b0;
            sh_cp <= 1'b0;
            st_cp <= 1'b0;
        end else begin
            if (scan_cycle == LAST_DIGIT_CYCLE) begin
                scan_cycle <= 16'd0;
                digit_index <= digit_index + 3'd1;
            end else begin
                scan_cycle <= scan_cycle + 16'd1;
            end

            if (scan_cycle == 16'd0) begin
                // Keep all eight digits on the same timestamp across a rollover.
                if (digit_index == 3'd0) begin
                    scan_value <= value;
                    scan_points <= decimal_points;
                    shift_word <= display_frame(value, decimal_points, 3'd0);
                end else begin
                    shift_word <= display_frame(scan_value, scan_points, digit_index);
                end
            end else if (scan_cycle < 16'd256) begin
                // Shift each bit over 16 clocks, with 8 clocks of data setup.
                case (scan_cycle[3:0])
                    4'd1: begin
                        sh_cp <= 1'b0;
                        ds <= shift_word[15];
                        shift_word <= {shift_word[14:0], 1'b0};
                    end
                    4'd9: sh_cp <= 1'b1;
                    default: begin end
                endcase
            end else if (scan_cycle == 16'd257) begin
                // Finish the last shift pulse before latching the digit.
                sh_cp <= 1'b0;
            // The latch transfers all 16 bits to the outputs together. The
            // selected digit stays lit until the next slot's latch pulse.
            end else if (scan_cycle == 16'd265) begin
                st_cp <= 1'b1;
            end else if (scan_cycle == 16'd273) begin
                st_cp <= 1'b0;
            end
        end
    end
endmodule
