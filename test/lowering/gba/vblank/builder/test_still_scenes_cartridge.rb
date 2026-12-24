# frozen_string_literal: true

require "test_helper"
require "all/vblank/builder/test_still_scenes"

# A scene picked by what no line changes, on the Advance's cartridge: its sprite is on the screen.
class TestStillScenesCartridge < Minitest::Test
  include StillScenes

  def test_a_scene_picked_by_what_no_line_changes_shows_its_sprite
    %i[name number_case hash constant local_of_the_pass].each do |pick|
      assert_shows_red(two_screens(pick: pick, changing: false), pick)
    end
  end

  def test_a_scene_beside_funcs_called_by_name_shows_its_sprite
    %i[name constant].product([true, false]) do |picked_by, funcs_first|
      assert_shows_red(scene_beside_funcs_by_name(picked_by: picked_by, funcs_first: funcs_first), [picked_by, funcs_first])
    end
  end

  def test_the_scene_of_a_switched_off_case_shows_none_of_its_sprites
    %i[name changing_case fixed_case].each do |main|
      shown = assert_emulator_loads_rom(assemble_rom(beside_a_switched_off_case(main: main, from: :setting)), frames: 10)

      assert shown.red?(44, 44), "#{main}: the title's sprite is not on the screen"
      refute shown.green?(84, 44), "#{main}: the sprite of the switched-off scene is on the screen"
    end
  end

  private def assert_shows_red(program, label)
    shown = assert_emulator_loads_rom(assemble_rom(program), frames: 10)

    assert shown.red?(44, 44), "#{label}: the scene's sprite is not on the screen"
  end
end
