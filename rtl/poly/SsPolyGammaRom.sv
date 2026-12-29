// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPolyGammaRom: gamma_i = zeta^(2 BitRev7(i) + 1) mod q for i in [0, 128), zeta = 17: FIPS 203
// Appendix A's second table, in its order (Algorithm 12; plan 3.B decision 6). The basemul
// twiddles; gamma_(2k+1) = q - gamma_(2k). Output registered RD_LAT (1, 2, 3 or 4) times. Public constants.
`default_nettype none
module SsPolyGammaRom #(
  parameter int unsigned RD_LAT = ssPolyPkg::RD_LAT
) (
  input  var logic        i_clk,
  input  var logic [6:0]  i_idx,
  output var logic [11:0] o_gamma
);
  logic [11:0] g_q;

  function automatic logic [11:0] f_gamma(input logic [6:0] i);
    case (i)
      7'd0:   return 12'd17;
      7'd1:   return 12'd3312;
      7'd2:   return 12'd2761;
      7'd3:   return 12'd568;
      7'd4:   return 12'd583;
      7'd5:   return 12'd2746;
      7'd6:   return 12'd2649;
      7'd7:   return 12'd680;
      7'd8:   return 12'd1637;
      7'd9:   return 12'd1692;
      7'd10:  return 12'd723;
      7'd11:  return 12'd2606;
      7'd12:  return 12'd2288;
      7'd13:  return 12'd1041;
      7'd14:  return 12'd1100;
      7'd15:  return 12'd2229;
      7'd16:  return 12'd1409;
      7'd17:  return 12'd1920;
      7'd18:  return 12'd2662;
      7'd19:  return 12'd667;
      7'd20:  return 12'd3281;
      7'd21:  return 12'd48;
      7'd22:  return 12'd233;
      7'd23:  return 12'd3096;
      7'd24:  return 12'd756;
      7'd25:  return 12'd2573;
      7'd26:  return 12'd2156;
      7'd27:  return 12'd1173;
      7'd28:  return 12'd3015;
      7'd29:  return 12'd314;
      7'd30:  return 12'd3050;
      7'd31:  return 12'd279;
      7'd32:  return 12'd1703;
      7'd33:  return 12'd1626;
      7'd34:  return 12'd1651;
      7'd35:  return 12'd1678;
      7'd36:  return 12'd2789;
      7'd37:  return 12'd540;
      7'd38:  return 12'd1789;
      7'd39:  return 12'd1540;
      7'd40:  return 12'd1847;
      7'd41:  return 12'd1482;
      7'd42:  return 12'd952;
      7'd43:  return 12'd2377;
      7'd44:  return 12'd1461;
      7'd45:  return 12'd1868;
      7'd46:  return 12'd2687;
      7'd47:  return 12'd642;
      7'd48:  return 12'd939;
      7'd49:  return 12'd2390;
      7'd50:  return 12'd2308;
      7'd51:  return 12'd1021;
      7'd52:  return 12'd2437;
      7'd53:  return 12'd892;
      7'd54:  return 12'd2388;
      7'd55:  return 12'd941;
      7'd56:  return 12'd733;
      7'd57:  return 12'd2596;
      7'd58:  return 12'd2337;
      7'd59:  return 12'd992;
      7'd60:  return 12'd268;
      7'd61:  return 12'd3061;
      7'd62:  return 12'd641;
      7'd63:  return 12'd2688;
      7'd64:  return 12'd1584;
      7'd65:  return 12'd1745;
      7'd66:  return 12'd2298;
      7'd67:  return 12'd1031;
      7'd68:  return 12'd2037;
      7'd69:  return 12'd1292;
      7'd70:  return 12'd3220;
      7'd71:  return 12'd109;
      7'd72:  return 12'd375;
      7'd73:  return 12'd2954;
      7'd74:  return 12'd2549;
      7'd75:  return 12'd780;
      7'd76:  return 12'd2090;
      7'd77:  return 12'd1239;
      7'd78:  return 12'd1645;
      7'd79:  return 12'd1684;
      7'd80:  return 12'd1063;
      7'd81:  return 12'd2266;
      7'd82:  return 12'd319;
      7'd83:  return 12'd3010;
      7'd84:  return 12'd2773;
      7'd85:  return 12'd556;
      7'd86:  return 12'd757;
      7'd87:  return 12'd2572;
      7'd88:  return 12'd2099;
      7'd89:  return 12'd1230;
      7'd90:  return 12'd561;
      7'd91:  return 12'd2768;
      7'd92:  return 12'd2466;
      7'd93:  return 12'd863;
      7'd94:  return 12'd2594;
      7'd95:  return 12'd735;
      7'd96:  return 12'd2804;
      7'd97:  return 12'd525;
      7'd98:  return 12'd1092;
      7'd99:  return 12'd2237;
      7'd100: return 12'd403;
      7'd101: return 12'd2926;
      7'd102: return 12'd1026;
      7'd103: return 12'd2303;
      7'd104: return 12'd1143;
      7'd105: return 12'd2186;
      7'd106: return 12'd2150;
      7'd107: return 12'd1179;
      7'd108: return 12'd2775;
      7'd109: return 12'd554;
      7'd110: return 12'd886;
      7'd111: return 12'd2443;
      7'd112: return 12'd1722;
      7'd113: return 12'd1607;
      7'd114: return 12'd1212;
      7'd115: return 12'd2117;
      7'd116: return 12'd1874;
      7'd117: return 12'd1455;
      7'd118: return 12'd1029;
      7'd119: return 12'd2300;
      7'd120: return 12'd2110;
      7'd121: return 12'd1219;
      7'd122: return 12'd2935;
      7'd123: return 12'd394;
      7'd124: return 12'd885;
      7'd125: return 12'd2444;
      7'd126: return 12'd2154;
      7'd127: return 12'd1175;
      default: return 12'd0;
    endcase
  endfunction

  always_ff @(posedge i_clk) begin
    g_q <= f_gamma(i_idx);
  end

  generate
    if (RD_LAT == 1) begin: l_lat1
      assign o_gamma = g_q;
    end else if (RD_LAT == 2) begin: l_lat2
      logic [11:0] g2_q;
      always_ff @(posedge i_clk) begin
        g2_q <= g_q;
      end
      assign o_gamma = g2_q;
    end else if (RD_LAT == 3) begin: l_lat3
      logic [11:0] g2_q, g3_q;
      always_ff @(posedge i_clk) begin
        g2_q <= g_q;
        g3_q <= g2_q;
      end
      assign o_gamma = g3_q;
    end else if (RD_LAT == 4) begin: l_lat4
      // Registers, not the uSRAM shift register Synplify infers from four stages: that RAM reads and
      // writes without a conflict check (FX107), which nothing here can show to be safe.
      (* syn_srlstyle = "registers" *) logic [11:0] g2_q, g3_q, g4_q;
      always_ff @(posedge i_clk) begin
        g2_q <= g_q;
        g3_q <= g2_q;
        g4_q <= g3_q;
      end
      assign o_gamma = g4_q;
    end else begin: l_bad
      // IEEE 1800-2017 20.11: an elaboration-time error. The engine passes 4 and ss 3 uses 2.
      $error("SsPolyGammaRom: RD_LAT %0d is not supported (1, 2, 3 or 4)", RD_LAT);
      assign o_gamma = '0;
    end
  endgenerate
endmodule
`default_nettype wire
