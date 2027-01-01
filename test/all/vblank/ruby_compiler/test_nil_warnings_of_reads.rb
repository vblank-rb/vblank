# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "stringio"

# A read past the end of an Array gives nil, as in Ruby, and a game that then uses the nil stops
# there. The build does not warn of that stop, as it does not warn of a place past the end where
# the read itself stops the game: it is a check of a number the game works out. It does warn where
# the nil is one the game wrote (`target = nil`, an Array that holds nil, `find`).
class TestNilWarningsOfReads < Minitest::Test
  include RubyAnswers

  def test_a_nil_from_a_read_past_the_end_alone_is_not_warned_of
    refute_match(/can stop as it plays/, warnings_of(&cursor_game))
    refute_match(/can stop as it plays/, warnings_of(&array_game))
  end

  # A sprite was just given to `b`, and none of the lines between changes a variable of the game's.
  def test_a_sprite_read_below_the_line_that_makes_it_is_not_warned_of
    %i[background sprite].each do |between|
      said = warnings_of do
        screen :tiled
        image(:dot, "#" => :white) { "########\n" * 8 }
        tiles :ground, "g" => :dot
        b = nil
        seen = 0
        func :make do
          b.x += 1 if b && held(:up)
          b = sprite :dot, at: [30, 30]
          background :field, tiles: :ground, map: ["g"] if between == :background
          sprite :dot, at: [50, 30] if between == :sprite
          seen = b.x
        end
        game_loop { call :make }
      end

      refute_match(/can stop as it plays/, said, between.to_s)
    end
  end

  # The near miss: a line between can give `b` nil again.
  def test_a_sprite_a_line_between_can_set_to_nil_is_warned_of
    said = warnings_of do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      b = nil
      seen = 0
      func :make do
        b.x += 1 if b && held(:up)
        b = sprite :dot, at: [30, 30]
        b = nil if held(:down)
        seen = b.x
      end
      game_loop { call :make }
    end

    assert_match(/can stop as it plays.*for nil/, said)
  end

  # `hud` tests `@me`, so the place keeps nil until `start` has run. `play` uses it with no test,
  # which is not checked: the build cannot tell that `start` runs first, and it does.
  def test_a_sprite_of_setup_one_func_gives_is_not_warned_of_where_another_tests_it
    game = game_given_a_sprite_of_setup(drops: false)

    agrees("given by a func, tested in another", reads: %i[seen at], passes: 5, &game)
    refute_match(/can stop as it plays/, warnings_of(&game))
  end

  # The near miss: a func sets the place back to nil, so it can be nil where `play` uses it.
  def test_a_sprite_of_setup_a_func_can_take_back_is_warned_of
    assert_match(/can stop as it plays.*for nil/, warnings_of(&game_given_a_sprite_of_setup(drops: true)))
  end

  # The near miss: `v` is nil by the game's own `nil` and by a read past the end, on one line.
  def test_a_line_that_both_kinds_of_nil_reach_is_warned_of
    said = warnings_of do
      screen :bitmap
      table = [4, 5, 6]
      at = 0
      x = 0
      game_loop do
        at += 1
        v = at == 1 ? nil : table[at]
        x = v + 1
      end
    end

    assert_match(/can stop as it plays.*\+.*for nil/, said)
  end

  # A variable that holds a nil the game wrote, then a read past the end, is one place of both.
  def test_a_variable_given_nil_by_the_game_is_warned_of
    said = warnings_of do
      screen :bitmap
      table = [4, 5, 6]
      target = nil
      at = 0
      x = 0
      game_loop do
        at += 1
        target = table[at] if at == 1
        x = target + 1
      end
    end

    assert_match(/can stop as it plays.*for nil/, said)
  end

  def test_an_array_that_holds_nil_and_a_find_are_warned_of
    held = warnings_of do
      screen :bitmap
      spots = [4, nil, 6]
      at = 0
      x = 0
      game_loop do
        spots[0] += 1
        at = (at + 1) & 1
        x = spots[at] + 1
      end
    end
    found = warnings_of do
      screen :bitmap
      spots = [4, 5, 6]
      x = 0
      n = 0
      game_loop do
        n += 1
        x = spots.find { |spot| spot == n } + 1
      end
    end

    assert_match(/can stop as it plays.*for nil/, held)
    assert_match(/can stop as it plays.*for nil/, found)
  end

  # `fetch(at, nil)` is a nil the game asks for.
  def test_a_fetch_that_asks_for_nil_is_warned_of
    said = warnings_of do
      screen :bitmap
      table = [4, 5, 6]
      at = 0
      x = 0
      game_loop do
        at += 1
        x = table.fetch(at, nil) + 1
      end
    end

    assert_match(/can stop as it plays.*for nil/, said)
  end

  # No statement writes these nils: the Array is made full of them.
  def test_an_array_made_of_nils_is_warned_of
    [:sized, :written].each do |made|
      said = warnings_of do
        screen :bitmap
        spots = made == :sized ? Array.new(2) : [nil, nil]
        x = 0
        n = 0
        game_loop do
          n += 1
          spots[0] = n if n > 6
          v = spots[n & 1]
          x += 1 if v == 5
          x = v + 1
        end
      end

      assert_match(/can stop as it plays.*for nil/, said, "#{made} is not warned of")
    end
  end

  # An Array the game emptied has no first and no last, which no line writes as a mistake.
  def test_the_first_and_the_last_of_an_array_that_may_be_empty_are_warned_of
    [:first, :last].each do |read|
      said = warnings_of do
        screen :bitmap
        held = [1, 2]
        x = 0
        n = 0
        game_loop do
          n += 1
          held.clear if n == 2
          v = read == :first ? held.first : held.last
          x += 1 if v && v == 3
          x = v + 1
        end
      end

      assert_match(/can stop as it plays.*for nil/, said, "#{read} is not warned of")
    end
  end

  # A Hash lacking the key gives nil, whether it holds two keys or many, and whether the game
  # changes it.
  def test_a_hash_that_lacks_the_key_is_warned_of
    few = { 1 => 5, 2 => 6 }
    many = { 1 => 5, 7 => 6, 19 => 3, 40 => 2, 90 => 1, 130 => 9, 200 => 8, 300 => 7, 500 => 4, 700 => 3 }
    [[few, false], [many, false], [few, true]].each do |table, changed|
      said = warnings_of do
        screen :bitmap
        h = table.dup
        x = 0
        n = 0
        game_loop do
          n += 1
          h[1] += 1 if changed
          v = h[n]
          x += 1 if v && v == 5
          x = v + 1
        end
      end

      assert_match(/can stop as it plays.*for nil/, said, "#{table.size} keys, changed: #{changed}")
    end
  end

  # The near miss: one variable holds a read past the end on one pass, and `first` of an Array
  # the game emptied on another.
  def test_a_line_reached_by_a_first_and_by_a_read_past_the_end_is_warned_of
    said = warnings_of do
      screen :bitmap
      table = [4, 5, 6]
      held = [1, 2]
      x = 0
      n = 0
      game_loop do
        n += 1
        held.clear if n == 2
        v = table[n]
        v = held.first if n.odd?
        x += 1 if v && v == 5
        x = v + 1
      end
    end

    assert_match(/can stop as it plays.*for nil/, said)
  end

  # The build writes the block of `4.times` out, so the line stands in the program four times.
  def test_a_line_a_loop_writes_out_is_said_once
    said = warnings_of do
      screen :bitmap
      table = [4, 5, 6]
      target = nil
      at = 0
      x = 0
      game_loop do
        target = table[at] if pressed(:a)
        4.times { |n| x = target + n if target != 3 }
      end
    end

    assert_equal 1, said.scan("can stop as it plays").size, said
  end

  # `target` is tested, and the call that may write it is on the other side of a test from where the
  # name is taken, so `kept` holds no nil.
  def test_a_call_on_the_other_side_of_a_test_leaves_a_tested_name_alone
    assert_equal "", warnings_of(&sibling_call_game)
    agrees("a call beside the use", reads: %i[x turn], passes: 5, &sibling_call_game)
  end

  # The near miss: the call is on the way to where the name is taken, and the routine writes nil.
  def test_a_call_on_the_way_to_a_tested_name_is_warned_of
    said = warnings_of do
      screen :bitmap
      target = 5
      x = 0
      func(:clear) { target = nil }
      game_loop do
        kept = 0
        if target
          call :clear
          kept = target
        end
        x = kept + 1
      end
    end

    assert_match(/can stop as it plays.*for nil/, said)
  end

  private def sibling_call_game
    proc do
      screen :bitmap
      target = 5
      x = 0
      kept = 0
      turn = 0
      func(:clear) { target = nil }
      game_loop do
        turn += 1
        if target
          if turn == 3
            call :clear
          else
            kept = target
          end
        end
        x = kept + 1
      end
    end
  end

  private def warnings_of(&game)
    err = StringIO.new
    VBlank.build("NILS", console: :gba, out: StringIO.new, err: err, &game)
    err.string
  end

  # A read that is only compared gives nil, so a variable that takes the answer may hold nil, and
  # so may every variable that takes it from there.
  private def cursor_game
    proc do
      screen :bitmap
      steps = [1, 2, 3, 0]
      cursor = 0
      hits = 0
      game_loop do
        cursor = steps[cursor]
        hits += 100 if cursor == 2
        other = cursor
        hits += other * 4
      end
    end
  end

  private def game_given_a_sprite_of_setup(drops:)
    proc do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = at = 0
      hero = sprite :dot, at: [30, 30]
      @me = nil
      func(:start) { @me = hero }
      func(:drop) { @me = nil } if drops
      func :play do
        @me.x += 1
        at = @me.x
      end
      func(:hud) { seen += 1 if @me }
      game_loop do
        pass += 1
        call :start if pass == 1
        call :play
        call :hud
        call :drop if drops && pass == 40
      end
    end
  end

  # The answer goes into an Array, and is read out of it at a place the build can show is in it.
  private def array_game
    proc do
      screen :bitmap
      steps = [1, 2, 3, 0]
      kept = Array.new(4, 0)
      cursor = 0
      at = 0
      total = 0
      game_loop do
        cursor = steps[cursor]
        total += 100 if cursor == 2
        at = (at + 1) & 3
        kept[at] = cursor
        total += kept[at] + 1
      end
    end
  end
end
