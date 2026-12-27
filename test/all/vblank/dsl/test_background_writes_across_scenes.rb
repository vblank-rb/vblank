# frozen_string_literal: true

require "test_helper"
require "scene_write_games"

# A background of one scene written while another scene is up. The write is to that background
# alone: nothing of the screen up changes, and its scene, come back to, puts it up as declared
# (Reference#take_over). A console keeps one layer, and one stretch of video memory, for the
# backgrounds of several scenes, so a write must not reach them while they hold another's. A write
# made while its scene is up shows.
#
# Unless a case says otherwise, scene one is up from the first pass, two from pass 4, one from pass
# 8 and two from pass 12, and the frames looked at are inside each stretch. A scene's background is
# written only once its scene has run: before that, the name it is kept in is still nil, as in any
# Ruby.

# A room whose background game code can write by the room's name, before the room has run.
class RoomWithMapsAcrossScenes < VBlank::Scene
  attr_reader :ground

  def initialize(maps)
    @ground = background(:held_ground, tiles: :ground, map: maps)
  end

  def update = nil
end

class TestBackgroundWritesAcrossScenes < Minitest::Test
  include SceneWriteGames

  # The frames round the passes that change the scene, 4 and 8.
  CHANGE_FRAMES = [3, 4, 5, 7, 8, 9, 10].freeze

  # The frames round pass 6, where the games that change scene once do.
  TAKEOVER_FRAMES = [5, 6, 7, 9].freeze

  # Cells and a scroll of each scene's background while the other scene is up, +one+ and +two+
  # their maps.
  private def cells_of_each_written(one, two)
    test = self
    program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      second = nil
      scene(:one) { first = background :one_ground, tiles: :ground, map: one }
      scene(:two) { second = background :two_ground, tiles: :ground, map: two }
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        mode = 1 if pass == 12
        if pass == 5
          first.set_tile 4, 4, "w"
          first.set_tile 8, 4, "r"
          first.scroll_to 6, 6
        end
        if pass == 9
          second.set_tile 2, 2, "w"
          second.set_tile 6, 2, "w"
          second.scroll_to 3, 5
        end
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  def test_cells_of_a_scene_down_leave_the_screen_up_as_it_is
    assert_agrees(cells_of_each_written(stripes(%w[g r]), stripes(%w[b g])), "XSCN")
  end

  def test_cells_of_a_big_map_down_leave_an_ordinary_one_as_it_is
    big = stripes(%w[g r], columns: BIG_COLUMNS, rows: BIG_ROWS)
    assert_agrees(cells_of_each_written(big, stripes(%w[b g])), "XSBG")
  end

  def test_cells_of_an_ordinary_map_down_leave_a_big_one_as_it_is
    big = stripes(%w[b g], columns: BIG_COLUMNS, rows: BIG_ROWS)
    assert_agrees(cells_of_each_written(stripes(%w[g r]), big), "XSOB")
  end

  def test_blocks_of_cells_of_a_scene_down_leave_the_screen_up_as_it_is
    test = self
    one = stripes(%w[g r])
    two = stripes(%w[b g])
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      second = nil
      scene(:one) { first = background :one_ground, tiles: :ground, map: one }
      scene(:two) { second = background :two_ground, tiles: :ground, map: two }
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        mode = 1 if pass == 12
        first.fill_tiles 8, 4, 3, 2, "r" if pass == 5
        second.fill_tiles 6, 2, 3, 2, "w" if pass == 9
        first.restore_cells 8, 4, 3, 2 if pass == 13
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
    assert_agrees(prog, "XSBL")
  end

  # A map handed to the background of a scene down, and a cell of it, wait with the scene. +one+ and
  # +two+ are each two maps.
  private def maps_of_each_handed(one, two)
    test = self
    program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      second = nil
      scene(:one) { first = background :one_ground, tiles: :ground, map: one }
      scene(:two) { second = background :two_ground, tiles: :ground, map: two }
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        mode = 1 if pass == 12
        if pass == 5
          first.show_map :b
          first.set_tile 3, 3, "g"
        end
        second.show_map :d if pass == 9
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  def test_a_map_handed_to_a_scene_down_waits_for_it
    one = { a: stripes(%w[g r]), b: stripes(%w[r w]) }
    two = { c: stripes(%w[b g]), d: stripes(%w[w b]) }
    assert_agrees(maps_of_each_handed(one, two), "XSMP")
  end

  def test_a_map_of_another_size_handed_to_a_scene_down_waits_for_it
    one = { a: stripes(%w[g r]), b: stripes(%w[r w], columns: BIG_COLUMNS, rows: BIG_ROWS) }
    two = { c: stripes(%w[b g], columns: BIG_COLUMNS, rows: BIG_ROWS), d: stripes(%w[w b], columns: 10, rows: 8) }
    assert_agrees(maps_of_each_handed(one, two), "XSSZ")
  end

  # A routine both scenes call writes the background of the first: only while its own scene is up
  # does anything change.
  def test_a_routine_both_scenes_call_writes_its_own_scene_alone
    test = self
    ground = stripes(%w[g r])
    sky = stripes(%w[b g])
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      scene(:one) do
        first = background :one_ground, tiles: :ground, map: ground
        call :mark
      end
      func(:mark) do
        first.set_tile 4, pass % 8, "w"
        first.set_tile 9, pass % 8, "w" if pass == 6
      end
      scene(:two) do
        background :two_ground, tiles: :ground, map: sky
        call :mark
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        mode = 1 if pass == 12
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
    assert_agrees(prog, "XSFN")
  end

  # A status bar of a scene down: its cells and its row wait, and the bar up stays as it is.
  def test_a_status_bar_of_a_scene_down_waits_for_it
    test = self
    bars = [stripes(%w[g r], rows: 4), stripes(%w[b w], rows: 4)]
    fields = [stripes(%w[r b]), stripes(%w[g w])]
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      second = nil
      scene(:one) do
        background :one_field, tiles: :ground, map: fields[0]
        first = status_bar :one_bar, tiles: :ground, map: bars[0], top: 128
      end
      scene(:two) do
        background :two_field, tiles: :ground, map: fields[1]
        second = status_bar :two_bar, tiles: :ground, map: bars[1], top: 112
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        mode = 1 if pass == 12
        second.set_tile 1, 0, "r" if pass == 9
        if pass == 5
          first.set_tile 2, 1, "w"
          first.move_to 96
        end
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
    assert_agrees(prog, "XSBR")
  end

  # Scene one has a background of two maps, and scene two is a menu with none. The other map is
  # asked for while the menu is up, by the game loop or by the menu's own code.
  private def map_handed_over_while_a_menu_is_up(columns, rows, from_the_menu:)
    test = self
    maps = two_maps(columns, rows)
    from_the_loop = !from_the_menu
    program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      scene(:one) { first = background :one_ground, tiles: :ground, map: maps }
      scene(:two) { first.show_map :b if from_the_menu && pass == 5 }
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        mode = 1 if pass == 12
        first.show_map :b if from_the_loop && pass == 5
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  def test_a_map_handed_over_stays_off_a_menu_with_no_background
    assert_agrees(map_handed_over_while_a_menu_is_up(32, 30, from_the_menu: false), "XSMN")
    assert_agrees(map_handed_over_while_a_menu_is_up(BIG_COLUMNS, BIG_ROWS, from_the_menu: false), "XSMNB")
  end

  def test_a_scene_that_shows_another_scenes_map_from_its_own_code_keeps_its_picture
    assert_agrees(map_handed_over_while_a_menu_is_up(32, 30, from_the_menu: true), "XSMC")
    assert_agrees(map_handed_over_while_a_menu_is_up(BIG_COLUMNS, BIG_ROWS, from_the_menu: true), "XSMCB")
  end

  # The room is named from the first pass and first run on pass 4.
  private def written_before_its_scene_has_run(columns, rows)
    test = self
    maps = two_maps(columns, rows)
    program do
      screen :tiled
      test.tileset(self)
      room = scene RoomWithMapsAcrossScenes, maps
      pass = 0
      game_loop do
        pass += 1
        if pass == 1
          room.ground.show_map :b
          room.ground.set_tile 3, 3, "w"
          room.ground.scroll_to 5, 5
        end
        room.update if pass >= 4
      end
    end
  end

  def test_a_write_before_any_scene_has_run_shows_nothing
    assert_agrees(written_before_its_scene_has_run(32, 30), "XSEA")
    assert_agrees(written_before_its_scene_has_run(BIG_COLUMNS, BIG_ROWS), "XSEAB")
  end

  # Both scenes' backgrounds written on the passes the scene changes, 4 and 8, before the change and
  # after it: what is written for the scene up shows until it goes, and what is written for the
  # other never shows. Scene two is up on pass 2 as well, so both have run by then. With +held+,
  # each write waits for the gap between frames.
  private def written_on_the_passes_the_scene_changes(held: false)
    test = self
    one = stripes(%w[g r])
    two = stripes(%w[b g])
    program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      second = nil
      scene(:one) { first = background :one_ground, tiles: :ground, map: one, held: held }
      scene(:two) { second = background :two_ground, tiles: :ground, map: two, held: held }
      game_loop do
        pass += 1
        mode = 1 if pass == 2
        mode = 0 if pass == 3
        if pass == 4 || pass == 8
          first.set_tile 2, 2, "w"
          second.set_tile 4, 4, "w"
          first.fill_tiles 10, 2, 2, 2, "b"
          second.fill_tiles 12, 4, 2, 2, "r"
        end
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        case mode
        when 0 then call :one
        when 1 then call :two
        end
        if pass == 4 || pass == 8
          first.set_tile 6, 6, "w"
          second.set_tile 8, 8, "w"
          first.fill_tiles 14, 6, 2, 2, "b"
          second.fill_tiles 16, 8, 2, 2, "r"
        end
      end
    end
  end

  def test_cells_written_on_the_pass_the_scene_changes_go_to_the_scene_up_alone
    assert_agrees(written_on_the_passes_the_scene_changes, "XSPC", frames: CHANGE_FRAMES)
  end

  def test_held_cells_written_on_the_pass_the_scene_changes_go_to_the_scene_up_alone
    assert_agrees(written_on_the_passes_the_scene_changes(held: true), "XSPH", frames: CHANGE_FRAMES)
  end

  # A cell set for the scene up on the pass the next scene takes over, before it does: the cell goes
  # with its scene, and the next scene's background is as declared.
  private def cell_set_as_the_next_scene_takes_over(one, two, names: %i[one_ground two_ground], block: false)
    test = self
    one_name, two_name = names
    program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      scene(:one) { first = background one_name, tiles: :ground, map: one }
      scene(:two) { background two_name, tiles: :ground, map: two }
      game_loop do
        pass += 1
        if pass == 6
          if block
            first.fill_tiles 6, 4, 2, 2, "w"
          else
            first.set_tile 6, 4, "w"
          end
          mode = 1
        end
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  def test_a_cell_set_as_the_next_scene_takes_over_goes_with_its_scene
    one = stripes(%w[g r])
    two = stripes(%w[b g])
    big_one = stripes(%w[g r], columns: BIG_COLUMNS, rows: BIG_ROWS)
    big_two = stripes(%w[b g], columns: BIG_COLUMNS, rows: BIG_ROWS)
    { "XSTO" => [one, two], "XSTOB" => [one, big_two], "XSTBO" => [big_one, two],
      "XSTBB" => [big_one, big_two] }.each do |name, maps|
      assert_agrees(cell_set_as_the_next_scene_takes_over(*maps), name, frames: TAKEOVER_FRAMES)
    end
  end

  def test_a_cell_set_as_a_background_of_the_same_name_takes_over_goes_with_its_scene
    one = stripes(%w[g r])
    two = stripes(%w[b g])
    { "XSTN" => false, "XSTNB" => true }.each do |name, block|
      prog = cell_set_as_the_next_scene_takes_over(one, two, names: %i[ground ground], block: block)
      assert_agrees(prog, name, frames: TAKEOVER_FRAMES)
    end
  end

  # A status bar of each scene, a cell of the first set on the pass the second takes over.
  private def bar_cell_set_as_the_next_scene_takes_over(one, two, names: %i[one_bar two_bar])
    test = self
    fields = [stripes(%w[r b]), stripes(%w[g b])]
    one_name, two_name = names
    program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      scene(:one) do
        background :one_field, tiles: :ground, map: fields[0]
        first = status_bar one_name, tiles: :ground, map: one, top: 128
      end
      scene(:two) do
        background :two_field, tiles: :ground, map: fields[1]
        status_bar two_name, tiles: :ground, map: two, top: 128
      end
      game_loop do
        pass += 1
        if pass == 6
          first.set_tile 6, 1, "w"
          mode = 1
        end
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  def test_a_bar_cell_set_as_the_next_scene_takes_over_goes_with_its_bar
    one = stripes(%w[g r], rows: 4)
    two = stripes(%w[r g], rows: 4)
    assert_agrees(bar_cell_set_as_the_next_scene_takes_over(one, two), "XSTS", frames: TAKEOVER_FRAMES)
    assert_agrees(bar_cell_set_as_the_next_scene_takes_over(one, one), "XSTSO", frames: TAKEOVER_FRAMES)
    assert_agrees(bar_cell_set_as_the_next_scene_takes_over(one, two, names: %i[bar bar]), "XSTSN", frames: TAKEOVER_FRAMES)
  end

  # Scene two has no bar, and one pass goes to it and back, so scene one's bar goes up again with
  # the cell still waiting for the blank.
  def test_a_bar_that_goes_up_again_in_the_same_pass_is_as_declared
    test = self
    bar = stripes(%w[g r], rows: 4)
    fields = [stripes(%w[r b]), stripes(%w[g b])]
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      scene(:one) do
        background :one_field, tiles: :ground, map: fields[0]
        first = status_bar :one_bar, tiles: :ground, map: bar, top: 112
      end
      scene(:two) { background :two_field, tiles: :ground, map: fields[1] }
      game_loop do
        pass += 1
        if pass == 6
          first.set_tile 6, 1, "w"
          mode = 1
        end
        case mode
        when 0 then call :one
        when 1 then call :two
        end
        mode = 0 if pass == 6
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
    assert_agrees(prog, "XSTW", frames: TAKEOVER_FRAMES)
  end

  # Cells set in a loop after their scene has handed over to another, where the loop changes a
  # column and a row from its turn number.
  def test_a_loop_of_cells_after_a_scene_hands_over_shows_nothing
    test = self
    one = stripes(%w[g r])
    two = stripes(%w[b g])
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      scene(:one) do
        first = background :one_ground, tiles: :ground, map: one
        mode = 1 if pass == 4
        case mode
        when 1 then call :two
        end
        480.times { |i| first.set_tile i % 16, i / 16, "w" } if mode == 1
      end
      scene(:two) { background :two_ground, tiles: :ground, map: two }
      game_loop do
        pass += 1
        mode = 0 if pass == 8
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
    assert_agrees(prog, "XSLO", frames: [3, 4, 5, 6, 10])
  end

  # What a timer does when it ticks can run in any scene, and so can a routine it reaches through
  # another: only the timer reaches the one that writes.
  def test_cells_written_from_a_timer_wait_for_their_scene
    test = self
    one = stripes(%w[g r])
    two = stripes(%w[b g])
    prog = program do
      screen :tiled
      test.tileset(self)
      room = scene RoomWithMapsAcrossScenes, { a: one }
      mode = 0
      pass = 0
      scene(:two) { background :two_ground, tiles: :ground, map: two }
      func(:mark) { room.ground.set_tile 3, 3, "w" }
      func(:deep) { call :mark }
      timer(:beat, per_second: 60).on_tick { call :deep }
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        room.update if mode == 0
        case mode
        when 1 then call :two
        end
      end
    end
    assert_agrees(prog, "XSTI", frames: [3, 6, 10])
  end

  # Scene one sets a cell of its own and picks scene two, which takes over later in the same pass.
  def test_a_scene_that_sets_a_cell_and_then_loses_the_screen_in_the_same_pass_keeps_it
    test = self
    one = stripes(%w[g r])
    two = stripes(%w[b g])
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      scene(:one) do
        first = background :one_ground, tiles: :ground, map: one
        if pass == 6
          first.set_tile 6, 4, "w"
          mode = 1
        end
      end
      scene(:two) { background :two_ground, tiles: :ground, map: two }
      game_loop do
        pass += 1
        case mode
        when 0 then call :one
        when 1 then call :two
        end
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
    assert_agrees(prog, "XSTK", frames: TAKEOVER_FRAMES)
  end

  # Scene one sets a cell of its own and picks scene two, with one `case` to pick them, and the
  # `case` runs again before the screen's next blank: in a loop inside the game's, or after a
  # pass that ends with no wait. +form+ is which, and +names+ are the two backgrounds'.
  private def scene_picked_again_before_the_blank(form, names: %i[ground ground])
    test = self
    one = stripes(%w[g r])
    two = stripes(%w[b g])
    paced_by_hand = %i[skipped_wait every_other_wait].include?(form)
    program(frame_sync: paced_by_hand ? :manual : :auto) do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      turns = 1
      turn = 0
      first = nil
      scene(:one) do
        first = background names[0], tiles: :ground, map: one
        if pass == 6
          first.set_tile 6, 4, "w"
          mode = 1
        end
      end
      scene(:two) { background names[1], tiles: :ground, map: two }
      game_loop do
        pass += 1
        turns = 1
        turns = 2 if pass == 6
        if form == :times
          turns.times do
            case mode
            when 0 then call :one
            when 1 then call :two
            end
          end
        elsif form == :while
          turn = 0
          while turn < turns
            case mode
            when 0 then call :one
            when 1 then call :two
            end
            turn += 1
          end
        else
          case mode
          when 0 then call :one
          when 1 then call :two
          end
          if form == :skipped_wait
            wait_vblank if pass != 6
          else
            wait_vblank if pass % 2 == 1
          end
        end
      end
    end
  end

  def test_a_cell_set_before_a_times_loop_picks_again_goes_with_its_scene
    prog = scene_picked_again_before_the_blank(:times, names: %i[one_ground two_ground])
    assert_agrees(prog, "XSAT", frames: TAKEOVER_FRAMES)
  end

  def test_a_cell_set_before_a_while_loop_picks_again_goes_with_its_scene
    assert_agrees(scene_picked_again_before_the_blank(:while), "XSAW", frames: TAKEOVER_FRAMES)
  end

  def test_a_cell_set_on_a_pass_that_skips_its_wait_goes_with_its_scene
    assert_agrees(scene_picked_again_before_the_blank(:skipped_wait), "XSAS", frames: TAKEOVER_FRAMES)
  end

  # Waits after every odd pass, so pass 6 runs into pass 7 with no blank between.
  def test_a_cell_set_in_a_game_that_waits_every_other_pass_goes_with_its_scene
    assert_agrees(scene_picked_again_before_the_blank(:every_other_wait), "XSAE", frames: [2, 3, 4, 5, 8])
  end

  # A map handed to each scene's background on the passes the scene changes, before the change and
  # after it, and cells of the maps handed over. Scene two is up on pass 2 as well.
  private def maps_handed_on_the_passes_the_scene_changes
    test = self
    one = { a: stripes(%w[g r]), b: stripes(%w[r w]) }
    two = { c: stripes(%w[b g]), d: stripes(%w[w b]) }
    program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      second = nil
      scene(:one) { first = background :one_ground, tiles: :ground, map: one }
      scene(:two) { second = background :two_ground, tiles: :ground, map: two }
      game_loop do
        pass += 1
        mode = 1 if pass == 2
        mode = 0 if pass == 3
        if pass == 4
          first.show_map :b
          second.show_map :d
          first.set_tile 3, 3, "b"
        end
        second.set_tile 5, 5, "b" if pass == 8
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        case mode
        when 0 then call :one
        when 1 then call :two
        end
        if pass == 8
          first.show_map :b
          second.show_map :d
          first.set_tile 2, 2, "b"
          second.set_tile 4, 4, "b"
        end
      end
    end
  end

  def test_maps_handed_over_on_the_pass_the_scene_changes_go_to_the_scene_up_alone
    assert_agrees(maps_handed_on_the_passes_the_scene_changes, "XSPM", frames: CHANGE_FRAMES)
  end

  # Cells of each scene's status bar set on the passes the scene changes, before the change and
  # after it.
  def test_bar_cells_written_on_the_pass_the_scene_changes_go_to_the_bar_up_alone
    test = self
    bars = [stripes(%w[g r], rows: 4), stripes(%w[b w], rows: 4)]
    fields = [stripes(%w[r b]), stripes(%w[g w])]
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      second = nil
      scene(:one) do
        background :one_field, tiles: :ground, map: fields[0]
        first = status_bar :one_bar, tiles: :ground, map: bars[0], top: 128
      end
      scene(:two) do
        background :two_field, tiles: :ground, map: fields[1]
        second = status_bar :two_bar, tiles: :ground, map: bars[1], top: 128
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 2
        mode = 0 if pass == 3
        if pass == 4 || pass == 8
          first.set_tile 2, 1, "w"
          second.set_tile 4, 1, "r"
        end
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        case mode
        when 0 then call :one
        when 1 then call :two
        end
        if pass == 4 || pass == 8
          first.set_tile 6, 2, "w"
          second.set_tile 8, 2, "r"
        end
      end
    end
    assert_agrees(prog, "XSPB", frames: CHANGE_FRAMES)
  end

  # Scene one picks scene two itself, from inside its own code, and goes on writing its background
  # and two's: one's is down by then.
  def test_a_write_after_a_scene_hands_over_to_another_goes_to_the_scene_up
    test = self
    one = { a: stripes(%w[g r]), b: stripes(%w[r w]) }
    two = stripes(%w[b g])
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      second = nil
      scene(:one) do
        first = background :one_ground, tiles: :ground, map: one
        first.set_tile 2, 2, "w" if pass == 2
        mode = 1 if pass == 4
        case mode
        when 1 then call :two
        end
        if mode == 1
          first.set_tile 4, 4, "w"
          second.set_tile 6, 6, "w"
          first.show_map :b
        end
      end
      scene(:two) { second = background :two_ground, tiles: :ground, map: two }
      game_loop do
        pass += 1
        mode = 0 if pass == 7
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
    assert_agrees(prog, "XSNS", frames: [3, 4, 5, 7, 8])
  end

  # Three scenes on one layer, each writing the other two's backgrounds as it runs.
  def test_three_scenes_write_only_their_own_background
    test = self
    maps = [stripes(%w[g r]), stripes(%w[b g]), stripes(%w[r b])]
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      second = nil
      third = nil
      scene(:one) { first = background :one_ground, tiles: :ground, map: maps[0] }
      scene(:two) { second = background :two_ground, tiles: :ground, map: maps[1] }
      scene(:three) { third = background :three_ground, tiles: :ground, map: maps[2] }
      game_loop do
        pass += 1
        mode = 1 if pass == 3
        mode = 2 if pass == 5
        mode = 0 if pass == 7
        mode = 2 if pass == 9
        if pass == 6 || pass == 10
          first.set_tile 2, 2, "w"
          second.set_tile 4, 4, "w"
          third.set_tile 6, 6, "w"
        end
        case mode
        when 0 then call :one
        when 1 then call :two
        when 2 then call :three
        end
      end
    end
    assert_agrees(prog, "XSTH", frames: [2, 4, 6, 8, 10])
  end

  # A background declared outside every scene is up in every one, so its writes always show.
  def test_cells_of_a_background_outside_every_scene_always_show
    test = self
    maps = { a: stripes(%w[g r]), b: stripes(%w[r w]) }
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      ground = background :ground, tiles: :ground, map: maps
      scene(:one) { ground.set_tile 2, 2, "w" if pass == 2 }
      scene(:two) { ground.set_tile 4, 4, "w" if pass == 5 }
      game_loop do
        pass += 1
        ground.set_tile 6, 6, "w" if pass == 4
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        case mode
        when 0 then call :one
        when 1 then call :two
        end
        ground.fill_tiles 8, 8, 2, 2, "b" if pass == 4
        ground.show_map :b if pass == 8
        ground.set_tile 10, 10, "b" if pass == 9
      end
    end
    assert_agrees(prog, "XSAL", frames: CHANGE_FRAMES)
  end

  # The first scene's background written by the game loop while its scene is up and no other has
  # been: on the pass it first runs, after it has, and on the next pass, before the scene is
  # picked again. All of it shows, and none of it once the scene has been gone and come back.
  def test_writes_to_the_first_scene_before_any_change_show
    test = self
    one = stripes(%w[g r])
    two = stripes(%w[b g])
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      scene(:one) { first = background :one_ground, tiles: :ground, map: one }
      scene(:two) { background :two_ground, tiles: :ground, map: two }
      game_loop do
        pass += 1
        first.set_tile 2, 2, "w" if pass == 2
        case mode
        when 0 then call :one
        when 1 then call :two
        end
        first.set_tile 6, 6, "w" if pass == 1
        mode = 1 if pass == 4
        mode = 0 if pass == 7
      end
    end
    assert_agrees(prog, "XSFS", frames: [3, 6, 10])
  end

  # The scroll and the bar's row that the game holds for the next scene, on the pass that picks it
  # but before it takes over.
  def test_a_scroll_of_the_next_scene_waits_until_it_takes_over
    test = self
    one = stripes(%w[g r])
    two = stripes(%w[b g])
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      second = nil
      scene(:one) do
        first = background :one_ground, tiles: :ground, map: one
        mode = 1 if pass == 5
      end
      scene(:two) { second = background :two_ground, tiles: :ground, map: two }
      game_loop do
        pass += 1
        mode = 1 if pass == 2
        mode = 0 if pass == 3
        case mode
        when 0 then call :one
        when 1 then call :two
        end
        second.scroll_to 12, 4 if pass == 2
        first.scroll_to 6, 6 if pass == 4
      end
    end
    assert_agrees(prog, "XSSC", frames: [4, 5, 6, 7])
  end

  # The row the game holds for the next scene's bar, on the pass that picks that scene but before
  # it takes over.
  def test_a_bar_row_of_the_next_scene_waits_until_it_takes_over
    test = self
    bars = [stripes(%w[g r], rows: 4), stripes(%w[b w], rows: 4)]
    fields = [stripes(%w[r b]), stripes(%w[g w])]
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      first = nil
      second = nil
      scene(:one) do
        background :one_field, tiles: :ground, map: fields[0]
        first = status_bar :one_bar, tiles: :ground, map: bars[0], top: 128
        mode = 1 if pass == 5
      end
      scene(:two) do
        background :two_field, tiles: :ground, map: fields[1]
        second = status_bar :two_bar, tiles: :ground, map: bars[1], top: 112
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 2
        mode = 0 if pass == 3
        case mode
        when 0 then call :one
        when 1 then call :two
        end
        second.move_to 80 if pass == 2
        first.move_to 96 if pass == 4
      end
    end
    assert_agrees(prog, "XSSB", frames: [4, 5, 6, 7])
  end
end
