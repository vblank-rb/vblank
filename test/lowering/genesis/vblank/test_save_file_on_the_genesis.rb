# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A playthrough given a save file of a Genesis game. The console keeps its save on every other byte
# of the addresses it is at, and so does the file its emulator keeps. A file that `write_sav` wrote
# is the save memory alone, a byte after the other, and both start a playthrough in the same save.
class TestSaveFileOnTheGenesis < Minitest::Test
  GAME = VBlank.game("PLAYSAVEMD", consoles: %i[genesis]) do
    best = save_var :best, 0

    game_loop do
      best += 10 if pressed(:up)
      clear_screen :black
    end
  end

  def test_a_save_written_to_a_file_starts_a_playthrough_in_it
    rom = GAME.build_rom(profile: false, out: nil, err: nil)
    saving = VBlank.playthrough("score") do
      wait frames: 10
      press :up
      wait frames: 10
    end
    looking = VBlank.playthrough("look") { wait frames: 10 }
    saved = saving.play(rom).save

    Dir.mktmpdir do |folder|
      path = saved.write_sav(File.join(folder, "score.sav"))

      assert_equal 10, looking.play(rom, save: path).game.var(:best)
    end
  end
end
