# frozen_string_literal: true

require "test_helper"
require "stringio"
require "dos_frame_cycles"

# A PICTURE COPIED ONTO THE SCREEN, A SPRITE OVER IT (Runtime.emit_blit_routine): the pixels the
# interpreter has, in DOSBox's cycles.
#
# Games on a PC kept a sprite as runs of its solid pixels, or compiled it into the code that draws
# it, so that no time went on testing each pixel: Allegro's RLE sprites skip a see-through run with
# one addition and copy a solid one with the processor's string instructions
# (liballeg.org/stabledocs/en/alleg015.html). Both are a second copy of every picture, and a
# 16-bit program holds its pictures in 64 KB, so the routine tests four pixels at once instead,
# which costs no memory: four with none see-through are stored as one word.
class TestDOSBlit < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  SPRITES = 20
  SIDE = 32

  # The most cycles a pixel of a solid picture may cost, its rows' own work included. A loop that
  # tests each pixel against the see-through one and the screen's edges cannot do it in under
  # seven.
  CYCLES_A_PIXEL = 4

  BLOCK = (["#" * SIDE] * SIDE).join("\n").freeze

  # Pictures whose see-through pixels fall everywhere in a group of four: none, all four, and each
  # mix, at widths that leave one, two and three pixels over.
  WIDTHS = [1, 2, 3, 5, 6, 7, 13, 17].freeze

  def self.speckle(width)
    Array.new(9) do |y|
      Array.new(width) { |x| [x, x + y, x / 4, (x + y) / 5].sum.odd? || ((x / 4).odd? && y > 5) ? "." : "#" }.join
    end.join("\n")
  end

  def test_pictures_cut_by_every_edge_show_what_the_interpreter_shows
    DOS::CheckedRun.new.run(cut_pictures.program(console: :dos), frames: 40)
  end

  def test_a_sprites_pixels_cost_under_their_count
    profile = blocks.build_rom(console: :dos, out: StringIO.new, err: StringIO.new, profile: false)
                    .profile(out: StringIO.new, settle: 10, frames: 30)
    share = (profile.runtime + profile.game).select { |time| time.routine.start_with?("rt_sprite_blit") }.sum(&:share)
    cycles = share * DOSFrameCycles::PLAIN_SCREEN / (SPRITES * SIDE * SIDE)

    assert_operator cycles, :>, 0, "no time was found in the sprites' routine"
    assert_operator cycles, :<, CYCLES_A_PIXEL, "a pixel costs #{cycles.round(1)} cycles"
  end

  private

  def blocks
    VBlank.game("BLOCKS", consoles: %i[dos]) do
      screen :bitmap
      image(:block, "#" => :red) { BLOCK }
      clear_screen :blue
      things = Array.new(SPRITES) { |i| sprite :block, at: [(i % 5) * 60, (i / 5) * 44], over_picture: true }
      step = 0
      game_loop do
        step = (step + 1) & 15
        things.each_with_index { |thing, i| thing.x = ((i % 5) * 60) + step }
      end
    end
  end

  # Sprites that walk across the screen and off each side of it, sprites a long way off it, and
  # pictures painted inside an area, whose edges cut them.
  def cut_pictures
    widths = WIDTHS
    pictures = widths.map { |width| TestDOSBlit.speckle(width) }.freeze
    VBlank.game("CUTS", consoles: %i[dos]) do
      screen :bitmap
      widths.each_with_index { |width, i| image(:"speckle#{width}", "#" => :red, "." => :transparent) { pictures[i] } }
      clear_screen :blue
      walkers = widths.each_with_index.map { |width, i| sprite :"speckle#{width}", at: [0, (i * 25) - 4], over_picture: true }
      far = sprite :speckle17, at: [2_000_000_000, 100], over_picture: true
      other = sprite :speckle13, at: [-2_000_000_000, 100], over_picture: true
      x = -20
      game_loop do
        x += 9
        walkers.each_with_index { |walker, i| walker.move_to x + i, (i * 25) - 4 }
        far.x += 100_000_000
        other.x -= 100_000_000
        inside(101, 40, 23, 40) do
          widths.each_with_index { |width, i| blit :"speckle#{width}", x - 90 + (i * 3), 36 + (i * 6) }
        end
        blit :speckle7, x - 30, 190
        blit :speckle13, 318 - (x & 7), 20
      end
    end
  end
end
