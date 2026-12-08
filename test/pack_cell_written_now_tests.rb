# frozen_string_literal: true

require "tmpdir"
require "all/vblank/dsl/test_pack_background_set_cell"
require "all/vblank/builder/test_pack_background_areas"

# A cell of a background from the data pack written `now: true` shows what it shows written without
# it, once the frame it was written on is drawn: by a told number and by a place in a slot of told
# cells, each written in the game and worked out as it runs, and blanked again. When it shows is
# the Color cartridge's (test/lowering/gbc/vblank/ir/backends/gbc/test_gbc_pack_cell_shown_now.rb).
# Played by each console that writes a cell while it draws (test/console/gba/ and gbc/); the Super
# Nintendo and the Genesis refuse it (TestPackBackgroundSetCell).
module PackCellWrittenNowTests
  include PackBackgroundSetCellGames

  def test_told_cells_written_now_show_as_written_for_the_gap
    Dir.mktmpdir do |folder|
      [3, 8].each do |frames|
        assert_equal game_player.run(map_cells_text_game(folder, :gbc, blank_at: 4).first, frames: frames).screen.to_a,
                     game_player.run(map_cells_text_game(folder, :gbc, blank_at: 4, now: true).first, frames: frames).screen.to_a,
                     "after #{frames} frames"
      end
    end
  end

  def test_places_in_a_slot_written_now_show_as_written_for_the_gap
    Dir.mktmpdir do |folder|
      [3, 8].each do |frames|
        assert_equal game_player.run(slot_told_text_game(folder, :gbc, blank_at: 4).first, frames: frames).screen.to_a,
                     game_player.run(slot_told_text_game(folder, :gbc, blank_at: 4, now: true).first, frames: frames).screen.to_a,
                     "after #{frames} frames"
      end
    end
  end
end

# A cell written by area with a `now:` the game works out as it plays shows as written without it. The Advance and the Color write
# a cell while they draw, so only they play it (test/console/gba/ and gbc/); the Super Nintendo and the Genesis refuse `now:`.
module PackAreaCellWrittenNowTests
  include PackBackgroundAreaGames

  def test_a_cell_written_by_area_with_a_played_now_shows_as_written
    Dir.mktmpdir do |folder|
      from = areas_original(folder)

      assert_equal screen_at(one_area_game(from, by_area: true), 4), screen_at(one_area_game(from, by_area: true, played_now: true), 4)
    end
  end
end
