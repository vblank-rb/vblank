# frozen_string_literal: true

require "test_helper"
require "library_walk_packs"

# VBlank's own code that keeps state in variables of the game it names (`total = var :total, 0`),
# written as Ruby and walked as it is: a `begin`, a variable made the first time a verb is called,
# a Hash of variables, a local that names one, and a verb called above the game's loop.
class TestLibraryWalkState < Minitest::Test
  private def played(pack, frames: 3, &game_body)
    game = VBlank.game("STATE", consoles: [game_console]) do
      uses pack
      screen :bitmap
      instance_exec(&game_body)
    end
    game_player.run(game.checked_program(err: nil, console: game_console), frames: frames)
  end

  def test_a_begin_without_a_rescue_gives_its_last_line
    player = played(LibraryWalkPacks::PlainBeginAnswer) do
      got = 0
      pick = 0
      game_loop do
        pick += 1
        got = doubled_in_a_begin(pick)
      end
    end

    assert_equal 12, player[:got], "the third pass gives 3 times the 4 the begin worked out"
  end

  def test_a_variable_made_by_a_verb_is_made_once
    player = played(LibraryWalkPacks::VariableMadeOnce) do
      ticks = 0
      game_loop do
        ticks += 1
        count_up_once_made
      end
    end

    assert_equal 3, player[:made_count], "three calls changed the one variable"
  end

  def test_a_variable_kept_in_a_hash_changes_when_the_hash_item_is_written
    player = played(LibraryWalkPacks::VariableInAHash) do
      pick = 0
      game_loop do
        pick += 1
        store_in_a_hash(pick)
      end
    end

    assert_equal 6, player[:hash_total], "the third pass wrote 3 times 2"
  end

  def test_a_local_that_names_a_variable_changes_it_under_a_test_the_game_works_out
    player = played(LibraryWalkPacks::HandleWrittenUnderATest) do
      pick = 0
      game_loop do
        pick += 1
        write_when_big(pick)
      end
    end

    assert_equal 3, player[:handle_level], "set from the third pass, where the step passes 2"
  end

  def test_a_library_file_may_name_numeric
    player = played(LibraryWalkPacks::NamesNumeric) do
      got = 0
      game_loop { got = checked_unit(5) }
    end

    assert_equal 10, player[:got]
  end

  def test_a_verb_that_names_a_variable_above_the_loop_writes_that_variable
    player = played(LibraryWalkPacks::NamesAVariableThenWritesIt, frames: 2) do
      start = 7
      remember_start(start)
      ticks = 0
      game_loop { ticks += 1 }
    end

    assert_equal 7, player[:home_copy], "the write changed the game's variable, not a local of the verb"
  end

  def test_a_note_a_verb_keeps_on_the_builder_holds_under_a_test_the_game_works_out
    player = played(LibraryWalkPacks::NotesAPlaceOnTheBuilder) do
      pick = 0
      game_loop do
        pick += 1
        mark_place(:left, pick)
        mark_place(:left, pick + 1)
      end
    end

    assert_equal 3, player[:pick], "the game played all three passes"
  end

  def test_a_verb_given_a_block_above_the_loop_may_call_a_helper_of_its_file
    player = played(LibraryWalkPacks::VerbWithBlockAndHelper, frames: 2) do
      keep_block_answer { 7 }
      ticks = 0
      game_loop { ticks += 1 }
    end

    assert_equal 2, player[:ticks]
  end

  def test_a_verb_may_keep_an_array_on_the_builder_and_add_to_it
    game = VBlank.game("KEEPS", consoles: [game_console]) do
      uses LibraryWalkPacks::KeepsAListOnTheBuilder
      screen :bitmap
      meet_color :red
      meet_color :green
      game_loop { meet_color :red }
    end

    game.checked_program(err: nil, console: game_console)
  end

  # A picture of redraw_on_change is an object of the library whose methods are written as game
  # code, and whose `@todo` holds a variable of the game: `changed` and `draw` change it, they do
  # not replace it.
  def test_the_methods_of_a_redraw_on_change_picture_change_the_variable_it_holds
    game = VBlank.game("PICTURE", consoles: [game_console]) do
      screen :bitmap
      clear_screen :black
      pass = 0
      bar = redraw_on_change(:bar) { fill_rect 0, 0, 240, 40, :red }
      game_loop do
        pass += 1
        bar.changed if pass == 2
        bar.draw
        fill_rect 100, 10, 20, 20, :green if pass == 3
      end
    end
    mark = ->(frames) { game_player.run(game.program(console: game_console), frames: frames).screen.pixel(105, 15) }

    assert_equal VBlank::Testing.shown(:black), mark.call(1), "nothing is painted before a change"
    assert_equal VBlank::Testing.shown(:red), mark.call(2), "the change paints the picture"
    assert_equal VBlank::Testing.shown(:green), mark.call(5), "and a pass with no change leaves what is drawn on top"
  end

  def test_a_verb_may_hand_on_the_expression_a_number_is_made_of
    game = VBlank.game("NODE", consoles: [game_console]) do
      uses LibraryWalkPacks::HandsOnNumberNode
      screen :bitmap
      x = var :x, 0 # var: the verb is handed the number's expression, which a plain number above the loop does not have
      check_node_of(x)
      game_loop { check_node_of(x) }
    end

    game.checked_program(err: nil, console: game_console)
  end
end
