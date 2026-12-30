# frozen_string_literal: true

require "test_helper"
require "stringio"

# What writing to the memory card costs a PlayStation game, read from where Beetle PSX says the time
# went. A card takes a frame of 128 bytes as a conversation of 138 bytes, and each byte it answers
# is an interrupt (psx-spx, "Memory Card Protocol"), so the game is held for the interrupts and no
# longer: it never waits on the card. One frame of the card is sent each frame of the console at
# most, so this is the most a save costs, however much is waiting.
class TestPS1CardCost < Minitest::Test
  CARD_ROUTINES = /\Art_(card_|serial_|interrupt)/

  # A game that changes 800 bytes of its save every eighth pass, so the card always has frames to
  # take; and the same game saving nothing, which pays for its interrupts alone.
  def card_game(saving:)
    proc do
      screen :bitmap
      gold = 0
      stage = list :stage, capacity: 200, width: :word
      file = save_data(:file) { keep gold, stage }
      200.times { stage.push 7 }
      passes = 0
      game_loop do
        passes += 1
        if passes % 8 == 0
          gold += 1
          file[0].save if saving
        end
      end
    end
  end

  def card_share(saving:)
    rom = VBlank.build("CARD GAME", console: :ps1, out: StringIO.new, err: StringIO.new, profile: false, &card_game(saving: saving))
    result = rom.profile(out: StringIO.new, frames: 300)
    assert_equal({ 1 => 300 }, result.passes_by_frames)
    result.runtime.select { |spent| spent.routine.to_s.match?(CARD_ROUTINES) }.sum(&:share)
  end

  def test_writing_the_card_takes_under_three_hundredths_of_a_frame
    cost = card_share(saving: true) - card_share(saving: false)

    assert_operator cost, :>, 0.005, "the card was not being written: #{cost.round(4)}"
    assert_operator cost, :<, 0.03, "writing the card took #{cost.round(4)} of each frame"
  end
end
