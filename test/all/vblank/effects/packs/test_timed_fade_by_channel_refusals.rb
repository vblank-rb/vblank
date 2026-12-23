# frozen_string_literal: true

require "test_helper"

# What `fade_out`, `fade_in` and `flash_screen` refuse beside `by_channel:`.
class TestTimedFadeByChannelRefusals < Minitest::Test
  private def built(console: :gbc, &block)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    builder.instance_eval do
      screen :tiled
      image :brick, width: 8, height: 8, data: Array.new(64, :red)
      tiles :ground, "#" => :brick
      background :field, tiles: :ground, map: ["#" * 32] * 32
      layers :field, :ui
      pass = var :pass, 0
      game_loop do
        pass += 1
        instance_exec(pass, &block)
      end
    end
    builder.finalize_program
    builder
  end

  private def assert_refused(*phrases, &block)
    error = assert_raises(ArgumentError) { built(&block) }
    phrases.each { |phrase| assert_includes error.message, phrase }
  end

  def test_another_colour_than_black_or_white_is_refused
    assert_refused("black or white") { |_| fade_out :red, by_channel: true }
    assert_refused("black or white") { |_| flash_screen :red, by_channel: true }
    assert_refused("black or white") { |_| fade_in :red, by_channel: true }
  end

  def test_a_place_to_hold_the_fade_to_is_refused_in_either_order
    assert_refused("by_channel", "under:") { |_| fade_out :white, under: :ui, by_channel: true }
    assert_refused("by_channel", "inside:") { |_| flash_screen :white, inside: [0, 0, 8, 8], by_channel: true }
    assert_refused("by_channel", "outside:") do |_|
      fade_out :white, outside: [0, 0, 8, 8]
      flash_screen :white, by_channel: true
    end
    assert_refused("by_channel", "under:") do |_|
      fade_out :white, by_channel: true
      fade_out :black, under: :ui
    end
  end

  def test_by_channel_takes_true_or_false
    assert_refused("true or false") { |_| fade_out :white, by_channel: nil }
    assert_refused("true or false") { |_| flash_screen :white, by_channel: 1 }
    assert_refused("true or false") { |_| fade_in :white, by_channel: 1 }
  end

  def test_a_bare_fade_in_takes_no_by_channel
    [true, false].each do |asked|
      assert_refused("only with a color") do |_|
        fade_out :white, by_channel: true
        fade_in by_channel: asked
      end
    end
  end

  # The look is not guessed: where a color fades by channel anywhere, a `fade_in` that names it
  # says which.
  def test_a_fade_in_that_names_a_color_faded_by_channel_says_which_look
    assert_refused("gives no `by_channel:`", ":white") do |_|
      fade_out :white, by_channel: true
      fade_in :white
    end
    assert_refused("gives no `by_channel:`", ":black") do |_|
      fade_in :black
      flash_screen :black, by_channel: true
    end
  end

  def test_the_refusal_of_a_fade_in_with_no_look_names_the_game_line
    line = __LINE__ + 4
    error = assert_raises(ArgumentError) do
      built do |_|
        fade_out :white, by_channel: true
        fade_in :white
      end
    end

    assert_includes error.message, "test_timed_fade_by_channel_refusals.rb:#{line}"
    refute_includes error.message, "screen_fade.rb"
  end

  # Which look a fade has is settled while the game is built, so a value the game works out is
  # refused, at the line that gave it.
  private def assert_refused_at(line, &block)
    error = assert_raises(ArgumentError, VBlank::BuildError) { built(&block) }

    assert_includes error.message, "written in the game"
    assert_includes error.message, "test_timed_fade_by_channel_refusals.rb:#{line}"
    refute_includes error.message, "screen_fade.rb"
  end

  def test_by_channel_worked_out_by_the_game_is_refused_at_the_game_line
    line = __LINE__ + 1
    assert_refused_at(line) { |pass| fade_out :white, by_channel: pass > 3 }
    line = __LINE__ + 1
    assert_refused_at(line) { |pass| flash_screen :white, by_channel: pass > 3 }
    line = __LINE__ + 1
    assert_refused_at(line) { |pass| fade_in :white, by_channel: pass > 3 }
  end

  def test_a_fade_in_that_names_a_color_is_taken_where_it_says_its_look_or_the_color_has_one
    built do |_|
      fade_out :white, by_channel: true
      fade_in :white, by_channel: false
      fade_in :white, by_channel: true
      fade_in :black
    end
  end

  def test_a_console_refusal_and_a_warning_name_the_game_line_of_a_timed_fade
    program = VBlank.game("FADE", consoles: [:gba]) do
      screen :tiled
      image :brick, width: 8, height: 8, data: Array.new(64, :red)
      tiles :ground, "#" => :brick
      background :field, tiles: :ground, map: ["#" * 32] * 32
      pass = 0
      game_loop do
        pass += 1
        fade_out :white, by_channel: true if pass == 2
      end
    end.program(console: :gba)
    findings = VBlank::IR::ProgramChecks.findings_for!(program).findings
    text = findings.map { |found| "#{found.message} #{found.node.source if found.node.respond_to?(:source)}" }

    assert_equal 2, text.length, text.join("\n")
    text.each { |line| assert_match(/test_timed_fade_by_channel_refusals\.rb:\d+/, line) }
  end

  def test_a_console_that_does_not_make_it_yet_says_so
    %i[gba snes genesis ps1 dos].each do |console|
      program = VBlank.game("FADE", consoles: [console]) do
        screen :tiled
        image :brick, width: 8, height: 8, data: Array.new(64, :red)
        tiles :ground, "#" => :brick
        background :field, tiles: :ground, map: ["#" * 32] * 32
        pass = 0
        game_loop do
          pass += 1
          fade_out :white, by_channel: true if pass == 2
        end
      end.program(console: console)
      error = assert_raises(VBlank::IR::Guardrails::ValidationError, console.to_s) do
        VBlank::IR::ProgramChecks.findings_for!(program).raise_on_error!
      end
      assert_includes error.message, "does not make that yet", console.to_s
      assert_includes error.message, "by_channel", console.to_s
      assert_includes error.message, "test_timed_fade_by_channel_refusals.rb:", console.to_s
      refute_includes error.message, "screen_fade.rb", console.to_s
      refute_includes error.message, "`by:`", console.to_s
      refute_includes error.message, "`back_by:`", console.to_s
    end
  end
end
