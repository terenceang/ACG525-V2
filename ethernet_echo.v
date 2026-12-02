// Byte-wide, single-frame ARP/IPv4 UDP echo endpoint at 125 MHz.
// Preamble and FCS are part of this interface. The buffer holds one UDP
// payload, so frames arriving while a reply is in progress can be dropped.
module ethernet_echo #(
    parameter [47:0] MAC_ADDRESS = 48'h02_00_00_05_25_02,
    parameter [31:0] IPV4_ADDRESS = 32'hc0_a8_00_02,
    parameter [15:0] UDP_PORT = 16'd5000
) (
    input  wire clk,
    input  wire reset_n,
    input  wire rx_valid,
    input  wire rx_error,
    input  wire [7:0] rx_byte,
    output reg  tx_valid,
    output wire [7:0] tx_byte
);
    localparam [3:0] WAIT_IDLE = 0, IDLE = 1, PREAMBLE = 2, RECEIVE = 3,
                     CHECK_FRAME = 4, CHECK_SUM = 5, PREPARE = 6,
                     SEND_PREAMBLE = 7, SEND_BODY = 8, SEND_FCS = 9, SEND_GAP = 10;
    localparam [31:0] CRC_INITIAL = 32'hffff_ffff, CRC_RESIDUE = 32'hdebb_20e3;
    localparam [15:0] IP_ADDRESS_SUM = add_word(IPV4_ADDRESS[31:16], IPV4_ADDRESS[15:0]);
    localparam [15:0] IP_REPLY_FIXED_SUM = add_word(IP_ADDRESS_SUM, 16'hc511);
    localparam [15:0] UDP_PSEUDO_FIXED_SUM = add_word(IP_ADDRESS_SUM, 16'h0011);

    reg [3:0] state;
    reg [10:0] position;
    reg [31:0] rx_crc, tx_crc;
    reg bad_frame, arp;
    reg [47:0] dest_mac, peer_mac, arp_sender;
    reg [31:0] peer_ip, dest_ip;
    reg [15:0] ip_length, ip_sum, udp_length, udp_sum, udp_checksum, peer_port;
    reg [7:0] word_high;
    reg [15:0] reply_ip_checksum;
    reg [15:0] peer_ip_sum, udp_pseudo_sum, udp_word;
    reg udp_word_valid;
    reg [10:0] body_length;
    reg [7:0] reply_octet, tx_octet;
    reg tx_body, tx_fcs;
    assign tx_byte = tx_fcs ? ~tx_crc[7:0] : tx_octet;

    wire [10:0] udp_end = 11'd34 + udp_length[10:0];
    wire [10:0] udp_body_length = udp_end < 60 ? 11'd60 : udp_end;
    wire udp_length_valid = udp_length >= 8 && udp_length <= 1480;
    wire arp_valid = arp && position >= 64 && arp_sender == peer_mac
                   && (dest_mac == MAC_ADDRESS || dest_mac == 48'hffff_ffff_ffff);
    wire udp_valid = !arp && dest_mac == MAC_ADDRESS && ip_sum == 16'hffff
                   && udp_length_valid && ip_length == udp_length + 16'd20
                   && position == udp_body_length + 11'd4;

    function [31:0] crc_byte;
        input [31:0] previous;
        input [7:0] octet;
        reg [31:0] value;
        integer bit_index;
        begin
            value = previous ^ {24'd0, octet};
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1)
                value = (value >> 1) ^ (value[0] ? 32'hedb8_8320 : 32'd0);
            crc_byte = value;
        end
    endfunction

    function [15:0] add_word;
        input [15:0] a, b;
        reg [16:0] sum;
        begin
            sum = {1'b0, a} + {1'b0, b};
            add_word = sum[15:0] + {15'd0, sum[16]};
        end
    endfunction

    // Pre-fetch one byte before the payload boundary for synchronous BSRAM.
    reg [7:0] payload [0:2047];
    reg [7:0] payload_byte;
    wire [10:0] payload_write_address = position - 11'd42;
    wire [10:0] payload_read_address = position - 11'd41;
    always @(posedge clk) begin
        if (state == RECEIVE && rx_valid && !arp && position >= 42 &&
            position < udp_end && udp_length_valid)
            payload[payload_write_address] <= rx_byte;
        payload_byte <= payload[payload_read_address];
    end

    // Stage the reply byte before computing the transmit CRC. The first
    // staged FCS cycle follows the last body byte without an idle cycle.
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            tx_valid <= 0;
            tx_octet <= 0;
            tx_body <= 0;
            tx_fcs <= 0;
            tx_crc <= CRC_INITIAL;
        end else begin
            tx_valid <= state == SEND_PREAMBLE || state == SEND_BODY || state == SEND_FCS;
            tx_octet <= reply_octet;
            tx_body <= state == SEND_BODY;
            tx_fcs <= state == SEND_FCS;
            if (state == SEND_PREAMBLE)
                tx_crc <= CRC_INITIAL;
            else if (tx_body)
                tx_crc <= crc_byte(tx_crc, tx_octet);
            else if (tx_fcs)
                tx_crc <= tx_crc >> 8;
        end
    end

    // One state machine owns the receive buffer and reply metadata.
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state <= WAIT_IDLE;
            position <= 0;
            rx_crc <= CRC_INITIAL;
            bad_frame <= 0;
            arp <= 0;
            dest_mac <= 0;
            peer_mac <= 0;
            arp_sender <= 0;
            peer_ip <= 0;
            dest_ip <= 0;
            ip_length <= 0;
            ip_sum <= 0;
            udp_length <= 0;
            udp_sum <= 0;
            udp_checksum <= 0;
            peer_port <= 0;
            word_high <= 0;
            reply_ip_checksum <= 0;
            peer_ip_sum <= 0;
            udp_pseudo_sum <= 0;
            udp_word <= 0;
            udp_word_valid <= 0;
            body_length <= 0;
        end else begin
            udp_word_valid <= 0;
            if (udp_word_valid)
                udp_sum <= add_word(udp_sum, udp_word);
            case (state)
                WAIT_IDLE: if (!rx_valid) state <= IDLE;
                IDLE: if (rx_valid) state <= rx_byte == 8'h55 && !rx_error ? PREAMBLE : WAIT_IDLE;
                PREAMBLE: begin
                    if (!rx_valid || rx_error)
                        state <= WAIT_IDLE;
                    else if (rx_byte == 8'hd5) begin
                        state <= RECEIVE;
                        position <= 0;
                        rx_crc <= CRC_INITIAL;
                        bad_frame <= 0;
                        ip_sum <= 0;
                        udp_sum <= 0;
                    end else if (rx_byte != 8'h55)
                        state <= WAIT_IDLE;
                end
                RECEIVE: begin
                    if (!rx_valid) begin
                        bad_frame <= bad_frame || rx_error;
                        state <= CHECK_FRAME;
                    end else if (position == 1518) begin
                        state <= WAIT_IDLE;
                    end else begin
                        position <= position + 1'b1;
                        rx_crc <= crc_byte(rx_crc, rx_byte);
                        if (rx_error)
                            bad_frame <= 1;
                        if (position < 6)
                            dest_mac <= {dest_mac[39:0], rx_byte};
                        if (position >= 6 && position < 12)
                            peer_mac <= {peer_mac[39:0], rx_byte};
                        if (!position[0])
                            word_high <= rx_byte;
                        if (position == 13) begin
                            arp <= {word_high, rx_byte} == 16'h0806;
                            if ({word_high, rx_byte} != 16'h0806 && {word_high, rx_byte} != 16'h0800)
                                bad_frame <= 1;
                        end
                        if (position >= 14 && arp) begin
                            case (position)
                                15: if ({word_high, rx_byte} != 16'h0001) bad_frame <= 1;
                                17: if ({word_high, rx_byte} != 16'h0800) bad_frame <= 1;
                                19: if ({word_high, rx_byte} != 16'h0604) bad_frame <= 1;
                                21: if ({word_high, rx_byte} != 16'h0001) bad_frame <= 1;
                                22, 23, 24, 25, 26, 27: arp_sender <= {arp_sender[39:0], rx_byte};
                                28, 29, 30, 31: peer_ip <= {peer_ip[23:0], rx_byte};
                                38, 39, 40, 41: dest_ip <= {dest_ip[23:0], rx_byte};
                                default: ;
                            endcase
                        end else if (position >= 14) begin
                            if (position < 34 && position[0])
                                ip_sum <= add_word(ip_sum, {word_high, rx_byte});
                            if (position >= 34 && (position < 40 || position < udp_end)) begin
                                if (position[0]) begin
                                    udp_word <= {word_high, rx_byte};
                                    udp_word_valid <= 1;
                                end else if (position >= 42 && position + 11'd1 == udp_end) begin
                                    udp_word <= {rx_byte, 8'd0};
                                    udp_word_valid <= 1;
                                end
                            end
                            case (position)
                                14: if (rx_byte != 8'h45) bad_frame <= 1;
                                17: ip_length <= {word_high, rx_byte};
                                21: if ({word_high & 8'hbf, rx_byte} != 0) bad_frame <= 1;
                                22: if (rx_byte == 0) bad_frame <= 1;
                                23: if (rx_byte != 8'h11) bad_frame <= 1;
                                26, 27, 28, 29: peer_ip <= {peer_ip[23:0], rx_byte};
                                30, 31, 32, 33: dest_ip <= {dest_ip[23:0], rx_byte};
                                35: peer_port <= {word_high, rx_byte};
                                37: if ({word_high, rx_byte} != UDP_PORT) bad_frame <= 1;
                                39: udp_length <= {word_high, rx_byte};
                                41: udp_checksum <= {word_high, rx_byte};
                                default: ;
                            endcase
                        end
                    end
                end
                CHECK_FRAME: begin
                    state <= WAIT_IDLE;
                    if (!bad_frame && rx_crc == CRC_RESIDUE && dest_ip == IPV4_ADDRESS && (arp_valid || udp_valid)) begin
                        peer_ip_sum <= add_word(peer_ip[31:16], peer_ip[15:0]);
                        udp_pseudo_sum <= add_word(udp_length, UDP_PSEUDO_FIXED_SUM);
                        body_length <= arp ? 11'd60 : udp_body_length;
                        state <= CHECK_SUM;
                    end
                end
                CHECK_SUM: begin
                    reply_ip_checksum <= add_word(ip_length, IP_REPLY_FIXED_SUM);
                    udp_sum <= add_word(udp_sum, udp_pseudo_sum);
                    state <= PREPARE;
                end
                PREPARE: begin
                    state <= WAIT_IDLE;
                    if (arp || udp_checksum == 0 || add_word(udp_sum, peer_ip_sum) == 16'hffff) begin
                        reply_ip_checksum <= ~add_word(reply_ip_checksum, peer_ip_sum);
                        position <= 0;
                        state <= SEND_PREAMBLE;
                    end
                end
                SEND_PREAMBLE: begin
                    position <= position + 1'b1;
                    if (position == 7) begin
                        state <= SEND_BODY;
                        position <= 0;
                    end
                end
                SEND_BODY: begin
                    position <= position + 1'b1;
                    if (position == body_length - 11'd1)
                        state <= SEND_FCS;
                end
                SEND_FCS: begin
                    position <= position + 1'b1;
                    if (position == body_length + 11'd3) begin
                        state <= SEND_GAP;
                        position <= 0;
                    end
                end
                SEND_GAP: begin
                    position <= position + 1'b1;
                    if (position == 11)
                        state <= WAIT_IDLE;
                end
                default: state <= WAIT_IDLE;
            endcase
        end
    end

    always @* begin
        reply_octet = 0;
        case (state)
            SEND_PREAMBLE: reply_octet = position == 7 ? 8'hd5 : 8'h55;
            SEND_BODY: begin
                case (position)
                    0: reply_octet = peer_mac[47:40];
                    1: reply_octet = peer_mac[39:32];
                    2: reply_octet = peer_mac[31:24];
                    3: reply_octet = peer_mac[23:16];
                    4: reply_octet = peer_mac[15:8];
                    5: reply_octet = peer_mac[7:0];
                    6: reply_octet = MAC_ADDRESS[47:40];
                    7: reply_octet = MAC_ADDRESS[39:32];
                    8: reply_octet = MAC_ADDRESS[31:24];
                    9: reply_octet = MAC_ADDRESS[23:16];
                    10: reply_octet = MAC_ADDRESS[15:8];
                    11: reply_octet = MAC_ADDRESS[7:0];
                    12: reply_octet = 8'h08;
                    13: reply_octet = arp ? 8'h06 : 8'h00;
                    default: begin
                        if (arp) begin
                            case (position)
                                15: reply_octet = 8'h01;
                                16: reply_octet = 8'h08;
                                18: reply_octet = 8'h06;
                                19: reply_octet = 8'h04;
                                21: reply_octet = 8'h02;
                                22: reply_octet = MAC_ADDRESS[47:40];
                                23: reply_octet = MAC_ADDRESS[39:32];
                                24: reply_octet = MAC_ADDRESS[31:24];
                                25: reply_octet = MAC_ADDRESS[23:16];
                                26: reply_octet = MAC_ADDRESS[15:8];
                                27: reply_octet = MAC_ADDRESS[7:0];
                                28: reply_octet = IPV4_ADDRESS[31:24];
                                29: reply_octet = IPV4_ADDRESS[23:16];
                                30: reply_octet = IPV4_ADDRESS[15:8];
                                31: reply_octet = IPV4_ADDRESS[7:0];
                                32: reply_octet = peer_mac[47:40];
                                33: reply_octet = peer_mac[39:32];
                                34: reply_octet = peer_mac[31:24];
                                35: reply_octet = peer_mac[23:16];
                                36: reply_octet = peer_mac[15:8];
                                37: reply_octet = peer_mac[7:0];
                                38: reply_octet = peer_ip[31:24];
                                39: reply_octet = peer_ip[23:16];
                                40: reply_octet = peer_ip[15:8];
                                41: reply_octet = peer_ip[7:0];
                                default: ;
                            endcase
                        end else begin
                            case (position)
                                14: reply_octet = 8'h45;
                                16: reply_octet = ip_length[15:8];
                                17: reply_octet = ip_length[7:0];
                                20, 22: reply_octet = 8'h40;
                                23: reply_octet = 8'h11;
                                24: reply_octet = reply_ip_checksum[15:8];
                                25: reply_octet = reply_ip_checksum[7:0];
                                26: reply_octet = IPV4_ADDRESS[31:24];
                                27: reply_octet = IPV4_ADDRESS[23:16];
                                28: reply_octet = IPV4_ADDRESS[15:8];
                                29: reply_octet = IPV4_ADDRESS[7:0];
                                30: reply_octet = peer_ip[31:24];
                                31: reply_octet = peer_ip[23:16];
                                32: reply_octet = peer_ip[15:8];
                                33: reply_octet = peer_ip[7:0];
                                34: reply_octet = UDP_PORT[15:8];
                                35: reply_octet = UDP_PORT[7:0];
                                36: reply_octet = peer_port[15:8];
                                37: reply_octet = peer_port[7:0];
                                38: reply_octet = udp_length[15:8];
                                39: reply_octet = udp_length[7:0];
                                40, 41: ; // An IPv4 UDP checksum of zero means omitted.
                                default: if (position >= 42 && position < udp_end) reply_octet = payload_byte;
                            endcase
                        end
                    end
                endcase
            end
            default: ;
        endcase
    end
endmodule
