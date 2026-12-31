# frozen_string_literal: true

require "test_helper"
require "stringio"

# `fetch` of an Array of records, of sprites and of objects the game adds, with a value and with a
# block, on the Advance's cartridge against the interpreter.
class TestArrayFetchCartridge < Minitest::Test
  FetchedModel = Data.define(:speed, :size)
  FetchedShot = Struct.new(:x, :y)
  FETCHED_MODELS = [FetchedModel.new(speed: 2, size: 5), FetchedModel.new(speed: 3, size: 6), FetchedModel.new(speed: 4, size: 7)].freeze

  def test_a_cartridge_answers_what_the_interpreter_does
    rom = VBlank.build("FETCH", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      foes = [sprite(:square, at: [0, 0]), sprite(:square, at: [20, 0]), sprite(:square, at: [40, 0])].freeze
      shots = [FetchedShot.new(1, 2)]
      i = n = records = sprites = added = 0
      game_loop do
        n += 1
        i = (i + 1) % 5
        shots << FetchedShot.new(n, 5) if n < 3
        records = (records * 3) + FETCHED_MODELS.fetch(i - 3, FETCHED_MODELS[1]).speed
        records += FETCHED_MODELS.fetch(i) { |at| FETCHED_MODELS[at % 3] }.size
        records &= 0xFFFFFF
        foes.fetch(i, foes[n % 3]).x += 1
        foes.fetch(i) { |at| foes[at % 2] }.x += 2
        foes.fetch(1, foes[n % 3]).x += 1
        sprites = (foes[0].x * 10_000) + (foes[1].x * 100) + foes[2].x
        added = (added * 3) + shots.fetch(i, shots[0]).x + shots.fetch(i) { |at| shots[at % 2] }.y
        added &= 0xFFFFFF
        halt if n == 12
      end
    end
    played = Reference.new.run(rom.source_program, frames: 60)
    cartridge = VBlank::Diagnostics::Verifier.new(rom, frames: 60, vars: rom.var_addresses)
    names = %i[n records sprites added]

    assert_equal 12, played[:n]
    assert_equal(names.map { |name| played[name] }, names.map { |name| cartridge.var(name) })
  end
end
