# frozen_string_literal: true

require "vblank"
require_relative "art/piece_art"
require_relative "art/title_art"

# The first screen, where you pick how far ahead the computer looks.
class Title < VBlank::Scene
  LEVELS = %w[EASY NORMAL HARD].freeze
  NORMAL = 1

  attr_reader :level

  def initialize
    TitleArt.picture(screen_width, screen_height).put_up self, :title
    @level = NORMAL
    @chosen = false
    @menu_x = (screen_width - text_width("NORMAL")) / 2
    @menu_y = screen_height - (screen_height / 10) - 32
  end

  def update
    play_song :welcome
    menu :levels, at: [@menu_x, @menu_y], starts_on: NORMAL, color: :gray, picked: :white do |m|
      LEVELS.each_with_index { |name, i| m.item(name) { choose i } }
    end
  end

  def chosen? = @chosen

  def arrive
    @chosen = false
  end

  private

  def choose(level)
    @level = level
    @chosen = true
  end
end
