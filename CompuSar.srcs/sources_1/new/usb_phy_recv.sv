`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: usb_phy_recv
// Author:      Claude Sonnet 5.5 medium
// Create Date: 12/12/2026 01:54:40 PM
//
// Description:
//   Downstream-facing (host side) USB receive PHY, 48 MHz clock.
//   Full speed (12 Mbit/s, DIVIDER_HIGH = 4 clocks/bit) or low speed carried
//   with FS J/K levels (1.5 Mbit/s). DIVIDER_LOW is the LS/FS bit-time ratio
//   (12 / 1.5 = 8), so a low speed bit lasts DIVIDER_HIGH * DIVIDER_LOW = 32 clocks.
//
//   Responsibilities:
//     * 2-FF synchronise D+/D-
//     * Bit-clock recovery: phase counter restarts on every line-state change,
//       the line is sampled in the middle of each bit cell
//     * NRZI decode (no transition = 1, transition = 0)
//     * Bit-stuff violation (7 consecutive 1s), SE1, malformed EOP -> recv_error_o
//     * EOP (SE0 SE0 J) -> recv_eop_o
//
//   Packet start:
//     The first J->K transition after idle starts a packet. Bit timing is
//     locked to that edge. Every bit from the first K is delivered, so the
//     SYNC pattern KJKJKJKK is delivered as the NRZI-decoded bits
//     0,0,0,0,0,0,0,1 (first bit received first). The consumer only has to
//     match that 8-bit pattern; the PHY does not check it.
//
//   Bit stuffing:
//     The stuffed 0 that follows six 1s is always removed (no
//     recv_bit_valid_o pulse). Seven 1s in a row is a stuff violation and
//     raises recv_error_o.
//
//   Output protocol (all one-clock pulses except idle_o / recv_bit_o):
//     idle_o            high while no packet is in progress. A falling edge
//                       means a packet started, a rising edge means it ended
//                       (cleanly or after an error).
//     recv_bit_valid_o  recv_bit_o carries a new decoded bit
//     recv_eop_o        clean EOP seen, packet complete
//     recv_error_o      packet aborted. No recv_eop_o follows. The PHY stays
//                       non-idle until the line has gone quiet again.
//
//   Notes:
//     * reset_i is synchronous, active high.
//     * recv_low_speed_i must be stable while a packet is being received.
//     * The module does not know when the host itself is transmitting. Keep
//       it in reset (or ignore its outputs) while the transmitter drives the bus.
//////////////////////////////////////////////////////////////////////////////////

module usb_phy_recv #(
    parameter logic [1:0] J   = 2'b01,  // D+ = [0], D- = [1]
    parameter logic [1:0] K   = 2'b10,
    parameter logic [1:0] SE0 = 2'b00,
    parameter DIVIDER_HIGH    = 4,      // clocks per FS bit (48 MHz / 12 Mbit/s)
    parameter DIVIDER_LOW     = 8       // LS/FS bit-time ratio (12 / 1.5). A LS bit is
                                        // DIVIDER_HIGH * DIVIDER_LOW clocks (32 here)
)(
    input  logic        usb_clk_i,
    input  logic        reset_i,
    input  logic [1:0]  usb_data_i,
    input  logic        recv_low_speed_i,
    output logic        idle_o,

    output logic        recv_bit_o,
    output logic        recv_bit_valid_o,
    output logic        recv_eop_o,
    output logic        recv_error_o
);

    // ------------------------------------------------------------------
    // Local definitions
    // ------------------------------------------------------------------
    localparam int DIV_LS  = DIVIDER_HIGH * DIVIDER_LOW;   // clocks per LS bit
    localparam int DIV_MAX = (DIVIDER_HIGH > DIV_LS) ? DIVIDER_HIGH : DIV_LS;
    localparam int PW      = (DIV_MAX > 1) ? $clog2(DIV_MAX) : 1;

    typedef enum logic [2:0] {
        S_IDLE,     // line idle (J), waiting for K
        S_DATA,     // receiving NRZI data
        S_EOP,      // SE0 seen, expecting SE0 SE0 J
        S_ERR       // error raised, waiting for the line to go quiet
    } state_t;

    state_t state;

    // ------------------------------------------------------------------
    // Input synchroniser and edge detect
    // ------------------------------------------------------------------
    logic [1:0] sync1, sync2, line_q;
    wire  [1:0] line   = sync2;
    wire        edge_w = (line != line_q);

    wire sym_j   = (line == J);
    wire sym_k   = (line == K);
    wire sym_se0 = (line == SE0);
    // anything else (SE1 / invalid) falls through to the error paths

    // ------------------------------------------------------------------
    // Bit timing: phase counts clocks since the last line-state change.
    // A bit is sampled when the phase equals half the bit time. Because the
    // phase restarts on every edge, the sample point re-centres on each
    // transition, which tracks small device clock deviations.
    // ------------------------------------------------------------------
    logic [PW-1:0] phase;

    wire [PW-1:0] div_last = recv_low_speed_i ? PW'(DIV_LS  - 1) : PW'(DIVIDER_HIGH - 1);
    wire [PW-1:0] smp_idx  = recv_low_speed_i ? PW'(DIV_LS  / 2) : PW'(DIVIDER_HIGH / 2);
    wire [PW-1:0] cur_idx  = edge_w ? '0 : phase;       // index inside the current bit cell
    wire          sample   = (cur_idx == smp_idx);      // smp_idx >= 1, never true on an edge

    // ------------------------------------------------------------------
    // Decoder state
    // ------------------------------------------------------------------
    logic       last_k;     // previous sampled symbol was K
    logic [2:0] ones;       // consecutive 1 bits, 0..6
    logic       se0_two;    // EOP: at least two SE0 samples seen
    logic       saw_se0;    // ERR: SE0 seen while waiting for quiet line
    logic [2:0] j_cnt;      // ERR: consecutive J samples

    assign idle_o = (state == S_IDLE);

    // task-free helper: raise error
    `define RAISE_ERROR \
        recv_error_o <= 1'b1; \
        state        <= S_ERR; \
        j_cnt        <= '0;   \
        saw_se0      <= 1'b0;

    always_ff @(posedge usb_clk_i) begin
        // defaults: pulses
        recv_bit_valid_o <= 1'b0;
        recv_eop_o       <= 1'b0;
        recv_error_o     <= 1'b0;

        // synchroniser / timing run continuously
        sync1  <= usb_data_i;
        sync2  <= sync1;
        line_q <= line;
        phase  <= (cur_idx >= div_last) ? '0 : cur_idx + 1'b1;

        if (reset_i) begin
            sync1      <= J;
            sync2      <= J;
            line_q     <= J;
            phase      <= '0;
            state      <= S_IDLE;
            recv_bit_o <= 1'b0;
            last_k     <= 1'b0;
            ones       <= '0;
            se0_two    <= 1'b0;
            saw_se0    <= 1'b0;
            j_cnt      <= '0;
        end else begin
            case (state)
            // ----------------------------------------------------------
            S_IDLE: begin
                // SE0 while idle (reset/disconnect) is not our business
                // The first sample (J->K = transition = 0) goes through the
                // normal S_DATA decode path.
                if (sym_k) begin
                    state  <= S_DATA;
                    last_k <= 1'b0;     // previous level was J
                    ones   <= '0;
                end
            end

            // ----------------------------------------------------------
            S_DATA: begin
                if (sample) begin
                    if (sym_j || sym_k) begin
                        last_k <= sym_k;
                        if (sym_k == last_k) begin
                            // ---- decoded 1 ----
                            if (ones == 3'd6) begin
                                `RAISE_ERROR            // bit-stuff violation
                            end else begin
                                ones             <= ones + 1'b1;
                                recv_bit_o       <= 1'b1;
                                recv_bit_valid_o <= 1'b1;
                            end
                        end else begin
                            // ---- decoded 0 ----
                            ones <= '0;
                            if (ones != 3'd6) begin             // ones == 6: stuffed 0, drop
                                recv_bit_o       <= 1'b0;
                                recv_bit_valid_o <= 1'b1;
                            end
                        end
                    end else if (sym_se0) begin
                        state   <= S_EOP;
                        se0_two <= 1'b0;        // this is the first SE0 sample
                    end else begin
                        `RAISE_ERROR                // SE1 / invalid
                    end
                end
            end

            // ----------------------------------------------------------
            // EOP = SE0 for two bit times, then J
            S_EOP: begin
                if (sample) begin
                    if (sym_se0) begin
                        se0_two <= 1'b1;
                    end else if (sym_j && se0_two) begin
                        recv_eop_o <= 1'b1;
                        state      <= S_IDLE;
                    end else begin
                        `RAISE_ERROR                // short SE0, K or SE1
                    end
                end
            end

            // ----------------------------------------------------------
            // Wait until the line is quiet: SE0 followed by J, or J held
            // for 8 bit times (more than any legal run of 1s)
            S_ERR: begin
                if (sample) begin
                    if (sym_se0) begin
                        saw_se0 <= 1'b1;
                        j_cnt   <= '0;
                    end else if (sym_j) begin
                        if (saw_se0 || j_cnt == 3'd7) state <= S_IDLE;
                        else                          j_cnt <= j_cnt + 1'b1;
                    end else begin
                        saw_se0 <= 1'b0;
                        j_cnt   <= '0;
                    end
                end
            end

            default: state <= S_IDLE;
            endcase
        end
    end

    `undef RAISE_ERROR

endmodule
