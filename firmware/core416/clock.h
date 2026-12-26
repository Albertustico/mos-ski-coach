// When was reading number i taken, on the crystal clock of the processor? The sensor counts with an oscillator of its own, which may
// run several percent off. No board, no Arduino, tested on a computer.
#pragma once
#include <stdint.h>

namespace mos416 {

constexpr double kPeriodUs = 1e6 / 416;

// All that is known for certain: a reading was already there when the processor looked. So every look gives a latest possible time, and
// the true line lies along the earliest of them. The slope comes from the earliest look of each quarter second.
class SampleClock {
 public:
  // Counting starts again at 0. The rate that was measured stays valid, it belongs to the chip.
  void restart() { blocks_ = 0; open_ = false; line_ = false; }
  void forget() { restart(); known_ = settled_ = false; period_ = kPeriodUs; }

  bool ready() const { return known_ && line_; }
  double period() const { return period_; }
  int64_t at(int64_t i) const { return int64_t(base_ + (i - from_) * period_ + .5); }

  // Reading `i` was there at `t` us. False: readings are missing without the chip having said so, the count is worthless.
  bool seen(int64_t i, int64_t t) {
    if (!line_) { line_ = true; from_ = i; base_ = double(t); }
    const double late = double(t) - (base_ + (i - from_) * period_);
    if (late < 0) base_ += late;
    if (!open_) { open_ = true; start_ = i; best_ = {i, t}; least_ = late; }
    else if (late < least_) { best_ = {i, t}; least_ = late; }
    if (i - start_ < kBlock) return true;
    open_ = false;
    // Being late once is a busy processor. Being late in a whole quarter second is a counter that lost something.
    if (known_ && blocks_ > 1 && least_ > 1.5 * period_) return false;
    for (int j = blocks_ < kBlocks ? blocks_ : kBlocks - 1; j > 0; j--) block_[j] = block_[j - 1];
    block_[0] = best_;
    if (blocks_ < kBlocks) blocks_++;
    return blocks_ < 2 || fit();
  }

 private:
  struct Look { int64_t i, t; };
  static constexpr int kBlock = 104, kBlocks = 16;      // 4 s: short enough to follow a sensor that cools down

  bool fit() {
    double mx = 0, my = 0, sxx = 0, sxy = 0;
    for (int j = 0; j < blocks_; j++) { mx += double(block_[j].i - block_[0].i) / blocks_; my += double(block_[j].t - block_[0].t) / blocks_; }
    for (int j = 0; j < blocks_; j++) {
      const double x = double(block_[j].i - block_[0].i) - mx, y = double(block_[j].t - block_[0].t) - my;
      sxx += x * x; sxy += x * y;
    }
    // Few points give a rough slope. It only serves until there is a better one, never instead of one.
    if (blocks_ >= 8) settled_ = true;
    const double p = blocks_ >= 8 || !settled_ ? sxy / sxx : period_;
    if (!(p > .9 * kPeriodUs && p < 1.1 * kPeriodUs)) return false;     // no sensor of this kind is that far off
    double low = 1e18;
    for (int j = 0; j < blocks_; j++) {
      const double d = double(block_[j].t - block_[0].t) - double(block_[j].i - block_[0].i) * p;
      if (d < low) low = d;
    }
    period_ = p; from_ = block_[0].i; base_ = double(block_[0].t) + low; known_ = true;
    return true;
  }

  Look block_[kBlocks] = {}, best_ = {};
  int blocks_ = 0;
  bool open_ = false, line_ = false, known_ = false, settled_ = false;
  int64_t start_ = 0, from_ = 0;
  double base_ = 0, least_ = 0, period_ = kPeriodUs;
};

}  // namespace mos416
