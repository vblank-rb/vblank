# frozen_string_literal: true

require "test_helper"

# A sound driver that wakes on a timer of the sound unit (`sound_driver interrupts_per_second:`) runs
# its songs and its effects on that one timer: each wake adds the tempo to one count, and a song's row
# and an effect's note both fall where the count comes round. The timer divides the sound unit's own
# clock, which runs nearer 32040 samples a second than the 32000 its output is named for (the SNESdev
# wiki, "S-SMP"; fullsnes, "SNES APU"; bsnes apuFrequency), so over a long run a song keeps time with
# those faster wakes, and with the effects that count on them, and not with the named rate.
#
# The answer key is the driver's wakes in real time: wake k at k over the faster rate from power-on, in
# the frame its time falls in, frames counted from 1. Each wake adds the song's tempo step to a count of
# 16 bits, and a tick is where it comes round. The song's start sets the count to 255/256 of a tick,
# counted at that share until it comes round, so the song's first tick is on the first wake from its
# start, and its tick t on the t-th tick after that. An effect counts on the same ticks (`effects_tempo:
# :song`): it starts on the first wake after the sound program hears its request, and a tick on that wake does
# not move it on. A plain request is stamped where its pass ends, handed over at the blank's mark that follows, and
# heard by the first wake after that one (Reference::SoundProgram, "The order at one moment").
#
# A song's notes are laid out in frames when the game is built, from its first tick on, and the wakes
# fall at a different place in each frame, so a note is not always on its tick's frame. Its distance
# from that frame stays within a frame either side of one distance, which the count the song's start
# sets gives, and does not change over the run. The effects' notes are worked out on the wakes as the
# game plays, and fall on their tick's frame exactly.
class TestSongOnDriverWakesOnTheSuperNintendo < Minitest::Test
  Score = VBlank::Audio::Score

  WAKES = Rational(8000, 0x60) # the driver's wakes a second, as it names them
  SOUND_UNIT = Rational(32_040, 32_000) # how much faster the sound unit's clock runs than named
  COUNT = 65_536 # the tempo count comes round at this
  STEP = 138 * 256 # what the song's tempo adds to the count on each wake: a whole number of steps
  TICKS_PER_BEAT = 24
  TEMPO = Rational(STEP, COUNT) * WAKES * 60 / TICKS_PER_BEAT # the song's beats a minute at that step
  SONG_NOTE_EVERY = 3 # ticks
  SONG_TICKS = 3600
  # The song's drift needs the long run. The effects' ticks are asked of a short one: the
  # cartridge is checked frame by frame, which takes far longer the longer it plays.
  FRAMES = 4800
  EFFECT_FRAMES = 600
  EFFECT_TICKS = [0, 3, 5].freeze
  EFFECT_PITCHES = [880, 659, 880].freeze # A5, E5, A5
  ASKED_EVERY = 120
  ASKED_ON = 50
  # The wake the song starts on, asked for in the first pass: a request is stamped where its pass ends, and the first
  # wake past the blank after that starts it (an effect's request the same way).
  SONG_STARTS_ON_WAKE = 2
  # A song's note against its tick: a frame either side of one distance (see above).
  BAND_FRAMES = 2
  # The first notes and the last, about a minute apart, keep that distance on average to a quarter of
  # a frame. Laid out on the clock the sound unit is named for, they move more than a frame apart.
  STRETCH_NOTES = 200
  MOST_DRIFT_FRAMES = 1 / 4r

  private def tune
    notes = (0...SONG_TICKS).step(SONG_NOTE_EVERY).map { |at| Score::Note.new(at: at, key: :C4) }
    Score.new(tempo: TEMPO, ticks_per_beat: TICKS_PER_BEAT, length: SONG_TICKS, plays_once: true,
              parts: [Score::Part.new(plays: :noise, notes: notes)])
  end

  private def effect
    notes = EFFECT_TICKS.zip(%i[A5 E5 A5]).map { |at, key| Score::Note.new(at: at, key: key) }
    Score.new(tempo: 125, ticks_per_beat: TICKS_PER_BEAT, length: 8, plays_once: true, parts: [Score::Part.new(notes: notes)])
  end

  private def game
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    tunes = [tune]
    effects = { chime: effect }
    b.instance_eval do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: WAKES, effects_tempo: :song, tick_count_at_song_start: 255 / 256r
      list = sound_effects :sfx, effects
      music = songs :music, tunes
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        list.play :chime if count % ASKED_EVERY == ASKED_ON
        count = count + 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # Each note +name+ starts, as [frame, pitch], from the interpreter's log.
  private def notes_of(program, name, frames: FRAMES)
    player = Reference.new
    notes = []
    logged = 0
    player.each_vblank do |frame|
      player.audio.drop(logged).each { |entry| notes << [frame, entry[2].round] if entry.first == :note && entry[1] == name && entry[2].positive? }
      logged = player.audio.size
    end
    player.run(program, frames: frames)
    notes
  end

  # The driver's wake k, counted from 1, falls k wakes' time after the first blank. As
  # the frames are counted from 1, that is the frame holding the moment k over the wake rate after the first blank.
  private def wake_frame(wake) = 1 + (Rational(wake) / (WAKES * SOUND_UNIT * VBlank::Console::SUPER_NINTENDO.frame_seconds)).ceil

  # Every tick of the count from the song's start, as the wake it is on. The count is set to 255/256 of a tick
  # on the wake the song starts on and adds that share until it comes round, and its step after.
  private def tick_wakes(frames = FRAMES)
    count = until_tick = COUNT - 256
    found = []
    (SONG_STARTS_ON_WAKE..).each do |wake|
      break if wake_frame(wake) > frames

      count += until_tick.nonzero? || STEP
      next if count < COUNT

      until_tick = 0
      count %= COUNT
      found << wake
    end
    found
  end

  # The frame each of the song's notes falls on, its tick's.
  private def song_key = tick_wakes.each_slice(SONG_NOTE_EVERY).map { |wakes| wake_frame(wakes.first) }

  # The first wake past +moment+, seconds from the first blank.
  private def first_wake_after(moment) = (moment * WAKES * SOUND_UNIT).floor + 1

  # Each of the effect's notes as [frame, pitch]: an effect starts on the first wake past the blank after the one that
  # stamps its request (its pass ends there), and its notes fall on the ticks of the count after that wake.
  private def effect_key
    all = tick_wakes(EFFECT_FRAMES)
    frame_seconds = VBlank::Console::SUPER_NINTENDO.frame_seconds
    (ASKED_ON...EFFECT_FRAMES).step(ASKED_EVERY).flat_map do |asked|
      start = first_wake_after((asked + 1) * frame_seconds)
      own = [start] + all.select { |wake| wake > start }
      EFFECT_TICKS.zip(EFFECT_PITCHES).filter_map { |tick, pitch| [wake_frame(own[tick]), pitch] if own[tick] && wake_frame(own[tick]) <= EFFECT_FRAMES }
    end
  end

  def test_a_songs_notes_keep_time_with_the_driver_wakes_over_a_long_run
    program = game
    heard = notes_of(program, :"music.0").map(&:first)
    key = song_key.first(heard.size)

    assert_operator heard.size, :>, 1000, "the song plays on through the run"
    apart = heard.zip(key).map { |frame, ticked| frame - ticked }
    assert_operator apart.max - apart.min, :<=, BAND_FRAMES, "each note within a frame either side of where its tick puts it"
    early, late = [apart.first(STRETCH_NOTES), apart.last(STRETCH_NOTES)].map { |stretch| Rational(stretch.sum, stretch.size) }
    assert_in_delta early, late, MOST_DRIFT_FRAMES, "the notes keep their place against the ticks from the first notes to the last"
  end

  def test_the_effects_notes_fall_on_the_ticks_the_song_counts
    program = game
    game_player.run(program, frames: EFFECT_FRAMES)
    key = effect_key

    assert_operator key.size, :>=, 15, "five chimes of three notes are asked about"
    assert_equal key, notes_of(program, :"sfx.chime", frames: EFFECT_FRAMES)
  end
end
