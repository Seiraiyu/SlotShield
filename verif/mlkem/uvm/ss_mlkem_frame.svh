// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// The job format (ssMlkemPkg, design 1738 "Job format") as bench functions: a request is header word
// 0 then the op's inputs in FIPS 203 byte order; a response is header word 0, word 1 (status,
// sample_cycles, job_cycles), then the op's outputs. Byte j of a word is bits [8j+7:8j].

function automatic void push_bytes(ref bit [7:0] b[$], input field_t v, input int unsigned n);
  for (int unsigned i = 0; i < n; i++) b.push_back(v[8*i +: 8]);
endfunction

// The op's request payload.
function automatic void req_payload(ss_kat_item it, ref bit [7:0] b[$]);
  b.delete();
  case (it.op)
    SS_KAT_KEYGEN:  begin push_bytes(b, field_t'(it.d), 32); push_bytes(b, field_t'(it.z), 32); end
    SS_KAT_ENCAPS:  begin push_bytes(b, field_t'(it.ek), SS_EK_BYTES); push_bytes(b, field_t'(it.m), 32); end
    SS_KAT_DECAPS:  begin push_bytes(b, field_t'(it.dk), SS_DK_BYTES); push_bytes(b, field_t'(it.ct), SS_CT_BYTES); end
    SS_KAT_EKCHECK: push_bytes(b, field_t'(it.ek), SS_EK_BYTES);
    default:        push_bytes(b, field_t'(it.dk), SS_DK_BYTES);
  endcase
endfunction

function automatic bit [63:0] req_header(int unsigned op, bit [31:0] tag);
  return {tag, 8'(op), ssMlkemPkg::VERSION, ssMlkemPkg::REQ_MAGIC};
endfunction

// hdr, then b packed 8 bytes a word (the last word zero-padded).
function automatic void pack_words(bit [63:0] hdr, const ref bit [7:0] b[$], ref bit [63:0] w[$]);
  w.delete();
  w.push_back(hdr);
  for (int i = 0; i < b.size(); i += 8) begin
    bit [63:0] x = '0;
    for (int j = 0; j < 8 && i + j < b.size(); j++) x[8*j +: 8] = b[i + j];
    w.push_back(x);
  end
endfunction

// A KAT item's whole request packet.
function automatic void req_packet(ss_kat_item it, bit [31:0] tag, ref bit [63:0] w[$]);
  bit [7:0] b[$];
  req_payload(it, b);
  pack_words(req_header(it.op, tag), b, w);
endfunction

// Words in a good request or response of op (0 for an unknown op).
function automatic int unsigned req_words_of(int unsigned op);
  case (op)
    1: return ssMlkemPkg::REQ_WORDS_KEYGEN;
    2: return ssMlkemPkg::REQ_WORDS_ENCAPS;
    3: return ssMlkemPkg::REQ_WORDS_DECAPS;
    4: return ssMlkemPkg::REQ_WORDS_EKCHECK;
    5: return ssMlkemPkg::REQ_WORDS_DKCHECK;
    default: return 0;
  endcase
endfunction

function automatic int unsigned rsp_words_of(int unsigned op);
  case (op)
    1: return ssMlkemPkg::RSP_WORDS_KEYGEN;
    2: return ssMlkemPkg::RSP_WORDS_ENCAPS;
    3: return ssMlkemPkg::RSP_WORDS_DECAPS;
    4, 5: return ssMlkemPkg::RSP_WORDS_CHECK;
    default: return 0;
  endcase
endfunction

// n bytes from byte offset off of the payload that starts at word first.
function automatic field_t pull_words(const ref bit [63:0] w[$], input int unsigned first, input int unsigned off,
                                      input int unsigned n);
  field_t v = '0;
  for (int unsigned i = 0; i < n; i++) v[8*i +: 8] = w[first + (off + i) / 8][8*((off + i) % 8) +: 8];
  return v;
endfunction

// A packet back into an item: is_rsp picks the layout. A wrong length gives words, op and tag only.
function automatic ss_mlkem_item ss_mlkem_decode(const ref bit [63:0] w[$], input bit is_rsp);
  ss_mlkem_item t  = ss_mlkem_item::type_id::create(is_rsp ? "rsp" : "req");
  int unsigned  op = w[0][31:24];
  t.words = w;
  t.op    = ss_kat_op_e'(op);
  t.tag   = w[0][63:32];
  if (!is_rsp) begin
    if (w.size() != req_words_of(op)) return t;   // a framing error: words only
    case (op)
      1: begin t.d  = pull_words(w, 1, 0, 32); t.z = pull_words(w, 1, 32, 32); end
      2: begin t.ek = pull_words(w, 1, 0, SS_EK_BYTES); t.m = pull_words(w, 1, SS_EK_BYTES, 32); end
      3: begin t.dk = pull_words(w, 1, 0, SS_DK_BYTES); t.ct = pull_words(w, 1, SS_DK_BYTES, SS_CT_BYTES); end
      4: t.ek = pull_words(w, 1, 0, SS_EK_BYTES);
      default: t.dk = pull_words(w, 1, 0, SS_DK_BYTES);
    endcase
  end else begin
    if (w.size() < 2) return t;
    t.status        = w[1][7:0];
    t.sample_cycles = w[1][31:8];
    t.job_cycles    = w[1][63:32];
    t.out_ok        = (w[1][7:0] == ssMlkemPkg::ST_OK);
    if (w.size() != rsp_words_of(op)) return t;
    case (op)
      1: begin t.out_ek = pull_words(w, 2, 0, SS_EK_BYTES); t.out_dk = pull_words(w, 2, SS_EK_BYTES, SS_DK_BYTES); end
      2: begin t.out_ct = pull_words(w, 2, 0, SS_CT_BYTES); t.out_k = pull_words(w, 2, SS_CT_BYTES, SS_K_BYTES); end
      3: t.out_k = pull_words(w, 2, 0, SS_K_BYTES);
      default: ;
    endcase
  end
  return t;
endfunction
