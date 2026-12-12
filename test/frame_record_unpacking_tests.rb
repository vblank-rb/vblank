# frozen_string_literal: true

require "digest"
require "unpacking_builders"
require "tmpdir"
require "all/vblank/builder/test_pack_poses"
require "all/vblank/builder/test_pack_poses_of_words"
require "pack_pose_read_by_the_game_games"

# The frames a game names, written by its pack's unpacking as records of VBLANK's own
# (Original::FrameRewrite, Original::FrameRecord). An unpacking is game code, so the run's player
# plays it; the answer key is the pack file the all-in-one build made, whose records the build
# worked out in Ruby from the same layouts (Original::FrameRecord::Section#bytes). The two must be
# the same file, byte for byte, for every way a layout keeps a frame.
#
# The made-up original keeps the frames of test_pack_poses.rb (five bytes a piece, a row byte, a
# big bit) and of test_pack_poses_of_words.rb (the console's own sprite entries, words, a size
# byte), the second both high byte first and low byte first. The game reads them every way those
# tests do: counted and with a count the game gives, tiles down columns and across rows.
#
# Only a build for a computer plays an unpacking, so these are not in test/all/.
module FrameRecordUnpackingTests
  include SharedConstants
  include UnpackingBuilders

  BYTES = PackPoseGames
  WORDS = PackPoseOfWordsGames
  LEFT_OUT = VBlank::Cartridge::Options.new(for_computer: true, pack_at_start: true)

  # The frame of words as its bytes, in one byte order (PackPoseOfWordsGames#frame_bytes).
  WORD_FRAME = lambda do |high_byte_first|
    word, signed = high_byte_first ? ["n", "s>"] : ["v", "s<"]
    records = WORDS::PIECES.map do |piece|
      tile_word = piece.tile | (piece.mirrored ? 0x0800 : 0) | (piece.upside_down ? 0x1000 : 0) | 0xE000
      [piece.y, ((piece.columns - 1) << 2) | (piece.rows - 1), 0x5A, tile_word, piece.x].pack("#{signed}CC#{word}#{signed}")
    end
    [WORDS::PIECES.length].pack(word) + records.join
  end
  HIGH_FIRST = WORD_FRAME.(true).freeze
  LOW_FIRST = WORD_FRAME.(false).freeze
  SMALL = BYTES::FRAME_BYTES.pack("C*").freeze

  SMALL_AT = 0x20
  HIGH_FIRST_AT = 0x40
  LOW_FIRST_AT = 0x80
  TILES_AT = 0x100
  TILES = WORDS::VIDEO.map(&MadeUpOriginalLayouts::HIGH_HALF_FIRST).join.freeze
  COPY = begin
    copy = "\0".b * (TILES_AT + TILES.bytesize)
    copy[SMALL_AT, SMALL.bytesize] = SMALL
    copy[HIGH_FIRST_AT, HIGH_FIRST.bytesize] = HIGH_FIRST
    copy[LOW_FIRST_AT, LOW_FIRST.bytesize] = LOW_FIRST
    copy[TILES_AT, TILES.bytesize] = TILES
    copy.freeze
  end
  SHA1 = Digest::SHA1.hexdigest(COPY).freeze
  SIZE = [64, 64].freeze

  # Must be InRactors.share_constants, not Ractor.make_shareable alone: tests in several Ractors
  # write COPY to a file at once (InRactors.shareable says what that does to a plain frozen String).
  VBlank::Testing::InRactors.share_constants(self)

  private def frames_original(folder)
    path = File.join(folder, "made_up.bin")
    File.binwrite(path, COPY)
    VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :genesis,
                               settings_file: File.join(folder, "made_up.yml"),
                               releases: { "Test" => { "sha1" => SHA1, "size" => COPY.bytesize } })
  end

  # The builder of a game with a pose for each way of keeping a frame, its program made. Where
  # +by_routine+, the slot of low-byte-first frames has no place in the copy and the game's
  # unpacking routine fills it; every other slot is copied as it is. Where +every_pose+, each pose
  # is a sprite of its own, all seven at one place.
  private def frames_builder(folder, options: VBlank::Cartridge::Options.new, by_routine: false, every_pose: false)
    from = frames_original(folder)
    low_first_size = LOW_FIRST.bytesize
    b = unpacking_builder(options: options)
    b.instance_eval do
      screen :tiled
      colors :hero, [:transparent, *WORDS::COLORS.drop(1)]
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :sprites, at: TILES_AT, count: WORDS::TILE_COUNT
        slots.numbers :small, at: SMALL_AT, count: SMALL.bytesize, width: :byte, signed: false
        slots.numbers :high_first, at: HIGH_FIRST_AT, count: HIGH_FIRST.bytesize, width: :byte, signed: false
        slots.numbers :low_first, at: (LOW_FIRST_AT unless by_routine), count: LOW_FIRST.bytesize, width: :byte, signed: false
        if by_routine
          slots.fill_from_copy { |copy, filled| copy.copy_bytes at: LOW_FIRST_AT, count: low_first_size, into: filled[:low_first] }
        end
      end
      frames = {
        counted: pack[:small].frame(1, layout: BYTES::FRAME),
        given: pack[:small].frame(2, layout: BYTES::FRAME.with(counted: false), count: BYTES::PIECES.length),
        fewer: pack[:small].frame(2, layout: BYTES::FRAME.with(counted: false), count: 2),
        down_columns: pack[:high_first].frame(0, layout: WORDS::FRAME),
        across_rows: pack[:high_first].frame(0, layout: WORDS::FRAME.with(tile_order: :across_rows)),
        low_first: pack[:low_first].frame(0, layout: WORDS::FRAME.with(high_byte_first: false)),
        again: pack[:small].frame(1, layout: BYTES::FRAME)
      }
      frames.each do |name, frame|
        image name, tiles: pack[:sprites], frame: frame, origin: [24, 24], colors: :hero, size: SIZE
      end
      # Two of the poses are shown, one above the other: a Game Boy Color draws ten pieces of
      # sprites on a line, and one of these pictures is eight across.
      if every_pose
        frames.each_key { |name| sprite name, at: [0, 0] }
      else
        sprite :counted, at: [0, 0]
        sprite :across_rows, at: [72, 72]
      end
      game_loop { wait_vblank }
    end
    b.finalize_program
    b
  end

  private def assert_unpacking_writes_the_builds_pack(by_routine:)
    Dir.mktmpdir do |folder|
      whole = frames_builder(folder, by_routine: by_routine)
      left_out = frames_builder(folder, options: LEFT_OUT, by_routine: by_routine)
      release = VBlank::Original::Release.from("Test", { "sha1" => SHA1, "size" => COPY.bytesize })
      unpacking = left_out.declared_data_pack.unpacking(release: release)
      played = game_player.hand_file(COPY).run(unpacking.program, frames: 40)
      unpacked = unpacking.pack_file_in(played, sha1: SHA1, build_version: "1")

      assert unpacking.finished_in?(played), "the unpacking got to its end"
      assert_nil unpacking.fault_in(played)
      assert_equal whole.made_data_pack_file.unpack1("H*"), unpacked.unpack1("H*")
      # Six frames are named, one of them twice, and each has a record with pieces in it.
      records = VBlank::Original::Pack.from_bytes(unpacked).frame_records
      assert_equal 6, unpacking.frames.sources.length
      held = Array.new(6) do |frame|
        VBlank::Original::FrameRecord.read_entry(records, entry_at: frame * VBlank::Original::FrameRecord::ENTRY_BYTES, section_at: 0)
      end
      assert_equal [3, 3, 2, 5, 5, 5], held.map { |frame| frame.pieces.length }
      shown = game_player.run(whole.program, frames: 3).screen.to_a
      assert_operator shown.flatten.uniq.length, :>, 2, "the all-in-one build draws the poses"
      assert_equal shown, game_player.hand_file(unpacked).run(left_out.program, frames: 3).screen.to_a
    end
  end

  def test_the_unpacking_writes_each_frames_record_as_the_build_does
    assert_unpacking_writes_the_builds_pack(by_routine: false)
  end

  # A slot the game's own routine fills is read for its frames once the routine has run.
  def test_the_unpacking_writes_the_frames_of_a_slot_its_routine_fills
    assert_unpacking_writes_the_builds_pack(by_routine: true)
  end

  # A frame the game reads with a reader of its own (PackPoseReadByTheGameGames), given a value
  # from each pose: the reader's sums, run on the game's values, are the routine, and write the
  # records the build worked out in Ruby from the same reader. One frame given two values is two
  # records, each its own tiles.
  def test_the_unpacking_writes_the_records_of_frames_a_games_reader_reads
    Dir.mktmpdir do |folder|
      read = ReadByTheGame.new
      whole = read.builder(folder, VBlank::Cartridge::Options.new)
      left_out = read.builder(folder, LEFT_OUT)
      copy = read.copy(folder)
      sha1 = Digest::SHA1.hexdigest(copy)
      release = VBlank::Original::Release.from("Test", { "sha1" => sha1, "size" => copy.bytesize })
      unpacking = left_out.declared_data_pack.unpacking(release: release)
      # Its tiles are 10 KB, more than the Color's work memory, a frame of the unpacking each 256
      # bytes. An unpacking is held to no cartridge's memory (Testing::BuildChecks).
      played = game_player.hand_file(copy).run(unpacking.program, frames: 80)
      unpacked = unpacking.pack_file_in(played, sha1: sha1, build_version: "1")

      assert unpacking.finished_in?(played), "the unpacking got to its end"
      assert_nil unpacking.fault_in(played)
      assert_equal whole.made_data_pack_file.unpack1("H*"), unpacked.unpack1("H*")
      shown = game_player.run(whole.program, frames: 3).screen.to_a
      assert_operator shown.flatten.uniq.length, :>, 2, "the all-in-one build draws the poses"
      assert_equal shown, game_player.hand_file(unpacked).run(left_out.program, frames: 3).screen.to_a
    end
  end

  # The games of PackPoseReadByTheGameGames, kept apart from this module's own made-up original.
  class ReadByTheGame
    include PackPoseReadByTheGameGames

    def builder(folder, options) = poses_read_by_the_game_builder(original(folder), options: options)
    def copy(folder) = File.binread(File.join(folder, "made_up_blocks.bin"))
  end

  # Frames of two slots named in turn: the unpacking writes the frames of one slot kept one way
  # in one loop, and its records land in the order the build lays them out too.
  def test_the_records_of_frames_of_two_slots_named_in_turn_are_the_builds
    Dir.mktmpdir do |folder|
      whole = interleaved_builder(folder, VBlank::Cartridge::Options.new)
      left_out = interleaved_builder(folder, LEFT_OUT)
      release = VBlank::Original::Release.from("Test", { "sha1" => SHA1, "size" => COPY.bytesize })
      unpacking = left_out.declared_data_pack.unpacking(release: release)
      played = game_player.hand_file(COPY).run(unpacking.program, frames: 40)

      assert_equal whole.made_data_pack_file.unpack1("H*"), unpacking.pack_file_in(played, sha1: SHA1, build_version: "1").unpack1("H*")
    end
  end

  # A pose of the slot of bytes, one of the slot of words, then another of the slot of bytes.
  private def interleaved_builder(folder, options)
    from = frames_original(folder)
    b = unpacking_builder(options: options)
    b.instance_eval do
      screen :tiled
      colors :hero, [:transparent, *WORDS::COLORS.drop(1)]
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :sprites, at: TILES_AT, count: WORDS::TILE_COUNT
        slots.numbers :small, at: SMALL_AT, count: SMALL.bytesize, width: :byte, signed: false
        slots.numbers :high_first, at: HIGH_FIRST_AT, count: HIGH_FIRST.bytesize, width: :byte, signed: false
      end
      given = BYTES::FRAME.with(counted: false)
      frames = { all: pack[:small].frame(2, layout: given, count: BYTES::PIECES.length),
                 words: pack[:high_first].frame(0, layout: WORDS::FRAME),
                 two: pack[:small].frame(2, layout: given, count: 2) }
      frames.each { |name, frame| image name, tiles: pack[:sprites], frame: frame, origin: [24, 24], colors: :hero, size: SIZE }
      sprite :all, at: [0, 0]
      game_loop { wait_vblank }
    end
    b.finalize_program
    b
  end

  # Seven poses of 64x64 at one place, read from the pack as the game starts: more pieces than the
  # Game Boy Color's sprite table holds, so the pieces furthest back are left out. The game as C,
  # JavaScript and Ruby each leave out the ones the interpreter does (each run's player checks
  # every frame against it), and the interpreter draws the same picture from the pack it is
  # handed as from the pack it holds.
  def test_seven_poses_at_one_place_play_alike_with_the_pack_left_out
    Dir.mktmpdir do |folder|
      whole = frames_builder(folder, every_pose: true)
      left_out = frames_builder(folder, options: LEFT_OUT, every_pose: true)
      shown = game_player.run(whole.program, frames: 3).screen.to_a

      assert_equal shown, game_player.hand_file(whole.made_data_pack_file).run(left_out.program, frames: 3).screen.to_a
    end
  end

  # An unpacking asked for before the game names all its frames writes no record of the frames
  # named after it, so a frame named after it is refused, saying when to ask.
  def test_a_frame_named_after_the_unpacking_was_made_is_refused
    Dir.mktmpdir do |folder|
      from = frames_original(folder)
      release = VBlank::Original::Release.from("Test", { "sha1" => SHA1, "size" => COPY.bytesize })
      [LEFT_OUT, VBlank::Cartridge::Options.new].each do |options|
        b = unpacking_builder(options: options)
        refused = assert_raises(ArgumentError) do
          b.instance_eval do
            colors :hero, [:transparent, *WORDS::COLORS.drop(1)]
            pack = data_pack from: from, version: "1" do |slots|
              slots.tiles :sprites, at: TILES_AT, count: WORDS::TILE_COUNT
              slots.numbers :small, at: SMALL_AT, count: SMALL.bytesize, width: :byte, signed: false
            end
            image :first, tiles: pack[:sprites], frame: pack[:small].frame(1, layout: BYTES::FRAME), origin: [24, 24],
                          colors: :hero, size: SIZE
            options.pack_at_start ? pack.unpacking(release: release) : pack.unpacking
            image :second, tiles: pack[:sprites], frame: pack[:small].frame(2, layout: BYTES::FRAME.with(counted: false), count: 2),
                           origin: [24, 24], colors: :hero, size: SIZE
          end
        end

        assert_match "image :second", refused.message
        assert_match "unpacking", refused.message
      end
    end
  end

  # Frames of one slot that overlap can hold more pieces between them than the slot does, which is
  # more than the pack keeps room for. The all-in-one build refuses them, and the unpacking stops
  # with a fault, so a shell refuses the copy rather than drawing nothing.
  def test_frames_that_overlap_past_the_packs_room_are_refused
    Dir.mktmpdir do |folder|
      overlapping = OverlappingFrames.new(folder)
      refused = assert_raises(ArgumentError) { overlapping.builder(VBlank::Cartridge::Options.new) }

      assert_match "overlap", refused.message
      assert_match "image :inner", refused.message
      left_out = overlapping.builder(LEFT_OUT)
      copy = overlapping.copy
      release = VBlank::Original::Release.from("Test", { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize })
      unpacking = left_out.declared_data_pack.unpacking(release: release)
      played = game_player.hand_file(copy).run(unpacking.program, frames: 40)
      fault = unpacking.fault_in(played)

      refute_nil fault, "the unpacking did not stop on frames that do not fit"
      assert_match "overlap", unpacking.fault_error(fault).message
    end
  end

  # Two frames of PackPoseGames' layout in a slot of eleven bytes: the outer frame at byte 0, of two
  # pieces, and the inner one at byte 1, inside the outer frame's first piece, whose first byte (1)
  # the inner frame reads as its count. Three pieces between them, where the slot holds two.
  class OverlappingFrames
    include PackPoseGames
    include UnpackingBuilders

    FRAME_BYTES = [2, 1, 0, 0, 1, 0x0E, 8, 0, 0, 1, 0x0E].freeze

    def initialize(folder)
      @folder = folder
    end

    def copy = File.binread(File.join(@folder, "made_up.bin"))

    def builder(options)
      from = original(@folder, frame_bytes: FRAME_BYTES)
      b = unpacking_builder(options: options)
      b.instance_eval do
        screen :tiled
        colors :hero, [:transparent, *COLORS.drop(1)]
        pack = data_pack from: from, version: "1" do |slots|
          slots.tiles :sprites, at: TILES_AT, count: 32, colors: 16
          slots.numbers :frames, at: FRAMES_AT, count: FRAME_BYTES.length, width: :byte, signed: false
        end
        image :outer, tiles: pack[:sprites], frame: pack[:frames].frame(0, layout: FRAME), origin: [8, 8], colors: :hero, size: [32, 32]
        image :inner, tiles: pack[:sprites], frame: pack[:frames].frame(1, layout: FRAME), origin: [8, 8], colors: :hero, size: [32, 32]
        sprite :outer, at: [40, 40]
        sprite :inner, at: [80, 40]
        game_loop { wait_vblank }
      end
      b.finalize_program
      b
    end
  end

  # The all-in-one build's unpacking writes the records too: it is the program every backend is
  # held to, handed the copy the build read.
  def test_the_all_in_one_builds_unpacking_writes_the_records_too
    Dir.mktmpdir do |folder|
      whole = frames_builder(folder, by_routine: true)
      unpacking = whole.declared_data_pack.unpacking
      played = unpacking.run_on(game_player, frames: 40)

      assert_equal whole.made_data_pack_file.unpack1("H*"), unpacking.pack_file_in(played, sha1: SHA1, build_version: "1").unpack1("H*")
    end
  end
end
