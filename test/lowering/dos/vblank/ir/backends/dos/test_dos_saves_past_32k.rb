# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# How big a DOS game's save file is (Runtime::Saving). The file is as big as what the records
# need, in whole K and never below 32K, and is never made shorter. A 32-bit program's places
# in it are 32 bits. A 16-bit program keeps the save in one segment, and counts its bytes in
# words. The save is kept below the first megabyte with the rest of the program.
class TestDOSSavesPast32k < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  private def keeping(items, copies:, **options)
    VBlank.game("KEEPING", consoles: %i[dos], **options) do
      screen :bitmap
      flags = list :flags, capacity: items, width: :byte
      repeat(items) { |at| flags.push(at % 100) }
      pass = 0
      loaded = 0
      last = 0
      files = save_data(:file, copies: copies) { keep flags }
      game_loop do
        pass += 1
        if pass == 2
          if files[copies - 1].good?
            files[copies - 1].load
            loaded = 1
          else
            flags[items - 1] = 77
            files[copies - 1].save
          end
        end
        last = flags[items - 1]
      end
    end
  end

  private def file_after(program, passes: 150)
    Dir.mktmpdir("dos-saves-past-32k") do |dir|
      path = File.join(dir, "GAME.EXE")
      DOS.new.build(program).write(path)
      probe = VBlank::Diagnostics::DOSProbe.new(path, hold: false)
      probe.step(passes)
      file = probe.save_memory_file
      probe.close
      file
    end
  end

  def test_records_of_32k_or_less_keep_a_file_of_32k
    program = keeping(1000, copies: 1).program(console: :dos, variant: :none)

    assert_equal 32 * 1024, file_after(program).bytesize
  end

  # 4,680 bytes of table and 8 halves of 10,020: 84,840 bytes, which 83K holds.
  def test_the_file_of_bigger_records_is_the_whole_k_that_holds_them
    program = keeping(10_000, copies: 4).program(console: :dos, variant: :none)

    assert_equal 83 * 1024, file_after(program).bytesize
  end

  def test_a_16_bit_game_saves_more_than_32k_up_to_its_segment
    program = keeping(5000, copies: 4).program(console: :dos, variant: :sixteen_bit)
    store = VBlank::IR::SaveImage.new
    DOS::CheckedRun.new(save: store).run(program, frames: 150)
    run = DOS::CheckedRun.new(save: store).run(program, frames: 150)

    assert_operator store.memory.size, :>, 32 * 1024
    assert_equal [1, 77], [run[:loaded], run[:last]]
  end

  def test_a_16_bit_game_that_saves_past_its_segment_is_told_to_leave_the_variant_out
    program = keeping(10_000, copies: 4).program(console: :dos, variant: :sixteen_bit)
    error = assert_raises(DOS::Lowering::NotMadeYet) { DOS.new.build(program) }

    assert_match(/84992 bytes \(83K\)/, error.message)
    assert_match(/remove dos: sixteen_bit/, error.message)
  end

  # A later build that drops a big record needs less than the file on the disk holds, and the
  # record it keeps lies past what it needs: the file stays, and the record is found.
  private def two_records(keeping_big:)
    VBlank.game("SHRINKS", consoles: %i[dos]) do
      screen :bitmap
      name = list :name, capacity: 8, width: :byte
      8.times { name.push 1 }
      flags = list :flags, capacity: 10_000, width: :byte
      repeat(10_000) { |at| flags.push(at % 100) }
      pass = 0
      found = 0
      save_data(:big, copies: 4) { keep flags } if keeping_big
      small = save_data(:small, copies: 1) { keep name }
      game_loop do
        pass += 1
        if pass == 2
          found = 1 if small[0].good?
          name[0] = 9
          small[0].save
        end
      end
    end.program(console: :dos, variant: :none)
  end

  def test_a_record_past_what_the_build_needs_is_found
    store = VBlank::IR::SaveImage.new
    DOS::CheckedRun.new(save: store).run(two_records(keeping_big: true), frames: 40)
    longer = store.memory.size

    assert_equal 1, DOS::CheckedRun.new(save: store).run(two_records(keeping_big: false), frames: 40)[:found]
    assert_equal longer, store.memory.size
  end

  # The build holds the program to 600K below the first megabyte, the first 32K of the save
  # not counted, and moves the code above it to fit a long one. The largest save memory is
  # worked out from what a smaller build built that way takes beside its own, then built, run
  # and saved in; a K more is refused. Each of the 28 copies has two halves of the list and 24
  # bytes, so 4 items more are 224 bytes more.
  def test_the_largest_save_memory_that_fits_is_kept_and_a_k_more_is_refused
    items_for = ->(kilobytes) { ((((kilobytes * 1024) - 4680) / 56) - 24) / 4 * 4 }
    build = ->(items) { keeping(items, copies: 28).program(console: :dos, variant: :none) }
    smaller = build.call(items_for.call(300))
    plain = DOS.new.build(smaller)
    # A limit just under what the plain build takes, so the smaller build moves its code too.
    moved = DOS.new(conventional_bytes: held_below_1_mb(plain) - 2048).build(smaller)
    assert moved.built.labels.key?(DOS::Runtime::Flat::LOW_END), "the code was not moved"
    beside = held_below_1_mb(moved) + (32 * 1024) - (300 * 1024)
    most = (DOS::MOST_CONVENTIONAL_BYTES + (32 * 1024) - beside) / 1024

    assert_equal most * 1024, file_after(build.call(items_for.call(most))).bytesize
    error = assert_raises(DOS::Lowering::NotMadeYet) { DOS.new.build(build.call(items_for.call(most + 1))) }
    assert_match(/save memory/, error.message)
  end

  # What the build counts of +exe+ below the first megabyte: what DOS loads and the pictures
  # and save memory after it, the save's first 32K left out.
  private def held_below_1_mb(exe)
    last_page, pages, header_paragraphs, extra_paragraphs = exe.bytes.unpack("@2vv@8vv")
    loaded = (pages * 512) - (last_page.zero? ? 0 : 512 - last_page) - (header_paragraphs * 16)
    loaded + (extra_paragraphs * 16) - (32 * 1024)
  end

  # 40 copies are 802K, more than a PC has below the first megabyte.
  def test_a_save_the_memory_cannot_hold_is_refused_as_too_much_memory
    program = keeping(10_000, copies: 40).program(console: :dos, variant: :none)
    error = assert_raises(DOS::Lowering::NotMadeYet) { DOS.new.build(program) }

    assert_match(/save memory/, error.message)
    assert_match(/below the first megabyte, where 600K is free/, error.message)
    assert_match(/fewer copies/, error.message)
  end

  def test_a_named_save_memory_the_records_do_not_fit_is_told_to_leave_it_out
    error = assert_raises(ArgumentError) { keeping(10_000, copies: 4, save_memory: 64).program(console: :dos, variant: :none) }

    assert_match(/save_memory: 64/, error.message)
    assert_match(/leave `save_memory:` out/, error.message)
  end
end
