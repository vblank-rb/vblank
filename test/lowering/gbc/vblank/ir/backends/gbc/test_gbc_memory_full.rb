# frozen_string_literal: true

require "test_helper"

# A Color's build that runs out of work memory says what took it, biggest first, not only what did
# not fit (Backends::GBC::Memory::Full).
class TestGBCMemoryFull < Minitest::Test
  Memory = VBlank::IR::Backends::GBC::Memory

  private def refusal_of
    memory = Memory.new
    assert_raises(Memory::Full) { yield memory }.message
  end

  def test_the_refusal_names_the_biggest_users_of_the_memory
    message = refusal_of do |memory|
      memory.reserve("trail items", 3000, kind: :list, subject: :trail)
      300.times { |at| memory.reserve("number #{at}", 4, kind: :variable, subject: :"n#{at}") }
      memory.reserve("rt state", 500)
      memory.reserve("score items", 40, kind: :list, subject: :score)
      memory.reserve("more items", 3600, kind: :list, subject: :more)
    end

    assert_match(/The list :more needs 3600 bytes/, message)
    assert_match(/biggest users are list :more \(3\.5KB\), list :trail \(2\.9KB\), 300 variables \(1\.2KB\)/, message)
    assert_match(/smaller capacit/, message)
  end

  def test_the_thing_that_did_not_fit_is_counted_so_a_big_list_is_the_one_to_shrink
    message = refusal_of do |memory|
      memory.reserve("rt state", 3400)
      4.times { |at| memory.reserve("number #{at}", 4, kind: :variable, subject: :"n#{at}") }
      memory.reserve("big items", 4100, kind: :list, subject: :big)
    end

    assert_match(/give list :big a smaller capacity/, message)
    refute_match(/fewer variables/, message)
  end

  def test_where_changing_the_games_own_cannot_free_enough_it_names_vblanks_parts
    message = refusal_of do |memory|
      memory.reserve("rt sfx states", 3424)
      memory.reserve("rt paint list", 4000)
      memory.reserve("number", 4, kind: :variable, subject: :n)
      memory.reserve("rt picture palettes", 300)
    end

    assert_match(/Most of this memory is VBlank's own/, message)
    assert_match(/The painted screen takes .*tiled screen/, message)
    assert_match(/The sounds take .*sound effects/, message)
    assert_match(/1 variable \(4B\)|biggest users/, message)
    refute_match(/1 variables/, message)
    refute_match(/\brt\b/, message)
  end

  def test_a_sound_program_too_big_for_its_memory_is_refused_in_the_authors_words
    message = refusal_of { |memory| memory.reserve_in_sound_bank("rt sfx states", 5000) }

    assert_match(/sound effects/, message)
    refute_match(/\brt\b|bank/i, message)
  end

  def test_a_place_that_must_stay_in_view_is_refused_rather_than_put_where_it_is_misread
    memory = Memory.new
    memory.switches_banks!

    error = assert_raises(Memory::Full) do
      memory.always_in_view { memory.reserve("rt paint list", 4000) }
    end

    assert_match(/rt paint list|A part of VBlank needs 4000 bytes/, error.message)
  end

  def test_a_big_scrolling_map_is_named_as_itself_and_nothing_the_game_lacks_is_named
    message = refusal_of do |memory|
      memory.reserve("the copy of a big map's grid", 2079)
      memory.reserve("rt picture cells", 1400)
      memory.reserve("the changed map of :field", 3600)
      memory.reserve("number", 600, kind: :variable, subject: :n)
    end

    assert_match(/The big scrolling map takes/, message)
    refute_match(/fade|painted/, message)
  end

  def test_the_map_that_did_not_fit_is_counted_in_what_the_big_map_takes
    message = refusal_of do |memory|
      memory.reserve("the copy of a big map's grid", 2079)
      memory.reserve("number", 600, kind: :variable, subject: :n)
      memory.reserve("the changed map of :field", 8192)
    end

    assert_match(/The big scrolling map takes 10(\.0)?KB/, message)
  end

  def test_a_list_of_bytes_is_not_told_to_use_bytes
    message = refusal_of do |memory|
      memory.reserve("rt state", 3400)
      memory.reserve("big items", 4100, kind: :list, subject: :big, narrow: true)
    end

    assert_match(/give list :big a smaller capacity/, message)
    refute_match(/width/, message)
  end

  def test_vblanks_own_variables_are_not_counted_as_the_games
    message = refusal_of do |memory|
      1000.times { |at| memory.reserve("number #{at}", 4, kind: :variable, subject: :"__obj#{at}_x") }
      3.times { |at| memory.reserve("mine #{at}", 4, kind: :variable, subject: :"n#{at}") }
      memory.reserve("big", 4000)
    end

    assert_match(/3 variables/, message)
    refute_match(/1003 variables/, message)
  end

  def test_where_no_list_is_among_the_biggest_it_says_to_use_fewer_variables
    message = refusal_of do |memory|
      2000.times { |at| memory.reserve("number #{at}", 4, kind: :variable, subject: :"n#{at}") }
    end

    assert_match(/biggest users are \d+ variables/, message)
    assert_match(/use fewer variables/, message)
    refute_match(/list/, message)
  end
end
