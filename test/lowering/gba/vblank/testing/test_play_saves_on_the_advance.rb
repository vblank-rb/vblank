# frozen_string_literal: true

require "test_helper"
require "play_save_other_games"

# The save a play gives (Testing::Play, on the interpreter) beside the save the Advance's cartridge
# holds in its emulator after the same presses, counted in passes of the game loop. A play that held
# more of a save than the cartridge does would pass a test of a game that loses the save.
class TestPlaySavesOnTheAdvance < Minitest::Test
  include VBlank::Testing::Play

  # Battery memory takes a byte as it is written. The record takes several passes, so most of these
  # moments are in the middle of the save.
  def test_on_battery_memory_a_save_cut_off_holds_the_cartridges_bytes
    rom = PlaySaveGame::BIG.build_rom(out: nil, err: nil)
    finished = play_save(PlaySaveGame::BIG, after: 12)

    [0, 1, 2, 3, 4, 12].each do |after|
      held = play_save(PlaySaveGame::BIG, after: after)

      assert_equal 0, bytes_apart(cartridge_save(rom, after: after), held), "#{after} passes after START"
      refute_equal finished, held, "#{after} passes after START is in the middle of the save" if after < 4
    end
  end

  # Flash is wiped before it is written, and a chip takes a while about it. The interpreter takes
  # longer over a wipe than the emulator's chip does: every byte the play holds, the cartridge has.
  def test_on_flash_a_play_holds_no_byte_that_the_cartridge_does_not
    rom = PlaySaveGame::BIG_FLASH.build_rom(out: nil, err: nil)
    finished = play_save(PlaySaveGame::BIG_FLASH, after: 45)

    [0, 1, 2, 10, 20, 30, 38, 39].each do |after|
      held = play_save(PlaySaveGame::BIG_FLASH, after: after)
      cartridge = cartridge_save(rom, after: after)

      ahead = (0...held.bytesize).count { |at| held.getbyte(at) != 0xFF && held.getbyte(at) != cartridge.getbyte(at) }
      assert_equal 0, ahead, "#{after} passes after START"
      refute_equal finished, held, "#{after} passes after START is in the middle of the save"
    end
    assert_equal 0, bytes_apart(cartridge_save(rom, after: 45), finished)
  end

  # A record of another layout, and a number that the older build did not keep: whatever the
  # cartridge reads from such a save, the play reads too.
  def test_a_save_from_an_older_build_reads_as_the_cartridge_reads_it
    old = play PlaySaveGame::OLDER do
      press :up
      press :a
      press :start
      wait frames: 10
    end
    seen = nil
    play PlaySaveGame::NEWER, save: old.save do
      wait frames: 2
      press :b
      wait frames: 2
      seen = [game.var(:best), game.var(:coins), game.list(:board)]
    end

    load = VBlank.playthrough("load") do
      wait frames: 2
      press :b
      wait frames: 2
    end
    run = load.play(PlaySaveGame::NEWER.build_rom(out: nil, err: nil), save: old.save, in_passes: true)

    assert_equal seen, [run.game.var(:best), run.game.var(:coins), run.game.list(:board)]
    assert_equal 10, seen.first
  end

  private def play_save(made, after:)
    play(made) do
      wait frames: 2
      press :a
      press :start
      wait frames: after if after.positive?
    end.save.to_sav
  end

  private def cartridge_save(rom, after:)
    script = VBlank.playthrough("save, then off") do
      wait frames: 2
      press :a
      press :start
      wait frames: after if after.positive?
    end
    script.play(rom, in_passes: true).save.to_sav
  end

  private def bytes_apart(one, other) = (0...one.bytesize).count { |at| one.getbyte(at) != other.getbyte(at) }
end
