# frozen_string_literal: true

require "test_helper"
require "stringio"

# The last picture of a game that stops is whole on the Super Nintendo, however many controllers it
# reads. Each picture is read from bsnes and compared with the interpreter's.
class TestSNESStoppedPicture < Minitest::Test
  # Two controllers, and four: three of those are on a Super Multitap beside the first.
  PLAYER_COUNTS = [2, 4].freeze

  # The tiles a pass paints: about as many, side by side, as one blank takes, so a copy that starts
  # late shows.
  PAINTED_TILES = 83

  # A game that stops copies its last picture with no pass left to run, so the copy has one blank
  # to start in, and a blank spent on reading controllers leaves that picture spoilt for good.
  PLAYER_COUNTS.each do |players|
    define_method(:"test_the_last_picture_of_a_stopped_game_of_#{players}_players_is_whole") do
      assert_last_picture_whole(stopping_game(players), players)
    end
  end

  # A game that goes wrong stops the same way. The interpreter raises there and shows nothing of the
  # pass it was in, so the picture wanted is that of the same game halting at that point.
  def test_the_last_picture_of_a_game_that_goes_wrong_is_whole
    wrong = stopping_game(4, goes_wrong: true)

    assert_raises(VBlank::IR::ProgramError) { interpreted(wrong) }
    assert_last_picture_whole(wrong, 4, as: stopping_game(4))
  end

  private def assert_last_picture_whole(game, players, as: game)
    reader = reader_of(game, players)
    reader.step(30)
    wanted = interpreted(as).screen.shown
    shown = reader.frame_gba

    assert_equal wanted.size, shown.size
    assert_equal 0, wanted.each_index.count { |at| wanted[at] != shown[at] }, "pixels that are not the game's last picture"
  end

  private def interpreted(game)
    VBlank::IR::Backends::Reference.new.run(game.program(console: :snes), frames: 20)
  end

  # The top of the screen in another colour every pass, PAINTED_TILES of its tiles, 32 a row. The
  # seventh pass is the last: it halts, or with +goes_wrong+ reads past the end of an Array.
  private def stopping_game(players, goes_wrong: false)
    rows, over = PAINTED_TILES.divmod(32)
    VBlank.game("STOPPED", consoles: %i[snes], players: players) do
      screen :bitmap
      taps = (1..players).map { |player| var(:"taps#{player}", 0) }
      marks = [0, 0, 0, 0, 0, 0, 0]
      pass = 0
      game_loop do
        pass += 1
        taps.each_index { |at| taps[at] += 1 if pressed(:a, player: at + 1) }
        %i[red blue].each_with_index do |color, turn|
          fill_rect 0, 0, 256, rows * 8, color if pass % 2 == turn
          fill_rect 0, rows * 8, over * 8, 8, color if pass % 2 == turn
        end
        if goes_wrong
          marks[pass] += 1
        else
          halt if pass > 6
        end
      end
    end
  end

  private def reader_of(game, players)
    VBlank::Diagnostics::Emulator.load_snes!
    rom = game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    # The Verifier plugs a Super Multitap in only for a cartridge that answers multitap?, as one
    # opened from a file does. A built one has no such method.
    rom.define_singleton_method(:multitap?) { true } if players > 2
    VBlank::Diagnostics::Verifier.new(rom, frames: 1, count_passes: true)
  end
end
