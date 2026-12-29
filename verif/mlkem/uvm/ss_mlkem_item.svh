// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_item: an ss_kat_item plus what the engine's job format adds (plan 5.B). The KAT sequences
// send plain ss_kat_items; the monitors publish these, so the scoreboard sees the KAT fields and the
// cycle check sees the packet.
//   words          the packet as it crossed the port, word 0 the header
//   tag, status    header word 0's tag; response word 1's status, sample_cycles and job_cycles
//   raw            send `words` exactly as they are (framing errors); not a KAT job
//   twin           the lockstep twin's job (ss_mlkem_ni_test): same op and public inputs, other secrets
class ss_mlkem_item extends ss_kat_item;
  `uvm_object_utils(ss_mlkem_item)
  bit [63:0]  words[$];
  bit [31:0]  tag;
  bit [7:0]   status;
  bit [23:0]  sample_cycles;
  bit [31:0]  job_cycles;
  bit         raw;
  ss_kat_item twin;

  function new(string name = "ss_mlkem_item");
    super.new(name);
  endfunction
endclass
