# frozen_string_literal: true

require "test_helper"
require "digest"
require "tmpdir"

# FM patches read from the data pack (DSL::PackFMInstrument, `pack[:patches].fm_instrument(0)`): an instrument a part
# plays, or a note names, that the player's own copy holds as a record of 46 bytes. The answer key is the same
# instrument written by hand as an Audio::FMInstrument: the interpreter's sound log and the chip's registers, held to each
# other after every pass by Genesis::CheckedRun, must be the same.
class TestGenesisFMPatchesFromThePack < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  ChipWrites = Genesis::ChipWrites
  FMInstrument = VBlank::Audio::FMInstrument
  Score = VBlank::Audio::Score
  PackNote = VBlank::Original::PackNote

  # A patch as the copy keeps it: for each operator, multiple, detune, total level, attack, rate scaling, decay,
  # amplitude modulation, sustain rate, release, sustain level and SSG-EG, then the algorithm and the feedback.
  PATCHES = [
    { algorithm: 4, feedback: 3,
      operators: [[1, 0, 0, 31, 0, 8, 0, 0, 7, 6, 0], [14, 0, 30, 31, 1, 12, 0, 2, 15, 0, 0],
                  [1, 0, 0, 31, 0, 6, 0, 0, 7, 0, 0], [2, 3, 25, 31, 2, 10, 0, 1, 9, 4, 0]] },
    { algorithm: 7, feedback: 0,
      operators: [[1, 0, 0, 31, 0, 0, 0, 0, 15, 0, 0], [2, 1, 10, 31, 0, 0, 0, 0, 15, 0, 0],
                  [4, 5, 20, 31, 0, 0, 0, 0, 15, 0, 8], [8, 7, 30, 20, 3, 31, 0, 0, 15, 0, 0]] }
  ].freeze
  BYTES = 46
  PATCHES_AT = 0x10
  MOST = 8
  NOTES_AT = PATCHES_AT + (PATCHES.length * BYTES)
  NOTES = [[0, 24, 60, 255, 15], [24, 24, 62, 1, 15], [48, 24, 64, 255, 15], [72, 24, 65, 0, 15]].freeze

  private def patch_bytes(patch)
    patch[:operators].flatten.push(patch[:algorithm], patch[:feedback])
  end

  # Called back from the game's block, so it is public.
  def hand_instrument(patch)
    names = %i[multiple detune total_level attack rate_scaling decay amplitude_modulation sustain_rate release sustain_level ssg_eg]
    operators = patch[:operators].map do |settings|
      named = names.zip(settings).to_h
      named[:amplitude_modulation] = named[:amplitude_modulation] == 1
      named
    end
    FMInstrument.new(algorithm: patch[:algorithm], feedback: patch[:feedback], operators: operators)
  end

  private def original(folder, patches: PATCHES)
    copy = "\0".b * (NOTES_AT + (MOST * PackNote::BYTES))
    copy[PATCHES_AT, patches.length * BYTES] = patches.flat_map { |patch| patch_bytes(patch) }.pack("C*")
    copy[NOTES_AT, MOST * PackNote::BYTES] = PackNote.bytes_of(NOTES.map { |at, length, key, instrument, volume| [at, length, key, instrument, volume] }, count: MOST)
    path = File.join(folder, "made_up.bin")
    File.binwrite(path, copy)
    VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :genesis,
                               settings_file: File.join(folder, "made_up.yml"),
                               releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize } })
  end

  # A song of one FM part. +from+ reads the patches from the pack (and the notes, for +note_level+, which name the second patch on
  # some notes); else the same is written by hand.
  private def game(from: nil, note_level: false)
    test = self
    b = VBlank::Builder.new
    b.instance_eval do
      pack = from && data_pack(from: from, version: "1") do |slots|
        slots.numbers :patches, at: PATCHES_AT, count: PATCHES.length * BYTES, width: :byte, signed: false
        slots.notes :melody, at: NOTES_AT, count: MOST if note_level
      end
      first = pack ? pack[:patches].fm_instrument(0) : test.hand_instrument(PATCHES[0])
      second = pack ? pack[:patches].fm_instrument(1) : test.hand_instrument(PATCHES[1])
      notes = if !note_level then [Score::Note.new(at: 0, length: 24, key: 60), Score::Note.new(at: 24, length: 24, key: 62)]
              elsif pack then pack[:melody].notes(instruments: [second, first])
              else
                NOTES.map do |at, length, key, instrument, volume|
                  Score::Note.new(at: at, length: length, key: key, volume: volume, instrument: (instrument == 255 ? nil : [second, first].fetch(instrument)))
                end
              end
      music = songs :music, [Score.new(parts: [Score::Part.new(plays: first, notes: notes)], tempo: 150, length: 96, plays_once: true)]
      music.play 0
      game_loop { wait_vblank }
    end
    b.finalize_program
    b.program.tap { |program| program.console = :genesis }
  end

  private def checked(program, frames) = Genesis::CheckedRun.new.run(program, frames: frames)

  private def fm_registers(run) = run.chip_reads.last.last.last

  def test_a_part_that_plays_a_patch_from_the_pack_loads_what_the_same_instrument_written_by_hand_loads
    Dir.mktmpdir do |folder|
      wanted = checked(game, 40)
      played = checked(game(from: original(folder)), 40)

      assert_equal 1, played.audio.count { |entry| entry.first == :instrument }
      assert_equal wanted.audio, played.audio
      assert_equal fm_registers(wanted), fm_registers(played)
      assert_equal (3 << 3) | 4, fm_registers(played).getbyte(ChipWrites.fm_register(ChipWrites::ALGORITHM, 0))
    end
  end

  def test_a_note_that_names_a_patch_from_the_pack_changes_the_voices_instrument_as_written_by_hand
    Dir.mktmpdir do |folder|
      frames = [30, 60, 90]
      frames.each do |count|
        wanted = checked(game(note_level: true), count)
        played = checked(game(from: original(folder), note_level: true), count)

        assert_equal wanted.audio, played.audio, "after #{count} frames"
        assert_equal fm_registers(wanted), fm_registers(played), "registers after #{count} frames"
      end
      loaded = checked(game(from: original(folder), note_level: true), 90).audio.filter_map { |kind, _channel, instrument| instrument if kind == :instrument }
      assert_equal PATCHES.length, loaded.uniq.size, "both patches are loaded"
    end
  end
  def test_a_patch_with_a_setting_out_of_range_is_a_friendly_error
    Dir.mktmpdir do |folder|
      broken = PATCHES.map { |patch| patch.merge(algorithm: 9) }
      error = assert_raises(ArgumentError) { game(from: original(folder, patches: broken)) }

      assert_match(/FM patch/, error.message)
      assert_match(/algorithm/, error.message)
    end
  end
end
