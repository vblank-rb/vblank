# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A drop drawn as a sprite at its x and y.
KeptDrop = Struct.new(:x, :y, :speed) { drawn_as :drop }

# A floater that sinks by a fraction of a pixel a pass.
KeptFloater = Struct.new(:x, :y, :sink) { drawn_as :drop }

# A thing of an Array of Structs drawn as sprites, kept in a local above the loop, so it is read
# on passes after the one that kept it. Ruby keeps the object: its fields are what the game left
# in them, even once the Array let it go and its place in the Array was given to another thing.
class TestThingsKeptPastThePass < Minitest::Test
  include RubyAnswers

  def self.drawn_screen(game)
    game.instance_eval do
      screen :tiled
      image(:drop, "#" => :white) { Minitest::Test::SOLID_TILE }
    end
  end

  # The Array only gains things, so the thing's place in the Array is its own for good.
  def test_a_kept_thing_read_after_more_things_are_added
    agrees("kept = the drop at x 20, read as drops are added", reads: %i[n kx ky], passes: 8, on: COMPILER) do
      TestThingsKeptPastThePass.drawn_screen(self)
      drops = Array.new(capacity: 6)
      kept = nil
      n = 0
      kx = -1
      ky = -1
      game_loop do
        n += 1
        drops << KeptDrop.new(n * 10, 0, 1) if n <= 5
        drops.each { |drop| drop.y += drop.speed }
        drops.each { |drop| kept = drop if drop.x == 20 }
        unless kept.nil?
          kept.y += 3
          kx = kept.x
          ky = kept.y
        end
      end
    end
  end

  # The kept thing leaves the Array and another thing takes its place: Ruby still has the thing that
  # left, with the fields it had, so the game reads those and not the new thing's.
  def test_a_kept_thing_read_after_it_was_removed_and_its_place_reused
    agrees("kept drop removed at y 4, another added in its place", reads: %i[n kx ky live], passes: 10, on: COMPILER) do
      TestThingsKeptPastThePass.drawn_screen(self)
      drops = Array.new(capacity: 1)
      kept = nil
      n = 0
      kx = -1
      ky = -1
      live = 0
      game_loop do
        n += 1
        drops << KeptDrop.new(n * 10, 0, 1) if drops.empty?
        drops.each { |drop| kept = drop if kept.nil? }
        drops.each { |drop| drop.y += drop.speed }
        drops.delete_if { |drop| drop.y > 3 }
        unless kept.nil?
          kept.x += 1
          kx = kept.x
          ky = kept.y
        end
        live = drops.size
      end
    end
  end

  # The place is given another thing after the first left, and the first is not read again.
  def test_a_kept_thing_given_another_after_the_first_left
    agrees("kept = the newest drop each time one is added", reads: %i[n kx ky], passes: 12, on: COMPILER) do
      TestThingsKeptPastThePass.drawn_screen(self)
      drops = Array.new(capacity: 2)
      kept = nil
      n = 0
      kx = -1
      ky = -1
      game_loop do
        n += 1
        drops << KeptDrop.new(n * 10, 0, 2) if n % 4 == 1
        drops.each { |drop| kept = drop if drop.x == (n - ((n - 1) % 4)) * 10 }
        drops.each { |drop| drop.y += drop.speed }
        drops.delete_if { |drop| drop.y > 5 }
        unless kept.nil?
          kx = kept.x
          ky = kept.y
        end
      end
    end
  end

  # Fields that hold fractions are not copied yet.
  def test_a_kept_thing_with_fractions_in_an_array_that_things_are_taken_out_of_is_refused
    refused("kept floater, delete_if", /with fractions in its fields, kept in a place that lasts past the pass/) do
      TestThingsKeptPastThePass.drawn_screen(self)
      floaters = Array.new(capacity: 2)
      kept = nil
      game_loop do
        floaters << KeptFloater.new(1, 2, 0.5) if floaters.empty?
        floaters.each { |floater| kept = floater }
        floaters.delete_if { |floater| floater.y > 3 }
      end
    end
  end
end
