# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A scene that hands a picked value and a picked name to its verbs, a part it holds, and an Array of
# Structs it walks, or the same written out in `if`s. +picked+ says which.
class PickedInAScene < VBlank::Scene
  # A thing with its own number, in an Array.
  Dot = Struct.new(:x, :beat)

  # A part that draws, on the scene's own verbs.
  class Counter
    def initialize(game) = @game = game

    def show(beat, picked)
      if picked
        @game.draw_number beat, 8, 16, :white, digits: beat % 4 < 2 ? 2 : 4
      elsif beat % 4 < 2
        @game.draw_number beat, 8, 16, :white, digits: 2
      else
        @game.draw_number beat, 8, 16, :white, digits: 4
      end
    end
  end

  def initialize(picked)
    @picked = picked
    @beat = 0
    @counter = Counter.new(self)
    @dots = [Dot.new(10, 0), Dot.new(20, 2)]
  end

  def update
    @beat += 1
    clear_screen :black
    draw_rect_at 0, 0, 240, 4, :green
    @counter.show(@beat, @picked)
    @picked ? show_picked : show_written
    @dots.each { |dot| dot.beat += 1 }
  end

  def show_picked
    beep(@beat == 2 || @beat == 9 ? 440 : 880) if @beat < 10
    draw_number 7, 8, 24, :white, digits: 3, leading_zeros: @beat % 4 < 2
    draw_rect_at 8, 40, 8, 8, (@beat % 4 < 2 ? :red : :white)
    flash_screen :red, frames: @beat % 2 == 0 ? 2 : 20 if @beat == 12
    @dots.each { |dot| draw_rect_at dot.x, 56, 4, 4, (dot.beat % 4 < 2 ? :red : :white) }
    @dots.each { |dot| draw_number dot.beat, dot.x, 64, :white, digits: dot.beat % 4 < 2 ? 2 : 4 }
  end

  def show_written
    if @beat < 10
      if @beat == 2 || @beat == 9
        beep 440
      else
        beep 880
      end
    end
    if @beat % 4 < 2
      draw_number 7, 8, 24, :white, digits: 3, leading_zeros: true
      draw_rect_at 8, 40, 8, 8, :red
    else
      draw_number 7, 8, 24, :white, digits: 3, leading_zeros: false
      draw_rect_at 8, 40, 8, 8, :white
    end
    if @beat == 12
      if @beat % 2 == 0
        flash_screen :red, frames: 2
      else
        flash_screen :red, frames: 20
      end
    end
    @dots.each do |dot|
      if dot.beat % 4 < 2
        draw_rect_at dot.x, 56, 4, 4, :red
      else
        draw_rect_at dot.x, 56, 4, 4, :white
      end
    end
    @dots.each do |dot|
      if dot.beat % 4 < 2
        draw_number dot.beat, dot.x, 64, :white, digits: 2
      else
        draw_number dot.beat, dot.x, 64, :white, digits: 4
      end
    end
  end
end

# A number, a word, a flag or a setting the game picks while it runs (`beep(up ? 440 : 880)`,
# `leading_zeros: up`) and hands to a verb where only one written in the program goes. The verb
# does what it does in the same game with an `if` that writes each value out, which is the answer
# key of every case here. test_names_picked_while_the_game_runs.rb holds the names.
class TestValuesPickedWhileTheGameRuns < Minitest::Test
  include RubyAnswers

  # The passes each pair of games is run for: some that end where the first value is picked and
  # some where the second is, early and late in what an effect of some frames does.
  PASS_COUNTS = [3, 5, 13, 15].freeze

  # What a player sees and hears.
  private def seen_and_heard(game)
    program = built_program(:compiled, &game)
    PASS_COUNTS.map do |passes|
      player = game_player
      player.run(program, frames: passes)
      [player.screen.shown, player.audio.dup]
    end
  end

  # +n+ counts the passes, and the first value is picked in two passes of four.
  private def playing(line, one, two, picked:)
    proc do
      screen :bitmap
      enable_sound
      n = 0
      game_loop do
        n += 1
        up = n % 4 < 2
        clear_screen :black
        draw_rect_at 0, 0, 240, 4, :green
        if picked
          instance_exec(up ? one : two, n, &line)
        elsif up
          instance_exec(one, n, &line)
        else
          instance_exec(two, n, &line)
        end
      end
    end
  end

  private def assert_picks_as_written(one, two, &line)
    written = seen_and_heard(playing(line, one, two, picked: false))

    refute_equal seen_and_heard(playing(line, one, one, picked: false)), written, "this case cannot tell the two values apart"
    assert_equal written, seen_and_heard(playing(line, one, two, picked: true))
  end

  # On two passes, neither one a run ends on: the PlayStation holds a pass's sound to the pass's
  # end.
  def test_a_pitch = assert_picks_as_written(440, 880) { |hz, n| beep hz if n == 2 || n == 9 }

  def test_a_drum_that_rattles
    assert_picks_as_written(true, false) { |rattle, n| noise metallic: rattle if n == 2 || n == 9 }
  end

  def test_digits_of_a_number = assert_picks_as_written(2, 4) { |digits, n| draw_number n, 8, 8, :white, digits: digits }

  def test_digits_of_words = assert_picks_as_written(2, 4) { |digits, n| draw_text "N #{n}", 8, 8, :white, digits: digits }

  def test_leading_zeros
    assert_picks_as_written(true, false) { |zeros, _n| draw_number 7, 8, 8, :white, digits: 3, leading_zeros: zeros }
  end

  def test_frames_of_a_fade
    assert_picks_as_written(4, 40) do |frames, n|
      clear_screen :white
      fade_out :black, frames: frames if n == 2 || n == 12
    end
  end

  def test_frames_of_a_flash = assert_picks_as_written(2, 20) { |frames, n| flash_screen :red, frames: frames if n == 2 || n == 12 }

  def test_the_frames_an_every_counts = assert_picks_as_written(2, 5) { |frames, n| every(frames) { draw_rect_at n, 30, 2, 2, :white } }

  def test_the_frames_an_after_counts = assert_picks_as_written(2, 5) { |frames, n| after(frames) { draw_rect_at n, 30, 2, 2, :white } }

  def test_an_amount_of_a_color
    assert_picks_as_written(3, 31) { |red, _n| draw_rect_at 30, 30, 8, 8, rgb(red, 0, 0) }
  end

  def test_an_amount_of_a_color_from_eight_bits
    assert_picks_as_written(24, 248) { |red, _n| draw_rect_at 30, 30, 8, 8, rgb8(red, 0, 0) }
  end

  def test_two_amounts_of_a_color
    assert_picks_as_written(3, 31) { |amount, _n| draw_rect_at 30, 30, 8, 8, rgb(amount, amount, 0) }
  end

  def test_the_end_of_a_random_range
    assert_picks_as_written(4, 90) { |high, _n| draw_rect_at rand(0..high), 30, 8, 8, :white }
  end

  def test_the_start_of_a_random_range
    assert_picks_as_written(4, 90) { |low, _n| draw_rect_at rand(low...100), 30, 8, 8, :white }
  end

  # A picked Float reaches the verb as the Float it is. 0.025 seconds is a frame and a half,
  # which rounds up to two, and the nearest fraction a game keeps is a little less than 0.025.
  def test_the_seconds_an_every_counts
    assert_picks_as_written(0.025, 0.08) { |seconds, n| every(seconds, :seconds) { draw_rect_at n, 30, 2, 2, :white } }
  end

  def test_the_seconds_an_after_counts
    assert_picks_as_written(0.025, 0.08) { |seconds, n| after(seconds, :seconds) { draw_rect_at n, 30, 2, 2, :white } }
  end

  # A game that goes from the long count to the short one: each `every` has a counter of its own,
  # which moves only in the passes that pick it, as the two written out have.
  def test_an_every_whose_count_changes_as_it_plays
    counting = lambda do |picked|
      proc do
        screen :bitmap
        n = 0
        beats = 0
        game_loop do
          n += 1
          if picked
            every(n < 40 ? 30 : 10) { beats += 1 }
          elsif n < 40
            every(30) { beats += 1 }
          else
            every(10) { beats += 1 }
          end
          clear_screen :black
          draw_rect_at beats * 4, 30, 2, 2, :white
        end
      end
    end

    [39, 41, 49, 59, 75].each do |passes|
      written, picked = [false, true].map do |how|
        player = game_player
        player.run(built_program(:compiled, &counting.call(how)), frames: passes)
        player.screen.shown
      end

      assert_equal written, picked, "after #{passes} passes"
    end
  end

  # Most games are written as scene classes, where the verbs are asked of the scene.
  def test_values_and_names_picked_in_a_scene_class
    written, picked = [false, true].map do |how|
      seen_and_heard(proc do
        screen :bitmap
        enable_sound
        play = scene PickedInAScene, how
        game_loop { play.update }
      end)
    end

    assert_equal written, picked
  end

  # A number the game works out is none the build knows, so the verb refuses it as before.
  def test_a_number_the_game_works_out_is_refused_as_before
    game = proc do
      screen :bitmap
      enable_sound
      n = 0
      game_loop do
        n += 1
        beep(n * 10)
      end
    end

    error = assert_raises(VBlank::BuildError) { built_program(:compiled, &game) }
    assert_match(/`beep`.*takes only a value that is written in the program/, error.message)
  end

  # Of the values a pick can be, one the verb refuses is named.
  def test_a_value_a_verb_does_not_take_is_named
    game = proc do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        flash_screen :red, frames: n > 3 ? 0 : 8
      end
    end

    error = assert_raises(VBlank::BuildError) { built_program(:compiled, &game) }
    assert_match(/`flash_screen` can be given 0, which it does not take/, error.message)
  end

  # One line of the game is built as one line for each mix of what it picks, so the mixes are
  # held to 64: a picked name counts as a picked value does.
  def test_a_line_of_too_many_mixes_is_refused
    nine = [1, 2, 3, 4, 5, 6, 7, 8, 9]
    eight = [1, 2, 3, 4, 5, 6, 7, 8]
    lines = {
      /`rgb` would be built as 72 lines.*\(9 x 8\), and the most is 64/ => lambda do |n|
        draw_rect_at 0, 0, 8, 8, rgb(nine[n % 9], eight[n % 8], 0)
      end,
      /`draw_number` would be built as 180 lines.*\(10 x 9 x 2\)/ => lambda do |n|
        colors = %i[red green blue white yellow cyan magenta black gray orange]
        draw_number n, 0, 0, colors[n % 10], digits: nine[n % 9], leading_zeros: n > 3
      end,
      /`beep` would be built as 80 lines.*\(5 x 4 x 4\)/ => lambda do |n|
        sounds = %i[high low blip thud score]
        duties = %i[eighth quarter half three_quarter]
        decays = %i[fast medium slow none]
        beep sounds[n % 5], duty: duties[n % 4], decay: decays[n % 4]
      end,
    }

    lines.each do |phrase, line|
      game = proc do
        screen :bitmap
        enable_sound
        n = 0
        game_loop do
          n += 1
          instance_exec(n, &line)
        end
      end

      error = assert_raises(VBlank::BuildError) { built_program(:compiled, &game) }
      assert_match phrase, error.message
    end
  end

  # 4 sounds by 4 duties by 4 decays is 64 lines. A sound, which every console plays: 64 colours in
  # one square are more than a Color holds.
  def test_a_line_of_as_many_mixes_as_the_most
    written, picked = [false, true].map do |how|
      seen_and_heard(proc do
        screen :bitmap
        enable_sound
        sounds = %i[high low blip thud]
        duties = %i[eighth quarter half three_quarter]
        decays = %i[fast medium slow none]
        n = 0
        game_loop do
          n += 1
          if how
            beep sounds[n % 4], duty: duties[(n / 2) % 4], decay: decays[(n / 4) % 4]
          else
            beep :high, duty: :eighth, decay: :fast if n % 16 == 0
            beep :low, duty: :eighth, decay: :fast if n % 16 == 1
            beep :blip, duty: :quarter, decay: :fast if n % 16 == 2
            beep :thud, duty: :quarter, decay: :fast if n % 16 == 3
            beep :high, duty: :half, decay: :medium if n % 16 == 4
            beep :low, duty: :half, decay: :medium if n % 16 == 5
            beep :blip, duty: :three_quarter, decay: :medium if n % 16 == 6
            beep :thud, duty: :three_quarter, decay: :medium if n % 16 == 7
            beep :high, duty: :eighth, decay: :slow if n % 16 == 8
            beep :low, duty: :eighth, decay: :slow if n % 16 == 9
            beep :blip, duty: :quarter, decay: :slow if n % 16 == 10
            beep :thud, duty: :quarter, decay: :slow if n % 16 == 11
            beep :high, duty: :half, decay: :none if n % 16 == 12
            beep :low, duty: :half, decay: :none if n % 16 == 13
            beep :blip, duty: :three_quarter, decay: :none if n % 16 == 14
            beep :thud, duty: :three_quarter, decay: :none if n % 16 == 15
          end
        end
      end)
    end

    assert_equal written, picked
  end

  # More values than a line is built for are refused, saying how many. A number the verb takes as
  # the game works it out is not.
  def test_a_value_of_too_many_values_is_refused
    game = proc do
      screen :bitmap
      enable_sound
      pitches = (1..65).map { |each| each * 10 }
      n = 0
      game_loop do
        n += 1
        beep pitches[n % 65]
      end
    end

    error = assert_raises(VBlank::BuildError) { built_program(:compiled, &game) }
    assert_match(/`beep` would be built as 65 lines, one for each value the game can pick here, and the most is 64/,
                 error.message)
  end

  # A sound's numbers that no console can play are refused at the line, not as the cartridge is
  # built from it.
  def test_a_sound_of_no_pitch_is_refused_at_its_line
    lines = {
      /`beep` needs a pitch/ => -> { beep 0 },
      /`define_sound` needs a pitch/ => -> { define_sound :click, frequency: 0 },
      /`beep` needs a `volume:`/ => -> { beep 440, volume: 7.5 },
      /`noise` needs a `volume:`/ => -> { noise volume: 7.5 },
    }

    lines.each do |phrase, line|
      game = proc do
        screen :bitmap
        enable_sound
        game_loop { instance_exec(&line) }
      end

      error = assert_raises(StandardError) { built_program(:compiled, &game) }
      assert_match phrase, error.message
    end
  end

  # A pitch picked as nought stops the game, as written it would be refused.
  def test_a_pitch_picked_as_nought_stops_the_game
    stops("a pitch of nought", "`beep`", passes: 3) do
      screen :bitmap
      enable_sound
      n = 0
      game_loop do
        n += 1
        hz = n % 3 == 0 ? 440 : 0
        beep hz if n > 1
      end
    end
  end

  # A place that holds nil until it is given a number holds no number before that, so nought is
  # not one it can be.
  def test_a_pitch_that_is_nil_until_it_is_given
    written, picked = [false, true].map do |how|
      seen_and_heard(proc do
        screen :bitmap
        enable_sound
        n = 0
        hz = nil
        game_loop do
          n += 1
          hz = 440 if n == 2
          if how
            beep hz if hz && (n == 3 || n == 12)
            every(hz ? 4 : 5) { draw_rect_at n, 30, 2, 2, :white }
          else
            beep 440 if hz && (n == 3 || n == 12)
            if hz
              every(4) { draw_rect_at n, 30, 2, 2, :white }
            else
              every(5) { draw_rect_at n, 30, 2, 2, :white }
            end
          end
        end
      end)
    end

    assert_equal written, picked
  end

  def test_a_picked_nil_stops_the_game
    ["a pitch", "a count of frames"].each_with_index do |name, which|
      stops(name, "given nil", passes: 5) do
        screen :bitmap
        enable_sound
        n = 0
        game_loop do
          n += 1
          if which == 0
            beep(n > 3 ? nil : 440)
          else
            every(n > 3 ? nil : 5) { beep 440 }
          end
        end
      end
    end
  end

  # The game tests the value before the line, so nought never reaches it.
  def test_a_tested_value_is_not_warned_of
    game = proc do
      screen :bitmap
      enable_sound
      n = 0
      game_loop do
        n += 1
        hz = n % 3 == 0 ? 440 : 0
        beep hz if hz > 0
        frames = n % 3 == 0 ? 4 : 0
        flash_screen :red, frames: frames if frames > 0
      end
    end

    assert_equal [], warnings_of(&game)
  end

  private def warnings_of(&game)
    evaluated = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game, rooms: {}))
    findings = VBlank::IR::ProgramChecks.findings_for!(evaluated.program, checks: evaluated.checks)
    findings.warnings.select { |each| each.check == VBlank::IR::Guardrails::Checks::NameNoVerbTakes::NAME }.map(&:message)
  end
end
