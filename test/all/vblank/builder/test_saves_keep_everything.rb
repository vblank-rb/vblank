# frozen_string_literal: true

require "test_helper"

require "ruby_answers"

VBlank.require_game_file "../../../fixtures/game_with_working_variables/screen_flash"

# ScreenFlash for a game on the plain Ruby compiler, which reads a class's `game_variables` marks
# however its file came in.
class CompiledScreenFlash
  include FlashCounting
  VBlank::DSL::GameVariables.name_game_variables(self, damage: :flash_damage, bonus: :flash_bonus, saved: false)

  def initialize
    @damage = 0
    @bonus = 0
  end
end

# Saves keep everything: a game that saves in the middle of play says so once, and the build
# refuses a cartridge where some of the game's own state is kept by no save_data record — a
# forgotten `keep` becomes a friendly error at build time instead of a load that quietly puts
# back only part of the game.
class TestSavesKeepEverything < Minitest::Test
  include RubyAnswers

  private def built(&block)
    builder = Builder.new
    builder.instance_eval do
      screen :tiled
      image :guard, width: 8, height: 8, data: [1] * 64
      instance_eval(&block)
    end
    builder.finalize_program
    builder.program
  end

  private def refused(&block) = assert_raises(ArgumentError) { built(&block) }.message

  def test_a_game_whose_records_keep_all_its_state_builds
    built do
      hearts = var :hearts, 3
      var :_scratch, 0 # scratch, never needed after a load
      save_var :best, 0 # saves itself
      var :mode, :title
      doors = list :doors, capacity: 8, width: :byte
      guards = pool :guard, x: 0, y: 0, capacity: 4, image: :guard
      save_data(:settings) { keep hearts }
      save_data(:file) { keep doors, guards, random_numbers }
      saves_keep_everything except: [:mode]
      game_loop { roll :_roll, 1..6 }
    end
  end

  def test_state_no_record_keeps_is_a_friendly_error_naming_each_thing
    message = refused do
      hearts = var :hearts, 3
      var :ammo, 10
      list :doors, capacity: 8
      pool :guard, x: 0, y: 0, capacity: 4, image: :guard
      save_data(:file) { keep hearts }
      saves_keep_everything
      game_loop { roll :hearts, 1..6 }
    end
    assert_match(/no save_data record keeps/, message)
    assert_match(/the variable :ammo/, message)
    assert_match(/the list :doors/, message)
    assert_match(/the pool :guard/, message)
    assert_match(/the random numbers/, message)
    refute_match(/:hearts/, message)
    assert_match(/except:/, message)
  end

  # What a routine keeps or declares is only built at the end, and still counts.
  def test_a_keep_written_inside_a_routine_counts
    built do
      files = save_data :file
      saves_keep_everything
      func(:start_level) { files.keep var(:level, 1) }
      game_loop { call :start_level }
    end

    message = refused do
      hearts = var :hearts, 3
      files = save_data(:file) { keep hearts }
      saves_keep_everything
      func(:start_level) { var :level, 1 }
      game_loop { call :start_level; files[0].save }
    end
    assert_match(/the variable :level/, message)
  end

  # A pool comes back whole only when it is kept whole: one field on its own leaves which
  # slots are live behind.
  def test_a_pool_kept_one_field_at_a_time_is_not_kept
    message = refused do
      guards = pool :guard, x: 0, y: 0, capacity: 4, image: :guard
      save_data(:file) { keep guards.field(:x), guards.field(:y) }
      saves_keep_everything
    end
    assert_match(/the pool :guard/, message)
  end

  def test_leaving_out_a_name_the_game_does_not_declare_is_a_friendly_error
    message = refused do
      hearts = var :hearts, 3
      save_data(:file) { keep hearts }
      saves_keep_everything except: [:heart]
    end
    assert_match(/leaves out :heart/, message)
    assert_match(/no variable, list or pool/, message)

    scratch = refused do
      var :_scratch, 0
      hearts = var :hearts, 3
      save_data(:file) { keep hearts }
      saves_keep_everything except: [:_scratch]
    end
    assert_match(/starts with _/, scratch)

    saves_itself = refused do
      save_var :best, 0
      hearts = var :hearts, 3
      save_data(:file) { keep hearts }
      saves_keep_everything except: [:best]
    end
    assert_match(/:best is a `save_var`, which saves itself/, saves_itself)

    no_rolls = refused do
      hearts = var :hearts, 3
      save_data(:file) { keep hearts }
      saves_keep_everything except: [:random_numbers]
    end
    assert_match(/rolls no random numbers/, no_rolls)
  end

  def test_leaving_out_something_that_is_not_a_name_is_a_friendly_error
    message = refused do
      mode = var :mode, :title
      hearts = var :hearts, 3
      save_data(:file) { keep hearts }
      saves_keep_everything except: [mode]
    end
    assert_match(/takes names in except:/, message)
    assert_match(/To fix this/, message)
  end

  def test_leaving_out_a_thing_a_record_keeps_is_a_friendly_error
    message = refused do
      hearts = var :hearts, 3
      save_data(:file) { keep hearts }
      saves_keep_everything except: [:hearts]
    end
    assert_match(/leaves out :hearts, but save_data :file keeps it/, message)
  end

  def test_a_game_with_no_record_is_a_friendly_error
    assert_match(/declares no save_data record/, refused { var :hearts, 3; saves_keep_everything })
  end

  # Working room a part marks. `game_variables ..., saved: false` says a save never keeps those
  # instance variables, so the check passes them over, with no name of their own starting _.
  private def flash_game(part, tick, except: [])
    built_program(:compiled) do
      hearts = 3
      part.new(self)
      save_data(:file) { keep hearts }
      saves_keep_everything(except:)
      game_loop { call tick }
    end
  end

  def test_working_variables_a_part_marks_unsaved_build_and_are_read_by_their_usual_names
    player = game_player
    player.run(flash_game(ScreenFlash, :screen_flash_tick), frames: 3)

    assert_equal [3, 4], [player[:ScreenFlash_1_damage], player[:flash_bonus]]
  end

  # The game block names its own instance variables the same way, and marks them the same way.
  def test_working_variables_the_game_block_marks_unsaved_build
    program = built_program(:compiled) do
      game_variables :hearts
      game_variables :flash, saved: false
      @hearts = 3
      @flash = 0
      save_data(:file).keep(@hearts)
      saves_keep_everything
      game_loop { @flash += 1 }
    end
    player = game_player
    player.run(program, frames: 2)

    assert_equal [3, 2], [player[:hearts], player[:flash]]
  end

  def test_the_same_working_variables_unmarked_are_refused
    message = assert_raises(ArgumentError) { flash_game(UnmarkedScreenFlash, :unmarked_screen_flash_tick) }.message

    assert_match(/no save_data record keeps/, message)
    assert_match(/:UnmarkedScreenFlash_1_damage/, message)
  end

  def test_a_record_keeping_a_variable_marked_unsaved_is_a_friendly_error
    message = assert_raises(ArgumentError) { flash_game(KeptScreenFlash, :kept_screen_flash_tick) }.message

    assert_match(/save_data :flash keeps :KeptScreenFlash_1_damage/, message)
    assert_match(/saved: false/, message)
  end

  def test_leaving_out_a_variable_marked_unsaved_is_a_friendly_error
    message = assert_raises(ArgumentError) do
      flash_game(ScreenFlash, :screen_flash_tick, except: [:flash_bonus])
    end.message

    assert_match(/leaves out :flash_bonus/, message)
    assert_match(/saved: false/, message)
  end

  # A mark written after the variable has its first number would come too late: the variable is
  # made already, as one a save keeps. So the build stops at the mark, rather than at a
  # saves_keep_everything that cannot say why.
  def test_a_mark_after_the_game_block_variable_has_its_first_number_is_refused
    builder = Builder.new
    error = assert_raises(VBlank::DSL::PlainRuby::Refused) do
      builder.instance_eval(&VBlank::DSL::PlainRuby.rewrite(proc do
        game_variables :flash
        @flash = 0
        game_variables :flash, saved: false
      end))
    end

    assert_match(/@flash.*first number/, error.message)
    assert_match(/saved: false/, error.message)
    assert_match(/test_saves_keep_everything\.rb:\d+/, error.message)
  end

  # The same mark in a class reopened: test_saves_keep_everything_reopened_class.rb.

  def test_a_mark_naming_no_variable_is_refused
    builder = Builder.new
    error = assert_raises(VBlank::DSL::PlainRuby::Refused) do
      builder.instance_eval(&VBlank::DSL::PlainRuby.rewrite(proc { game_variables saved: false }))
    end

    assert_match(/names no/, error.message)
  end

  def test_a_line_naming_no_variable_is_refused
    builder = Builder.new
    error = assert_raises(VBlank::DSL::PlainRuby::Refused) do
      builder.instance_eval(&VBlank::DSL::PlainRuby.rewrite(proc { game_variables }))
    end

    assert_match(/names no instance variable/, error.message)
    assert_match(/delete the line/, error.message)
  end

  # --- on the plain Ruby compiler, where a game keeps plain numbers and writes no `var` line ---

  # A local first set in per-frame code is set again on every pass, as Ruby's block locals are, so a
  # load has nothing to put back: it is scratch, as a `var` name starting with _ is. A local of setup
  # that no record keeps is still named.
  def test_a_local_set_each_pass_is_scratch_and_a_setup_local_is_not
    message = assert_raises(ArgumentError) do
      built_program(:compiled) do
        hearts = 3
        ammo = 10
        save_data(:file) { keep hearts }
        saves_keep_everything
        game_loop do
          step = 1
          step += 1 if pressed(:a)
          hearts += step
          ammo -= 1
        end
      end
    end.message

    assert_match(/no save_data record keeps the variable :ammo\./, message)
    refute_match(/step/, message)
  end

  def test_leaving_out_a_local_set_each_pass_is_a_friendly_error
    message = assert_raises(ArgumentError) do
      built_program(:compiled) do
        hearts = 3
        save_data(:file) { keep hearts }
        saves_keep_everything except: [:step]
        game_loop do
          step = 1
          step += 1 if pressed(:a)
          hearts += step
        end
      end
    end.message

    assert_match(/leaves out :step, but :step is a local that the game sets again on each pass\. A load has nothing/, message)
  end

  # The game block's own instance variables, named and marked by its `game_variables` lines, as
  # test_working_variables_the_game_block_marks_unsaved_build has them on today's front end.
  def test_the_game_block_marks_unsaved_on_the_compiler
    player = played_game(2, :compiled) do
      game_variables :hearts
      game_variables :flash, saved: false
      @hearts = 3
      @flash = 0
      save_data(:file).keep(@hearts)
      saves_keep_everything
      game_loop { @flash += 1 }
    end

    assert_equal [3, 2], [player[:hearts], player[:flash]]
  end

  # A part's own marks, read from its class (CompiledScreenFlash, in the fixture file).
  def test_working_variables_a_part_marks_unsaved_build_on_the_compiler
    player = played_game(3, :compiled) do
      hearts = 3
      flash = CompiledScreenFlash.new
      save_data(:file) { keep hearts }
      saves_keep_everything
      game_loop { flash.tick }
    end

    assert_equal [3, 4], [player[:flash_damage], player[:flash_bonus]]
  end

  # An unsaved number that may be nil has a variable beside it that says whether it is. The
  # compiler made that one, so a save passes it over, whatever name it took.
  def test_the_nil_flag_the_compiler_makes_beside_an_unsaved_number_is_scratch
    player = played_game(2, :compiled) do
      game_variables :hearts
      game_variables :flash, saved: false
      @hearts = 3
      @flash = nil
      save_data(:file).keep(@hearts)
      saves_keep_everything
      game_loop { @flash = 1 }
    end

    assert_equal [3, 1], [player[:hearts], player[:flash]]
  end

  # The game's own variable with the name a flag would take is the game's: a save must keep it,
  # and the flag the compiler makes beside the number then takes another name, passed over as well.
  def test_a_variable_of_the_game_named_like_a_nil_flag_is_still_asked_for
    message = refused do
      game_variables :hearts
      game_variables :flash, saved: false
      @hearts = 3
      @flash = nil
      flash_is_nil = var :flash_is_nil, 0
      save_data(:file).keep(@hearts)
      saves_keep_everything
      game_loop do
        @flash = 1
        flash_is_nil += 1
      end
    end

    assert_match(/no save_data record keeps the variable :flash_is_nil/, message)
    refute_match(/:flash_is_nil_/, message)
  end

  def test_a_variable_of_the_game_named_like_a_nil_flag_is_kept_by_a_record
    player = played_game(2, :compiled) do
      game_variables :hearts
      game_variables :flash, saved: false
      @hearts = 3
      @flash = nil
      flash_is_nil = var :flash_is_nil, 0
      file = save_data(:file)
      file.keep(@hearts)
      file.keep(flash_is_nil)
      saves_keep_everything
      game_loop do
        @flash = 1
        flash_is_nil += 1
      end
    end

    assert_equal 2, player[:flash_is_nil]
  end

  def test_saying_it_twice_is_a_friendly_error
    message = refused do
      hearts = var :hearts, 3
      save_data(:file) { keep hearts }
      saves_keep_everything
      saves_keep_everything except: [:mode]
    end
    assert_match(/two times/, message)
  end
  # An Array of setup that game code changes is a list the build finds on a later pass, so a name left out for it is
  # one the game has declared by the end, as on the old front end.
  def test_a_list_the_game_changes_can_be_left_out_by_name_on_both_front_ends
    %i[rewritten compiled].each do |front_end|
      program = built_program(front_end) do
        hearts = 3
        shown = Array.new(3, 0)
        save_data(:file) { keep hearts }
        saves_keep_everything except: [:shown]
        game_loop do
          hearts += 1
          shown[0] += 1
        end
      end

      assert_operator program.walk.count { |node| node.kind == :list_new && node.name == :shown }, :>=, 1, front_end.to_s
    end
  end

  def test_a_name_left_out_that_is_no_list_or_number_is_refused_on_the_compiler
    error = assert_raises(ArgumentError) do
      built_program(:compiled) do
        hearts = 3
        save_data(:file) { keep hearts }
        saves_keep_everything except: [:nothing_like_it]
        game_loop { hearts += 1 }
      end
    end

    assert_match(/nothing_like_it/, error.message)
  end
end
