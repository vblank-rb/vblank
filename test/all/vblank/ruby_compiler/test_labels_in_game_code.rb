# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "vblank/original/labels"

# A port's table of where its original's routines and data sit, made up: a game keeps one and asks
# it through a class of its own, as an unpacking routine does.
module LabelsInGameCode
  LABELS = Ractor.make_shareable(
    VBlank::Original::Labels.new(
      [VBlank::Original::Labels::Label.new(name: "Maps_Town", space: :rom, address: 0x8000400, offset: 0x400),
       VBlank::Original::Labels::Label.new(name: "Maps_Woods", space: :rom, address: 0x8000900, offset: 0x900),
       VBlank::Original::Labels::Label.new(name: "wScore", space: :ram, address: 0x3000020)]
    )
  )

  class Symbols
    def initialize(labels)
      @labels = labels
    end

    def fetch(name) = @labels.offset(name)
  end

  SYMBOLS = Ractor.make_shareable(Symbols.new(LABELS))
end

# The reads of `VBlank::Original::Labels` with a name known while building, in game code: the labels
# never change, so each is worked out while building. Held to Ruby's own answers (RubyAnswers).
class TestLabelsInGameCode < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "LabelsInGameCode"]

  def test_an_offset_asked_in_the_loop
    agrees("LABELS.offset", reads: %i[n], passes: 3) do
      n = 0
      game_loop do
        n += LabelsInGameCode::LABELS.offset("Maps_Town+3")
      end
    end
  end

  def test_an_offset_asked_through_a_class_of_the_games
    agrees("SYMBOLS.fetch", reads: %i[n], passes: 3) do
      n = 0
      game_loop do
        %i[Town Woods].each { |area| n += LabelsInGameCode::SYMBOLS.fetch("Maps_#{area}") }
      end
    end
  end

  def test_an_address_and_whether_a_name_is_held
    agrees("LABELS.address, include?", reads: %i[n], passes: 3) do
      n = 0
      game_loop do
        n += LabelsInGameCode::LABELS.address("wScore+1") if LabelsInGameCode::LABELS.include?("wScore")
      end
    end
  end

  def test_a_name_the_game_works_out_is_refused
    refused("a played name", /`offset`/) do
      n = 0
      game_loop do
        n += 1
        n += LabelsInGameCode::LABELS.offset(n)
      end
    end
  end
end
