# frozen_string_literal: true

require "test_helper"
require "build_words"

require "stringio"

# The square-wave voice has a lowest pitch, 64 Hz, and a lower note is played at it — a different
# note, with nothing to say so. A song block's note names never go that low, but a pitch in Hz can,
# and a Score's MIDI keys reach it easily. The build warns, naming the note and the lowest one that
# sounds right, and still builds: the song plays, one note of it wrong.
class TestSquareNoteTooLowGuardrail < Minitest::Test
  include VBlank::IR::Build
  include BuildWords

  Check = VBlank::IR::Guardrails::Checks::SquareNoteTooLow
  Registers = VBlank::IR::Backends::GameBoySound
  Part = VBlank::Audio::Score::Part
  Note = VBlank::Audio::Score::Note

  private def detect(hz, instrument: nil)
    voice = VBlank::Audio::Music::Part.new(events: [[0, hz], [4, 0]], instrument: instrument)
    Check.new.detect(program(song(:low, total_frames: 8, voices: [voice])))
  end

  # Why it is worth saying: below the bottom, different notes come out as one pitch.
  def test_two_different_notes_under_the_bottom_sound_the_same
    assert_equal Registers.frequency_value(64), Registers.frequency_value(49)
    assert_equal Registers.frequency_value(64), Registers.frequency_value(33)
    refute_equal Registers.frequency_value(64), Registers.frequency_value(65), "C2 is above it, and in tune"
  end

  def test_a_note_under_the_bottom_warns_with_the_note_and_the_lowest_that_sounds_right
    findings = detect(49)

    assert_equal 1, findings.length
    assert findings.first.warning?, "the song still plays"
    assert_match(/49 Hz \(MIDI key 31\)/, findings.first.message)
    assert_match(/:C2 \(MIDI key 36\)/, findings.first.message)
  end

  def test_c2_and_above_is_quiet
    assert_empty detect(VBlank::Audio::Music::NOTE_FREQUENCIES[:C2])
  end

  def test_a_part_that_plays_an_instrument_has_no_such_bottom
    assert_empty detect(49, instrument: :cello)
  end

  # --- through the build ---

  private def warnings(&program)
    err = StringIO.new
    VBlank.build("LOWNOTE", console: :gba, out: StringIO.new, err: err) do
      screen :bitmap
      instance_exec(&program)
      game_loop { wait_vblank }
    end
    err.string
  end

  # --- a build for a computer ---

  # What the build tells the author of a game whose song has a note at +hz+.
  private def low_note_words(console, hz, for_computer:)
    game = VBlank.game("LOWNOTE", consoles: [console]) do
      screen :bitmap
      song(:rumble) { voice(:bass) { note hz, :quarter } }
      play_song :rumble
      game_loop {}
    end
    build_words_for(game, console: console, for_computer: for_computer)
  end

  # Words that are true of a cartridge's chip and not of a computer's sound.
  CARTRIDGE_WORDS = "that cartridge also played these notes"

  # A computer's sound code plays a square no lower than 64 Hz, whichever console the game is for,
  # so a note under that is a different note there even where the console's own chip reaches it.
  def test_a_computer_build_warns_of_a_note_under_64_hz
    %i[dos snes ps1 genesis].each do |console|
      said = low_note_words(console, 40, for_computer: true)

      assert_includes said, "The computer version of this game cannot play a square-wave note lower than 64 Hz.", console.to_s
      refute_includes said, CARTRIDGE_WORDS, console.to_s
    end
  end

  def test_the_cartridge_of_a_console_with_no_bottom_stays_quiet_under_64_hz
    %i[dos snes ps1].each do |console|
      refute_includes low_note_words(console, 40, for_computer: false), "cannot play", console.to_s
    end
  end

  # The Genesis's chip stops at 109 Hz. A computer build of the same game plays 80 Hz as written.
  def test_a_genesis_note_between_the_two_bottoms_warns_on_the_cartridge_alone
    cartridge = low_note_words(:genesis, 80, for_computer: false)

    assert_includes cartridge, "The square-wave voice cannot play a note lower than 109 Hz."
    assert_includes cartridge, CARTRIDGE_WORDS
    refute_includes cartridge, "computer version"
    refute_includes low_note_words(:genesis, 80, for_computer: true), "cannot play"
  end

  def test_the_computer_words_name_the_console_build_and_how_to_change_one_version
    { snes: "The Super Nintendo's build", genesis: "The Sega Genesis's build" }.each do |console, build|
      said = low_note_words(console, 40, for_computer: true)

      assert_includes said, "#{build} checks its notes separately.", console.to_s
      assert_includes said, "use `built_for_computer?`", console.to_s
    end
  end

  # What that advice says to do: the computer version takes a note of its own and is quiet, and
  # the cartridge keeps the note it had.
  def test_a_note_chosen_with_built_for_computer_changes_the_computer_version_alone
    game = VBlank.game("LOWNOTE", consoles: [:genesis]) do
      screen :bitmap
      hz = built_for_computer? ? 110 : 80
      song(:rumble) { voice(:bass) { note hz, :quarter } }
      play_song :rumble
      game_loop {}
    end

    assert_includes build_words_for(game, console: :genesis, for_computer: false), "plays a note at 80 Hz"
    refute_includes build_words_for(game, console: :genesis, for_computer: true), "cannot play"
  end

  # The Advance and the Color have the computer's own bottom, so these words are true there.
  def test_an_advance_or_color_game_keeps_its_words_on_both_builds
    %i[gba gbc].each do |console|
      [false, true].each do |for_computer|
        said = low_note_words(console, 40, for_computer: for_computer)

        assert_includes said, "The square-wave voice cannot play a note lower than 64 Hz.", console.to_s
        assert_includes said, CARTRIDGE_WORDS, console.to_s
      end
    end
  end

  # A square on the Super Nintendo is a recording read more slowly, so nothing plays at a bottom.
  def test_a_console_with_no_bottom_says_nothing
    findings = %i[gba snes].to_h do |console|
      builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: console))
      low = VBlank::Audio::Score.new(parts: [Part.new(notes: [Note.new(at: 0, key: 24)])])
      builder.instance_eval do
        songs(:music, { forest: low }).play :forest
        game_loop { wait_vblank }
      end
      builder.finalize_program
      [console, Check.new.detect(builder.program)]
    end

    assert_equal 1, findings[:gba].length
    assert_empty findings[:snes]
  end

  def test_a_score_names_the_part_by_its_index
    bass = Part.new(notes: [Note.new(at: 0, key: 60), Note.new(at: 24, key: 24), Note.new(at: 48, key: 28)])
    said = warnings { songs(:music, { forest: VBlank::Audio::Score.new(parts: [Part.new(notes: []), bass]) }).play :forest }

    assert_match(/Part 1 of the song :forest of :music plays a note at 33 Hz \(MIDI key 24\)/, said)
    assert_match(/2 notes that are too low/, said)
  end

  # Music lifted off a cartridge already played these notes at the bottom. A cartridge's own sound
  # engine clamps a key below C2 to C2 before the console ever sees it, so a decoded sound effect
  # with a note down there is playing what the original played, and every way out the warning
  # offers would change the sound. A Score says so, and is quiet; a hand-written part beside it
  # in the same cartridge still warns.
  def test_a_score_that_says_its_low_notes_are_clamped_is_quiet_and_others_still_warn
    low = Part.new(notes: [Note.new(at: 0, key: 27)])
    decoded = VBlank::Audio::Score.new(parts: [low], low_notes_intended: true)
    written = VBlank::Audio::Score.new(parts: [low])
    said = warnings do
      sfx = sound_effects(:sfx, { death: decoded, thud: written })
      sfx.play :death
      sfx.play :thud
    end

    refute_match(/:death/, said, "the decoded effect plays what the original played")
    assert_match(/sound effect :thud of :sfx plays a note at 39 Hz/, said)
    assert_match(/write `low_notes_intended: true` on its Score/, said, "and the warning says how")
  end

  # ...and the same for a song handed over as a Score.
  def test_a_song_that_says_its_low_notes_are_intended_is_quiet
    low = Part.new(notes: [Note.new(at: 0, key: 27)])
    decoded = VBlank::Audio::Score.new(parts: [low], low_notes_intended: true)

    refute_match(/39 Hz/, warnings { songs(:music, { cave: decoded }).play :cave })
  end

  def test_a_song_block_names_the_part_by_its_name
    said = warnings do
      song(:rumble) { voice(:bass) { note 40, :quarter } }
      play_song :rumble
    end

    assert_match(/The part :bass of the song :rumble plays a note at 40 Hz/, said)
  end
end
