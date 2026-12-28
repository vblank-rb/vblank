# frozen_string_literal: true

require "test_helper"
require "differential"

# A sprite a scene shows and never changes is written to the console once, not on every pass. The
# compiler walks a scene's body each pass, so a sprite written there, even inside `once`, must still
# be known as still when no number of it ever changes. The same of a sprite whose line has always
# run by the end of the first pass, wherever it is: it starts shown, and nothing shows it later.
class TestStillSpritesInAScene < Minitest::Test
  include Differential

  TITLE_SPRITES = VBlank::Messages::MadeNames.make(:scene_sprites, scene: :title)
  STILL_SPRITES = VBlank::Messages::MadeNames.make(:still_sprites)
  YELLOW = VBlank::Graphics::Color.rgb(31, 31, 0)

  private def sizes_of(&game)
    program = VBlank.game("STILL", consoles: %i[gba], &game).program(console: :gba)
    assemble_rom(program, name: "STILL").built.placement.sizes
  end

  private def title_with(letters, shown_in_once:)
    proc do
      screen :tiled
      letters.times { |i| image :"letter#{i}", width: 16, height: 16, data: Array.new(256, YELLOW) }
      state = 0
      scene :title do
        if shown_in_once
          once { letters.times { |i| sprite(:"letter#{i}", at: [(i * 16) + 8, 40]) } }
        else
          letters.times { |i| sprite(:"letter#{i}", at: [(i * 16) + 8, 40]) }
        end
        state = 1 if pressed(:start)
      end
      scene(:playing) { clear_screen :black }
      game_loop { call({ 0 => :title, 1 => :playing }, number: state) }
    end
  end

  # A title whose sprites a `func`, or a block around their lines, makes. It is the scene up first,
  # but where +first+ is false.
  private def title_made_by(way, first: true)
    proc do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      layers :back, :front
      state = first ? 0 : 1
      func(:letters) { 4.times { |at| sprite :dot, at: [20 + (at * 16), 40] } }
      scene :title do
        case way
        when :func then call :letters
        when :once_func then once { call :letters }
        when :layer then layer(:front) { 4.times { |at| sprite :dot, at: [20 + (at * 16), 40] } }
        when :inside then inside(0, 0, 240, 160) { 4.times { |at| sprite :dot, at: [20 + (at * 16), 40] } }
        when :repeat then repeat(2) { 4.times { |at| sprite :dot, at: [20 + (at * 16), 40] } }
        end
      end
      scene(:playing) { clear_screen :black }
      game_loop do
        state = 1 - state if pressed(:start)
        call({ 0 => :title, 1 => :playing }, number: state)
      end
    end
  end

  # A game with no scenes, whose sprites a `func`, or a block around their lines, makes.
  private def loop_with_sprites_made_by(way)
    proc do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      layers :back, :front
      pass = 0
      func(:row) { 4.times { |at| sprite :dot, at: [20 + (at * 16), 40] } }
      func(:rows) { call :row }
      call :rows if way == :setup
      game_loop do
        pass += 1
        case way
        when :func then call :rows
        when :each_frame then once_a_frame { call :row }
        when :late_func then call :rows if pass == 5
        when :once then once { 4.times { |at| sprite :dot, at: [20 + (at * 16), 40] } }
        when :once_func then once { call :row }
        when :layer then layer(:front) { 4.times { |at| sprite :dot, at: [20 + (at * 16), 40] } }
        when :repeat then repeat(1) { 4.times { |at| sprite :dot, at: [20 + (at * 16), 40] } }
        end
      end
    end
  end

  def test_sprites_always_made_by_a_titles_first_pass_cost_no_routine_every_pass
    %i[func once_func layer inside repeat].each do |way|
      refute sizes_of(&title_made_by(way)).key?(TITLE_SPRITES), way.to_s
      assert sizes_of(&title_made_by(way)).key?(STILL_SPRITES), way.to_s
    end
  end

  # A scene shows the sprites of its own lines only while it is up: what counts is its first pass.
  def test_sprites_always_made_by_a_later_scenes_first_pass_cost_no_routine_every_pass
    %i[layer inside repeat].each do |way|
      refute sizes_of(&title_made_by(way, first: false)).key?(TITLE_SPRITES), way.to_s
    end
  end

  def test_sprites_always_made_by_the_loops_first_pass_are_still
    %i[setup func each_frame once once_func layer repeat].each do |way|
      assert sizes_of(&loop_with_sprites_made_by(way)).key?(STILL_SPRITES), way.to_s
    end
    refute sizes_of(&loop_with_sprites_made_by(:late_func)).key?(STILL_SPRITES)
  end

  def test_sprites_shown_once_in_a_title_cost_no_routine_every_pass
    refute sizes_of(&title_with(4, shown_in_once: true)).key?(TITLE_SPRITES)
  end

  def test_sprites_written_in_a_title_and_never_changed_cost_no_routine_every_pass
    refute sizes_of(&title_with(4, shown_in_once: false)).key?(TITLE_SPRITES)
  end
end
