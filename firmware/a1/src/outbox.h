// Packets that wait for the radio. After a silent link the newest matter: what has become too old is dropped here and not sent late.
// The app sees the hole in the numbers. No board, tested on a computer.
#pragma once
#include "../../core416/from_2.3/gatt.h"

namespace a1 {

class Outbox {
 public:
  static constexpr int kSize = 8;
  static constexpr int kInRadio = 1;                     // Handed on and not yet taken by the radio, which holds 3 more. They cannot be taken back.
  static constexpr int64_t kMaxAgeUs = 200000;           // the app coaches on data up to 0.3 s old, the rest is for the way
  uint32_t dropped = 0;

  void clear() { count_ = inRadio_ = 0; }
  void push(const ImuPacket& p, int64_t now) {
    if (count_ == kSize) pop();
    row_[(first_ + count_++) % kSize] = {p, now};
  }
  // The next one to hand on, null: nothing, or enough is on its way.
  const ImuPacket* next(int64_t now) {
    while (count_ && now - row_[first_].at > kMaxAgeUs) pop();
    return count_ && inRadio_ < kInRadio ? &row_[first_].p : nullptr;
  }
  void handed() { first_ = (first_ + 1) % kSize; count_--; inRadio_++; }
  void sent() { if (inRadio_) inRadio_--; }

 private:
  struct Row { ImuPacket p; int64_t at; };
  void pop() { first_ = (first_ + 1) % kSize; count_--; dropped++; }
  Row row_[kSize] = {};
  int first_ = 0, count_ = 0, inRadio_ = 0;
};

}  // namespace a1
