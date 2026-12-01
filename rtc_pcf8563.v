// PCF8563 I²C master. Reads seven consecutive registers starting at seconds.
// A write request sets those same registers and then reads them back.
module rtc_pcf8563 #(
    parameter [7:0] I2C_DIVIDER = 8'd250
) (
    input  wire        clk,
    input  wire        reset_n,
    input  wire        scl,
    input  wire        sda,
    output reg         scl_low,
    output reg         sda_low,
    input  wire        start,
    input  wire        write_enable,
    input  wire [55:0] write_data,
    output reg  [55:0] read_data,
    output reg         done,
    output reg         failed
);
    // Each bit uses four states: pull SCL low, set SDA, release SCL, then sample.
    // START, repeated START, and STOP have their own states for SDA transitions.
    localparam [3:0] IDLE          = 4'd0,
                     START_BUS     = 4'd1,
                     BIT_LOW       = 4'd2,
                     BIT_SETUP     = 4'd3,
                     BIT_HIGH      = 4'd4,
                     BIT_HOLD      = 4'd5,
                     RESTART_LOW   = 4'd6,
                     RESTART_SETUP = 4'd7,
                     RESTART_HIGH  = 4'd8,
                     RESTART_START = 4'd9,
                     STOP_LOW      = 4'd10,
                     STOP_SETUP    = 4'd11,
                     STOP_HIGH     = 4'd12,
                     STOP_RELEASE  = 4'd13;

    localparam [1:0] WRITE_TIME = 2'd0, SET_POINTER = 2'd1, READ_TIME = 2'd2;

    reg [3:0] state, byte_index, bit_index;
    reg [1:0] transfer;
    reg [7:0] divider, shift_byte;
    reg [12:0] watchdog;
    reg [55:0] write_bytes;
    // Byte 0 always carries an address from master to slave. During READ_TIME,
    // the remaining seven bytes travel from slave to master.
    wire receiving = transfer == READ_TIME && byte_index != 4'd0;

    // The default divider gives 5 microseconds per state at 50 MHz, or 50 kHz SCL.
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state <= IDLE;
            transfer <= SET_POINTER;
            divider <= 8'd0;
            watchdog <= 13'd0;
            byte_index <= 4'd0;
            bit_index <= 4'd0;
            shift_byte <= 8'd0;
            write_bytes <= 56'd0;
            read_data <= 56'd0;
            scl_low <= 1'b0;
            sda_low <= 1'b0;
            done <= 1'b0;
            failed <= 1'b0;
        end else begin
            done <= 1'b0;
            if (state == IDLE) begin
                if (start) begin
                    transfer <= write_enable ? WRITE_TIME : SET_POINTER;
                    write_bytes <= write_data;
                    read_data <= 56'd0;
                    failed <= 1'b0;
                    divider <= 8'd0;
                    watchdog <= 13'd0;
                    state <= START_BUS;
                end
            end else if (divider == I2C_DIVIDER - 8'd1) begin
                divider <= 8'd0;
                watchdog <= watchdog + 13'd1;
                // Release both lines and report an error after 25 ms at the
                // default divider, even when a device holds the bus low.
                if (watchdog == 13'd4999) begin
                    scl_low <= 1'b0;
                    sda_low <= 1'b0;
                    failed <= 1'b1;
                    done <= 1'b1;
                    state <= IDLE;
                end else begin
                    case (state)
                        START_BUS: begin
                            if (scl && sda) begin
                                sda_low <= 1'b1;
                                shift_byte <= 8'hA2; // 7-bit address 0x51 plus write bit
                                byte_index <= 4'd0;
                                bit_index <= 4'd0;
                                state <= BIT_LOW;
                            end
                        end
                        BIT_LOW: begin
                            scl_low <= 1'b1;
                            state <= BIT_SETUP;
                        end
                        BIT_SETUP: begin
                            // The master ACKs each read byte except the final one.
                            if (receiving)
                                sda_low <= bit_index == 4'd8 && byte_index != 4'd7;
                            else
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
                                    shift_byte <= {shift_byte[6:0], sda};
                                    bit_index <= bit_index + 4'd1;
                                    state <= BIT_LOW;
                                end else if (!receiving && sda) begin
                                    failed <= 1'b1;
                                    state <= STOP_LOW;
                                end else if (receiving) begin
                                    // After seven shifts, seconds occupy bits 7:0.
                                    read_data <= {shift_byte, read_data[55:8]};
                                    byte_index <= byte_index + 4'd1;
                                    bit_index <= 4'd0;
                                    state <= (byte_index == 4'd7) ? STOP_LOW : BIT_LOW;
                                end else if (transfer == SET_POINTER && byte_index == 4'd1) begin
                                    // Switch direction without giving up the bus.
                                    state <= RESTART_LOW;
                                end else if (transfer == WRITE_TIME && byte_index == 4'd8) begin
                                    state <= STOP_LOW;
                                end else begin
                                    if (byte_index == 4'd0)
                                        shift_byte <= 8'h02; // Seconds register
                                    else begin
                                        shift_byte <= write_bytes[7:0];
                                        write_bytes <= {8'd0, write_bytes[55:8]};
                                    end
                                    byte_index <= byte_index + 4'd1;
                                    bit_index <= 4'd0;
                                    state <= BIT_LOW;
                                end
                            end
                        end
                        RESTART_LOW: begin
                            scl_low <= 1'b1;
                            state <= RESTART_SETUP;
                        end
                        RESTART_SETUP: begin
                            sda_low <= 1'b0;
                            state <= RESTART_HIGH;
                        end
                        RESTART_HIGH: begin
                            scl_low <= 1'b0;
                            state <= RESTART_START;
                        end
                        RESTART_START: begin
                            if (scl && sda) begin
                                sda_low <= 1'b1;
                                transfer <= READ_TIME;
                                shift_byte <= 8'hA3; // 7-bit address 0x51 plus read bit
                                byte_index <= 4'd0;
                                bit_index <= 4'd0;
                                state <= BIT_LOW;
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
                                // Read back a successful write before raising done.
                                if (transfer == WRITE_TIME && !failed) begin
                                    transfer <= SET_POINTER;
                                    state <= START_BUS;
                                end else begin
                                    done <= 1'b1;
                                    state <= IDLE;
                                end
                            end
                        end
                        default: state <= IDLE;
                    endcase
                end
            end else begin
                divider <= divider + 8'd1;
            end
        end
    end
endmodule
