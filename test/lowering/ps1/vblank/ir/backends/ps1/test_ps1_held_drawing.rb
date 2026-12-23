# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a timer's handler paints on a tear-free screen waits for the next pass: it goes on the
# page that pass draws, and the pass's clear covers it, so it is never on the screen. This reads
# the frames Beetle PSX shows, since the pages the checked run reads at the end of each pass
# cannot tell that something was drawn on a page while it was up.
class TestPS1HeldDrawing < Minitest::Test
  FRAMES_PLAYED = 40

  # A handler paints a green block every frame and every pass clears the screen. The camera is where
  # +camera+ puts it: at nought every pass, away from it every pass, or one and then the other; nil
  # for a game that moves no camera. With +blocks+, the screen is in blocks of one pixel every other
  # pass and of four the passes between.
  private def game(camera, blocks: false)
    VBlank.game("HELD DRAWING", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      pass = var :pass, 0
      ticks = var :ticks, 0
      beat = timer :beat, per_second: 60
      beat.on_tick do
        fill_rect 0, 0, 100, 200, :green
        ticks += 1
      end
      game_loop do
        clear_screen :blue
        pass += 1
        camera(0, 0) if camera == :at_nought
        camera(5, 0) if camera == :away
        camera((pass & 1) * 5, 0) if camera == :each_in_turn
        pixelate 1 + ((pass & 1) * 3) if blocks
      end
    end
  end

  # How many of the frames shown had green at a place the handler paints.
  private def frames_with_green(built)
    rom = built.build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false)
    green = VBlank::Graphics::Color.resolve(:green)
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "held.exe") do |core|
      10.times { core.run_frame }
      Array.new(FRAMES_PLAYED) do
        core.run_frame
        core.colors[(150 * 320) + 20]
      end.count(green)
    end
  end

  private def assert_never_shown(camera, blocks: false)
    built = game(camera, blocks: blocks)
    played = VBlank::IR::Backends::Reference.new.run(built.program(console: :ps1), frames: FRAMES_PLAYED)

    assert_operator played[:ticks], :>, 0, "the handler never ran"
    assert_equal 0, frames_with_green(game(camera, blocks: blocks)), "camera #{camera.inspect}"
  end

  def test_what_a_handler_paints_is_never_shown_with_the_camera_at_nought = assert_never_shown(:at_nought)
  def test_what_a_handler_paints_is_never_shown_with_the_camera_away = assert_never_shown(:away)
  def test_what_a_handler_paints_is_never_shown_as_the_camera_leaves_and_comes_back = assert_never_shown(:each_in_turn)
  def test_what_a_handler_paints_is_never_shown_as_the_blocks_come_and_go = assert_never_shown(nil, blocks: true)
end
