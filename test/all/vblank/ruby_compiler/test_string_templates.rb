# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A String made with `#{}` from a String the game picks, which may be nil (nil interpolates as
# nothing), and one made with a number the game works out in it.
class TestStringTemplates < Minitest::Test
  include RubyAnswers

  def test_a_picked_string_that_may_be_nil_interpolates_as_nothing
    agrees("\"Hi #{name}\" where name may be nil", reads: %i[hp bobs bares sizes drawn], passes: 9) do
      screen :bitmap
      hp = 0
      bobs = bares = sizes = drawn = 0
      game_loop do
        hp += 1
        name = hp % 3 == 0 ? nil : (hp.odd? ? "BOB" : "AL")
        greeting = "Hi #{name}!"
        bobs += 1 if greeting == "Hi BOB!"
        bares += 1 if greeting == "Hi !"
        sizes += greeting.size
        draw_text greeting, 10, 10, :white
        drawn += 1
      end
    end
  end

  def test_nil_alone_in_a_template_is_empty
    agrees("\"#{name}\" where name may be nil", reads: %i[hp empties longs], passes: 8) do
      hp = 0
      empties = longs = 0
      game_loop do
        hp += 1
        name = hp.even? ? nil : "LONG"
        text = "#{name}"
        empties += 1 if text == ""
        longs += text.size
      end
    end
  end
end
