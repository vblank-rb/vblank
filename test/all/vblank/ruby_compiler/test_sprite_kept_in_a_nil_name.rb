# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A name that starts as nil above the loop, takes a sprite made on some pass, and reads the
# sprite's fields after: held to Ruby's answer every pass.
class TestSpriteKeptInANilName < Minitest::Test
  include RubyAnswers

  def test_a_sprite_made_in_a_routine_is_kept_in_a_name_that_started_nil
    agrees("sprite in a nil name", reads: %i[seen], passes: 4, on: COMPILER) do
      hero = nil
      seen = 0
      image(:hero, "#" => :red) { "#" }
      func :play do
        hero = sprite :hero, at: [1, 2] if hero.nil?
        seen = hero.x
      end
      game_loop { call :play }
    end
  end

  def test_the_kept_sprite_moves_over_many_passes
    agrees("kept sprite moves", reads: %i[seen_x seen_y], passes: 6, on: COMPILER) do
      hero = nil
      seen_x = seen_y = 0
      image(:hero, "#" => :red) { "#" }
      func :play do
        hero = sprite :hero, at: [10, 20] if hero.nil?
        hero.x += 2
        hero.y -= 1
        seen_x = hero.x
        seen_y = hero.y
      end
      game_loop { call :play }
    end
  end

  def test_a_sprite_the_console_draws_is_kept_the_same_way
    agrees("tiled sprite in a nil name", reads: %i[seen], passes: 5, on: COMPILER) do
      screen :tiled
      hero = nil
      seen = 0
      image(:hero, "#" => :red) { "#" }
      func :play do
        hero = sprite :hero, at: [8, 8] if hero.nil?
        hero.x += 3
        seen = hero.x
      end
      game_loop { call :play }
    end
  end

  # Until the line that makes the sprite has run, the name is nil, and a test of it says so.
  def test_the_name_is_nil_until_the_pass_that_makes_the_sprite
    agrees("nil until made", reads: %i[seen], passes: 5, on: COMPILER) do
      image(:hero, "#" => :red) { "#" }
      hero = nil
      seen = 0
      m = 0
      func :play do
        hero = sprite :hero, at: [1, 2] if m == 2
        seen = hero.nil? ? 7 : hero.x
      end
      game_loop { m += 1; call :play }
    end
  end

  def test_the_name_is_nil_until_the_pass_that_makes_a_sprite_the_console_draws
    agrees("nil until made, tiled", reads: %i[seen], passes: 5, on: COMPILER) do
      screen :tiled
      image(:hero, "#" => :red) { "#" }
      hero = nil
      seen = 0
      m = 0
      func :play do
        hero = sprite :hero, at: [8, 8] if m == 2
        seen = hero.nil? ? 7 : hero.x
      end
      game_loop { m += 1; call :play }
    end
  end

  def test_a_name_made_nil_then_given_one_sprite_then_another
    agrees("nil, then two sprites", reads: %i[seen], passes: 6, on: COMPILER) do
      image(:hero, "#" => :red) { "#" }
      other = sprite :hero, at: [50, 50]
      hero = nil
      seen = 0
      m = 0
      func :play do
        hero = sprite :hero, at: [1, 2] if hero.nil?
        hero = other if m == 3
        hero.x += 2
        seen = hero.x
      end
      game_loop { m += 1; call :play }
    end
  end

  # Each round of the walk has a name of its own for its item, so a number in one round and a sprite
  # in the next share none.
  def test_a_walk_of_a_nil_test_beside_a_name
    agrees("[boss && 5, foe].each", reads: %i[seen], passes: 6, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      hero = sprite :dot, at: [40, 20]
      other = sprite :dot, at: [60, 20]
      boss = foe = nil
      pass = seen = 0
      func(:give) { boss = hero }
      func(:give_foe) { foe = other }
      func(:turn_foe) { foe = hero }
      func(:look) { [boss && 5, foe].each { |item| seen += item ? 1 : 100 } }
      game_loop do
        pass += 1
        call :look
        call :give if pass == 3
        call :give_foe if pass == 2
        call :turn_foe if pass == 4
      end
    end
  end

  # The test of `foe` keeps the build's answer, yes before the sprite is there, and a game with such
  # a walk would play on that answer unsaid.
  def test_a_walk_of_a_nil_test_beside_a_test_the_build_answers_is_refused_in_plain_words
    refused("[boss && 1.5, boss].each, a test of foe with File.read", /A walk of a sprite or another object beside a value the game works out cannot run/) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      hero = sprite :dot, at: [40, 20]
      boss = foe = nil
      pass = seen = 0
      func(:give_foe) { foe = hero }
      func :look do
        [boss && 1.5, boss].each { |item| seen += item ? 1 : 100 }
        seen += foe ? 1 : 10
        seen += File.read("none").size unless foe || pass.positive?
      end
      func(:give) { boss = sprite :dot, at: [60, 20] }
      game_loop do
        pass += 1
        call :look
        call :give if pass == 4
        call :give_foe if pass == 2
      end
    end
  end

  # A test met for the first time in the reading that is refused is the one left out, and not the
  # test round it, which keeps being played.
  def test_a_test_inside_another_that_cannot_be_played_leaves_the_outer_one_right
    agrees("if bar.nil?, if foe, File.read", reads: %i[seen], passes: 7, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      foe = bar = made = other = nil
      func(:make) { made = sprite :dot, at: [10, 99] }
      func(:give) { foe = made }
      func(:make_other) { other = sprite :dot, at: [20, 99] }
      func(:give_other) { bar = other }
      func :look do
        seen += bar ? 5 : 39
        if bar.nil? && pass.negative?
          if foe || pass.positive?
            seen += 1
          else
            seen += File.read("none").size
          end
        end
      end
      game_loop do
        pass += 1
        call :look
        if pass == 4
          call :make
          call :give
          call :make_other
          call :give_other
        end
      end
    end
  end

  # What stops the test of `boss` is found out a reading later than most. The test of `foe` has
  # readings left all the same.
  def test_a_test_left_out_late_leaves_the_other_sprites_test_right
    agrees("{ at: boss ? :up : 5, n: foe }", reads: %i[seen], passes: 7, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      hero = sprite :dot, at: [40, 20]
      boss = foe = nil
      pass = seen = 0
      func(:give) { boss = hero }
      func(:give_foe) { foe = hero }
      func :look do
        h = { at: (boss ? :up : 5), n: foe }
        seen += h[:at] ? 10 : 100
        seen += h[:n] ? 1 : 3
      end
      game_loop do
        pass += 1
        call :look
        call :give if pass == 3
        call :give_foe if pass == 4
      end
    end
  end

  # Two lines that no game can be built with, the second in a test inside the first one's side. With
  # the test of `p1` left out that side is not built at all, so the test of `p3` is still played.
  def test_a_test_beside_nested_ones_that_cannot_be_played_stays_right
    agrees("p3 ? 1 : 100 before if p1, if p2, if p3", reads: %i[oth], passes: 6, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = oth = 0
      p1 = p2 = p3 = nil
      func(:give1) { p1 = sprite :dot, at: [9, 90] }
      func(:give2) { p2 = sprite :dot, at: [18, 90] }
      func(:give3) { p3 = sprite :dot, at: [27, 90] }
      func :look do
        oth += p3 ? 1 : 100
        if p1 || pass.positive?
          seen += 1
        else
          seen += File.read("none").size
          if p2 || pass.positive?
            seen += 2
          else
            seen += 7
            if p3 || pass.positive?
              seen += 3
            else
              seen += File.read("none").size
            end
          end
        end
      end
      game_loop do
        pass += 1
        call :look
        call :give1 if pass == 4
        call :give2 if pass == 3
        call :give3 if pass == 2
      end
    end
  end

  # Both tests of `outer` are left out, in one reading after another, and that leaves readings
  # enough to play the test of `baz`.
  def test_a_test_beside_two_refused_one_after_the_other_stays_right
    agrees("baz ? 1 : 100, next if p1, p2 ? 1 : File.read", reads: %i[oth], passes: 6, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = oth = 0
      it2 = sprite :dot, at: [30, 50]
      baz = p1 = p2 = s1 = s2 = nil
      func(:make1) { s1 = sprite :dot, at: [9, 90] }
      func(:give1) { p1 = s1 }
      func(:make2) { s2 = sprite :dot, at: [19, 90] }
      func(:give2) { p2 = s2 }
      func(:give_baz) { baz = it2 }
      func :outer do
        next if p1 || pass.positive?

        seen += File.read("none").size
        seen += p2 || pass.positive? ? 1 : File.read("none").size
      end
      func :look do
        oth += baz ? 1 : 100
        call :outer
      end
      game_loop do
        pass += 1
        call :look
        if pass == 4
          call :make1
          call :give1
        end
        if pass == 3
          call :make2
          call :give2
        end
        call :give_baz if pass == 2
      end
    end
  end

  # The test of `foe` keeps the build's answer, which is right here: it is given before it is asked.
  def test_a_walk_of_one_of_several_sprites_beside_a_test_the_build_answers
    agrees("[boss, 7].each, a test of foe with File.read", reads: %i[seen], passes: 7, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      hero = sprite :dot, at: [40, 20]
      other = sprite :dot, at: [60, 20]
      boss = foe = nil
      pass = seen = 0
      func(:give) { boss = hero }
      func(:give_other) { boss = other }
      func(:give_foe) { foe = hero }
      func :look do
        [boss, 7].each { |item| seen += item ? 1 : 100 }
        h = { at: boss }
        seen += h[:at] ? 10 : 1000
        seen += File.read("none").size unless foe || pass.positive?
      end
      game_loop do
        pass += 1
        call :give_foe if pass == 1
        call :look
        call :give if pass == 3
        call :give_other if pass == 5
      end
    end
  end

  # The first side walked gives nil, and the second a sprite.
  def test_a_test_that_gives_nil_first_and_then_a_sprite
    agrees("pass > 3 ? nil : @me, (me unless pass > 3)", reads: %i[picked moved], passes: 7, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = picked = moved = 0
      me = sprite :dot, at: [40, 20]
      @me = nil
      func(:give) { @me = sprite :dot, at: [90, 60] }
      func :look do
        near = pass > 4 ? nil : @me
        picked += near ? near.x : 1000
        far = (me unless pass > 3)
        far.x += 3 if far
        moved += me.x
      end
      game_loop do
        pass += 1
        call :give if pass == 2
        call :look
      end
    end
  end

  # A method with a way out that gives nil, above the one that gives a sprite and below it.
  def test_a_method_that_leaves_with_nil_or_gives_a_sprite
    agrees("return nil unless pass > 3, return @me if pass < 4", reads: %i[late early touching], passes: 7, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = late = early = touching = 0
      @me = sprite :dot, at: [40, 20]
      foe = sprite :dot, at: [44, 24]
      def shown_late(pass)
        return nil unless pass > 3

        @me
      end

      def shown_early(pass)
        return @me if pass < 4

        nil
      end
      func :look do
        w = shown_late(pass)
        late += w ? w.x : 1000
        w = shown_early(pass)
        early += w.nil? ? 1000 : w.x
        touching += 1 if pass < 4 && foe.overlaps?(shown_early(pass))
      end
      game_loop do
        pass += 1
        call :look
      end
    end
  end

  # The `func` called gives the place another sprite, or nil, between the line that gives it one and
  # the line that reads it.
  def test_a_read_after_a_call_that_gives_the_place_another_sprite
    agrees("me = near, call :turn, me.x", reads: %i[seen picked gone], passes: 6, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      near = sprite :dot, at: [40, 20]
      far = sprite :dot, at: [90, 60]
      pass = seen = picked = gone = 0
      me = held = @me = nil
      func(:turn) { @me = far }
      func(:turn_twice) { call :turn }
      func(:drop) { held = nil if pass > 3 }
      func(:pick) { me = far }
      func :look do
        @me = near
        call :turn_twice
        seen += @me.x
        held = near
        call :drop
        gone += held ? held.x : 1000
      end
      game_loop do
        pass += 1
        call :look
        me = near
        call :pick if pass.even?
        picked += me.x
      end
    end
  end

  # ...also where the game picks the name of what it calls: a Symbol of the game's, one it makes,
  # one of an Array or a Hash, and a scene's. Each is read from a field of its own.
  def test_a_read_after_a_call_of_a_name_the_game_picks
    agrees("@one = near, call mode, @one.x", reads: %i[kept made listed looked], passes: 6, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      near = sprite :dot, at: [40, 20]
      far = sprite :dot, at: [90, 60]
      pass = kept = made = listed = looked = beats = 0
      mode = :step0
      steps = { 0 => :step0, 1 => :step1 }
      @one = @two = @three = @four = nil
      func(:step0) { beats += 1 }
      func(:step1) { @one = @two = @three = @four = far }
      func :look do
        @one = near
        call mode
        kept += @one.x
        @two = near
        call :"step#{pass % 2}"
        made += @two.x
        @three = near
        call %i[step0 step1][pass % 2]
        listed += @three.x
        @four = near
        call steps[pass % 2]
        looked += @four.x
      end
      game_loop do
        pass += 1
        mode = pass > 2 ? :step1 : :step0
        call :look
      end
    end
  end

  def test_a_read_after_a_call_of_a_scene_the_game_picks
    agrees("@me = near, call mode of two scenes, @me.x", reads: %i[seen], passes: 6, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      near = sprite :dot, at: [40, 20]
      far = sprite :dot, at: [90, 60]
      pass = seen = beats = 0
      mode = :still
      @me = nil
      scene(:still) { beats += 1 }
      scene(:turned) { @me = far }
      game_loop do
        pass += 1
        mode = pass > 2 ? :turned : :still
        @me = near
        call mode
        seen += @me.x
      end
    end
  end

  # A line that needs the sprite stops the game where the call left nil.
  def test_a_read_after_a_call_that_gives_the_place_nil_stops_as_ruby_does
    stops("me = hero, call :drop, me.x", "undefined method 'x' for nil", passes: 5, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      hero = sprite :dot, at: [40, 20]
      pass = seen = 0
      me = nil
      func(:drop) { me = nil if pass > 3 }
      func :look do
        me = hero
        call :drop
        seen += me.x
      end
      game_loop do
        pass += 1
        call :look
      end
    end
  end

  # An item of a Hash setup made holds a sprite as a field does: one that a `func` makes for it, and
  # one of several that several bodies give it.
  def test_an_item_of_a_hash_that_several_bodies_give_a_sprite
    agrees("held[:me] = near, call :make, held[:me].x", reads: %i[seen turned], passes: 6, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      near = sprite :dot, at: [40, 20]
      far = sprite :dot, at: [90, 60]
      pass = seen = turned = 0
      held = { me: nil, foe: nil }
      func(:make) { held[:me] = sprite :dot, at: [70, 90] }
      func(:turn) { held[:foe] = far }
      func(:turn_back) { held[:foe] = near }
      func :look do
        held[:me] = near
        call :make if pass == 3
        seen += held[:me].x
        turned += held[:foe] ? held[:foe].x : 1000
      end
      game_loop do
        pass += 1
        call :look
        call :turn if pass == 2
        call :turn_back if pass == 4
      end
    end
  end

  # An Array written out with a name that may hold nil has no `compact` yet: its answer would have
  # another size from pass to pass. Refused also where the nil never comes, since the build cannot
  # tell. The refusal names the line the nil comes from, and the way it names plays.
  def test_compact_of_an_array_with_a_name_that_may_hold_nil_is_refused
    giving_line = __LINE__ + 10
    refused("w = pass > 100 ? nil : near, [w, foe].compact",
            /`w` can hold nil or a sprite here\. The nil comes from #{given_at(giving_line)}\..*use `if` to test each item/m) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      near = sprite :dot, at: [40, 20]
      foe = sprite :dot, at: [90, 60]
      pass = seen = 0
      game_loop do
        pass += 1
        w = pass > 100 ? nil : near
        [w, foe].compact.each { |each| seen += each.x }
      end
    end
    agrees("w = pass > 3 ? nil : near, [w, foe].each with an if", reads: %i[seen], passes: 6, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      near = sprite :dot, at: [40, 20]
      foe = sprite :dot, at: [90, 60]
      pass = seen = 0
      game_loop do
        pass += 1
        w = pass > 3 ? nil : near
        [w, foe].each { |each| seen += each.x if each }
      end
    end
  end

  # ...nor an item the game picks, where a call can leave another sprite in the name.
  def test_an_item_the_game_picks_of_an_array_with_a_name_of_several_sprites_is_refused
    first_line = __LINE__ + 8
    refused("me = near, call :turn if pass > 100, [me, foe][pass % 2]",
            /`me` can hold nil or one of 2 sprites here\. These values come from #{given_at(first_line)}, #{given_at(first_line + 1)} and #{given_at(first_line + 3)}\..*test the number with `if`/m) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      near = sprite :dot, at: [40, 20]
      foe = sprite :dot, at: [90, 60]
      pass = seen = 0
      me = nil
      func(:turn) { me = foe }
      func :look do
        me = near
        call :turn if pass > 100
        seen += [me, foe][pass % 2].x
      end
      game_loop do
        pass += 1
        call :look
      end
    end
    agrees("me = near, call :turn if pass > 3, an if for each item", reads: %i[seen], passes: 6, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      near = sprite :dot, at: [40, 20]
      foe = sprite :dot, at: [90, 60]
      pass = seen = 0
      me = nil
      func(:turn) { me = foe }
      func :look do
        me = near
        call :turn if pass > 3
        seen += pass.even? ? me.x : foe.x
      end
      game_loop do
        pass += 1
        call :look
      end
    end
  end

  # ...nor `+`, also where the name reads an item of a Hash that a call can change. The refusal
  # names a line that comes after the refused one.
  def test_an_array_added_to_one_with_a_name_of_several_sprites_is_refused
    first_line = __LINE__ + 10
    refused("held[:me] = near, call :turn if pass > 100, [w] + [foe]",
            /`w` can hold nil or one of 2 sprites here\. These values come from #{given_at(first_line)} and #{given_at(first_line + 5)}\..*write all the items in one Array/m) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      near = sprite :dot, at: [40, 20]
      foe = sprite :dot, at: [90, 60]
      pass = seen = 0
      held = { me: nil }
      func :look do
        held[:me] = near
        call :turn if pass > 100
        w = held[:me]
        ([w] + [foe]).each { |each| seen += each.x }
      end
      func(:turn) { held[:me] = foe }
      game_loop do
        pass += 1
        call :look
      end
    end
    agrees("held[:me] = near, call :turn if pass > 3, [w, foe]", reads: %i[seen], passes: 6, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      near = sprite :dot, at: [40, 20]
      foe = sprite :dot, at: [90, 60]
      pass = seen = 0
      held = { me: nil }
      func(:turn) { held[:me] = foe }
      func :look do
        held[:me] = near
        call :turn if pass > 3
        w = held[:me]
        [w, foe].each { |each| seen += each.x }
      end
      game_loop do
        pass += 1
        call :look
      end
    end
  end

  # A line in a loop makes a sprite in each round, and each has a name of its own: a field or a
  # local that the rounds give them in turn holds the last, and before the loop ran, nil or the
  # sprite setup gave it.
  def test_a_name_given_a_sprite_that_a_line_makes_in_each_round
    agrees("func(:make) { 3.times { |at| @me = sprite :dot, at: [at * 20, 90] } }", reads: %i[seen], passes: 6, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      @me = nil
      func(:make) { 3.times { |at| @me = sprite :dot, at: [at * 20, 90] } }
      func(:look) { seen += @me ? @me.x : 1000 }
      game_loop do
        pass += 1
        call :make if pass == 3
        call :look
      end
    end
    agrees("me = @me = hero, func(:make) { 3.times { |at| me = @me = sprite ... } }", reads: %i[seen], passes: 6, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      hero = sprite :dot, at: [40, 20]
      pass = seen = 0
      me = hero
      @me = hero
      func :make do
        3.times { |at| me = sprite :dot, at: [100 + at * 20, 90] }
        3.times { |at| @me = sprite :dot, at: [at * 20, 90] }
      end
      func :look do
        me.x += 1
        seen += me.x + @me.x * 1000
      end
      game_loop do
        pass += 1
        call :make if pass == 3
        call :look
      end
    end
  end

  # A round the game leaves out leaves the place the sprite of the round before.
  def test_a_name_given_a_sprite_made_in_rounds_the_game_plays_or_not
    agrees("3.times { |at| me = sprite :dot, at: [20 + at * 20, 90] if at <= wide }", reads: %i[seen], passes: 5, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      me = nil
      wide = 0
      func(:make) { 3.times { |at| me = sprite :dot, at: [20 + at * 20, 90] if at <= wide } }
      func(:look) { seen += me ? me.x : 1000 }
      game_loop do
        pass += 1
        wide = 1 if pass == 2
        call :make if pass == 3
        call :look
      end
    end
  end

  # How a refusal names +line+ of this file.
  private def given_at(line) = "#{File.basename(__FILE__)}:#{line}"

  # A line that assigns as it calls (`+=`, `||=`) is refused in the same words.
  def test_an_array_with_a_name_of_several_sprites_in_a_line_that_assigns_is_refused
    refused("w = pass > 3 ? nil : near, list += [w]",
            /`\+` on an Array with .*`w` can hold nil or a sprite here\..*write all the items in one Array/m) do
      image(:dot, "#" => :white) { "########\n" * 8 }
      near = sprite :dot, at: [40, 20]
      foe = sprite :dot, at: [90, 60]
      pass = seen = 0
      game_loop do
        pass += 1
        list = [foe]
        w = pass > 3 ? nil : near
        list += [w]
        seen += list.size
      end
    end
    refused("w = pass > 3 ? foe : near, list = [w], list += [foe]",
            /`\+` on an Array with .*`w` can hold one of 2 sprites here\..*write all the items in one Array/m) do
      image(:dot, "#" => :white) { "########\n" * 8 }
      near = sprite :dot, at: [40, 20]
      foe = sprite :dot, at: [90, 60]
      pass = seen = 0
      game_loop do
        pass += 1
        w = pass > 3 ? foe : near
        list = [w]
        list += [foe]
        seen += list.size
      end
    end
  end

  # ...and a verb a sprite has not got, in a line that assigns as it calls, is named with its line.
  def test_a_line_that_assigns_what_a_sprite_has_not_got_is_refused_in_words
    refused("hero.speed += 1", /test_sprite_kept_in_a_nil_name\.rb:\d+: `speed` on a sprite/) do
      image(:dot, "#" => :white) { "########\n" * 8 }
      hero = sprite :dot, at: [40, 20]
      game_loop { hero.speed += 1 }
    end
    refused("hero.frame ||= 5", /test_sprite_kept_in_a_nil_name\.rb:\d+: `frame` on a sprite/) do
      image(:dot, "#" => :white) { "########\n" * 8 }
      hero = sprite :dot, at: [40, 20]
      game_loop { hero.frame ||= 5 }
    end
    refused("hero.frame, n = 8, 1", /test_sprite_kept_in_a_nil_name\.rb:\d+: `frame=` on a sprite/) do
      image(:dot, "#" => :white) { "########\n" * 8 }
      hero = sprite :dot, at: [40, 20]
      n = 0
      game_loop { hero.frame, n = 8, 1 }
    end
    refused("list = [near], list -= [foe]", /test_sprite_kept_in_a_nil_name\.rb:\d+: `-` on Array/) do
      image(:dot, "#" => :white) { "########\n" * 8 }
      near = sprite :dot, at: [40, 20]
      foe = sprite :dot, at: [90, 60]
      seen = 0
      game_loop do
        list = [near]
        list -= [foe]
        seen += list.size
      end
    end
  end

  # What the item can hold is named as the game writes it, and in the plural where there are
  # several.
  def test_several_things_in_an_array_are_named_in_the_plural
    refused("w = pass > 3 ? one : other, [w] + [one] of Hashes", /`w` can hold one of 2 Hashes here\./) do
      pass = seen = 0
      game_loop do
        pass += 1
        one = { at: pass }
        other = { at: 4 }
        w = pass > 3 ? one : other
        seen += ([w] + [one]).size
      end
    end
    nameless = Class.new { def initialize(at) = @at = at }
    refused("w = pass > 3 ? one : other, [w] + [one] of a class with no name", /`w` can hold one of 2 objects of a class with no name here\./) do
      one = nameless.new(1)
      other = nameless.new(2)
      pass = seen = 0
      game_loop do
        pass += 1
        w = pass > 3 ? one : other
        seen += ([w] + [one]).size
      end
    end
    refused("w = pass > 3 ? near : sky, [w] + [near]", /`w` can hold a sprite or a background here\./) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      tiles :ground, "#" => :dot
      sky = background :sky, tiles: :ground, map: ["#"]
      near = sprite :dot, at: [40, 20]
      pass = seen = 0
      game_loop do
        pass += 1
        w = pass > 3 ? near : sky
        seen += ([w] + [near]).size
      end
    end
  end
end
