# frozen_string_literal: true

require "test_helper"

# A sound driver that keeps the last request (`sound_driver keeps_last_request: true`) hears, of the requests that
# reach it before one wake, only the last effect and the last song or stop, as a driver reading one port that each
# request writes over does (Audio::SoundDriver). On the Super Nintendo the sound unit's program (SNES::Runtime::SoundProgram)
# decides that at its wake, as the console's own drivers did on the sound CPU's beat, and the console only hands over
# each pass's last ask. Played in bsnes through SNES::CheckedRun, it agrees with the interpreter's sound program
# (Reference::SoundProgram, REQUEST_SLOT_BY_KIND).
class TestSNESKeepsLastRequest < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  # A wake every 250 counts of timer 0 (the most its divider holds), which counts 8000 a second: one every two frames, so a wake hears the
  # asks of one pass or two.
  SLOW = Rational(8000, 250)

  private def one(key, **settings) = Score.new(tempo: 30, ticks_per_beat: 24, **settings, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: key)])])

  private def effects_game(driver)
    effects = { low: one(:C4, group: :pair, priority: 1, length: 12), high: one(:G5, group: :pair, priority: 2, length: 12),
                free: one(:E5, length: 12), other: one(:A5, length: 12) }
    VBlank.game("KEEPS LAST", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver(**driver)
      list = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        list.play :low if count % 29 == 3
        list.play :high if count % 29 == 4
        list.play :free if count % 31 == 7
        list.play :other if count % 31 == 7
        list.play :low if count % 37 == 11
        list.play :free if count % 37 == 12
        list.play :other if count % 41 == 20
        count = count + 1
        wait_vblank
      end
    end
  end

  # Of two effects asked in passes before one wake, only the later one sounds, and so only it goes through the
  # group's rule against the one sounding.
  def test_only_the_last_effect_asked_before_a_wake_sounds_as_the_interpreter_has_it
    program = effects_game(interrupts_per_second: SLOW, keeps_last_request: true).program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 1200)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 20
  end

  # The same on a driver that wakes more often than the frames come, where a wake hears one pass at most at most: the last ask of the pass.
  def test_only_the_last_effect_asked_in_one_pass_sounds_on_a_driver_that_wakes_at_the_blank
    program = effects_game(interrupts_per_second: Rational(8000, 125), keeps_last_request: true).program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 800)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 20
  end

  # An ask replaced by a later one of the same wake leaves nothing behind, whichever of a turn's two words of eight
  # (the effects 0 to 7 and 8 to 15) either was in, and across turns (the effects 16 and up): with 18 effects asked
  # two to a wake in each order, only the later one of each pair sounds.
  def test_a_replaced_ask_leaves_nothing_in_either_word_of_its_turn
    keys = (60..77).to_a
    effects = keys.each_with_index.to_h { |key, i| [:"e#{i}", one(key, length: 12)] }
    pairs = [[9, 1], [1, 9], [3, 12], [12, 3], [17, 2], [2, 17], [10, 16], [16, 10], [8, 0], [0, 8]]
    program = VBlank.game("KEEPS WORDS", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: SLOW, keeps_last_request: true
      list = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        pairs.each_with_index do |(first, second), i|
          list.play :"e#{first}" if count == 8 + i * 8
          list.play :"e#{second}" if count == 9 + i * 8
        end
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 120)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 8
  end

  # A stop followed by a song before a wake is only the song: the stop never silences the one playing.
  def test_a_stop_before_a_song_in_one_wake_is_never_heard
    # Each song ticks no faster than the driver wakes (SLOW), which the builder asks.
    tunes = [Score.new(tempo: 80, ticks_per_beat: 24, length: 96, parts: [Score::Part.new(notes: %i[C4 E4 G4].each_with_index.map { |key, i| Score::Note.new(at: i * 24, key: key, length: 20) })]),
             Score.new(tempo: 80, ticks_per_beat: 24, length: 96, parts: [Score::Part.new(notes: %i[A4 C5].each_with_index.map { |key, i| Score::Note.new(at: i * 36, key: key, length: 30) })])]
    program = VBlank.game("KEEPS SONG", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: SLOW, keeps_last_request: true
      music = songs(:music, tunes)
      count = var(:count, 0)
      game_loop do
        music.play 0 if count == 2
        (stop_music; music.play 0) if count == 130
        music.play 1 if count == 200
        (music.play 0; stop_music) if count == 300
        music.play 1 if count == 305
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)
    assert SNES::Lowering::Sound.sound_program?(program), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 600)

    assert_operator run.audio.count { |entry| entry.first == :note }, :>=, 10
  end

  # With `effects_start: :on_next_tick` the asks of earlier wakes wait for the effects' tick beside the last ask of
  # the wake after (Reference::Player#effects_starting), so two effects asked in different wakes between two ticks
  # both start on the tick, and one asked twice before it starts once.
  def test_effects_asked_in_earlier_wakes_wait_for_the_tick_beside_the_last_of_a_later_wake
    effects = { free: one(:E5, length: 12), other: one(:A5, length: 12), third: one(:C5, length: 12) }
    program = VBlank.game("KEEPS WAIT", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 96), keeps_last_request: true, effects_start: :on_next_tick
      list = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        list.play :free if count % 9 == 3
        list.play :other if count % 11 == 5
        list.play :third if count % 13 == 6
        list.play :free if count % 13 == 7
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 1200)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 40
  end

  # Effects in a group asked on a driver that keys effects only on a tick are weighed at the wake that hears each
  # (Reference::Player#request_effect): a higher one cuts the one sounding or waiting at that wake, a lower one is
  # refused by it, and one of equal priority that comes later takes its place, so what starts on the tick is the
  # interpreter's, whichever order the wakes heard them in.
  def test_effects_in_a_group_that_wait_for_a_tick_are_weighed_at_the_wake_that_hears_each
    one = ->(key, **settings) { Score.new(tempo: 30, ticks_per_beat: 24, **settings, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: key, length: 30)])]) }
    effects = { low: one.(60, group: :pair, priority: 1), mid: one.(64, group: :pair, priority: 2), high: one.(67, group: :pair, priority: 3),
                tie_a: one.(70, group: :tie, priority: 1), tie_b: one.(72, group: :tie, priority: 1), free: one.(75) }
    program = VBlank.game("KEEPS GROUPS WAIT", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 96), keeps_last_request: true, effects_start: :on_next_tick
      list = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        list.play :low if count % 23 == 3
        list.play :high if count % 23 == 6
        list.play :mid if count % 23 == 9
        list.play :high if count % 41 == 10
        list.play :low if count % 41 == 12
        list.play :tie_a if count % 29 == 5
        list.play :tie_b if count % 29 == 8
        list.play :tie_b if count % 31 == 15
        list.play :tie_a if count % 31 == 18
        list.play :free if count % 19 == 7
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)
    assert SNES::Lowering::Sound.timer_on_program?(program), "on the sound program"
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 2400)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 40
  end
end
