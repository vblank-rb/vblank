# frozen_string_literal: true

require "test_helper"

# A sound driver that wakes exactly once a frame is woken by the vertical blank, not by a timer: the
# blank is the one moment a timer of that rate cannot drift from (Pan Docs, "Rendering": 70,224 dots
# a frame; "Timer and Divider Registers"). So a game whose songs and effects tick once a frame
# sounds the same, note for note and frame for frame, with such a driver as with none.
class TestDriverAtTheFramesRateOnTheColor < Minitest::Test
  FRAMES = 60
  Score = VBlank::Audio::Score

  CONSOLE = VBlank::Console.described(:gbc)
  RATE = Rational(CONSOLE.cycles_a_second, CONSOLE.cycles_a_frame)

  # A tune and a chime of a tick a frame (60 ticks a beat at the frame rate): the chime that starts
  # and ends while it plays.
  private def tune
    notes = %i[C4 E4 G4 C5].each_with_index.map { |key, at| Score::Note.new(at: at * 4, key: key, length: 3) }
    Score.new(tempo: RATE, ticks_per_beat: 60, length: 16, parts: [Score::Part.new(notes: notes)])
  end

  private def chime
    notes = [Score::Note.new(at: 0, key: :A5, length: 3), Score::Note.new(at: 4, key: :E5, length: 3)]
    Score.new(tempo: RATE, ticks_per_beat: 60, plays_once: true, parts: [Score::Part.new(plays: :noise, notes: notes)])
  end

  private def program(driver:, legacy: false)
    hit = chime
    music = [tune]
    VBlank.game("FRAME RATE", consoles: %i[gbc]) do
      screen :bitmap
      legacy_sound if legacy
      sound_driver interrupts_per_second: RATE if driver
      enable_sound
      tunes = songs :music, music
      effects = sound_effects :sfx, { chime: hit }
      passes = var :passes, 0
      busy = var :busy, 0
      game_loop do
        tunes.play 0 if passes == 2
        effects.play :chime if passes == 9
        effects.play :chime if passes == 21
        repeat(3000) { busy = busy + 1 } if passes == 20 # a pass of several frames
        stop_music if passes == 34
        passes = passes + 1
      end
    end.program(console: :gbc)
  end

  # The frame each note that sounds is first logged on, with the note.
  private def heard(driver:, legacy: false)
    player = game_player
    notes = []
    logged = 0
    player.each_vblank do |frame|
      player.audio.drop(logged).each { |entry| notes << [frame, entry] if entry[0] == :note }
      logged = player.audio.size
    end
    player.run(program(driver: driver, legacy: legacy), frames: FRAMES)
    notes
  end

  def test_the_driver_at_the_frames_rate_is_heard_on_the_same_frames_as_no_driver
    once_a_frame = heard(driver: false, legacy: true)

    assert_operator once_a_frame.size, :>, 8, "the tune and the chime are heard"
    assert_equal once_a_frame, heard(driver: true)
  end

  # ### Songs at other tempos
  #
  # A driver counts its tempo: each wake adds the song's ticks a second over the wakes a second,
  # in 65536ths of a tick, and each time the count comes round the song walks a tick (as a
  # sound driver's tempo count does: pret's pokered, audio/engine_1.asm, Audio1_UpdateMusic).

  LONG = 1500
  LOOP_TICKS = 40
  NOTE_TICKS = [0, 10, 20, 30].freeze

  private def looping_tune(tempo)
    notes = NOTE_TICKS.zip(%i[C4 E4 G4 C5]).map { |at, key| Score::Note.new(at: at, key: key, length: 4) }
    Score.new(tempo: tempo, ticks_per_beat: 60, length: LOOP_TICKS, parts: [Score::Part.new(notes: notes)])
  end

  # A game that starts the tune +plays+ (by number, among +tempos+) on its third pass, and
  # an effect at +chime_tempo+ where one is named.
  private def tempo_program(tempos, plays: 0, driver: true, chime_tempo: nil, long_pass: false)
    music = tempos.map { |tempo| looping_tune(tempo) }
    hit = chime_tempo && Score.new(tempo: chime_tempo, ticks_per_beat: 60, plays_once: true,
                                   parts: [Score::Part.new(plays: :noise, notes: [0, 20, 40].map { |at| Score::Note.new(at: at, key: :A5, length: 9) })])
    VBlank.game("TEMPOS", consoles: %i[gbc]) do
      screen :bitmap
      legacy_sound unless driver
      sound_driver interrupts_per_second: RATE if driver
      enable_sound
      tunes = songs :music, music
      effects = sound_effects :sfx, { chime: hit } if hit
      passes = var :passes, 0
      busy = var :busy, 0
      game_loop do
        tunes.play plays if passes == 2
        repeat(3000) { busy = busy + 1 } if long_pass && passes == 20
        effects.play :chime if effects && passes == 9
        effects.play :chime if effects && passes == 100
        passes = passes + 1
      end
    end.program(console: :gbc)
  end

  private def note_frames(program, frames: LONG, voice: nil)
    player = game_player
    notes = []
    logged = 0
    player.each_vblank do |frame|
      player.audio.drop(logged).each { |entry| notes << [frame, entry] if entry[0] == :note && entry[2].positive? && (voice.nil? || entry[1] == voice) }
      logged = player.audio.size
    end
    player.run(program, frames: frames)
    notes
  end

  # The frames the notes of a tune of +ticks_a_second+ sound on, where it starts on the wake of
  # frame +start+: tick T is walked on the first wake, counting the start's as wake 1, at which the
  # count has come round T + 1 times.
  private def counted_frames(ticks_a_second, start)
    step = (ticks_a_second / RATE * 65_536).floor
    ticks = (0..).lazy.flat_map { |loop_at| NOTE_TICKS.map { |at| (loop_at * LOOP_TICKS) + at } }
    ticks.map { |tick| start + ((((tick + 1) * 65_536) + step - 1) / step) - 1 }.take_while { |frame| frame <= LONG }.to_a
  end

  # The frame the game's pass ends on where the tune is asked for, which is where a tune starts
  # with no driver.
  private def start_frame = note_frames(tempo_program([RATE], driver: false), frames: 40).first.first

  private def assert_plays_at(tempo)
    heard = note_frames(tempo_program([tempo])).map(&:first)

    assert_operator heard.size, :>, 100, "the tune loops many times"
    assert_equal counted_frames(Rational(tempo), start_frame), heard
  end

  def test_a_song_of_sixty_beats_plays_at_its_speed_over_a_long_run = assert_plays_at(60)

  def test_a_song_of_a_hundred_and_fifty_beats_walks_more_than_a_tick_a_wake = assert_plays_at(150)

  def test_a_song_slower_than_the_frames_waits_for_its_count = assert_plays_at(45)

  def test_a_song_at_the_frames_rate_ticks_on_every_wake_beside_one_at_another_tempo
    assert_equal counted_frames(RATE, start_frame), note_frames(tempo_program([RATE, 150])).map(&:first)
  end

  # A pass of several frames has a wake on every blank, so the tune is heard on the frames it is
  # with no driver, after the pass as before it.
  def test_a_counting_wake_comes_on_every_blank_through_a_pass_of_several_frames
    once_a_frame = note_frames(tempo_program([RATE], driver: false, long_pass: true), frames: 200)

    assert_equal once_a_frame, note_frames(tempo_program([RATE, 150], long_pass: true), frames: 200)
  end

  def test_an_effect_of_another_tempo_is_heard_beside_the_song
    heard = note_frames(tempo_program([RATE], chime_tempo: 150), frames: 160, voice: :"sfx.chime")

    assert_equal 6, heard.size, "three notes, twice"
    assert_operator heard[2].first - heard[0].first, :<=, 17, "40 ticks at 150 a second is 16 frames"
  end

  # ### A driver's habits
  #
  # Each habit is the walk's or the pick-up's, so a driver that names one is woken by the blank
  # as well. The effects tick twenty times a second here, slow enough for each habit to be heard.

  private def habit_program(**habit)
    music = [looping_tune(30)]
    hits = %i[A5 E5].each_with_index.to_h do |key, k|
      notes = [0, 8, 16].map { |at| Score::Note.new(at: at, key: key, length: 5) }
      [:"hit#{k}", Score.new(tempo: 20, ticks_per_beat: 60, plays_once: true, parts: [Score::Part.new(plays: k.zero? ? :noise : nil, notes: notes)])]
    end
    VBlank.game("HABITS", consoles: %i[gbc]) do
      screen :bitmap
      sound_driver interrupts_per_second: RATE, **habit
      enable_sound
      tunes = songs :music, music
      effects = sound_effects :sfx, hits
      passes = var :passes, 0
      game_loop do
        tunes.play 0 if passes == 2
        if passes == 9 || passes == 60
          effects.play :hit0
          effects.play :hit1
        end
        music_volume 0 if passes == 62
        music_volume 100 if passes == 100
        passes = passes + 1
      end
    end.program(console: :gbc)
  end

  private def assert_habit_heard_with_the_blank_waking(**habit)
    game = habit_program(**habit)

    assert_predicate VBlank::IR::SoundTimeline.of(game), :driver_on_blank?
    refute_equal note_frames(habit_program, frames: 150), note_frames(game, frames: 150), "the habit is heard"
  end

  def test_effects_on_the_songs_tempo_wake_with_the_blank = assert_habit_heard_with_the_blank_waking(effects_tempo: :song)

  def test_a_count_set_as_a_song_starts_wakes_with_the_blank = assert_habit_heard_with_the_blank_waking(tick_count_at_song_start: 1 / 2r)

  def test_effects_starting_on_a_tick_wake_with_the_blank = assert_habit_heard_with_the_blank_waking(effects_start: :on_next_tick)

  def test_silent_music_stopping_the_ticks_wakes_with_the_blank = assert_habit_heard_with_the_blank_waking(silent_music_stops_ticks: true)

  def test_a_number_of_effects_at_once_wakes_with_the_blank = assert_habit_heard_with_the_blank_waking(effects_at_once: 1)

  def test_keeping_the_last_request_wakes_with_the_blank = assert_habit_heard_with_the_blank_waking(keeps_last_request: true)

  # ### A request at a row, or played in its own frame
  #
  # Both are heard by the first wake after their moment, which on the blank is the next one, and
  # before a pass of several frames that asks for them is over.

  private def moment_program(chime_asked = nil, **asked)
    chime_asked ||= asked
    music = [looping_tune(30)]
    hit = chime
    VBlank.game("MOMENTS", consoles: %i[gbc]) do
      screen :bitmap
      sound_driver interrupts_per_second: RATE
      enable_sound
      tunes = songs :music, music
      effects = sound_effects :sfx, { chime: hit }
      passes = var :passes, 0
      busy = var :busy, 0
      game_loop do
        tunes.play 0, **asked if passes == 2
        effects.play :chime, **chime_asked if passes == 9 || passes == 20
        repeat(3000) { busy = busy + 1 } if passes == 2 || passes == 20 # a pass of several frames
        passes = passes + 1
      end
    end.program(console: :gbc)
  end

  private def assert_heard_with_the_blank_waking(**asked)
    game = moment_program(**asked)

    assert_predicate VBlank::IR::SoundTimeline.of(game), :driver_on_blank?
    assert_operator note_frames(game, frames: 150).size, :>, 8, "the tune and the chime are heard"
  end

  def test_a_request_at_a_row_wakes_with_the_blank = assert_heard_with_the_blank_waking(sent_after_rows: 40)

  def test_a_request_at_the_frames_blank_wakes_with_the_blank = assert_heard_with_the_blank_waking(sent_after_rows: 0)

  def test_a_request_in_its_own_frame_wakes_with_the_blank = assert_heard_with_the_blank_waking(this_frame: true)

  def test_a_game_with_requests_at_a_row_and_in_their_own_frame_wakes_with_the_blank
    game = moment_program({ this_frame: true }, sent_after_rows: 40)

    assert_predicate VBlank::IR::SoundTimeline.of(game), :driver_on_blank?
    assert_operator note_frames(game, frames: 150).size, :>, 8
  end

  # ### A song of several ticks a wake
  #
  # A tick with no note and no loop may be counted off without walking the parts, so every way a
  # note or the loop comes round is heard here: two notes on one tick (the second never plays, and
  # holds its part), a loop from part way, a rest before the end, a hold and its release, a song
  # that plays once, and one started over.

  private def awkward_tune(plays_once: false)
    lead = [[0, :C4], [13, :E4], [13, :G4], [20, :C5]]
    bass = [[5, :C3], [6, :E3], [31, :G3]]
    parts = [lead, bass].map { |notes| Score::Part.new(notes: notes.map { |at, key| Score::Note.new(at: at, key: key, length: 2) }) }
    Score.new(tempo: 400, ticks_per_beat: 60, length: 60, parts: parts, plays_once: plays_once,
              **(plays_once ? {} : { loop_from: 6 }))
  end

  private def awkward_program
    music = [awkward_tune, awkward_tune(plays_once: true)]
    VBlank.game("AWKWARD", consoles: %i[gbc]) do
      screen :bitmap
      sound_driver interrupts_per_second: RATE
      enable_sound
      tunes = songs :music, music
      passes = var :passes, 0
      game_loop do
        tunes.play 0 if passes == 2
        hold_music if passes == 30
        release_music if passes == 40
        stop_music if passes == 70
        tunes.play 0 if passes == 71
        tunes.play 1 if passes == 90
        tunes.play 0 if passes == 120
        passes += 1
      end
    end.program(console: :gbc)
  end

  def test_a_fast_song_of_awkward_notes_is_heard_as_the_interpreter_hears_it
    assert_operator note_frames(awkward_program, frames: 200).size, :>, 60
  end
end
