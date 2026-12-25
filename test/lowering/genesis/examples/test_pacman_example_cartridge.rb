# frozen_string_literal: true

require "test_helper"
require "stringio"
ShareableConstants.require_file(VBlank.root.join("examples/pacman").to_s)

# The Pac-Man example's Sega Genesis cartridge (examples/pacman.rb), measured in the emulator.
# What the game does there is in test/all/examples/test_pacman_example.rb.
class TestGenesisPacmanExampleCartridge < Minitest::Test
  # Pac-Man walked up into the pellet above him and then right, and left standing until the ghost
  # catches him, more than once.
  PRESSES = VBlank::Playthroughs::Tape.parse(<<~TAPE)
    vblank tape 1
    recorded on: PACMAN 0x00000000
    starts from: power-on

    10 -
    40 up
    16 right
    334 -
  TAPE

  # Half of the 262 lines of a frame. A game grown from this one, with a maze and more ghosts, has
  # that much to work in.
  SPARE_LINES = 131

  def test_it_draws_a_new_picture_every_frame_with_half_the_frame_to_spare
    quiet = StringIO.new
    rom = Pacman::GAME.build_rom(console: :genesis, out: quiet, err: quiet, profile: false)
    readings = rom.profile(out: StringIO.new, tape: PRESSES, frames: 12..400).readings

    assert(readings.all?(&:new_picture?), "a frame went by with no new picture")
    assert_operator readings.map(&:lines_spare).min, :>=, SPARE_LINES
  end
end
