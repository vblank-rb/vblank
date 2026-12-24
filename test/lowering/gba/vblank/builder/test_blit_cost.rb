# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

# What one more `blit` of a picture already drawn costs on the Advance's cartridge.
#
# A copy by the console's copy engine is set up by writing three registers, a source, a
# destination and a control word (GBATEK, "DMA Transfers"), and the clipping around it is the same
# whatever the picture. So it can be written once, as a routine that takes the picture and the
# place in registers, leaving a `blit` site the setup of those registers and a call.
class TestBlitCost < Minitest::Test
  include EmulatorSupport

  MOST_BYTES_FOR_ONE_MORE_SITE = 100

  # The cycles of a frame for ten 16x16 pictures. The solid budget is what the same ten cost with
  # the copy written out at each `blit`, which a call must not be slower than. See-through ones,
  # with one pixel in four drawn, are held to little more than that and far under what they cost
  # written out, as only their drawn pixels are listed.
  MOST_CYCLES_FOR_TEN_SOLID = 13_500
  MOST_CYCLES_FOR_TEN_SEE_THROUGH = 14_000

  def test_one_more_blit_of_a_solid_picture_is_a_call
    assert_cheap_site(width: 5) { |x| blit :ship, x, 10 }
  end

  def test_one_more_blit_of_a_see_through_picture_is_a_call
    assert_cheap_site(width: 5, see_through: true) { |x| blit :ship, x, 10 }
  end

  def test_one_more_blit_on_the_tear_free_screen_is_a_call
    assert_cheap_site(width: 6, tear_free: true) { |x| blit :ship, 10, x }
  end

  def test_one_more_blit_of_a_list_of_pictures_is_a_call
    assert_cheap_site(width: 5) { |x| blit %i[ship other third fourth], x, 10, showing: x }
  end

  def test_ten_solid_pictures_are_no_slower_for_being_drawn_by_a_call
    spent = blit_cycles { |_row, _column| true }

    assert_operator spent, :<, MOST_CYCLES_FOR_TEN_SOLID, "ten solid blits cost #{spent} cycles"
  end

  def test_ten_see_through_pictures_cost_their_drawn_pixels
    spent = blit_cycles { |row, column| ((row + column) % 4).zero? }

    assert_operator spent, :<, MOST_CYCLES_FOR_TEN_SEE_THROUGH, "ten see-through blits cost #{spent} cycles"
  end

  # The cycles of a frame that draws ten 16x16 pictures, whose drawn pixels the block picks, less
  # the same frame of a game that draws none.
  private def blit_cycles(&drawn)
    require_emulator!
    art = Array.new(16) { |row| Array.new(16) { |column| drawn.call(row, column) ? "r" : "." }.join }.join("\n")
    [10, 0].map do |count|
      game = VBlank.game("BLITCOST", consoles: %i[gba]) do
        screen :bitmap
        image(:ship, "r" => :red, "." => :transparent) { art }
        # `var`: nothing writes it, and a plain number would be a constant.
        x = var :x, 2
        game_loop do
          count.times { |k| blit :ship, x + ((k % 8) * 20), 10 + ((k / 8) * 20) }
          wait_vblank
        end
      end
      frame_cycles(game.build_rom(console: :gba, out: StringIO.new, err: StringIO.new, profile: false))
    end.inject(:-)
  end

  private def frame_cycles(rom)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "blit.gba")
      rom.write(path)
      probe = VBlank::Diagnostics::Emulator.probe(path)
      begin
        cost = probe.frame_cost(settle: 10, keys: nil)
        [cost.busy_cycles, cost.active_cycles].max
      ensure
        probe.close
      end
    end
  end

  # A column reads a see-through picture's pixels where they are, and the blit reads the same ones.
  def test_a_see_through_picture_a_column_also_reads_is_in_the_cartridge_once
    colors = %i[transparent red green blue white yellow cyan magenta]
    builder = Builder.new
    builder.instance_eval do
      screen :bitmap
      image :ship, width: 2, height: 4, transparent: true, data: colors
      # `var`: nothing writes it, and a plain number would be a constant.
      x = var :x, 3
      game_loop do
        blit :ship, x, 10
        draw_column_at :ship, slice: 0, x: 40, top: 10, height: x
      end
    end
    builder.finalize_program
    pixels = builder.program.walk.find { |node| node.kind == :bitmap }.pixels

    assert_equal 1, GBA.new.lower(builder.program).b.scan(pixels).size
  end

  # The bytes of cartridge a second site of the block's blit adds.
  private def assert_cheap_site(width:, see_through: false, tear_free: false, &statement)
    one, two = [1, 2].map { |sites| cartridge_bytes(sites, width, see_through, tear_free, statement) }

    assert_operator two - one, :<, MOST_BYTES_FOR_ONE_MORE_SITE,
                    "a second blit site added #{two - one} bytes of cartridge"
  end

  private def cartridge_bytes(sites, width, see_through, tear_free, statement)
    first = see_through ? "." : "r"
    art = (["#{first}#{'r' * (width - 1)}"] * 7).join("\n")
    builder = Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: tear_free
      %i[ship other third fourth].each { |name| image(name, "r" => :red, "." => :transparent) { art } }
      x = 3
      game_loop do
        sites.times { instance_exec(x, &statement) }
        x += 1
      end
    end
    builder.finalize_program
    GBA.new.lower(builder.program).bytesize
  end
end
