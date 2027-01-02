# frozen_string_literal: true

require "stringio"

# What a walk that can add costs beside one that cannot, for each console's own cost test: a walk of
# an Array drawn as sprites whose body can add to the Array reads the link to the next thing after
# the body.
module WalkThatAddsCostGames
  Spot = Struct.new(:x, :y, :step) { drawn_as :drop }

  # The things each walk goes over.
  THINGS = 20

  # The cycles a pass of the game takes on +console+, in the console's +frame_cycles+ a frame.
  #
  # The walk's body moves each thing and tests it. Where +adds+, the line under the test adds one
  # more, which this game never does (the test fails for every thing), and elsewhere it counts, so
  # the two walks run the same lines of the body and differ only in whether the walk has to reach
  # what is added.
  def self.cycles_a_pass(console, frame_cycles, adds:)
    rom = VBlank.build("WALKADD", console: console, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image(:drop, "#" => :white) { (["#" * 8] * 8).join("\n") }
      spots = Array.new(capacity: 24)
      never = 0
      n = 0
      game_loop do
        n += 1
        spots << Spot.new(n, 4, 1) if spots.size < THINGS
        if adds
          spots.each do |spot|
            spot.x += spot.step
            spots << Spot.new(1, 1, 1) if spot.x < 0
          end
        else
          spots.each do |spot|
            spot.x += spot.step
            never += 1 if spot.x < 0
          end
        end
      end
    end
    rom.profile(out: StringIO.new, settle: 30, frames: 30).game.sum(&:share) * frame_cycles
  end

  # What each thing of the walk that can add costs beyond one of the walk that cannot.
  def self.extra_a_thing(console, frame_cycles)
    (cycles_a_pass(console, frame_cycles, adds: true) - cycles_a_pass(console, frame_cycles, adds: false)) / THINGS
  end
end
