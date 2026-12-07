# frozen_string_literal: true

require "test_helper"
require "stringio"

# The Arrays per-frame code makes and keeps, on the Advance's cartridge: locals of the pass, two that trade places, one replaced and
# added to, fractions and nil beside numbers, against the interpreter's answer.
class TestKeptArraysCartridge < Minitest::Test
  def test_a_cartridge_answers_what_the_interpreter_does
    rom = VBlank.build("KEPT", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      front = [0] * 8
      back = [0] * 8
      xs = [1]
      ys = nil
      fs = [0.5]
      n = 0
      total = 0
      game_loop do
        n += 1
        8.times { |i| back[i] = (front[(i + 1) % 8] + i + n) % 9 }
        front, back = back, front
        old = xs
        xs = [n % 4, nil] if n.even?
        xs << 2 if xs.size < 5
        ys = xs if n % 3 == 1
        ys = nil if n % 7 == 5
        fs = [0.25, fs.sum] if n % 4 == 2
        fs << 1.5 if fs.size < 4
        q = []
        3.times { |i| q << (front[i] + (xs[0] || 4)) }
        best = [0, 0]
        5.times do |i|
          now = [i, (n * i) % 5]
          best = now if now[1] > best[1]
        end
        total = (total * 3) + front.sum + q.sum + q.max + best[0] + old.size + (ys ? ys.size : 9) + xs.count(nil)
        total += 1 if fs.sum > 2.0
        total += 2 if old.equal?(xs)
        total &= 0xFFFFFF
        halt if n == 40
      end
    end
    played = Reference.new.run(rom.source_program, frames: 90)
    cartridge = VBlank::Diagnostics::Verifier.new(rom, frames: 90, vars: rom.var_addresses)

    refute_equal 0, played[:total]
    assert_equal [played[:n], played[:total]], [cartridge.var(:n), cartridge.var(:total)]
  end
end
