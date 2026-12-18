`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: usb_phy_send
// Description:
//   USB 1.1 PHY transmit path. Takes a stream of raw (un-encoded) bits and
//   drives the D+/D- lines with:
//     - NRZI encoding   (0 = toggle line state, 1 = hold line state)
//     - Bit stuffing    (a 0 is inserted after six consecutive 1s)
//     - End-of-packet   (SE0, SE0, J) when no bit is available on a bit tick
//
//   Upstream supplies the packet contents (SYNC, PID, payload, CRC)
//
//   This is for a full speed connection, so low speed (1.5 Mbit/s) swap has the same
//   J and K parameters.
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
    parameter logic [1:0] SE0 = 2'b00,
    parameter DIVIDER_HIGH    = 4,
    parameter DIVIDER_LOW     = 8
) (
    input               usb_clk_i,
    input               reset_i,
    output logic [1:0]  usb_data_o,
    output logic        active_cycle_o,
    output              idle_o,

    input               send_data_i,
    input               send_valid_i,
    input               send_low_speed_i,
    output logic        send_ack_o
);

localparam BIT_STUFFING_COUNTER = 6;    // USB standard defines 6 consequtive 1's as the maximum

typedef enum logic [2:0] {
    IDLE,       // bus idle (J), waiting for a packet to start
    SENDING,    // sending packet bits from upstream
    EOP_A,      // second bit time of SE0 (first was driven on entry)
    EOP_B,      // J bit time driven on entry
    EOP_C       // returns to IDLE next tick. No change in usb_data, but this moves idle_o to 0
} state_t;

logic [1:0] usb_data;

state_t state = IDLE;

logic[$clog2(DIVIDER_HIGH*DIVIDER_LOW)-1:0] freq_div_counter = 0;
logic low_speed;

logic[$clog2(BIT_STUFFING_COUNTER+1)-1:0] bit_stuffing_counter;

assign active_cycle_o = freq_div_counter==0;
assign idle_o = state==IDLE;

always_ff@(posedge usb_clk_i) begin
    if( reset_i ) begin
        usb_data <= J;
        state <= IDLE;

        freq_div_counter <= 0;
        bit_stuffing_counter <= BIT_STUFFING_COUNTER;
    end else begin
        if( state!=IDLE ) begin
            freq_div_counter <= freq_div_counter + (low_speed ? 1 : DIVIDER_LOW);
        end

        if( send_ack_o ) begin
            if( send_valid_i ) begin
                if( state==IDLE ) begin
                    state <= SENDING;
                    freq_div_counter <= (send_low_speed_i ? 1 : DIVIDER_LOW);
                    low_speed <= send_low_speed_i;
                end

                if( send_data_i ) begin
                    bit_stuffing_counter <= bit_stuffing_counter - 1;
                end else begin
                    usb_data <= ~usb_data;
                    bit_stuffing_counter <= BIT_STUFFING_COUNTER;
                end
            end else if( state==SENDING ) begin
                state <= EOP_A;
                usb_data <= SE0;      // First bit of EOP
                bit_stuffing_counter <= BIT_STUFFING_COUNTER;
            end
        end

        if( active_cycle_o ) begin
            case( state )
                SENDING: begin
                    if( bit_stuffing_counter==0 ) begin
                        usb_data <= ~usb_data;          // Stuffed bit
                        bit_stuffing_counter <= BIT_STUFFING_COUNTER;
                    end
                end
                EOP_A: begin
                    state <= EOP_B;
                    usb_data <= SE0;
                end
                EOP_B: begin
                    usb_data <= J;                      // End of packet indication
                    state <= EOP_C;
                end
                EOP_C: begin
                    state <= IDLE;
                    freq_div_counter <= 0;
                end
            endcase
        end
    end
end

always_comb begin
    send_ack_o = 1'b0;

    if( state==IDLE || (state==SENDING && bit_stuffing_counter!=0) )
        send_ack_o = 1'b1;

    if( !active_cycle_o || reset_i )
        send_ack_o = 1'b0;
end

always_comb
    if( reset_i )
        usb_data_o = SE0;
    else
        usb_data_o = usb_data;
endmodule
