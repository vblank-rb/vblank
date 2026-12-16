# frozen_string_literal: true

require "test_helper"

# A stop with a message on the Advance's cartridge, read in the emulator: the game stops on the
# pass the stop runs, the cartridge keeps the message's number, and the reader gives back the words
# (Diagnostics::AdvanceReading#went_wrong). What every run does is test/all/vblank/ir/test_stop.rb.
class TestStopCartridge < Minitest::Test
  B = VBlank::IR::Build

  MESSAGE = "game.rb:12: undefined method `step' for nil (NoMethodError)"

  private def cartridge(frames:, at:)
    require_emulator!
    program = B.program(
      B.screen(:bitmap),
      B.set(:passes, 0),
      B.loop_(
        B.add(:passes, 1),
        B.if_(B.binop(:==, B.var_ref(:passes), B.int(at)), B.stop(MESSAGE)),
        B.wait_vblank
      ),
      console: :gba
    )
    rom = VBlank::Cartridge::AdvanceBuild.cartridge_for(program, title: "STOPPED")
    VBlank::Diagnostics::Verifier.new(rom, frames: frames, vars: rom.var_addresses)
  end

  def test_the_cartridge_stops_with_the_message
    v = cartridge(frames: 8, at: 3)

    assert_equal MESSAGE, v.went_wrong
    assert_equal 3, v.var(:passes)
  end

  # A stop whose words hold the count the game reached: the cartridge keeps no number but the
  # variable, which the reader reads back into the words.
  def test_the_cartridge_reads_back_a_number_in_the_words
    require_emulator!
    words = "game.rb:30: n is #{VBlank::IR::Nodes::Stop::PLACE} (RuntimeError)"
    program = B.program(
      B.screen(:bitmap),
      B.set(:n, 0),
      B.loop_(
        B.add(:n, 1),
        B.if_(B.binop(:==, B.var_ref(:n), B.int(4)), B.stop(words, values: [B.var_ref(:n)])),
        B.wait_vblank
      ),
      console: :gba
    )
    rom = VBlank::Cartridge::AdvanceBuild.cartridge_for(program, title: "STOPPED")
    v = VBlank::Diagnostics::Verifier.new(rom, frames: 8, vars: rom.var_addresses)

    assert_equal "game.rb:30: n is 4 (RuntimeError)", v.went_wrong
  end

  def test_a_cartridge_whose_stop_never_runs_has_nothing_gone_wrong
    assert_nil cartridge(frames: 4, at: -1).went_wrong
  end
end
