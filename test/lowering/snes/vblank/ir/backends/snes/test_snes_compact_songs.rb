# frozen_string_literal: true

require "test_helper"

# A game's songs as the program on the Super Nintendo's sound unit reads them (SNES::CompactSongs): a
# few bytes a note, sent into the sound unit's memory beside the recordings, since the SPC700 cannot
# read the cartridge (fullsnes, "SNES APU Memory"). The format is the lowering's contract with that
# program, so its bytes are held here; a game whose sounds do not fit the sound memory with its
# songs is refused at build time, naming the sizes.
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

  # A game whose songs, beside the sound program and the recordings, are more than the sound memory
  # holds is refused, with each size named: seventeen thousand notes, each at a volume other than the
  # one before, four bytes each.
  def test_a_game_whose_songs_do_not_fit_is_refused_naming_the_sizes
    big = VBlank.game("BIG", consoles: %i[gba snes]) do
      enable_sound
      song :big do
        tempo 900 # a sixteenth a frame
        voice(:lead) { 17_000.times { |i| note(:A4, :sixteenth, volume: i.even? ? 12 : 11) } }
      end
      game_loop { play_song :big }
    end
    error = assert_raises(SNES::LoweringError) { SNES.new.build(big.program(console: :snes)) }

    assert_match(/sound does not fit in the Super Nintendo's sound memory/, error.message)
    assert_match(/The songs use 680\d\d bytes/, error.message)
    assert_match(/room for 64192 bytes/, error.message)
  end
end
