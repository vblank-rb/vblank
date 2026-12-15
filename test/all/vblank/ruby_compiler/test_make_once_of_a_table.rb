# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "made_up_original"

# A part that declares a table of a data pack's slot the first time something asks for it, under a
# test the game plays.
class PackSlotTables
  def initialize(build, pack)
    @build = build
    @pack = pack
  end

  def read(slot, at)
    case slot
    when 0 then (@first_table ||= declare(:first))[at]
    when 1 then (@second_table ||= declare(:second))[at]
    else 0
    end
  end

  private

  def declare(slot) = @build.table(slot, @pack[slot])
end

# `@x ||= table of a slot` made as the game plays gives a handle the build knows, so a game that
# keeps all its state is never asked to name a flag the compiler made for it.
class TestMakeOnceOfATable < Minitest::Test
  include MadeUpOriginal

  def test_a_table_of_a_pack_slot_made_once_needs_no_name_in_saves
    Dir.mktmpdir do |folder|
      from = original(folder)
      game = VBlank.game("TABLESAVE", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        clear_screen :black
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :first, count: 4, width: :byte, signed: false
          slots.numbers :second, count: 4, width: :byte, signed: false
          slots.fill_from_copy(:first) { |copy, into| into[:first][0] = copy.byte(0) }
          slots.fill_from_copy(:second) { |copy, into| into[:second][0] = copy.byte(1) }
        end
        tables = PackSlotTables.new(self, pack)
        pass = 0
        seen = 0
        save_data(:file) { keep pass, seen }
        saves_keep_everything
        game_loop do
          pass += 1
          seen += tables.read(pass % 3, pass % 4)
        end
      end

      assert game.program(console: game_console)
    end
  end
end
