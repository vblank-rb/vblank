# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# What the check for a crowded row of the screen (IR::Guardrails::Checks::CrowdedSpriteRows) costs a
# build, counted as reads of the program rather than in seconds: it reads the whole program a
# fixed number of times however much the game holds, and its count of what shows together reads no
# line of the program a second time.
class TestCrowdedRowsBuildCost < Minitest::Test
  include CompiledProgram

  def test_the_reads_of_the_whole_program_do_not_grow_with_the_game
    small = walks_of_the_check(crowded_game(scenes: 1, lines: 2, sprites: 12))
    big = walks_of_the_check(crowded_game(scenes: 4, lines: 8, sprites: 30))

    assert_equal small, big
  end

  def test_asking_again_what_shows_together_reads_no_statement_again
    program = program_of(crowded_game(scenes: 2, lines: 4, sprites: 12))
    names = program.walk.select { |node| node.kind == :object }.map(&:name)
    shown = VBlank::IR::ShownTogether.new(program)
    first = shown.largest(names) { 1 }

    walks = 0
    program.walk.to_a.each do |node|
      node.define_singleton_method(:walk) do |&block|
        walks += 1
        super(&block)
      end
    end

    assert_equal first, shown.largest(names) { 1 }
    assert_equal 0, walks
  end

  private

  # Sprites on one row of the Game Boy Color, which draws 10 there, and lines of words in scenes.
  def crowded_game(scenes:, lines:, sprites:)
    proc do
      screen :tiled
      image(:block, "#" => :red) { Array.new(8) { "########" }.join("\n") }
      sprites.times { |i| sprite :"block#{i}", image: :block, at: [(i * 9) % 152, 40] }
      scenes.times do |number|
        scene :"part#{number}" do
          lines.times { |line| draw_text "AB", 0, 8 * line, :white }
        end
      end
      part = :part0
      game_loop do
        call part
        part = :part0 if pressed(:a)
      end
    end
  end

  private def program_of(game) = compiled_game(options: VBlank::Cartridge::Options.new(console: :gbc), &game).program

  # How often the check reads the whole program, and it does find the row.
  private def walks_of_the_check(game)
    program = program_of(game)
    walks = 0
    program.define_singleton_method(:walk) do |&block|
      walks += 1
      super(&block)
    end
    found = VBlank::IR::Guardrails::Checks::CrowdedSpriteRows.new.detect(program)

    refute_empty found
    walks
  end
end
