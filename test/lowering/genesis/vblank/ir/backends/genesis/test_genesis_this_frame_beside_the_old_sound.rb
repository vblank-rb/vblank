# frozen_string_literal: true

require "test_helper"

# `this_frame: true` on the Genesis with a sound driver on its timer starts the sound at the call,
# as a game with the old sound does. Each game here is built both ways, and every note the chips
# are told to start or let go must come, on the driver's cartridge, no later than on the old one
# and no more than a frame earlier, counted in frames from each cartridge's own call. (The two
# calls can be in different places of the frame: the driver's wakes take some of the pass's
# time.)
class TestGenesisThisFrameBesideTheOldSound < Minitest::Test
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note
  Genesis = VBlank::IR::Backends::Genesis
  Console = VBlank::Console::GENESIS
  FRAME_RATE = Rational(Console.cycles_a_second, Console.cycles_a_frame)
  # The tempo at which a tick of 24 to the beat is one frame.
  A_TICK_A_FRAME = FRAME_RATE * 60 / 24

  ASKED_ON = 10
  FRAMES = 40
  # Turns of an empty loop before the call: none, part of a frame, and frames.
  PLACES = [0, 1_500, 3_000, 6_000, 20_000].freeze
  # The wakes a frame the driver is given: one, and its own two.
  WAKES = [1, 2].freeze
  # The chips' writes that start or let go a note: the FM chip's key register, and a latch of a
  # PSG voice's loudness.
  FM_KEY_REGISTER = 0x28
  PSG_VOLUME_LATCH = 0x90
  LINES_A_FRAME = 262

  # The PSG's noise voice, which the :plain effect plays on.
  NOISE_VOICE = [:psg, 3].freeze

  ASKS = [%i[song], %i[now], %i[plain song], %i[quieter now], %i[now song], %i[mute song]].freeze

  ASKS.each do |asks|
    define_method("test_#{asks.join('_then_')}_is_heard_no_later_than_on_the_old_sound") do
      PLACES.each do |turns|
        old = notes_by_frame(game(:old, asks, turns: turns))
        refute_empty old, "the old sound played something"
        WAKES.each do |wakes|
          new = notes_by_frame(game(wakes, asks, turns: turns))

          # What a pass asked before a call goes with it, so it can come well before the old
          # sound's, which leaves a plain request to the next frame.
          sooner = asks.first == :plain ? [NOISE_VOICE] : []
          assert_no_later old, new, "#{asks} after #{turns} turns at #{wakes} wakes a frame", sooner: sooner
        end
      end
    end
  end

  # A note a frame late, and one two frames early, are told apart.
  def test_a_frame_late_and_two_early_are_told_apart
    old = notes_by_frame(game(:old, %i[now], turns: 0))
    [1, -2].each do |by|
      moved = old.map { |frame, write| [frame + by, write] }

      assert_raises(Minitest::Assertion, by.to_s) { assert_no_later old, moved, "moved" }
    end
  end

  private

  # Each voice's notes of +old+, in order, told to +new+ with the same writes, each on its frame
  # or the one before, but for the voices of +sooner+, which can come any time before.
  def assert_no_later(old, new, what, sooner: [])
    old, new = [old, new].map { |notes| notes.group_by { |_, write| voice(write) } }
    assert_equal old.transform_values { |notes| notes.map(&:last) }, new.transform_values { |notes| notes.map(&:last) }, "#{what}: the writes"
    old.each do |voice, notes|
      notes.zip(new.fetch(voice)).each do |(before, write), (after, _)|
        next assert_operator(after, :<=, before, "#{what}: the frame of #{write.inspect}") if sooner.include?(voice)

        assert_includes [before - 1, before], after, "#{what}: the frame of #{write.inspect}"
      end
    end
  end

  # The voice a write is for: a key write of the FM chip names it in its low bits, a byte to the
  # PSG in bits 5 and 6.
  def voice((chip, _, value)) = chip == :fm ? [chip, value & 7] : [chip, (value >> 5) & 3]

  # What +program+ tells the chips about its notes from its first call on, as [frames after the
  # one the call was in, the write].
  def notes_by_frame(program)
    rom = Genesis.new.build(program)
    blank = rom.built.code.fetch("rt_vblank_interrupt")
    # Where each cartridge's call starts the sound: the driver's from its own place in the call.
    names = rom.built.code.key?("rt_wakes_call_now") ? %w[rt_wakes_call_now] : %w[rt_music_play_now rt_music_play_from_list_now rt_sfx_play_now]
    calls = names.filter_map { |name| rom.built.code[name] }
    arrivals = []
    writes = []
    VBlank::Diagnostics::Emulator.load_genesis!
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "game.gen") do |core|
      core.watch_arrivals([blank, *calls])
      core.take_sound_writes # starts the log
      FRAMES.times do
        core.run_frame
        arrivals.concat(core.take_arrivals.last)
        writes.concat(core.take_sound_writes(timed: true).last)
      end
    end
    called = arrivals.find { |address, _| calls.include?(address) }&.last
    refute_nil called, "the call was made"
    blanks = arrivals.filter_map { |address, cycle| cycle if address == blank }
    frame_of = ->(cycle) { blanks.count { |at| at <= cycle } }
    writes.filter_map do |chip, register, value, cycle|
      keyed = chip == :fm ? register == FM_KEY_REGISTER : (value & PSG_VOLUME_LATCH) == PSG_VOLUME_LATCH
      [frame_of.(cycle) - frame_of.(called), [chip, register, value]] if keyed && cycle >= called
    end
  end

  def score(plays, *keys)
    notes = keys.each_with_index.map { |key, at| Note.new(at: at * 3, key: key, length: 2) }
    Score.new(tempo: A_TICK_A_FRAME, ticks_per_beat: 24, length: keys.size * 3, plays_once: true,
              parts: [Part.new(plays: plays, notes: notes)])
  end

  # A game that asks, in one pass, for each of +asks+ after +turns+ of work: :now an effect with
  # `this_frame: true`, :plain another with none, :song the tune
  # so asked, :quieter turned down. +sound+ is :old, or the driver's
  # wakes a frame.
  def game(sound, asks, turns:)
    hit = score(nil, :A5, :B5, :C6)
    bell = score(:noise, :C5, :E5, :G5)
    tune = score(nil, :C4, :D4, :E4, :F4)
    rate = FRAME_RATE * (sound == :old ? 1 : sound)
    asked_on = ASKED_ON
    VBlank.game("BESIDE", consoles: %i[genesis]) do
      enable_sound
      sound == :old ? legacy_sound : sound_driver(interrupts_per_second: rate)
      music = songs :music, [tune]
      sfx = sound_effects :sfx, { hit: hit, bell: bell }
      count = var(:count, 0)
      work = var(:work, 0)
      game_loop do
        count += 1
        if count == asked_on
          repeat(turns) { work += 1 } if turns > 0
          asks.each do |what|
            case what
            when :now then sfx.play :hit, this_frame: true
            when :plain then sfx.play :bell
            when :song then music.play 0, this_frame: true
            when :quieter then music_volume 40
            when :mute then music_volume 0
            end
          end
        end
        wait_vblank
      end
    end.program(console: :genesis)
  end
end
