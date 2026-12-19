# frozen_string_literal: true

require "test_helper"

# A song that starts while another is part way through a note that shapes, wobbles, swells, falls
# or fades (Runtime::ClockPlayer#emit_silence) leaves nothing of the old song's notes in the
# voices: the new song's own note of the kind on another voice steps only that voice. A stale
# record of the first voice would be stepped again, since the player steps every voice that has
# one.
class TestGenesisZ80SongSwitch < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score

  WAKES = 50
  FRAMES = 100
  SWITCH_AT = 14

  # What a long note does by itself, as options of its part and of its note.
  KINDS = {
    shapes: { part: { duty: %i[half quarter eighth half], volume: 8 }, note: {} },
    wobble: { part: { vibrato: { depth: :wide, speed: :fast, after: 1 }, volume: 8 }, note: {} },
    swell: { part: { swell: :fast, volume: 3 }, note: {} },
    fall: { part: {}, note: { volume: 15, fall: { steps: 4, every: 2, after: 3 } } },
    fade: { part: { decay: :slow }, note: { volume: 15 } }
  }.freeze

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def ruler(length) = (0...length).map { |tick| note(tick, tick.even? ? :C5 : :D5, 1, volume: 5) }

  private def long_note_part(kind, key, length)
    Score::Part.new(notes: [note(1, key, length, **KINDS.fetch(kind).fetch(:note))], **KINDS.fetch(kind).fetch(:part))
  end

  # The kind on the first voice for a long note, a ruler on the second.
  private def first_song(kind)
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true, parts: [long_note_part(kind, :C4, 30), Score::Part.new(notes: ruler(40))])
  end

  # A ruler on the first voice, the kind on the second.
  private def second_song(kind)
    Score.new(tempo: 60, ticks_per_beat: 24, length: 30, plays_once: true, parts: [Score::Part.new(notes: ruler(30)), long_note_part(kind, :E4, 26)])
  end

  private def program_of(kind)
    songs_of = [first_song(kind), second_song(kind)]
    game = VBlank.game("Z80 SWITCH", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, songs_of
      count = 0
      game_loop do
        music_volume 100 if count == 1
        tunes.play 0 if count == 2
        tunes.play 1 if count == SWITCH_AT
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  KINDS.each_key do |kind|
    define_method(:"test_a_new_song_logs_what_the_interpreter_logs_after_a_#{kind}_of_the_old_one") do
      program = program_of(kind)
      z80 = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: FRAMES) }.z80_log.entries
      interpreter = Reference.new.run(program, frames: FRAMES).audio

      assert_operator z80.size, :>=, 30
      assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
    end

    define_method(:"test_the_checked_run_passes_a_new_song_after_a_#{kind}_of_the_old_one") do
      Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(kind), frames: FRAMES) }
    end
  end
end
