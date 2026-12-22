# frozen_string_literal: true

require "test_helper"

# What a song of several ticks a wake costs the Color beside the same song played a frame at a time
# (`legacy_sound`). A tick with no note to start and no loop to take is only counted off
# (rt_music_song_frame), so a fast song walks its parts about as often as a slow one.
class TestGBCFastSongCost < Minitest::Test
  Score = VBlank::Audio::Score

  CONSOLE = VBlank::Console.described(:gbc)
  RATE = Rational(CONSOLE.cycles_a_second, CONSOLE.cycles_a_frame)
  FRAMES_MEASURED = 600
  SOUND_ROUTINES = /\Art_(timer|music|sfx|claim|note_sounds|voice|blank_wake|swell|wobble|shape)/
  # The frame's cycles at the double speed the Color runs a game at, which the profile counts in.
  FRAME_CYCLES = 2 * 70_224
  MOST_OVER_LEGACY = FRAME_CYCLES * 2 / 100

  # Four parts of a note every half beat: 150 beats of 60 ticks is two and a half ticks a wake.
  private def fast_tune
    parts = [{}, {}, { plays: :wave }, { plays: :noise }].each_with_index.map do |plays, p|
      notes = (0...8).map { |i| Score::Note.new(at: i * 30, key: %i[C4 E4 G4 B4][(i + p) % 4], length: 29) }
      Score::Part.new(**plays, notes: notes)
    end
    Score.new(tempo: 150, ticks_per_beat: 60, length: 240, parts: parts)
  end

  private def program(driver)
    music = [fast_tune]
    VBlank.game("FAST SONG", consoles: %i[gbc]) do
      screen :bitmap
      legacy_sound unless driver
      sound_driver interrupts_per_second: RATE if driver
      enable_sound
      tunes = songs :music, music
      passes = var :passes, 0
      game_loop do
        tunes.play 0 if passes == 2
        passes += 1
      end
    end.program(console: :gbc)
  end

  private def cycles_a_frame(driver)
    VBlank::Diagnostics::Emulator.load!
    cartridge = VBlank::IR::Backends::GBC.new.build(program(driver))
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      File.binwrite(path, cartridge.bytes)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      30.times { core.run_frame }
      spent = core.profile_gb(FRAMES_MEASURED)[:spent]
      starts = cartridge.built.code.select { |_, place| place.address < 0x4000 }.map { |name, place| [name, place.address] }.sort_by(&:last)
      spent.sum do |key, took|
        address = key & 0xFFFF
        next 0 unless address < 0x4000

        at = starts.bsearch_index { |_, start| start > address } || starts.length
        at.positive? && starts[at - 1].first.to_s.match?(SOUND_ROUTINES) ? took : 0
      end / FRAMES_MEASURED
    ensure
      core&.destroy
    end
  end

  def test_a_fast_song_costs_within_two_per_cent_of_a_frame_over_a_frame_at_a_time
    assert_operator cycles_a_frame(true) - cycles_a_frame(false), :<=, MOST_OVER_LEGACY
  end
end
