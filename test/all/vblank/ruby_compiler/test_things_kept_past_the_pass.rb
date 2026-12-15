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

  # The copy keeps a field of fractions as the pool kept it.
  def test_a_kept_thing_with_fractions_in_its_fields_read_after_it_left
    agrees("kept floater removed at y 3, its sink read after", reads: %i[n ky ks], passes: 8, on: COMPILER) do
      TestThingsKeptPastThePass.drawn_screen(self)
      floaters = Array.new(capacity: 1)
      kept = nil
      n = 0
      ky = -1
      ks = -1
      game_loop do
        n += 1
        floaters << KeptFloater.new(n * 10, 0, 0.75) if floaters.empty?
        floaters.each { |floater| kept = floater if kept.nil? }
        floaters.each { |floater| floater.y += 1 }
        floaters.delete_if { |floater| floater.y > 2 }
        unless kept.nil?
          kept.sink += 0.25
          ky = kept.y
          ks = (kept.sink * 100).to_i
        end
      end
    end
  end

  # The copy keeps a field that holds a whole number beside a fraction as it was given, with its
  # byte: the thing that left is read as the Integer or the Float it held.
  def test_a_kept_thing_whose_field_holds_a_whole_number_beside_a_fraction_read_after_it_left
    agrees("kept floater removed at y 3, its sink 3 then 0.5, read after", reads: %i[n ky halves wholes rounded], passes: 10, on: COMPILER) do
      TestThingsKeptPastThePass.drawn_screen(self)
      floaters = Array.new(capacity: 1)
      kept = nil
      n = 0
      ky = -1
      halves = wholes = rounded = 0
      game_loop do
        n += 1
        floaters << KeptFloater.new(n * 10, 0, 0.75) if floaters.empty?
        floaters.each { |floater| kept = floater if kept.nil? }
        floaters.each do |floater|
          floater.y += 1
          floater.sink = floater.y.odd? ? 3 : 0.5
        end
        floaters.delete_if { |floater| floater.y > 2 }
        unless kept.nil?
          ky = kept.y
          halves += 1 if kept.sink == 0.5
          wholes += 1 if kept.sink == 3
          rounded += 1 if kept.sink / 4 == 0
        end
      end
    end
  end

  # A write to the field of a thing that left, a whole number or a fraction, is read back as given.
  def test_a_kept_thing_whose_mixed_field_is_written_after_it_left
    agrees("kept floater removed, its sink set to 3 then 0.5 after", reads: %i[n halves wholes rounded], passes: 10, on: COMPILER) do
      TestThingsKeptPastThePass.drawn_screen(self)
      floaters = Array.new(capacity: 1)
      kept = nil
      n = 0
      halves = wholes = rounded = 0
      game_loop do
        n += 1
        floaters << KeptFloater.new(n * 10, 0, 0.75) if floaters.empty?
        floaters.each { |floater| kept = floater if kept.nil? }
        floaters.each do |floater|
          floater.y += 1
          floater.sink = floater.y.odd? ? 3 : 0.5
        end
        floaters.delete_if { |floater| floater.y > 2 }
        unless kept.nil?
          kept.sink = n.odd? ? 3 : 0.5
          halves += 1 if kept.sink == 0.5
          wholes += 1 if kept.sink == 3
          rounded += 1 if kept.sink / 4 == 0
        end
      end
    end
  end

  # Two places hold one thing, as Ruby's two names do. It leaves, one writes a field of it, and
  # the other reads what was written.
  def test_two_places_holding_one_thing_that_left_share_it
    agrees("two locals hold one drop, it is removed, one adds to x, the other reads", reads: %i[n ax bx], passes: 8, on: COMPILER) do
      TestThingsKeptPastThePass.drawn_screen(self)
      drops = Array.new(capacity: 1)
      first = nil
      second = nil
      n = 0
      ax = -1
      bx = -1
      game_loop do
        n += 1
        drops << KeptDrop.new(n * 10, 0, 1) if drops.empty?
        drops.each { |drop| first = drop if first.nil? }
        drops.each { |drop| second = drop if second.nil? }
        drops.each { |drop| drop.y += drop.speed }
        drops.delete_if { |drop| drop.y > 2 }
        unless first.nil?
          first.x += 5
          ax = first.x
          bx = second.x
        end
      end
    end
  end

  # A second thing leaves while the first is still held: each has its own copy.
  def test_two_things_that_left_are_each_held
    agrees("first holds the drop of pass 1, second the drop of pass 4", reads: %i[n ax bx], passes: 10, on: COMPILER) do
      TestThingsKeptPastThePass.drawn_screen(self)
      drops = Array.new(capacity: 1)
      first = nil
      second = nil
      n = 0
      ax = -1
      bx = -1
      game_loop do
        n += 1
        drops << KeptDrop.new(n * 10, 0, 1) if drops.empty?
        drops.each { |drop| first = drop if first.nil? }
        drops.each { |drop| second = drop if n > 3 }
        drops.each { |drop| drop.y += drop.speed }
        drops.delete_if { |drop| drop.y > 2 }
        unless second.nil?
          ax = first.x
          bx = second.x
        end
      end
    end
  end
end
