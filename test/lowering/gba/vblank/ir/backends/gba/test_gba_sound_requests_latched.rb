# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# What a pass of an Advance game asks of its sound is handed to the sound program as the pass
# ends, so a request made early in a pass that takes several frames is heard from the blank that
# ends it, as the interpreter says (IR::SoundTimeline#plain_stamp_frame).
class TestGBASoundRequestsLatched < Minitest::Test
  Hardware = VBlank::Console::Hardware
  FRAMES = 40

  # The pass whose requests are made before a loop that makes it a long one.
  SLOW_PASS = 5

  private def slow_game(turns, asks, late: false)
    chime = SoundMomentsGame.chime
    tune = SoundMomentsGame.tune
    pass_asked = SLOW_PASS
    VBlank.build("SLOWSOUND", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sfx = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        if count == pass_asked
          asks == :song ? music.play(0) : sfx.play(:chime) unless late
          repeat(turns) { busy += 1 }
          asks == :song ? music.play(0) : sfx.play(:chime) if late
        end
        count = count + 1
      end
    end
  end

  # What the cartridge's sound player started on each frame, and the frame the slow pass had
  # ended by: the first one read with the pass counted.
  private def play(built)
    reader = VBlank::Diagnostics::Verifier.new(built, frames: 0)
    reader.watch_sound_names
    began = ended = nil
    frame = 0
    until ended && frame > ended + 3
      reader.step(1)
      frame += 1
      count = reader.var(:count)
      began ||= frame if count == SLOW_PASS
      ended ||= frame if count > SLOW_PASS
      flunk "the slow pass never ended" if frame > 600
    end
    [reader.sound_names_by_frame, ended - began]
  ensure
    reader&.close
  end

  # A loop that makes the pass three frames long or more, measured here, so a quicker lowering
  # makes the loop longer and not the pass shorter.
  private def long_pass(asks, late: false)
    [2000, 4000, 8000, 16_000, 32_000, 64_000].each do |turns|
      heard, took = play(slow_game(turns, asks, late: late))
      return [heard, took] if took >= 3
    end
    flunk "no loop made a pass of three frames"
  end

  # A timer's handler runs in the middle of whatever the game is doing, its sleep for the next
  # blank too. What it asks then is part of the pass under way, so that pass's blank hears it.
  # +frames_on+ is how many blanks past that one the first note comes.
  private def assert_handler_request_heard_at_its_blank(asks, driver:, frames_on: 0, waits: nil)
    built = handler_game(asks, driver: driver, waits: waits)
    ticks, blanks, started = record(built, asks == :song ? Hardware::REG_SOUND1CNT_X : Hardware::REG_SOUND4CNT_H)
    ticks = ticks.take(1) if asks == :song # a song asked for again starts over, so the first is read
    heard = ticks.filter_map { |tick| started.find { |cycle| cycle > tick } }
    wanted = ticks.first(heard.size).map { |tick| blanks.index { |blank| blank > tick } + frames_on }

    refute_empty heard, "the handler's request is heard"
    assert_equal wanted, heard.map { |cycle| blanks.rindex { |blank| blank <= cycle } }
  end

  private def handler_game(asks, driver:, waits:)
    chime = SoundMomentsGame.chime
    tune = SoundMomentsGame.tune
    VBlank.build("HANDLERASK", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 420 if driver
      sfx = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      tick = timer :tick, per_second: 7
      tick.on_tick do
        wait_vblank if waits == :before
        asks == :song ? music.play(0) : sfx.play(:chime)
        wait_vblank if waits == :after
      end
      count = var(:count, 0)
      game_loop { count = count + 1 }
    end
  end

  # The clocks of the game's timer's ticks, of the blanks, and of the writes that start a voice at
  # +trigger+.
  private def record(built, trigger)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "handler.gba")
      built.write(path)
      core = RubyGBAEmulator::Core.new(path)
      core.watch_raises
      core.watch(trigger, true)
      raises = []
      started = []
      FRAMES.times do
        core.run_frame
        raises.concat(core.take_raises)
        started.concat(core.take_changes.filter_map { |change| change[:cycle] if change[:now].anybits?(0x8000) })
      end
      ticks, blanks = %i[timer0 vblank].map { |kind| raises.filter_map { |raised, cycle| cycle if raised == kind } }
      [ticks, blanks, started]
    ensure
      core&.destroy
    end
  end

  %i[effect song].each do |asks|
    define_method(:"test_a_handlers_#{asks}_asked_while_the_game_sleeps_is_heard_at_that_blank") do
      assert_handler_request_heard_at_its_blank(asks, driver: false)
    end

    # A driver's clock takes a song up at that blank and plays its first note a tick of the
    # song later, a frame and a quarter at this tune's tempo.
    define_method(:"test_a_handlers_#{asks}_on_a_driver_asked_while_the_game_sleeps_is_heard_at_that_blank") do
      assert_handler_request_heard_at_its_blank(asks, driver: true, frames_on: asks == :song ? 1 : 0)
    end
  end

  # A handler that waits runs as the game wakes, and what it asks then is heard from that blank:
  # or from the next, where the handler waits a frame first. Old sound's clock has no such path.
  %i[effect song].each do |asks|
    %i[before after].each do |waits|
      define_method(:"test_a_waiting_handlers_#{asks}_asked_#{waits}_its_wait_is_heard_at_that_blank") do
        frames_on = (asks == :song ? 1 : 0) + (waits == :before ? 1 : 0)
        assert_handler_request_heard_at_its_blank(asks, driver: true, frames_on: frames_on, waits: waits)
      end
    end
  end

  def test_nothing_a_handler_asks_is_heard_after_the_game_halts
    chime = SoundMomentsGame.chime
    built = VBlank.build("HALTASK", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sfx = sound_effects :sfx, { chime: chime }
      tick = timer :tick, per_second: 7
      tick.on_tick { sfx.play(:chime) }
      count = var(:count, 0)
      game_loop do
        halt if count == 3
        count = count + 1
      end
    end
    _, blanks, started = record(built, Hardware::REG_SOUND4CNT_H)

    assert_empty started.select { |cycle| cycle > blanks.fetch(5) }, "sounds started after the halt"
  end

  # A game with no timer's handler has nothing that asks while it sleeps, and carries nothing
  # for it: the flag that a handler's requests are published by is not among its variables.
  def test_a_game_with_no_timer_handler_carries_nothing_for_one
    names = ->(built) { built.var_addresses.keys.grep(/__sound_(game_waiting|in_waiting)/) }

    assert_empty names.call(slow_game(1, :effect))
    refute_empty names.call(handler_game(:effect, driver: true, waits: :after))
  end

  def test_an_effect_asked_early_in_a_long_pass_starts_at_the_blank_that_ends_it
    heard, took = long_pass(:effect)
    started = heard.find { |frame| frame.effects.any? }&.frame

    refute_nil started, "the effect starts"
    assert_operator started, :>=, SLOW_PASS + took, "no sooner than the blank that ends the pass"
    assert_equal interpreted_start(:effect, took), started
  end

  def test_a_song_named_early_in_a_long_pass_starts_at_the_blank_that_ends_it
    heard, took = long_pass(:song)
    started = heard.find(&:song)&.frame

    refute_nil started, "the song starts"
    assert_operator started, :>=, SLOW_PASS + took, "no sooner than the blank that ends the pass"
    assert_equal interpreted_start(:song, took), started
  end

  # A song named after the loop, in the pass's last frame, is heard from the same blank: the
  # cartridge holds a request until its pass ends wherever in the pass it was made, as the
  # interpreter stamps it.
  def test_a_song_named_late_in_a_long_pass_starts_at_the_blank_that_ends_it
    heard, took = long_pass(:song, late: true)
    started = heard.find(&:song)&.frame

    refute_nil started, "the song starts"
    assert_operator started, :>=, SLOW_PASS + took, "no sooner than the blank that ends the pass"
    assert_equal interpreted_start(:song, took), started
  end

  # More requests in one pass than the list holds: the one asked for last is still heard.
  def test_a_pass_that_asks_more_than_the_list_holds_loses_nothing
    chime = SoundMomentsGame.chime
    tune = SoundMomentsGame.tune
    built = VBlank.build("FULLLIST", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sfx = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        if count == SLOW_PASS
          repeat(100) { stop_music }
          music.play(0)
          sfx.play(:chime)
        end
        count = count + 1
      end
    end
    reader = VBlank::Diagnostics::Verifier.new(built, frames: SLOW_PASS + 20)
    reader.watch_sound_names
    heard = reader.sound_names_by_frame

    assert heard.any? { |frame| frame.effects.any? }, "the effect asked for after the list filled starts"
    assert heard.last.song, "and so does the song"
  ensure
    reader&.close
  end

  # The frame the interpreter starts it on, its sixth pass as many frames long: the one after the
  # blank it starts at, which is how a cartridge's frames are numbered.
  private def interpreted_start(asks, took)
    player = VBlank::IR::Backends::Reference.new
    player.frames_each_pass { |pass| pass == SLOW_PASS ? took : 1 }
    player.run(slow_game(1, asks).source_program, frames: SLOW_PASS + 10)
    kind = asks == :song ? :note : :sound_effect
    first = player.timed_audio.find { |timed| timed.entry[0] == kind }
    first && ((first.moment / VBlank::Console::ADVANCE.cycles_a_frame).floor + 1)
  end
end
