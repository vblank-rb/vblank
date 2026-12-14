# frozen_string_literal: true

require "test_helper"

VBlank.require_game_file "../../../fixtures/game_with_working_variables/late_screen_flash"

# A `saved: false` mark in a class reopened while the game builds. The compiler makes the variable
# of a field where per-frame code first uses it, so a mark added any time before then is in time,
# whether or not the field already has its first number. The rewrite refused a mark that came
# after the first number; the compiler has no such moment. The test beside
# test_saves_keep_everything.rb's.
class TestSavesKeepEverythingReopenedClass < Minitest::Test
  # Reopens LateScreenFlash, which the whole process shares, and adds to the names it keeps in
  # its constants.
  runs_on_the_main_ractor!

  # A game file reopening LateScreenFlash, read as VBlank.require_game_file reads one, but on
  # every call: each test reopens the class in a build of its own. Public: the game block calls it.
  def reopen_late_screen_flash(name)
    path = VBlank.root.join("test", "fixtures", "game_with_working_variables", "#{name}.rb").to_s
    RubyVM::InstructionSequence.compile(File.read(path), path, nil, 1).eval
  end

  def test_a_mark_in_a_class_reopened_before_its_variable_has_its_first_number_is_kept
    test = self
    builder = Builder.new
    builder.instance_eval do
      hearts = var :hearts, 3
      flash = LateScreenFlash.new
      test.reopen_late_screen_flash("late_bonus_mark")
      func(:start_bonus) { flash.start_bonus }
      save_data(:file) { keep hearts }
      saves_keep_everything
      game_loop { call :start_bonus }
    end
    builder.finalize_program
    player = game_player
    player.run(builder.program, frames: 2)

    assert_equal 5, player[:flash_bonus]
  end
  # The field @damage has its first number before the class is reopened, and the mark is in time
  # all the same: the variable is made where per-frame code first uses it. The class is shared
  # by the tests, so this one never calls #start_bonus: @bonus is no variable here.
  def test_a_mark_in_a_class_reopened_after_its_variable_has_its_first_number_is_kept
    test = self
    builder = Builder.new
    builder.instance_eval do
      hearts = var :hearts, 3
      flash = LateScreenFlash.new
      test.reopen_late_screen_flash("late_damage_mark")
      seen = 5
      func(:read_damage) do
        flash.hurt
        seen = flash.damage
      end
      save_data(:file) { keep hearts }
      saves_keep_everything except: [:seen]
      game_loop { call :read_damage }
    end
    builder.finalize_program
    player = game_player
    player.run(builder.program, frames: 2)

    assert_equal 2, player[:seen]
  end
end
