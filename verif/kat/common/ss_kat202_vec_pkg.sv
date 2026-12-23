// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_kat202_vec_pkg: the one reader for SlotShield's FIPS 202 vector files (SSKH
// format, written by verif/kat/tools/acvp2hex.py; design 1630 "FIPS 202 vectors").
// Used by the golden FIPS 202 bench (ss 2.A) and the Keccak core benches (ss 2.B,
// 2.C). It holds one file at a time. Words are 64-bit; byte j of a word is bits
// [8j+7:8j], the Keccak core's port order. Package variables carry a k202_ prefix,
// so they never share a name with ss 1.B's ss_kat_vec_pkg (RyuSimAlt #812/#815).
// VERIFICATION ONLY.
package ss_kat202_vec_pkg;

  localparam int unsigned SS_K202_MEM_WORDS = 1 << 17;  // the largest file (shake128) is 61,215 words
  localparam int unsigned SS_K202_MAX_CASES = 1024;     // the largest file has 505 cases
  localparam bit [63:0]   SS_K202_TRAILER   = 64'h0000_0000_2144_4E45;  // "END!", then four zero bytes

  bit [63:0]   k202_mem [0:SS_K202_MEM_WORDS-1];
  int unsigned k202_off [0:SS_K202_MAX_CASES-1];  // word offset of each record's first word
  int unsigned k202_cases;
  int unsigned k202_mode;

  function automatic int unsigned k202_words(int unsigned nbytes);
    return (nbytes + 7) / 8;
  endfunction

  // Header word 0: "SSKH", version 1, the mode byte, then two zero bytes.
  function automatic bit [63:0] k202_magic(int unsigned mode);
    return {16'h0000, 8'(mode), 8'h01, 32'h484B_5353};
  endfunction

  // Load and check one file. Returns "" on success, else why it was refused.
  function automatic string k202_load(string path, int unsigned mode);
    int          fd;
    int unsigned total;
    int unsigned p = 2;
    fd = $fopen(path, "r");
    if (fd == 0) return $sformatf("vector file not loaded: cannot open %s", path);
    $fclose(fd);
    $readmemh(path, k202_mem);
    if (k202_mem[0][31:0] != 32'h484B_5353)
      return $sformatf("vector file not loaded: no SSKH header in %s", path);
    if (k202_mem[0] != k202_magic(mode))
      return $sformatf("vector format mismatch: header 'h%016h, expected 'h%016h (version 1, mode %0d)",
                       k202_mem[0], k202_magic(mode), mode);
    k202_cases = k202_mem[1][31:0];
    total      = k202_mem[1][63:32];
    if (total < 3 || total > SS_K202_MEM_WORDS)
      return $sformatf("vector format mismatch: the header says %0d words", total);
    if (k202_cases > SS_K202_MAX_CASES)
      return $sformatf("vector format mismatch: %0d cases, at most %0d", k202_cases, SS_K202_MAX_CASES);
    for (int unsigned r = 0; r < k202_cases; r++) begin
      if (p + 2 > total - 1)
        return $sformatf("vector file truncated: record %0d would start at word %0d of %0d", r + 1, p, total);
      k202_off[r] = p;
      p += 2 + k202_words(k202_mem[p+1][31:0]) + k202_words(k202_mem[p+1][63:32]);
    end
    if (p != total - 1)
      return $sformatf("vector format mismatch: records end at word %0d, the trailer is at word %0d", p, total - 1);
    if (k202_mem[total-1] != SS_K202_TRAILER)
      return $sformatf("vector file truncated: no END! trailer at word %0d", total - 1);
    k202_mode = mode;
    return "";
  endfunction

  function automatic int unsigned k202_tcid(int unsigned r);
    return k202_mem[k202_off[r]][31:0];
  endfunction

  function automatic int unsigned k202_msg_bytes(int unsigned r);
    return k202_mem[k202_off[r] + 1][31:0];
  endfunction

  function automatic int unsigned k202_out_bytes(int unsigned r);
    return k202_mem[k202_off[r] + 1][63:32];
  endfunction

  function automatic bit [63:0] k202_msg_word(int unsigned r, int unsigned k);
    return k202_mem[k202_off[r] + 2 + k];
  endfunction

  function automatic bit [63:0] k202_md_word(int unsigned r, int unsigned k);
    return k202_mem[k202_off[r] + 2 + k202_words(k202_msg_bytes(r)) + k];
  endfunction

  // "record 26 tcId=246 tgId=1 rev=2.0 AFT msg=103B out=32B": how a failure names a case.
  function automatic string k202_origin(int unsigned r);
    bit [63:0] h = k202_mem[k202_off[r]];
    return $sformatf("record %0d tcId=%0d tgId=%0d rev=%s %s msg=%0dB out=%0dB", r + 1, h[31:0], h[47:32],
                     (h[55:48] != 0) ? "FIPS202" : "1.0/2.0", (h[63:56] != 0) ? "VOT" : "AFT",
                     k202_msg_bytes(r), k202_out_bytes(r));
  endfunction

endpackage
