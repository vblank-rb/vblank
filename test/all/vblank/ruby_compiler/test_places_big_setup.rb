# frozen_string_literal: true

require "test_helper"

# A struct the game changes, and the list of Contacts it is one of.
PlacesBigContact = Struct.new(:hits)

# One of many objects setup made, the last of which holds the Contact.
class PlacesBigItem
  def initialize(contact) = @contact = contact
  attr_reader :contact
end

# Many more objects than a search for a part's place can look at one by one.
class PlacesBigShelf
  def initialize
    @items = Array.new(25_000) { |at| PlacesBigItem.new(at == 24_999 ? PlacesBigContact.new(0) : nil) }
  end
  attr_reader :items
end

# Where setup made more objects than the search for a part's place once stopped at (RubyCompiler::Places#path_to): a
# field of a part that no local holds, deep in them, is still found.
class TestPlacesBigSetup < Minitest::Test
  def test_a_struct_field_the_game_changes_is_found_among_many_setup_objects
    built = VBlank.game("BIG", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      shelf = PlacesBigShelf.new
      game_loop do
        shelf.items.last.contact.hits += 1
      end
    end

    assert built.program
  end
end
