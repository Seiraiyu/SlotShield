// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_kat_vec_pkg: the one reader for SlotShield's KAT vector files (design 1595,
// "Vector files"; ss 1.B moved it here from ss_golden_kat_tb so the plain bench and
// the UVM NIST sequence decode records the same way). File format: the docstring of
// verif/kat/tools/acvp2hex.py. One file is held at a time, in `mem`.
//   load(path, want)  "" on success, else why it failed (the caller ends the run)
//   get_case(i)       case i of the loaded file, decoded
//   first_diff(a,b,n) the first differing byte of two n-byte fields, or -1
// Byte i of a field is bits [8i+7:8i] (ss_golden_pkg's order).
package ss_kat_vec_pkg;
  import ss_golden_pkg::*;

  localparam int unsigned MEM_BYTES = 1 << 18;  // the largest file (decaps) is 186,804 bytes
  localparam int unsigned HDR       = 16;
  localparam int unsigned MAXB      = 8 * SS_MAX_BYTES;

  typedef bit [MAXB-1:0] field_t;

  // The file header's function code, which is also a KAT job's op (ss_kat_pkg, SsKatStub).
  typedef enum int unsigned {
    SS_KAT_KEYGEN  = 1,
    SS_KAT_ENCAPS  = 2,
    SS_KAT_DECAPS  = 3,
    SS_KAT_EKCHECK = 4,
    SS_KAT_DKCHECK = 5
  } ss_kat_op_e;

  // One decoded record. Fields the op doesn't have are zero.
  typedef struct {
    ss_kat_op_e                op;
    int unsigned               tcid;
    int unsigned               tgid;
    int unsigned               revision;  // 0 FIPS203, 1 FIPS203-tr1
    bit                        flag;      // decaps: seed key format; ek/dk checks: expected to pass
    bit [8*SS_SEED_BYTES-1:0]  d, z, m;
    bit [8*SS_EK_BYTES-1:0]    ek;
    bit [8*SS_DK_BYTES-1:0]    dk;
    bit [8*SS_CT_BYTES-1:0]    ct;
    bit [8*SS_K_BYTES-1:0]     k;
  } ss_kat_case_t;

  bit [7:0]    mem [0:MEM_BYTES-1];
  ss_kat_op_e  cur_op;
  int unsigned cur_cases;
  int unsigned cur_len;

  function automatic string op_name(ss_kat_op_e op);
    case (op)
      SS_KAT_KEYGEN:  return "keygen";
      SS_KAT_ENCAPS:  return "encaps";
      SS_KAT_DECAPS:  return "decaps";
      SS_KAT_EKCHECK: return "ekcheck";
      SS_KAT_DKCHECK: return "dkcheck";
      default:        return "unknown";
    endcase
  endfunction

  // The function code for a +test= name, or 0 if it isn't one of the five.
  function automatic int unsigned code_of(string t);
    case (t)
      "keygen":  return 1;
      "encaps":  return 2;
      "decaps":  return 3;
      "ekcheck": return 4;
      "dkcheck": return 5;
      default:   return 0;
    endcase
  endfunction

  // Record length for a function code, or 0 for an unknown code.
  function automatic int unsigned rec_len_of(int unsigned c);
    case (c)
      1: return 8 + 2*SS_SEED_BYTES + SS_EK_BYTES + SS_DK_BYTES;                // 3656
      2: return 8 + SS_EK_BYTES + SS_SEED_BYTES + SS_CT_BYTES + SS_K_BYTES;     // 2344
      3: return 8 + 2*SS_SEED_BYTES + SS_DK_BYTES + SS_CT_BYTES + SS_K_BYTES;   // 3592
      4: return 8 + SS_EK_BYTES;                                                // 1192
      5: return 8 + SS_DK_BYTES;                                                // 2408
      default: return 0;
    endcase
  endfunction

  function automatic int unsigned rd32(int unsigned off);
    return {mem[off+3], mem[off+2], mem[off+1], mem[off]};
  endfunction

  // n bytes from off, byte i at bits [8i+7:8i].
  function automatic field_t field(int unsigned off, int unsigned n);
    field_t v = '0;
    for (int unsigned i = 0; i < n; i++) v[8*i +: 8] = mem[off+i];
    return v;
  endfunction

  function automatic int first_diff(field_t a, field_t b, int unsigned n);
    for (int unsigned i = 0; i < n; i++)
      if (a[8*i +: 8] != b[8*i +: 8]) return int'(i);
    return -1;
  endfunction

  // Loads one vector file. want = a function code, or 0 for any. Returns "" or the reason.
  function automatic string load(string path, int unsigned want);
    int          fd;
    int unsigned c, end_at;
    foreach (mem[i]) mem[i] = 8'h00;  // $readmemh leaves words it doesn't load untouched (21.4)
    fd = $fopen(path, "r");
    if (fd == 0) return $sformatf("vector file not loaded: cannot open %s", path);
    $fclose(fd);
    $readmemh(path, mem);
    if ({mem[0], mem[1], mem[2], mem[3]} != 32'h53534B56)
      return $sformatf("vector file not loaded: no SSKV header in %s", path);
    c = mem[5];
    if (mem[4] != 8'd1 || rec_len_of(c) == 0 || (want != 0 && c != want)) begin
      string w = "1-5";
      if (want != 0) w = $sformatf("%0d", want);
      return $sformatf("vector format mismatch in %s: version %0d function %0d, expected version 1 function %s",
                       path, mem[4], c, w);
    end
    cur_cases = rd32(8);
    cur_len   = rd32(12);
    if (cur_len != rec_len_of(c))
      return $sformatf("vector format mismatch in %s: record length %0d, expected %0d", path, cur_len, rec_len_of(c));
    end_at = HDR + cur_cases * cur_len;
    if (end_at + 4 > MEM_BYTES) return $sformatf("vector file too large: %s is %0d bytes", path, end_at + 4);
    if ({mem[end_at], mem[end_at+1], mem[end_at+2], mem[end_at+3]} != 32'h454E4421)
      return $sformatf("vector file truncated: no END! trailer after %0d records in %s", cur_cases, path);
    cur_op = ss_kat_op_e'(c);
    return "";
  endfunction

  // Case i (0-based) of the loaded file. Record layout: acvp2hex.py FUNCS.
  function automatic ss_kat_case_t get_case(int unsigned i);
    ss_kat_case_t r;
    int unsigned  off = HDR + i * cur_len;
    int unsigned  p   = off + 8;
    r.op       = cur_op;
    r.tcid     = rd32(off);
    r.tgid     = {mem[off+5], mem[off+4]};
    r.revision = mem[off+6];
    r.flag     = mem[off+7][0];
    case (cur_op)
      SS_KAT_KEYGEN: begin   // d z ek dk
        r.d  = field(p, SS_SEED_BYTES);
        r.z  = field(p + 32, SS_SEED_BYTES);
        r.ek = field(p + 64, SS_EK_BYTES);
        r.dk = field(p + 64 + SS_EK_BYTES, SS_DK_BYTES);
      end
      SS_KAT_ENCAPS: begin   // ek m c k
        r.ek = field(p, SS_EK_BYTES);
        r.m  = field(p + SS_EK_BYTES, SS_SEED_BYTES);
        r.ct = field(p + SS_EK_BYTES + 32, SS_CT_BYTES);
        r.k  = field(p + SS_EK_BYTES + 32 + SS_CT_BYTES, SS_K_BYTES);
      end
      SS_KAT_DECAPS: begin   // d z dk c k (d, z zero unless flag: VENDOR.md)
        r.d  = field(p, SS_SEED_BYTES);
        r.z  = field(p + 32, SS_SEED_BYTES);
        r.dk = field(p + 64, SS_DK_BYTES);
        r.ct = field(p + 64 + SS_DK_BYTES, SS_CT_BYTES);
        r.k  = field(p + 64 + SS_DK_BYTES + SS_CT_BYTES, SS_K_BYTES);
      end
      SS_KAT_EKCHECK: r.ek = field(p, SS_EK_BYTES);
      default:        r.dk = field(p, SS_DK_BYTES);
    endcase
    return r;
  endfunction

endpackage
