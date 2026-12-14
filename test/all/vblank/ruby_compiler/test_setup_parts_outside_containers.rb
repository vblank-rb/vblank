# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "tmpdir"
require "fileutils"

# An object that keeps what it is given, and can be asked for it again.
class OutsideContainersBox
  def adopt(list) = (@list = list; self)

  def adopt_global = (@list = $outside_containers_list; self)

  def list = @list
end

# A container made outside the game block, which a watched line reaches, is older than the line:
# `start_over` leaves it as it is (SetupParts#older_than_line?).
class TestSetupPartsOutsideContainers < Minitest::Test
  include RubyAnswers

  # A global is read from the Ractor that set it.
  runs_on_the_main_ractor!

  REFUSED_WORDS = /`start_over` or `keep part:` in a game where setup makes a field the game changes/

  # What a file the game wrote holds in constants of Object. The file is loaded from a folder of its
  # own, since a constant a file under test/ declares is frozen at once, for the Ractors.
  CONSTANTS_FILE = <<~RUBY_FILE
    OutsideContainersList = [0, 0, 0]
    OutsideContainersTable = [5, 6, 7].freeze
    class OutsideContainersShelf
      ROWS = [[1, 2], [3, 4]]
    end
  RUBY_FILE

  CONSTANTS_OF_OBJECT = %i[OutsideContainersList OutsideContainersTable OutsideContainersShelf
                           OutsideContainersLate].freeze

  def setup
    $outside_containers_list = [0, 0]
    @folder = Dir.mktmpdir
    path = File.join(@folder, "outside_containers_constants.rb")
    File.write(path, CONSTANTS_FILE)
    load path
  end

  def teardown
    $outside_containers_list = nil
    FileUtils.remove_entry(@folder)
    CONSTANTS_OF_OBJECT.each do |name|
      next unless Object.const_defined?(name)

      Object.send(:remove_const, name) # rubocop:disable VBlank/ReachAround -- takes away what the test made
    end
  end

  # What `t` held after each of the first six passes of the game.
  private def values_by_pass(&game)
    program = built_program(:compiled, &game)
    (1..6).map { |passes| game_player.run(program, frames: passes)[:t] }
  end

  def test_a_list_a_global_holds_given_back_through_an_object_is_refused
    refused("global through an object", REFUSED_WORDS, on: :compiled) do
      t = 0
      part :play
      list = [1].map { OutsideContainersBox.new.adopt_global.list }.find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    end
  end

  def test_a_list_a_global_holds_found_in_an_array_is_refused
    refused("global found", REFUSED_WORDS, on: :compiled) do
      t = 0
      part :play
      list = [$outside_containers_list].find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    end
  end

  def test_a_list_a_local_outside_the_game_block_holds_given_back_through_an_object_is_refused
    outside = [0, 0]
    refused("outer local through an object", REFUSED_WORDS, on: :compiled) do
      t = 0
      part :play
      list = [1].map { OutsideContainersBox.new.adopt(outside).list }.find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    end
  end

  def test_a_list_a_local_outside_the_game_block_holds_found_in_an_array_is_refused
    outside = [0, 0]
    refused("outer local found", REFUSED_WORDS, on: :compiled) do
      t = 0
      part :play
      list = [outside].find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    end
  end

  # A copy of an outside list is the line's own: `start_over` makes it again.
  def test_a_copy_of_a_list_outside_the_game_block_is_made_again_by_start_over
    outside = [0, 0]
    assert_equal [1, 2, 3, 1, 2, 3], values_by_pass {
      t = 0
      part :play
      list = [outside].map { |each| each.dup }.find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    }
  end

  # A game that makes its list on the line, and keeps another for each part, builds as before.
  def test_a_list_made_on_the_line_beside_a_global_is_made_again_by_start_over
    assert_equal [1, 2, 3, 1, 2, 3], values_by_pass {
      t = 0
      part :play
      list = [[0, 0]].find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    }
  end
  # A list a constant of the game holds, given back by a method of Array, is older than the line.
  def test_a_list_a_constant_holds_given_back_by_to_a_is_refused
    refused("constant to_a", REFUSED_WORDS, on: :compiled) do
      t = 0
      part :play
      list = [1].map { OutsideContainersList.to_a }.find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    end
  end

  def test_a_list_a_constant_of_a_class_holds_is_refused
    refused("class constant", REFUSED_WORDS, on: :compiled) do
      t = 0
      part :play
      rows = [OutsideContainersShelf::ROWS].find { true }
      game_loop do
        rows[0][0] += 1
        t = rows[0][0]
        start_over :play if rows[0][0] == 3
      end
    end
  end

  # A constant the game only reads is not made again by `start_over`, and builds.
  def test_a_table_a_constant_holds_that_the_game_only_reads_builds
    assert_equal [7, 8, 9, 10, 11, 12], values_by_pass {
      t = 0
      k = 0
      part :play
      row = [1].map { OutsideContainersTable }.find { true }
      game_loop do
        k += 1
        t = row[1] + k
        start_over :play if k == 3
      end
    }
  end

  # A constant made after an earlier watched line is still seen by a later one. The game is in a
  # file of its own: the test helper freezes a constant a file under test/ declares, and a frozen
  # list is one no game can change.
  def test_a_list_made_as_a_constant_in_setup_after_a_watched_line_is_refused
    path = File.join(@folder, "late_constant_game.rb")
    File.write(path, <<~GAME)
      proc do
        t = 0
        first = [1].map { 2 }.find { true }
        Object.const_set(:OutsideContainersLate, [0, 0])
        part :play
        table = [1].map { OutsideContainersLate }.find { true }
        game_loop do
          table[0] += first
          t = table[0]
          start_over :play if table[0] >= 3
        end
      end
    GAME
    game = eval(File.read(path), TOPLEVEL_BINDING, path) # rubocop:disable Security/Eval -- a game's file
    refused("late constant", REFUSED_WORDS, on: :compiled, &game)
  end

  # Ruby gives `Gem` and `RUBY_DESCRIPTION` the file of its own binary as their place.
  def test_ruby_s_own_constants_are_not_game_constants
    names = VBlank::RubyCompiler::HeldBy.game_constant_names { |file| VBlank::RubyCompiler.game_code_path?(file) }
    assert_empty names & %i[Gem RUBY_DESCRIPTION RUBY_VERSION Mutex Process]
    assert_includes names, :OutsideContainersList
  end

  # What a watched line reads of Ruby's own constants says nothing, with deprecation warnings on.
  def test_a_watched_line_prints_no_warning
    warnings = StringIO.new
    kept = [$stderr, Warning[:deprecated]]
    $stderr = warnings
    Warning[:deprecated] = true
    values_by_pass {
      t = 0
      part :play
      list = [[0, 0]].find { true }
      game_loop do
        list[0] += 1
        t = list[0]
      end
    }
    assert_equal "", warnings.string
  ensure
    $stderr, Warning[:deprecated] = kept
  end
end
