# frozen_string_literal: true

require "test_helper"
require "stringio"

# A picture's place in the art is a double word in the 32-bit program DOS builds by default, and a
# word in the 16-bit one. What that changes: which games fit, what is refused and in what words, and
# what drawing costs.
#
# The budgets are DOSBox cycles (one for each instruction, so a segment load or a prefix byte costs
# nothing there) as the other DOS cost tests count them, ours and not another console's. Each is
# about a tenth above what the drawing costs, and no drawing costs the 32-bit program more than the
# 16-bit one.
class TestDOSFlatPictures < Minitest::Test
  VBlank::Testing::InRactors.share_constants(self)

  DOS = VBlank::IR::Backends::DOS
  FRAME_CYCLES = 359_200

  SMALL = ([:red, :transparent, :green, :blue] * 16).freeze # 8 by 8
  BIG = ([:red, :transparent, :green, :blue] * 256).freeze  # 32 by 32
  HOLLOW = (([:red] + ([:transparent] * 31)) * 32).freeze   # its first column alone

  # What one of each drawing costs: a game that does it +few+ times a pass against one that does it
  # +many+ times.
  COSTS = {
    picked_blit: { few: 1, many: 17, most: 800 },  # an 8 by 8 picture picked from a list by a number
    digit: { few: 1, many: 9, most: 600 },         # one digit of draw_number
    column: { few: 1, many: 17, most: 1450 },      # 100 rows of a column
    overlap: { few: 1, many: 9, most: 6300 },      # two 32 by 32 pictures walked to the end
    sprite: { few: 1, many: 9, most: 2200 },       # an 8 by 8 sprite placed and drawn as it moves
    turned_sprite: { few: 1, many: 3, most: 17_200 } # a 16 by 16 sprite turned
  }.freeze

  COSTS.each do |drawing, cost|
    define_method(:"test_a_#{drawing}_costs_under_#{cost[:most]}_cycles_and_no_more_than_on_the_16_bit_build") do
      flat = cycles(drawing, VBlank::Console::NO_VARIANT)

      assert_operator flat, :<, cost[:most], "#{drawing} costs #{flat.round} cycles"
      assert_operator flat, :<=, cycles(drawing, :sixteen_bit) + 1, "#{drawing} on the 32-bit build against the 16-bit one"
    end
  end

  def test_a_32_bit_game_keeps_its_pictures_past_64k
    built = DOS.new.build(game_of_big_pictures.program(console: :dos, variant: :none))

    assert_operator built.bytes.bytesize, :>, 128 * 1024
  end

  # A 16-bit program's places are words, so its pictures are one segment: leaving the variant out is
  # the mend.
  def test_a_16_bit_game_with_pictures_past_64k_is_told_to_leave_the_variant_out
    error = assert_raises(DOS::LoweringError) { DOS.new.build(game_of_big_pictures.program(console: :dos, variant: :sixteen_bit)) }

    assert_match(/pictures and tables are \d+ bytes.*remove dos: sixteen_bit/, error.message)
    refute_match(/smaller/, error.message)
  end

  # A 32-bit program reads its maps through 32 bits, so a scene's can be past 64K. Each of these
  # two is 72,200 bytes, and the view goes to their far end.
  def test_a_32_bit_game_with_maps_past_64k_plays_them
    program = VBlank.game("DOSGAME", consoles: %i[dos]) do
      screen :tiled, backdrop: :black
      image(:ground, "#" => :gray) { (["#" * 8] * 8).join("\n") }
      image(:stud, "#" => :red, "." => :blue) { (["#..#....", ".##....."] * 4).join("\n") }
      tiles :plain, "#" => :ground, "s" => :stud
      one = Array.new(190) { |r| Array.new(190) { |c| (((r * 3) + c) % 5).zero? ? "s" : "#" }.join }
      field = background :field, tiles: :plain, map: { one: one, two: one.reverse }
      step = 0
      game_loop do
        step += 1
        field.scroll_to step * 170, step * 185
        field.set_tile 180, 188, "s" if step == 8
        field.show_map :two if step == 5
      end
    end.program(console: :dos, variant: :none)

    DOS::CheckedRun.new.run(program, frames: 10)
  end

  # The art keeps a picture's width and height in a word each.
  def test_a_picture_wider_than_65535_pixels_is_refused_in_plain_words
    game = VBlank.game("DOSGAME", consoles: %i[dos]) do
      screen :bitmap
      image :strip, width: 65_536, height: 1, data: [:red] * 65_536
      game_loop { blit :strip, 0, 0 }
    end
    error = assert_raises(DOS::LoweringError) { DOS.new.build(game.program(console: :dos, variant: :none)) }

    assert_match(/65536 by 1 pixels.*at most 65535 pixels each way/, error.message)
  end

  private def game_of_big_pictures
    VBlank.game("DOSGAME", consoles: %i[dos]) do
      screen :bitmap
      names = Array.new(5) do |number|
        image :"wall#{number}", width: 160, height: 160, data: [%i[red blue green white cyan][number]] * (160 * 160)
        :"wall#{number}"
      end
      picked = 0
      game_loop do
        picked = (picked + 1) % 5
        blit names, 0, 0, showing: picked
      end
    end
  end

  private def cycles(drawing, variant)
    few, many = COSTS.fetch(drawing).values_at(:few, :many)
    (awake(drawing, variant, many) - awake(drawing, variant, few)) * FRAME_CYCLES / (many - few)
  end

  private def awake(drawing, variant, count)
    game = VBlank.game("FLATPICTURE #{drawing} #{variant} #{count}", consoles: %i[dos], variants: { dos: variant }) do
      screen :bitmap
      image :small, width: 8, height: 8, data: SMALL
      image :other, width: 8, height: 8, data: SMALL.reverse
      image :big, width: 32, height: 32, data: BIG
      image :hollow, width: 32, height: 32, data: HOLLOW
      image :square, width: 16, height: 16, data: [:red, :green] * 128
      x = 0
      d = 0
      case drawing
      when :picked_blit
        game_loop do
          x = (x + 1) & 63
          d ^= 1
          count.times { blit %i[small other], x, 10, showing: d }
        end
      when :digit
        game_loop do
          d = (d + 1) & 7
          count.times { draw_number d, 100, 100, :white }
        end
      when :column
        game_loop do
          x = (x + 1) & 63
          count.times { draw_column_at :big, slice: x & 31, x: x, top: 20, height: 100 }
        end
      when :overlap
        one = sprite :hollow, at: [10, 10], over_picture: true
        two = sprite :hollow, at: [40, 10], over_picture: true
        two.x = 10
        game_loop { count.times { x += 1 if one.overlaps?(two) } }
      when :sprite
        made = Array.new(count) { |i| sprite :small, at: [10 + (i * 12), 10 + (i * 9)], over_picture: true }
        game_loop { made.each { |s| s.x += 1 } }
      when :turned_sprite
        made = Array.new(count) { |i| sprite :square, at: [10 + (i * 40), 40], over_picture: true }
        game_loop do
          d += 3
          made.each { |s| s.angle = d }
        end
      end
    end
    built = game.build_rom(console: :dos, variant: variant, out: StringIO.new, err: StringIO.new, profile: false)
    1 - built.profile(out: StringIO.new, settle: 10, frames: 30).idle_share
  end
end
