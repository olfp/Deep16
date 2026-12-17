// flash_boot_tb.cpp - run the full config-flash loader and check the copies.
#include <cstdio>
#include <cstdint>
#include "Vflash_boot_tb.h"
#include "verilated.h"

namespace {
Vflash_boot_tb* top;
int fails = 0;

void tick() {
  top->clk = 0; top->eval();
  top->clk = 1; top->eval();
}

void expect(const char* what, uint16_t got, uint16_t want) {
  if (got != want) {
    std::printf("FAIL %-34s got 0x%04x, want 0x%04x\n", what, got, want);
    fails++;
  } else {
    std::printf("ok   %-34s = 0x%04x\n", what, got);
  }
}
}  // namespace

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  top = new Vflash_boot_tb;
  top->clk = 0; top->rst = 1; top->start = 0;
  for (int i = 0; i < 8; i++) tick();
  top->rst = 0;
  tick();

  top->start = 1; tick(); top->start = 0;
  int cycles = 0;
  while (!top->done && !top->err && cycles < 30000000) { tick(); cycles++; }
  expect("loader finished without error", top->err, 0);
  expect("loader done", top->done, 1);
  expect("entry word 0x0100", top->entry_exp, top->exp_0100);
  expect("flat word 0x0000", top->got_0000, top->exp_0000);
  expect("flat word 0x0100", top->got_0100, top->exp_0100);
  expect("flat word 0x3000", top->got_3000, top->exp_3000);
  expect("DS copy of 0x3000", top->got_ds3000, top->exp_ds3000);
  expect("BIOS chapter entry 0x30000", top->got_bios_entry, top->exp_bios_entry);
  expect("BIOS text_attr 0x30030", top->got_bios_attr, top->exp_bios_attr);
  expect("BIOS chapter tail", top->got_bios_tail, top->exp_bios_tail);
  expect("system chapter base 0x31000", top->got_sys_base, top->exp_sys_base);
  expect("BDOS chapter entry 0x40000", top->got_bdos_entry, top->exp_bdos_entry);
  expect("BDOS core tail 0x400B5", top->got_bdos_tail, top->exp_bdos_tail);
  std::printf("cycles: %d\n", cycles);

  delete top;
  std::printf("%s\n", fails ? "FAIL" : "PASS");
  return fails ? 1 : 0;
}
