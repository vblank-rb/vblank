# frozen_string_literal: true

require "test_helper"

# A walk that hands its names to `play` is written out, a round a name, however many rounds Loops
# would otherwise make a loop of the game's, so each round's `play` has its name.
class TestLongWalkOfNamesPlayed < Minitest::Test
  NAMES = 80

  # A pass asks three effects, never all eighty. The sound chip has four channels and an effect
  # takes one or two of them, so a driver is asked for one to three effects a frame (pret's
  # pokered stores one request per call, home/audio.asm), and what it plays is chosen when the
  # driver next runs. Eighty in one pass is not a case a console has. The walk still reaches
  # every name, so every effect in the table is shown to play, three a pass, with the blips of
  # the earlier passes still sounding. That every name is reached is all this test shows. What a
  # frame of each effect still sounding costs the Color is held by test_gbc_effect_frame_cost.rb.
  ASKS_A_PASS = 3
  FIRST_PASS = 3
  PASSES_TO_WALK = FIRST_PASS + (NAMES / ASKS_A_PASS) + 6

  private def effects(count)
    # A blip of a few frames, as a game's effects are: a long one, with eighty asked a pass, would
    # have dozens sounding at once, which no console's driver does.
    note = VBlank::Audio::Score::Note.new(at: 0, key: :C5, length: 3)
    score = VBlank::Audio::Score.new(tempo: 1200, ticks_per_beat: 24, length: 24, plays_once: true,
                                     parts: [VBlank::Audio::Score::Part.new(notes: [note])])
    (0...count).to_h { |n| [:"e#{n}", score] }
  end

  private def started(program)
    player = game_player.run(program, frames: PASSES_TO_WALK)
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
        scores.each_key.with_index { |name, i| sfx.play name if pass == FIRST_PASS + (i / ASKS_A_PASS) }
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
        names.each_with_index { |name, i| sfx.play name if pass == FIRST_PASS + (i / ASKS_A_PASS) }
      end
    end
    b.finalize_program

    assert_equal every_name, started(b.program)
  end

  # Writing a walk out costs a copy of its block a round, so it stops where the other long walks
  # that must be written out stop. A longer walk is a loop of the game's, where each round's name
  # is picked as it plays: the last two rounds here ask for their effects.
  def test_a_walk_of_more_names_than_are_ever_written_out_plays_the_name_each_round_reads
    most = VBlank::RubyCompiler::Loops::MOST_ROUNDS_WRITTEN_OUT_WHOLE
    names = Array.new(most + 1) { |n| :"e#{n % NAMES}" }
    scores = effects(NAMES)
    b = Builder.new
    b.instance_eval do
      enable_sound
      sfx = sound_effects :sfx, scores
      pass = 0
      game_loop do
        pass += 1
        names.each_with_index { |name, i| sfx.play name if pass == FIRST_PASS && i >= most - 1 }
      end
    end
    b.finalize_program

    assert_equal [:"sfx.e#{(most - 1) % NAMES}", :"sfx.e#{most % NAMES}"], started(b.program)
  end
end
