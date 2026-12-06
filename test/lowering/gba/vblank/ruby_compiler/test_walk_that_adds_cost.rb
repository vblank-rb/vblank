# frozen_string_literal: true

require "test_helper"
require "stringio"
require "all/vblank/ruby_compiler/test_drawn_arrays"

# A walk of an Array drawn as sprites reaches a thing its body adds, as Ruby's walk does (Pool#each, `reach_pushed:`):
# the cartridge plays it as the interpreter does, and the walk costs a few instructions a thing more than the same
# walk where nothing adds, never the walk's whole stepping.
class TestWalkThatAddsCost < Minitest::Test
  CostSpot = Struct.new(:x, :y, :step) { drawn_as :drop }

  THINGS = 20

  def test_a_cartridge_reaches_what_the_walk_adds_as_the_interpreter_does
    rom = built(:adds) do |spots, n|
      spots << CostSpot.new(1, 1, 1) if n == 1
      spots.each do |spot|
        spot.x += spot.step
        spots << CostSpot.new(spot.x, 1, 1) if spots.size < 6
      end
    end
    played = Reference.new.run(rom.source_program, frames: 60)
    cartridge = VBlank::Diagnostics::Verifier.new(rom, frames: 30, vars: rom.var_addresses)

    assert_operator played[:count], :>, 0
    assert_equal [played[:n], played[:count]], [cartridge.var(:n), cartridge.var(:count)]
  end

  # Measured with 20 things walked each pass: the walk where the body can add costs 3 instructions a thing over the
  # one where it cannot (a link read after the body, and the newest thing noted); the same walk stepped as an
  # ordinary loop cost 67. The bound is 5.
  def test_the_walk_that_can_add_costs_a_few_instructions_a_thing_more
    plain = profiled(adds: false)
    with_add = profiled(adds: true)

    assert_operator with_add - plain, :<=, 5 * THINGS
  end

  private

  def built(label, &body)
    VBlank.build("WALK#{label.upcase}", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: StringIO.new) do
      TestDrawnArrays.drawn_screen(self)
      spots = Array.new(capacity: 8)
      n = 0
      count = 0
      game_loop do
        n += 1
        body.call(spots, n) # rubocop:disable Performance/RedundantBlockCall -- game code, where `yield` is not the test's
        count += spots.size
        halt if n == 20
      end
    end
  end

  # The walk's body moves each thing; where +adds+, it may also add one more, which this game never does (the test
  # `spot.x < 0` fails for every thing), so the same things are walked and only the way the walk is stepped differs.
  def profiled(adds:)
    rom = VBlank.build("WALKADD", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: StringIO.new) do
      TestDrawnArrays.drawn_screen(self)
      spots = Array.new(capacity: 24)
      n = 0
      game_loop do
        n += 1
        spots << CostSpot.new(n, 4, 1) if spots.size < 20
        if adds
          spots.each do |spot|
            spot.x += spot.step
            spots << CostSpot.new(1, 1, 1) if spot.x < 0
          end
        else
          spots.each { |spot| spot.x += spot.step }
        end
      end
    end
    VBlank::Diagnostics::Profiler.run(rom, frames: 60, picture: false).samples_per_frame
  end
end
