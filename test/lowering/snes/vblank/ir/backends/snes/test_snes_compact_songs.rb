# frozen_string_literal: true

require "test_helper"

# A game's songs as the program on the Super Nintendo's sound unit reads them (SNES::CompactSongs): a
# few bytes a note, sent into the sound unit's memory beside the recordings, since the SPC700 cannot
# read the cartridge (fullsnes, "SNES APU Memory"). The format is the lowering's contract with that
# program, so its bytes are held here; a game whose sounds do not fit the sound memory with its
# songs plays them from the console's own player instead.
class TestSNESCompactSongs < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  COMPACT = SNES::CompactSongs

  # Two square parts, a quarter of eight frames each at tempo 450: A4 then a rest over A3 for a half.
  TUNE = VBlank.game("TUNE", consoles: %i[gba snes]) do
    enable_sound
    song :tune do
      tempo 450
      voice(:lead) do
        note :A4, :quarter
        rest :quarter
      end
      voice(:bass) do
        duty :quarter
        volume 8
        note :A3, :half
      end
    end
    game_loop { play_song :tune }
  end

  private def songs = COMPACT.of(TUNE.program(console: :snes))

  # The pitch table: A4 (440 a second on the 32-sample square, 14080 samples a second, pitch $070A by
  # fullsnes's $1000 for 32000) on the half square's long recording, and A3 ($0385) on the quarter's.
  def test_each_pitch_and_source_is_a_row_once
    assert_equal [[0x070A, SNES::Samples.source(:half, 32), 440],
                  [0x0385, SNES::Samples.source(:quarter, 32), 220]], songs.rows
  end

  # The songs laid out are the pitch table and the parts' streams, and nothing naming the parts: a
  # switch copies a song's opening in from the program's own tables (SoundProgram, "A song
  # switched to"). The lead's stream is ten bytes and the bass's eight (below).
  def test_the_songs_hold_the_pitch_table_and_the_streams_alone
    laid = songs.bytes_at(0x4000)

    assert_equal (2 * 3) + 10 + 8, laid.size
    assert_equal laid.size, songs.size
  end

  # The lead: no wait, its volume (12, eight steps of the register a step), A4, eight frames, the rest,
  # eight frames to the song's end and none back from it to the loop, and the way back to its first
  # event. The bass: its volume (8), A3, sixteen frames, and back.
  def test_each_part_is_a_wait_then_events_and_a_way_back
    laid = songs.bytes_at(0x4000)
    placed = songs.layout(0x4000).parts
    lead_at, bass_at = placed.first.map(&:at)

    assert_equal [1, 2], [placed.size, placed.first.size]
    assert_equal [1, 2], placed.first.map { |part| part.part.channel }
    lead = [0, COMPACT::VOLUME, 96, 0, 8, COMPACT::REST, 8, COMPACT::LOOP, (lead_at + 1) & 0xFF, (lead_at + 1) >> 8]
    bass = [0, COMPACT::VOLUME, 64, 1, 16, COMPACT::LOOP, (bass_at + 1) & 0xFF, (bass_at + 1) >> 8]

    assert_equal lead, laid[(lead_at - 0x4000), lead.size]
    assert_equal bass, laid[(bass_at - 0x4000), bass.size]
  end

  # Only the first square part slides (CompactSongs, "Slides"), as only the Advance's first square
  # voice has a sweep: a bass that asks for a slide lays out no slide's steps and costs the wake
  # nothing more than a bass that holds, where a lead that slides lays them out.
  def test_only_the_first_square_part_lays_out_a_slide
    held, bass, lead = [nil, :bass, :lead].map { |sliding| sliding_game(sliding).program(console: :snes) }

    refute COMPACT.of(bass).slides?, "the bass's slide is never played"
    assert COMPACT.of(lead).slides?, "the lead's slide is"
    assert_equal SNES::EffectWakeCost.from_program(held).wake_parts, SNES::EffectWakeCost.from_program(bass).wake_parts
  end

  # Where a recorded note sits (Audio::Pan) is a byte before it, where it sits elsewhere than the note before:
  # the far side's share and which side that is (CompactSongs.lane_pan), nought for the middle. A glide
  # that names no side says none, and the way back says it again, as the part's last note reaches it too.
  def test_a_recorded_notes_side_is_set_before_it
    program = panned_game.program(console: :snes)
    compact = COMPACT.of(program, recorded: COMPACT.recorded_sounds_as_logged(program))
    half_right, all_left = (32 << 1) | 1, 0x80 | 1 # the far side the right, at 32 of 64; and the left, at nought
    way_back = [COMPACT::LOOP]
    stream = compact.bytes_at(0).drop(compact.layout(0).parts.last.first.at) # the song's, past the effect's
    expected = [0, COMPACT::VOLUME, 0, COMPACT::LANE_PAN, half_right, 0, 2, COMPACT::GLIDE, 1, 2, COMPACT::LANE_PAN, all_left, COMPACT::GLIDE_LOUD, 1, 2,
                COMPACT::LANE_PAN, 0, 0, 2, 0, 2, *way_back]
    assert_equal expected, stream.first(expected.size)

    # An effect's events name each one's side in their last byte, and above its row whether it glides, and
    # whether its glide names a volume and a side.
    kind = COMPACT::EVENT_LANE | 1
    script = compact.bytes_at(0).drop(compact.scripts_at(0).first)
    sounds = Array.new(5) { SNES::Runtime::SoundProgram::EVENT_SOUNDS }
    events = sounds.zip([0, 1, 1, 0, 0], [0, COMPACT::SCRIPT_GLIDES, COMPACT::SCRIPT_GLIDES | COMPACT::SCRIPT_GLIDE_PAN, 0, 0], [half_right, half_right, all_left, 0, 0])
    laid = events.map { |sound, row, glide, pan| [1, 0, sound, kind, row, glide, 0, pan, 1, 0] }
    assert_equal laid.flatten, script.first(50)
  end

  # A song of a recorded part that pans, and an effect of the same notes.
  private def panned_game
    note = ->(at, key, **given) { VBlank::Audio::Score::Note.new(at: at, key: key, length: 2, **given) }
    notes = [note.call(0, :C4), note.call(2, :E4, glides: true), note.call(4, :E4, glides: true, pan: :right), note.call(6, :C4, pan: :center), note.call(8, :C4, pan: 0)]
    score = VBlank::Audio::Score.new(tempo: 150, length: 10, parts: [VBlank::Audio::Score::Part.new(plays: :organ, pan: -0.5, notes: notes)])
    VBlank.game("PANNED", consoles: %i[gba snes]) do
      enable_sound
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0
      sfx = sound_effects :sfx, { turn: score }
      songs(:tune, { turn: score.with(loop_from: 0) })
      game_loop do
        play_song :"tune.turn"
        sfx.play :turn
      end
    end
  end

  # A wave or noise note at a volume of its own takes a row of its own only where the program's log
  # cannot tell its volume from its part's others (CompactSongs, "Sides and volumes of the console's
  # voices"). A wave part at 10: a note naming 10 is the note naming none, one at 15 is another
  # waveform and so another row, and one at 11, whose waveform is the one at 10, a row of its own. A
  # drum at 9: hits naming 9 and 5 are the hit naming none, their volumes logged by their levels.
  def test_a_note_at_its_own_volume_takes_a_row_only_where_the_log_needs_one
    game = VBlank.game("OWN ROWS", consoles: %i[gba snes]) do
      enable_sound
      song :tune do
        tempo 450
        voice(:pad, plays: :sine) { |v| v.volume 10; [nil, 10, 15, 11].each { |own| v.note :C4, :eighth, volume: own } }
        voice(:drum, plays: :noise) { |v| v.volume 9; [nil, 9, 5].each { |own| v.note :C2, :eighth, volume: own } }
      end
      game_loop { play_song :tune }
    end
    program = game.program(console: :snes)
    rows = COMPACT.of(program, waves: SNES.new.build(program).built.sound_voicing.waves).rows

    assert_equal({ nil => 2, 11 => 1 }, rows.select { |row| row[2] == 262 }.map { |row| COMPACT.row_field(row, :named_volume) }.tally, "the pad's notes")
    assert_equal 1, rows.count { |row| row[2] == 65 }, "the drum's hits"
  end

  # A wait of a byte's worth or more is three bytes: a whole note at tempo 30 is 480 frames.
  def test_a_long_wait_takes_two_bytes_after_its_mark
    long = VBlank.game("LONG", consoles: %i[gba snes]) do
      enable_sound
      song(:long) { tempo 30
                    voice(:lead) { note :A4, :whole } }
      game_loop { play_song :long }
    end
    compact = COMPACT.of(long.program(console: :snes))
    stream = compact.bytes_at(0)[compact.layout(0).parts.first.first.at, 6]

    assert_equal [0, COMPACT::VOLUME, 96, 0, COMPACT::LONG_WAIT, 0xE0], stream
  end

  # A game whose songs do not fit in the sound memory beside the sound program plays them from the
  # console's own player, which keeps them in the cartridge, and one a hundred notes shorter that
  # fits stays on the program: notes each at a volume other than the one before, four bytes each,
  # about 61,400 bytes of songs beside the program and its waves. The game moved plays as the
  # interpreter does.
  def test_a_game_whose_songs_do_not_fit_beside_the_sound_program_plays_on_the_console_player
    near = SNES.new.build(notes_game(15_300).program(console: :snes)).built
    over = SNES.new.build(notes_game(15_400).program(console: :snes)).built

    assert near.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "fifteen thousand three hundred notes on the sound program"
    refute over.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "fifteen thousand four hundred on the console's player"
    SNES::CheckedRun.new.run(notes_game(15_400).program(console: :snes), frames: 60)
  end

  # Songs that do not fit beside the sound program and the recordings are refused there with each
  # size named (Runtime::Sound#image), which SNES#build takes as the cue to play them from the
  # console's own player: seventeen thousand notes.
  def test_songs_that_do_not_fit_beside_the_sound_program_are_refused_naming_the_sizes
    error = assert_raises(SNES::Runtime::Sound::TooBig) do
      SNES::Runtime::Sound.image([], songs: COMPACT.of(notes_game(17_000).program(console: :snes)))
    end

    assert_match(/sound does not fit in the Super Nintendo's sound memory/, error.message)
    assert_match(/The songs use 680\d\d bytes/, error.message)
    assert_match(/room for 64192 bytes/, error.message)
  end

  # A game of +count+ notes of a song, each at a volume other than the one before.
  private def notes_game(count)
    VBlank.game("BIG", consoles: %i[gba snes]) do
      enable_sound
      song :big do
        tempo 900 # a sixteenth a frame
        voice(:lead) { count.times { |i| note(:A4, :sixteenth, volume: i.even? ? 12 : 11) } }
      end
      game_loop { play_song :big }
    end
  end

  # A lead and a bass, the part named by +sliding+ (:lead, :bass or nil) sliding its note up.
  private def sliding_game(sliding)
    VBlank.game("SLIDE", consoles: %i[gba snes]) do
      enable_sound
      song :band do
        tempo 150
        voice(:lead) { |v| v.note :C5, :quarter, **(sliding == :lead ? { slide_up: :slow } : {}) }
        voice(:bass) { |v| v.note :A3, :quarter, **(sliding == :bass ? { slide_up: :slow } : {}) }
      end
      game_loop { play_song :band }
    end
  end
end
