# frozen_string_literal: true

require "vblank"

# The short tunes that play once, at the end of a game.
module Tunes
  Score = VBlank::Audio::Score

  # A quarter note is 24 ticks long.
  def self.line(tempo, ticks, keys)
    notes = keys.each_with_index.map { |key, i| Score::Note.new(at: i * ticks, key: key, length: ticks) }
    Score.new(tempo: tempo, parts: [Score::Part.new(volume: 12, notes: notes)])
  end
  private_class_method :line

  GLAD = line(140, 12, %i[C4 E4 G4 C5 G4 C5 E5])
  SAD = line(100, 24, %i[E4 D4 C4 A3])
end
