# frozen_string_literal: true

require "stringio"

# A program that asks for a song or a sound effect and is over, heard in a console's emulator beside
# the same program with a game loop after it. The loop's build is the one every run holds to the
# interpreter, so the two are to be heard alike from the first note to the silence after the last,
# and tunes wrong by a note's start, length or pitch are to be told apart from it.
# A test class that includes this names its console with #console.
module SoundAtTheEnd
  Score = VBlank::Audio::Score

  # Two notes, half a second or so in all, with the rest of the run quiet: a sound asked for again
  # and again would go on past it.
  def self.tune(first_length: 20, second_at: 24, second_key: :C5)
    Score.new(tempo: 125, length: 48, plays_once: true, parts: [
                Score::Part.new(notes: [Score::Note.new(at: 0, key: :A4, length: first_length),
                                        Score::Note.new(at: second_at, key: second_key, length: 20)])
              ])
  end
  TUNE = Ractor.make_shareable(tune)

  # Tunes wrong in the nearest ways, each to be told from TUNE.
  WRONG_TUNES = Ractor.make_shareable({
    second_note_a_tick_late: tune(second_at: 25),
    second_note_three_ticks_late: tune(second_at: 27),
    wrong_second_note: tune(second_key: :D5),
    first_note_a_tick_short: tune(first_length: 19)
  })
  FRAMES_HEARD = 90
  # The last frames of the run, by which the tune is long over.
  QUIET_FRAMES = 20
  # The same for a game that halts in its loop, which asks for its song some passes in.
  QUIET_FRAMES_PAST_HALT = 10
  # The loudest sample a frame may have and still be quiet: an emulator's speaker hums a little.
  HEARD_ABOVE = 400
  # The frames an emulator's speaker can click on as it is switched on, sound or none.
  SETTLING_FRAMES = 1

  # How each game sets its sound up: with no line about it, with the player that needs no driver,
  # and with a driver.
  SOUNDS = %i[no_sound_line legacy_sound sound_driver].freeze

  def self.included(test)
    SOUNDS.product(%i[song effect], [0, 2], %i[end halt]).each do |sound, asks, waits, ending|
      name = "test_#{asks == :song ? "a_song" : "an_effect"}_#{"after_a_wait_" if waits.positive?}then_the_#{ending}_is_heard_with_#{sound}"
      test.define_method(name) { assert_heard_as_in_a_loop(sound, asks, waits, ending) }
    end
    SOUNDS.each do |sound|
      test.define_method(:"test_a_beep_beside_a_song_at_the_end_is_heard_with_#{sound}") do
        assert_heard_as_in_a_loop(sound, :song_and_beep, 0, :end)
      end
    end
    SOUNDS.product(%i[lone_beep lone_noise]).each do |sound, asks|
      test.define_method(:"test_a_#{asks}_at_the_end_stops_with_#{sound}") { assert_stops_as_in_a_loop(sound, asks) }
    end
    SOUNDS.product(%i[asked_as_it_halts already_playing]).each do |sound, song|
      test.define_method(:"test_a_game_that_halts_in_its_loop_plays_its_song_#{song}_with_#{sound}") do
        assert_heard_past_a_halt(sound, song)
      end
    end
    WRONG_TUNES.each_key do |fault|
      test.define_method(:"test_a_#{fault}_is_told_apart") { assert_told_apart(fault) }
    end
  end

  # The ended program held to the looping one: the first note on the same frame after the game
  # begins, then every note's start, end, loudness and pitch alike (HeardAlike).
  private def assert_heard_as_in_a_loop(sound, asks, waits, ending, tune: TUNE)
    looped = program_asking(sound, asks, waits, :loop, TUNE)
    ended = program_asking(sound, asks, waits, ending, tune)
    heard = [looped, ended].map { |program| listened(program) }

    assert_operator first_heard(heard[0]), :<, FRAMES_HEARD / 2, "the game with a loop is heard"
    assert_equal first_heard(heard[0]) - frames_before_the_game(looped), first_heard(heard[1]) - frames_before_the_game(ended),
                 "the frame the first note is heard on"
    if asks == :song_and_beep
      assert_beep_beside_song_alike([looped, ended], heard)
    else
      assert_sounds_alike([looped, ended], heard)
    end
    assert_operator heard[1].loudest_by_frame.last(QUIET_FRAMES).max, :<=, HEARD_ABOVE, "it is played once"
  end

  # Every note's start, end, loudness, pitch and tone alike in what the two builds put out
  # (Diagnostics::SoundMatch), lined up no further apart than a note's start may be.
  private def assert_sounds_alike(programs, readers)
    match = VBlank::Diagnostics::SoundMatch.compare(*programs.zip(readers).map { |program, reader| recording(program, reader) },
                                                    max_lag_seconds: VBlank::Diagnostics::SoundMatch::ONSET_APART_SECONDS)
    assert match.match?, match.report
  end

  # A beep or a noise with no song beside it, on the last line: it is heard, and it stops as it
  # does in the game with a loop.
  private def assert_stops_as_in_a_loop(sound, asks)
    programs = %i[loop end].map { |ending| program_asking(sound, asks, 0, ending, TUNE) }
    heard = programs.map { |program| listened(program) }

    assert_operator first_heard(heard[0]), :<, FRAMES_HEARD / 2, "the game with a loop is heard"
    assert_sounds_alike(programs, heard)
    assert_operator heard[1].loudest_by_frame.last(QUIET_FRAMES).max, :<=, HEARD_ABOVE, "it stops"
  end

  # A game that says `halt` in its loop, held to the same game that goes on: the song plays on,
  # whether it is asked for in the pass that halts or before it.
  private def assert_heard_past_a_halt(sound, song)
    going, halted = [false, true].map { |halts| program_halting_in_loop(sound, song, halts: halts) }
    heard = [going, halted].map { |program| listened(program) }

    assert_operator first_heard(heard[0]), :<, FRAMES_HEARD / 2, "the game that goes on is heard"
    assert_equal first_heard(heard[0]) - frames_before_the_game(going), first_heard(heard[1]) - frames_before_the_game(halted),
                 "the frame the first note is heard on"
    assert_sounds_alike([going, halted], heard)
    assert_operator heard[1].loudest_by_frame.last(QUIET_FRAMES_PAST_HALT).max, :<=, HEARD_ABOVE, "it is played once"
  end

  private def program_halting_in_loop(sound, song, halts:)
    VBlank.build("ATTHEEND", console: console, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      case sound
      when :sound_driver then sound_driver
      when :legacy_sound then legacy_sound
      end
      asked = songs(:music, [SoundAtTheEnd::TUNE])
      passes = 0
      game_loop do
        passes += 1
        asked.play 0 if passes == (song == :already_playing ? 1 : 4)
        halt if halts && passes == 4
      end
    end
  end

  # A console whose two builds sum two voices apart by a hair says so here.
  private def assert_beep_beside_song_alike(programs, readers) = assert_sounds_alike(programs, readers)

  private def assert_told_apart(fault)
    assert_raises(Minitest::Assertion, "#{fault} is heard as the right tune is") do
      assert_heard_as_in_a_loop(:sound_driver, :song, 0, :end, tune: WRONG_TUNES.fetch(fault))
    end
  end

  # What the emulator heard from the game's first frame on.
  private def recording(program, reader)
    heard = VBlank::Diagnostics::SoundRecording.heard_in(reader, frames: FRAMES_HEARD)
    before = (frames_before_the_game(program) * heard.frame_seconds * heard.rate).round
    VBlank::Diagnostics::SoundRecording.new(samples: heard.samples.drop(before), rate: heard.rate, frame_seconds: heard.frame_seconds)
  end

  # The first frame a note is heard on, or the run's length for none.
  private def first_heard(reader)
    loudest = reader.loudest_by_frame
    (SETTLING_FRAMES...loudest.size).find { |frame| loudest[frame] > HEARD_ABOVE } || loudest.size
  end

  # The emulator's frames that go by before the game's first, where a console's test must take them
  # off.
  private def frames_before_the_game(_program) = 0

  private def listened(program) = VBlank::Diagnostics::Verifier.new(program, frames: FRAMES_HEARD)

  private def program_asking(sound, asks, waits, ending, tune)
    VBlank.build("ATTHEEND", console: console, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      case sound
      when :sound_driver then sound_driver
      when :legacy_sound then legacy_sound
      end
      define_sound :ping, frequency: 1500, decay: :fast if %i[song_and_beep lone_beep].include?(asks)
      case asks
      when :lone_beep then beep :ping
      when :lone_noise then noise :hit
      else
        asked = asks == :effect ? sound_effects(:sfx, { hit: tune }) : songs(:music, [tune])
        waits.times { wait_vblank }
        asked.play(asks == :effect ? :hit : 0)
        beep :ping if asks == :song_and_beep
      end
      halt if ending == :halt
      game_loop {} if ending == :loop
    end
  end
end
