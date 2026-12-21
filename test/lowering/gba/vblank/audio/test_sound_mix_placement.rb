# frozen_string_literal: true

require "test_helper"
require "music_fade_game"

# Where the sound of each frame is mixed is one fact with one source for both sides: the Advance's
# kit says whether a program's mix is made in the blank's handler
# (Console::Kit#sound_mixes_in_blank_handler?), the interpreter's timeline places its slices by it
# (IR::SoundTimeline.of), and the cartridge's lowering decides for itself from what it built
# (GBA#mixes_at_first_line?). The two are held to one answer here, for the game with rows fed by the
# display's per-line interrupt and the game without.
class TestSoundMixPlacement < Minitest::Test
  WAKES = Rational(MusicFadeGame::CLOCK, 131_072)

  private def cartridge_mixes_at_first_line?(program)
    gba = VBlank::IR::Backends::GBA.new
    gba.lower(program)
    gba.mixes_at_first_line?
  end

  private def interpreter_mixes_at_first_line?(program)
    VBlank::IR::SoundTimeline.of(program).mix_early_cycles.positive?
  end

  def test_a_game_without_bends_mixes_at_the_first_line_on_both
    program = MusicFadeGame.program(WAKES)

    assert cartridge_mixes_at_first_line?(program)
    assert interpreter_mixes_at_first_line?(program)
  end

  def test_a_game_with_bends_fed_by_interrupts_mixes_in_the_blank_on_both
    program = MusicFadeGame.bent_program(WAKES)

    refute cartridge_mixes_at_first_line?(program)
    refute interpreter_mixes_at_first_line?(program)
  end

  # A mix a test names is the one the interpreter makes, bent game or not.
  def test_a_mix_a_test_names_is_kept_for_a_bent_game
    program = MusicFadeGame.bent_program(WAKES)
    named = VBlank::IR::SoundTimeline.of(program, mix_lines_before_blank: 160)

    assert_equal 160 * program.described_console.cycles_a_line, named.mix_early_cycles
  end

  # A game that plays no recording has no mix to place, and the cartridge says no for it, which the
  # interpreter's timeline does not (it knows only the console and the rows). Its mixed sound is
  # silent either way, so where it is placed moves nothing.
  def test_a_game_without_recordings_has_no_mix_to_place
    program = VBlank.game("BEEPONLY", consoles: %i[gba]) do
      screen :bitmap
      enable_sound
      pass = var :pass, 0
      game_loop do
        pass += 1
        beep 440, duty: :half, decay: :medium, volume: 8 if pass == 3
      end
    end.program

    refute cartridge_mixes_at_first_line?(program)
    assert_empty VBlank::IR::Backends::Reference.new.run(program, frames: 20).mixed_sound.flatten.reject(&:zero?)
  end
end
