# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A game on its sound driver's timer that plays a recording too. The Color has one timer and the
# recording's samples have it, so the sound program's wakes come from the display's line match
# (Runtime::LineWakes). Each game here keeps a recording sounding while the wakes come, and is held
# to the interpreter: its sound and its picture pass by pass, and each note's moment.
class TestGBCSoundDriverTimerRecording < Minitest::Test
  Game = SoundMomentsGame

  # A square wave, sixteen samples up and sixteen down.
  def self.recording(waves) = ([80] * 16 + [-80] * 16) * waves

  private def game(looped: true, waves: 40, song_on: { 1 => nil }, chime_on: {}, play_on: 3, wakes: Game::WAKES,
                   setting_up_turns: 0, reads_power_on: false)
    chime = Game.chime
    tune = Game.tune
    pcm = self.class.recording(waves)
    program_of do
      screen :tiled, backdrop: :black
      enable_sound
      sound_driver interrupts_per_second: wakes
      effects = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm
      count = var(:count, 0)
      first = var(:first, 0)
      busy = var(:busy, 0)
      repeat(setting_up_turns) { busy += 1 } if setting_up_turns.positive?
      game_loop do
        first.store! frames_since_power_on if reads_power_on && count == 0
        song_on.each { |pass, rows| music.play 0, sent_after_rows: rows if count == pass }
        chime_on.each { |pass, rows| effects.play :chime, sent_after_rows: rows if count == pass }
        hum.play(loop: looped) if count == play_on
        count.store! count + 1
        wait_vblank
      end
    end
  end

  private def program_of(&)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval(&)
    builder.finalize_program
    builder.program
  end

  private def assert_plays_as_the_interpreter(program, frames: 120)
    VBlank::IR::Backends::GBC::CheckedRun.new.run(program, frames: frames) # raises where the two part
  end

  def test_a_song_and_effects_beside_a_looping_recording
    assert_plays_as_the_interpreter(game(chime_on: { 12 => nil, 30 => nil, 77 => nil }))
  end

  def test_a_song_and_effects_beside_a_recording_that_ends
    assert_plays_as_the_interpreter(game(looped: false, waves: 120, chime_on: { 12 => nil, 30 => nil, 77 => nil }))
  end

  def test_requests_at_screen_rows_beside_a_recording
    assert_plays_as_the_interpreter(game(song_on: { 1 => 20 }, chime_on: { 12 => 30, 30 => 100, 48 => 5, 61 => 140 }))
  end

  def test_a_game_reading_the_frames_since_power_on
    VBlank::Diagnostics::Emulator.load!
    cartridge = VBlank::IR::Backends::GBC.new.build(game(chime_on: { 12 => nil }, setting_up_turns: 20_000, reads_power_on: true))
    reader = VBlank::Diagnostics::Verifier.new(cartridge, frames: 120)

    assert_operator reader.var(:first), :>=, 3, "setting up took frames, and they are counted"
    assert_operator reader.var(:count), :>=, 120 - reader.var(:first) - 10, "a pass a frame once the screen is on"
  ensure
    reader&.close
  end

  # NR44, whose top bit starts a note on the noise voice, and NR42, that voice's volume.
  NR44 = 0xFF23
  NR42 = 0xFF21

  private def with_color_core(program)
    VBlank::Diagnostics::Emulator.load!
    cartridge = VBlank::IR::Backends::GBC.new.build(program)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      File.binwrite(path, cartridge.bytes)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      yield core, cartridge
    ensure
      core&.destroy
    end
  end

  # The moments +program+'s cartridge starts a note on the noise voice, in dots from the start of
  # pass 0 as the interpreter counts them. The first blank the runtime counts is blank 1, and the
  # blanks after it are a frame apart for good: the wakes are counted in the display's own lines.
  private def noise_note_moments(program, frames)
    with_color_core(program) do |core, cartridge|
      counted_at = cartridge.built.runtime[VBlank::IR::Backends::GBC::Runtime::Frame::FRAMES]
      core.watch(counted_at)
      core.watch(NR42, true)
      core.watch(NR44, true)
      changes = []
      clocks = Array.new(frames) do
        core.run_frame
        changes.concat(core.take_changes)
        core.global_time
      end
      first_blank = changes.find { |change| change[:address] == counted_at && change[:now] == 1 }.fetch(:cycle)
      scale = (clocks.last - clocks[-11]).fdiv(10 * frame_dots).round
      volume = 0
      keys = changes.select do |change|
        volume = change[:now] >> 4 if change[:address] == NR42
        change[:address] == NR44 && volume.positive?
      end
      keys.map { |change| frame_dots + ((change[:cycle] - first_blank) / scale) }
    end
  end

  private def frame_dots = VBlank::Console::COLOR.cycles_a_frame

  # The most a note can come after its wake's moment, in dots of the screen's clock: up to two lines
  # for the line the wake is found on, the blank's copies where it comes due in the blank, the
  # screen's interrupt, and the wake's own work up to the note, which the recording's samples take
  # a share of. A wake a frame late is 154 lines, and one that drifted would pass any
  # bound by the end of the long game.
  MOST_DOTS_AFTER_WAKE = 28 * 456

  private def assert_notes_keyed_on_their_wakes(program, frames, at_least:)
    interpreter = Reference.new.run(program, frames: frames)
    wakes = interpreter.timed_audio.select { |timed| timed.entry[0] == :note && timed.entry[1].to_s.include?("sfx") && timed.entry[2].positive? }.map(&:moment)
    keyed = noise_note_moments(program, frames + 5)

    assert_operator wakes.length, :>=, at_least
    after = keyed.zip(wakes).take(keyed.length).filter_map { |moment, wake| (moment - wake).to_f.round if wake }
    early = after.index(&:negative?)

    assert_nil early, -> { "note #{early} was keyed #{-after[early]} dots before its wake" }
    late = after.index { |dots| dots > MOST_DOTS_AFTER_WAKE }

    assert_nil late, -> { "note #{late} of #{after.length} was keyed #{after[late]} dots after its wake (most #{after.max}, least #{after.min})" }
    heard = keyed.count { |moment| moment <= wakes.last + MOST_DOTS_AFTER_WAKE }

    assert_equal wakes.length, heard, "a key-on for each note"
  end

  private def chiming_game(wakes: Game::WAKES, chime: Game.chime)
    pcm = self.class.recording(40)
    rate = wakes
    program_of do
      enable_sound
      sound_driver interrupts_per_second: rate
      sfx = sound_effects :sfx, { chime: chime }
      hum = sample :hum, pcm: pcm
      hum.play(loop: true)
      count = var(:count, 0)
      game_loop do
        sfx.play :chime if count & 31 == 12
        count.store! count + 1
        wait_vblank
      end
    end
  end

  LONG_GAME_FRAMES = 36_000

  def test_wakes_stay_on_their_moments_in_a_long_game_beside_a_recording
    assert_notes_keyed_on_their_wakes(chiming_game, LONG_GAME_FRAMES, at_least: LONG_GAME_FRAMES / 20)
  end

  # A wake every two seconds and more: the wake is carried over many blanks.
  def test_a_wake_further_off_than_a_frame_waits_for_its_frame
    score = VBlank::Audio::Score
    slow = score.new(tempo: 10, ticks_per_beat: 24, length: 3, plays_once: true,
                     parts: [score::Part.new(plays: :noise, notes: [0, 2].map { |at| score::Note.new(at: at, key: :A5, length: 1) })])
    assert_notes_keyed_on_their_wakes(chiming_game(wakes: 7, chime: slow), 2400, at_least: 20)
  end

  # --- the recording itself ---

  # TAC, which is written as the recording's samples start and as they end.
  TAC = 0xFF07
  CLIP_TIMER_ON = 0x05
  SAMPLE_DOTS = 528

  private def busy_tune
    score = VBlank::Audio::Score
    notes = ->(key) { (0...32).map { |at| score::Note.new(at: at, key: key, length: 1) } }
    score.new(tempo: 240, ticks_per_beat: 48, length: 32,
              parts: [score::Part.new(notes: notes.(:C4)), score::Part.new(notes: notes.(:E4)),
                      score::Part.new(plays: :noise, notes: notes.(:A5))])
  end

  # A recording of 16,000 samples, about two seconds, under a tune of three voices with a note on
  # every tick, played from a fast timer's wakes.
  private def long_recording_under_a_busy_tune(timer:)
    tune = busy_tune
    pcm = self.class.recording(500)
    program_of do
      enable_sound
      sound_driver interrupts_per_second: 250 if timer
      if timer
        music = songs :music, [tune]
        music.play 0
      end
      hum = sample :hum, pcm: pcm
      count = var(:count, 0)
      game_loop do
        hum.play if count == 30
        count.store! count + 1
        wait_vblank
      end
    end
  end

  # A sample whose interrupt waits longer than a sample is lost, and the recording lasts one sample
  # longer for each: so a recording that does not break up lasts as long as its samples do.
  def test_a_recording_loses_no_samples_under_the_wakes_of_a_busy_tune
    alone = samples_time_of(long_recording_under_a_busy_tune(timer: false))
    beside = samples_time_of(long_recording_under_a_busy_tune(timer: true))

    lost = (beside - alone).round
    assert_equal SAMPLES_LOST, lost, "alone #{alone.round} samples' time, beside the wakes #{beside.round}"
  end

  # How long +program+'s recording plays for, in samples' time.
  private def samples_time_of(program)
    with_color_core(program) do |core, _cartridge|
      core.watch(TAC)
      changes = []
      clocks = Array.new(200) do
        core.run_frame
        changes.concat(core.take_changes)
        core.global_time
      end
      scale = (clocks.last - clocks[-11]).fdiv(10 * frame_dots).round
      started = changes.find { |change| change[:address] == TAC && change[:now] == CLIP_TIMER_ON }
      refute_nil started, "the recording starts"
      ended = changes.find { |change| change[:cycle] > started[:cycle] && change[:address] == TAC && change[:now].zero? }
      refute_nil ended, "the recording ends"

      (ended[:cycle] - started[:cycle]).fdiv(scale * SAMPLE_DOTS)
    end
  end

  # A count of samples: the two recordings differ by a small part of one sample's time.
  SAMPLES_LOST = 0

  # --- what the wakes' alarm costs ---

  # The cartridge's cycles in the alarm itself, a wake: asking whether a wake is due, moving it on
  # and setting LYC. On a timer the alarm is one interrupt and a few dozen instructions; here it
  # shares the display's interrupt and asks by frame and line, some two and a half thousand
  # instructions a wake with the looks that find none due. No game of the console's is known to
  # have taken a sound tick and a recording from these two interrupts, so the budget is that
  # measurement with a fifth over it, to fail where the alarm grows.
  MOST_ALARM_CYCLES_A_WAKE = 12_000

  def test_the_alarm_costs_a_small_part_of_each_wake
    with_color_core(game(play_on: 3)) do |core, cartridge|
      30.times { core.run_frame }
      starts = cartridge.built.code.map { |label, place| [place.address, label] }.select { |address, _| address < 0x4000 }.sort
      frames = 600
      spent = core.profile_gb(frames)[:spent].sum do |key, cycles|
        address = key & 0xFFFF
        owner = address < 0x4000 && starts.reverse_each.find { |start, _| start <= address }
        owner && owner.last.start_with?("rt_wake_") ? cycles : 0
      end
      wakes = frames * frame_dots * Game::WAKES / 4_194_304

      assert_operator spent.fdiv(wakes), :>, 0, "the alarm runs"
      assert_operator spent.fdiv(wakes), :<=, MOST_ALARM_CYCLES_A_WAKE
    end
  end

  # --- the picture ---

  private def covering_bar_game
    tune = Game.tune
    rate = Game::WAKES
    pcm = self.class.recording(40)
    solid = Minitest::Test::SOLID_TILE
    VBlank.game("BAR BOTH", consoles: %i[gbc]) do
      screen :tiled
      image(:red_art, "#" => :red) { solid }
      image(:green_art, "#" => :green) { solid }
      image(:ball, "#" => :white) { solid }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art
      background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
      bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: 128
      sprite :ball, at: [40, 124]
      bar.covers_sprites = true
      enable_sound
      sound_driver interrupts_per_second: rate
      music = songs :music, [tune]
      music.play 0
      hum = sample :hum, pcm: pcm
      hum.play(loop: true)
      game_loop {}
    end.program(console: :gbc)
  end

  def test_a_bar_covering_sprites_beside_the_wakes_and_a_recording
    assert_plays_as_the_interpreter(covering_bar_game, frames: 900)
  end
end
