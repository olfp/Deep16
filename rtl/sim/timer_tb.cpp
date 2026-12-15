// timer_tb.cpp - count milliseconds, reserved registers, and stop/start.
#include <cstdio>
#include <cstdint>
#include "Vtimer_tb.h"
#include "verilated.h"

namespace {
Vtimer_tb* top;
int fails = 0;

void tick() {
  top->clk = 0; top->eval();
  top->clk = 1; top->eval();
}

void idle(int n) { for (int i = 0; i < n; i++) tick(); }

int count_ticks(int n) {
  int count = 0;
  for (int i = 0; i < n; i++) {
    tick();
    if (top->tick) count++;
  }
  return count;
}

void write_reg(uint8_t addr, uint16_t value) {
  top->addr = addr; top->wdata = value; top->we = 1; tick();
  top->we = 0; tick();
}

uint16_t read_reg(uint8_t addr) {
  top->addr = addr; top->we = 0; top->eval();
  return (uint16_t)top->rdata;
}

void expect(const char* what, uint16_t got, uint16_t want) {
  if (got != want) {
    std::printf("FAIL %-30s got 0x%04x, want 0x%04x\n", what, got, want);
    fails++;
  }
}

void expect_range(const char* what, uint16_t got, uint16_t lo, uint16_t hi) {
  if (got < lo || got > hi) {
    std::printf("FAIL %-30s got %u, want %u..%u\n", what, got, lo, hi);
    fails++;
  }
}
}  // namespace

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  top = new Vtimer_tb;
  top->clk = 0; top->rst = 1; top->we = 0; top->addr = 0; top->wdata = 0;
  idle(8);
  top->rst = 0;
  idle(4);

  // Reset state: running, reserved status bit clear.
  expect("CTRL enable after reset", read_reg(0x0) & 1, 1);
  expect("STATUS match bit after reset", read_reg(0xA) & 1, 0);
  expect("VALUE_LO after reset", read_reg(0x2), 0);
  expect("VALUE_HI after reset", read_reg(0x4), 0);

  // One millisecond at the 6.75 MHz board clock is DIV = 6750.
  idle(6770);
  expect_range("after 1 ms", read_reg(0x2), 1, 2);

  // The former compare/match hardware is gone: writes are ignored, reads are 0,
  // and the reserved STATUS match bit never asserts.
  write_reg(0x6, 3);
  write_reg(0x8, 0);
  expect("CMP_LO reads zero", read_reg(0x6), 0);
  expect("CMP_HI reads zero", read_reg(0x8), 0);
  idle(13500);
  expect_range("VALUE near 3 ms", read_reg(0x2), 3, 4);
  expect("STATUS match bit stays clear", read_reg(0xA) & 1, 0);

  // CTRL.b1 (legacy clear-match) is ignored; b2 IRQ enable still reads back,
  // and STATUS keeps running/IRQ enable in b1/b2 with b0 clear.
  write_reg(0x0, 0x0007);       // enable + legacy clear match + IRQ enable
  expect("CTRL enable+irq, b1 clear", read_reg(0x0) & 7, 5);
  expect("STATUS run+irq, b0 clear", read_reg(0xA) & 7, 6);

  // Stop: the value must not change, and the 15 kHz tick stops too.
  write_reg(0x0, 0x0000);
  uint16_t stopped = read_reg(0x2);
  expect("tick silent while stopped", count_ticks(5000), 0);
  expect("value held while stopped", read_reg(0x2), stopped);
  expect("STATUS running low", (read_reg(0xA) >> 1) & 1, 0);

  // Start again: it must advance and tick at 6.75 MHz / 450 = 15 kHz.
  write_reg(0x0, 0x0001);
  idle(6770);
  expect_range("value advances after start", read_reg(0x2), (uint16_t)(stopped + 1), (uint16_t)(stopped + 3));
  expect_range("15 kHz tick count in 1 ms", count_ticks(6750), 14, 15);

  delete top;
  std::printf("%s\n", fails ? "FAIL" : "PASS");
  return fails ? 1 : 0;
}
