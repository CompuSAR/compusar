`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: usb_phy_send
// Description:
//   USB 1.1 PHY transmit path. Takes a stream of raw (un-encoded) bits and
//   drives the D+/D- lines with:
//     - SYNC            (KJKJKJKK) generated automatically at packet start
//     - NRZI encoding   (0 = toggle line state, 1 = hold line state)
//     - Bit stuffing    (a 0 is inserted after six consecutive 1s)
//     - End-of-packet   (SE0, SE0, J) when no bit is available on a bit tick
//
//   Upstream supplies only the packet contents (PID, payload, CRC), NOT the
//   SYNC.
//
//   For low speed (1.5 Mbit/s) swap the J and K parameters, since the
//   polarity of idle is inverted, and pulse usb_clk_divider_i at 1.5 MHz.
//
// Handshake:
//   A bit is consumed on a cycle where send_valid_i && send_ack_o are both 1.
//   Asserting send_valid_i while the bus is idle starts a packet: the SYNC is
//   sent first (send_ack_o stays low), and upstream should keep holding
//   send_valid_i/send_data_i until the first ack. send_ack_o is only ever high
//   on a usb_clk_divider_i cycle, and is low during SYNC, stuffed bits and the
//   EOP sequence. If a divider tick arrives mid-packet (after SYNC) with no
//   valid bit pending, that is treated as end of packet.
//////////////////////////////////////////////////////////////////////////////////

module usb_phy_send #(
    parameter logic [1:0] J   = 2'b01,  // D+ = [0], D- = [1]
    parameter logic [1:0] K   = 2'b10,
    parameter logic [1:0] SE0 = 2'b00
) (
    input  logic       usb_clk_i,
    input  logic       usb_clk_divider_i,
    // D+ is usb_data_o[0], D- is [1]
    output logic [1:0] usb_data_o = J,   // bus idles in J

    input  logic       send_data_i,
    input  logic       send_valid_i,
    output logic       send_ack_o
);

typedef enum logic [2:0] {
    IDLE,       // bus idle (J), waiting for a packet to start
    SYNC,       // sending the remainder of SYNC
    SENDING,    // sending packet bits from upstream
    EOP_A,      // second bit time of SE0 (first was driven on entry)
    EOP_B       // J bit time driven on entry; returns to IDLE next tick
} state_t;

state_t state = IDLE;

// Number of consecutive 1s sent on the wire (including SYNC's trailing 1)
logic [2:0] ones = 3'd0;

// Index of the next SYNC bit to send (bits 0..6 are 0, bit 7 is 1)
logic [2:0] sync_idx = 3'd0;

// After six 1s the next bit time must carry a stuffed 0. This applies even
// at the end of a packet (e.g. the last CRC bit being the sixth 1).
wire stuff_now = (state == SENDING) && (ones == 3'd6);

// Toggle J <-> K
wire [1:0] toggled = (usb_data_o == J) ? K : J;

// Only accept data when it can actually go on the line
assign send_ack_o = usb_clk_divider_i && send_valid_i &&
    (state == SENDING) && !stuff_now;

    always_ff @(posedge usb_clk_i) begin
        // Line only changes on bit-boundary cycles
        if (usb_clk_divider_i) begin
            case (state)
                IDLE: begin
                    ones <= 3'd0;
                    if (send_valid_i) begin
                        // SYNC bit 0 is a 0: toggle from idle J to K
                        usb_data_o <= K;
                        sync_idx   <= 3'd1;
                        state      <= SYNC;
                end else begin
                    usb_data_o <= J;
                end
            end

            SYNC: begin
                if (sync_idx == 3'd7) begin
                    // Final SYNC bit is a 1: hold line (K)
                    ones  <= 3'd1;
                    state <= SENDING;
                end else begin
                    // SYNC bits 1..6 are 0s: toggle
                    usb_data_o <= toggled;
                    sync_idx   <= sync_idx + 3'd1;
                end
            end

            SENDING: begin
                if (stuff_now) begin
                    // Stuffed 0: toggle, don't consume input
                    usb_data_o <= toggled;
                    ones       <= 3'd0;
                end else if (send_valid_i) begin
                    if (send_data_i) begin
                        ones <= ones + 3'd1;      // 1: hold line
                    end else begin
                        usb_data_o <= toggled;    // 0: toggle line
                        ones       <= 3'd0;
                    end
                end else begin
                    // No bit ready: end of packet, start SE0
                    usb_data_o <= SE0;
                    ones       <= 3'd0;
                    state      <= EOP_A;
                end
            end

            EOP_A: begin
                // Hold SE0 for a second bit time
                state <= EOP_B;
            end

            EOP_B: begin
                // Drive J for one bit time, then bus is idle
                usb_data_o <= J;
                state      <= IDLE;
            end

            default: state <= IDLE;
        endcase
    end
end

endmodule
