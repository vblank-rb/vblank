# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A state of a machine a game steps through: how long it lasts, which comes next, how fast it moves, whether it
# hurts, and how it looks.
RecordState = Data.define(:ticks, :after, :speed, :hurts, :look) do
  def long? = ticks > 4
  def score = ticks + after
end

# A Struct frozen in setup, so the game cannot change it either.
RecordPoint = Struct.new(:x, :y)

# A record that holds another, and one that holds an Array.
RecordHolder = Data.define(:inner)

# A record whose field may be nil, and one with no fields at all.
RecordMaybe = Data.define(:bonus)
RecordEmpty = Data.define

# The frozen Arrays of records a game reads at a place it works out, on the plain Ruby compiler: one table in the
# cartridge for each field read (RubyCompiler::ArrayRecords), held to Ruby's own answers (RubyAnswers). What a
# read costs is test_array_records_cost.rb's.
class TestArrayRecords < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "RecordState", "RecordPoint", "RecordHolder", "RecordMaybe", "RecordEmpty", "TestArrayRecords"]

  STATES = [
    RecordState.new(ticks: 3, after: 1, speed: 0.5, hurts: false, look: :idle),
    RecordState.new(ticks: 5, after: 2, speed: -1.25, hurts: true, look: :run),
    RecordState.new(ticks: 2, after: 0, speed: 2.0, hurts: false, look: :jump)
  ].freeze

  POINTS = [RecordPoint.new(3, 4).freeze, RecordPoint.new(-7, 9).freeze].freeze

  LONG = Array.new(70) { |at| RecordState.new(ticks: (at * 7) % 11, after: at, speed: at * 0.25, hurts: at.odd?, look: :idle) }.freeze

  def test_a_machine_steps_through_its_states
    agrees("STATES[s].ticks", reads: %i[s t], passes: 12, on: COMPILER) do
      s = 0
      t = 0
      game_loop do
        t += 1
        if t >= STATES[s].ticks
          s = STATES[s].after
          t = 0
        end
      end
    end
  end

  def test_each_kind_of_field
    agrees("fields", reads: %i[f h k n], passes: 7, on: COMPILER) do
      n = 0
      f = 0.0
      h = 0
      k = 0
      game_loop do
        n += 1
        f += STATES[n % 3].speed
        h += 1 if STATES[n % 3].hurts
        k += 10 if STATES[n % 3].look == :jump
      end
    end
  end

  def test_a_record_kept_while_its_place_changes
    agrees("st = STATES[s]; s = ...", reads: %i[a b s], passes: 6, on: COMPILER) do
      s = 0
      a = 0
      b = 0
      game_loop do
        st = STATES[s]
        s = (s + 1) % 3
        a += st.ticks
        b += STATES[s].ticks
      end
    end
  end

  def test_a_record_kept_past_the_pass
    agrees("current = STATES[...]", reads: %i[a n], passes: 6, on: COMPILER) do
      current = STATES[0]
      n = 0
      a = 0
      game_loop do
        a += current.ticks
        n += 1
        current = STATES[n % 3] if n.odd?
      end
    end
  end

  # A local given a record at a known place, then one at a place the game works out: both are
  # records kept by value.
  def test_a_record_at_a_known_place_then_at_a_worked_out_place
    agrees("st = STATES[0]; st = STATES[st.after]", reads: %i[a i], passes: 7, on: COMPILER) do
      st = STATES[0]
      i = 0
      a = 0
      game_loop do
        a += st.ticks
        st = STATES[st.after]
        i += 1
      end
    end
  end

  # A place setup gave a record, given records at known places and worked-out ones as the game
  # plays, where the read of the Array at a place stays a table's.
  def test_a_record_kept_past_the_pass_given_known_places
    agrees("st = STATES[0]; st = STATES[st.after]", reads: %i[a n], passes: 8, on: COMPILER) do
      st = STATES[1]
      n = 0
      a = 0
      game_loop do
        n += 1
        a += st.ticks + STATES[n % 3].after
        st = STATES[0] if n.odd?
        st = STATES[st.after] if n % 3 == 0
        st = STATES[2] if n == 6
        past = STATES[n]
        a += past ? past.ticks : 100
      end
    end
  end

  def test_a_record_walked_by_a_loop_from_a_known_place
    agrees("while i < n", reads: %i[a n], passes: 6, on: COMPILER) do
      n = 0
      a = 0
      game_loop do
        n += 1
        st = STATES[0]
        i = 0
        while i < n
          a += st.ticks
          st = STATES[st.after]
          i += 1
        end
      end
    end
  end

  # Which record a local kept from a known place is stays refused, as it is for one read at a place.
  def test_which_record_a_local_kept_from_a_known_place_is_refused
    refused("st.equal?(STATES[1])", /`equal\?` on a RecordState made as the game plays/, on: :compiled) do
      n = 0
      a = 0
      game_loop do
        n += 1
        st = STATES[n % 3]
        a += 1 if st.equal?(STATES[1])
      end
    end
  end

  def test_methods_of_the_record_are_walked
    agrees("STATES[n].long?", reads: %i[a b n], passes: 5, on: COMPILER) do
      n = 0
      a = 0
      b = 0
      game_loop do
        n += 1
        a += 1 if STATES[n % 3].long?
        b += STATES[n % 3].score
      end
    end
  end

  def test_records_compared
    agrees("STATES[n] == STATES[m]", reads: %i[a n], passes: 6, on: COMPILER) do
      n = 0
      a = 0
      game_loop do
        n += 1
        a += 1 if STATES[n % 3] == STATES[(n * 2) % 3]
        a += 10 if STATES[n % 3] == STATES[1]
      end
    end
  end

  def test_a_negative_place_and_a_frozen_struct
    agrees("STATES[-n] and POINTS[n]", reads: %i[a b n], passes: 4, on: COMPILER) do
      n = 0
      a = 0
      b = 0
      game_loop do
        n += 1
        a += STATES[-((n % 3) + 1)].ticks
        b += POINTS[n & 1].x * POINTS[n & 1].y
      end
    end
  end

  def test_a_long_array_walked
    agrees("LONG.each", reads: %i[a b], passes: 2, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        LONG.each { |state| a += state.ticks if state.hurts }
        b = LONG.count(&:long?)
      end
    end
  end

  def test_a_place_past_the_end_stops_the_game
    stops("STATES[n] past the end", /The Array `STATES` has no such item, so `\[\]` gives nil in Ruby/, passes: 4, on: COMPILER) do
      n = 0
      a = 0
      game_loop do
        n += 1
        a += STATES[n].ticks
      end
    end
  end

  # A read past the end that the game tests gives nil as Ruby does; only a tested read pays for the
  # flag.
  def test_a_place_past_the_end_tested_for_nil_gives_nil
    agrees("STATES[n] tested through a local", reads: %i[a n], passes: 5, on: COMPILER) do
      n = 0
      a = 0
      game_loop do
        n += 1
        state = STATES[n]
        a += state ? state.ticks : 100
      end
    end
    agrees("STATES[n].nil?", reads: %i[a n], passes: 5, on: COMPILER) do
      n = 0
      a = 0
      game_loop do
        n += 1
        a += 1 if STATES[n].nil?
      end
    end
    agrees("STATES[n] counting back from the end", reads: %i[a n], passes: 5, on: COMPILER) do
      n = 0
      a = 0
      game_loop do
        n -= 1
        state = STATES[n]
        a += state.nil? ? 100 : state.ticks
      end
    end
  end

  def test_which_record_it_is_is_refused
    refused("equal?", /`equal\?` on a RecordState made as the game plays/, on: :compiled) do
      n = 0
      a = 0
      game_loop do
        n += 1
        a += 1 if STATES[n % 3].equal?(STATES[1])
      end
    end
  end

  # Asked of a copy kept in a place, the question puts the class in a room, whose objects are slots, not records: each
  # one is itself under every name, and the answer is Ruby's.
  def test_which_record_a_kept_one_is
    agrees("current.equal?(STATES[1])", reads: %i[a n], passes: 5, on: COMPILER, rooms: { RecordState => 4 }) do
      current = STATES[0]
      n = 0
      a = 0
      game_loop do
        n += 1
        current = STATES[n % 3]
        a += 1 if current.equal?(STATES[1])
        a += 10 * current.ticks
      end
    end
  end

  def test_a_field_that_may_be_nil
    agrees("MAYBE[n].bonus || 7", reads: %i[a n], passes: 5, on: COMPILER) do
      maybe = [RecordMaybe.new(bonus: 3), RecordMaybe.new(bonus: nil), RecordMaybe.new(bonus: 5)].freeze
      n = 0
      a = 0
      game_loop do
        n += 1
        a += maybe[n % 3].bonus || 7
        a += 100 if maybe[(n + 1) % 3].bonus.nil?
      end
    end
  end

  def test_records_that_cannot_be_tables_are_refused
    refused("records with no fields", /An Array of records with no fields, read at a place the game works out/, on: :compiled) do
      empties = [RecordEmpty.new, RecordEmpty.new].freeze
      n = 0
      a = 0
      game_loop do
        n += 1
        a += 1 if empties[n & 1] == RecordEmpty.new
      end
    end
    refused("a record that holds a record", /`inner` holds a RecordState, read at a place the game works out/, on: :compiled) do
      held = [RecordHolder.new(inner: STATES[0]), RecordHolder.new(inner: STATES[1])].freeze
      n = 0
      a = 0
      game_loop do
        n += 1
        a += held[n & 1].inner.ticks
      end
    end
    refused("records of two classes", /An Array that holds a RecordState and a RecordPoint, read at a place the game works out/, on: :compiled) do
      mixed = [STATES[0], POINTS[0]].freeze
      n = 0
      a = 0
      game_loop do
        n += 1
        a += 1 if mixed[n & 1] == STATES[0]
      end
    end
  end
end
