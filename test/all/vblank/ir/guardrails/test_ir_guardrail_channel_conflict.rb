# frozen_string_literal: true

require "test_helper"
require "build_words"

# The channel-conflict guardrail: warn (never error) when a program plays a
# two-part song AND beeps. A two-part song's second part needs the same sound
# voice beeps play on, so the two cut each other off — a silent footgun unless you
# know the console has only so many voices. Advisory: the build still produces a ROM.
class TestChannelConflictGuardrail < Minitest::Test
  include VBlank::IR::Build
  include BuildWords

  Check = VBlank::IR::Guardrails::Checks::ChannelConflict

  private def duet
    song(:duet, total_frames: 4, voices: [
      VBlank::Audio::Music::Part.new(events: [[0, 262]]),
      VBlank::Audio::Music::Part.new(events: [[0, 131]], volume: 8),
    ])
  end

  private def solo
    song(:solo, events: [[0, 262]], total_frames: 4)
  end

  # A two-part song playing alongside a beep warns, names the song, and explains
  # the shared voice.
  def test_a_two_part_song_with_a_beep_warns
    prog = program(enable_sound, duet, loop_(wait_vblank, play_song(:duet), beep(:high)))
    findings = Check.new.detect(prog)
    assert_equal 1, findings.length
    assert findings.first.warning?, "the channel conflict is advisory, not a hard error"
    assert_match(/duet/, findings.first.message)
    assert_match(/beep/, findings.first.message)
  end

  # A one-part song leaves the effect voice free, so beeps are fine.
  def test_a_one_part_song_with_a_beep_is_quiet
    prog = program(enable_sound, solo, loop_(wait_vblank, play_song(:solo), beep(:high)))
    assert_empty Check.new.detect(prog)
  end

  # A two-part song with no beeps anywhere has nothing to collide with.
  def test_a_two_part_song_without_beeps_is_quiet
    prog = program(enable_sound, duet, loop_(wait_vblank, play_song(:duet)))
    assert_empty Check.new.detect(prog)
  end

  # A two-part song that's defined but never played can't conflict with a beep.
  def test_an_unplayed_two_part_song_is_quiet
    prog = program(enable_sound, duet, loop_(wait_vblank, beep(:high)))
    assert_empty Check.new.detect(prog)
  end

  # --- a console whose beep has a voice of its own ---

  # A game with a two-part song and a beep.
  private def duet_and_beep_game(console)
    VBlank.game("DUET", consoles: [console]) do
      screen :bitmap
      song :duet do
        tempo 120
        voice { note :C4, :quarter }
        voice { note :C3, :quarter }
      end
      play_song :duet
      game_loop { beep :high if pressed(:a) }
    end
  end

  private def duet_and_beep_on(console)
    duet_and_beep_game(console).program(console: console)
  end

  private def duet_and_beep_words(console, for_computer:)
    build_words_for(duet_and_beep_game(console), console: console, for_computer: for_computer)
  end

  SHARED_VOICE_WARNING = "uses the same sound voice as your beeps."

  # On DOS no song part plays on the beep's voice, so the two never interrupt each other.
  def test_a_two_part_song_with_a_beep_is_quiet_on_dos
    assert_empty Check.new.detect(duet_and_beep_on(:dos))
  end

  # A DOS game built for a computer plays its beep on the voice of the song's second part, as
  # every computer build does, so the two interrupt each other there.
  def test_a_computer_build_of_a_dos_game_warns
    said = duet_and_beep_words(:dos, for_computer: true)

    assert_includes said, "In the computer version of this game, its second part #{SHARED_VOICE_WARNING}"
    assert_includes said, "The DOS build gives the beep a voice of its own."
    assert_includes said, "use `built_for_computer?`"
  end

  def test_the_dos_cartridge_build_does_not_warn
    refute_includes duet_and_beep_words(:dos, for_computer: false), SHARED_VOICE_WARNING
  end

  # An Advance cartridge shares the voice too, so neither of its builds speaks of a computer.
  def test_the_advance_keeps_its_words_on_both_builds
    [false, true].each do |for_computer|
      said = duet_and_beep_words(:gba, for_computer: for_computer)

      assert_includes said, "Its second part #{SHARED_VOICE_WARNING} The console has only a few voices."
      refute_includes said, "computer version"
    end
  end

  def test_the_same_game_warns_on_the_advance
    assert_equal [:channel_conflict], Check.new.detect(duet_and_beep_on(:gba)).map(&:check)
  end

  # --- the other two voices the console plays itself ---
  #
  # There is one wave voice and one noise voice, so a single part on either already shares it
  # with the matching sound effect — where a beep only collides with a song's second square
  # part. Same warning, same reason, and the build still produces a ROM.

  private def pad
    song(:pad, total_frames: 4, voices: [VBlank::Audio::Music::Part.new(events: [[0, 262]], wave: :triangle)])
  end

  private def drums
    song(:drums, total_frames: 4, voices: [VBlank::Audio::Music::Part.new(events: [[0, 262]], noise: true)])
  end

  def test_a_wave_part_with_a_wave_sound_effect_warns
    prog = program(enable_sound, pad, loop_(wait_vblank, play_song(:pad), wave(shape: :sine, frequency: 440, volume: :full)))
    findings = Check.new.detect(prog)

    assert_equal 1, findings.length
    assert findings.first.warning?
    assert_match(/the wave voice/, findings.first.message)
    assert_match(/`wave`/, findings.first.message)
  end

  def test_a_noise_part_with_a_noise_hit_warns
    prog = program(enable_sound, drums, loop_(wait_vblank, play_song(:drums), noise(:kick)))
    findings = Check.new.detect(prog)

    assert_equal 1, findings.length
    assert_match(/the noise voice/, findings.first.message)
    assert_match(/`noise`/, findings.first.message)
  end

  # A part on one of them is quiet while nothing else plays that voice — and a beep does not
  # reach either, so it says nothing about them.
  def test_a_wave_part_with_only_beeps_is_quiet
    prog = program(enable_sound, pad, loop_(wait_vblank, play_song(:pad), beep(:high)))

    assert_empty Check.new.detect(prog)
  end

  def test_a_noise_part_with_no_noise_hits_is_quiet
    prog = program(enable_sound, drums, loop_(wait_vblank, play_song(:drums)))

    assert_empty Check.new.detect(prog)
  end

  # It's a builtin: it fires in the default validation pass.
  def test_it_runs_in_the_default_validation_pass
    prog = program(enable_sound, duet, loop_(wait_vblank, play_song(:duet), beep(:high)))
    report = VBlank::IR::Guardrails::Validator.new.run(prog, autofix: false)
    assert(report.warnings.any? { |w| w.check == :channel_conflict },
           "the channel-conflict guardrail should be registered as a builtin")
  end
end
