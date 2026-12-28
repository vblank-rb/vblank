# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Hash a literal makes in per-frame code and the game then writes: Ruby makes it again each time
# the line runs, and each of its items is a variable that the literal sets again.
class TestHashMadeEachPass < Minitest::Test
  include RubyAnswers

  def test_items_added_to_in_the_pass_start_again_each_pass
    agrees("h = { a: 0, b: 1 }, then h[:a] += n", reads: %i[m total], passes: 4) do
      m = total = n = 0
      game_loop do
        n += 1
        h = { a: 0, b: 1 }
        h[:a] += n
        h[:b] += h[:a]
        m = h[:b]
        total += h[:a] + h[:b]
      end
    end
  end

  def test_written_in_a_routine_called_twice
    agrees("a Hash made in a func, called twice", reads: %i[m total], passes: 3) do
      m = total = n = 0
      count = lambda do |step|
        h = { a: 1, b: 2 }
        h[:a] += step
        h[:a] + h[:b]
      end
      game_loop do
        n += 1
        m = count.call(n)
        total += count.call(m)
      end
    end
  end

  def test_a_name_for_one_of_two_hashes
    agrees("a Hash made on both sides of a test", reads: %i[m], passes: 5) do
      m = n = 0
      game_loop do
        n += 1
        if n.odd?
          h = { a: 1 }
          h[:a] += n
        else
          h = { a: 10 }
          h[:a] -= n
        end
        m += h[:a]
      end
    end
  end

  def test_one_of_two_hashes_with_different_keys
    agrees("{ a: } or { a:, b: } on two sides", reads: %i[m o p], passes: 6) do
      m = o = p = n = 0
      game_loop do
        n += 1
        if n % 3 == 0
          h = { a: n }
        else
          h = { a: 1, b: n * 2 }
          h[:b] += 1
        end
        m += h[:a]
        o += h.size
        p += 1 if h.key?(:b)
      end
    end
  end

  def test_a_hash_made_on_one_side_of_a_test_and_nil_on_the_other
    agrees("h = nil, h = { a: n } if n.odd?", reads: %i[m], passes: 5) do
      m = n = 0
      game_loop do
        n += 1
        h = nil
        h = { a: n, b: 2 } if n.odd?
        h[:a] += 1 if h
        m += h ? h[:a] + h[:b] : 100
      end
    end
  end

  # The build has no Hash to read before the line that makes it, so a place that lasts past the pass
  # is refused.
  def test_a_hash_kept_past_the_pass_is_read_before_it_is_made_again
    refused("kept = { a: m } read on the next pass", /read before that line/) do
      m = x = 0
      kept = nil
      game_loop do
        x = kept ? kept[:a] : -1
        m += 1
        kept = { a: m }
      end
    end
  end

  def test_values_of_a_hash_written_in_the_pass
    agrees("h.values.sum after h[:a] += n", reads: %i[m], passes: 3) do
      m = n = 0
      game_loop do
        n += 1
        h = { a: 1, b: 2 }
        h[:a] += n
        m = h.values.sum
      end
    end
  end

  def test_names_in_a_hash_written_in_the_pass
    agrees("h[:s] set to a name under a test", reads: %i[m], passes: 4) do
      m = n = 0
      game_loop do
        n += 1
        h = { s: :low, v: 1 }
        h[:s] = :high if n > 2
        m += 1 if h[:s] == :high
        m += h[:v]
      end
    end
  end

  def test_a_hash_holding_an_array_is_written
    agrees("h[:a] = n on { a: 1, list: [1] }", reads: %i[m o], passes: 4) do
      m = o = n = 0
      game_loop do
        n += 1
        h = { a: 1, list: [1, 2] }
        h[:a] = n
        h[:list][0] += n
        m = h[:a] + h[:list][0]
        o += h[:list].sum
      end
    end
  end

  def test_a_hash_holding_an_array_that_a_test_grows
    agrees("an Array item pushed under a test", reads: %i[m], passes: 5) do
      m = n = 0
      game_loop do
        n += 1
        h = { count: 0, list: [] }
        h[:count] += n
        h[:list] << n if n.odd?
        m += h[:count] + h[:list].size
      end
    end
  end

  # A copy of a Hash the game changes holds the numbers the Hash held when the copy was made.
  def test_a_dup_in_the_pass_keeps_what_the_hash_held
    agrees("g = h.dup, then h[:a] += 1", reads: %i[m o], passes: 3) do
      h = { a: 1, b: 2 }
      m = o = 0
      game_loop do
        g = h.dup
        h[:a] += 1
        g[:b] += h[:a]
        m = g[:a]
        o = g[:b]
      end
    end
  end

  def test_select_and_reject_copy_the_pairs_they_keep
    agrees("h.select and h.reject with a test of the key", reads: %i[m o p], passes: 3) do
      h = { a: 1, b: 2, c: 3 }
      m = o = p = 0
      game_loop do
        s = h.select { |key, _value| key != :b }
        r = h.reject { |key, _value| key != :b }
        h[:a] += 1
        h[:c] += 10
        m = s[:a] + s[:c]
        o = s.size
        p = r[:b] + r.size
      end
    end
  end

  def test_merge_gives_a_copy_with_the_other_items_over_it
    agrees("h.merge(c: 3) and h.merge(g)", reads: %i[m o], passes: 3) do
      h = { a: 1, b: 2 }
      g = { b: 20, c: 30 }
      m = o = 0
      game_loop do
        h[:a] += 1
        e = h.merge(c: 3)
        f = h.merge(g)
        h[:b] += 5
        m = e[:a] + e[:b] + e[:c]
        o = f[:a] + f[:b] + f[:c] + f.size
      end
    end
  end

  def test_a_select_whose_test_the_game_works_out
    agrees("h.select { value > n }", reads: %i[m o p], passes: 6) do
      h = { a: 1, b: 2, c: 5 }
      m = o = p = n = 0
      game_loop do
        n += 1
        h[:a] += n
        s = h.select { |_key, value| value > n }
        m = s.size
        o = s.key?(:b) ? 1 : 0
        p += s[:c] || 0
      end
    end
  end

  def test_a_select_of_numbers_setup_wrote_whose_test_the_game_works_out
    agrees("{ a: 1, b: 2, c: 3 }.select { value > n }, read at a key", reads: %i[m o], passes: 5) do
      h = { a: 1, b: 2, c: 3 }
      m = o = n = 0
      game_loop do
        n += 1
        s = h.select { |_key, value| value > n }
        m += s[:b] || 10
        o = s.size
      end
    end
  end

  def test_words_in_a_new_hash_a_loop_reads_above_its_line_are_refused_in_plain_words
    refused("h = { a: \"XYZ\" } below h[:a].length in a loop", /more than numbers and names/) do
      m = t = 0
      game_loop do
        m += 1
        h = { a: "AB" }
        k = m
        while k < 6
          t += h[:a].length
          h = { a: "XYZ" }
          k += 1
        end
      end
    end
  end

  def test_an_array_read_out_of_one_of_two_hashes_is_refused_in_plain_words
    refused("h = { a: [1, 2] }, or { a: [4, 5] }, then h[:a][0]", /An Array in a Hash, where a name holds one of several Hashes/) do
      m = zero = 0
      once_a_frame(:keep) { zero += 1 if pressed(:a) }
      game_loop do
        h = { a: [1, 2] }
        h = { a: [4, 5] } if zero == 0
        m = h[:a][0]
      end
    end
  end

  def test_a_reject_whose_test_the_game_works_out
    agrees("h.reject { value > n }", reads: %i[m o p], passes: 6) do
      h = { a: 1, b: 2, c: 5 }
      m = o = p = n = 0
      game_loop do
        n += 1
        h[:a] += n
        s = h.reject { |_key, value| value > n }
        m = s.size
        o = s.key?(:a) ? 1 : 0
        s.each_value { |value| p += value }
      end
    end
  end

  # The sprite is given in the third pass, by a func whose body is read before the one that asks.
  def test_items_that_a_nil_test_of_a_sprite_answers
    agrees("{ at: boss && 5, way: boss && :up, x: boss&.x }, h[:at] = ...", reads: %i[seen turned at_x], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      hero = sprite :dot, at: [40, 20]
      boss = nil
      pass = seen = turned = at_x = 0
      func(:give) { boss = hero }
      func :look do
        h = { at: boss && 5, way: boss && :up, x: boss&.x, side: boss ? :up : :down, n: 3 }
        seen += h[:at] ? h[:at] : 100
        turned += h[:way] == :up ? 1 : 10
        turned += h[:side] == :up ? 100 : 1000
        at_x = h[:x] || h[:n]
        h[:at] = (7 if boss)
        seen += 1000 if h[:at].nil?
      end
      game_loop do
        pass += 1
        call :look
        call :give if pass == 3
      end
    end
  end

  def test_items_nil_on_some_passes
    agrees("{ at: (pass if pass > 2), way: ... }, merge, h[:n] = nil or a number", reads: %i[seen kept named], passes: 6) do
      pass = seen = kept = named = 0
      game_loop do
        pass += 1
        h = { at: (pass if pass > 2), way: pass.odd? ? :left : :right, n: 1 }
        seen += h[:at].nil? ? 100 : h[:at]
        seen += 1000 if h[:way] == :left
        g = h.merge(n: (4 if pass == 5))
        kept += g[:n] || 10
        kept += 100 unless g.fetch(:at)
        h[:n] = (8 if pass.odd?)
        h[:way] = (:up if pass == 4)
        named = (h[:n] || 0) + (h[:way] == :up ? 50 : 0) + (h[:way].nil? ? 100 : 0)
      end
    end
  end

  def test_an_item_of_setups_hash_written_with_a_number_or_nil
    agrees("h = { at: 1 } in setup, h[:at] = (7 if pass == 3)", reads: %i[seen], passes: 6) do
      pass = seen = 0
      h = { at: 1, n: 3 }
      func(:turn) { h[:at] = (7 if pass == 3) }
      game_loop do
        pass += 1
        seen += h[:at].nil? ? 1000 : h[:at]
        call :turn
      end
    end
  end

  # The nil test of `foe` has a side no build makes, so it keeps the build's answer: yes, before the
  # sprite is there. A game that holds such a Hash would play on that answer unsaid, so it is
  # refused, by the line of the Hash.
  def test_items_that_may_be_nil_beside_a_nil_test_the_build_answers_are_refused_in_plain_words
    refused("{ at: (5 if pass > 2) }, a test of foe with File.read", /`\{ at: \(5 if pass > 2\) \}` cannot run on the console yet/) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      hero = sprite :dot, at: [40, 20]
      foe = nil
      pass = seen = 0
      func(:give) { foe = hero }
      func :look do
        h = { at: (5 if pass > 2) }
        seen += h[:at] ? 1 : 100
        seen += foe ? 1 : 10
        seen += File.read("none").size unless foe || pass.positive?
      end
      game_loop do
        pass += 1
        call :look
        call :give if pass == 3
      end
    end
  end

  def test_an_item_written_as_nil_beside_a_nil_test_the_build_answers_is_refused_in_plain_words
    refused("h[:at] = (5 if pass > 2), a test of foe with File.read", /`\[\]=` given a value that may be nil cannot run on the console yet/) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      hero = sprite :dot, at: [40, 20]
      foe = nil
      pass = seen = 0
      h = { at: 1 }
      func(:give) { foe = hero }
      func :look do
        h[:at] = (5 if pass > 2)
        seen += h[:at] ? 1 : 100
        seen += foe ? 1 : 10
        seen += File.read("none").size unless foe || pass.positive?
      end
      game_loop do
        pass += 1
        call :look
        call :give if pass == 3
      end
    end
  end

  # The test of `boss` can be played and the test of `foe` cannot, which is enough to refuse it.
  def test_items_that_may_be_nil_where_only_some_nil_tests_are_played_are_refused_in_plain_words
    refused("{ way: pass > 2 ? :up : :down }, tests of foe and boss", /`\{ way: pass > 2 \? :up : :down \}` cannot run on the console yet/) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      hero = sprite :dot, at: [40, 20]
      other = sprite :dot, at: [60, 20]
      foe = boss = nil
      pass = seen = 0
      func(:give) { foe = hero }
      func(:give_boss) { boss = other }
      func :look do
        h = { way: pass > 2 ? :up : :down }
        seen += h[:way] == :up ? 1 : 100
        seen += foe ? 1 : 10
        seen += boss ? 1 : 1000
        seen += File.read("none").size unless foe || pass.positive?
      end
      game_loop do
        pass += 1
        call :look
        call :give if pass == 3
        call :give_boss if pass == 4
      end
    end
  end

  # `numbers[pass]` is nil from the fourth pass on, and the Hash could keep that. The test of `foe`
  # keeps the build's answer, so the read stops the game there as it does where nothing keeps nil.
  def test_a_read_past_an_arrays_end_put_in_a_hash_beside_a_nil_test_the_build_answers_stops_the_game
    stops("{ n: numbers[pass] }, a test of foe with File.read", /The Array `numbers` has no such item/, passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      hero = sprite :dot, at: [40, 20]
      foe = nil
      numbers = [5, 6, 7, 8]
      pass = seen = 0
      func(:give) { foe = hero }
      func :look do
        h = { at: 1, n: numbers[pass] }
        seen += h[:n] == 9 ? 8 : 40
        seen += foe ? 100 : 1000
        seen += File.read("none").size unless foe || pass.positive?
      end
      game_loop do
        pass += 1
        call :look
        call :give if pass == 2
      end
    end
  end

  def test_a_read_past_an_arrays_end_put_in_a_hash_is_nil_there
    agrees("{ n: numbers[pass] }, merge(n: numbers[pass]), h[:n] = numbers[pass]", reads: %i[seen], passes: 6) do
      numbers = [5, 6, 7, 8]
      pass = seen = 0
      game_loop do
        pass += 1
        h = { at: 1, n: numbers[pass] }
        seen += h[:n] ? 1 : 10
        g = h.merge(at: numbers[pass + 1])
        seen += g[:at] ? 100 : 1000
        h[:at] = numbers[pass + 2]
        seen += h[:at] ? 10_000 : 20_000
      end
    end
  end
end
