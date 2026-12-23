# frozen_string_literal: true

require "test_helper"

# Notes that change as they play, in a game with sound effects, on the voices the two share. Played
# through `game_player`, so every run's build is held to the interpreter's sound log frame by frame.
class TestChangingNotesBesideEffects < Minitest::Test
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  # A wobbling lead, and effect +ding+ on the same square voice, asked for on pass 10. The block
  # runs on each pass with the pass number.
  private def shared_voice_game(ding, lead: nil, &each_pass)
    b = Builder.new
    list = nil
    b.instance_eval do
      screen :bitmap
      clear_screen :black
      enable_sound
      song :tune do
        tempo 150
        voice(:bass) { note :C3, :whole }
        voice(:lead) do
          instance_eval(&lead) if lead
          note :E4, :whole
          note :G4, :whole
        end
      end
      list = sound_effects :sfx, { ding: ding }
      play_song :tune
      pass = 0
      game_loop do
        pass += 1
        list.play :ding if pass == 10
        instance_exec(pass, &each_pass) if each_pass
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  private def effect(**part)
    Score.new(tempo: 150, priority: 1, parts: [Part.new(notes: [Note.new(at: 0, key: :A5, length: 24)], **part)])
  end

  private def logged(program, kind, frames: 80) = game_player.run(program, frames: frames).audio.select { |entry| entry.first == kind }

  def test_an_effect_taking_a_voice_stops_the_tunes_wobble_and_its_own_ends_with_it
    wobbling = effect(vibrato: { depth: 4, speed: 2 })

    refute_empty logged(shared_voice_game(wobbling, lead: proc { vibrato depth: 2, speed: 3 }), :wobble)
  end

  def test_an_effects_note_steps_its_shapes
    stepping = effect(duty: %i[eighth half])

    refute_empty logged(shared_voice_game(stepping), :duty)
  end

  def test_a_tune_stopping_leaves_an_effects_wobble_going
    wobbling = effect(vibrato: { depth: 4, speed: 2 })
    entries = game_player.run(shared_voice_game(wobbling) { |pass| stop_music if pass == 14 }, frames: 40).audio
    stopped = entries.index([:stop_music])

    assert stopped, "the tune stopped"
    assert_includes entries.drop(stopped).map(&:first), :wobble, "and the effect's note goes on"
  end

  def test_an_effects_note_can_slide
    sliding = effect(slide_down: :slow)

    assert_includes logged(shared_voice_game(sliding), :voice).map { |entry| entry[6] }, VBlank::Audio::PitchSlide.downward(every: 7, shift: 5)
  end

  def test_a_note_can_slide_while_its_shapes_step
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      clear_screen :black
      enable_sound
      song(:tune) { voice(:lead) { |v| v.duty %i[eighth half]; v.note :C4, :whole, slide_down: :fast } }
      play_song :tune
      game_loop { wait_vblank }
    end
    b.finalize_program

    refute_empty logged(b.program, :duty, frames: 12)
  end

  # A note from one speaker keeps to it when a new music volume strikes it again, and when one
  # swells it is held there the same way.
  def test_a_note_from_one_speaker_stays_there_under_a_new_music_volume
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      clear_screen :black
      enable_sound
      song :tune do
        tempo 150
        voice(:left) { |v| v.pan :left; v.note :C4, :whole }
        voice(:right) { |v| v.pan :right; v.volume 0; v.swell :fast; v.note :E4, :whole }
      end
      play_song :tune
      pass = 0
      game_loop do
        pass += 1
        music_volume 50 if pass == 20
        music_volume 25 if pass == 30
        wait_vblank
      end
    end
    b.finalize_program

    assert_includes logged(b.program, :loudness, frames: 40).map(&:last), 3
  end

  def test_a_swelling_note_beside_effects_is_held_at_the_music_volume
    entries = logged(shared_voice_game(effect, lead: proc { volume 0; swell :fast }) { |pass| music_volume 50 if pass == 1 }, :loudness)

    assert_includes entries.map(&:last), 7
  end

  # A song of a steady square and a swelling one, their notes +length+ ticks each, and an effect
  # that takes the steady square on pass 40. The block runs on each pass with the pass number.
  private def swelling_beside_effect_game(length:, &each_pass)
    steady = Part.new(notes: Array.new(96 / length) { |at| Note.new(at: at * length, key: :C5, length: length) })
    swelling = Part.new(notes: Array.new(96 / length) { |at| Note.new(at: at * length, key: :E4, length: length) }, swell: 5, volume: 6)
    tune = Score.new(tempo: 60, ticks_per_beat: 24, parts: [steady, swelling])
    ding = Score.new(tempo: 60, ticks_per_beat: 24, priority: 3, plays_once: true, parts: [Part.new(notes: [Note.new(at: 0, key: :G4, length: 20)])])
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      clear_screen :black
      enable_sound
      tunes = songs :music, [tune]
      list = sound_effects :sfx, { ding: ding }
      tunes.play 0
      pass = 0
      game_loop do
        pass += 1
        list.play :ding if pass == 40
        instance_exec(pass, &each_pass)
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # A swell reaches its ceiling under the music volume while the effect holds the other square, so
  # the last thing the log named before the loudness is the effect's note and not the swell's own.
  def test_a_swell_reaching_the_music_volume_after_an_effects_note_is_held_there
    game = swelling_beside_effect_game(length: 12) { |pass| music_volume 50 if pass == 5 }

    assert_includes logged(game, :loudness, frames: 80), [:loudness, 2, 7]
  end

  # The music volume rises on the pass the effect starts, part way up a long note, so the swell's
  # loudness under it, still climbing, is logged straight after the effect's note.
  def test_a_swell_under_a_music_volume_raised_as_an_effect_starts_climbs_on
    game = swelling_beside_effect_game(length: 96) do |pass|
      music_volume 50 if pass == 1
      music_volume 80 if pass == 40
    end

    audio = game_player.run(game, frames: 80).audio
    effect = audio.index { |entry| entry.first == :sound_effect }

    assert(audio.drop(effect).any? { |entry| entry.first == :loudness && entry[1] == 2 && entry[3] }, "the swell climbs on")
  end
end
