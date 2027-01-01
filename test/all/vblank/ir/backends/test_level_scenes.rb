# frozen_string_literal: true

require "test_helper"

# What follows from which scenes of a program read a level at a time are levels
# (Backends::LevelScenes).
class TestLevelScenes < Minitest::Test
  # A handover of a game that never waits part way through a pass.
  Handover = Data.define(:first_wait_within_pass)

  private def levels
    VBlank::IR::Backends::LevelScenes.new(scenes: %i[cave sea], kept: [], handover: Handover.new(first_wait_within_pass: nil))
  end

  # A sprite of no scene shows whatever level is up, so what it reads is no one level's, whichever
  # of the two sprites is noted first.
  def test_what_a_sprite_of_no_scene_reads_too_is_no_one_levels
    assert_equal :cave, levels.level_of_sprites(%i[cave cave])
    assert_nil levels.level_of_sprites([:cave, nil])
    assert_nil levels.level_of_sprites([nil, :cave])

    tables = { "its own" => { cave: true }, "shared" => { :cave => true, nil => true }, "shared the other way" => { nil => true, :cave => true } }

    assert_equal [["its own", :cave]], levels.own_sprite_tables(tables)
  end
end
