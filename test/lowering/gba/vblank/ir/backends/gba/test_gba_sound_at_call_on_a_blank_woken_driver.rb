# frozen_string_literal: true

require "test_helper"

# `now: true` on the Advance with a sound driver that wakes on the screen's blank, once a
# frame: the sound starts at the call and the next blank's wake plays its second step, as a game
# with no driver does. Each game here is built both ways, and the two cartridges must write the
# same values to the sound chip on the same frames, counted from the call's.
class TestGBASoundAtCallOnABlankWokenDriver < Minitest::Test
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note
  Console = VBlank::Console::ADVANCE
  FRAME_RATE = Rational(Console.cycles_a_second, Console.cycles_a_frame)
  # The tempo at which a tick of 24 to the beat is one frame.
  A_TICK_A_FRAME = FRAME_RATE * 60 / 24

  ASKED_ON = 10
  FRAMES = 40
  # Turns of an empty loop before the calls: none, about half a frame, most of one, and more
  # than two frames.
  PLACES = { after_the_blank: 0, mid_screen: 17_000, before_the_blank: 33_000, frames_later: 80_000 }.freeze

  # Each sound channel's registers: the two square voices', the wave voice's and the noise's.
  CHIP = [0x0400_0060, 0x0400_0062, 0x0400_0064, 0x0400_0068, 0x0400_006C, 0x0400_0070, 0x0400_0072, 0x0400_0074,
          0x0400_0078, 0x0400_007C].freeze

  private def score(plays, *keys, tempo: A_TICK_A_FRAME)
    notes = keys.each_with_index.map { |key, at| Note.new(at: at * 3, key: key, length: 2) }
    Score.new(tempo: tempo, length: keys.size * 3, plays_once: true, parts: [Part.new(plays: plays, notes: notes)])
  end

  # A game that asks, in one pass, for each of +asks+ after +turns+ of work: :now an effect with
  # `now: true`, :plain another with none, :song the tune so asked, :chosen an effect by a
  # number the game works out, :quieter the music turned down, :stop it stopped, :beep the game's
  # own sound on the first square voice. +late+ asks a pass later, :now_as_plain without
  # `now:`. +pass+ is the pass that asks, and +settings+ more of the driver's. The tune
  # plays at +ticks+ of a tick a frame; after it, the pass of +again+ stops it and, two passes
  # on, asks for it once more. +setup+ asks before the game loop, then works for that many turns.
  private def game(sound, asks, turns: 0, late: 0, pass: ASKED_ON, ticks: 1r, again: nil, setup: nil, **settings)
    hit = score(nil, :A5, :B5, :C6)
    bell = score(:noise, :C5, :E5, :G5)
    tune = score(nil, :C4, :D4, :E4, :F4, tempo: A_TICK_A_FRAME * ticks)
    rate = FRAME_RATE
    asked_on = pass + late
    VBlank.build("ATCALL", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound == :driver ? sound_driver(interrupts_per_second: rate, **settings) : legacy_sound
      music = songs :music, [tune]
      sfx = sound_effects :sfx, { hit: hit, bell: bell }
      count = 0
      # `var`: nothing reads it, and a plain number nothing reads is left out of the game.
      work = var(:work, 0)
      asked = var(:asked, 0)
      # `var`: nothing writes it, and a plain number would be a constant.
      which = var(:which, 0)
      if setup
        asked += 1
        asks.each { |what| what == :song ? music.play(0, now: true) : sfx.play(:hit, now: true) }
        repeat(setup) { work += 1 } if setup > 0
      end
      game_loop do
        count += 1
        stop_music if again && count == again - 2
        music.play 0, now: true if again && count == again
        if count == asked_on && !setup
          repeat(turns) { work += 1 } if turns > 0
          asked += 1
          asks.each do |what|
            case what
            when :now then sfx.play :hit, now: true
            when :now_as_plain then sfx.play :hit
            when :plain then sfx.play :bell
            when :song then music.play 0, now: true
            when :chosen then sfx.play which, now: true
            when :quieter then music_volume 40
            when :stop then stop_music
            when :beep then beep :high
            end
          end
        end
        wait_vblank
      end
    end
  end

  # What +built+ writes to the chip, by the frames after the one its calls were made in.
  private def writes_by_frame(built)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "writes.gba")
      built.write(path)
      core = RubyGBAEmulator::Core.new(path)
      core.watch_raises
      asked = built.built.var_addresses.fetch(:asked)
      core.watch(asked, false)
      CHIP.each { |address| core.watch(address, true) }
      blanks = []
      changes = []
      FRAMES.times do
        core.run_frame
        core.take_raises.each { |kind, cycle| blanks << cycle if kind == :vblank }
        changes.concat(core.take_changes)
      end
      called = changes.find { |change| change[:address] == asked && change[:now] == 1 }
      refute_nil called, "the pass that asks ran"
      frame_of = ->(cycle) { blanks.count { |blank| blank <= cycle } }
      changes.select { |change| CHIP.include?(change[:address]) && change[:cycle] > called[:cycle] }
             .group_by { |change| frame_of.(change[:cycle]) - frame_of.(called[:cycle]) }
             .transform_values { |frame| frame.map { |change| [change[:address], change[:now]] } }
    ensure
      core&.destroy
    end
  end

  private def assert_heard_as_the_old_sound(asks, places: PLACES.keys)
    places.each do |place|
      old = writes_by_frame(game(:legacy, asks, turns: PLACES.fetch(place)))
      refute_empty old, "#{asks} #{place}"
      assert_equal old, writes_by_frame(game(:driver, asks, turns: PLACES.fetch(place))), "#{asks} #{place}"
    end
  end

  def test_an_effect_starts_at_the_call = assert_heard_as_the_old_sound(%i[now])
  def test_a_song_starts_at_the_call = assert_heard_as_the_old_sound(%i[song])
  def test_an_effect_picked_by_number_starts_at_the_call = assert_heard_as_the_old_sound(%i[chosen])

  def test_what_the_pass_asked_before_a_call_goes_with_it
    [%i[plain now], %i[plain song], %i[quieter song], %i[stop song]].each do |asks|
      assert_heard_as_the_old_sound(asks, places: %i[mid_screen])
    end
  end

  def test_what_the_pass_asks_after_a_call_waits_for_its_end
    [%i[now plain], %i[song plain], %i[song stop]].each do |asks|
      assert_heard_as_the_old_sound(asks, places: %i[mid_screen frames_later])
    end
  end

  def test_the_game_s_own_sound_before_a_call_is_written_before_it
    assert_heard_as_the_old_sound(%i[beep now], places: %i[mid_screen])
  end

  # No wake has come yet in the first pass, so no tick of the effects' has either.
  def test_a_call_in_the_first_pass_starts_at_the_call
    [%i[now], %i[song]].each do |asks|
      old = writes_by_frame(game(:legacy, asks, pass: 1))
      assert_equal old, writes_by_frame(game(:driver, asks, pass: 1, effects_start: :on_next_tick)), asks.inspect
    end
  end

  # Where each strike comes, in frames from the first of them.
  private def shape(writes)
    first = writes.keys.min
    writes.sort.to_h { |frame, list| [frame - first, list] }
  end

  # Tempos between the ticks of a frame, where the count an earlier song left would move the
  # notes of one started after it.
  def test_a_song_at_a_slower_tempo_lays_its_notes_as_the_old_sound_does
    [2 / 3r, 75 / 128r, 15 / 32r, 1 / 7r, 3 / 2r].each do |ticks|
      [{}, { effects_tempo: :song, tick_count_at_song_start: 255 / 256r }].each do |settings|
        options = { ticks: ticks, again: ASKED_ON + 16 }
        old = writes_by_frame(game(:legacy, %i[song], **options))
        assert_equal old, writes_by_frame(game(:driver, %i[song], **options, **settings)), "#{ticks} #{settings}"
      end
    end
  end

  # No wake moves a sound on before the game loop, so one asked there starts at the first wake,
  # later than the old sound does, with every note of its length.
  def test_a_call_before_the_game_loop_keeps_every_note_s_length
    [%i[song], %i[now]].each do |asks|
      undisturbed = shape(writes_by_frame(game(:legacy, asks, turns: PLACES.fetch(:mid_screen))))
      [0, 90_000].each do |work|
        new = writes_by_frame(game(:driver, asks, setup: work))
        assert_equal undisturbed, shape(new), "#{asks} after #{work} turns of setup"
      end
    end
  end

  # Turns that walk the call across the blank.
  ACROSS_THE_BLANK = (46_300..47_100)
  # Channel 1's frequency register, written with bit 15 set to strike a note.
  STEP_REGISTER = 0x0400_0064

  # The frame of each write that sounds a step, and what it writes.
  private def steps_by_frame(built)
    writes_by_frame(built).flat_map do |frame, writes|
      writes.filter_map { |address, value| [frame, value] if address == STEP_REGISTER }
    end
  end

  # A call the blank comes in the middle of gives each step a frame the old sound gives it at
  # some such call: none comes later than any of the old sound's.
  def test_a_call_the_blank_comes_in_the_middle_of_plays_each_step_on_its_frame
    [%i[now], %i[song], %i[beep song]].each do |asks|
      old = ACROSS_THE_BLANK.step(10).map { |turns| steps_by_frame(game(:legacy, asks, turns: turns)) }.uniq
      assert_operator old.size, :>, 1, "#{asks}: the calls must fall on both sides of the blank"
      ACROSS_THE_BLANK.step(10) do |turns|
        new = steps_by_frame(game(:driver, asks, turns: turns))
        assert_includes old, new, "#{asks} after #{turns} turns"
      end
    end
  end

  # A game whose pass NAMING names the tune `now:` and, with +every+, each pass after it
  # names it again. +plays_once+ makes the tune one that ends, its last note running to the end.
  # +noise+ asks for the game's own noise in the pass twenty on, ahead of the name, and +again+
  # names the tune in that pass; the pass then works for +turns+.
  private def naming(sound, every: false, plays_once: false, noise: false, again: true, turns: 0)
    notes = %i[C4 D4 E4 F4].each_with_index.map { |key, at| Note.new(at: at * 3, key: key, length: 3) }
    tune = Score.new(tempo: A_TICK_A_FRAME, length: 12, plays_once: plays_once, parts: [Part.new(notes: notes)])
    rate = FRAME_RATE
    VBlank.build("NAMING", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound == :driver ? sound_driver(interrupts_per_second: rate) : legacy_sound
      music = songs :music, [tune]
      count = 0
      # `var`: nothing reads it, and a plain number nothing reads is left out of the game.
      work = var(:work, 0)
      asked = var(:asked, 0)
      game_loop do
        count += 1
        if count == NAMING
          asked += 1
          music.play 0, now: true
        end
        if noise && count == NAMING + 20
          self.noise :hit
          music.play 0, now: true if again
          repeat(turns) { work += 1 }
        elsif every && count > NAMING
          music.play 0, now: true
        end
        wait_vblank
      end
    end
  end

  NAMING = 3

  # The pass after its last note takes the start's full path, which silences it at that call, a
  # frame before the wake would: the interpreter stops it there too.
  def test_a_tune_that_has_ended_and_is_named_again_stops_at_that_call
    %i[legacy driver].each do |sound|
      once = writes_by_frame(naming(sound, plays_once: true)).keys.max
      assert_equal once - 1, writes_by_frame(naming(sound, every: true, plays_once: true)).keys.max, sound.to_s
    end
  end

  # A call for the tune already playing starts nothing, so it brings nothing forward: the game's
  # own sound asked before it is struck where the driver strikes it, at the pass's end.
  def test_a_call_for_the_tune_already_playing_leaves_the_game_s_own_sound_to_the_pass_s_end
    long = { noise: true, turns: 80_000 }
    without = writes_by_frame(naming(:driver, **long, again: false))
    assert_equal without, writes_by_frame(naming(:driver, **long, again: true))
  end

  def test_a_frame_late_is_told_apart
    old = writes_by_frame(game(:legacy, %i[now], turns: PLACES.fetch(:mid_screen)))
    refute_equal old, writes_by_frame(game(:driver, %i[now_as_plain], turns: PLACES.fetch(:mid_screen)))
  end

  # The old sound asked a pass later: the driver's cartridge is a frame early beside it.
  def test_a_frame_early_is_told_apart
    old = writes_by_frame(game(:legacy, %i[now_as_plain], turns: PLACES.fetch(:mid_screen)))
    refute_equal old, writes_by_frame(game(:driver, %i[now], turns: PLACES.fetch(:mid_screen)))
  end
end
