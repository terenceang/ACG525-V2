// S0 is the active-low reset. Synchronize S1 and S2 to the board clock.
module buttons (
    input  wire       clk,
    input  wire       key0_n,
    input  wire       key1_n,
    input  wire       key2_n,
    output wire [2:0] pressed
);
    reg [1:0] keys_meta, keys_sync;

    always @(posedge clk or negedge key0_n) begin
        if (!key0_n) begin
            keys_meta <= 2'b11;
            keys_sync <= 2'b11;
        end else begin
            keys_meta <= {key2_n, key1_n};
            keys_sync <= keys_meta;
        end
    end

    // Give S0 priority while reset is held.
    assign pressed = !key0_n ? 3'b001 : {~keys_sync, 1'b0};
endmodule
