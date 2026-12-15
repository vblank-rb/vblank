# frozen_string_literal: true

require "test_helper"
require "first_pass_presses"

# A save on the Color is snapshotted into save memory itself (Builder::SaveJobs), not into a buffer
# in work memory. The promise stays: the power going off at any point leaves the save before it.
# The program is built for the Color and played on the interpreter, whose save memory can cut the
# power after a number of writes (SaveImage#cut_power_after).
class TestSaveDataSnapshotInSaveMemoryInterpreter < Minitest::Test
  include FirstPassPresses

  Reference = VBlank::IR::Backends::Reference
  SaveImage = VBlank::IR::SaveImage

  # B saves the number 5 and A saves 99 over it; the list goes along. +state+ and +shown+ are what the
  # record holds.
  GAME = VBlank.game("SNAPSHOT", consoles: %i[gba gbc]) do
    hearts = var :hearts, 10
    flags = list :flags, capacity: 40, width: :byte, full_of: 0
    files = save_data(:file) { keep hearts, flags }
    shown = var :shown, 0
    state = var :state, 0
    files[0].load
    game_loop do
      if pressed(:b)
        hearts = 5
        files[0].save
      end
      if pressed(:a)
        hearts = 99
        flags[0] = 7
        files[0].save
      end
      files[0].erase if pressed(:start)
      shown = files[0].peek(hearts)
      state = 1 if files[0].erased?
      state = 2 if files[0].good?
      state = 3 if files[0].damaged?
      state = 0 if files[0].empty?
    end
  end

  private def play(store, pressing: {}, frames: 12)
    Reference.new(save: store).input_each_frame(&presses_from_first_pass(pressing))
             .run(GAME.program(console: :gbc), frames: frames)
  end

  def test_a_save_cut_off_at_any_point_keeps_the_last_good_one
    before = SaveImage.new
    play(before, pressing: { 2 => :b })
    assert_equal 5, play(before.dup, frames: 3)[:shown], "the first save was made"
    whole = before.dup
    play(whole, pressing: { 2 => :a })
    assert_equal 99, play(whole, frames: 3)[:shown], "uncut, the second save was made"

    seen = []
    (0..140).each do |cut|
      store = before.dup
      play(store.cut_power_after(cut), pressing: { 2 => :a })
      back = play(store, frames: 3)
      seen << back[:shown]

      assert_equal 2, back[:state], "cut after #{cut} writes"
      assert_includes [5, 99], back[:shown], "cut after #{cut} writes"
    end
    assert_includes seen, 5, "a cut before the save was whole keeps the one before"
    assert_includes seen, 99, "a cut after the save went in keeps it"
  end

# An erase writes the half's sequence and kind and its checksum last. Cut in between, the copy reads
# as it did before the erase (the newer save) or as erased, never as the save before it.
  def test_an_erase_cut_off_at_any_point_never_brings_back_the_save_before_the_last
    before = SaveImage.new
    play(before, pressing: { 2 => :b, 6 => :a }, frames: 16)
    assert_equal 99, play(before.dup, frames: 3)[:shown]

    (0..80).each do |cut|
      store = before.dup
      play(store.cut_power_after(cut), pressing: { 2 => :start }, frames: 12)
      back = play(store, frames: 3)

      assert_includes [1, 2], back[:state], "cut after #{cut} writes"
      assert_equal 99, back[:shown], "cut after #{cut} writes" if back[:state] == 2
    end
  end

  def test_a_first_save_cut_off_early_leaves_the_copy_as_it_was
    store = SaveImage.new
    play(store, frames: 4)
    play(store.cut_power_after(2), pressing: { 2 => :a })

    assert_equal 0, play(store, frames: 3)[:state]
  end
end
