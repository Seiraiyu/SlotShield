// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// The engine bench's sequences (plan 5.B). ss 1's ss_kat_rand_seq is used as it is.
//   ss_mlkem_nist_seq   ss_kat_nist_seq's cases, dealt across +kat_shards=<n> +kat_shard=<k> jobs
//   ss_mlkem_smoke_seq  one job of each op, a tampered decaps and a failing ekcheck (golden inputs)
//   ss_mlkem_raw_seq    one packet exactly as given (framing errors)
//   ss_mlkem_ni_seq     twin pairs for the lockstep test: same public inputs, different secrets

// Every case of each file; with shards > 1 only the cases whose index across all the files, in
// order, is shard mod shards (ss 3.C's scheme: no gap, no overlap, every count still checked).
class ss_mlkem_nist_seq extends uvm_sequence #(ss_kat_item);
  `uvm_object_utils(ss_mlkem_nist_seq)
  string       files[$];
  int unsigned want_cases[$];
  int unsigned shards = 1;
  int unsigned shard  = 0;
  int unsigned n_sent;

  function new(string name = "ss_mlkem_nist_seq");
    super.new(name);
  endfunction

  // +kat_vectors=<file>[:<file>...] +kat_cases=<n>[:<n>...] [+kat_shards=<n> +kat_shard=<k>]
  function void from_plusargs();
    string v, c;
    string counts[$];
    if (!$value$plusargs("kat_vectors=%s", v)) `uvm_fatal("KAT_ARGS", "no +kat_vectors=<file>[:<file>...]")
    if (!$value$plusargs("kat_cases=%s", c))   `uvm_fatal("KAT_ARGS", "no +kat_cases=<n>[:<n>...]")
    void'($value$plusargs("kat_shards=%d", shards));
    void'($value$plusargs("kat_shard=%d", shard));
    split_list(v, files);
    split_list(c, counts);
    foreach (counts[i]) want_cases.push_back(counts[i].atoi());
  endfunction

  virtual task body();
    int unsigned seen = 0;
    if (files.size() == 0 || files.size() != want_cases.size())
      `uvm_fatal("KAT_ARGS", $sformatf("%0d vector files but %0d case counts", files.size(), want_cases.size()))
    if (shards == 0 || shard >= shards)
      `uvm_fatal("KAT_ARGS", $sformatf("+kat_shard=%0d +kat_shards=%0d: need 0 <= shard < shards", shard, shards))
    foreach (files[f]) begin
      string why = load(files[f], 0);
      if (why != "") `uvm_fatal("KAT_VECTORS", why)
      if (cur_cases != want_cases[f])
        `uvm_error("KAT_CASES", $sformatf("case count: %s has %0d, +kat_cases says %0d (VENDOR.md)",
                                          files[f], cur_cases, want_cases[f]))
      `uvm_info("KAT_FILE", $sformatf("%s: %0d %s cases, shard %0d of %0d", files[f], cur_cases, op_name(cur_op),
                                      shard, shards), UVM_LOW)
      for (int unsigned i = 0; i < cur_cases; i++, seen++) begin
        ss_kat_case_t c;
        if (seen % shards != shard) continue;
        c   = get_case(i);
        req = ss_kat_item::type_id::create($sformatf("nist_%s_%0d", op_name(c.op), c.tcid));
        req.op      = c.op;
        req.origin  = $sformatf("NIST %s tcId=%0d tgId=%0d rev=%0d", op_name(c.op), c.tcid, c.tgid, c.revision);
        req.d  = c.d;  req.z  = c.z;  req.m  = c.m;
        req.ek = c.ek; req.dk = c.dk; req.ct = c.ct;
        req.has_exp = 1'b1;
        case (c.op)
          SS_KAT_KEYGEN: begin req.exp_ek = c.ek; req.exp_dk = c.dk; end
          SS_KAT_ENCAPS: begin req.exp_ct = c.ct; req.exp_k  = c.k;  end
          SS_KAT_DECAPS: req.exp_k  = c.k;
          default:       req.exp_ok = c.flag;
        endcase
        start_item(req);
        finish_item(req);
        n_sent++;
      end
    end
  endtask
endclass

function automatic seed_t rand32();
  seed_t r;
  for (int i = 0; i < 8; i++) r[32*i +: 32] = $urandom;
  return r;
endfunction

// Seven jobs from one random key: keygen, encaps, decaps, tampered decaps, ekcheck (pass and fail:
// the first coefficient of ek set to 4095 >= q), dkcheck. Expected values from the golden model.
class ss_mlkem_smoke_seq extends uvm_sequence #(ss_kat_item);
  `uvm_object_utils(ss_mlkem_smoke_seq)
  int unsigned n_sent;

  function new(string name = "ss_mlkem_smoke_seq");
    super.new(name);
  endfunction

  local task send(ss_kat_item it);
    start_item(it);
    finish_item(it);
    n_sent++;
  endtask

  virtual task body();
    ss_kat_item kg, en, de, dt, ek1, ek0, dkc;
    ek_t ek, ek_bad;
    dk_t dk;
    ct_t ct, ct_bad;
    k_t  k;
    kg = ss_kat_item::type_id::create("smoke_keygen");
    kg.op = SS_KAT_KEYGEN; kg.origin = "smoke keygen"; kg.d = rand32(); kg.z = rand32();
    ss_golden_mlkem768_keygen(kg.d, kg.z, ek, dk);
    en = ss_kat_item::type_id::create("smoke_encaps");
    en.op = SS_KAT_ENCAPS; en.origin = "smoke encaps"; en.ek = ek; en.m = rand32();
    ss_golden_mlkem768_encaps(en.ek, en.m, ct, k);
    de = ss_kat_item::type_id::create("smoke_decaps");
    de.op = SS_KAT_DECAPS; de.origin = "smoke decaps"; de.dk = dk; de.ct = ct;
    de.has_exp = 1'b1; de.exp_src = "encaps K"; de.exp_k = k;
    ct_bad = ct;
    ct_bad[100] = ~ct_bad[100];
    dt = ss_kat_item::type_id::create("smoke_decaps_tampered");
    dt.op = SS_KAT_DECAPS; dt.tampered = 1'b1; dt.origin = "smoke decaps, ciphertext bit 100 flipped";
    dt.dk = dk; dt.ct = ct_bad; dt.has_k_not = 1'b1; dt.k_not = k;
    ek1 = ss_kat_item::type_id::create("smoke_ekcheck_pass");
    ek1.op = SS_KAT_EKCHECK; ek1.origin = "smoke ekcheck, honest ek"; ek1.ek = ek;
    ek1.has_exp = 1'b1; ek1.exp_src = "keygen's ek"; ek1.exp_ok = 1'b1;
    ek_bad = ek;
    ek_bad[11:0] = 12'hFFF;
    ek0 = ss_kat_item::type_id::create("smoke_ekcheck_fail");
    ek0.op = SS_KAT_EKCHECK; ek0.origin = "smoke ekcheck, coefficient 0 = 4095"; ek0.ek = ek_bad;
    ek0.has_exp = 1'b1; ek0.exp_src = "a coefficient >= q"; ek0.exp_ok = 1'b0;
    dkc = ss_kat_item::type_id::create("smoke_dkcheck");
    dkc.op = SS_KAT_DKCHECK; dkc.origin = "smoke dkcheck, honest dk"; dkc.dk = dk;
    send(kg); send(en); send(de); send(dt); send(ek1); send(ek0); send(dkc);
  endtask
endclass

class ss_mlkem_raw_seq extends uvm_sequence #(ss_kat_item);
  `uvm_object_utils(ss_mlkem_raw_seq)
  bit [63:0] words[$];

  function new(string name = "ss_mlkem_raw_seq");
    super.new(name);
  endfunction

  virtual task body();
    ss_mlkem_item it = ss_mlkem_item::type_id::create("raw");
    it.raw   = 1'b1;
    it.words = words;
    start_item(it);
    finish_item(it);
  endtask
endclass

// n_keys rounds, each from one random key: ENCAPS with the same ek and different m; DECAPS with the
// same dk and an honest c against a tampered c, and an honest c against an unrelated c (design 1738,
// layer 3). The first job of each pair is the KAT job; the twin's differs only in secret inputs.
class ss_mlkem_ni_seq extends uvm_sequence #(ss_kat_item);
  `uvm_object_utils(ss_mlkem_ni_seq)
  int unsigned n_keys = 2;
  int unsigned n_sent;

  function new(string name = "ss_mlkem_ni_seq");
    super.new(name);
  endfunction

  local task pair(ss_kat_item a, ss_kat_item b, string what);
    ss_mlkem_item m = ss_mlkem_item::type_id::create(what);
    m.op = a.op; m.origin = what;
    m.ek = a.ek; m.m = a.m; m.dk = a.dk; m.ct = a.ct;
    m.twin = b;
    start_item(m);
    finish_item(m);
    n_sent++;
  endtask

  virtual task body();
    for (int unsigned i = 0; i < n_keys; i++) begin
      ss_kat_item a, b;
      ek_t ek;
      dk_t dk;
      ct_t c1, c2, c1_bad;
      k_t  k1, k2;
      seed_t d = rand32(), z = rand32(), m1 = rand32(), m2 = rand32();
      ss_golden_mlkem768_keygen(d, z, ek, dk);
      ss_golden_mlkem768_encaps(ek, m1, c1, k1);
      ss_golden_mlkem768_encaps(ek, m2, c2, k2);
      c1_bad = c1;
      c1_bad[$urandom_range(8*SS_CT_BYTES - 1)] ^= 1'b1;
      a = ss_kat_item::type_id::create("a"); a.op = SS_KAT_ENCAPS; a.ek = ek; a.m = m1;
      b = ss_kat_item::type_id::create("b"); b.op = SS_KAT_ENCAPS; b.ek = ek; b.m = m2;
      pair(a, b, $sformatf("ni key %0d: encaps, m against another m", i));
      a = ss_kat_item::type_id::create("a"); a.op = SS_KAT_DECAPS; a.dk = dk; a.ct = c1;
      b = ss_kat_item::type_id::create("b"); b.op = SS_KAT_DECAPS; b.dk = dk; b.ct = c1_bad;
      pair(a, b, $sformatf("ni key %0d: decaps, honest c against tampered c", i));
      b = ss_kat_item::type_id::create("b"); b.op = SS_KAT_DECAPS; b.dk = dk; b.ct = c2;   // another m's c
      pair(a, b, $sformatf("ni key %0d: decaps, honest c against an unrelated c", i));
    end
  endtask
endclass

// A good job's packet from golden-made inputs (the raw tests' good jobs).
function automatic void good_packet(ss_kat_op_e op, bit [31:0] tag, ref bit [63:0] w[$]);
  ss_kat_item it = ss_kat_item::type_id::create("good");
  ek_t ek;
  dk_t dk;
  ct_t ct;
  k_t  k;
  it.op = op;
  it.d  = rand32();
  it.z  = rand32();
  it.m  = rand32();
  ss_golden_mlkem768_keygen(it.d, it.z, ek, dk);
  ss_golden_mlkem768_encaps(ek, it.m, ct, k);
  it.ek = ek;
  it.dk = dk;
  it.ct = ct;
  req_packet(it, tag, w);
endfunction
