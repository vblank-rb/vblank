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

  def test_a_cartridge_whose_stop_never_runs_has_nothing_gone_wrong
    assert_nil cartridge(frames: 4, at: -1).went_wrong
  end
end
