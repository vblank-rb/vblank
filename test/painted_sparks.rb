# frozen_string_literal: true

require "vblank"

# A shower of sparks painted into the screen each frame: examples/sparks.rb as it was before its
# sparks became sprites, kept for the tests that ask about a painted game that is busy every frame.
# A spark is taken on a frame into a fixed number of slots, falls, and is drawn as a two by two
# yellow dot on a screen cleared black, so the whole picture is the game's own drawing.
module PaintedSparks
  SLOTS = 32 # sparks alive at once; when all are up, the oldest makes room for the new one

  # One spark: where it is and how fast it falls. Its speed is 1 to 6, so a byte holds it.
  Spark = Struct.new(:x, :y, :vy) do
    narrow vy: :byte
  end

  # Each spark is kept in a room set aside before the game starts. A spark taken out keeps its
  # place there until the pass ends, so a pass needs one place more than the Array holds.
  GAME = VBlank.game("SPARKS", consoles: %i[gba snes genesis ps1 dos gbc], rooms: { Spark => SLOTS + 1 }) do
    screen :bitmap
    random = Random.new(0x5EED) # a fixed stream, so every run is the same run

    sparks = Array.new(capacity: SLOTS)
    # A screen of 200 rows or more has further to fall, so its sparks fall twice as fast.
    pace = screen_height / 100

    game_loop do
      clear_screen :black
      # One new spark a frame, at a random column, falling at one of three speeds.
      sparks.shift if sparks.size == SLOTS
      sparks << Spark.new(random.rand(0..(screen_width - 2)), 0, random.rand(1..3) * pace)
      # One walk does it all: move each spark, draw it, and take it out once it is off the
      # bottom, which gives its slot back. The block's last line is the test `delete_if` asks.
      sparks.delete_if do |s|
        s.y += s.vy
        draw_rect_at s.x, s.y, 2, 2, :yellow
        s.y >= screen_height
      end
    end
  end
end
