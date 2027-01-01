# frozen_string_literal: true

require "test_helper"
require "stringio"

# The hidden-variables report (Diagnostics::HiddenVariables) has a plain line for every reason the
# framework makes a variable the author never declared, so a game using any verb that makes one
# can be profiled.
class TestHiddenVariables < Minitest::Test
  # A local a `var` line makes, handed to two instance variables as it is made; game code gives one
  # a number of its own, and the other still holds the local's number.
  class LocalHolder
    def initialize(build)
      kept = build.var(:hidden_kept, 3)
      @held = kept
      @shown = kept
    end

    def keep = @held = 7

    attr_reader :held, :shown
  end

  REPORT = VBlank::Diagnostics::HiddenVariables
  # The methods a reason for a hidden variable is handed to, and the one a bare `hidden_copy` gives.
  MAKERS = /\b(?:hidden_variable|hidden_copy|hidden_copy_with_truth|step_copy|step_variable)\(:(\w+)/
  DEFAULT_REASON = :copy

  private def cell_block_rom
    VBlank.build("CELLS", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image(:wall, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:grass, "#" => :green) { Minitest::Test::SOLID_TILE }
      tiles :set, "#" => :wall, "g" => :grass
      room = background :room, tiles: :set, map: ["####", "####"]
      left = 0
      game_loop do
        left += 1 if pressed(:a) # a write, so that the cells' place is worked out as the game runs
        room.fill_tiles left + 1, 0, 2, 1, "g"
        room.restore_cells 0, 0, 2, 2
      end
    end
  end

  def test_a_game_writing_blocks_of_cells_has_its_hidden_variables_told
    rom = cell_block_rom
    out = StringIO.new
    REPORT.render(rom, VBlank::IR::Printer.for(out, color: false))
    reasons = rom.hidden_variables.map(&:why)

    assert_includes reasons, :cell_block
    assert_includes reasons, :cell_block_place
    assert_includes out.string, "room.fill_tiles left + 1"
    assert_includes out.string, "room.restore_cells 0, 0, 2, 2"
    assert_match(/test_hidden_variables\.rb:\d+  room\.restore_cells/, out.string, "each line says where it is")
    assert_includes out.string, REPORT::WORDS.fetch(:cell_block).first
    REPORT.as_json(rom).dig(:hidden_variables, :lines).each { |line| refute_empty line[:says] }
  end

  # LocalHolder hands a local's variable to @held and @shown, and game code gives @held a
  # number: @held keeps a copy, told with the cheaper way to write it, and @shown, which game code
  # only reads, keeps none.
  def test_a_value_handed_a_number_then_given_another_has_its_copy_told
    rom = VBlank.build("HANDED", console: :gba, out: StringIO.new, err: StringIO.new) do
      holder = LocalHolder.new(self)
      n = 0
      game_loop do
        holder.keep
        n = holder.held + holder.shown
      end
    end
    out = StringIO.new
    REPORT.render(rom, VBlank::IR::Printer.for(out, color: false))
    said, advice = REPORT::WORDS.fetch(:handed_copy)

    assert_equal 1, rom.hidden_variables.count { |note| note.why == :handed_copy }
    assert_includes out.string, "@held = kept  #{said}"
    assert_includes out.string, advice
  end

  def test_a_game_playing_a_picked_name_has_its_hidden_variables_told
    part = VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :C5)])
    score = VBlank::Audio::Score.new(tempo: 150, parts: [part], length: 2)
    rom = VBlank.build("PICKED", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      sfx = sound_effects :sfx, { hit: score, spark: score }
      n = 0
      game_loop do
        n += 1
        sfx.play(%i[hit spark][n % 2])
      end
    end
    REPORT.render(rom, VBlank::IR::Printer.for(StringIO.new, color: false))
    reasons = rom.hidden_variables.map(&:why)

    assert_includes reasons, :list_entry
    assert_includes reasons, :picked_name
    REPORT.as_json(rom).dig(:hidden_variables, :lines).each { |line| refute_empty line[:says] }
  end

  # A read that may be past the end, which its line handles, keeps its item, or nil. A place that is
  # sure to be in the table needs no such variable, as the advice says.
  def test_a_read_that_may_be_past_the_end_of_a_table_is_told_as_one
    may_be_past = reasons_of_a_read { |table, n| (table[n] || 0) == 2 }
    sure = reasons_of_a_read { |table, n| table[n % 4] == 2 }

    assert_includes may_be_past, :read_item
    refute_includes may_be_past, :taken, "nothing is shifted or popped"
    refute_includes sure, :read_item
  end

  def test_the_item_a_shift_takes_is_told_as_one_that_left_the_array
    reasons = reasons_of_a_read(changed: true) { |list, _n| list.shift == 2 }

    assert_includes reasons, :taken
    refute_includes reasons, :read_item
  end

  # Why each hidden variable is there in a game that tests what +read+ gives of an Array and a
  # number that goes up.
  private def reasons_of_a_read(changed: false, &read)
    rom = VBlank.build("READS", console: :gba, out: StringIO.new, err: StringIO.new) do
      items = [1, 2, 3, 2]
      n = met = 0
      game_loop do
        n += 1
        items << n if changed && items.size < 4
        met += 1 if read.call(items, n)
      end
    end
    rom.hidden_variables.map(&:why)
  end

  def test_every_reason_the_library_makes_a_hidden_variable_for_has_words
    reasons = Dir[VBlank.root.join("lib", "**", "*.rb").to_s].flat_map do |path|
      File.read(path).scan(MAKERS).map { |(why)| [why.to_sym, path] }
    end
    unworded = reasons.reject { |why, _| REPORT::WORDS.key?(why) }.map { |why, path| "#{why} (#{File.basename(path)})" }

    refute_empty reasons, "the makers were found in lib"
    assert REPORT::WORDS.key?(DEFAULT_REASON)
    assert_empty unworded.uniq, "Diagnostics::HiddenVariables::WORDS has no line for these reasons"
  end
end
