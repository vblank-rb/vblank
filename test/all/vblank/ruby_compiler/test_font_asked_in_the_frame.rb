# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that finds a font by name each time it centres a line of words.
class WordCentrer
  def initialize(font) = @font = font

  def left_of(words) = (240 - font.text_width(words)) / 2

  def font = VBlank::Graphics::Fonts.get(@font)
end

# `Fonts.get` and the font's measures in per-frame code, as Ruby answers them.
class TestFontAskedInTheFrame < Minitest::Test
  include RubyAnswers

  def test_a_font_found_by_name_and_measured_in_the_frame
    agrees("Fonts.get", reads: %i[left wide], passes: 2, on: COMPILER) do
      left = wide = 0
      centrer = WordCentrer.new(VBlank::Graphics::Fonts.names.first)
      game_loop do
        left = centrer.left_of("HELLO")
        wide = VBlank::Graphics::Fonts.get(VBlank::Graphics::Fonts.names.first).text_width("AB")
      end
    end
  end
end
