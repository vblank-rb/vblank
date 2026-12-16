# frozen_string_literal: true

require "test_helper"

# `play` takes a name known while the game is built, so a walk that hands its names to `play` is
# written out, a round a name, however many rounds Loops would otherwise make a loop of the game's.
class TestLongWalkOfNamesPlayed < Minitest::Test
  NAMES = 80

  private def effects(count)
    note = VBlank::Audio::Score::Note.new(at: 0, key: :C5)
    score = VBlank::Audio::Score.new(tempo: 150, parts: [VBlank::Audio::Score::Part.new(notes: [note])])
    (0...count).to_h { |n| [:"e#{n}", score] }
  end

  private def started(program)
    player = game_player.run(program, frames: 8)
    player.audio.select { |entry| entry.first == :sound_effect }.map { |entry| entry[1] }.uniq
  end

  private def every_name = (0...NAMES).map { |n| :"sfx.e#{n}" }

  def test_every_key_of_a_long_hash_is_played
    scores = effects(NAMES)
    b = Builder.new
    b.instance_eval do
      enable_sound
      sfx = sound_effects :sfx, scores
      pass = 0
      game_loop do
        pass += 1
        scores.each_key { |name| sfx.play name } if pass == 3
      end
    end
    b.finalize_program

    assert_equal every_name, started(b.program)
  end

  def test_every_name_of_a_long_array_is_played
    scores = effects(NAMES)
    names = scores.keys
    b = Builder.new
    b.instance_eval do
      enable_sound
      sfx = sound_effects :sfx, scores
      pass = 0
      game_loop do
        pass += 1
        names.each { |name| sfx.play name } if pass == 3
      end
    end
    b.finalize_program

    assert_equal every_name, started(b.program)
  end

  # Writing a walk out costs a copy of its block a round, so it stops where the other long walks
  # that must be written out stop.
  def test_a_walk_of_more_names_than_are_ever_written_out_is_refused
    names = Array.new(VBlank::RubyCompiler::Loops::MOST_ROUNDS_WRITTEN_OUT_WHOLE + 1) { |n| :"e#{n % NAMES}" }
    scores = effects(NAMES)
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      b = Builder.new
      b.instance_eval do
        enable_sound
        sfx = sound_effects :sfx, scores
        game_loop do
          names.each { |name| sfx.play name }
        end
      end
      b.finalize_program
    end

    assert_match(/handed to `play`/, error.message)
  end
end
