# frozen_string_literal: true

require "test_helper"
require "all/vblank/builder/test_sound_before_the_end"
require "tmpdir"

# The Advance's cartridge of a program that runs off its end: it asks its voice once, however long
# the console runs, and a song it asked for as its last line is played.
class TestSoundBeforeTheEndCartridge < Minitest::Test
  include SoundBeforeTheEndGames

  Triggers = VBlank::IR::Backends::GBA::SoundClock::TRIGGERS
  TRIGGER_BIT = VBlank::IR::Backends::GBA::SoundClock::TRIGGER_BIT
  VOICES = Ractor.make_shareable({ beep: 2, wave: 3, noise: 4 })
  FRAMES = 30

  # How many times each voice was struck in FRAMES frames of the cartridge of +program+.
  private def strikes(program)
    require_emulator!
    built = VBlank::Cartridge::AdvanceBuild.cartridge_for(program, title: "END")
    Dir.mktmpdir do |dir|
      built.write("#{dir}/end.gba")
      core = RubyGBAEmulator::Core.new("#{dir}/end.gba")
      Triggers.each_value { |address| core.watch(address, true) }
      struck = Hash.new(0)
      FRAMES.times do
        core.run_frame
        core.take_changes.each { |change| struck[Triggers.key(change[:address])] += 1 if change[:now].anybits?(TRIGGER_BIT) }
      end
      core.destroy
      struck
    end
  end

  SoundBeforeTheEndGames::GAMES.merge(SoundBeforeTheEndGames::DRIVER_GAMES).each do |name, game|
    define_method(:"test_#{name}_strikes_its_voice_once") do
      program = ends_after(name, SoundBeforeTheEndGames::GAMES.merge(SoundBeforeTheEndGames::DRIVER_GAMES))

      assert_equal({ VOICES.fetch(game[:asks]) => 1 }, strikes(program))
    end
  end

  # The program's end is the end of its pass, so a song asked for on the way out starts, as it does
  # after a `halt`.
  def test_a_song_asked_for_as_the_last_line_is_played
    assert_operator strikes(ends_after_asking_for_a_song).fetch(1, 0), :>=, 1
  end

  private def ends_after_asking_for_a_song
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      enable_sound
      sound_driver
      music = songs :music, [SoundBeforeTheEndGames::TUNE]
      wait_vblank
      music.play 0
    end
    b.finalize_program
    b.program
  end
end
