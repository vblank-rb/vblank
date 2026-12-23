# frozen_string_literal: true

require "test_helper"

# Three slots of numbers, named for a save: working copies of what a save holds, so no record keeps
# them.
class MarkedSlots
  game_variables labels: :saved_labels, saved: false
  attr_reader :labels

  def initialize = @labels = Array.new(3, 0)
end

# The same, named and left for a record to keep.
class NamedSlots
  game_variables labels: :saved_labels
  attr_reader :labels

  def initialize = @labels = Array.new(3, 0)
end

# An object a game keeps in an Array, in a list for each of its fields.
MarkedBug = Struct.new(:x)
MarkedRock = Struct.new(:x)
NamedBug = Struct.new(:x)

# An Array of objects, named for a save and marked, as MarkedSlots' numbers are.
class MarkedBugs
  game_variables bugs: :saved_bugs, saved: false
  attr_reader :bugs

  def initialize = @bugs = Array.new(capacity: 4)
end

# The same, named and left for a record to keep.
class NamedBugs
  game_variables bugs: :saved_bugs
  attr_reader :bugs

  def initialize = @bugs = Array.new(capacity: 4)
end

# A part that holds another's Array in a field of its own, and changes it there.
class SlotAlias
  def initialize(slots) = @mine = slots.labels
  def put(number) = @mine[0] = number
end

# A menu, which reaches the slots' Array through a reader.
class SlotMenu
  attr_reader :slots

  def initialize(slots) = @slots = slots
end

# An Array that a part holds takes the name and the mark its own `game_variables` line gives it,
# by whatever path another part reaches it, and `saves_keep_everything` goes by both.
class TestSavesKeepEverythingTakesArrayNames < Minitest::Test
  private def built(&game) = VBlank.game("ARRNAMES", consoles: [game_console], &game).program(console: game_console)

  def test_an_array_marked_unsaved_is_not_asked_to_be_kept
    program = built do
      menu = SlotMenu.new(MarkedSlots.new)
      m = 0
      save_data(:game) { keep m }
      saves_keep_everything
      game_loop do
        m += 1
        menu.slots.labels[0] = m
      end
    end

    assert program
  end

  # An item that is nil needs a list beside the items, which has the same mark.
  def test_the_list_beside_a_marked_array_has_its_mark
    program = built do
      menu = SlotMenu.new(MarkedSlots.new)
      m = 0
      save_data(:game) { keep m }
      saves_keep_everything
      game_loop do
        m += 1
        menu.slots.labels[0] = m
        menu.slots.labels[1] = nil if m > 3
      end
    end

    assert program
  end

  def test_an_array_no_record_keeps_is_named_as_the_game_named_it
    error = assert_raises(ArgumentError) do
      built do
        menu = SlotMenu.new(NamedSlots.new)
        m = 0
        save_data(:game) { keep m }
        saves_keep_everything
        game_loop do
          m += 1
          menu.slots.labels[0] = m
        end
      end
    end

    assert_match(/the list :saved_labels\b/, error.message)
    refute_match(/menu_slots_labels/, error.message)
  end

  def test_the_lists_of_a_marked_array_of_objects_are_not_asked_to_be_kept
    program = built do
      held = MarkedBugs.new
      m = 0
      save_data(:game) { keep m }
      saves_keep_everything
      game_loop do
        m += 1
        held.bugs << MarkedBug.new(m) if m < 4
        held.bugs.each { |bug| bug.x += 1 }
      end
    end

    assert program
  end

  # The list of slots has the Array's name. The lists of the fields are the class's, which each
  # Array of it shares.
  def test_an_array_of_objects_no_record_keeps_is_named_as_the_game_named_it
    error = assert_raises(ArgumentError) do
      built do
        held = NamedBugs.new
        m = 0
        save_data(:game) { keep m }
        saves_keep_everything
        game_loop do
          m += 1
          held.bugs << NamedBug.new(m) if m < 4
          held.bugs.each { |bug| bug.x += 1 }
        end
      end
    end

    assert_match(/the list :saved_bugs\b/, error.message)
    assert_match(/the list :named_bug_room_x\b/, error.message)
  end

  # The mark is the Array's, whichever part's field the walk reaches it through first.
  def test_an_array_held_by_two_parts_keeps_the_mark_one_of_them_gives
    program = built do
      slots = MarkedSlots.new
      other = SlotAlias.new(slots)
      m = 0
      save_data(:game) { keep m }
      saves_keep_everything
      game_loop do
        m += 1
        other.put(m)
      end
    end

    assert program
  end

  # An object setup made that the game never gives up holds a slot of the class's room for good,
  # and its numbers are in the room's lists, marked Array or not.
  def test_an_object_setup_made_keeps_the_lists_of_a_marked_array_asked_for
    error = assert_raises(ArgumentError) do
      built do
        held = MarkedBugs.new
        hero = MarkedBug.new(5)
        m = 0
        save_data(:game) { keep m }
        saves_keep_everything
        game_loop do
          m += 1
          held.bugs << MarkedBug.new(m) if m < 4
          hero.x += 1
        end
      end
    end

    assert_match(/the list :marked_bug_room_x\b/, error.message)
  end

  def test_an_array_never_changed_keeps_the_lists_of_a_marked_array_asked_for
    error = assert_raises(ArgumentError) do
      built do
        held = MarkedBugs.new
        fixed = [MarkedBug.new(1), MarkedBug.new(2)]
        m = 0
        save_data(:game) { keep m }
        saves_keep_everything
        game_loop do
          m += 1
          held.bugs << MarkedBug.new(m) if m < 4
          fixed[m % 2].x += 1
        end
      end
    end

    assert_match(/the list :marked_bug_room_x\b/, error.message)
  end

  def test_a_place_that_holds_one_of_two_classes_keeps_the_lists_of_a_marked_array_asked_for
    error = assert_raises(ArgumentError) do
      built do
        held = MarkedBugs.new
        chosen = MarkedBug.new(7)
        rock = MarkedRock.new(1)
        m = 0
        save_data(:game) { keep m }
        saves_keep_everything except: %i[chosen]
        game_loop do
          m += 1
          held.bugs << MarkedBug.new(m) if m < 4
          chosen = rock if m > 2
          chosen.x += 1
        end
      end
    end

    assert_match(/the list :marked_bug_room_x\b/, error.message)
  end

  # A number that may be nil is kept in variables of the pass, which no game can name.
  def test_an_item_given_nil_or_a_number_asks_for_no_variable_of_its_own
    error = assert_raises(ArgumentError) do
      built do
        numbers = [0, 0]
        m = 0
        save_data(:game) { keep m }
        saves_keep_everything
        game_loop do
          m += 1
          numbers[m % 2] = m > 3 ? nil : m
        end
      end
    end

    assert_match(/the list :numbers\b/, error.message)
    refute_match(/:answer/, error.message)
  end

  def test_a_chosen_name_that_another_variable_has_is_refused
    error = assert_raises(StandardError) do
      built do
        menu = SlotMenu.new(NamedSlots.new)
        saved_labels = 0
        game_loop do
          saved_labels += 1
          menu.slots.labels[0] = saved_labels
        end
      end
    end

    assert_match(/saved_labels/, error.message)
  end
end
