// S0 is the active-low reset. Synchronize S1 and S2 to the board clock.
module buttons (
    input  wire       clk,
    input  wire       key0_n,
    input  wire       key1_n,
    input  wire       key2_n,
    output wire [2:0] pressed
);
    reg [1:0] keys_meta, keys_sync;

    // The first flip-flop can see a transition near a clock edge. The second
    // gives that signal another cycle to settle before the rest of the design uses it.
    always @(posedge clk or negedge key0_n) begin
        if (!key0_n) begin
            keys_meta <= 2'b11;
            keys_sync <= 2'b11;
        end else begin
            keys_meta <= {key2_n, key1_n};
            keys_sync <= keys_meta;
        end
    end

    // pressed[2:0] maps to S2, S1, S0 in active-high form. S0 has priority
    // during reset. This stage synchronizes S1 and S2 but leaves switch bounce intact.
    assign pressed = !key0_n ? 3'b001 : {~keys_sync, 1'b0};
endmodule
