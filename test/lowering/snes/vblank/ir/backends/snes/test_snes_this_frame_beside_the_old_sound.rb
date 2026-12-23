# frozen_string_literal: true

require "test_helper"

# `this_frame: true` on the Super Nintendo with a sound driver on its timer, beside the same game
# with the old sound, at the 500 wakes a second a plain driver has. An effect is keyed in the frame
# the old sound keys it in, or before, counted from each cartridge's own call. A song's first note
# waits for the song's next tick, as a driver starts a song (fullsnes, "SNES APU Timers": the
# driver's count on each wake), so it is held to one tick and one wake from the call.
class TestSNESThisFrameBesideTheOldSound < Minitest::Test
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note
  SNES = VBlank::IR::Backends::SNES

  ASKED_ON = 10
  FRAMES = 30
  # Turns of an empty loop before the call: none, part of a frame, and frames.
  PLACES = [0, 400, 1_200, 6_000].freeze
  KEY_ON = SNES::DSPWrites::KEY_ON
  # The sound unit's clocks a second, and the longest from a call to a song's first note: a tick at
  # 150 beats a minute, 24 to the beat, and a wake.
  SOUND_UNIT_CLOCKS_A_SECOND = 1_024_000
  TICK_AND_WAKE_CLOCKS = SOUND_UNIT_CLOCKS_A_SECOND * (1.0 / 60 + 1.0 / 500)

  def test_an_effect_is_heard_no_later_than_on_the_old_sound
    PLACES.each do |turns|
      old = first_key_on(game(:old, :now, turns: turns))
      new = first_key_on(game(:driver, :now, turns: turns))

      assert_operator new.frames, :<=, old.frames, "after #{turns} turns"
    end
  end

  def test_a_song_is_heard_by_its_next_tick
    PLACES.each do |turns|
      keyed = first_key_on(game(:driver, :song, turns: turns))

      assert_operator keyed.clocks, :<=, TICK_AND_WAKE_CLOCKS, "after #{turns} turns"
    end
  end

  private

  # From the call to the first key-on at or after it: the frames after the call's frame, and the
  # sound unit's clocks after the call.
  KeyedAfter = Data.define(:frames, :clocks)

  def first_key_on(program)
    rom = SNES.new.build(program)
    code = rom.built.code
    calls = (code.key?("rt_spc_send_now") ? %w[rt_spc_send_now] : %w[rt_music_play_now rt_music_play_from_list_now rt_sfx_play_now]).filter_map { |name| code[name] }
    blank = code.fetch("rt_vblank_interrupt")
    arrivals = []
    keys = []
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "game.sfc") do |core|
      core.log_arrivals_at(blank, *calls)
      core.take_arrivals
      core.take_sound_writes
      FRAMES.times do
        core.run_frame
        arrivals.concat(core.take_arrivals.last)
        keys.concat(core.take_sound_writes.last.select { |write| write.to == :dsp && write.address == KEY_ON && write.value.positive? })
      end
    end
    called = arrivals.find { |arrival| arrival.which.positive? }&.dsp_clocks
    refute_nil called, "the call was made"
    blanks = arrivals.filter_map { |arrival| arrival.dsp_clocks if arrival.which.zero? }
    frame_of = ->(clocks) { blanks.count { |at| at <= clocks } }
    keyed = keys.find { |write| write.dsp_clocks >= called }
    refute_nil keyed, "a note was keyed"
    KeyedAfter.new(frames: frame_of.(keyed.dsp_clocks) - frame_of.(called), clocks: keyed.dsp_clocks - called)
  end

  def score(*keys)
    notes = keys.each_with_index.map { |key, at| Note.new(at: at * 3, key: key, length: 2) }
    Score.new(tempo: 150, ticks_per_beat: 24, length: keys.size * 3, plays_once: true, parts: [Part.new(plays: :noise, notes: notes)])
  end

  def game(sound, ask, turns:)
    hit = score(:A5, :B5)
    tune = score(:C5, :D5, :E5)
    asked_on = ASKED_ON
    VBlank.game("BESIDE", consoles: %i[snes]) do
      enable_sound
      sound == :old ? legacy_sound : sound_driver(interrupts_per_second: 500)
      music = songs :music, [tune]
      sfx = sound_effects :sfx, { hit: hit }
      count = var(:count, 0)
      work = var(:work, 0)
      game_loop do
        count += 1
        if count == asked_on
          repeat(turns) { work += 1 } if turns > 0
          ask == :now ? sfx.play(:hit, this_frame: true) : music.play(0, this_frame: true)
        end
        wait_vblank
      end
    end.program(console: :snes)
  end
end
