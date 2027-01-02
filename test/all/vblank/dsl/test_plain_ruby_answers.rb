# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

require_relative "../../../ruby_answers_parts"

# Plain Ruby game code held to Ruby's own answers (RubyAnswers, test/ruby_answers.rb): each case
# runs as plain Ruby and as the game, on every lowering, and the names it reads must agree. A
# known gap says what the open work on it is called, and fails once the game agrees.
#
# Add a case here for every new plain-Ruby form, and for every wrong answer a review finds.
# A Struct that holds an Array or another Struct.
AnswerHolding = Struct.new(:items, :n)

# An object that makes an Array of its own.
class AnswerArmed
  attr_reader :hp, :pos

  def initialize(hp)
    @hp = hp
    @pos = [hp + 10]
  end

  def step
    @hp += 1
    @pos[0] += 1
  end
end

# An object that makes Structs when it is asked to.
class AnswerGrower
  attr_reader :made

  def initialize = @made = []
  def add(y) = @made << AnswerPlain.new(0, y)
end

class TestPlainRubyAnswers < Minitest::Test
  include RubyAnswers

  # --- passes ---

  def test_passes_count_alike
    agrees("passes", reads: %i[n], passes: 3) do
      n = 0
      game_loop { n += 1 }
    end
  end

  # --- a box or a sprite asking a thing of the game's for its edges ---

  def test_overlaps_reads_edges_written_with_def_as_each_pass_has_them
    agrees("overlaps? of edges: methods", reads: %i[boxed sprited], passes: 4) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      area = box(0, 0, 8, 8)
      hero = sprite :square, at: [0, 0]
      thing = AnswerEdgeByDef.new
      k = boxed = sprited = 0
      game_loop do
        k += 1
        thing.move((k & 1) * 40)
        boxed += 1 if area.overlaps?(thing)
        sprited += 1 if hero.overlaps?(thing)
      end
    end
  end

  def test_overlaps_reads_edges_kept_by_attr_reader_as_each_pass_has_them
    agrees("overlaps? of edges: reader", reads: %i[boxed sprited], passes: 4) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      area = box(0, 0, 8, 8)
      hero = sprite :square, at: [0, 0]
      thing = AnswerEdgeByReader.new
      k = boxed = sprited = 0
      game_loop do
        k += 1
        thing.move((k & 1) * 40)
        boxed += 1 if area.overlaps?(thing)
        sprited += 1 if hero.overlaps?(thing)
      end
    end
  end

  def test_overlaps_reads_edges_members_of_a_struct_as_each_pass_has_them
    agrees("overlaps? of edges: member", reads: %i[boxed sprited], passes: 4) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      area = box(0, 0, 8, 8)
      hero = sprite :square, at: [0, 0]
      thing = AnswerEdgeByMember.new(0, 8, 0, 8)
      k = boxed = sprited = 0
      game_loop do
        k += 1
        thing.move((k & 1) * 40)
        boxed += 1 if area.overlaps?(thing)
        sprited += 1 if hero.overlaps?(thing)
      end
    end
  end

  def test_overlaps_reads_edges_that_choose_as_each_pass_has_them
    agrees("overlaps? of edges: choice", reads: %i[boxed sprited], passes: 4) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      area = box(0, 0, 8, 8)
      hero = sprite :square, at: [0, 0]
      thing = AnswerEdgeByChoice.new
      k = boxed = sprited = 0
      game_loop do
        k += 1
        thing.move((k & 1) * 40)
        boxed += 1 if area.overlaps?(thing)
        sprited += 1 if hero.overlaps?(thing)
      end
    end
  end

  def test_overlaps_reads_edges_read_from_an_array_as_each_pass_has_them
    agrees("overlaps? of edges: Array", reads: %i[boxed sprited], passes: 4) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      area = box(0, 0, 8, 8)
      hero = sprite :square, at: [0, 0]
      thing = AnswerEdgeByArray.new
      k = boxed = sprited = 0
      game_loop do
        k += 1
        thing.move((k & 1) * 40)
        boxed += 1 if area.overlaps?(thing)
        sprited += 1 if hero.overlaps?(thing)
      end
    end
  end

  def test_overlaps_reads_a_sprite_handed_on_by_a_wrapper_as_each_pass_has_it
    agrees("overlaps? of edges: wrappers", reads: %i[forwarded simple missing], passes: 4) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      area = box(0, 0, 8, 8)
      ball = sprite :square, at: [0, 0]
      two = AnswerHandedForward.new(ball)
      three = AnswerHandedSimple.new(ball)
      four = AnswerHandedMissing.new(ball)
      k = forwarded = simple = missing = 0
      game_loop do
        k += 1
        ball.x = (k & 1) * 40
        forwarded += 1 if area.overlaps?(two)
        simple += 1 if area.overlaps?(three)
        missing += 1 if area.overlaps?(four)
      end
    end
  end

  def test_overlaps_reads_each_of_a_list_of_things_on_each_pass
    agrees("overlaps? of edges: list", reads: %i[touched counted some], passes: 4) do
      things = [AnswerEdgeByDef.new, AnswerEdgeByDef.new, AnswerEdgeByDef.new]
      area = box(0, 0, 8, 8)
      k = touched = counted = some = 0
      game_loop do
        k += 1
        things.each_with_index { |thing, i| thing.move(((k + i) % 3) * 40) }
        touched = 0
        things.each { |thing| touched += 1 if area.overlaps?(thing) }
        counted = things.count { |thing| area.overlaps?(thing) }
        some = things.any? { |thing| area.overlaps?(thing) } ? 1 : 0
      end
    end
  end

  def test_overlaps_refuses_edges_it_cannot_read_on_each_pass
    { "forwardable" => AnswerNumberForward, "SimpleDelegator" => AnswerNumberSimple }.each do |name, kind|
      refused("overlaps? of numbers handed on by #{name}", /write `right` with `def`/) do
        area = box(0, 0, 8, 8)
        thing = kind.new
        k = hits = 0
        game_loop do
          k += 1
          thing.move(k)
          hits += 1 if area.overlaps?(thing)
        end
      end
    end
    refused("overlaps? of edges read from text", /test_plain_ruby_answers\.rb:\d+: `right`.*keep the number in a field/m) do
      area = box(0, 0, 8, 8)
      thing = AnswerEdgeBySplit.new
      hits = 0
      game_loop { hits += 1 if area.overlaps?(thing) }
    end
  end

  def test_blocked_by_refuses_a_thing_of_the_games_own
    refused("blocked_by of an object", /takes a background/) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      hero = sprite :square, at: [0, 0]
      hero.blocked_by(AnswerEdgeByDef.new)
      game_loop {}
    end
  end

  # --- a number written by its name ---

  # `roll :hearts` writes the number of that name, as `hearts = rand` does, in each place game code
  # writes. A range of one number makes the answer known.
  def test_roll_writes_the_number_of_that_name_in_the_loop
    agrees("roll in the loop", reads: %i[hearts seen], passes: 3) do
      hearts = 3
      seen = 0
      game_loop do
        roll :hearts, 9..9
        seen = hearts
      end
    end
  end

  def test_roll_writes_the_number_of_that_name_in_a_routine
    agrees("roll in a func", reads: %i[hearts seen], passes: 3) do
      hearts = 3
      seen = 0
      func(:heal) { roll :hearts, 9..9 }
      game_loop do
        call :heal
        seen = hearts
      end
    end
  end

  def test_roll_writes_the_number_of_that_name_in_a_scene
    agrees("roll in a scene", reads: %i[hearts seen], passes: 3) do
      hearts = 3
      seen = 0
      mode = :play
      scene(:play) do
        roll :hearts, 9..9
        seen = hearts
      end
      game_loop { call mode }
    end
  end

  def test_roll_writes_the_number_of_that_name_in_a_repeat
    agrees("roll in a repeat", reads: %i[hearts seen], passes: 3) do
      hearts = 3
      seen = 0
      game_loop do
        repeat(2) { roll :hearts, 9..9 }
        seen = hearts
      end
    end
  end

  def test_roll_writes_the_number_of_that_name_in_a_timer_block
    agrees("roll in every and after", reads: %i[hearts lives seen], passes: 4) do
      hearts = 3
      lives = 3
      seen = 0
      game_loop do
        every(2) { roll :hearts, 9..9 }
        after(3) { roll :lives, 7..7 }
        seen = hearts + lives
      end
    end
  end

  def test_roll_writes_the_number_of_that_name_in_a_method_of_the_game
    agrees("roll in a method", reads: %i[hearts seen], passes: 3) do
      hearts = 3
      seen = 0
      roller = AnswerRoller.new(self)
      game_loop do
        roller.heal
        seen = hearts
      end
    end
  end

  def test_a_read_before_the_roll_of_a_pass_sees_the_number_before
    agrees("read, roll, read", reads: %i[hearts before seen], passes: 3) do
      hearts = 3
      before = 0
      seen = 0
      game_loop do
        before = hearts
        roll :hearts, 9..9
        seen = hearts
      end
    end
  end

  def test_a_local_of_the_pass_set_to_the_number_keeps_it_across_the_roll
    agrees("b = hearts, roll, seen = b", reads: %i[hearts seen], passes: 3) do
      hearts = 3
      seen = 0
      game_loop do
        held = hearts
        roll :hearts, 9..9
        seen = held
        hearts = 3
      end
    end
  end

  def test_a_number_read_before_the_roll_on_one_line_is_the_one_before
    agrees("hearts + roll(:hearts)", reads: %i[hearts seen], passes: 3) do
      hearts = 3
      seen = 0
      game_loop do
        seen = hearts + roll(:hearts, 9..9)
        hearts = 3
      end
    end
  end

  def test_what_roll_answers_is_the_number_it_wrote
    agrees("seen = roll(:half)", reads: %i[half seen], passes: 3) do
      half = 1.5
      seen = 0
      game_loop do
        seen = roll(:half, 9..9)
      end
    end
  end

  def test_roll_in_a_routine_declared_before_the_loop_adds_to_the_same_number
    agrees("roll in a routine, += in the loop", reads: %i[hearts seen], passes: 3) do
      hearts = 3
      seen = 0
      func(:heal) { roll :hearts, 9..9 }
      game_loop do
        call :heal
        hearts += 1
        seen = hearts
      end
    end
  end

  def test_roll_writes_only_where_the_test_holds
    agrees("roll under a test", reads: %i[hearts lives seen], passes: 3) do
      hearts = 3
      lives = 3
      seen = 0
      game_loop do
        roll :hearts, 9..9 if seen == 0
        roll :lives, 7..7 if pressed(:a)
        seen = hearts + lives
      end
    end
  end

  def test_roll_writes_the_number_a_local_names
    agrees("which = :hearts; roll which", reads: %i[hearts seen], passes: 3) do
      hearts = 3
      seen = 0
      which = :hearts
      game_loop do
        roll which, 9..9
        seen = hearts
      end
    end
  end

  def test_roll_writes_a_number_that_started_as_a_fraction_nil_or_a_symbol
    # A place that starts as nil is named apart from its local, so `seen` is what reads it.
    agrees("roll into a fraction, a nil and a Symbol", reads: %i[half mode seen], passes: 3) do
      half = 1.5
      none = nil
      mode = :title
      seen = 0
      game_loop do
        roll :half, 9..9
        roll :none, 8..8
        roll :mode, 7..7
        seen = half + none + mode
      end
    end
  end

  # `number:` given the name of a number picks by that number, with a Hash or a list.
  def test_call_picks_by_the_number_of_the_name_it_is_given
    agrees("a Hash, the number written in the loop", reads: %i[state seen], passes: 5) do
      state = 0
      seen = 0
      func(:title) { seen += 1 }
      func(:play) { seen += 10 }
      game_loop do
        state = 1 if seen == 2
        call({ 0 => :title, 1 => :play }, number: :state)
      end
    end
    agrees("a Hash, the number written in a routine it picks", reads: %i[state seen], passes: 5) do
      state = 0
      seen = 0
      func(:title) do
        seen += 1
        state = 1 if seen == 2
      end
      func(:play) { seen += 10 }
      game_loop { call({ 0 => :title, 1 => :play }, number: :state) }
    end
    agrees("a list, the number written in the loop", reads: %i[state seen], passes: 5) do
      state = 0
      seen = 0
      func(:title) { seen += 1 }
      func(:play) { seen += 10 }
      game_loop do
        state = 1 if seen == 2
        call [:title, :play], number: :state
      end
    end
  end

  # A Symbol that names something else is no write of the number of that name.
  def test_a_scene_picked_by_name_leaves_the_number_of_that_name
    agrees("call mode with play = 2", reads: %i[play seen], passes: 3) do
      play = 2
      seen = 0
      mode = :play
      scene(:play) { seen = play }
      game_loop { call mode }
    end
  end

  # Above the game loop, `call mode` runs the scene that `mode` names there, as Ruby does.

  def test_a_scene_picked_by_name_above_the_loop
    agrees("call mode above game_loop", reads: %i[a], passes: 3) do
      seen = 0
      a = 0
      mode = :swap
      scene(:swap) { seen += 1 }
      call mode
      game_loop { a = seen }
    end
  end

  def test_a_scene_picked_by_name_above_the_loop_and_in_it_where_play_changes_the_name
    agrees("call mode above and in game_loop", reads: %i[seen], passes: 4) do
      seen = 0
      mode = :swap
      scene(:swap) do
        seen += 1
        mode = :play
      end
      scene(:play) { seen += 10 }
      call mode
      game_loop { call mode }
    end
  end

  # The second call above the loop takes the name the first one's scene gave.
  def test_a_scene_that_renames_itself_above_the_loop_is_not_run_twice
    agrees("call mode twice above game_loop", reads: %i[a], passes: 3) do
      seen = 0
      a = 0
      mode = :swap
      scene(:swap) do
        seen += 1
        mode = :play
      end
      scene(:play) { seen += 10 }
      call mode
      call mode
      game_loop { a = seen }
    end
  end

  def test_a_name_given_again_above_the_loop_after_the_scene_it_picked
    agrees("call mode; mode = :play; call mode in game_loop", reads: %i[seen], passes: 3) do
      seen = 0
      mode = :splash
      scene(:splash) { seen += 100 }
      scene(:play) { seen += 1 }
      call mode
      mode = :play
      game_loop { call mode }
    end
  end

  def test_two_scenes_picked_by_one_name_above_the_loop
    agrees("call mode; mode = :play; call mode above game_loop", reads: %i[a], passes: 3) do
      seen = 0
      a = 0
      mode = :splash
      scene(:splash) { seen += 100 }
      scene(:play) { seen += 1 }
      call mode
      mode = :play
      call mode
      game_loop { a = seen }
    end
  end

  def test_a_scene_picked_above_the_loop_by_a_name_read_from_an_array_and_a_hash
    agrees("call modes[1]; call named[:start]", reads: %i[a], passes: 3) do
      seen = 0
      a = 0
      scene(:splash) { seen += 100 }
      scene(:play) { seen += 1 }
      modes = %i[splash play]
      named = { start: :splash }
      call modes[1]
      call named[:start]
      game_loop { a = seen }
    end
  end

  def test_a_scene_picked_by_name_in_a_block_above_the_loop
    agrees("2.times { call mode } above game_loop", reads: %i[a], passes: 3) do
      seen = 0
      a = 0
      mode = :swap
      scene(:swap) { seen += 1 }
      2.times { call mode }
      game_loop { a = seen }
    end
  end

  def test_a_name_given_again_above_the_loop_that_play_changes_too
    agrees("call mode; mode = :play above, mode = :splash in game_loop", reads: %i[seen], passes: 4) do
      seen = 0
      mode = :splash
      scene(:splash) { seen += 100 }
      scene(:play) { seen += 1 }
      call mode
      mode = :play
      game_loop do
        call mode
        mode = :splash
      end
    end
  end

  def test_a_scene_picked_above_the_loop_by_a_name_in_an_instance_variable
    agrees("call @mode above and in game_loop", reads: %i[seen], passes: 3) do
      seen = 0
      @mode = :splash
      scene(:splash) do
        seen += 100
        @mode = :play
      end
      scene(:play) { seen += 1 }
      call @mode
      game_loop { call @mode }
    end
  end

  # A name a `func` gave on the console, above the loop, is the name the call after it takes.
  def test_a_scene_picked_above_the_loop_by_a_name_a_func_gave
    agrees("call :turn; call mode above game_loop", reads: %i[a], passes: 3) do
      seen = 0
      a = 0
      mode = :splash
      scene(:splash) { seen += 100 }
      scene(:play) { seen += 1 }
      func(:turn) { mode = :play }
      call :turn
      call mode
      game_loop { a = seen }
    end
  end

  # What a routine run by such a call writes is read from the console's number by the lines after.

  def test_a_number_a_scene_picked_by_name_above_the_loop_writes_is_read_after_it
    agrees("call mode; s = Pt.new(r + 1), the scene adds to r", reads: %i[a b], passes: 3) do
      r = 3
      a = 0
      b = 0
      mode = :swap
      scene(:swap) { r += 5 }
      call mode
      q = AnswerPoint.new(r + 1, 0, 0)
      row = [r + 2, 5]
      game_loop do
        a = q.x
        b = row[0]
      end
    end
  end

  def test_a_number_a_routine_picked_by_a_var_above_the_loop_writes_is_read_after_it
    agrees("call of a var holding a Symbol, then the number the routine adds to", reads: %i[a b], passes: 3) do
      r = 3
      a = 0
      b = 0
      mode = var(:mode, :swap) # `var`: the form that keeps a name in a variable
      func(:swap) { r += 5 }
      call mode
      s = r + 1
      q = AnswerPoint.new(r + 2, 0, 0)
      game_loop do
        a = s
        b = q.x
      end
    end
  end

  def test_a_plain_write_between_two_loops_the_console_runs_above_the_loop
    agrees("a write between two `repeat`s above the loop", reads: %i[out], passes: 3) do
      v = var(:v, 2)
      x = 1
      w = 0
      out = 0
      x += 2
      repeat(v) { w += 5 }
      x += 1
      repeat(3) { w += v + x }
      x += 1
      game_loop do
        x += 4 if v < 5
        out = x + (w * 1000)
      end
    end
    agrees("a write after a `repeat` that read the number", reads: %i[out], passes: 3) do
      v = var(:v, 2)
      x = 1
      w = 0
      out = 0
      repeat(v) { w += x }
      x += 1
      repeat(3) { w += x }
      x += 1
      game_loop { out = x + (w * 100) }
    end
    agrees("writes of an item and a field between two `repeat`s", reads: %i[out], passes: 3) do
      v = var(:v, 2)
      at = AnswerPoint.new(1, 0, 0)
      row = [1, 2]
      w = 0
      out = 0
      repeat(v) { w += at.x + row[0] }
      at.x += 1
      row[0] += 3
      repeat(3) { w += at.x + row[0] }
      at.x += 1
      row[0] += 1
      game_loop { out = at.x + (row[0] * 100) + (w * 10_000) }
    end
  end

  # A name that is a `func` stays a plain call.
  def test_a_func_picked_by_name_above_the_loop
    agrees("call mode, a func", reads: %i[a], passes: 3) do
      seen = 0
      a = 0
      mode = :count
      func(:count) { seen += 1 }
      call mode
      call mode
      game_loop { a = seen }
    end
  end

  # Splash, then a `case` over the other scenes: two variables, and no scene picked by both.
  def test_a_scene_picked_by_name_above_the_loop_beside_a_case_over_other_scenes
    agrees("call mode, then case state", reads: %i[seen], passes: 3) do
      seen = 0
      state = 0
      mode = :splash
      scene(:splash) { seen += 100 }
      scene(:title) { seen += 1 }
      scene(:play) { seen += 10 }
      call mode
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
        state = 1
      end
    end
  end

  # A line of the setting up that sets a number again after a `call` of a name stores it where the
  # line is, though the call was replaced by what it runs.
  def test_a_number_set_again_after_a_call_of_a_funcs_name
    agrees("call mode, a func, then score += 5", reads: %i[score], passes: 3) do
      score = 3
      func(:w) { score += 1 }
      mode = :w
      call mode
      score += 5
      game_loop {}
    end
    agrees("call fs[0], then score = 5", reads: %i[score], passes: 3) do
      score = 3
      fs = [:up]
      func(:up) { score += 1 }
      call fs[0]
      score = 5
      game_loop { call :up }
    end
    agrees("call mode, a scene, then score = 5", reads: %i[score], passes: 3) do
      score = 3
      scene(:w) { score += 1 }
      scene(:play) { score += 1 }
      mode = :w
      call mode
      score = 5
      mode = :play
      game_loop { call mode }
    end
  end

  def test_self_call_of_a_name_above_the_loop
    agrees("self.call(mode)", reads: %i[seen], passes: 3) do
      seen = 0
      scene(:title) { seen += 1 }
      mode = :title
      self.call(mode)
      game_loop { call mode }
    end
  end

  def test_a_call_of_a_scene_in_a_method_above_the_loop_is_refused
    refused("a method calls the scene", /a `call` in a method cannot run a scene above the `game_loop`/) do
      scene(:title) {}
      mode = :title
      def self.go(name) = call(name)
      go(mode)
      game_loop { call mode }
    end
  end

  def test_two_calls_of_names_on_one_line_above_the_loop_are_refused
    refused("call m1; call m2 on one line", /`call` written two times on one line/) do
      scene(:a) {}
      scene(:b) {}
      m1 = :a
      m2 = :b
      call m1; call m2
      game_loop {}
    end
  end

  # A routine the console ran writes the Array, and Ruby still reads the name from before.
  def test_a_name_read_from_an_array_a_routine_wrote_is_refused
    refused("call h[0]", /`h\[0\]` used above the loop after the console writes it/) do
      score = 0
      h = [:b]
      func(:b) { score = 1 }
      func(:c) { score = 2 }
      func(:d) { h[0] = :c }
      call :d
      call h[0]
      game_loop {}
    end
    refused("m = h[0]; call m", /`h\[0\]` used above the loop after the console writes it/) do
      score = 0
      h = [:b]
      func(:b) { score = 1 }
      func(:c) { score = 2 }
      func(:d) { h[0] = :c }
      call :d
      m = h[0]
      call m
      game_loop {}
    end
  end

  # An Array no routine wrote before the line reads it as Ruby does.
  def test_a_name_read_from_an_array_no_routine_wrote_before
    agrees("call h[0], written only by the loop", reads: %i[score], passes: 3) do
      score = 0
      h = [:b]
      func(:b) { score += 1 }
      func(:c) { score += 10 }
      call h[0]
      game_loop { h[0] = :c }
    end
  end

  # A routine that a call above the loop ran may have given the place another name, which the
  # next call runs.
  def test_a_call_by_a_name_a_routine_gave_runs_it
    agrees("the second call runs the func the first one named", reads: %i[out], passes: 3) do
      n = 1
      out = 0
      mode = :d
      func(:d) { mode = :e }
      func(:e) { n = 9 }
      call mode
      call mode
      m = n + 1
      game_loop { out = m }
    end
    agrees("an object made with the number, three funcs on", reads: %i[out], passes: 3) do
      n = 1
      out = 0
      mode = :d
      func(:d) { mode = :e }
      func(:e) { mode = :f }
      func(:f) { n = 9 }
      call mode
      call mode
      call mode
      held = AnswerPoint.new(n, 0, 0)
      game_loop { out = held.x }
    end
    agrees("a scene gives a func's name", reads: %i[out], passes: 3) do
      n = 1
      out = 0
      mode = :d
      scene(:d) { mode = :e }
      func(:e) { n = 9 }
      call mode
      call mode
      m = n
      game_loop { out = m }
    end
    agrees("the name given under a test, so the console picks", reads: %i[out], passes: 3) do
      n = 1
      out = 0
      mode = :d
      func(:d) { mode = :e if rand(0..1) < 2 }
      func(:e) { n = 9 }
      call mode
      call mode
      m = n
      game_loop { out = m }
    end
  end

  def test_a_var_given_a_name_after_its_line_runs_it_above_the_loop
    agrees("call mode two times, mode a var", reads: %i[out], passes: 3) do
      n = 1
      out = 0
      mode = var :mode, :d
      func(:d) { mode = :e }
      func(:e) { n = 9 }
      call mode
      call mode
      m = n
      game_loop { out = m }
    end
  end

  # `call f`, f naming one func, holds no number for the game to share.
  def test_a_number_held_after_a_call_of_a_name_above_the_loop
    agrees("call mode, then an object holds the number", reads: %i[out], passes: 3) do
      n = 1
      out = 0
      mode = :f
      func(:f) { n = 9 }
      call mode
      held = AnswerPoint.new(n, 0, 0)
      game_loop { out = held.x }
    end
  end

  def test_a_local_given_a_name_a_routine_set_holds_the_name
    agrees("m2 = mode, then call m2", reads: %i[out], passes: 3) do
      out = 0
      func(:b) { out = 1 }
      mode = :d
      func(:d) { mode = :b if rand(0..1) < 2 }
      call mode
      m2 = mode
      call m2
      game_loop {}
    end
    agrees("m2 = mode, then call m2 in the loop", reads: %i[out], passes: 3) do
      out = 0
      func(:b) { out += 1 }
      mode = :d
      func(:d) { mode = :b if rand(0..1) < 2 }
      call mode
      m2 = mode
      game_loop { call m2 }
    end
  end

  def test_a_name_read_from_an_array_before_a_routine_wrote_it
    agrees("m = h[0] read before the call that writes it", reads: %i[out], passes: 3) do
      out = 0
      func(:b) { out = 1 }
      func(:c) { out = 2 }
      h = [:b]
      m = h[0]
      func(:d) { h[0] = :c }
      call :d
      call m
      game_loop {}
    end
  end

  # What a scene shows is held to one variable, so one scene picked by two is refused.
  def test_a_scene_picked_above_the_loop_and_by_another_variable_in_it_is_refused
    refused("call mode above game_loop, call other in it", /What :splash shows.*follows one variable/) do
      screen :tiled
      image(:dot, "#" => :red) { (["#" * 8] * 8).join("\n") }
      mode = :splash
      other = :title
      scene(:splash) { sprite(:one, at: [0, 0], facing: { right: :dot }) }
      scene(:title) {}
      call mode
      game_loop do
        call other
        other = :splash
      end
    end
  end

  def test_a_scene_with_a_sprite_of_its_own_picked_by_two_vars_is_refused
    refused("call a; call mode, both pick :hud, which shows a sprite", /What :hud shows.*follows one variable/) do
      screen :tiled
      image(:dot, "#" => :red) { (["#" * 8] * 8).join("\n") }
      a = var(:a, :title) # `var`: the form that keeps a name in a variable
      mode = var(:mode, :hud)
      scene(:title) { a = :hud }
      scene(:hud) { sprite(:one, at: [0, 0], facing: { right: :dot }) }
      game_loop do
        call a
        call mode
      end
    end
  end

  # A scene that shows nothing of its own runs the same by either variable.
  def test_a_scene_that_shows_nothing_is_picked_by_two_vars
    agrees("call a; call mode, both pick :hud", reads: %i[seen], passes: 3) do
      seen = 0
      a = :title
      mode = :hud
      scene(:title) { seen += 1 }
      scene(:hud) { seen += 10 }
      game_loop do
        call a
        call mode
        a = :hud
        mode = :title
      end
    end
  end

  # Two variables that share no scene each pick their own.
  def test_two_cases_over_other_scenes_are_built
    agrees("case state and case other, no scene in both", reads: %i[seen], passes: 3) do
      seen = 0
      state = 0
      other = 0
      scene(:title) { seen += 1 }
      scene(:hud) { seen += 10 }
      game_loop do
        case state
        when 0 then call :title
        end
        case other
        when 0 then call :hud
        end
        state = 1
        other = 1
      end
    end
  end

  # The numbers an Array starts with go in the cartridge and are copied in as a block (IR::StartTables).

  def test_arrays_setup_makes_of_many_numbers_start_with_them
    reads = %i[a b c d e]
    agrees("long Arrays of numbers, flags, names and fractions", reads: reads, passes: 4) do
      made = Array.new(40) { |i| (i * 7919) % 251 }
      wide = Array.new(12) { |i| (i - 6) * 40_000 }
      room = [-1, 2, -3, 4, -5, 6, -7, 8, -9, 10]
      same = Array.new(30, 7)
      flags = [true, false, true, true, false, true, false, false, true, false, true]
      a = b = c = d = e = 0
      at = 0
      game_loop do
        a += made[at] + made[39 - at]
        b += wide[at]
        c += room[at] + room.size
        d += same[at] + same[29]
        e += flags[at] ? 1 : 2
        room << at if room.size < 14
        same[at] += 1
        at += 1
      end
    end
  end

  # A table is as narrow as holds its numbers, and the Array the game later gives bigger ones is
  # wider: each entry is widened as it is copied in, with its sign.
  def test_numbers_narrower_in_the_cartridge_than_in_the_array_keep_their_signs
    agrees("bytes into words and halves, halves into words", reads: %i[a b c], passes: 5) do
      small = Array.new(20) { |i| i - 10 }
      flat = Array.new(300) { |i| (i * 11) % 251 }
      mid = Array.new(24) { |i| (i - 12) * 1000 }
      a = b = c = 0
      at = 0
      game_loop do
        a += small[at]
        small[at] += 40_000
        a += small[at]
        b += flat[at] + flat[299 - at]
        flat[at] += 1000
        b += flat[at]
        c += mid[at]
        mid[at] += 100_000
        c += mid[at]
        at += 1
      end
    end
  end

  # A console whose cartridge is read a bank at a time keeps a long table in parts.
  # 900 words are a table of 3,600 bytes, which the Color keeps in a bank of the cartridge.
  def test_a_long_array_the_game_writes_starts_with_its_numbers
    agrees("900 words", reads: %i[a], passes: 4) do
      long = Array.new(900) { |i| (i * 40_009) % 100_000 }
      places = [0, 255, 256, 511, 512, 899]
      a = 0
      at = 0
      game_loop do
        a += long[places[at]] + long[places[at] + 1 - (places[at] / 899)]
        long[places[at]] += 1
        at += 1
      end
    end
  end

  # Records are kept a list for each field, each given its numbers at their places.
  def test_fields_of_many_records_setup_makes_start_with_their_numbers
    agrees("12 records, two fields", reads: %i[a b], passes: 4, rooms: { AnswerPoint => 16 }) do
      points = Array.new(12) { |i| AnswerPoint.new((i * 5) - 20, 100 - i, 0) }
      a = b = 0
      at = 0
      game_loop do
        a += points[at].x + points[11 - at].y
        b += points[at].y
        points[at].x += 1
        at += 1
      end
    end
  end

  def test_an_array_given_back_by_start_over_has_the_numbers_it_started_with
    agrees("start_over after changing an Array", reads: %i[a], passes: 8, on: COMPILER) do
      a = 0
      n = 0
      part :play
      row = Array.new(20) { |i| i * 3 }
      game_loop do
        n += 1
        row[2] += 100
        a = row[2] + row[19]
        start_over :play if n == 4
      end
    end
  end

  # A name the game picks means the number of whichever name it holds.
  def test_roll_of_a_name_that_the_game_changes_writes_that_number
    agrees("roll which", reads: %i[hearts lives], passes: 4) do
      hearts = 3
      lives = 3
      which = :hearts
      n = 0
      game_loop do
        n += 1
        which = :lives if n > 2
        roll which, 9..9
      end
    end
  end

  def test_roll_of_a_name_picked_by_a_test_writes_that_number
    agrees("roll of a ternary", reads: %i[hearts lives], passes: 4) do
      hearts = 3
      lives = 4
      n = 0
      game_loop do
        n += 1
        roll n.odd? ? :hearts : :lives, 9..9
        hearts += lives
      end
    end
  end

  # --- a number of the setting up written on the console ---

  # A roll, a repeat and a routine run on the console, so the lines of the setting up after them
  # read the number they left, as Ruby does.
  def test_a_roll_above_the_loop_writes_the_number_of_that_name
    agrees("roll above the loop", reads: %i[hearts seen], passes: 3) do
      hearts = 3
      seen = 0
      roll :hearts, 9..9
      game_loop { seen = hearts }
    end
  end

  def test_a_roll_above_the_loop_is_added_to_in_the_loop
    agrees("roll above, then +=", reads: %i[hearts seen], passes: 3) do
      hearts = 3
      seen = 0
      roll :hearts, 9..9
      game_loop do
        hearts += 1
        seen = hearts
      end
    end
  end

  def test_a_line_above_the_loop_reads_the_number_a_roll_left
    agrees("x = hearts + 1 after a roll", reads: %i[x hearts], passes: 2) do
      hearts = 3
      x = 0
      roll :hearts, 9..9
      x = hearts + 1
      game_loop { x += 0 if pressed(:a) }
    end
  end

  def test_a_roll_in_a_repeat_above_the_loop
    agrees("roll in a repeat above", reads: %i[x hearts], passes: 2) do
      hearts = 3
      x = 0
      repeat(2) { roll :hearts, 9..9 }
      x = hearts + 1
      game_loop { x += 0 if pressed(:a) }
    end
  end

  def test_a_roll_in_an_if_above_the_loop
    agrees("roll in an if above", reads: %i[x hearts], passes: 2) do
      hearts = 3
      x = 0
      start = 3
      if start > 2
        roll :hearts, 9..9
      end
      x = hearts + 1
      game_loop { x += 0 if pressed(:a) }
    end
  end

  def test_a_roll_in_a_routine_called_above_the_loop
    agrees("roll in a func called above", reads: %i[x hearts], passes: 2) do
      hearts = 3
      x = 0
      func(:heal) { roll :hearts, 9..9 }
      call :heal
      x = hearts + 1
      game_loop { x += 0 if pressed(:a) }
    end
  end

  def test_a_roll_as_a_scene_is_made
    agrees("roll in initialize", reads: %i[x hearts], passes: 2) do
      hearts = 3
      x = 0
      room = scene AnswerStartRoller
      x = hearts + 1
      game_loop do
        room.update
        x += 0 if pressed(:a)
      end
    end
  end

  def test_an_add_in_a_repeat_above_the_loop_is_read_by_the_next_line
    agrees("repeat adds, setup reads", reads: %i[x level], passes: 2) do
      level = 0
      x = 0
      repeat(3) { level += 1 }
      x = level + 10
      game_loop { x += 0 if pressed(:a) }
    end
  end

  def test_an_add_in_a_routine_is_read_after_the_call
    agrees("routine adds, setup reads", reads: %i[x level], passes: 2) do
      level = 0
      x = 0
      func(:up) { level += 1 }
      call :up
      call :up
      x = level + 10
      game_loop { x += 0 if pressed(:a) }
    end
  end

  def test_an_add_in_a_routine_called_by_a_routine_is_read_after_the_call
    agrees("routine calls a routine", reads: %i[x level], passes: 2) do
      level = 0
      x = 0
      func(:up) { level += 1 }
      func(:twice) do
        call :up
        call :up
      end
      call :twice
      x = level + 10
      game_loop { x += 0 if pressed(:a) }
    end
  end

  def test_a_routine_picked_by_a_number_the_setting_up_counted
    agrees("call picked by a counted number", reads: %i[seen level], passes: 3) do
      seen = 0
      func(:near) { seen = 1 }
      func(:far) { seen = 2 }
      level = 0
      repeat(1) { level += 1 }
      call %i[near far], number: level
      game_loop do
        seen += 0 if pressed(:a)
        level += 0 if pressed(:b)
      end
    end
  end

  # Ruby copies the number, so a write of the copy leaves the counted one as it was.
  def test_a_copy_of_the_counted_number_is_a_number_of_its_own
    agrees("x = level, then x += 1", reads: %i[x level], passes: 2) do
      level = 0
      x = 0
      repeat(1) { level += 1 }
      x = level
      x += 5
      game_loop { x += 0 if pressed(:a) }
    end
  end

  def test_a_line_above_the_loop_that_sets_the_counted_number_sets_it
    agrees("level = 7 after the repeat", reads: %i[seen level], passes: 2) do
      level = 0
      seen = 0
      repeat(1) { level += 1 }
      level = level + 6
      game_loop { seen = level }
    end
  end

  def test_a_line_above_the_loop_that_adds_to_the_counted_number
    agrees("level += 2 after the repeat", reads: %i[seen level], passes: 2) do
      level = 0
      seen = 0
      repeat(1) { level += 1 }
      level += 2
      game_loop { seen = level }
    end
  end

  # A line that changes a number outside a repeat or a routine is worked out while building.
  def test_a_plain_add_above_the_loop_stays_a_number_ruby_keeps
    agrees("hearts += 1 above, then an Array made of it", reads: %i[seen], passes: 2) do
      hearts = 1
      hearts += 2
      cells = Array.new(hearts, 4)
      seen = 0
      game_loop { seen = cells.size + hearts }
    end
  end

  # --- a handle given its place above the loop ---

  def test_a_sprite_starts_at_the_number_a_repeat_counted
    agrees("sprite at: a counted number", reads: %i[seen], passes: 2) do
      image(:dot, "#" => :white) { "##" }
      x = 0
      seen = 0
      repeat(5) { x += 8 }
      hero = sprite :dot, at: [x, 20]
      game_loop { seen = hero.x }
    end
  end

  def test_a_sprite_starts_at_a_number_drawn_above_the_loop
    agrees("sprite at: a drawn number", reads: %i[seen], passes: 2) do
      image(:dot, "#" => :white) { "##" }
      x = rand(40..40)
      seen = 0
      hero = sprite :dot, at: [x, x + 1]
      game_loop { seen = hero.x * 100 + hero.y }
    end
  end

  def test_a_var_starts_at_the_number_a_repeat_counted
    agrees("var started at a counted number", reads: %i[seen], passes: 2) do
      x = 0
      seen = 0
      repeat(5) { x += 8 }
      y = var(:y, x) # `var`: the case is where a `var` line's start comes from
      game_loop { seen = y }
    end
  end

  def test_a_changed_array_holds_its_own_copy_of_a_counted_number
    agrees("a << a counted number, the Array changed by the game", reads: %i[seen b]) do
      x = 0
      repeat(5) { x += 8 }
      a = [0]
      a << x
      seen = 0
      b = 0
      game_loop do
        a[1] += 1
        seen = a[1]
        b = x
      end
    end
  end

  # --- a number worked out from a drawn one ---

  def test_a_number_worked_out_from_a_drawn_one_keeps_it_when_the_loop_changes_the_draw
    agrees("x = h + 1, h changed in the loop", reads: %i[seen], passes: 3) do
      h = rand(9..9)
      x = h + 1
      seen = 0
      game_loop do
        h += 1
        seen = x * 100 + h
      end
    end
  end

  def test_a_number_worked_out_from_a_drawn_one_keeps_it_when_a_line_above_changes_the_draw
    agrees("x = h + 1, h changed above", reads: %i[x seen], passes: 2) do
      h = rand(9..9)
      seen = 0
      x = h + 1
      h += 1
      seen = x * 100 + h
      game_loop { seen += 0 if pressed(:a) }
    end
  end

  def test_rand_of_a_number_draws_what_rand_of_the_range_below_it_draws
    agrees("rand(100)", reads: %i[same drawn], passes: 5) do
      seed 9
      first = rand(100)
      seed 9
      again = rand(0...100)
      same = drawn = pass = 0
      game_loop do
        pass += 1
        same += 1 if first == again
        seed pass
        one = rand(100)
        two = rand(7)
        seed pass
        same += 1 if one == rand(0...100)
        same += 1 if two == rand(0...7)
        drawn += 1 if one.between?(0, 99) && two.between?(0, 6)
      end
    end
  end

  # --- one drawn number that several names hold ---

  def test_an_array_item_that_holds_a_draw_changes_alone
    agrees("row = [r, 0], row[0] += 1", reads: %i[a b], passes: 3) do
      a = 0
      b = 0
      r = rand(4..4)
      row = [r, 0]
      game_loop do
        row[0] += 1
        a = row[0]
        b = r
      end
    end
  end

  def test_an_array_of_a_shared_draw_changed_at_a_place_the_game_works_out
    agrees("row[i] += 1 where row holds r", reads: %i[a b], passes: 3) do
      a = 0
      b = 0
      i = 0
      r = rand(4..4)
      row = [r, 0]
      game_loop do
        row[i] += 1
        a = row[i]
        b = r
        i = 1 - i
      end
    end
  end

  def test_each_item_of_an_array_made_of_one_draw_changes_alone
    agrees("Array.new(3, rand)", reads: %i[a b], passes: 3) do
      a = 0
      b = 0
      row = Array.new(3, rand(4..4))
      game_loop do
        row[0] += 1
        a = row[0]
        b = row[1]
      end
    end
  end

  def test_a_dup_of_an_array_of_a_draw_keeps_its_own_number
    agrees("row.dup", reads: %i[a b], passes: 3) do
      a = 0
      b = 0
      row = [rand(4..4), 0]
      copy = row.dup
      game_loop do
        row[0] += 1
        a = row[0]
        b = copy[0]
      end
    end
  end

  def test_a_local_given_a_draw_another_name_holds_changes_alone
    agrees("x = r, x += 1", reads: %i[a b], passes: 3) do
      a = 0
      b = 0
      r = rand(4..4)
      x = r
      game_loop do
        x += 1
        a = x
        b = r
      end
    end
  end

  def test_a_block_keeps_the_draw_its_name_held
    agrees("kept = -> { m }, n += 1", reads: %i[a b], passes: 2) do
      a = 0
      b = 0
      n = rand(4..4)
      m = n
      kept = -> { m }
      n += 1
      held = kept.call
      game_loop do
        a = held
        b = n
      end
    end
  end

  def test_a_hash_item_added_to_above_the_loop_leaves_the_draw
    agrees("h = { x: r }, h[:x] += 1", reads: %i[a b], passes: 2) do
      a = 0
      b = 0
      r = rand(4..4)
      h = { x: r }
      h[:x] += 1
      game_loop do
        a = h[:x]
        b = r
      end
    end
  end

  def test_a_data_keeps_the_draw_it_was_made_with
    agrees("Data.new(n), n += 1", reads: %i[a b], passes: 2) do
      a = 0
      b = 0
      n = rand(4..4)
      d = AnswerFixed.new(n)
      n += 1
      game_loop do
        a = d.x
        b = n
      end
    end
  end

  def test_a_name_given_a_fraction_of_a_draw_under_another_name_reads_a_fraction
    agrees("half = r * 0.5, kept = half", reads: %i[a b], passes: 2) do
      a = 0
      b = 0
      r = rand(3..3)
      half = r * 0.5
      kept = half
      game_loop do
        a = (kept * 4).to_i
        b = (half * 4).to_i
      end
    end
  end

  def test_a_fraction_of_a_draw_is_kept_when_its_name_is_given_another
    agrees("half = r * 0.5, kept = half, half = 2.25", reads: %i[a b], passes: 2) do
      a = 0
      b = 0
      r = rand(3..3)
      half = r * 0.5
      kept = half
      half = 2.25
      game_loop do
        a = (kept * 4).to_i
        b = (half * 4).to_i
      end
    end
  end

  def test_a_struct_field_worked_out_from_a_draw_keeps_it
    agrees("Pt.new(0, x * 2), x += 1", reads: %i[a b], passes: 4) do
      a = 0
      b = 0
      x = rand(4..4)
      q = AnswerPlain.new(0, x * 2)
      game_loop do
        a = q.y
        x += 1
        b = x
      end
    end
  end

  def test_an_array_item_worked_out_from_a_draw_keeps_it
    agrees("row = [x * 2, 0], x += 1", reads: %i[a b], passes: 3) do
      a = 0
      b = 0
      x = rand(4..4)
      row = [x * 2, 0]
      game_loop do
        a = row[0]
        x += 1
        b = x
      end
    end
  end

  def test_a_hash_item_worked_out_from_a_draw_keeps_it
    agrees("h = { y: x * 2 }, x += 1", reads: %i[a b], passes: 3) do
      a = 0
      b = 0
      x = rand(4..4)
      h = { y: x * 2 }
      game_loop do
        a = h[:y]
        x += 1
        b = x
      end
    end
  end

  def test_an_array_item_changed_above_the_loop_leaves_the_draw
    agrees("repeat(2) { row[0] += 1 }", reads: %i[a b], passes: 2) do
      a = 0
      b = 0
      r = rand(4..4)
      row = [r, 0]
      repeat(2) { row[0] += 1 }
      game_loop do
        a = row[0]
        b = r
      end
    end
  end

  def test_an_array_item_keeps_the_draw_when_its_name_is_given_a_number
    agrees("row = [r, 0], r = 9", reads: %i[a b], passes: 3) do
      a = 0
      b = 0
      r = rand(4..4)
      row = [r, 0]
      r = 9
      game_loop do
        row[0] += 1
        a = row[0]
        b = r
      end
    end
  end

  # --- a Hash given a new literal in a loop the game plays ---

  # The second round of the loop reads the Hash the first round made, at a line above that literal.
  def test_a_hash_replaced_in_a_while_is_read_as_the_new_one_from_the_next_round
    agrees("while: h[:a] read above h = { a: 4 }", reads: %i[m], passes: 3) do
      m = n = 0
      game_loop do
        n += 1
        m = n
        h = { a: 1 }
        while m < 90
          m += h[:a]
          h = { a: 4 }
        end
      end
    end
  end

  def test_a_hash_replaced_on_two_sides_in_a_loop_is_read_as_each_round_left_it
    agrees("loop do: h read, then one of two Hashes", reads: %i[s], passes: 3) do
      s = n = 0
      game_loop do
        n += 1
        m = n % 2
        h = { a: 1 }
        loop do
          s += h[:a]
          if (m + n).even?
            h = { a: 4, b: 2 }
            s += h[:b]
          else
            h = { a: n }
          end
          m += 1
          break if m >= 5
        end
      end
    end
  end

  def test_a_hash_replaced_in_a_loop_is_read_through_a_lambda_and_a_test_for_nil
    agrees("until: nil, then a Hash read by a lambda", reads: %i[s t], passes: 3) do
      s = t = n = 0
      pick = lambda { |from| from[:a] }
      game_loop do
        n += 1
        m = n % 2
        h = nil
        g = { a: 1 }
        until m >= 6
          s += h[:a] if h
          t += pick.call(g)
          h = { a: m + 2 }
          g = { a: 3 }
          m += 1
        end
      end
    end
  end

  def test_a_hash_replaced_in_a_counted_walk_the_game_plays_is_read_as_the_new_one
    agrees("times of a game's number, and a loop inside it", reads: %i[s], passes: 3) do
      s = n = 0
      game_loop do
        n += 1
        h = { a: 1 }
        (n + 2).times do
          j = n % 2
          while j < 3
            s += h[:a]
            h = { a: j + 5 }
            j += 1
          end
        end
      end
    end
  end

  # Each call of a method has a Hash of its own, though the literal is on one line.
  def test_a_hash_replaced_in_a_method_called_from_two_places_is_each_calls_own
    agrees("a loop with h = { a: add }, in a method called twice", reads: %i[s t], passes: 3) do
      def self.total(m, add)
        h = { a: 1 }
        t = 0
        while m < 5
          t += h[:a]
          h = { a: add }
          m += 1
        end
        t
      end
      s = t = n = 0
      game_loop do
        n += 1
        s = total(n % 2, 4)
        t = total(n % 2, 7)
      end
    end
  end

  # The nil a name holds before its first line is not a value given on the way round the loop.
  def test_a_hash_first_given_in_the_loop_by_an_or_equals
    agrees("g ||= { a: 5 } read, then g = { a: m }", reads: %i[s], passes: 3) do
      s = n = 0
      game_loop do
        n += 1
        m = n % 2
        while m < 5
          g ||= { a: 5 }
          s += g[:a]
          g = { a: m }
          m += 1
        end
      end
    end
  end

  def test_a_hash_given_on_both_sides_of_a_test_is_given_at_the_read_below_them
    agrees("h on both sides of an if, then a Hash of words below", reads: %i[s], passes: 3) do
      s = n = 0
      game_loop do
        n += 1
        m = n % 2
        while m < 5
          h = if m.even?
                { a: "AB" }
              else
                { a: "C" }
              end
          s += h[:a].length
          h = { a: "XYZ" }
          m += 1
        end
      end
    end
  end

  def test_a_name_set_to_a_hash_on_both_sides_of_a_test_is_given_at_the_read_below_them
    agrees("h = in both arms of an if, then a Hash of words below", reads: %i[s], passes: 3) do
      s = n = 0
      game_loop do
        n += 1
        m = n % 2
        while m < 5
          if m.even?
            h = { a: "AB" }
          else
            h = { a: "C" }
          end
          s += h[:a].length
          h = { a: "XYZ" }
          m += 1
        end
      end
    end
  end

  def test_a_counter_in_a_hash_that_is_given_anew_below_counts
    agrees("h[:hits] += 1, then h = { hits: 100 } in the loop", reads: %i[s], passes: 3) do
      s = n = 0
      game_loop do
        n += 1
        m = n % 2
        h = { hits: 10 }
        while m < 5
          h[:hits] += 1
          s += h[:hits]
          h = { hits: 100 } if m == 2
          m += 1
        end
      end
    end
  end

  def test_a_write_to_one_of_two_hashes_of_a_line_reaches_the_one_held
    agrees("h[:a] = n and h[:a] += 1, h one of two Hashes", reads: %i[s t], passes: 4) do
      s = t = n = 0
      game_loop do
        n += 1
        h = { a: 1, b: 2 }
        g = h
        h = { a: 100, b: 3 } if n.even?
        h[:a] += 1
        h[:b] = n
        s = (h[:a] * 100) + h[:b]
        t = (g[:a] * 100) + g[:b]
      end
    end
  end

  # --- a second name for a Hash a loop makes again ---
  # Ruby makes a new Hash each round, and the second name keeps the old one. VBlank keeps one.

  def test_a_second_name_read_above_the_line_that_gives_it_is_refused
    refused("prev = cur, prev read above", "makes this Hash again each round") do
      s = n = 0
      game_loop do
        n += 1
        m = n
        prev = { a: 100 }
        while m < 8
          cur = { a: m }
          s += prev[:a]
          prev = cur
          m += 1
        end
      end
    end
  end

  def test_a_second_name_given_under_a_test_and_read_after_the_loop_is_refused
    refused("best = cur if, best read after", "so `best` keeps the old one") do
      s = n = 0
      game_loop do
        n += 1
        m = n % 2
        best = { a: 100 }
        while m < 5
          cur = { a: m + n }
          best = cur if m == 2
          m += 1
        end
        s += best[:a]
      end
    end
  end

  def test_an_instance_variable_given_a_hash_a_loop_makes_is_refused
    refused("@prev = cur", "so `@prev` keeps the old one") do
      s = n = 0
      game_loop do
        n += 1
        m = n
        @prev = { a: 100 }
        while m < 8
          cur = { a: m }
          s += @prev[:a]
          @prev = cur
          m += 1
        end
      end
    end
  end

  def test_a_second_name_given_above_the_literal_that_runs_again_is_refused
    refused("prev = cur, then cur = { a: m }", "so `prev` would read the new numbers") do
      s = n = 0
      game_loop do
        n += 1
        m = n
        cur = { a: 100 }
        while m < 8
          prev = cur
          cur = { a: m }
          s += prev[:a]
          m += 1
        end
      end
    end
  end

  def test_a_second_name_read_in_the_round_that_gives_it_is_the_new_one
    agrees("g = h, read below in the round", reads: %i[s t], passes: 3) do
      s = t = n = 0
      game_loop do
        n += 1
        m = n % 2
        last = { a: 100 }
        while m < 5
          h = { a: m + n }
          g = h
          s += g[:a]
          last = h
          m += 1
        end
        t += last[:a]
      end
    end
  end

  def test_a_second_name_of_a_blocks_own_ends_with_its_round
    agrees("g = h, both the block's own", reads: %i[s], passes: 3) do
      s = n = 0
      game_loop do
        n += 1
        (n + 2).times do |i|
          h = { a: i + n }
          g = h
          s += g[:a] if i.even?
        end
      end
    end
  end

  # A dup is a Hash of the line's own, made again only as the name is given it.
  def test_a_second_name_given_a_dup_keeps_the_old_hash
    agrees("prev = cur.dup over three rounds, best = cur.dup if", reads: %i[s t u], passes: 3) do
      s = t = u = n = 0
      game_loop do
        n += 1
        m = n % 2
        prev = { a: 100 }
        best = { a: 7 }
        while m < 5
          cur = { a: m + n }
          s += prev[:a]
          prev = cur.dup
          best = cur.dup if m == 2
          u += best[:a]
          m += 1
        end
        t += best[:a] + prev[:a]
      end
    end
  end

  # A `dup` copies one level: the Hash inside is the one the loop makes again.
  def test_a_dup_of_a_hash_that_holds_a_hash_a_loop_makes_is_refused
    refused("prev = cur.dup with a Hash inside", "so `prev` keeps the old one") do
      s = n = 0
      game_loop do
        n += 1
        prev = { p: { x: 100 } }
        m = 0
        while m < 4
          m += 1
          cur = { p: { x: m + n } }
          s += prev[:p][:x]
          prev = cur.dup
        end
      end
    end
  end

  # `h = g` first every round gives h anew before h is read, so the old Hash is read by nothing.
  def test_a_second_name_given_again_before_the_next_read_is_built
    agrees("h = g; h read; g = { a: m }", reads: %i[s t], passes: 3) do
      s = t = n = 0
      game_loop do
        n += 1
        m = n % 2
        g = { a: 100 }
        h = { a: 0 }
        while m < 5
          h = g
          s += h[:a]
          g = { a: m + n }
          m += 1
        end
        t += g[:a]
      end
    end
  end

  def test_a_second_name_in_rounds_written_out_is_refused
    refused("3.times, prev = cur", "so `prev` keeps the old one") do
      s = n = 0
      game_loop do
        n += 1
        cur = { a: n }
        3.times do |i|
          prev = cur
          cur = { a: n + i + 1 }
          s += prev[:a]
        end
      end
    end
  end

  def test_a_second_name_in_parentheses_is_refused
    refused("prev = (cur)", "so `prev` keeps the old one") do
      s = n = 0
      game_loop do
        n += 1
        m = n % 2
        prev = { a: 100 }
        while m < 8
          cur = { a: m }
          s += prev[:a]
          prev = (cur)
          m += 1
        end
      end
    end
  end

  def test_a_second_name_picked_by_a_ternary_is_refused
    refused("best = test ? cur : best", "so `best` keeps the old one") do
      s = n = 0
      game_loop do
        n += 1
        m = n % 2
        best = { a: 100 }
        while m < 5
          cur = { a: m + n }
          best = m == 2 ? cur : best
          m += 1
        end
        s += best[:a]
      end
    end
  end

  def test_a_second_name_picked_by_an_if_expression_is_refused
    refused("prev = if ... then cur else prev end", "so `prev` keeps the old one") do
      s = n = 0
      game_loop do
        n += 1
        m = n % 2
        prev = { a: 100 }
        while m < 5
          cur = { a: m + n }
          prev = if m == 2
                   cur
                 else
                   prev
                 end
          m += 1
        end
        s += prev[:a]
      end
    end
  end

  def test_a_second_name_given_with_another_name_is_refused
    refused("prev, cur = cur, { a: m }", "so `prev` keeps the old one") do
      s = n = 0
      game_loop do
        n += 1
        m = n % 2
        cur = { a: 100 }
        while m < 8
          prev, cur = cur, { a: m }
          s += prev[:a]
          m += 1
        end
      end
    end
  end

  # The values of `h, g = g, h` are read before either name is given.
  def test_a_second_name_swapped_with_a_hash_made_again_is_refused
    refused("g = {...}; h, g = g, h", "so `h` keeps the old one") do
      s = n = 0
      game_loop do
        n += 1
        m = n % 2
        h = { a: m + 1 }
        g = { a: n * 2 }
        while m < 4
          m += 1
          g = { a: n * 2 + m }
          h, g = g, h
          s += g[:a]
        end
      end
    end
  end

  # A method that answers its argument gives a second name too.
  def test_a_second_name_a_method_answers_reads_the_new_hash
    known_gap("prev = same(cur)", gap: "a second name a method answers", reads: %i[s], passes: 3) do
      def self.same(held) = held
      s = n = 0
      game_loop do
        n += 1
        m = n
        prev = { a: 100 }
        while m < 8
          cur = { a: m }
          s += prev[:a]
          prev = same(cur)
          m += 1
        end
      end
    end
  end

  def test_a_second_name_in_a_structs_field_reads_the_new_hash
    known_gap("box.last = cur, a Struct made in setup", gap: "a second name in a field of a Struct",
                                                      reads: %i[s], passes: 3) do
      box = Struct.new(:last).new(nil)
      s = n = 0
      game_loop do
        n += 1
        m = n
        box.last = { a: 100 }
        while m < 8
          cur = { a: m }
          s += box.last[:a]
          box.last = cur
          m += 1
        end
      end
    end
  end

  def test_a_second_name_in_a_struct_made_in_the_loop_reads_the_new_hash
    known_gap("Pair.new(cur, 0), made in the loop", gap: "a second name in a Struct made in play",
                                                    reads: %i[s], passes: 3) do
      pair = Struct.new(:last, :other)
      s = n = 0
      game_loop do
        n += 1
        m = n % 2
        held = pair.new({ a: 100 }, 0)
        while m < 8
          cur = { a: m + n }
          s += held.last[:a]
          held = pair.new(cur, 0)
          m += 1
        end
      end
    end
  end

  # No loop is written, so the pass is the round, and nothing watches it.
  def test_a_second_name_in_a_field_over_passes_reads_the_new_hash
    known_gap("box.last = cur in game_loop", gap: "a Hash kept in a field over passes", reads: %i[s], passes: 4) do
      box = Struct.new(:last).new({ a: 100 })
      s = n = 0
      game_loop do
        n += 1
        cur = { a: n }
        s += box.last[:a]
        box.last = cur
      end
    end
  end

  # --- a number a Hash is asked for ---

  def test_a_hash_asked_for_a_drawn_number_is_refused
    refused("hash[h], h drawn", /looked up in a Hash/) do
      h = rand(9..9)
      names = { 9 => 90 }
      seen = names[h]
      game_loop { seen += 0 }
    end
  end

  def test_a_hash_asked_for_a_counted_number_is_refused
    refused("hash[h], h counted", /looked up in a Hash/) do
      h = 0
      repeat(9) { h += 1 }
      names = { 9 => 90 }
      seen = names.fetch(h)
      game_loop { seen += 0 }
    end
  end

  # --- a number that is no local of the game block, written on the console ---

  def test_an_instance_variable_read_above_the_loop_after_a_repeat_counted_it_is_refused
    refused("@level read after a repeat", /`@level` .* above the loop/) do
      @level = 0
      repeat(3) { @level += 1 }
      x = @level
      game_loop { x += 0 }
    end
  end

  def test_an_instance_variable_set_above_the_loop_after_a_repeat_counted_it_is_refused
    refused("@level = after a repeat", /`@level` .* above the loop/) do
      @level = 0
      repeat(3) { @level += 1 }
      @level = 5
      seen = 0
      game_loop { seen = @level }
    end
  end

  def test_a_member_read_above_the_loop_after_a_routine_counted_it_is_refused
    refused("box.x read after a routine", /`box.x` .* above the loop/) do
      box = AnswerPlain.new(0, 0)
      func(:count) { box.x += 1 }
      repeat(3) { call :count }
      y = box.x + 1
      x = y
      game_loop { x += 0 }
    end
  end

  def test_a_block_local_read_above_the_loop_after_a_repeat_counted_it_is_refused
    refused("a block's local read after a repeat", /`n` .* above the loop/) do
      x = 0
      1.times do
        n = 0
        repeat(3) { n += 1 }
        x = n
      end
      game_loop { x += 0 }
    end
  end

  def test_an_instance_variable_a_repeat_counts_is_read_in_the_loop
    agrees("@level read in the loop", reads: %i[seen], passes: 2) do
      seen = 0
      @level = 0
      repeat(3) { @level += 1 }
      game_loop { seen = @level }
    end
  end

  # A field of an object of the game's: Ruby asks no one before it reads one, so it holds a stand-in
  # from the line that counts it (StaleFields).

  def test_an_initialize_that_counts_a_number_and_adds_to_it_is_refused_and_its_fix_plays
    refused_and_mended(AnswerAddsAfterCount, AnswerAddsAfterCountMended, "is used here")
  end

  def test_an_initialize_that_counts_a_number_and_works_another_out_from_it_is_refused_and_its_fix_plays
    refused_and_mended(AnswerCopiesAfterCount, AnswerCopiesAfterCountMended, "is used here")
  end

  def test_an_initialize_that_counts_a_number_and_sets_it_again_is_refused_and_its_fix_plays
    refused_and_mended(AnswerSetsAfterCount, AnswerSetsAfterCountMended, "is set again here")
  end

  def test_an_initialize_that_counts_a_number_and_tests_it_is_refused_and_its_fix_plays
    refused_and_mended(AnswerTestsAfterCount, AnswerTestsAfterCountMended, "is used here")
  end

  def test_an_initialize_that_counts_a_number_and_adds_to_it_after_a_routine_is_refused_and_its_fix_plays
    refused_in_words(AnswerAddsAfterCalls, AnswerAddsAfterCountMended, "is set again here")
  end

  def test_an_initialize_that_counts_a_number_and_works_another_out_after_a_routine_is_refused_and_its_fix_plays
    refused_in_words(AnswerCopiesAfterCalls, AnswerCopiesAfterCountMended, "is used here")
  end

  def test_an_initialize_that_counts_a_number_and_sets_it_again_after_a_routine_is_refused_and_its_fix_plays
    refused_in_words(AnswerSetsAfterCalls, AnswerSetsAfterCountMended, "is set again here")
  end

  def test_an_initialize_that_counts_a_number_and_tests_it_after_a_routine_is_refused_and_its_fix_plays
    refused_in_words(AnswerTestsAfterCalls, AnswerTestsAfterCountMended, "is used here")
  end

  # A game of +kind+ is refused for what its `initialize` has +done+ with `@x`, and one of +mended+,
  # the class as the refusal says to write it, answers as Ruby does.
  private def refused_and_mended(kind, mended, done)
    message = counted_refusal(kind, done)
    assert_equal class_text(mended.name), mended_by(message, class_text(kind.name)).sub(kind.name, mended.name)
    mended_agrees(mended)
  end

  # The same where the console's block needs the console, so the refusal gives no line to copy.
  private def refused_in_words(kind, mended, done)
    message = counted_refusal(kind, done)
    assert_match(/use `@x` only in the `game_loop`\. Or count it with Ruby's own `times`/, message)
    refute_match(/repeat\(1\)/, message)
    mended_agrees(mended)
  end

  private def counted_refusal(kind, done)
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program do
        row = kind.new(self)
        seen = 0
        game_loop { seen = row.x + (row.y * 1000) }
      end
    end
    assert_counted_refusal(error, kind, done)
    error.message
  end

  private def mended_agrees(mended)
    agrees("#{mended.name}, mended", reads: %i[seen], passes: 2) do
      row = mended.new(self)
      seen = 0
      game_loop { seen = row.x + (row.y * 1000) }
    end
  end

  def test_a_method_that_adds_to_a_number_it_had_counted_is_refused_and_its_fix_plays
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program do
        row = AnswerSpreads.new
        row.spread(self)
        seen = 0
        game_loop { seen = row.x }
      end
    end
    assert_counted_refusal(error, AnswerSpreads, "is used here")
    agrees("a method that counts and adds, mended", reads: %i[seen], passes: 2) do
      row = AnswerSpreadsMended.new
      row.spread(self)
      seen = 0
      game_loop { seen = row.x }
    end
  end

  def test_a_scene_that_adds_to_a_number_it_had_counted_is_refused_and_its_fix_plays
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program do
        field = scene AnswerCountingScene
        seen = 0
        game_loop do
          field.update
          seen = field.x
        end
      end
    end
    assert_counted_refusal(error, AnswerCountingScene, "is used here")
    agrees("a scene that counts and adds, mended", reads: %i[seen], passes: 2) do
      field = scene AnswerCountingSceneMended
      seen = 0
      game_loop do
        field.update
        seen = field.x
      end
    end
  end

  COUNTED_FIX = /`@x` is (?:used|set again|copied) here.*above the loop.*`5\.times` in place of `game\.repeat\(5\)`/m

  def test_a_line_of_the_game_block_that_works_out_a_counted_field_is_refused
    refused("x = row.x + 2", COUNTED_FIX) do
      row = AnswerCountedField.new(self)
      x = row.x + 2
      game_loop { x += 0 }
    end
    agrees("x = row.x + 2, mended", reads: %i[x], passes: 2) do
      row = AnswerCountedFieldByTimes.new(self)
      x = row.x + 2
      game_loop { x += 0 }
    end
  end

  def test_a_line_of_the_game_block_that_copies_a_counted_field_is_refused
    refused("x = row.x", COUNTED_FIX) do
      row = AnswerCountedField.new(self)
      x = row.x
      game_loop { x += 0 }
    end
    refused("row.y = row.x", COUNTED_FIX) do
      row = AnswerCountedField.new(self)
      row.y = row.x
      seen = 0
      game_loop { seen = row.y }
    end
    refused("xs = [row.x]", COUNTED_FIX) do
      row = AnswerCountedField.new(self)
      xs = [row.x]
      seen = 0
      game_loop { seen = xs[0] }
    end
    agrees("a counted field copied, mended", reads: %i[x seen], passes: 2) do
      row = AnswerCountedFieldByTimes.new(self)
      x = row.x
      row.y = row.x
      xs = [row.x]
      seen = 0
      game_loop { seen = row.y + xs[0] + x }
    end
  end

  def test_a_line_of_the_game_block_that_sets_a_counted_field_is_refused
    refused("row.x = 20", COUNTED_FIX) do
      row = AnswerCountedField.new(self)
      row.x = 20
      seen = 0
      game_loop { seen = row.x }
    end
    refused("row.put, a method that sets it", COUNTED_FIX) do
      row = AnswerCountedField.new(self)
      row.put
      seen = 0
      game_loop { seen = row.x }
    end
    agrees("a counted field set again, mended", reads: %i[seen], passes: 2) do
      row = AnswerCountedFieldByTimes.new(self)
      row.put
      seen = 0
      game_loop { seen = row.x }
    end
  end

  # Ruby answers these from the object, with no operator a handle could stand in for.
  def test_a_question_ruby_answers_by_itself_of_a_counted_field_is_refused
    refused("text made with it", COUNTED_FIX) do
      row = AnswerCountedField.new(self)
      width = row.label.length
      seen = 0
      game_loop { seen = width + row.x }
    end
    refused("[41].include?(row.x)", COUNTED_FIX) do
      row = AnswerCountedField.new(self)
      found = [41].include?(row.x) ? 1 : 0
      seen = 0
      game_loop { seen = found + row.x }
    end
    refused("case row.x", COUNTED_FIX) do
      row = AnswerCountedField.new(self)
      found = case row.x
              when 41 then 1
              else 0
              end
      seen = 0
      game_loop { seen = found + row.x }
    end
    refused("drawn above the loop", COUNTED_FIX) do
      screen :bitmap
      row = AnswerCountedField.new(self)
      draw_rect_at row.x, 20, 4, 4, :red
      seen = 0
      game_loop { seen = row.x }
    end
  end

  def test_a_number_added_to_one_the_object_had_gets_no_line_to_copy
    refused_in_words(AnswerAddsOwnAfterCalls, AnswerAddsOwnAfterCallsMended, "is used here")
  end

  def test_a_name_of_the_game_block_given_a_counted_field_gets_no_line_to_copy
    refused("x = row.x + 2 after a routine", /is used here.*use `@x` only in the `game_loop`/m) do
      row = AnswerCountedByRoutine.new(self)
      x = row.x + 2
      game_loop { x += 0 }
    end
  end

  def test_a_local_the_console_counts_and_then_given_a_counted_field_is_refused_by_name
    refused("n = row.x", /`@x` is copied here.*The console runs .* later/m) do
      row = AnswerCountedField.new(self)
      n = 2
      repeat(3) { n += 1 }
      n = row.x
      game_loop { n += 0 }
    end
  end

  def test_a_counted_field_asked_what_kind_it_is_answers_as_ruby_does
    agrees("is_a?, class, respond_to? and frozen?", reads: %i[seen], passes: 2) do
      row = AnswerCountedField.new(self)
      a = row.x.is_a?(Integer) ? 1 : 0
      b = row.x.kind_of?(Numeric) ? 1 : 0
      c = row.x.instance_of?(Integer) ? 1 : 0
      d = row.x.class == Integer ? 1 : 0
      e = row.x.frozen? ? 1 : 0
      f = row.x.respond_to?(:each) ? 1 : 0
      seen = 0
      game_loop { seen = row.x + (100 * (a + (2 * b) + (4 * c) + (8 * d) + (16 * e) + (32 * f))) }
    end
  end

  def test_a_counted_field_that_ruby_tests_the_class_of_is_answered_as_before
    agrees("case, ===, in and grep of a field", reads: %i[seen], passes: 2) do
      row = AnswerCountedField.new(self)
      a = case row.x
          when Integer then 1
          else 2
          end
      b = Integer === row.x ? 1 : 2
      c = (row.x in Integer) ? 1 : 2
      d = [row.x].grep(Integer).size
      seen = 0
      game_loop { seen = row.x + (100 * (a + (3 * b) + (9 * c) + (27 * d))) }
    end
    agrees("a class that tests its own field, and a copy of it", reads: %i[seen], passes: 2) do
      row = AnswerTestsItsKind.new(self)
      seen = 0
      game_loop { seen = row.x + (100 * row.y) }
    end
  end

  def test_a_counted_field_asked_which_object_it_is_is_refused
    refused("equal?", COUNTED_FIX) do
      row = AnswerCountedField.new(self)
      found = row.x.equal?(41) ? 1 : 0
      seen = 0
      game_loop { seen = found + row.x }
    end
  end

  def test_a_rescue_around_a_counted_field_does_not_take_the_refusal
    refused("row.x + 2 inside a rescue", COUNTED_FIX) do
      row = AnswerCountedField.new(self)
      found = begin
        row.x + 2
      rescue StandardError
        0
      end
      seen = 0
      game_loop { seen = found + row.x }
    end
  end

  def test_a_build_inside_a_rescue_still_refuses_a_counted_field_set_again
    raise "an error the caller handles"
  rescue RuntimeError
    refused("row.x = 20 inside a rescue", COUNTED_FIX) do
      row = AnswerCountedField.new(self)
      row.x = 20
    end
  end

  def test_an_object_saved_with_marshal_after_the_console_counts_its_field_is_refused
    refused("Marshal.dump after a repeat", COUNTED_FIX) do
      row = AnswerCountedField.new(self)
      Marshal.dump(row)
      seen = 0
      game_loop { seen = row.x }
    end
  end

  def test_an_object_frozen_after_the_console_counts_its_field_is_refused
    refused("freeze after a repeat", /The object of `@x` is frozen here.*`5\.times` in place of `game\.repeat\(5\)`/m) do
      row = AnswerFrozenAfterCount.new(self)
      seen = 0
      game_loop { seen = row.x }
    end
  end

  def test_an_object_frozen_after_waits_count_its_field_is_told_to_drop_the_freeze
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program do
        row = AnswerFrozenAfterWaits.new(self)
        seen = 0
        game_loop { seen = row.x }
      end
    end
    file, line = Object.const_source_location("AnswerFrozenAfterWaits")
    frozen = line + File.readlines(file).drop(line - 1).index { |each| each.strip == "freeze" }
    assert_match(/\A#{File.basename(file)}:#{frozen}: The object of `@x` is frozen here.*take out the `freeze` on line #{frozen}\./m, error.message)
    agrees("the freeze taken out", reads: %i[seen], passes: 2) do
      row = AnswerFrozenAfterWaitsMended.new(self)
      seen = 0
      game_loop { seen = row.x }
    end
  end

  def test_a_refusal_of_a_freeze_names_the_line_that_froze_the_object_and_no_other_freeze
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program do
        row = AnswerFreezesItsNamesToo.new(self)
        seen = 0
        game_loop { seen = row.x }
      end
    end
    file, = Object.const_source_location("AnswerFreezesItsNamesToo")
    assert_equal "freeze", File.readlines(file)[freeze_refusal_lines(error.message, "@x").last - 1].strip

    line = __LINE__ + 7
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program do
        other = AnswerFrozenAfterWaitsMended.new(self)
        row = AnswerFrozenAfterWaitsMended.new(self)
        plain = AnswerPlain.new(1, 2)
        plain.freeze
        row.freeze
        seen = 0
        game_loop { seen = row.x + other.x + plain.x }
      end
    end
    assert_equal line, freeze_refusal_lines(error.message, "@x").last
  end

  def test_an_object_frozen_after_calls_of_a_routine_count_its_field_is_refused_and_its_fix_plays
    refused_for_its_freeze(AnswerFrozenAfterCalls, AnswerFrozenAfterCallsMended, "@x += 8")
    refused_for_its_freeze(AnswerFrozenAfterOneCall, AnswerFrozenAfterOneCallMended, "@x += 8")
    refused_for_its_freeze(AnswerFrozenAfterTestedCount, AnswerFrozenAfterTestedCountMended, "@x += 8")
  end

  def test_an_object_frozen_after_a_routine_sets_its_field_is_refused_and_its_fix_plays
    refused_for_its_freeze(AnswerFrozenAfterRoutineSets, AnswerFrozenAfterRoutineSetsMended, "@x = 9")
  end

  # A game of +kind+ is refused: the message names the `freeze` and the line that holds +counts+.
  # One of +mended+, the class with that `freeze` taken out, answers as Ruby does.
  private def refused_for_its_freeze(kind, mended, counts)
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program do
        row = kind.new(self)
        seen = 0
        game_loop { seen = row.x }
      end
    end
    frozen, counted, taken_out = freeze_refusal_lines(error.message, "@x")
    file, start = Object.const_source_location(kind.name)
    lines = File.readlines(file)
    assert_equal ["freeze", frozen], [lines[frozen - 1].strip, taken_out]
    assert_includes lines[counted - 1], counts
    left = class_text(kind.name).lines.tap { |text| text.delete_at(taken_out - start) }.join
    assert_equal class_text(mended.name), left.sub(kind.name, mended.name)
    agrees("#{mended.name}, the freeze taken out", reads: %i[seen], passes: 2) do
      row = mended.new(self)
      seen = 0
      game_loop { seen = row.x }
    end
  end

  # The line of the `freeze`, the line the console runs later, and the line to take the `freeze`
  # out of, as the refusal +message+ of the object of +field+ gives them.
  private def freeze_refusal_lines(message, field)
    found = message.match(/:(\d+): The object of `#{field}` is frozen here.*The console runs .*:(\d+) later.*take out the `freeze` on line (\d+)\./m)
    assert found, message
    found.captures.map(&:to_i)
  end

  def test_an_object_the_game_block_freezes_after_a_routine_counts_its_field_is_refused_and_its_fix_plays
    line = __LINE__ + 5
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program do
        row = AnswerFrozenAfterCallsMended.new(self)
        seen = 0
        row.freeze
        game_loop { seen = row.x }
      end
    end
    frozen, _, taken_out = freeze_refusal_lines(error.message, "@x")
    assert_equal [line, line], [frozen, taken_out]
    agrees("row.freeze taken out", reads: %i[seen], passes: 2) do
      row = AnswerFrozenAfterCallsMended.new(self)
      seen = 0
      game_loop { seen = row.x }
    end
  end

  def test_a_scene_frozen_after_its_routine_counts_its_field_is_refused_and_its_fix_plays
    line = __LINE__ + 6
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program do
        play = scene AnswerSceneWithCount
        seen = 0
        call :bump
        play.freeze
        game_loop do
          play.update
          seen = play.x
        end
      end
    end
    frozen, _, taken_out = freeze_refusal_lines(error.message, "@x")
    assert_equal [line, line], [frozen, taken_out]
    agrees("play.freeze taken out", reads: %i[seen], passes: 2) do
      play = scene AnswerSceneWithCount
      seen = 0
      call :bump
      game_loop do
        play.update
        seen = play.x
      end
    end
  end

  def test_an_object_frozen_after_a_routine_of_the_game_block_sets_it_is_refused
    refused("row.x += 1 in a routine, then row.freeze", /The object of `@x` is frozen here.*take out the `freeze`/m) do
      row = AnswerFrozenAfterCallsMended.new(self)
      func(:more) { row.x += 1 }
      call :more
      row.freeze
      game_loop { row.x }
    end
    refused("a Struct counted in a routine, then frozen", /The object of `pt\.x` is frozen here.*take out the `freeze`/m) do
      pt = AnswerPlain.new(1, 2)
      func(:more) { pt.x += 1 }
      call :more
      pt.freeze
      seen = 0
      game_loop { seen = pt.x }
    end
    refused("a flag set in a routine, then frozen", /The object of `@lit` is frozen here.*the old value of `@lit`.*take out the `freeze`/m) do
      row = AnswerFrozenAfterLit.new(self)
      seen = 0
      game_loop { seen = row.lit ? 1 : 0 }
    end
  end

  # Ruby raises at the call, and the game stops there in the same words.
  def test_an_object_frozen_before_the_call_of_the_routine_that_counts_it_stops_the_game
    stops("freeze, then a call", /can't modify frozen AnswerFrozenBeforeCall: .*FrozenError/) do
      row = AnswerFrozenBeforeCall.new(self)
      seen = 0
      game_loop { seen = row.x }
    end
  end

  # A write that never runs on the console could only run in setup, which the console does not
  # have at that line: refused, as the game would else stop at power-on.
  def test_a_struct_frozen_after_a_call_of_a_routine_that_writes_it_is_refused
    said = /The object of `pt\.x` is frozen here.*take out the `freeze`/m
    refused("a write, then a freeze", said) do
      pt = AnswerPlain.new(1, 2)
      func(:bump) { pt.x += 8 }
      call :bump
      pt.freeze
      game_loop { pt.x }
    end
    refused("a write after a wait", said) do
      pt = AnswerPlain.new(1, 2)
      func(:bump) do
        wait_vblank
        pt.x += 8
      end
      call :bump
      pt.freeze
      game_loop { pt.x }
    end
    refused("a write in a routine that a routine calls, in a repeat", said) do
      pt = AnswerPlain.new(1, 2)
      func(:bump) { pt.x += 8 }
      func(:outer) { call :bump }
      repeat(5) { call :outer }
      pt.freeze
      game_loop { pt.x }
    end
    refused("a write under a test that never holds", said) do
      pt = AnswerPlain.new(1, 2)
      on = 0
      func(:tested) { pt.x += 8 if on == 5 }
      call :tested
      pt.freeze
      game_loop do
        on = (on + 1) % 4
        pt.x
      end
    end
  end

  def test_a_game_that_writes_a_frozen_object_only_outside_setup_calls_is_built
    agrees("a routine that setup never calls", reads: %i[seen], passes: 3) do
      pt = AnswerPlain.new(1, 2)
      on = 0
      func(:tested) { pt.x += 8 if on == 5 }
      pt.freeze
      seen = 0
      game_loop do
        on = (on + 1) % 4
        call :tested
        seen = pt.x
      end
    end
  end

  def test_an_array_or_a_hash_frozen_after_a_routine_changes_it_is_refused_and_its_fix_plays
    numbers = /The Array `list` is frozen here.*old items of `list`.*take out the `freeze` on line \d+\. .*frozen Array/m
    refused("an item of an Array added to", numbers) do
      list = [1, 2]
      func(:bump) { list[0] += 8 }
      call :bump
      list.freeze
      game_loop { list[0] }
    end
    refused("an item pushed", /The Array `rows` is frozen here.*frozen Array/m) do
      rows = [AnswerPlain.new(1, 2)]
      func(:bump) { rows << rows[0] }
      call :bump
      rows.freeze
      game_loop { rows[0].x }
    end
    refused("an object of an Array replaced", /The Array `rows` is frozen here.*frozen Array/m) do
      rows = [AnswerPlain.new(1, 2), AnswerPlain.new(3, 4)]
      func(:bump) { rows[1] = rows[0] }
      call :bump
      rows.freeze
      game_loop { rows[0].x }
    end
    refused("an item of a Hash added to", /The Hash `h` is frozen here.*old items of `h`.*frozen Hash/m) do
      h = { x: 1 }
      func(:bump) { h[:x] += 8 }
      call :bump
      h.freeze
      game_loop { h[:x] }
    end
    agrees("the freeze of the Array taken out", reads: %i[seen], passes: 2) do
      list = [1, 2]
      func(:bump) { list[0] += 8 }
      call :bump
      seen = 0
      game_loop { seen = list[0] }
    end
  end

  def test_an_array_frozen_before_the_call_of_the_routine_that_changes_it_stops_the_game
    stops("freeze, then a call", /can't modify frozen Array: .*FrozenError/) do
      list = [1, 2]
      func(:bump) { list[0] += 8 }
      list.freeze
      call :bump
      seen = 0
      game_loop { seen = list[0] }
    end
  end

  def test_a_refusal_of_a_freeze_passes_over_a_method_that_nothing_calls
    line = __LINE__ + 4
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program do
        row = AnswerWithLockNeverCalled.new(self)
        row.freeze
        game_loop { row.x }
      end
    end
    assert_equal line, freeze_refusal_lines(error.message, "@x").last
  end

  def test_a_refusal_of_a_freeze_lists_each_line_that_can_have_frozen_the_object
    first = __LINE__ + 5
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program do
        names = %w[a b].map(&:dup)
        row = AnswerFrozenAfterCallsMended.new(self)
        names[0].freeze
        rows = [row]
        rows[0].freeze
        game_loop { row.x }
      end
    end
    assert_match(/It is frozen on one of these lines: #{first} and #{first + 2}\./, error.message)
    assert_match(/take out the `freeze` that freezes it\./, error.message)
  end

  def test_a_refusal_of_a_freeze_by_each_says_that_the_line_can_be_the_one
    line = __LINE__ + 5
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program do
        row = AnswerFrozenAfterCallsMended.new(self)
        rows = [row]
        rows.each(&:freeze)
        game_loop { row.x }
      end
    end
    assert_match(/:#{line}: The object of `@x` is frozen in setup.*This line can be the one/, error.message)
    refute_match(/is frozen here/, error.message)
  end

  def test_a_refusal_of_a_freeze_that_no_line_shows_names_no_line
    refused("make_shareable", /\AThe object of `@x` is frozen in setup, after.*take out the `freeze` that freezes it\./m) do
      row = AnswerFrozenAfterCallsMended.new(self)
      Ractor.make_shareable(row)
      game_loop { row.x }
    end
  end

  def test_a_hash_item_that_the_console_changes_above_the_loop_answers_as_ruby_does
    agrees("repeat of += 8, = 9 and a whole-number key, and a func", reads: %i[a b c d], passes: 3) do
      h = { x: 1 }
      set = { x: 1 }
      at = { 3 => 1 }
      called = { x: 1 }
      repeat(5) do
        h[:x] += 8
        at[3] += 8
      end
      repeat(2) { set[:x] = 9 }
      func(:bump) { called[:x] += 8 }
      call :bump
      a = 0
      b = 0
      c = 0
      d = 0
      game_loop do
        a = h[:x]
        b = at[3]
        c = set[:x]
        d = called[:x]
      end
    end
  end

  def test_a_use_of_a_hash_item_that_the_console_changes_above_the_loop_is_refused
    refused("a sum of its values", /`h\[:x\]` is used here/) do
      h = { x: 1 }
      repeat(5) { h[:x] += 8 }
      total = h.values.sum
      game_loop { total }
    end
    refused("added to on a later line", /`h\[:x\]` used above the loop/) do
      h = { x: 1 }
      repeat(5) { h[:x] += 8 }
      h[:x] += 1
      game_loop { h[:x] }
    end
    refused("frozen after a repeat", /The Hash of `h\[:x\]` is frozen here.*`5\.times` in place of `repeat\(5\)`/m) do
      h = { x: 1 }
      repeat(5) { h[:x] += 8 }
      h.freeze
      game_loop { h[:x] }
    end
  end

  def test_a_counted_field_that_only_the_game_reads_is_built
    agrees("a field counted once, twice, and in each of an Array", reads: %i[seen], passes: 2) do
      row = AnswerCountedField.new(self)
      twice = AnswerCountedTwice.new(self)
      rows = Array.new(3) { AnswerCountedField.new(self) }
      seen = 0
      game_loop { seen = row.x + (twice.x * 100) + (rows[2].x * 10_000) }
    end
  end

  def test_a_field_the_console_gives_a_known_number_is_used_above_the_loop
    agrees("repeat(5) { @x = 3 }, then @y = @x + 2", reads: %i[seen], passes: 2) do
      row = AnswerGivenKnown.new(self)
      seen = 0
      game_loop { seen = row.y + (row.x * 10) }
    end
  end

  def test_a_flag_the_console_sets_is_tested_above_the_loop
    agrees("repeat(1) { @lit = true }, then @lit ? 5 : 9", reads: %i[seen], passes: 2) do
      row = AnswerLitByConsole.new(self)
      seen = 0
      game_loop { seen = row.x }
    end
  end

  # +error+ names the line of +kind+ that used `@x` and the one that counts it.
  private def assert_counted_refusal(error, kind, done)
    file, = Object.const_source_location(kind.name)
    lines = File.readlines(file)
    name = Regexp.escape(File.basename(file))
    found = error.message.match(/\A#{name}:(\d+): `@x` #{done}.*above the loop.*^The console runs #{name}:(\d+) later/m)

    assert found, error.message
    used, counted = found.captures.map(&:to_i)
    assert_operator used, :>, counted
    assert_includes lines[used - 1], "@x"
    assert_includes lines[counted - 1], "repeat(5)"
  end

  private def class_text(name)
    file, line = Object.const_source_location(name)
    File.readlines(file).drop(line - 1).then { |lines| lines.first(lines.index("end\n") + 1).join }
  end

  # +text+ with the fix at the end of +message+ made in it, as an author would.
  private def mended_by(message, text)
    swapped = message.match(/write `([^`]*)` in place of `([^`]*)`/)
    assert swapped, message
    text.sub(swapped[2], swapped[1])
  end

  # --- a number the build knows, written on the console ---
  #
  # A line that leaves a place with one number, a Symbol, true or false leaves Ruby's local with it
  # too, so later lines test it, count with it and make text with it as plain Ruby does.

  def test_a_routine_that_sets_the_numbers_again_leaves_them_plain
    agrees("new_game, then times, an Array and a lookup", reads: %i[x lives rows seen], passes: 3) do
      x = 4
      lives = 3
      rows = 3
      func(:new_game) do
        lives = 3
        x = 4
        rows = 3
      end
      call :new_game
      cells = 0
      lives.times { cells += 1 }
      bricks = Array.new(rows * 10, 1)
      colors = [10, 20, 30]
      label = colors[rows % 3]
      seen = 0
      game_loop do
        x += 1
        seen = cells * 1000 + bricks.sum * 10 + label + lives
        lives -= 0 if pressed(:a)
        rows += 0 if pressed(:b)
      end
    end
  end

  def test_a_flag_and_a_symbol_a_routine_sets_are_tested_above_the_loop
    agrees("hard ? 8 : 3 and case mode after a reset", reads: %i[enemies start other seen], passes: 3) do
      hard = false
      mode = :title
      score = 0
      func(:reset) do
        hard = false
        mode = :title
        score = 0
      end
      call :reset
      enemies = hard ? 8 : 3
      start = case mode
              when :title then 10
              when :play then 20
              else 30
              end
      other = 0
      other = 1 if mode == :title
      seen = 0
      game_loop do
        seen = enemies + start + other + score
        score += 1
        hard = true if pressed(:a)
        mode = :play if pressed(:b)
      end
    end
  end

  def test_a_number_a_routine_sets_is_looked_up_above_the_loop
    agrees("level in a case, a range, a Hash and include?", reads: %i[music speed boss first seen], passes: 2) do
      level = 1
      func(:new_game) { level = 1 }
      call :new_game
      music = case level
              when 1 then 10
              when 2..5 then 20
              else 30
              end
      speeds = { 1 => 2, 2 => 4 }
      speed = speeds.key?(level) ? speeds[level] : 9
      boss = [5, 10].include?(level) ? 1 : 0
      first = 1 == level ? 1 : 0
      seen = 0
      game_loop do
        seen = music + speed + boss + first
        level += 1 if pressed(:a)
      end
    end
  end

  def test_a_symbol_a_routine_sets_is_copied_and_compared
    agrees("now = mode, then now == :play", reads: %i[seen start], passes: 2) do
      mode = :title
      func(:begin_play) { mode = :play }
      call :begin_play
      now = mode
      start = 0
      start = 1 if mode == :play
      seen = 0
      game_loop { seen = now == :play ? 1 : 2 }
    end
  end

  def test_numbers_flags_and_nil_a_routine_sets_are_copied
    agrees("left = lives, lit = on", reads: %i[seen other target], passes: 2) do
      lives = nil
      func(:start) { lives = 3 }
      call :start
      left = lives
      on = false
      func(:power) { on = true }
      call :power
      lit = on
      target = nil
      func(:aim) { target = 7 }
      call :aim
      seen = 0
      other = 0
      game_loop do
        seen = left
        other = lit ? 1 : 2
        lives -= 1
        on = false
      end
    end
  end

  def test_a_routine_a_routine_always_calls_sets_a_number
    agrees("new_game calls reset", reads: %i[seen], passes: 2) do
      lives = 1
      func(:reset) { lives = 5 }
      func(:new_game) { call :reset }
      call :new_game
      seen = lives * 10
      game_loop { lives += 0 if pressed(:a) }
    end
  end

  def test_a_number_both_sides_of_a_test_set_is_known
    agrees("if in a routine, the same number on both sides", reads: %i[seen], passes: 2) do
      lives = 1
      hard = 0
      repeat(1) { hard += 1 }
      func(:new_game) do
        if hard > 0
          lives = 5
        else
          lives = 5
        end
      end
      call :new_game
      seen = lives * 10
      game_loop { lives += 0 if pressed(:a) }
    end
  end

  def test_a_number_a_repeat_sets_is_left_plain
    agrees("repeat(3) { lives = 3 }", reads: %i[seen], passes: 2) do
      lives = 1
      repeat(3) { lives = 3 }
      cells = Array.new(lives, 2)
      seen = 0
      game_loop do
        seen = cells.size * 10 + lives
        lives += 0 if pressed(:a)
      end
    end
  end

  def test_a_number_one_side_of_a_test_sets_is_read_from_the_console
    agrees("set under a played test", reads: %i[seen], passes: 2) do
      lives = 1
      hard = 0
      repeat(1) { hard += 1 }
      func(:new_game) { lives = 5 if hard > 0 }
      call :new_game
      got = lives * 10
      seen = 0
      game_loop do
        seen = got + lives
        lives += 0 if pressed(:a)
      end
    end
  end

  def test_a_line_above_the_loop_sets_a_number_the_console_counted
    agrees("i = 0 again after a repeat counted it", reads: %i[i total seen], passes: 2) do
      i = 0
      total = 0
      repeat(8) { i += 1 }
      i = 0
      while i < 4
        total += i
        i += 1
      end
      seen = 0
      game_loop { seen = total * 10 + i }
    end
  end

  def test_an_array_is_made_of_a_number_a_routine_sets
    agrees("Array.new(3) { n * lives }", reads: %i[seen], passes: 2) do
      mode = :title
      start = 0
      lives = 3
      func(:new_game) do
        mode = :title
        lives = 3
      end
      call :new_game
      start = 10 if mode == :title
      hearts = Array.new(3) { |n| n * lives }
      seen = 0
      game_loop do
        seen = start + hearts[1]
        mode = :play if pressed(:a)
      end
    end
  end

  def test_text_is_made_of_a_number_a_routine_sets
    agrees('text of lives after a reset', reads: %i[text_size seen], passes: 2) do
      lives = 3
      score = 0
      func(:new_game) do
        lives = 3
        score = 0
      end
      call :new_game
      text = "LIVES #{lives}"
      text_size = text.size
      seen = 0
      game_loop do
        score += lives
        lives -= 1 if pressed(:a)
        seen = score
      end
    end
  end

  def test_a_fraction_rolled_above_the_loop_takes_a_whole_number
    agrees("roll on a fraction", reads: %i[seen full slower], passes: 3) do
      shield = 1.5
      roll :shield, 4..4
      bar = shield / 2
      same = shield
      speed = 0.5
      repeat(3) { speed += 0.5 }
      slow = speed / 4
      seen = 0
      full = 0
      slower = 0
      game_loop do
        seen = (bar * 10).to_i
        full = (same * 10).to_i
        slower = (slow * 10).to_i
        shield += 1
        speed += 1
      end
    end
  end

  def test_a_symbol_and_nil_rolled_above_the_loop_take_a_whole_number
    agrees("roll on a Symbol and on nil", reads: %i[seen modes spares], passes: 3) do
      shield = 1.5
      roll :shield, 4..4
      mode = :title
      roll :mode, 7..7
      spare = nil
      roll :spare, 8..8
      seen = 0
      modes = 0
      spares = 0
      game_loop do
        seen = (shield * 10).to_i
        modes = mode == :title ? 1 : 2
        spares = spare
        shield += 1
        spare += 1 if pressed(:a)
      end
    end
  end

  def test_an_instance_variable_given_a_counted_number_keeps_it
    agrees("@level = level, then level += 1", reads: %i[seen other third], passes: 3) do
      level = 0
      repeat(3) { level += 1 }
      @level = level
      total = 0
      1.times { repeat(3) { total += 1 } }
      h = 0
      repeat(9) { h += 1 }
      seen = 0
      other = 0
      third = 0
      game_loop do
        seen = @level
        other = total
        third = case h
                when 9 then 90
                else 1
                end
        level += 1
      end
    end
  end

  # A number a scene's or an object's initialize counts is not read back.
  def test_a_number_an_initialize_counts_is_read_after_it
    known_gap("@x counted in initialize", gap: "a number an initialize counts", reads: %i[seen]) do
      star = AnswerStartStar.new(self)
      seen = 0
      game_loop { seen = star.seen }
    end
  end

  # A floored `/` takes the remainder away before it divides, and that subtraction wraps for a
  # number within one divisor of the end of the range.
  def test_a_number_at_the_end_of_the_range_is_divided
    known_gap("(-2147483648 + s) / 3", gap: "the limit .claude/dsl/variables.md states", reads: %i[m], passes: 1) do
      m = s = 0
      game_loop do
        s += 1
        m = (-2_147_483_648 + s) / 3
      end
    end
  end

  # --- a number the build cannot know, asked a question Ruby has no hook for ---

  def test_a_case_on_a_counted_number_above_the_loop_is_refused
    refused("case level after a repeat", /A `case` on .* writes `level` on the console/m) do
      level = 0
      repeat(3) { level += 1 }
      music = case level
              when 3 then 10
              else 30
              end
      seen = 0
      game_loop { seen = music + level }
    end
  end

  def test_a_when_that_holds_a_counted_number_is_refused
    refused("when level after a repeat", /A `case` on .* writes `level` on the console/m) do
      level = 0
      repeat(3) { level += 1 }
      music = case 3
              when level then 10
              else 30
              end
      seen = 0
      game_loop { seen = music + level }
    end
  end

  def test_a_symbol_compared_with_a_value_above_the_loop_is_refused
    refused(":play == mode, mode set in a counted loop", /A comparison of a Symbol .* writes `mode`/m) do
      mode = :title
      beat = 0
      repeat(3) do
        beat += 1
        mode = :play if beat > 1
      end
      now = :play == mode
      seen = 0
      game_loop { seen = now ? 1 : 2 }
    end
  end

  def test_a_search_for_a_counted_number_above_the_loop_is_refused
    refused("[3].include?(level)", /A search for .* writes `level`/m) do
      level = 0
      repeat(3) { level += 1 }
      boss = [:a, level].include?(level)
      seen = 0
      game_loop { seen = level + (boss ? 1 : 0) }
    end
  end

  def test_text_made_with_a_counted_number_above_the_loop_is_refused
    refused('text of level after a repeat', /Text made with .* writes `level`/m) do
      level = 0
      repeat(3) { level += 1 }
      text = "LEVEL #{level}"
      seen = 0
      game_loop { seen = text.size + level }
    end
  end

  def test_text_made_with_a_drawn_number_above_the_loop_is_refused
    refused('text of lives drawn', /Text made with a value the game works out/) do
      lives = rand(3..3)
      text = "LIVES #{lives}"
      seen = 0
      game_loop { seen = text.size + lives }
    end
  end

  def test_a_bare_flag_tested_above_the_loop_names_the_line_that_writes_it
    refused("if on after a repeat", /writes `on` on the console/) do
      on = false
      count = 0
      repeat(3) do
        count += 1
        on = true if count > 1
      end
      seen = 0
      if on
        seen = 1
      end
      game_loop { seen += 0 if pressed(:a) || on }
    end
  end

  def test_a_draw_after_a_routines_write_reaches_the_variable
    agrees("lives = rand after new_game, and lives = a drawn bonus", reads: %i[seen], passes: 3) do
      lives = 1
      foe = 0
      func(:new_game) do
        lives = 3
        foe = 0
      end
      call :new_game
      lives = rand(5..5)
      bonus = rand(4..4)
      foe = bonus
      seen = 0
      game_loop do
        seen = lives * 100 + foe * 10 + bonus
        lives -= 1
        bonus += 5
      end
    end
  end

  def test_a_number_a_routine_works_out_from_known_numbers_is_plain
    agrees("hard ? 1 : 3, level = first + 1, best = score if score > best", reads: %i[seen], passes: 3) do
      hard = false
      first = 2
      level = 0
      lives = 0
      score = 0
      best = 0
      func(:new_game) do
        lives = hard ? 1 : 3
        level = first + 1
        best = score if score > best
        score = 0
      end
      call :new_game
      medal = case best
              when 0 then 1
              else 2
              end
      cells = Array.new(level, 4)
      label = "LIVES #{lives}"
      seen = 0
      game_loop do
        seen = medal * 1000 + cells.size * 100 + label.size + best + score
        hard = true if pressed(:b)
        first += 1 if pressed(:a)
        level += 0 if pressed(:a)
        lives -= 1
        score += 5
      end
    end
  end

  def test_a_blocks_own_name_is_not_the_counted_name_outside_it
    agrees("map { |turn| } after a counted turn", reads: %i[seen], passes: 2) do
      turn = 0
      repeat(2) { turn += 1 }
      names = [1, 2].map { |turn| "P#{turn}" }
      seen = 0
      game_loop { seen = names.size * 10 + turn }
    end
  end

  def test_nil_a_routine_sets_is_nil_above_the_loop
    agrees("target = nil in a routine", reads: %i[seen], passes: 2) do
      target = 3
      func(:reset) { target = nil }
      call :reset
      got = target.nil? ? 1 : 2
      seen = 0
      game_loop do
        seen = got
        target = 4 if pressed(:a)
      end
    end
  end

  def test_a_plain_number_given_after_a_routines_write_goes_to_the_variable
    agrees("lives = 2 after new_game, then a repeat adds", reads: %i[seen lives], passes: 2) do
      lives = 1
      func(:new_game) { lives = 3 }
      call :new_game
      lives = 2
      repeat(3) { lives += 1 }
      got = lives
      seen = 0
      game_loop do
        seen = got
        lives += 1
      end
    end
  end

  def test_a_loop_of_no_turns_in_a_routine_writes_nothing
    agrees("repeat(0) { lives = 9 }", reads: %i[seen], passes: 2) do
      lives = 1
      func(:none) { repeat(0) { lives = 9 } }
      call :none
      got = lives
      seen = 0
      game_loop do
        seen = got * 10 + lives
        lives += 1
      end
    end
  end

  def test_a_loop_that_can_end_early_leaves_its_numbers_unknown
    agrees("while, break and next in a routine", reads: %i[seen], passes: 2) do
      go = 0
      repeat(1) { go += 1 }
      a = 1
      b = 1
      c = 1
      func(:try) do
        while go < 1
          a = 9
          go += 1
        end
        repeat(3) do
          break if go > 0

          b = 9
        end
        repeat(3) do
          next if go > 0

          c = 9
        end
      end
      call :try
      got_a = a
      got_b = b
      got_c = c
      seen = 0
      game_loop do
        seen = got_a * 100 + got_b * 10 + got_c
        a += 1
        b += 1
        c += 1
      end
    end
  end

  def test_a_routine_that_calls_one_of_several_scenes_leaves_their_numbers_unknown
    agrees("call level inside new_game", reads: %i[seen], passes: 2) do
      lives = 1
      level = :easy
      scene(:easy) { lives = 5 }
      scene(:hard) { lives = 7 }
      func(:new_game) do
        lives = 3
        call level
      end
      level = :hard
      call :new_game
      got = lives
      seen = 0
      game_loop do
        seen = got
        level = :easy if pressed(:a)
        lives += 1
      end
    end
  end

  def test_two_sides_that_leave_different_numbers_leave_neither
    refused("n = 5 or n = 7 on an unknown test, then text", /Text made with .* writes `n`/m) do
      hard = 0
      repeat(1) { hard += 1 }
      n = 3
      func(:set) do
        if hard > 5
          n = 5
        else
          n = 7
        end
      end
      call :set
      text = "N #{n}"
      seen = 0
      game_loop do
        seen = text.size
        n += 1
      end
    end
  end

  # The first build reads `step` in `show` as the number it starts with, since no line that
  # writes it has been built. The last build of the routine is the one to follow.
  def test_a_routine_that_reads_a_number_a_later_routine_sets
    agrees("lives = step, built before the routine that sets step", reads: %i[seen], passes: 2) do
      step = 2
      lives = 0
      func(:show) { lives = step }
      func(:faster) { step = 3 }
      call :faster
      call :show
      got = lives
      seen = 0
      game_loop do
        seen = got * 10 + step
        lives += 1
      end
    end
  end

  def test_a_copy_of_a_counted_number_added_to_above_the_loop
    agrees("@level = level, @level += 1, a routine adds", reads: %i[seen level], passes: 3) do
      level = 0
      repeat(3) { level += 1 }
      @level = level
      @level += 1
      func(:up) { @level += 10 }
      seen = 0
      game_loop do
        call :up
        seen = @level
        level += 1
      end
    end
  end

    # --- what the setting up reads stays as it was ---

  def test_a_number_shown_above_the_loop_and_rolled_after_is_built
    agrees("a picture of n, then roll :n", reads: %i[seen], passes: 2) do
      screen :tiled
      n = 3
      draw_number n, 8, 8, :white
      roll :n, 9..9
      seen = 0
      game_loop do
        seen = n
        n += 0 if pressed(:a)
      end
    end
  end

  def test_a_start_read_from_a_number_a_routine_adds_to
    agrees("var(:y, n * 10) after a call that adds", reads: %i[seen], passes: 2) do
      n = 1
      func(:grow) { n += 1 }
      call :grow
      y = var(:y, n * 10) # `var`: as above, after a routine adds
      seen = 0
      game_loop do
        seen = y
        y += 0 if pressed(:a)
      end
    end
  end

  # --- names picked while the game runs ---

  def test_a_verb_that_answers_takes_a_picked_name
    agrees("held(n.even? ? :a : :b)", reads: %i[down], passes: 3) do
      n = 0
      down = 1
      game_loop do
        n += 1
        down = held(n.even? ? :a : :b) ? 1 : 0
      end
    end
  end

  # --- blocks ---

  # A block that reads its argument as `it` or `_1` is game code like any other.
  def test_a_block_reading_it_changes_a_game_number
    agrees("[2].each { score += it }", reads: %i[score], passes: 3) do
      score = 0
      game_loop { [2].each { score += it } }
    end
  end

  def test_a_block_reading_numbered_parameters_changes_a_game_number
    agrees("[[2, 3]].each { score += _1 * _2 }", reads: %i[score], passes: 3) do
      score = 0
      game_loop { [[2, 3]].each { score += _1 * _2 } }
    end
  end

  # `_1`, `_2` and `it` in a block of setup are the names between the bars, written short.
  def test_a_block_of_setup_reading_short_names_writes_into_an_item
    agrees("a.each { _1[0] = 3 }", reads: %i[n], passes: 2) do
      a = [[1, 2]]
      a.each { _1[0] = 3 }
      n = 0
      game_loop { n = a[0][0] + a[0][1] }
    end
  end

  def test_words_made_from_a_blocks_short_names_are_drawn_as_with_a_name
    named = words_drawn do
      screen :tiled
      [["AB", 1]].each { |w, row| draw_text "#{w}#{row}", 0, row * 8, :white }
      [3].each { |i| draw_text "S#{i}", 0, 24, :white }
      game_loop {}
    end
    numbered = words_drawn do
      screen :tiled
      [["AB", 1]].each { draw_text "#{_1}#{_2}", 0, _2 * 8, :white }
      [3].each { draw_text "S#{_1}", 0, 24, :white }
      game_loop {}
    end
    with_it = words_drawn do
      screen :tiled
      [["AB", 1]].each { draw_text "#{it[0]}#{it[1]}", 0, it[1] * 8, :white }
      [3].each { draw_text "S#{it}", 0, 24, :white }
      game_loop {}
    end

    refute_equal 1, named.uniq.size, "nothing was drawn"
    assert_equal named, numbered
    assert_equal named, with_it
  end

  # A block that reads `it` inside another that does has an `it` of its own.
  def test_a_block_reading_it_inside_another_reading_it_asks_of_its_own
    agrees("it inside it, in setup", reads: %i[n], passes: 2) do
      screen :bitmap
      hp = var(:hp, 3)
      kept = []
      [hp].each do
        kept << it
        [5].each { draw_text "P#{it}", 0, 16, :white }
      end
      n = 0
      game_loop { n += 1 }
    end
  end

  def test_a_method_of_setup_reading_a_short_name_is_answered_as_with_a_name
    words = /given a number in a method that setup calls/
    refused("_1 in a method of a class", words) do
      screen :tiled
      AnswerShortDraw.show(self)
      game_loop {}
    end
    refused("_1 in initialize", words) do
      screen :tiled
      AnswerShortDraw.new(self)
      game_loop {}
    end
  end

  def test_a_field_of_it_that_the_game_works_out_is_refused_above_the_loop
    refused("case it.n", /A `case` on a value the game works out/) do
      screen :bitmap
      hp = var(:hp, 3)
      [AnswerShortItem.new(hp)].each do
        case it.n
        when 1 then draw_rect_at 0, 0, 1, 1, :white
        end
      end
      game_loop {}
    end
    refused("a search for it.n", /A search for a value the game works out/) do
      screen :bitmap
      hp = var(:hp, 3)
      [AnswerShortItem.new(hp)].each { draw_rect_at 0, 0, 1, 1, :white if [5].include?(it.n) }
      game_loop {}
    end
  end

  def test_a_question_of_a_game_value_is_refused_with_a_short_name_too
    refused("case _1", /A `case` on a value the game works out/) do
      screen :bitmap
      hp = var(:hp, 3)
      [hp].each do
        case _1
        when 1 then draw_rect_at 0, 0, 1, 1, :white
        end
      end
      game_loop {}
    end
    refused("text made with it", /Text made with a value the game works out/) do
      screen :bitmap
      hp = var(:hp, 3)
      [hp].each { draw_text "#{it}", 0, 0, :white }
      game_loop {}
    end
  end

  private def words_drawn(&game)
    screen = game_player.run(built_program(&game), frames: 2).screen
    (0...40).flat_map { |y| (0...64).map { |x| screen.pixel(x, y) } }
  end

  # --- numbers ---

  def test_max_and_min_of_game_numbers
    agrees("[a, b].max and min", reads: %i[m n o p]) do
      a = 3
      b = 7
      m = n = o = p = 0
      game_loop do
        a += 1 if pressed(:a)
        b += 1 if pressed(:b)
        m = [a, b].max
        n = [b, a].max
        o = [a, b].min
        p = [b, a].min
      end
    end
  end

  def test_clamp_and_abs
    agrees("clamp and abs", reads: %i[m n]) do
      a = 3
      m = n = 0
      game_loop do
        a += 1 if pressed(:a)
        m = a.clamp(4, 10)
        n = (a - 9).abs
      end
    end
  end

  # A number set again by a block that setup runs (`2.times { speed += 1 }`) is the number the block
  # left, and a line between the two sets keeps the number it read before the block ran.
  def test_a_setup_number_set_again_inside_a_block_setup_runs
    agrees("speed += 1 inside 2.times above the loop", reads: %i[m s], passes: 3) do
      speed = 1
      shown = speed * 2
      2.times { speed += 1 }
      m = s = 0
      game_loop do
        speed += 1
        m = speed
        s = shown
        shown += 0 # a write, so that shown is a number the game keeps
      end
    end
  end

  # Ruby asks these by eql? and hash, or by ==, item by item, while building. A number the game
  # works out has neither answer then, so each is refused where an item, an argument or a block's
  # answer is one.
  EQUALITY_QUESTIONS = [
    "[a, b].uniq", "[1, 2].uniq { n + a }", "[a, b].tally", "[a, b].group_by", "[1, 2].group_by { n + a }",
    "[a, b].index(7)", "[a, b].find_index(7)", "[a, b].rindex(7)", "[1, 7].index(a)", "[a, b] - [7]",
    "[a, b] & [7]", "[a, b] | [7]", "[1, 7] - [a]", "[a, b].difference([7])", "[a, b].intersection([7])",
    "[a, b].union([7])", "[a, b].intersect?([7])", "[a, b].delete(7)", "sizes.counts.uniq",
    "[p, q].index(q)", "[p, q].uniq", "[p, q] - [q]"
  ].freeze

  # What the compiler says of each it does not build: its refusal, naming the line and the call.
  EQUALITY_REFUSALS = {
    "[1, 2].uniq { n + a }" => /`uniq` given a block that uses something the game works out, cannot run/,
    "[a, b].tally" => /`tally` makes a Hash of counts/,
    "[a, b].group_by" => /`group_by` on an Array of values the game works out/,
    "[1, 2].group_by { n + a }" => /`group_by` given a block that gives a value the game works out/,
    "[a, b].rindex(7)" => /`rindex` on an Array of values the game works out/,
    "[a, b] - [7]" => /`-` on an Array of values the game works out/,
    "[a, b] & [7]" => /`&` on an Array of values the game works out/,
    "[a, b] | [7]" => /`\|` on an Array of values the game works out/,
    "[1, 7] - [a]" => /`-` on Array cannot run/,
    "[a, b].difference([7])" => /`difference` on an Array of values the game works out/,
    "[a, b].intersection([7])" => /`intersection` on an Array of values the game works out/,
    "[a, b].union([7])" => /`union` on an Array of values the game works out/,
    "[a, b].intersect?([7])" => /`intersect\?` on an Array of values the game works out/,
    "[a, b].delete(7)" => /`delete` on an Array made as the game plays/,
    "[p, q].index(q)" => /`index` on Array cannot run/,
    "[p, q].uniq" => /`uniq` cannot run on the console/,
    "[p, q] - [q]" => /`-` on Array cannot run/
  }.freeze

  # The ones it builds, answered as Ruby answers them.
  EQUALITY_BUILT = ["[a, b].uniq", "sizes.counts.uniq", "[a, b].index(7)", "[a, b].find_index(7)", "[1, 7].index(a)"].freeze

  def test_equality_questions_on_game_numbers_are_refused
    assert_equal EQUALITY_QUESTIONS.sort, (EQUALITY_REFUSALS.keys + EQUALITY_BUILT).sort
    EQUALITY_REFUSALS.each { |name, words| refused(name, words, &equality_question(name)) }
  end

  def test_equality_questions_on_game_numbers_built_agree
    EQUALITY_BUILT.each do |name|
      # A place no game code asks about nil keeps no nil, so the raw read of `n` in the last case
      # is not something a game can see; what a game can ask of it is `nil?` and `||`.
      reads = name == "[1, 7].index(a)" ? %i[asked kept] : %i[n]
      agrees(name, reads: reads, passes: 4, &equality_question(name))
    end
  end

  # The same questions on Ruby's own numbers are Ruby's, answered while building, and `-` between
  # numbers is still a sum.
  def test_equality_questions_on_plain_numbers_agree
    agrees("[1, 2, 2].uniq and the others", reads: %i[m n o p q r s]) do
      a = 9
      m = n = o = p = q = r = s = 0
      game_loop do
        a += 1
        m = [1, 2, 2].uniq.size
        n = [1, 2, 2].tally[2]
        o = [1, 2, 7].index(7)
        p = ([1, 2, 7] - [7]).size
        q = ([1, 2] | [7]).size
        r = a - 3
        s = 3 - a
      end
    end
  end

  def test_range_and_list_tests
    agrees("include? and case on a range", reads: %i[m n o]) do
      a = 3
      m = n = o = p = 0
      game_loop do
        a += 1 if pressed(:a)
        m = (0..4).include?(a) ? 1 : 2
        n = [1, 3].include?(a) ? 1 : 2
        case a
        when 0..2 then o = 1
        else o = 2
        end
      end
    end
  end

  def test_include_and_count_of_a_number_that_changes
    agrees("[1, 3].include?(a) as a changes", reads: %i[m n o], passes: 6) do
      a = -1
      m = n = o = 0
      game_loop do
        a += 1
        m = (m * 2) + ((2..3).include?(a) ? 1 : 0) # rubocop:disable Performance/RangeInclude -- the case
        n = (n * 2) + ([1, 3].include?(a) ? 1 : 0)
        o = (o * 2) + [1, a, 3, 3].count(a)
      end
    end
  end

  def test_tests_on_a_number
    agrees("positive? and zero? as tests", reads: %i[m n o]) do
      a = 3
      m = n = o = p = 0
      game_loop do
        a += 1 if pressed(:a)
        m = a.positive? ? 1 : 2
        n = a.zero? ? 1 : 0
        o = a.even? ? 1 : 2
      end
    end
  end

  def test_counted_loops_over_game_numbers
    agrees("upto, times and for over a game number", reads: %i[m n o]) do
      a = 3
      m = n = o = p = 0
      game_loop do
        a += 1 if pressed(:a)
        m = 0
        0.upto(a) { m += 1 }
        n = 0
        a.times { |i| n += i }
        o = 0
        for i in 0...a
          o += i
        end
      end
    end
  end

  # A known count whose rounds are large: the rounds are written out, as small ones are.
  def test_a_large_known_count_written_out
    agrees("16.times, 2.upto(17), (0...16).each and for with large bodies", reads: %i[m n o p], passes: 3) do
      a = 1
      m = n = o = p = 0
      game_loop do
        a += 1 if pressed(:a)
        m = n = o = p = 0
        16.times do |i|
          m += (i * 3) + a
          m -= i - 2
          m += 1
        end
        2.upto(17) do |i|
          n += (i * a) - 4
          n -= i
          n += 7
        end
        (0...16).each do |i|
          o -= i * 2
          o += a
          o += i
        end
        for i in 0..15
          p += (i * i) + a
          p -= 1
          p += 1
        end
      end
    end
  end

  # A known count of small rounds, and one whose rounds read a table at the round: each is written out.
  def test_known_counts_written_out
    agrees("4.times small, and 16.times reading a table while building", reads: %i[m n]) do
      table = [3, 1, 4, 1, 5, 9, 2, 6, 5, 3, 5, 8, 9, 7, 9, 3]
      a = 1
      m = n = 0
      game_loop do
        a += 1 if pressed(:a)
        m = n = 0
        4.times { |i| m += i + a }
        16.times do |i|
          n += table[i] + a
          n -= 1
          n += 1
        end
      end
    end
  end

  # A known count inside a known count.
  def test_a_known_count_inside_a_known_count
    agrees("8.times around 16.times", reads: %i[m]) do
      a = 1
      m = 0
      game_loop do
        a += 1 if pressed(:a)
        m = 0
        8.times do |row|
          16.times do |column|
            m += (row * 100) + column
            m -= a
            m += a
          end
        end
      end
    end
  end

  # --- instance variables game code changes ---

  def test_an_instance_variable_switched_on_one_line
    agrees("@lit = 1 - @lit", reads: %i[n], passes: 3) do
      lamp = AnswerLamp.new
      n = 0
      game_loop do
        lamp.switch
        n = lamp.lit
      end
    end
  end

  def test_an_instance_variable_switched_by_a_routine
    agrees("@lit switched in a func its part made", reads: %i[n], passes: 3) do
      lamp = AnswerRoutineLamp.new(self)
      n = 0
      game_loop do
        call :switch_answer_lamp
        n = lamp.lit
      end
    end
  end

  def test_an_instance_variable_read_before_it_is_changed
    agrees("@ticks read in one method before another changes it", reads: %i[a b], passes: 3) do
      ticker = AnswerTicker.new
      ticker.grow!
      a = b = 0
      game_loop do
        a = ticker.shown
        ticker.tick
        b = Array.new(ticker.size, 1).sum
      end
    end
  end

  def test_a_flag_tested_around_game_code_then_toggled
    agrees("@seen += 1 if @open, then @open = !@open", reads: %i[s], passes: 3) do
      door = AnswerRoutineDoor.new(self)
      s = 0
      game_loop do
        call :answer_door_tick
        s = door.seen
      end
    end
  end

  # A flag toggled from what it holds (`@open = !@open`) is one its class may change, so it is the
  # game's wherever game code first tests it: through a method, or to pick a number.
  def test_a_flag_tested_through_a_method_before_it_is_changed
    agrees("s += 1 if door.open?, then toggled", reads: %i[s], passes: 3) do
      door = AnswerDoor.new
      s = 0
      game_loop do
        s += 1 if door.open?
        door.toggle
      end
    end
  end

  def test_a_flag_tested_for_a_number_before_it_is_changed
    agrees("@open tested for a number, then toggled", reads: %i[s], passes: 2) do
      door = AnswerDoor.new
      s = 0
      game_loop do
        s = door.seen
        door.toggle
      end
    end
  end

  # A flag a method sets outright (`def open! = @open = true`) is not marked by the source, so a
  # test on it through a reader, or one picking a number, would be decided while building. The
  # build stops at the end, naming the fix.
  def test_a_flag_set_in_a_method_and_tested_through_a_reader
    agrees("s += 1 if latch.open?, then latch.open!", reads: %i[s]) do
      latch = AnswerLatch.new
      s = 0
      game_loop do
        s += 1 if latch.open?
        latch.open!
      end
    end
  end

  def test_a_flag_set_in_a_method_and_tested_for_a_number
    agrees("s = latch.seen, then latch.open!", reads: %i[s]) do
      latch = AnswerLatch.new
      s = 0
      game_loop do
        s = latch.seen
        latch.open!
      end
    end
  end

  # A once-guard asked through a reader guards building work, not game code: left to Ruby.
  def test_a_once_guard_asked_through_a_reader
    agrees("plan unless planned?", reads: %i[n], passes: 3) do
      planner = AnswerPlanner.new(self)
      n = 0
      game_loop do
        planner.step
        n = planner.steps
      end
    end
  end

  # A planner reached from a routine every pass calls, keeping what it plans with `@plan ||= plan`:
  # Ruby runs the plan once, making one buffer and filling it. The plan sets `@planned` of the
  # planner, an object the once did not make, so the once runs as the game plays (OnceAllowList) and
  # the buffer is one the game makes every pass: refused, with where else to make the part.
  def test_a_planner_kept_with_or_equals_from_a_routine
    refused("@plan ||= plan, making an AnswerTileBuffer", /A `once` or `\|\|=` that changes an object it did not make, and fills an Array, is not built.*changes `@planned`.*To fix this, make the part in a scene class's `initialize`, or above `game_loop`, and fill the Array there/m) do
      bonus = AnswerKeptOncePlanner.new(self)
      n = 0
      func(:answer_once_frame) { bonus.step }
      game_loop do
        call :answer_once_frame
        n = bonus.steps
      end
    end
  end

  # Guarded by `unless @planned`, set first thing in the plan, the build takes the buffer as made
  # every pass, and the refusal names the guard and the form to write.
  def test_a_once_guarded_planner_making_its_buffer_is_refused_naming_or_equals
    refused("plan unless @planned, AnswerTileBuffer.new", /An\ object\ made\ as\ the\ game\ plays\ that\ holds\ an\ Array\ made\ in\ per\-frame\ code\ that\ the\ game\ changes\ cannot\ run\ on\ the\ console\ yet/) do
      bonus = AnswerOncePlanner.new(self)
      func(:answer_once_frame) { bonus.step }
      game_loop { call :answer_once_frame }
    end
  end

  def test_two_objects_of_one_class
    agrees("one lamp switched, one left", reads: %i[x y], passes: 3) do
      one = AnswerLamp.new
      other = AnswerLamp.new
      x = y = 0
      game_loop do
        one.switch
        x = one.lit
        y = other.lit
      end
    end
  end

  def test_an_instance_variable_changed_through_its_writer
    agrees("dial.level = dial.level + 3", reads: %i[m], passes: 3) do
      dial = AnswerDial.new
      m = 0
      game_loop do
        m = dial.level
        dial.level = dial.level + 3
      end
    end
  end

  def test_a_hash_instance_variable_counted_at_known_keys
    agrees("@counters[side] += 1", reads: %i[n], passes: 3) do
      tally = AnswerTally.new
      n = 0
      game_loop do
        tally.count
        n = tally.left
      end
    end
  end

  def test_an_array_instance_variable_counted_at_a_worked_out_index
    agrees("@counts[at] += 1", reads: %i[n], passes: 3) do
      slots = AnswerSlots.new
      at = 2
      n = 0
      game_loop do
        at = (at + 1) % 3
        slots.bump(at)
        n = slots.first
      end
    end
  end

  # Named, its Array is a variable per slot from its first number, before another part's line
  # indexes it at a worked-out place through its reader: refused, naming a method of its class.
  def test_a_named_array_changed_through_its_reader_by_another_part
    agrees("@tallies.counts[at] += 1, counts named", reads: %i[at n]) do
      keeper = AnswerTallyKeeper.new(AnswerNamedTallies.new)
      at = 2
      n = 0
      game_loop do
        at = (at + 1) % 3
        keeper.bump(at)
        n = keeper.first
      end
    end
  end

  def test_an_array_changed_through_its_reader_by_another_part
    agrees("@tallies.counts[at] += 1", reads: %i[n m], passes: 4) do
      keeper = AnswerTallyKeeper.new(AnswerTallies.new)
      at = 2
      n = m = 0
      game_loop do
        at = (at + 1) % 3
        keeper.bump(at)
        n = keeper.first
        m = keeper.bump(1)
      end
    end
  end

  def test_an_array_changed_through_its_reader_in_the_game_block
    agrees("tallies.counts[at] += 1", reads: %i[n m], passes: 4) do
      tallies = AnswerTallies.new
      at = 2
      n = m = 0
      game_loop do
        at = (at + 1) % 3
        tallies.counts[at] += 1
        n = tallies.counts[0]
        m = tallies.counts[at]
      end
    end
  end

  # A reader of the same name in another class, indexed at a worked-out place (AnswerTallies, and
  # AnswerTallyKeeper's file line), leaves a named Array read only at known indexes a variable per
  # slot, as its save keeps it.
  def test_a_named_array_beside_another_class_reader_of_its_name_keeps_a_variable_per_slot
    sizes_game = proc do
      sizes = AnswerNamedSizes.new
      tallies = AnswerTallies.new
      at = 0
      n = m = 0
      game_loop do
        at = (at + 1) % 3
        tallies.counts[at] += 1
        n = sizes.counts[0] + sizes.counts[1]
        m = tallies.counts[at]
      end
    end
    agrees("sizes.counts[0] beside tallies.counts[at]", reads: %i[n m], passes: 4, &sizes_game)
    assert_equal [:tallies_counts], list_names(built_program(&sizes_game))
  end

  # A part made on every pass is a new one in Ruby, its Array starting again each time; the game
  # would keep one list from power-on.
  def test_a_part_made_every_pass_indexed_through_its_reader_is_refused
    refused("t = Tallies.new; t.counts[at] += 1, in the game loop", /An\ object\ made\ as\ the\ game\ plays\ that\ holds\ an\ Array\ made\ in\ per\-frame\ code\ that\ the\ game\ changes\ cannot\ run\ on\ the\ console\ yet/) do
      at = 0
      n = 0
      game_loop do
        at = (at + 1) % 3
        tallies = AnswerTallies.new
        tallies.counts[at] += 1
        n = tallies.counts[1] + tallies.counts[2]
      end
    end
  end

  def test_a_part_made_under_a_game_test_indexed_through_its_reader_is_refused
    refused("t = Tallies.new if at == 1; t.counts[at] += 1", /An\ Array\ in\ the\ field\ `@counts`\ of\ an\ AnswerTallies\ that\ the\ game\ makes,\ keeps\ or\ picks\ as\ it\ plays,\ cannot\ run\ on\ the\ console\ yet/) do
      tallies = nil
      at = 0
      n = 0
      game_loop do
        at = (at + 1) % 3
        tallies = AnswerTallies.new if at == 1
        tallies.counts[at] += 1 if tallies
        n = tallies ? tallies.counts[1] : 0
      end
    end
  end

  # A named Array of game numbers compared with an Array is equal only where the sizes match and
  # every pair of items is equal, as Ruby's Array#== is.
  def test_named_array_compared_with_an_array
    agrees("sizes.counts == [...]", reads: %i[m n o p q r s t u v w], passes: 3) do
      sizes = AnswerNamedSizes.new
      m = n = o = p = q = r = s = t = u = v = w = 0
      game_loop do
        sizes.counts[0] += 1
        m = sizes.counts == [6, 4] ? 1 : 2
        n = sizes.counts == [5, 4] ? 1 : 2
        o = sizes.counts == [6, 4, 5] ? 1 : 2
        p = sizes.counts != [6, 4] ? 1 : 2
        q = sizes.counts != [5, 4] ? 1 : 2
        r = [6, 4] == sizes.counts ? 1 : 2
        s = [5, 4] == sizes.counts ? 1 : 2
        t = sizes.counts == [m + 5, 4] ? 1 : 2
        u = sizes.counts.eql?([6, 4]) ? 1 : 2
        v = sizes.counts.eql?([6.0, 4]) ? 1 : 2
        w = [sizes.counts[0], 4] == [5, 4] ? 1 : 2
      end
    end
  end

  # The same for a part's Array the game keeps as a list, changed at an index it works out.
  def test_kept_array_compared_with_an_array
    agrees("tallies.counts == [...]", reads: %i[m n o p q r s], passes: 3) do
      tallies = AnswerTallies.new
      at = 0
      m = n = o = p = q = r = s = 0
      game_loop do
        at = (at + 1) % 3
        tallies.counts[at] += 1
        m = tallies.counts == [1, 1, 1] ? 1 : 2
        n = tallies.counts == [1, 1, 0] ? 1 : 2
        o = tallies.counts == [1, 1] ? 1 : 2
        p = tallies.counts != [1, 1, 1] ? 1 : 2
        q = [1, 1, 1] == tallies.counts ? 1 : 2
        r = tallies.counts.eql?([1, 1, 1]) ? 1 : 2
        s = tallies.counts.eql?([1.0, 1, 1]) ? 1 : 2
      end
    end
  end

  # Two Arrays the game keeps would both need their sizes and items as the game plays.
  def test_two_kept_arrays_compared
    agrees("a.counts == b.counts", reads: %i[at n]) do
      a = AnswerTallies.new
      b = AnswerTallies.new
      at = 0
      n = 0
      game_loop do
        at = (at + 1) % 3
        a.counts[at] += 1
        b.counts[at] += 1
        n = a.counts == b.counts ? 1 : 2
      end
    end
  end

  # Part of a named Array would hold its game variables, where Ruby's part is a copy.
  def test_part_of_a_named_array_is_refused
    refused("c = sizes.counts[0..]; c[0] += 5", /An\ Array\ that\ no\ local\ of\ setup\ holds,\ and\ changed,\ cannot\ run\ on\ the\ console\ yet/) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop do
        part = sizes.counts[0..]
        part[0] += 5
        n = sizes.counts[0]
      end
    end
  end

  # A copy of a named Array is its own, as Ruby's is: a change to it leaves the named Array alone.
  def test_dup_of_a_named_array_is_its_own_copy
    agrees("c = sizes.counts.dup; c[0] += 5", reads: %i[n]) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop do
        copy = sizes.counts.dup
        copy[0] += 5
        n = sizes.counts[0]
      end
    end
  end

  def test_copy_of_a_named_array_is_refused
    refused("c = sizes.counts.clone; c[1] += 5", /`clone`\ on\ Array\ cannot\ run\ on\ the\ console\ yet/) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop do
        copy = sizes.counts.clone
        copy[1] += 5
        n = sizes.counts[1]
      end
    end
    refused("c = sizes.counts.reverse; c[0] += 5", /An Array that no local of setup holds, and changed, cannot run/) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop do
        copy = sizes.counts.reverse
        copy[0] += 5
        n = sizes.counts[1]
      end
    end
    refused("c = sizes.counts.rotate; c[0] += 5", /An Array that no local of setup holds, and changed, cannot run/) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop do
        copy = sizes.counts.rotate
        copy[0] += 5
        n = sizes.counts[1]
      end
    end
    refused("c = sizes.counts.values_at(1, 0); c[0] += 5", /An Array that no local of setup holds, and changed, cannot run/) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop do
        copy = sizes.counts.values_at(1, 0)
        copy[0] += 5
        n = sizes.counts[1]
      end
    end
    refused("c = sizes.counts + [0]; c[0] += 5", /An Array that no local of setup holds, and changed, cannot run/) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop do
        copy = sizes.counts + [0]
        copy[0] += 5
        n = sizes.counts[0]
      end
    end
    refused("c = sizes.counts.first(2); c[0] += 5", /An Array that no local of setup holds, and changed, cannot run/) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop do
        part = sizes.counts.first(2)
        part[0] += 5
        n = sizes.counts[0]
      end
    end
    refused("c = sizes.counts.take(1); c[0] += 5", /An Array that no local of setup holds, and changed, cannot run/) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop do
        part = sizes.counts.take(1)
        part[0] += 5
        n = sizes.counts[0]
      end
    end
  end

  # A new Array of the named Array's own items, made by splat, Array.new or a block that hands
  # each item back, would hold its game variables too.
  def test_new_array_of_a_named_arrays_items_is_refused
    agrees("c = [*sizes.counts]; c[0] += 5", reads: %i[n]) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop do
        copy = [*sizes.counts]
        copy[0] += 5
        n = sizes.counts[0]
      end
    end
    refused("c = Array.new(sizes.counts); c[0] += 5", /`Array\.new\(sizes\.counts\)`\ cannot\ run\ on\ the\ console\ yet/) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop do
        copy = Array.new(sizes.counts)
        copy[0] += 5
        n = sizes.counts[0]
      end
    end
    refused("c = sizes.counts.map(&:itself); c[0] += 5", /`itself` on Integer cannot run on the console yet/) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop do
        copy = sizes.counts.map(&:itself)
        copy[0] += 5
        n = sizes.counts[0]
      end
    end
    agrees("c = sizes.counts.sort_by { 0 }; c[0] += 5", reads: %i[n]) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop do
        copy = sizes.counts.sort_by { 0 }
        copy[0] += 5
        n = sizes.counts[0]
      end
    end
  end

  # The same methods with no block answer an Enumerator, which cannot see what its block hands
  # back, so the block must be given to the method itself.
  def test_items_answered_with_no_block_are_refused
    refused("c = sizes.counts.map.with_index { |c, _| c }; c[0] += 5", /`map`\ on\ Array\ cannot\ run\ on\ the\ console\ yet/) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop do
        copy = sizes.counts.map.with_index { |count, _at| count }
        copy[0] += 5
        n = sizes.counts[0]
      end
    end
  end

  # A walk whose method answers the Array itself (`each_slice` with its block) is a read.
  def test_each_slice_with_its_block_over_a_named_array_agrees
    agrees("sizes.counts.each_slice(2) { |a, b| n = a + b }", reads: %i[n], passes: 2) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop { sizes.counts.each_slice(2) { |first, second| n = first + second } }
    end
  end

  # A block that works out new numbers from the items makes numbers of its own, as in Ruby.
  # `copy[1]` is worked out and never read: held in the copy, not thrown away.
  def test_map_to_new_numbers_of_a_named_array_agrees
    agrees("c = sizes.counts.map { |c| c + 1 }; c[0] += 5", reads: %i[n m], passes: 2) do
      sizes = AnswerNamedSizes.new
      n = m = 0
      game_loop do
        copy = sizes.counts.map { |count| count + 1 }
        copy[0] += 5
        n = sizes.counts[0]
        m = copy[0]
      end
    end
  end

  # The first or last item alone is one of the Array's numbers, not a part of it.
  def test_first_and_last_item_of_a_named_array_agree
    agrees("sizes.counts.first + sizes.counts.last", reads: %i[n], passes: 2) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop { n = sizes.counts.first + sizes.counts.last }
    end
  end

  # An Array the game keeps is an Array to Ruby's questions about its kind, whatever it is kept as.
  def test_a_kept_array_is_an_array
    agrees("flock.dots.is_a?(Array), kind_of?, instance_of? and case/when Array", reads: %i[a b c d e], passes: 2) do
      flock = AnswerFlock.new
      flock.add(3)
      a = b = c = d = e = 0
      game_loop do
        flock.dots.each { |dot| dot.x += 1 }
        a = flock.dots.is_a?(Array) ? 1 : 2
        b = flock.dots.kind_of?(Enumerable) ? 1 : 2
        c = flock.dots.instance_of?(Array) ? 1 : 2
        d = case flock.dots
            when Hash then 3
            when Array then 1
            else 2
            end
        e = flock.dots.is_a?(Hash) ? 1 : 2
      end
    end
    agrees("dots.is_a?(Array) and case/when Array on an Array of Structs the game fills", reads: %i[a b], passes: 2) do
      dots = Array.new(capacity: 4)
      a = b = 0
      game_loop do
        dots.shift if dots.size == 4
        dots << AnswerPoint.new(1, 0, 0)
        a = dots.kind_of?(Array) ? 1 : 2
        b = case dots
            when Array then 1
            else 2
            end
      end
    end
    agrees("Array === dots and dots.class on an Array of Structs the game fills", reads: %i[a b c], passes: 2) do
      dots = Array.new(capacity: 4)
      a = b = c = 0
      game_loop do
        dots.shift if dots.size == 4
        dots << AnswerPoint.new(1, 0, 0)
        a = Array === dots ? 1 : 2 # rubocop:disable Style/CaseEquality
        b = dots.class == Array ? 1 : 2
        c = Enumerable === dots ? 1 : 2 # rubocop:disable Style/CaseEquality
      end
    end
    agrees("Array === trail and trail.class on an Array of numbers the game changes", reads: %i[a b c], passes: 2) do
      trail = Array.new(capacity: 4)
      a = b = c = 0
      game_loop do
        trail.shift if trail.size == 4
        trail << 1
        a = Array === trail ? 1 : 2 # rubocop:disable Style/CaseEquality
        b = trail.class == Array ? 1 : 2
        c = Hash === trail ? 1 : 2 # rubocop:disable Style/CaseEquality
      end
    end
    agrees("trail.is_a?(Array) and case/when Array on an Array of numbers the game changes",
           reads: %i[a b], passes: 2) do
      trail = Array.new(capacity: 4)
      a = b = 0
      game_loop do
        trail.shift if trail.size == 4
        trail << 1
        a = trail.is_a?(Array) ? 1 : 2
        b = case trail
            when Array then 1
            else 2
            end
      end
    end
  end

  # A game built after one that reads `counts` at a worked-out place builds as it does alone.
  def test_a_game_built_after_another_builds_as_it_does_alone
    alone = proc do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop { n = sizes.counts[1] }
    end
    first = list_names(built_program(&alone))
    built_program do
      tallies = AnswerTallies.new
      at = 0
      game_loop do
        at = (at + 1) % 3
        tallies.counts[at] += 1
      end
    end
    assert_equal first, list_names(built_program(&alone))
    assert_empty first
  end

  # A part's Array made with room, which its class body puts nothing into, filled while setting
  # up from game code outside the class, from the class reopened, from a subclass and from a
  # module, then walked and changed by game code.
  def test_a_part_array_of_structs_filled_from_outside_its_class
    agrees("flock.dots << Point.new(...), then walked", reads: %i[n], passes: 3) do
      flock = AnswerFlock.new
      flock.dots << AnswerPoint.new(1, 0, 0)
      flock.dots << AnswerPoint.new(2, 0, 0)
      n = 0
      game_loop do
        flock.dots.each { |dot| dot.x += 1 }
        n = flock.total_x
      end
    end
  end

  # The same Array, which nothing is put into before game code asks its size, then filled a thing a
  # pass by a method of its class reopened: nothing showed what it keeps before the game began, so
  # it is still Ruby's, and the add would happen one time while building.
  def test_a_part_array_of_structs_asked_before_anything_is_put_in
    agrees("n = flock.dots.size before flock.add", reads: %i[n t]) do
      flock = AnswerFlock.new
      n = 0
      t = 0
      game_loop do
        n = flock.dots.size
        flock.add(n + 1) if flock.dots.size < 4
        t = flock.total_x
      end
    end
  end

  def test_a_part_array_of_structs_filled_by_its_class_reopened
    agrees("add in the class reopened", reads: %i[n], passes: 3) do
      flock = AnswerFlock.new
      flock.add(3)
      n = 0
      game_loop do
        flock.dots.each { |dot| dot.x += 2 }
        n = flock.total_x
      end
    end
  end

  def test_a_part_array_of_structs_filled_by_a_subclass
    agrees("add_big in a subclass", reads: %i[n], passes: 3) do
      flock = AnswerBigFlock.new
      flock.add_big(1)
      flock.add(2)
      n = 0
      game_loop do
        flock.dots.each { |dot| dot.x += 1 }
        n = flock.total_x
      end
    end
  end

  def test_a_part_array_of_structs_filled_by_a_module
    agrees("add_dot in a module", reads: %i[n], passes: 3) do
      flock = AnswerMixedFlock.new
      flock.add_dot(4)
      n = 0
      game_loop do
        flock.dots.each { |dot| dot.x += 1 }
        n = flock.dots.sum(&:x)
      end
    end
  end

  # A part's Array of numbers made with room and empty, which a method of its own class fills: the
  # class shows that the Array grows, so the game keeps it, from no numbers, as it keeps a local one.
  def test_a_part_array_of_numbers_filled_by_its_own_method
    agrees("numbers.add(3) in the loop, the Array empty above it", reads: %i[n c], passes: 3) do
      numbers = AnswerNumbers.new
      n = c = 0
      game_loop do
        numbers.add(3) if numbers.count < 4
        n = numbers.total
        c = numbers.count
      end
    end
    agrees("numbers.add(1) above the loop, numbers.add(3) in it", reads: %i[n c], passes: 5) do
      numbers = AnswerNumbers.new
      numbers.add(1)
      n = c = 0
      game_loop do
        numbers.add(3) if numbers.count < 4
        n = numbers.total
        c = numbers.count
      end
    end
  end

  # The same Array handed a thing made from a Struct by its caller: the class shows no Struct, so
  # it keeps numbers, and the thing is refused saying to make it where it is added.
  def test_a_part_array_of_numbers_handed_a_struct
    agrees("items.add(Point.new(...)), the class making no Point", reads: %i[n]) do
      items = AnswerHandedItems.new
      items.add(AnswerPoint.new(1, 0, 0))
      n = 0
      game_loop { n = items.count }
    end
  end

  # Game code outside the class puts things into a part's Array that its class body puts nothing
  # into: it is still Ruby's, so the put would happen once, while building. Refused, naming a
  # method of its class as the fix.
  def test_a_part_array_of_structs_filled_in_game_code_from_outside_its_class
    agrees("flock.dots << Point.new(...) in the game loop", reads: %i[n at]) do
      flock = AnswerFlock.new
      n = 0
      at = 0
      game_loop do
        at += 1
        flock.dots << AnswerPoint.new(at, 0, 0) if at < 3
        n = flock.dots.size
      end
    end
  end

  # The same for a part's Array of numbers added to or turned from outside its class, named or not.
  def test_a_part_array_of_numbers_changed_whole_from_outside_its_class
    agrees("scores.scores << 7", reads: %i[n]) do
      scores = AnswerScores.new
      n = 0
      game_loop do
        scores.scores << 7 if n < 6
        n = scores.scores.size
      end
    end
    agrees("scores.scores.rotate!", reads: %i[n]) do
      scores = AnswerScores.new
      n = 0
      game_loop do
        scores.scores.rotate!
        n = scores.scores[0]
      end
    end
    agrees("sizes.counts.rotate!, counts named", reads: %i[n]) do
      sizes = AnswerNamedSizes.new
      n = 0
      game_loop do
        sizes.counts.rotate!
        n = sizes.counts[0]
      end
    end
  end

  # Changing it while the game is set up is Ruby's, one time, as Ruby does it there.
  def test_a_part_array_changed_from_outside_while_setting_up_agrees
    agrees("scores.scores << 7 above the game loop", reads: %i[n]) do
      scores = AnswerScores.new
      scores.scores << 7
      n = 0
      game_loop { n = scores.scores.size }
    end
  end

  # A named Array read through its reader at a worked-out place is a variable per slot from its
  # first number, so the line is refused, naming a method of its class as the fix.
  def test_a_named_array_read_through_its_reader_at_a_worked_out_index
    agrees("tallies.counts[at] += 1, counts named", reads: %i[at]) do
      tallies = AnswerNamedTallies.new
      at = 0
      game_loop do
        at = (at + 1) % 3
        tallies.counts[at] += 1
      end
    end
  end

  # The Array was read while setting up, where a local may keep it, before game code first
  # changes it through a reader: its numbers would be Ruby's in that local.
  def test_an_array_read_before_game_code_changes_it_through_a_reader
    agrees("kept = t.counts; t.counts[at] += 1", reads: %i[at n]) do
      tallies = AnswerTallies.new
      kept = tallies.counts
      at = 0
      n = 0
      game_loop do
        at = (at + 1) % 3
        tallies.counts[at] += 1
        n = kept.sum
      end
    end
  end

  # Game code read the Array at a known index before another line changed it through a reader.
  def test_an_array_read_by_game_code_before_a_reader_changes_it
    agrees("n = t.counts[0]; t.counts[at] += 1", reads: %i[at n]) do
      tallies = AnswerTallies.new
      at = 0
      n = 0
      game_loop do
        n = tallies.counts[0]
        at = (at + 1) % 3
        tallies.counts[at] += 1
      end
    end
  end

  # An Array two parts share, one changing it through its reader, the other reading it after.
  def test_an_array_shared_with_a_part_that_only_reads_it
    agrees("p1.counts[at] += 1, p2.counts[1], one Array", reads: %i[shared at n]) do
      shared = [0, 0, 0]
      one = AnswerSharedTallies.new(shared)
      other = AnswerSharedTallies.new(shared)
      at = 0
      n = 0
      game_loop do
        at = (at + 1) % 3
        one.counts[at] += 1
        n = other.counts[1]
      end
    end
  end

  def test_an_array_read_through_its_reader_at_known_indexes
    agrees("marks.marks[0] += 1", reads: %i[n m], passes: 3) do
      marks = AnswerMarks.new
      n = m = 0
      game_loop do
        marks.marks[0] += 1
        marks.marks[1] += 2
        n = marks.marks[0]
        m = marks.marks[1]
      end
    end
  end

  def test_an_array_from_a_reader_put_in_a_local_then_read_at_a_worked_out_index
    agrees("marks = m.marks; marks[at]", reads: %i[at n]) do
      holder = AnswerMarks.new
      at = 0
      n = 0
      game_loop do
        at = 1 - at
        marks = holder.marks
        n = marks[at]
      end
    end
  end

  def test_a_copy_from_a_method_named_as_a_reader_changed_at_a_worked_out_index_agrees
    agrees("c.counts[at] += 1, counts a copy", reads: %i[at n]) do
      copied = AnswerCopiedTallies.new(0)
      at = 0
      n = 0
      game_loop do
        at = (at + 1) % 3
        copied.counts[at] += 1
        n = copied.first
      end
    end
  end

  def test_a_copy_of_fractions_from_a_method_named_as_a_reader_agrees
    agrees("c.counts[at] += 1, counts a copy of fractions", reads: %i[at n]) do
      copied = AnswerCopiedTallies.new(0.5)
      at = 0
      n = 0
      game_loop do
        at = (at + 1) % 3
        copied.counts[at] += 1
        n = (copied.first * 2).to_i
      end
    end
  end

  def test_one_array_shared_by_two_parts_through_a_reader
    agrees("p1.counts[at] += 1, p2.counts[at], one Array", reads: %i[shared at n]) do
      shared = [0, 0, 0]
      one = AnswerSharedTallies.new(shared)
      other = AnswerSharedTallies.new(shared)
      at = 0
      n = 0
      game_loop do
        at = (at + 1) % 3
        one.counts[at] += 1
        n = other.counts[at]
      end
    end
  end

  def test_one_array_shared_by_two_parts_of_one_class
    agrees("p1.bump(at), p2.at(at), one Array", reads: %i[shared at n]) do
      shared = [0, 0, 0]
      one = AnswerSharedTallies.new(shared)
      other = AnswerSharedTallies.new(shared)
      at = 0
      n = 0
      game_loop do
        at = (at + 1) % 3
        one.bump(at)
        n = other.at(at)
      end
    end
  end

  def test_the_answer_of_a_changed_item
    agrees("m = (counts[at] += 1)", reads: %i[m], passes: 3) do
      counts = [0, 4, 0]
      at = 0
      m = 0
      game_loop do
        at = (at + 1) % 3
        m = (counts[at] += 1)
      end
    end
  end

  def test_the_answer_of_a_changed_hash_slot
    agrees("m = (h[:a] += 3), n = (h[:b] -= 1), o = (h[:c] *= 2)", reads: %i[m n o p], passes: 3) do
      h = { a: 1, b: 2, c: 1, d: 0 }
      m = n = o = p = 0
      game_loop do
        m = (h[:a] += 3)
        n = (h[:b] -= 1)
        o = (h[:c] *= 2)
        h[:d] += 5
        p = h[:d]
      end
    end
  end

  def test_a_hash_changed_at_known_keys_and_given_numbers
    agrees("h[:a] = h[:a] + 2, SIDES.each { |s| h[s] += 1 }, h.values.sum", reads: %i[m n o], passes: 3) do
      h = { a: 1, left: 0, right: 5 }
      m = n = o = 0
      game_loop do
        h[:a] = h[:a] + 2
        %i[left right].each { |side| h[side] += 1 }
        m = h[:a]
        n = h[:right]
        o = h.values.sum
      end
    end
  end

  def test_a_hash_kept_from_pass_to_pass_set_to_a_number_written_out
    agrees("m = h[:a], then h[:a] = 5, on a Hash from above the game loop", reads: %i[m n], passes: 3) do
      h = { a: 1 }
      m = n = 0
      game_loop do
        m = h[:a]
        h[:a] = 5
        n += m
      end
    end
  end

  # A Hash made again each pass in the game loop and set to a number written out stays Ruby's own,
  # and a slot set under a test the game decides becomes a game number there (Writes.promote_slot),
  # so it is set on the passes Ruby sets it.
  def test_a_hash_made_each_pass_set_under_a_game_test
    agrees("h = { a: 1 } in the game loop, then h[:a] = 5 if pass == 3", reads: %i[m n], passes: 4) do
      m = n = pass = 0
      game_loop do
        pass += 1
        h = { a: 1 }
        h[:a] = 5 if pass == 3
        m = h[:a]
        n += m
      end
    end
  end

  # ...and in a loop the game runs, where a read before the set sees the number it was made with.
  def test_a_hash_made_each_pass_set_in_a_game_loop
    agrees("h = { a: 1 }, then in a while: n += h[:a]; h[:a] = 5", reads: %i[n], passes: 2) do
      n = limit = 0
      game_loop do
        limit += 1
        h = { a: 1 }
        i = 0
        while i < limit + 2
          n += h[:a]
          h[:a] = 5
          i += 1
        end
      end
    end
  end

  # ...and the same set with no game test round it answers as Ruby does.
  def test_a_hash_made_each_pass_set_to_a_number_written_out
    agrees("h = { a: 1 } in the game loop, then h[:a] = 5", reads: %i[m n], passes: 3) do
      m = n = 0
      game_loop do
        h = { a: 1 }
        n += h[:a]
        h[:a] = 5
        m = h[:a]
      end
    end
  end

  def test_a_hash_made_on_every_pass_starts_again
    agrees("h = { a: 0 } in the game loop, then h[:a] += 2", reads: %i[m n], passes: 3) do
      m = n = 0
      game_loop do
        h = { a: 0, b: 1 }
        h[:a] += 2
        n += 1
        h[:b] += n
        m = h[:a] + h[:b]
      end
    end
  end

  def test_a_hash_changed_only_while_building_stays_ruby
    agrees("h[:a] += 3 above the game loop", reads: %i[m], passes: 2) do
      h = { a: 1 }
      h[:a] += 3
      m = 0
      game_loop { m = h[:a] }
    end
  end

  def test_a_hash_changed_at_a_new_key_is_refused
    agrees("h[:z] = 1 on { a: 1 }", reads: %i[n]) do
      h = { a: 1 }
      n = 0
      game_loop do
        h[:z] = 1
        n = h[:z] + h[:a]
      end
    end
  end

  def test_a_hash_changed_whole_is_refused
    agrees("h.store(:a, 2) in the game loop", reads: %i[n]) do
      h = { a: 1, b: 2 }
      n = 0
      game_loop do
        h.store(:a, h[:a] + 1)
        n = h[:a]
      end
    end
    agrees("h.delete(:a) in the game loop", reads: %i[n]) do
      h = { a: 1, b: 2 }
      n = 0
      game_loop do
        h.delete(:a)
        n = h.size + h[:b]
      end
    end
  end

  def test_an_item_given_a_number_with_and_or_or_in_game_code
    agrees("counts[0] &&= counts[0] + 2 in the game loop", reads: %i[counts]) do
      counts = [1, 2]
      game_loop { counts[0] &&= counts[0] + 2 }
    end
    agrees("h[:a] &&= 5 in the game loop", reads: %i[n]) do
      h = { a: 1, b: 2 }
      n = 0
      game_loop do
        h[:b] += 1
        h[:a] &&= 5
        n = h[:a] + h[:b]
      end
    end
    agrees("h[:a] ||= true on false in the game loop", reads: %i[n]) do
      h = { a: false, b: 2 }
      n = 0
      game_loop do
        h[:b] += 1
        h[:a] ||= true
        n = h[:a] ? h[:b] : 0
      end
    end
  end

  # An Array of a Hash's values holds the numbers as they were when it was made, as Ruby's does.
  def test_values_of_a_hash_of_game_numbers_kept_hold_what_they_were
    agrees("v = h.values, then h[:a] += 1", reads: %i[m], passes: 3) do
      h = { a: 1, b: 2 }
      m = 0
      game_loop do
        v = h.values
        h[:a] += 1
        m = v[0]
      end
    end
    refused("pairs = h.to_a", /`to_a`\ on\ Hash\ cannot\ run\ on\ the\ console\ yet/) do
      h = { a: 1, b: 2 }
      m = 0
      game_loop do
        pairs = h.to_a
        h[:a] += 1
        m = pairs[0][1]
      end
    end
  end

  def test_values_of_a_hash_of_game_numbers_read_at_once
    agrees("h.values.sum, .max, .count, .include? and .each after h[:a] += 1", reads: %i[m n o p q], passes: 3) do
      h = { a: 1, b: 2 }
      m = n = o = p = q = 0
      game_loop do
        h[:a] += 1
        m = h.values.sum
        n = h.values.max
        o = h.values.count { |value| value > 2 }
        p = h.values.include?(3) ? 1 : 0
        q = 0
        h.values.each { |value| q += value }
      end
    end
  end

  def test_a_copy_of_a_hash_of_game_numbers
    agrees("g = h.dup, then h[:a] += 1", reads: %i[m]) do
      h = { a: 1, b: 2 }
      g = h.dup
      m = 0
      game_loop do
        h[:a] += 1
        m = g[:a]
      end
    end
    agrees("g = h.select { true } in the game loop", reads: %i[m]) do
      h = { a: 1, b: 2 }
      m = 0
      game_loop do
        g = h.select { |_key, _value| true }
        h[:a] += 1
        m = g[:a]
      end
    end
    # The case read a local `n` that it never made, so Ruby's side stopped at the read.
    # The Hash's own item is the observable that `merge`'s answer changes.
    agrees("h.merge(c: 3)", reads: %i[n], passes: 3) do
      h = { a: 1, b: 2 }
      n = 0
      game_loop do
        h[:a] += h.merge(c: 3)[:b]
        n = h[:a]
      end
    end
  end

  def test_a_hash_of_game_numbers_read_whole
    agrees("h.sum, h.count, h.each_value and h.map with new numbers", reads: %i[m n o p], passes: 3) do
      h = { a: 1, b: 2 }
      m = n = o = p = 0
      game_loop do
        h[:a] += 1
        m = h.sum { |_key, value| value }
        n = h.count
        o = 0
        h.each_value { |value| o += value }
        p = h.map { |_key, value| value * 2 }.sum
      end
    end
  end

  def test_a_hash_holding_true_or_false_switched_by_the_game
    agrees("h[:open] = !h[:open] in the game loop", reads: %i[m n], passes: 3) do
      h = { open: false, count: 0 }
      m = n = 0
      game_loop do
        h[:count] += 1
        h[:open] = !h[:open]
        m = h[:open] ? 1 : 2
        n += 1 if h[:open]
      end
    end
  end

  # A number is never nil or false, so Ruby's `||=` leaves it as it is, on every pass.
  def test_an_item_holding_a_number_left_alone_by_or_in_game_code
    agrees("h[:a] ||= 5 and counts[0] ||= 9 in the game loop", reads: %i[m], passes: 3) do
      h = { a: 1, b: 2 }
      counts = [3, 4]
      m = 0
      game_loop do
        h[:b] += 1
        counts[1] += 1
        h[:a] ||= 5
        counts[0] ||= 9
        m = h[:a] + h[:b] + counts[0] + counts[1]
      end
    end
  end

  def test_an_item_given_a_number_with_and_or_or_while_building
    agrees("counts[0] &&= 7 and h[:b] ||= 4 above the game loop", reads: %i[m], passes: 2) do
      counts = [1, 2]
      h = { a: nil, b: 2 }
      counts[0] &&= 7
      h[:a] ||= 4
      h[:b] ||= 9
      m = 0
      game_loop { m = counts[0] + h[:a] + h[:b] }
    end
  end

  def test_a_hash_changed_while_building_then_by_the_game
    agrees("h[:a] += 10 above the game loop, h[:a] += 1 in it", reads: %i[m], passes: 3) do
      h = { a: 1, b: 2 }
      h[:a] += 10
      h[:b] = 7
      m = 0
      game_loop do
        h[:a] += 1
        m = h[:a] + h[:b]
      end
    end
  end

  def test_a_hash_slot_beside_a_local_of_its_variable_name
    agrees("h[:a] beside a local h_a", reads: %i[m], passes: 3) do
      h = { a: 1 }
      h_a = 100
      m = 0
      game_loop do
        h[:a] += 1
        h_a += 1
        m = h[:a] + h_a
      end
    end
  end

  def test_an_array_changed_through_its_reader_at_known_indexes
    agrees("board.scores[1] += 2", reads: %i[n m], passes: 3) do
      board = AnswerScores.new
      n = m = 0
      game_loop do
        board.scores[1] += 2
        board.scores[0] -= 1
        n = board.scores[0]
        m = board.scores[1]
      end
    end
  end

  def test_a_struct_field_game_code_changes
    agrees("point.x += 1 on a Struct kept in a local", reads: %i[n], passes: 3) do
      point = AnswerPoint.new(1, 2, 0)
      n = 0
      game_loop do
        point.x += 1
        n = point.x
      end
    end
  end

  def test_a_struct_field_read_before_game_code_changes_it
    agrees("n = point.x, then point.x += 1", reads: %i[n], passes: 3) do
      point = AnswerPoint.new(1, 2, 0)
      n = 0
      game_loop do
        n = point.x
        point.x += 1
      end
    end
  end

  def test_a_struct_field_set_outright_in_an_instance_variable
    agrees("@point.y = @point.y + 2", reads: %i[n m], passes: 3) do
      @point = AnswerPoint.new(1, 2, 0)
      n = m = 0
      game_loop do
        @point.y = @point.y + 2
        n = @point.y
        m = @point.x
      end
    end
  end

  def test_a_struct_kept_with_or_equals_in_the_game_loop
    agrees("@point ||= AnswerPoint.new in game_loop, @point.x += 1", reads: %i[n], passes: 3) do
      n = 0
      game_loop do
        @point ||= AnswerPoint.new(1, 2, 0)
        @point.x += 1
        n = @point.x
      end
    end
  end

  # Ruby makes it on the first pass alone and keeps changing that one.
  def test_a_struct_made_under_a_test_and_used_after_it
    agrees("@point = AnswerPoint.new on the first pass, @point.x += 1", reads: %i[n started]) do
      n = started = 0
      game_loop do
        if started == 0
          @point = AnswerPoint.new(1, 2, 0)
          started = 1
        end
        @point.x += 1
        n = @point.x
      end
    end
  end

  def test_a_struct_made_in_the_game_loop_and_used_in_a_routine
    agrees("@point = AnswerPoint.new on the first pass, @point.x read in a func", reads: %i[n started]) do
      n = started = 0
      func(:answer_reads_point) { n = @point.x }
      game_loop do
        if started == 0
          @point = AnswerPoint.new(1, 2, 0)
          started = 1
        end
        call :answer_reads_point
      end
    end
  end

  # The func's lines are built after the loop's, so the loop's read finds nothing yet.
  def test_an_instance_variable_a_func_sets_read_in_the_game_loop
    agrees("func sets @point, game_loop reads it", reads: %i[n]) do
      n = 0
      func(:answer_makes_point) { @point = AnswerPoint.new(1, 2, 0) }
      game_loop do
        call :answer_makes_point if n == 0
        @point.x += 1
        n = @point.x
      end
    end
  end

  def test_an_instance_variable_a_func_sets_given_a_value_above_the_game_loop
    agrees("@level above, a func sets it, game_loop reads it", reads: %i[n], passes: 3) do
      n = 0
      @level = 1
      func(:answer_raises_level) { @level += 2 }
      game_loop do
        call :answer_raises_level
        n = @level
      end
    end
  end

  # Made and used under one test, it is the one Ruby makes on that pass.
  def test_a_struct_made_and_used_under_one_test
    agrees("AnswerPoint made and read under one if", reads: %i[n], passes: 3) do
      n = passes = 0
      game_loop do
        passes += 1
        if passes > 1
          point = AnswerPoint.new(passes, 0, 0)
          point.x += 10
          n = point.x
        end
      end
    end
  end

  # A Struct made in the loop is new on every pass, in Ruby too, beside one that lives on.
  def test_a_struct_made_in_the_game_loop_beside_one_kept
    agrees("fresh AnswerPoint in game_loop beside a kept one", reads: %i[n m], passes: 3) do
      kept = AnswerPoint.new(1, 2, 0)
      n = m = 0
      game_loop do
        n = kept.x
        fresh = AnswerPoint.new(5, 0, 0)
        fresh.x += 1
        m = fresh.x
        kept.x += fresh.x
      end
    end
  end

  # A Struct made while setting up from a number game code changes holds a copy of it.
  def test_a_struct_made_from_a_changing_number_keeps_a_copy
    agrees("AnswerPoint.new(score, 0, 0), then score += 1 and point.x += 10", reads: %i[n m], passes: 3) do
      score = 0
      point = AnswerPoint.new(score, 0, 0)
      n = m = 0
      game_loop do
        score += 1
        point.x += 10
        n = point.x
        m = score
      end
    end
  end

  def test_two_structs_made_from_one_number_keep_a_copy_each
    agrees("two AnswerPoints made from one number", reads: %i[n m], passes: 3) do
      start = 0
      a = AnswerPoint.new(start, 0, 0)
      b = AnswerPoint.new(start, 0, 0)
      n = m = 0
      game_loop do
        start += 0
        a.x += 1
        b.x += 5
        n = a.x
        m = b.x
      end
    end
  end

  # A Struct made in the loop from a game number holds the number it had there.
  def test_a_struct_made_in_the_game_loop_from_a_number_changed_after
    agrees("fresh = AnswerPoint.new(passes, 0, 0); passes += 5", reads: %i[n], passes: 3) do
      n = passes = 0
      game_loop do
        passes += 1
        fresh = AnswerPoint.new(passes, 0, 0)
        passes += 5
        n = fresh.x
      end
    end
  end

  def test_a_field_of_a_struct_made_in_the_game_loop_set_from_a_number_changed_after
    agrees("fresh.x = passes; passes += 5", reads: %i[n], passes: 3) do
      n = passes = 0
      game_loop do
        passes += 1
        fresh = AnswerPoint.new(0, 0, 0)
        fresh.x = passes
        passes += 5
        n = fresh.x
      end
    end
  end

  def test_a_field_of_a_struct_made_in_the_game_loop_set_from_a_kept_field
    agrees("fresh.x = kept.x; fresh.x += 10; kept.x += 1", reads: %i[n m], passes: 3) do
      kept = AnswerPoint.new(1, 0, 0)
      n = m = 0
      game_loop do
        fresh = AnswerPoint.new(0, 0, 0)
        fresh.x = kept.x
        fresh.x += 10
        kept.x += 1
        n = kept.x
        m = fresh.x
      end
    end
  end

  def test_a_field_of_a_struct_made_in_the_game_loop_set_under_a_game_test
    agrees("fresh.x = passes if passes == 2", reads: %i[n], passes: 3) do
      n = passes = 0
      game_loop do
        passes += 1
        fresh = AnswerPoint.new(0, 0, 0)
        fresh.x = passes if passes == 2
        n = fresh.x
      end
    end
  end

  def test_a_struct_field_read_by_its_key_before_game_code_changes_it
    agrees("n = point[:x], then point.x += 1", reads: %i[n], passes: 3) do
      point = AnswerPoint.new(1, 0, 0)
      n = 0
      game_loop do
        n = point[:x]
        point.x += 1
      end
    end
  end

  # A Struct's own `[]=` is what `c[:hp] = v` runs.
  def test_a_struct_with_its_own_writer_by_key
    agrees("hero[:hp] = n on a Struct with its own []=", reads: %i[h], passes: 4) do
      hero = AnswerHits.new(1, 0)
      n = 0
      h = 0
      game_loop do
        n += 1
        hero[:hp] = n
        h = (hero.hits * 100) + hero.hp
      end
    end
    refused("c[:hp] = 5 on a Struct with its own hp=", /`\[\]=` on AnswerScaled/) do
      scaled = AnswerScaled.new(1, 2)
      game_loop { scaled[:hp] = 5 }
    end
  end

  def test_a_struct_field_written_by_its_key
    agrees("point[:x] += 1, point['y'] = 5 and point[2] += 2", reads: %i[n], passes: 3) do
      point = AnswerPoint.new(1, 0, 0)
      n = 0
      game_loop do
        point[:x] += 1
        point["y"] = 5
        point[2] += 2
        n = (point.x * 1000) + (point.y * 100) + point.vy
      end
    end
  end

  # Ruby makes a new one on every pass, after the read: each pass after the first reads the one the
  # pass before made, which the game cannot follow.
  def test_a_struct_replaced_on_every_pass_after_it_is_read
    agrees("n = point.x; point = AnswerPoint.new(100, 0, 0); point.x += 1; m = point.x",
           reads: %i[n m], passes: 3) do
      point = AnswerPoint.new(1, 0, 0)
      n = 0
      m = 0
      game_loop do
        n = point.x
        point = AnswerPoint.new(100, 0, 0)
        point.x += 1
        m = point.x
      end
    end
  end

  # Read only after the line that gives it a new one, each pass reads its own.
  def test_a_struct_replaced_on_every_pass_before_it_is_read
    agrees("point = AnswerPoint.new(100, 0, 0); point.x += 1; n = point.x", reads: %i[n], passes: 3) do
      point = AnswerPoint.new(1, 0, 0)
      n = 0
      game_loop do
        point = AnswerPoint.new(100, 0, 0)
        point.x += 1
        n = point.x
      end
    end
  end

  def test_a_struct_read_whole_with_to_a
    agrees("point.x += 1; n = point.to_a.first", reads: %i[n], passes: 3) do
      point = AnswerPoint.new(1, 0, 0)
      n = 0
      game_loop do
        point.x += 1
        n = point.to_a.first
      end
    end
  end

  # Ruby works out the right side whole before it gives any field a number.
  def test_two_fields_swapped
    agrees("point.x, point.y = point.y, point.x", reads: %i[n m], passes: 3) do
      point = AnswerPoint.new(1, 2, 0)
      n = m = 0
      game_loop do
        point.x, point.y = point.y, point.x
        point.x += 10
        n = point.x
        m = point.y
      end
    end
  end

  def test_fields_of_two_structs_swapped
    agrees("a.x, b.x = b.x, a.x", reads: %i[n m], passes: 3) do
      a = AnswerPoint.new(1, 0, 0)
      b = AnswerPoint.new(2, 0, 0)
      n = m = 0
      game_loop do
        a.x, b.x = b.x, a.x
        a.x += 10
        n = a.x
        m = b.x
      end
    end
  end

  # Every way Ruby reads a Struct's fields reads the number each field was given.
  def test_a_struct_made_from_a_changing_number_read_every_way
    agrees("pattern, dig, values_at, each, each_pair, sum, to_h", reads: %i[a b c d e f g], passes: 3) do
      score = 0
      points = Array.new(7) { AnswerPoint.new(score, 0, 0) } # one for each way, so none reads first for another
      a = b = c = d = e = f = g = 0
      game_loop do
        score += 1
        case points[0]
        in { x: } then a = x
        end
        case points[1]
        in [first, *] then b = first
        end
        c = points[2].dig(:x)
        d = points[3].values_at(0).first
        e = 0
        points[4].each { |field| e += field }
        f = 0
        points[5].each_pair { |_, field| f += field }
        g = points[6].sum
      end
    end
  end

  # A draw and a change to another number between the line that gives the field its number and
  # the read leave that number as it was, so the field needs no copy of its own.
  def test_a_struct_field_read_after_unrelated_lines_keeps_no_copy
    game = proc do
      screen :bitmap
      px = 0
      n = m = 0
      game_loop do
        px += 1
        point = AnswerPoint.new(px + 2, 0, 0)
        draw_rect_at(0, 0, 4, 4, :red)
        m += 1
        n = point.x
      end
    end
    agrees("point = AnswerPoint.new(px + 2, ...); a draw; m += 1; n = point.x", reads: %i[n m], passes: 3, &game)
  end

  # A change to the number the field was given, between, still needs the copy.
  def test_a_struct_field_read_after_its_number_changes_keeps_a_copy
    game = proc do
      screen :bitmap
      px = 0
      n = 0
      game_loop do
        px += 1
        point = AnswerPoint.new(px + 2, 0, 0)
        draw_rect_at(0, 0, 4, 4, :red)
        px += 5
        n = point.x
      end
    end
    agrees("point = AnswerPoint.new(px + 2, ...); px += 5; n = point.x", reads: %i[n px], passes: 3, &game)
  end

  # A timer's handler runs between any two lines of the game on a console, so a number it changes
  # can change between the line that gives the field its number and the read: the copy stays. Plain
  # Ruby has no timer, so the answer is held to Ruby's rule instead: the field holds the number
  # px had on its line.
  def test_a_struct_field_read_after_a_draw_keeps_a_copy_of_a_number_a_timer_changes
    game = proc do
      screen :bitmap
      px = 0
      n = m = 0
      timer(:beat, per_second: 60).on_tick { px += 10 }
      game_loop do
        px += 1
        point = AnswerPoint.new(px + 2, 0, 0)
        draw_rect_at(0, 0, 4, 4, :red)
        n = point.x
        m = px
      end
    end
    played = played_game(3, &game)
    assert_equal played[:m] + 2, played[:n], "the field does not hold the number px had on its line"
  end

  # A field given its number just before a `loop do` keeps its copy, placed where it was given,
  # once the round that makes the `loop do` the game's is taken back and recorded again inside the
  # game's loop (Builder#take_round_since).
  def test_a_struct_field_given_before_a_loop_do_keeps_its_copy_through_the_loop
    game = proc do
      screen :bitmap
      px = 0
      n = 0
      game_loop do
        px = 5
        n = 0
        point = AnswerPoint.new(px + 2, 0, 0)
        loop do
          px += 1
          break if px > 8

          n += point.x
        end
      end
    end
    agrees("point = AnswerPoint.new(px + 2, ...); loop do px += 1; break if px > 8; n += point.x end",
           reads: %i[n px], passes: 3, &game)
  end

  # A Data object keeps the number it was made from, as a Struct does.
  def test_a_data_object_made_from_a_changing_number_keeps_a_copy
    agrees("AnswerFixedPoint.new(x: score), then score += 1", reads: %i[n], passes: 3) do
      score = 0
      point = AnswerFixedPoint.new(x: score, y: 0)
      n = 0
      game_loop do
        score += 1
        n = point.x
      end
    end
  end

  def test_a_data_object_made_in_the_game_loop_from_a_number_changed_after
    agrees("fresh = AnswerFixedPoint.new(x: score); score += 5", reads: %i[n], passes: 3) do
      score = 0
      n = 0
      game_loop do
        score += 1
        fresh = AnswerFixedPoint.new(x: score, y: 0)
        score += 5
        n = fresh.x
      end
    end
  end

  # A Data object cannot change, so a new one each pass is its only way to count.
  def test_a_data_object_made_again_with_with
    agrees("point = point.with(x: point.x + 1)", reads: %i[n]) do
      point = AnswerFixedPoint.new(x: 1, y: 0)
      n = 0
      game_loop do
        point = point.with(x: point.x + 1)
        n = point.x
      end
    end
  end

  # Made on every pass and read in a routine the loop calls, which could be called from anywhere:
  # refused, in words true of the loop that makes it.
  def test_a_struct_made_in_the_game_loop_read_in_a_routine
    agrees("point made each pass, read in a func", reads: %i[n]) do
      n = 0
      point = nil
      func(:answer_reads_fresh_point) { n = point.x }
      game_loop do
        point = AnswerPoint.new(7, 0, 0)
        call :answer_reads_fresh_point
      end
    end
  end

  def test_the_game_blocks_own_instance_variable
    agrees("@score += 2 in the game block", reads: %i[s], passes: 3) do
      @score = 0
      s = 0
      game_loop do
        s = @score
        @score += 2
      end
    end
  end

  def test_one_instance_variable_given_another_then_the_other_changed
    agrees("@a = @b, then @b += 1", reads: %i[x y], passes: 3) do
      pair = AnswerPair.new
      x = y = 0
      game_loop do
        pair.step
        x = pair.a
        y = pair.b
      end
    end
  end

  # An instance variable handed another part's number holds its own copy, as in Ruby: giving it a
  # number leaves the other part's as it was.
  def test_a_value_handed_another_parts_number_then_given_one
    agrees("@held = cursor.selection, then @held = 5", reads: %i[s h], passes: 3) do
      cursor = AnswerCursor.new
      holder = AnswerSelectionHolder.new(cursor)
      s = h = 0
      game_loop do
        holder.keep
        s = cursor.selection
        h = holder.held
      end
    end
  end

  # ...and once the other part's number changes, the holder still reads the number it was handed.
  def test_a_value_handed_another_parts_number_read_after_the_other_changes
    agrees("@held = cursor.selection, cursor steps, @held += 10 under a press", reads: %i[s h], passes: 3) do
      cursor = AnswerCursor.new
      holder = AnswerSelectionHolder.new(cursor)
      s = h = 0
      game_loop do
        cursor.step
        holder.bump if pressed(:a)
        s = cursor.selection
        h = holder.held
      end
    end
  end

  # A local a `var` line makes, moved into two instance variables, one then given a number.
  def test_a_var_line_local_moved_into_a_value_then_given_a_number
    agrees("kept = var; @held = kept; @shown = kept; @held = 7", reads: %i[h n], passes: 3) do
      holder = AnswerLocalHolder.new(self)
      h = n = 0
      game_loop do
        holder.keep
        h = holder.held
        n = holder.shown
      end
    end
  end

  # The same in the game block: `x` keeps its number after `@held` is given another.
  def test_a_var_line_local_moved_into_the_game_blocks_value_then_given_a_number
    agrees("x = var :x, 3; @held = x; @held = 5", reads: %i[x h], passes: 3) do
      x = var(:x, 3)
      @held = x
      h = 0
      game_loop do
        @held = 5
        h = @held
      end
    end
  end

  def test_an_instance_variable_set_back_under_a_test_the_game_makes
    agrees("@n = 0 if reset, then @n += 1", reads: %i[m], passes: 3) do
      counter = AnswerReset.new
      k = 0
      m = 0
      game_loop do
        k += 1
        counter.step(k == 100)
        m = counter.n
      end
    end
  end

  def test_an_instance_variable_set_back_in_a_routine_nothing_calls
    agrees("@n = 0 in a func never called, @n += 1 in the loop", reads: %i[m], passes: 3) do
      setter = AnswerSetter.new
      m = 0
      func(:answer_setter_reset) { setter.reset }
      game_loop do
        setter.step
        m = setter.n
      end
    end
  end

  # The set comes before the read in one routine, but under a test the game makes: Ruby's number
  # after it is the one only some passes give.
  def test_a_number_set_outright_by_its_own_method_under_a_game_test_then_read
    agrees("r.reset if k == 2, then m = r.n", reads: %i[k m]) do
      r = AnswerResetOutright.new
      k = 0
      m = 0
      game_loop do
        k += 1
        r.reset if k == 2
        m = r.n
      end
    end
  end

  def test_a_number_read_then_set_outright_by_its_own_method_under_a_game_test
    agrees("m = r.n, then r.reset if k == 2", reads: %i[k m]) do
      r = AnswerResetOutright.new
      k = 0
      m = 0
      game_loop do
        k += 1
        m = r.n
        r.reset if k == 2
      end
    end
  end

  # `@lives = nil` to start: the loop counting it down is read before the routine that gives it
  # its number.
  def test_lives_that_start_as_nothing_counted_down_before_their_number
    agrees("@lives -= 1 while @lives holds nil", reads: %i[m k]) do
      lives = AnswerLives.new
      m = 0
      k = 0
      func(:answer_lives_start) { lives.start }
      game_loop do
        k += 1
        call :answer_lives_start if k == 1
        lives.lose
        m = lives.lives
      end
    end
  end

  # ...and with the routine giving the number read first, in another routine than the count.
  def test_lives_given_a_number_in_one_routine_and_counted_in_another
    agrees("start in one func, lose and read in another", reads: %i[m k]) do
      lives = AnswerLives.new
      m = 0
      k = 0
      func(:answer_lives_begin) { lives.start }
      func(:answer_lives_tick) do
        lives.lose
        m = lives.lives
      end
      game_loop do
        k += 1
        call :answer_lives_begin if k == 1
        call :answer_lives_tick
      end
    end
  end

  # --- objects made in code that runs every frame ---

  # Ruby makes a fresh counter on every pass; the game would keep one.
  def test_a_changing_object_made_in_the_game_loop
    agrees("c = AnswerCounter.new in game_loop", reads: %i[m]) do
      m = 0
      game_loop do
        c = AnswerCounter.new
        c.bump
        m = c.n
      end
    end
  end

  def test_a_changing_object_made_in_a_routine
    agrees("c = AnswerCounter.new in a func", reads: %i[m]) do
      m = 0
      func(:answer_fresh_counter) do
        c = AnswerCounter.new
        c.bump
        m = c.n
      end
      game_loop { call :answer_fresh_counter }
    end
  end

  def test_a_changing_object_made_in_a_scene_is_refused
    refused("c = AnswerCounter.new in a scene", /`call\ :answer_counting`\ names\ a\ scene,\ and\ a\ scene\ runs\ only\ from\ a\ dispatch\ that\ picks\ scenes/) do
      m = 0
      scene(:answer_counting) do
        c = AnswerCounter.new
        c.bump
        m = c.n
      end
      game_loop { call :answer_counting }
    end
  end

  # An object made in a routine whose `initialize` makes an Array is made, and its Array filled,
  # again on every pass in Ruby.
  def test_an_object_filling_its_own_array_made_in_the_game_loop_is_refused
    refused("AnswerFilled.new in game_loop", /An\ object\ made\ as\ the\ game\ plays\ that\ holds\ an\ Array\ made\ in\ per\-frame\ code\ that\ the\ game\ changes\ cannot\ run\ on\ the\ console\ yet/) do
      m = 0
      game_loop do
        filled = AnswerFilled.new
        m = filled.count
      end
    end
  end

  # A part's method a game loop calls, summing over the part's Array of Structs: the sum starts
  # afresh on every call, and adds every thing, as Ruby's does.
  def test_a_local_summed_over_a_walk_in_a_parts_method
    agrees("sum = 0; @points.each { sum += ... }; sum, in a method", reads: %i[m], passes: 2) do
      filled = AnswerFilled.new
      m = 0
      game_loop { m = filled.total_x }
    end
  end

  # The same lines over a Ruby Array of the class's own stay Ruby's planning, worked out while
  # building.
  def test_a_local_summed_over_a_ruby_array_in_a_parts_method
    agrees("sum = 0; WEIGHTS.each { sum += ... }; sum, in a method", reads: %i[m], passes: 2) do
      filled = AnswerFilled.new
      m = 0
      game_loop { m = filled.weight + filled.total_x }
    end
  end

  # The same sum over a walk through the part's own reader, or a local holding the Array: the
  # build reads either before the walk runs, so the sum agrees.
  def test_a_local_summed_over_a_walk_through_a_reader
    agrees("points.each { sum += ... }, in a method", reads: %i[m], passes: 2) do
      filled = AnswerFilled.new
      m = 0
      game_loop { m = filled.total_x_by_reader }
    end
  end

  def test_a_local_summed_over_a_walk_through_a_local
    agrees("walked = @points; walked.each { sum += ... }, in a method", reads: %i[m], passes: 2) do
      filled = AnswerFilled.new
      m = 0
      game_loop { m = filled.total_x_by_local }
    end
  end

  # Through a lambda handed with `&`, or a helper that yields, the build cannot tell what is
  # walked before it runs. A game walk would leave one item's number, so it is refused.

  def test_a_local_summed_by_a_lambda_over_a_walk
    agrees("@points.each(&add), add changing sum, in a method", reads: %i[m]) do
      filled = AnswerFilled.new
      m = 0
      game_loop { m = filled.total_x_by_lambda }
    end
  end

  def test_a_local_summed_through_a_helper_that_yields_agrees
    agrees("each_point { sum += ... }, in a method", reads: %i[m]) do
      filled = AnswerFilled.new
      m = 0
      game_loop { m = filled.total_x_by_helper }
    end
  end

  # `@counter ||= ...` makes it the first time the line runs and keeps it after, in Ruby too.
  def test_a_changing_object_kept_with_or_equals_in_the_game_loop
    agrees("@counter ||= AnswerCounter.new", reads: %i[m], passes: 3) do
      m = 0
      game_loop do
        @counter ||= AnswerCounter.new
        @counter.bump
        m = @counter.n
      end
    end
  end

  # A method that makes the part, under `||=`: Ruby runs the right side once and keeps what it
  # hands back, as for `.new`, however many calls down the part is made.
  def test_a_changing_object_kept_from_a_class_method_in_a_scene
    agrees("@counter ||= AnswerCounters.make in a scene", reads: %i[m n], passes: 3) do
      m = n = 0
      mode = :answer_kept_made
      scene(:answer_kept_made) do
        @counter ||= AnswerCounters.make
        @deep ||= AnswerCounters.make_deep
        m = @counter.bump
        n = @deep.bump
        mode = :answer_kept_made
      end
      game_loop { call mode }
    end
  end

  def test_a_changing_object_kept_from_another_objects_method_in_a_scene
    agrees("@bought ||= shop.fresh in a scene", reads: %i[m], passes: 3) do
      shop = AnswerCounterShop.new(AnswerCounter.new)
      m = 0
      mode = :answer_kept_bought
      scene(:answer_kept_bought) do
        @bought ||= shop.fresh
        m = @bought.bump
        mode = :answer_kept_bought
      end
      game_loop { call mode }
    end
  end

  # Handed back a counter made above the game loop, `@held` is that counter: a bump through
  # either is a bump of the one counter.
  def test_an_object_kept_from_a_method_handing_back_one_made_above
    agrees("@held ||= shop.shared in a scene", reads: %i[m n], passes: 3) do
      shared = AnswerCounter.new
      shop = AnswerCounterShop.new(shared)
      m = n = 0
      mode = :answer_kept_shared
      scene(:answer_kept_shared) do
        @held ||= shop.shared
        @held.bump
        shared.bump
        m = shared.n
        n = @held.n
        mode = :answer_kept_shared
      end
      game_loop { call mode }
    end
  end

  def test_a_counter_a_method_makes_in_a_scene_is_new_each_pass
    agrees("c = AnswerCounters.make in a scene", reads: %i[m], passes: 5) do
      m = 0
      scene(:answer_made_unkept) do
        c = AnswerCounters.make
        m = c.bump
      end
      mode = :answer_made_unkept
      game_loop { call mode }
    end
  end

  # Handed back nil, `||=` keeps nothing, so Ruby runs the right side again on the next pass,
  # making a new counter each time.
  def test_an_object_made_under_or_equals_that_hands_back_nil_is_made_each_pass
    agrees("@lost ||= shop.lost in a scene", reads: %i[m], passes: 5) do
      shop = AnswerCounterShop.new(AnswerCounter.new)
      m = 0
      scene(:answer_kept_nothing) do
        @lost ||= shop.lost
        m += 1
      end
      mode = :answer_kept_nothing
      game_loop { call mode }
    end
  end

  # Two lines keeping different parts in one name: which runs first decides what Ruby keeps.
  def test_two_methods_kept_in_one_name_keep_the_one_that_ran_first
    agrees("@either ||= AnswerCounters.make or shop.fresh", reads: %i[m], passes: 5) do
      shop = AnswerCounterShop.new(AnswerCounter.new)
      m = 0
      scene(:answer_kept_twice) do
        if pressed(:a)
          @either ||= AnswerCounters.make
        else
          @either ||= shop.fresh
        end
        m = @either.bump
      end
      mode = :answer_kept_twice
      game_loop { call mode }
    end
  end

  # Ruby runs the right side of `||=` once, so a method there that adds to another part's plain
  # Array adds to it once, while building, as a kept part's `initialize` would.
  def test_a_method_kept_with_or_equals_adds_to_another_objects_array_once
    agrees("@loaded ||= AnswerQueueing.load_two(queue) in a scene", reads: %i[m n], passes: 3) do
      queue = AnswerQueue.new
      m = n = 0
      mode = :answer_kept_loads
      scene(:answer_kept_loads) do
        @loaded ||= AnswerQueueing.load_two(queue)
        m = queue.size
        n = @loaded
        mode = :answer_kept_loads
      end
      game_loop { call mode }
    end
  end

  # Not kept, the same method adds to the Array again on every pass in Ruby.
  def test_a_method_adding_to_another_objects_array_on_every_pass
    agrees("AnswerQueueing.load_two(queue) in a scene", reads: %i[m n], passes: 3) do
      queue = AnswerQueue.new
      m = n = 0
      mode = :answer_unkept_loads
      scene(:answer_unkept_loads) do
        m = AnswerQueueing.load_two(queue)
        n = queue.size
        mode = :answer_unkept_loads
      end
      game_loop { call mode }
    end
  end

  # Handed back nil, `||=` keeps nothing, and Ruby runs the right side again on the next pass.
  def test_a_method_under_or_equals_handing_back_nil_after_adding_to_an_array
    agrees("@lost_loads ||= AnswerQueueing.load_lost(queue) in a scene", reads: %i[n], passes: 3) do
      queue = AnswerQueue.new
      n = 0
      mode = :answer_lost_loads
      scene(:answer_lost_loads) do
        @lost_loads ||= AnswerQueueing.load_lost(queue)
        n = queue.size
        mode = :answer_lost_loads
      end
      game_loop { call mode }
    end
  end

  # Not kept, the count goes up on every pass in Ruby, so the screen's routine is a different Symbol
  # each pass, a pick among the routine names, and names none of them after the first. Nothing calls
  # it.
  def test_a_number_another_part_changes_on_every_pass_makes_a_name_of_none
    agrees("AnswerDrainedScreen.new(drains) in a scene", reads: %i[n], passes: 4) do
      drains = AnswerDrains.new
      n = 0
      func(:answer_drain1) { n += 100 }
      mode = :answer_unkept_drain
      scene(:answer_unkept_drain) do
        AnswerDrainedScreen.new(drains)
        n = drains.drains
        mode = :answer_unkept_drain
      end
      game_loop { call mode }
    end
  end

  # Handed back nil, `||=` keeps nothing, and Ruby makes a screen again on the next pass.
  def test_a_number_changed_in_a_right_side_handing_back_nil_makes_a_name_of_none
    agrees("@lost_screen ||= AnswerDrainedScreen.lost(drains) in a scene", reads: %i[n], passes: 4) do
      drains = AnswerDrains.new
      n = 0
      func(:answer_drain1) { n += 100 }
      mode = :answer_lost_drain
      scene(:answer_lost_drain) do
        @lost_screen ||= AnswerDrainedScreen.lost(drains)
        n = drains.drains
        mode = :answer_lost_drain
      end
      game_loop { call mode }
    end
  end

  def test_an_object_that_never_changes_made_in_the_game_loop
    agrees("AnswerSpot.new(8).left in game_loop", reads: %i[m], passes: 2) do
      m = 0
      game_loop do
        spot = AnswerSpot.new(8)
        m = spot.left
      end
    end
  end

  # The keeper is made again on every pass, so in Ruby its `@inner ||=` makes a new counter each time.
  def test_an_object_keeping_a_changing_object_made_in_the_game_loop
    agrees("AnswerKeeper.new.bump in game_loop", reads: %i[m]) do
      m = 0
      game_loop do
        keeper = AnswerKeeper.new
        m = keeper.bump
      end
    end
  end

  def test_an_object_handing_out_a_kept_changing_object_made_in_the_game_loop_is_refused
    refused("AnswerLazyKeeper.new(1).counter in game_loop", /`@counter\ \|\|=`\ in\ a\ method\ of\ an\ AnswerLazyKeeper\ made\ as\ the\ game\ plays,\ which\ its\ `initialize`\ does\ not\ set,\ cannot\ run\ on\ the\ console\ yet/) do
      m = 0
      game_loop do
        keeper = AnswerLazyKeeper.new(1)
        m = keeper.counter.bump
      end
    end
  end

  # Kept itself, the keeper keeps its counter too, in Ruby as in the game.
  def test_an_object_keeping_a_changing_object_kept_with_or_equals
    agrees("@keeper ||= AnswerKeeper.new", reads: %i[m n], passes: 3) do
      m = n = 0
      game_loop do
        @keeper ||= AnswerKeeper.new
        @lazy ||= AnswerLazyKeeper.new(1)
        m = @keeper.bump
        n = @lazy.counter.bump
      end
    end
  end

  # Made once, the kept object hands its block over once in Ruby. Handing a block to `hooks`, an
  # object the once did not make, makes the once run as the game plays (OnceAllowList), and a block
  # cannot be handed on while the game plays: refused, with where else to make the part.
  def test_an_object_kept_with_or_equals_hands_another_a_block_as_it_is_made
    refused("@hooked ||= AnswerHooked.new(hooks)", /A `once` or `\|\|=` that changes an object it did not make, and hands a block to another object, is not built.*hands `after` a block.*To fix this, make the part in a scene class's `initialize`, or above `game_loop`, and hand the block there/m) do
      hooks = AnswerHooks.new
      m = 0
      game_loop do
        @hooked ||= AnswerHooked.new(hooks)
        hooks.run
        m = @hooked.n
      end
    end
  end

  # Handed over on every pass, the block would go in again each time in Ruby.
  def test_a_block_handed_to_another_object_on_every_pass_is_refused
    refused("hooks.after { } in game_loop", /`asked`,\ a\ method's\ block,\ kept\ or\ handed\ on\ as\ a\ value,\ cannot\ run\ on\ the\ console\ yet/) do
      hooks = AnswerHooks.new
      m = 0
      game_loop do
        hooks.after { m += 1 }
      end
    end
  end

  # Names filled while setting up and never changed by game code stay Ruby's, so Ruby answers a
  # question on them while building.
  def test_names_noted_while_setting_up_are_asked_as_ruby
    agrees("@used |= names, then @used.intersect?(AIMS)", reads: %i[m], passes: 3) do
      noted = AnswerNoted.new([%i[walk move_to], %i[wait]])
      m = 0
      game_loop { m = noted.reach }
    end
  end

  # Changed by game code, names the class does not name stay Ruby's, and the game would not see it.
  def test_names_switched_by_game_code
    agrees("@states[0] = :open or :shut in a method", reads: %i[m]) do
      switched = AnswerSwitchedNames.new
      m = 0
      game_loop { m = switched.flip }
    end
  end

  def test_names_named_and_switched_by_game_code
    agrees("game_variables :states, @states[0] = :open in a method", reads: %i[m], passes: 3) do
      switched = AnswerNamedSwitchedNames.new
      m = 0
      game_loop { m = switched.flip }
    end
  end

  def test_names_grown_by_game_code_are_refused
    refused("@used |= %i[run] in a method", /`\|`\ on\ an\ Array\ that\ the\ game\ changes,\ written\ this\ way,\ cannot\ run\ on\ the\ console\ yet/) do
      grown = AnswerGrownNames.new
      m = 0
      game_loop { m = grown.grow }
    end
  end

  def test_an_object_keeping_a_changing_object_made_above_the_game_loop
    agrees("AnswerKeeper.new above game_loop", reads: %i[m n], passes: 3) do
      keeper = AnswerKeeper.new
      lazy = AnswerLazyKeeper.new(1)
      m = n = 0
      game_loop do
        m = keeper.bump
        n = lazy.counter.bump
      end
    end
  end

  # Which `||=` runs first decides what `@counter` holds in Ruby; the game cannot follow that.
  def test_one_instance_variable_kept_as_different_objects_in_two_routines
    agrees("@counter ||= two classes in two funcs", reads: %i[m k passes]) do
      m = k = passes = 0
      func(:answer_keeps_counter) { m = (@counter ||= AnswerCounter.new).bump }
      func(:answer_keeps_tall_counter) { k = (@counter ||= AnswerTallCounter.new).bump }
      game_loop do
        passes += 1
        call :answer_keeps_tall_counter
        call :answer_keeps_counter if passes > 1
      end
    end
  end

  def test_one_instance_variable_kept_as_the_same_object_in_two_routines
    agrees("@counter ||= one class in two funcs", reads: %i[m k], passes: 3) do
      m = k = passes = 0
      func(:answer_keeps_counter_first) { m = (@counter ||= AnswerCounter.new).bump }
      func(:answer_keeps_counter_second) { k = (@counter ||= AnswerCounter.new).bump }
      game_loop do
        passes += 1
        call :answer_keeps_counter_second
        call :answer_keeps_counter_first if passes > 1
      end
    end
  end

  # A local from above the loop keeps what `||=` gave it, in Ruby too.
  def test_a_changing_object_kept_in_a_local_from_above_the_game_loop
    agrees("c = nil above, c ||= AnswerCounter.new in game_loop", reads: %i[m], passes: 3) do
      m = 0
      c = nil
      game_loop do
        c ||= AnswerCounter.new
        m = c.bump
      end
    end
  end

  # Set back to nil in the loop, Ruby makes a new counter on the next pass.
  def test_a_changing_object_kept_in_a_local_the_game_loop_sets_again
    agrees("c ||= AnswerCounter.new; c = nil in game_loop", reads: %i[m]) do
      m = 0
      c = nil
      game_loop do
        c ||= AnswerCounter.new
        m = c.bump
        c = nil if m == 2
      end
    end
  end

  # A local the loop sets itself is new on every pass.
  def test_a_changing_object_kept_in_a_local_of_the_game_loop
    agrees("c = nil; c ||= AnswerCounter.new in game_loop", reads: %i[m]) do
      m = 0
      game_loop do
        c = nil
        c ||= AnswerCounter.new
        m = c.bump
      end
    end
  end

  def test_a_fraction_floored_in_its_class
    agrees("@x.floor after @x += 0.5", reads: %i[w], passes: 3) do
      fraction = AnswerFraction.new
      w = 0
      game_loop do
        fraction.step
        w = fraction.whole
      end
    end
  end

  def test_a_number_whole_at_first_and_a_fraction_later_handed_to_a_drawing_verb
    agrees("draw_rect_at x after x += 0.5", reads: %i[x], passes: 4) do
      screen :bitmap
      x = 1
      game_loop do
        draw_rect_at x, 2, 4, 4, :red
        x += 0.5
      end
    end
  end

  def test_a_number_asked_a_verb_a_game_number_does_not_answer_is_built
    agrees("a.gcd(4)", reads: %i[m], passes: 4) do
      a = 3
      m = 0
      game_loop do
        a += 1
        m = a.gcd(4)
      end
    end
    refused("f.floor(1)", /`floor` with a number of digits/) do
      f = 0.5
      m = 0
      game_loop do
        f += 0.25
        m = f.floor(1)
      end
    end
  end

  def test_an_object_of_a_class_with_no_name
    agrees("Class.new(AnswerTicker)", reads: %i[a], passes: 3) do
      ticker = Class.new(AnswerTicker).new
      a = 0
      game_loop do
        a = ticker.shown
        ticker.tick
      end
    end
  end

  def test_setting_up_runs_once
    agrees("a part counting itself made", reads: %i[i h], passes: 3) do
      named = AnswerNamed.new(AnswerMadeCount.new)
      i = h = 0
      game_loop do
        named.hit
        i = named.id
        h = named.hits
      end
    end
  end

  # An Array of Structs made outside the game's block, walked by game code that changes their
  # fields: each Struct's numbers are the game's, starting from Ruby's, as a single Struct made
  # there is. The Array itself stays Ruby's, so a game built twice starts each build from Ruby's.
  def test_an_array_of_structs_made_outside_the_game_walked
    ruby = ruby_answers(3, %i[n], &walked_outside_dots(made_with_no_game { [AnswerPoint.new(3, 0, 0)] }))
    game = walked_outside_dots(made_with_no_game { [AnswerPoint.new(3, 0, 0)] })
    first = game_player.run(built_program(&game), frames: 3)[:n]
    second = game_player.run(built_program(&game), frames: 3)[:n]

    assert_equal [ruby[:n], ruby[:n]], [first, second]
  end

  # A part made outside the game's block, as one kept in a constant of a game file is, and the game
  # built twice, as a build for two consoles does: each build plays it from where Ruby left it.
  def test_a_part_made_outside_the_game_built_twice
    # Made with no game, as above the game block: a builder an earlier test made by hand on this
    # worker's thread may still be current, and would take the part for one of its game's.
    ticker = made_with_no_game { AnswerTicker.new }
    game = proc do
      a = 0
      game_loop do
        a = ticker.shown
        ticker.tick
      end
    end

    first = game_player.run(built_program(&game), frames: 3)[:a]
    second = game_player.run(built_program(&game), frames: 3)[:a]

    assert_equal [20, 20], [first, second]
  end

  # A part made outside the game's block, whose Array or Hash game code changes: Ruby made it while
  # no game was being built, so the game has no place of its own for those numbers. Refused at the
  # line of game code, saying where to make the part, whether its class or a reader changes it.
  def test_a_part_made_outside_the_game_whose_array_changes
    scores = made_with_no_game { AnswerScores.new }
    agrees("scores.scores[1] += 1, made outside", reads: %i[n]) do
      n = 0
      game_loop do
        scores.scores[1] += 1
        n = scores.scores[1]
      end
    end
    tallies = made_with_no_game { AnswerTallies.new }
    agrees("tallies.counts[at] += 1, made outside", reads: %i[n at]) do
      n = at = 0
      game_loop do
        at = (at + 1) % 3
        tallies.counts[at] += 1
        n = tallies.counts[0]
      end
    end
    slots = made_with_no_game { AnswerSlots.new }
    agrees("slots.bump(at), made outside", reads: %i[n at]) do
      n = at = 0
      game_loop do
        at = (at + 1) % 3
        slots.bump(at)
        n = slots.first
      end
    end
    tally = made_with_no_game { AnswerTally.new }
    agrees("tally.count on a Hash, made outside", reads: %i[n]) do
      n = 0
      game_loop do
        tally.count
        n = tally.left
      end
    end
    flock = made_with_no_game { AnswerFlock.new }
    agrees("flock.add in the loop, made outside", reads: %i[n]) do
      n = 0
      game_loop do
        flock.add(1) if flock.dots.size < 4
        n = flock.dots.size
      end
    end
  end

  # A build stopped by an error part way through game code leaves no builder recording: plain Ruby
  # run after it answers as Ruby does.
  #
  # An earlier test on this thread can leave a builder it made by hand current, stopped inside its
  # game loop, so the test starts from no game being built (#made_with_no_game).
  def test_plain_ruby_after_a_build_that_failed
    ticker = made_with_no_game do
      assert_raises(ArgumentError) do
        built_program do
          3.times { |k| raise ArgumentError, "stopped inside a game test" if k == 2 }
          game_loop { nil }
        end
      end
      AnswerTicker.new.tap { |made| 3.times { made.tick } }
    end

    assert_equal 30, ticker.shown
  end

  # Two lamps, the second switched first: the compiler names a number the game changes after the
  # local that holds its object and the field (`second_lit`), so the name does not move when another
  # lamp is made. The first lamp's number is never changed, so it is no variable.
  def test_objects_of_one_class_are_named_by_their_locals
    player = game_player.run(built_program do
      first = AnswerLamp.new
      second = AnswerLamp.new
      game_loop do
        second.switch
        first.lit
      end
    end, frames: 1)

    assert_equal 1, player[:second_lit]
    refute player.var?(:first_lit)
  end

  # The same for two Structs: each field is named after its local, whichever is changed first.
  def test_structs_of_one_class_are_named_by_their_locals
    player = game_player.run(built_program do
      first = AnswerPoint.new(1, 0, 0)
      second = AnswerPoint.new(5, 0, 0)
      game_loop do
        second.x += 1
        first.x += 2
      end
    end, frames: 1)

    assert_equal [3, 6], [player[:first_x], player[:second_x]]
  end

  def test_swap
    agrees("a, b = b, a", reads: %i[a b], passes: 3) do
      a = 3
      b = 7
      game_loop { a, b = b, a }
    end
  end

  def test_succ_and_pred
    agrees("succ and pred", reads: %i[m n], passes: 3) do
      a = -2
      m = n = 0
      game_loop do
        a += 1
        m = a.succ
        n = a.pred
      end
    end
  end

  def test_fraction_to_whole
    agrees("to_i on a fraction", reads: %i[m]) do
      f = 1.5
      m = 0
      game_loop do
        f += 0.25
        m = f.to_i
      end
    end
  end

  def test_floor_division_of_a_negative_number
    agrees("-7 / 2", reads: %i[m n]) do
      a = -7
      m = n = 0
      game_loop do
        a += 0 if pressed(:a)
        m = a / 2
        n = a % 2
      end
    end
  end

  def test_rounding_a_fraction
    # From 1.5 down by 0.75 a pass: 0.75, 0.0, -0.75, -1.5, -2.25, -3.0, so each sum takes in
    # halves, negatives and whole numbers, and round meets -1.5 (away from zero, -2).
    agrees("floor, ceil, round and truncate on a fraction", reads: %i[m n o p], passes: 6) do
      f = 1.5
      m = n = o = p = 0
      game_loop do
        f -= 0.75
        m += f.floor * 100 + 1000
        n += f.ceil * 100 + 1000
        o += f.round * 100 + 1000
        p += f.truncate * 100 + 1000
      end
    end
  end

  def test_rounding_a_whole_number
    agrees("floor, ceil, round, truncate on a whole number", reads: %i[m], passes: 2) do
      a = -3
      m = 0
      game_loop do
        a += 1
        m = a.floor + a.ceil + a.round + a.truncate
      end
    end
  end

  def test_power_and_divmod
    agrees("** and divmod", reads: %i[m n o q r s t], passes: 4) do
      a = -9
      m = n = o = q = r = s = t = 0
      game_loop do
        a += 4
        m = a**2
        n = a**3
        o = a.pow(0)
        q, r = a.divmod(4)
        s, t = a.divmod(-3)
      end
    end
  end

  def test_a_power_the_game_works_out_is_refused
    refused("2**a", /power/) do
      a = 3
      m = 0
      game_loop do
        a += 1
        m = 2**a
      end
    end
    refused("a**b", /power/) do
      a = 3
      b = 2
      m = 0
      game_loop do
        b += 1
        m = a**b
      end
    end
  end

  # --- loops with break and next ---

  def test_while_with_a_test_that_changes_a_number
    agrees("while (calls += 1) < lim with break", reads: %i[calls i]) do
      calls = 0
      i = 0
      lim = 100
      game_loop do
        calls = 0
        i = 0
        while (calls += 1) < lim
          i += 1
          break if i == 3
        end
        lim += 0 if pressed(:a)
      end
    end
  end

  def test_break_on_one_side_of_an_if
    agrees("break in if, else counts", reads: %i[y z i]) do
      n = 10
      i = y = z = 0
      game_loop do
        i = y = z = 0
        while i < n
          i += 1
          if i == 3
            break
          else
            y += 1
          end
          z += 1
        end
      end
    end
  end

  def test_next_in_an_elsif_chain
    agrees("next in elsif", reads: %i[a b c]) do
      n = 6
      i = a = b = c = 0
      game_loop do
        i = a = b = c = 0
        while i < n
          i += 1
          if i == 2
            a += 1
          elsif i % 3 == 0
            next
          else
            b += 1
          end
          c += 1
        end
      end
    end
  end

  def test_break_in_a_case
    agrees("break in case", reads: %i[i s]) do
      n = 10
      i = s = 0
      game_loop do
        i = s = 0
        while i < n
          i += 1
          case i
          when 4 then break
          end
          s += 1
        end
      end
    end
  end

  def test_next_and_break_in_nested_loops
    agrees("outer next, inner break", reads: %i[outer inner tail]) do
      n = 4
      o = outer = inner = tail = 0
      game_loop do
        o = outer = inner = tail = 0
        while o < n
          o += 1
          next if o == 2

          outer += 1
          k = 0
          while k < n
            k += 1
            break if k == 2

            inner += 1
          end
          next if o == 3

          tail += 1
        end
      end
    end
  end

  def test_loop_do_with_break
    agrees("loop do with break", reads: %i[x pre]) do
      g = 5
      x = pre = 0
      game_loop do
        x = pre = 0
        loop do
          pre += 1
          x += 1
          break if x > g
        end
      end
    end
  end

  # --- a `loop do` that adds objects to an Array until a `break` ---
  #
  # A build learns that an empty Array holds objects only for the next one, and takes its size as
  # nought until then, so in that build no `break` on the size comes.

  def test_a_loop_that_adds_structs_and_breaks_last
    agrees("loop do shots << ...; break if shots.size == 4 end", reads: %i[n last]) do
      shots = []
      n = last = 0
      game_loop do
        shots.clear
        loop do
          shots << AnswerPlain.new(shots.size, 1)
          break if shots.size == 4
        end
        n += shots.size
        last = shots.last.x
      end
    end
  end

  def test_a_loop_that_adds_structs_and_breaks_first
    agrees("loop do break if shots.size == 4; shots << ... end", reads: %i[n], passes: 3) do
      shots = []
      n = 0
      game_loop do
        loop do
          break if shots.size == 4

          shots << AnswerPlain.new(shots.size, 1)
        end
        n += shots.sum(&:x)
      end
    end
  end

  def test_a_loop_that_adds_structs_and_breaks_in_the_middle
    agrees("loop do shots << ...; break if ...; k += 1 end", reads: %i[n k]) do
      shots = []
      n = k = 0
      game_loop do
        shots.clear
        loop do
          shots << AnswerPlain.new(k, 1)
          break if shots.size == 4

          k += 1
        end
        n = shots.sum(&:x)
      end
    end
  end

  def test_a_loop_that_adds_structs_with_two_breaks
    agrees("loop do break if ...; shots << ...; break if ... end", reads: %i[n], passes: 4) do
      shots = []
      n = most = 0
      game_loop do
        most += 1
        shots.clear
        loop do
          break if shots.size == 3

          shots << AnswerPlain.new(shots.size, 1)
          break if shots.size == most
        end
        n = (n * 10) + shots.size
      end
    end
  end

  def test_a_loop_that_adds_objects_of_a_class
    agrees("loop do holders << AnswerHolder.new(...); break if ... end", reads: %i[n]) do
      holders = []
      n = 0
      game_loop do
        holders.clear
        loop do
          holders << AnswerHolder.new(holders.size + n)
          break if holders.size == 4
        end
        n += holders.sum(&:held)
      end
    end
  end

  def test_a_loop_in_a_method_that_adds_structs
    agrees("a method's loop do, left by break and by return", reads: %i[n free], rooms: { AnswerPlain => 16 }) do
      magazine = AnswerMagazine.new
      n = free = 0
      game_loop do
        magazine.refill
        n += magazine.shots.sum(&:x)
        free += magazine.fill_last_place
      end
    end
  end

  def test_a_loop_in_a_func_that_adds_structs
    agrees("a func's loop do", reads: %i[n]) do
      shots = []
      n = 0
      func(:refill) do
        shots.clear
        loop do
          shots << AnswerPlain.new(shots.size, 1)
          break if shots.size == 4
        end
      end
      game_loop do
        call :refill
        n += shots.sum(&:x)
      end
    end
  end

  # The routine is walked after the loop that calls it, so the first build does not know in the loop
  # that it adds to the Array, objects or numbers.
  def test_a_loop_whose_routine_adds_to_the_array
    agrees("loop do call :add; break if shots.size == 4 end", reads: %i[n]) do
      shots = []
      n = 0
      func(:add) { shots << AnswerPlain.new(shots.size, 1) }
      game_loop do
        shots.clear
        loop do
          call :add
          break if shots.size == 4
        end
        n += shots.sum(&:x)
      end
    end
    agrees("loop do call :add; break if places.size == 4 end", reads: %i[n]) do
      places = []
      n = 0
      func(:add) { places << 3 }
      game_loop do
        places.clear
        loop do
          call :add
          break if places.size == 4
        end
        n += places.sum
      end
    end
  end

  def test_loops_inside_a_loop_that_add_structs
    agrees("loop do loop do shots << ... end end", reads: %i[n rounds], rooms: { AnswerPlain => 16 }) do
      shots = []
      n = rounds = 0
      game_loop do
        shots.clear
        loop do
          loop do
            shots << AnswerPlain.new(shots.size, 1)
            break if shots.size == 3 || shots.size == 6
          end
          rounds += 1
          break if shots.size == 6
        end
        n += shots.sum(&:x)
      end
    end
  end

  # A long `loop do` that the build knows the rounds of is written out, since a line in it can need
  # its round's number while building, as the name of a routine does.
  def test_a_long_loop_that_calls_a_routine_named_by_its_round
    agrees('loop do call :"step_#{i % 2}"; ... break if i == 100 end', reads: %i[n]) do
      n = 0
      func(:step_0) { n += 1 }
      func(:step_1) { n += 3 }
      game_loop do
        i = 0
        loop do
          call :"step_#{i % 2}"
          i += 1
          break if i == 100
        end
      end
    end
  end

  # A build that leaves a long `loop do` to the game notes what it picks as picked while the game
  # plays, and no later build can take the note back. So each of these is written out.
  def test_a_loop_of_known_rounds_past_the_most_written_out_calls_lambdas_that_objects_hold
    agrees("loop do holders[i].held.call; break if i == 65 end", reads: %i[n]) do
      n = 0
      holders = Array.new(100) { |at| AnswerHolder.new(at.even? ? -> { n += 1 } : -> { n += 2 }) }
      game_loop do
        i = 0
        loop do
          holders[i].held.call
          i += 1
          break if i == 65
        end
      end
    end
  end

  # A Hash the build knows changes in place, so the local that holds it is the same object while it
  # counts the rounds.
  def test_a_long_loop_that_counts_in_a_hash
    agrees("loop do holders[h[:i]].held.call; h[:i] += 1; break if h[:i] == 100 end", reads: %i[n]) do
      n = 0
      holders = Array.new(100) { |at| AnswerHolder.new(at.even? ? -> { n += 1 } : -> { n += 2 }) }
      game_loop do
        h = { i: 0 }
        loop do
          holders[h[:i]].held.call
          h[:i] += 1
          break if h[:i] == 100
        end
      end
    end
  end

  def test_a_long_loop_that_counts_in_a_hash_inside_an_array_and_a_hash
    agrees("loop do h[:rows][0][:i] += 1; break if it is 100 end", reads: %i[n]) do
      n = 0
      holders = Array.new(100) { |at| AnswerHolder.new(at.even? ? -> { n += 1 } : -> { n += 2 }) }
      game_loop do
        h = { rows: [{ i: 0 }] }
        loop do
          holders[h[:rows][0][:i]].held.call
          h[:rows][0][:i] += 1
          break if h[:rows][0][:i] == 100
        end
      end
    end
  end

  def test_a_while_of_many_rounds_met_again_with_few
    agrees("a lambda's while run for 100 rounds, then for 6", reads: %i[n], passes: 3) do
      shots = []
      n = 0
      holders = Array.new(100) { |at| AnswerHolder.new(at.even? ? -> { n += 1 } : -> { n += 2 }) }
      run = lambda do |rounds|
        i = 0
        while i < rounds
          n += 1
          holders[i].held.call if rounds < 10
          i += 1
        end
      end
      game_loop do
        shots.clear
        shots << AnswerPlain.new(1, 1)
        run.call(100)
        run.call(6)
        n += shots.size
      end
    end
  end

  # An add of a thing drawn as a sprite records nothing in the first build, so no line said that the
  # game runs the loop.
  def test_a_loop_that_adds_things_drawn_as_sprites
    agrees("loop do squares << AnswerDrawn.new(...); break if ... end", reads: %i[n]) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      squares = Array.new(capacity: 4)
      n = 0
      game_loop do
        squares.clear
        loop do
          squares << AnswerDrawn.new(squares.size * 8, 8, 1)
          break if squares.size == 4
        end
        squares.each { |square| n += square.x }
      end
    end
  end

  # An Array that a pass makes cannot hold objects. The refusal says where to make the Array, and
  # test_a_loop_that_adds_structs_and_breaks_last plays the game it asks for.
  def test_a_loop_that_adds_structs_to_an_array_the_pass_makes_is_refused
    refused("shots = [] in game_loop, then loop do shots << ... end", /make the Array above `game_loop`.*`clear`/) do
      n = 0
      game_loop do
        shots = []
        loop do
          shots << AnswerPlain.new(1, 1)
          break if shots.size == 4
        end
        n = shots.size
      end
    end
  end

  def test_while_true_that_counts_up_and_leaves
    agrees("while true with a counter and break", reads: %i[m t], passes: 6) do
      s = m = t = 0
      game_loop do
        s = (s + 1) % 5
        t = 0
        while true
          break if t > s

          t += 1
        end
        m += t
      end
    end
    agrees("return out of while true", reads: %i[m], passes: 6) do
      def self.climb(x)
        t = 0
        while true
          return t if t * t > x

          t += 1
        end
      end
      s = m = 0
      game_loop do
        s = (s + 1) % 5
        m += climb(s)
      end
    end
  end

  def test_for_over_an_array_whose_size_its_body_changes
    agrees("for over an Array the body pushes to", reads: %i[n size], passes: 3) do
      xs = [3, 1, 4]
      n = size = i = 0
      game_loop do
        n = 0
        for i in xs
          xs << 2 if xs.size < 6 && i != 0
          n = (n * 3) + i
        end
        size = xs.size
        xs.pop while xs.size > 3
      end
    end
    agrees("for over an Array the body pops", reads: %i[n size], passes: 3) do
      q = [1, 2, 3, 4]
      n = size = i = 0
      game_loop do
        n = 0
        for i in q
          q.pop if i == 2
          n = (n * 5) + i
        end
        size = q.size
        q << (q.size + 1) while q.size < 4
      end
    end
    agrees("for over an Array the game keeps, the body deletes from", reads: %i[n size], passes: 3) do
      @row = [1, 2, 3, 4]
      n = size = i = s = 0
      game_loop do
        s = (s + 1) % 4
        n = 0
        for i in @row
          @row.delete_at(3) if i == s && @row.size > 3
          n = (n * 5) + i
        end
        size = @row.size
        @row << 4 if @row.size < 4
      end
    end
  end

  def test_or_and_and_assign_on_a_hash_holding_nil
    agrees("h[:a] ||= and &&= over nil and a number", reads: %i[m n], passes: 4) do
      m = n = s = 0
      game_loop do
        s += 1
        h = { a: nil, b: s }
        h[:a] ||= 5
        h[:b] ||= 9
        m = h[:a] + h[:b]
        g = { a: nil, b: s }
        g[:a] &&= 7
        g[:b] &&= 7
        n = g[:b] + (g[:a] || 1)
      end
    end
  end

  # `||=` on a Hash made in the pass, run or not by a test the game works out.
  def test_or_assign_on_a_hash_made_in_the_pass_behind_a_test
    agrees("each side of an if", reads: %i[m], passes: 6, on: COMPILER) do
      m = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        h = {a: nil, b: nil}
        if s > 2
          h[:a] ||= 4
        else
          h[:b] ||= 6
        end
        m += (h[:a] || 10) * 3 + (h[:b] || 20)
        m %= 1009
      end
    end
    agrees("one side of an if", reads: %i[m], passes: 6, on: COMPILER) do
      m = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        h = {a: nil}
        if s > 2
          h[:a] ||= 4
        else
          m += 1
        end
        m += (h[:a] || 10) * 3
        m %= 1009
      end
    end
    agrees("behind unless", reads: %i[m], passes: 6, on: COMPILER) do
      m = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        h = {a: nil}
        h[:a] ||= 4 unless s > 2
        m += (h[:a] || 10) * 3
        m %= 1009
      end
    end
    agrees("behind if", reads: %i[m], passes: 6, on: COMPILER) do
      m = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        h = {a: nil}
        h[:a] ||= 4 if s > 2
        m += (h[:a] || 10) * 3
        m %= 1009
      end
    end
    agrees("two tests", reads: %i[m], passes: 6, on: COMPILER) do
      m = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        h = {a: nil, b: nil}
        h[:a] ||= 4 if s > 2
        h[:b] ||= 6 if s < 3
        m += (h[:a] || 10) * 3 + (h[:b] || 20)
        m %= 1009
      end
    end
    agrees("read with nil?", reads: %i[m], passes: 6, on: COMPILER) do
      m = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        h = {a: nil}
        h[:a] ||= 4 if s > 2
        m += h[:a].nil? ? 3 : 8
        m %= 1009
      end
    end
    agrees("in a loop", reads: %i[m], passes: 6, on: COMPILER) do
      m = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        h = {a: nil}
        3.times do |i|
          h[:a] ||= i + 4 if i + s > 3
          m += h[:a] || 50
        end
        m %= 1009
      end
    end
    agrees("in a loop that makes the Hash again", reads: %i[m], passes: 6, on: COMPILER) do
      m = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        3.times do |i|
          h = {a: nil}
          h[:a] ||= i + 4 if i + s > 3
          m += h[:a] || 50
        end
        m %= 1009
      end
    end
    agrees("behind if, then again", reads: %i[m], passes: 6, on: COMPILER) do
      m = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        h = {a: nil}
        if s > 2
          h[:a] ||= 4
        end
        h[:a] ||= 9
        m += h[:a]
        m %= 1009
      end
    end
    agrees("in a case", reads: %i[m], passes: 6, on: COMPILER) do
      m = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        h = {a: nil, b: nil}
        case s
        when 1 then h[:a] ||= 4
        when 2 then h[:b] ||= 6
        else h[:a] ||= 7
        end
        m += (h[:a] || 10) * 3 + (h[:b] || 20)
        m %= 1009
      end
    end
    agrees("after &&", reads: %i[m], passes: 6, on: COMPILER) do
      m = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        h = {a: nil}
        s > 2 && (h[:a] ||= 4)
        m += (h[:a] || 10) * 3
        m %= 1009
      end
    end
    agrees("at a key the Hash lacks", reads: %i[m], passes: 6, on: COMPILER) do
      m = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        h = {}
        h[:a] ||= 4 if s > 2
        m += (h[:a] || 10) * 3
        m %= 1009
      end
    end
    agrees("which makes the Hash longer", reads: %i[m], passes: 6, on: COMPILER) do
      m = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        h = {b: 2}
        h[:a] ||= 4 if s > 2
        m += h.size * 3
        m %= 1009
      end
    end
    agrees("over false", reads: %i[m], passes: 6, on: COMPILER) do
      m = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        h = {a: false}
        h[:a] ||= true if s > 2
        m += h[:a] ? 1 : 2
        m %= 1009
      end
    end
  end

  # A name that holds one of several Arrays, each a copy made as the game plays: each is empty
  # where it is made.
  def test_copies_made_as_the_game_plays_in_one_name
    agrees("a sorted copy, or a cut one, in one name", reads: %i[m n], passes: 6, on: COMPILER) do
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        q = [3, s, 1]
        t = q.sort
        t = q.min(1) if s == 3
        m += t[0] + (10 * t.size)
        n += t.sum
        m %= 1009
        n %= 1009
      end
    end
    agrees("sorted copies of two Arrays in one name", reads: %i[m n], passes: 6, on: COMPILER) do
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        q = [3, s, 1]
        p = [3, s, 1, 7]
        t = q.sort
        t = p.sort if s == 3
        m += t[0] + (10 * t.size)
        n += t.sum
        m %= 1009
        n %= 1009
      end
    end
    agrees("flat_map of two Arrays in one name", reads: %i[m n], passes: 6, on: COMPILER) do
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        q = [3, s, 1]
        p = [3, s, 1, 7]
        t = q.flat_map { |v| [v, s] }
        t = p.flat_map { |v| [v] } if s == 3
        m += t.size
        n += t.sum
        m %= 1009
        n %= 1009
      end
    end
  end

  # An Array the build knows, whose block gives what the game works out: the items are as they
  # were as each block ran, as Ruby keeps them.
  def test_flat_map_of_a_known_array_given_values_the_game_works_out
    agrees("the number as it was when the block ran", reads: %i[m n s], passes: 5, on: COMPILER) do
      m = n = s = 0
      r = [0]
      game_loop do
        s += 1
        r = [1, 2].flat_map { |v| [v, s, v + s] } if s.odd?
        s += 10
        m = (100 * r.size) + r.sum
        n = r.last
      end
    end
    agrees("a block that changes what it gives", reads: %i[m n], passes: 4, on: COMPILER) do
      m = n = s = 0
      r = [0]
      game_loop do
        r = [5, 7].flat_map do |v|
          s += 1
          [v, s]
        end
        m = (1000 * r[1]) + r[3]
        n = r.sum
      end
    end
    agrees("a nil beside a value the game works out", reads: %i[m n], passes: 4, on: COMPILER) do
      m = n = s = 0
      r = [0]
      game_loop do
        s += 1
        r = [1, 2].flat_map { |v| [nil, s + v] } if s.odd?
        m = (10 * r.size) + (r[0].nil? ? 1 : 0)
        n = r.last
      end
    end
  end

  # A name that holds one of several Arrays, one of them a copy sorted or cut to a count the
  # build knows.
  def test_a_copy_cut_to_a_count_the_build_settles
    agrees("a name given a sorted or cut copy, or neither", reads: %i[m n], passes: 6, on: COMPILER) do
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        r = [9, s, 2, 4]
        q = [3, s, 1]
        t = r
        t = q.sort if q.size < 6
        t = q.min(1) if s == 3
        m += t[0] + t.size
        m %= 1009
        n %= 1009
      end
    end
    agrees("min(1) of the Array a name shares", reads: %i[m n], passes: 6, on: COMPILER) do
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        q = [3, s, 1]
        t = q
        t = q.min(1) if s == 3
        m += t[0] + t.size
        m %= 1009
        n %= 1009
      end
    end
    agrees("max(2) of another Array", reads: %i[m n], passes: 6, on: COMPILER) do
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        q = [3, s, 1]
        r = [9, 8, 2, s]
        t = r
        t = q.max(2) if q.size < 6
        m += t[0] + t.size
        m %= 1009
        n %= 1009
      end
    end
    agrees("max(2) of an Array sorted on some passes", reads: %i[m n], passes: 6, on: COMPILER) do
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        q = [3, s, 1]
        r = [9, 8, 2, s]
        t = r
        r = r.sort if s.even?
        t = q.max(2) if s == 1
        m += t[0] + t.size
        m %= 1009
        n %= 1009
      end
    end
    agrees("max(2) beside an Array that grows", reads: %i[m n], passes: 6, on: COMPILER) do
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        q = [3, s, 1]
        r = [9, 8, 2, s]
        t = r
        t = q.max(2) if s == 1
        n += t.size
        q << 4 if s == 2
        m += t[0] + q.size
        m %= 1009
        n %= 1009
      end
    end
    agrees("sort or min(1) over a shared name", reads: %i[m n], passes: 6, on: COMPILER) do
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        q = [3, s, 1]
        t = q
        t = q.sort if s < 9
        t = q.min(1) if s == 1
        m += t[0] + t.size
        m %= 1009
        n %= 1009
      end
    end
  end

  def test_a_nested_target_written_through_a_receiver
    agrees("(xs[1], a), b and (ps[0].x, a), b", reads: %i[m n a b], passes: 4) do
      xs = [3, 1, 4]
      ps = [AnswerDot.new(2, 1), AnswerDot.new(4, 0)]
      a = b = m = n = k = 0
      game_loop do
        k += 1
        (xs[1], a), b = [k, k + 1], 2
        m = xs[1] + (a * 10) + (b * 100)
        (ps[0].x, a), b = [k + 2, 3], 4
        n = ps[0].x + (a * 10) + (b * 100)
      end
    end
  end

  def test_a_refusal_names_what_is_written_and_what_to_write_instead
    refused("for @v in", /`for @v in`, which gives each item to something other than a local name/) do
      game_loop { for @v in [1, 2] do end }
    end
    refused("for q.x in", /`for q\.x in`.*write `things\.each do \|item\|` and `q\.x = item` in it/m) do
      q = AnswerDot.new(0, 0)
      game_loop { for q.x in [1, 2] do end }
    end
    refused("for xs[2] in", /`for xs\[2\] in`/) do
      xs = [0, 0, 0]
      game_loop { for xs[2] in [1, 2] do end }
    end
    refused("an Array of numbers the game works out, given to a block", /write `yield x, y`/) do
      def self.give(x) = yield([x, x + 1])
      m = 0
      game_loop do
        m += 1
        give(m) { |a, b| m += a + b }
      end
    end
    refused("begin ... end while with a jump", /write `loop do`.*`break unless m < 3`/m) do
      m = 0
      game_loop do
        begin
          m += 1
          break if m > 1
        end while m < 3
      end
    end
    refused("begin ... end until with a jump", /write `loop do`.*`break if m > 3`/m) do
      m = 0
      game_loop do
        begin
          m += 1
          break if m > 1
        end until m > 3
      end
    end
    refused("keywords given to yield", /give the values by place/) do
      def self.give(x) = yield(a: x)
      m = 0
      game_loop do
        m += 1
        give(m) { |a:| m += a }
      end
    end
  end

  def test_jumps_out_of_values_and_blocks_in_loops
    agrees("break inside the right side of ||=", reads: %i[m n], passes: 6) do
      m = n = k = 0
      game_loop do
        k += 1
        s = k % 5
        c = 0
        a = 1
        while c < 8
          c += 1
          a = nil if c.odd?
          a ||= (break if c > s + 2; c)
          n += a
        end
        m += c
        m += a if a
        m %= 1009
        n %= 1009
      end
    end
    agrees("next in a block in a while, then next in the while", reads: %i[m n], passes: 6) do
      m = n = k = 0
      game_loop do
        k += 1
        s = k % 5
        i = 0
        t = 0
        while i < 4
          i += 1
          t = i
          3.times do |j|
            t += 1
            next if j == s

            t += 10
          end
          next if i == s

          t += 100
          n += t
        end
        m += t
        m %= 1009
        n %= 1009
      end
    end
    agrees("a local made in loop do with ||=", reads: %i[m n], passes: 6) do
      m = n = k = 0
      game_loop do
        k += 1
        s = k % 5
        t = 0
        loop do
          x ||= s
          x += 1
          t += 1
          n += x
          break if t == 3
        end
        m += t
        n %= 1009
      end
    end
    agrees("if as a value whose sides break and next", reads: %i[m n], passes: 6) do
      m = n = k = 0
      game_loop do
        k += 1
        s = k % 5
        t = 0
        a = nil
        while t < 6
          t += 1
          a = if t == s + 1 then break
              elsif t.even? then t * 2
              else next
              end
          n += a
        end
        m += t
        m += a || 0
        m %= 1009
        n %= 1009
      end
    end
  end

  def test_a_name_written_again_while_it_is_read
    agrees("a for name written in the body", reads: %i[m n], passes: 6) do
      m = n = k = 0
      game_loop do
        k += 1
        s = k % 5
        for i in 0..3
          n += i
          i += 2 if i == s
          n += i * 10
        end
        m += i
        m %= 1009
        n %= 1009
      end
    end
    agrees("a case subject changed by its tests", reads: %i[m n], passes: 6) do
      m = n = k = 0
      game_loop do
        k += 1
        t = k % 5
        case t
        when (t += 1; 9) then m += 100
        when (t += 1; 2) then m += t
        when 3 then m += t * 2
        end
        n += t
        m %= 1009
        n %= 1009
      end
    end
    agrees("one local as three arguments, changed between them", reads: %i[m n], passes: 6) do
      def self.three(a, b, c) = (a * 100) + (b * 10) + c
      m = n = k = 0
      game_loop do
        k += 1
        t = k % 5
        m += three(t, t += 1, t)
        n += three((t -= 1), t, (t = 0))
        m %= 1009
        n %= 1009
      end
    end
    agrees("a receiver written again by the right side of +=", reads: %i[m], passes: 6) do
      ps = [AnswerDot.new(2, 1), AnswerDot.new(4, 0)]
      m = k = 0
      game_loop do
        k += 1
        s = k % 5
        q = ps[0]
        q.x += (q = ps[1]; s)
        q.x += (q.x = 9; 1)
        m += q.x
        m %= 1009
        ps.each { |each| each.x %= 50 }
      end
    end
    agrees("an object from an Array at a place that moves", reads: %i[m], passes: 6) do
      ps = [AnswerDot.new(2, 1), AnswerDot.new(4, 0), AnswerDot.new(6, 1)]
      m = k = 0
      game_loop do
        k += 1
        s = k % 5
        i = s % 3
        q = ps[i]
        2.times do |j|
          i = (i + 1) % 3
          q.x += i
          next if j == s

          q = ps[i]
          q.y += 1
        end
        m += q.x + i
        m %= 1009
        ps.each { |each| each.x %= 50 }
      end
    end
    agrees("a field and an item changed by the call on the right side", reads: %i[m], passes: 6) do
      def self.hits(q)
        q.x += 5
        1
      end
      ps = [AnswerDot.new(2, 1), AnswerDot.new(4, 0), AnswerDot.new(6, 1)]
      xs = [3, 1, 4]
      m = k = 0
      game_loop do
        k += 1
        s = k % 5
        q = ps[s % 3]
        q.x += hits(q)
        xs[1] += (xs[1] = 4; hits(q))
        m += q.x + xs[1]
        m %= 1009
        ps.each { |each| each.x %= 50 }
      end
    end
    agrees("targets written through methods, in Ruby's order", reads: %i[total], passes: 6) do
      spots = AnswerSpots.new
      total = k = 0
      game_loop do
        k += 1
        spots.step(k % 5)
        total = spots.total
      end
    end
    agrees("a block parameter written again in the block", reads: %i[m n], passes: 6) do
      ps = [AnswerDot.new(2, 1), AnswerDot.new(4, 0), AnswerDot.new(6, 1)]
      m = n = k = 0
      game_loop do
        k += 1
        s = k % 5
        ps.each_with_index do |q, i|
          q = ps[s % 3] if i == 1
          q.x += 1
          next if i == s

          q.y += i
        end
        n += 1
        ps.each do |each|
          each.x %= 50
          each.y %= 50
          m = ((m * 3) + each.x + each.y) % 1009
        end
      end
    end
  end

  def test_a_block_handed_on_where_none_was_given
    agrees("methods of the game's block, with a block and without", reads: %i[m n], passes: 4) do
      def self.outer(x, &blk) = inner(x, &blk)
      def self.unnamed(x, &) = inner(x, &)
      def self.inner(x) = block_given? ? yield(x) : 40
      m = n = k = 0
      game_loop do
        k += 1
        m = outer(k) + unnamed(k + 1)
        n = outer(k) { |v| v + 2 } + unnamed(k) { |v| v * 3 }
      end
    end
    agrees("methods of an object, with a block and without", reads: %i[m n], passes: 4) do
      relay = AnswerRelay.new
      m = n = k = 0
      game_loop do
        k += 1
        m = relay.outer(k) + relay.unnamed(k + 1)
        n = relay.outer(k) { |v| v + 2 } + relay.unnamed(k) { |v| v * 3 }
      end
    end
  end

  def test_a_local_given_a_kept_array_then_a_new_one_under_a_test
    agrees("r = xs, then r = xs.sort, in a test the game makes", reads: %i[n], passes: 6) do
      xs = [3, 1, 4, 1, 5]
      n = k = 0
      game_loop do
        k += 1
        s = k % 5
        xs[0] = s + 2
        if s > 1
          r = xs
          n += r[0]
          r = xs.sort
          n += r[0]
          r[1] += 10
          n += r[1] + xs[1]
          top = r.max(2)
          n += top[0] * 100 + top[1] + (top.size * 7) + r.min(2)[0] + r.sort[4]
        end
        n %= 1009
      end
    end
  end

  def test_prepend_of_an_array_is_unshift
    agrees("prepend on an Array the game keeps", reads: %i[m n], passes: 4) do
      xs = [1]
      m = n = k = 0
      game_loop do
        k += 1
        xs.prepend(k)
        xs.pop while xs.size > 3
        m = (xs[0] * 10) + xs[1]
        n = xs.size
      end
    end
  end

  def test_fill_given_a_place_or_on_an_array_made_as_it_plays
    agrees("what each fill refusal says to write", reads: %i[m n], passes: 4) do
      xs = [3, 1, 4, 1, 5]
      r = 1..2
      m = n = k = 0
      game_loop do
        k += 1
        (1...3).each { |i| xs[i] = k }
        (3...xs.size).each { |i| xs[i] = k + 2 }
        (r).each { |i| xs[i] += 1 }
        m = xs[0] + (xs[1] * 10) + (xs[2] * 100) + (xs[3] * 1000) + xs[4]
        made = [k, 1, 4]
        made << 2
        made.each_index { |i| made[i] = k + 1 }
        n = (made[0] * 10) + made[3]
      end
    end
    refused("fill with a start and a length", /`fill` with a place or a Range.*write `\(1\.\.\.3\)\.each \{ \|i\| xs\[i\] = 9 \}`/m) do
      xs = [3, 1, 4]
      m = 0
      game_loop do
        xs.fill(9, 1, 2)
        m = xs[1]
      end
    end
    refused("fill from a place on", /write `\(2\.\.\.xs\.size\)\.each \{ \|i\| xs\[i\] = m \+ 1 \}`/) do
      xs = [3, 1, 4]
      m = 0
      game_loop do
        xs.fill(m + 1, 2)
        m = xs[1]
      end
    end
    refused("fill with a place the game works out and a length", /write `from = m; from \+= xs\.size if from < 0; \(from\.\.\.from \+ 2\)\.each \{ \|i\| xs\[i\] = 7 \}`/) do
      xs = [3, 1, 4]
      m = 0
      game_loop do
        xs.fill(7, m, 2)
        m += 1
      end
    end
    refused("fill with a Range", /write `\(1\.\.2\)\.each \{ \|i\| xs\[i\] = 8 \}`/) do
      xs = [3, 1, 4]
      m = 0
      game_loop do
        xs.fill(8, 1..2)
        m = xs[1]
      end
    end
    refused("fill on an Array made as the game plays", /`fill` on an Array made as the game plays.*`xs\.each_index \{ \|i\| xs\[i\] = 9 \}`/m) do
      m = 0
      game_loop do
        m += 1
        xs = [m, 1, 4]
        xs << 2
        xs.fill(9)
        m += xs[1]
      end
    end
  end

  # What a `fill` refusal says to write, for places counted from the end, left out or worked out.
  def test_what_fill_refusals_say_to_write_for_places_counted_from_the_end_or_left_out
    agrees("the places each refusal names", reads: %i[m n], passes: 4) do
      xs = [3, 1, 4, 1, 5]
      ys = [2, 7, 1, 8, 2]
      m = n = k = 0
      game_loop do
        k += 1
        (xs.size - 1...xs.size).each { |i| xs[i] = k }
        (1..xs.size - 1).each { |i| xs[i] += 1 }
        (1...xs.size).each { |i| xs[i] += k }
        (0..2).each { |i| xs[i] += 2 }
        (0...2).each { |i| xs[i] += 3 }
        ((k > 1 ? 1 : 2)...xs.size).each { |i| xs[i] += 4 }
        (xs.size - 3...xs.size - 3 + 2).each { |i| xs[i] += 5 }
        (1...xs.size - 1).each { |i| xs[i] += 6 }
        i = k + 1
        (1...ys.size).each { |at| ys[at] = i }
        m = xs[0] + (xs[1] * 100) + (xs[2] * 10_000)
        n = xs[3] + (xs[4] * 100) + (ys[0] * 10_000) + (ys[4] * 100_000)
      end
    end
    agrees("the places each refusal names, the game working them out", reads: %i[m n], passes: 5) do
      xs = [3, 1, 4, 1, 5]
      m = n = k = 0
      game_loop do
        k += 1
        j = (k % 2) + 1
        r = (j..3)
        (r).each { |i| xs[i] += k }
        ((j - 1)...(j - 1) + (j + 1)).each { |i| xs[i] += 2 }
        (j...xs.size).each { |i| xs[i] += 3 }
        m = xs[0] + (xs[1] * 100) + (xs[2] * 10_000)
        n = xs[3] + (xs[4] * 100)
      end
    end
    refused("fill with a Range of worked-out ends kept in a name", /write `\(r\)\.each \{ \|i\| xs\[i\] = 9 \}`/) do
      xs = [3, 1, 4]
      k = m = 0
      game_loop do
        k += 1
        r = (k..2)
        xs.fill(9, r)
        m = xs[1]
      end
    end
    refused("fill with a length a test picks", /write `\(1\.\.\.1 \+ \(k > 1 \? 1 : 2\)\)\.each/) do
      xs = [3, 1, 4]
      k = m = 0
      game_loop do
        k += 1
        xs.fill(9, 1, k > 1 ? 1 : 2)
        m = xs[1]
      end
    end
    { "xs.fill(9, -1)" => "(xs.size - 1...xs.size).each { |i| xs[i] = 9 }",
      "xs.fill(9, 1..-1)" => "(1..xs.size - 1).each { |i| xs[i] = 9 }",
      "xs.fill(9, 1..)" => "(1...xs.size).each { |i| xs[i] = 9 }",
      "xs.fill(9, ..2)" => "(0..2).each { |i| xs[i] = 9 }",
      "xs.fill(9, nil, 2)" => "(0...2).each { |i| xs[i] = 9 }",
      "xs.fill(9, -3, 2)" => "(xs.size - 3...xs.size - 3 + 2).each { |i| xs[i] = 9 }" }.each do |call, advice|
      refused(call, /write `#{Regexp.escape(advice)}`/) do
        xs = [3, 1, 4, 1, 5]
        m = 0
        game_loop do
          case call
          in "xs.fill(9, -1)" then xs.fill(9, -1)
          in "xs.fill(9, 1..-1)" then xs.fill(9, 1..-1)
          in "xs.fill(9, 1..)" then xs.fill(9, 1..)
          in "xs.fill(9, ..2)" then xs.fill(9, ..2)
          in "xs.fill(9, nil, 2)" then xs.fill(9, nil, 2)
          in "xs.fill(9, -3, 2)" then xs.fill(9, -3, 2)
          end
          m = xs[1]
        end
      end
    end
    refused("fill from a place a test picks", /write `\(\(k > 1 \? 1 : 2\)\.\.\.xs\.size\)\.each/) do
      xs = [3, 1, 4]
      k = m = 0
      game_loop do
        k += 1
        xs.fill(9, k > 1 ? 1 : 2)
        m = xs[1]
      end
    end
    refused("fill with a value named i", /write `\(1\.\.\.xs\.size\)\.each \{ \|at\| xs\[at\] = i \}`/) do
      xs = [3, 1, 4]
      i = m = 0
      game_loop do
        i += 1
        xs.fill(i, 1)
        m = xs[1]
      end
    end
  end

  # A place the game works out can be below nought, where Ruby's `fill` counts from the end.
  def test_what_fill_refusals_say_to_write_for_a_place_the_game_works_out_below_nought
    agrees("the places the refusal names", reads: %i[m n], passes: 5) do
      xs = [3, 1, 4, 1, 5]
      ys = [3, 1, 4, 1, 5]
      m = n = j = 0
      game_loop do
        j = (j + 1) % 4
        from = -j
        from += xs.size if from < 0
        (from...xs.size).each { |i| xs[i] += 1 }
        start = -j
        start += ys.size if start < 0
        (start..ys.size - 1).each { |i| ys[i] += 2 }
        m = xs[0] + (xs[1] * 100) + (xs[4] * 10_000)
        n = ys[0] + (ys[1] * 100) + (ys[4] * 10_000)
      end
    end
    { "xs.fill(9, -j)" => "from = -j; from += xs.size if from < 0; (from...xs.size).each { |i| xs[i] = 9 }",
      "xs.fill(9, -j..-1)" => "from = -j; from += xs.size if from < 0; (from..xs.size - 1).each { |i| xs[i] = 9 }" }.each do |call, advice|
      refused(call, /write `#{Regexp.escape(advice)}`/) do
        xs = [3, 1, 4, 1, 5]
        m = j = 0
        game_loop do
          j += 1
          case call
          in "xs.fill(9, -j)" then xs.fill(9, -j)
          in "xs.fill(9, -j..-1)" then xs.fill(9, -j..-1)
          end
          m = xs[1]
        end
      end
    end
  end

  # A `fill` whose places, written as numbers, are not all inside the Array gets no loop to write:
  # Ruby adds items past the end there, or starts at the first item, which a loop over places
  # does not do.
  def test_fill_refusals_of_places_outside_the_array_write_no_code
    ["xs.fill(9, 3, 9)", "xs.fill(9, 3..11)", "xs.fill(9, -2, 5)", "xs.fill(9, 5, 2)", "xs.fill(9, -7, 4)",
     "xs.fill(9, -7)", "xs.fill(9, -7..2)", "xs.fill(9, 6, j)", "xs.fill(9, j, 9)", "xs.fill(9, j..11)"].each do |call|
      refused(call, /\A(?!.*write `).*`fill` with a place or a Range.*This `fill` is not built: set each item by its place\./m) do
        xs = [3, 1, 4, 1, 5]
        m = j = 0
        game_loop do
          j += 1
          case call
          in "xs.fill(9, 3, 9)" then xs.fill(9, 3, 9)
          in "xs.fill(9, 3..11)" then xs.fill(9, 3..11)
          in "xs.fill(9, -2, 5)" then xs.fill(9, -2, 5)
          in "xs.fill(9, 5, 2)" then xs.fill(9, 5, 2)
          in "xs.fill(9, -7, 4)" then xs.fill(9, -7, 4)
          in "xs.fill(9, -7)" then xs.fill(9, -7)
          in "xs.fill(9, -7..2)" then xs.fill(9, -7..2)
          in "xs.fill(9, 6, j)" then xs.fill(9, 6, j)
          in "xs.fill(9, j, 9)" then xs.fill(9, j, 9)
          in "xs.fill(9, j..11)" then xs.fill(9, j..11)
          end
          m = xs[1]
        end
      end
    end
    refused("fill of an Array made as the game plays, with a length", /\A(?!.*write `).*set each item by its place\./m) do
      m = 0
      game_loop do
        m += 1
        xs = [m, 1, 4]
        xs << 2
        xs.fill(9, 1, 2)
        m += xs[1]
      end
    end
  end

  # The same places given to Ruby's own `fill` set the same items.
  def test_what_fill_refusals_say_to_write_sets_what_fill_sets
    (0..5).each do |j|
      filled = [3, 1, 4, 1, 5].fill(7, -j)
      written = [3, 1, 4, 1, 5]
      from = -j
      from += written.size if from < 0
      (from...written.size).each { |i| written[i] = 7 }
      assert_equal filled, written, "fill(7, -#{j})"
    end
  end

  def test_for_over_an_array_written_on_two_lines
    refused("for over an Array written on two lines", /write `\[9, s\]\.each do \|v\|`/) do
      m = s = 0
      game_loop do
        s += 1
        for v in [9,
                  s]
          m += v
        end
      end
    end
  end

  def test_for_over_a_call_with_no_parentheses_is_told_in_them
    refused("for over a call with no parentheses", /write `\(Array\.new 2, s\)\.each do \|v\|`/) do
      m = s = 0
      game_loop do
        s += 1
        for v in Array.new 2, s
          m += v
        end
      end
    end
  end

  def test_for_over_an_array_of_values_the_game_works_out
    refused("for over an Array of numbers the game works out", /`for` over an Array of values.*write `\[9, s\]\.each do \|v\|`/m) do
      m = s = 0
      game_loop do
        s += 1
        for v in [9, s]
          m += v
        end
      end
    end
    agrees("what that refusal says to write", reads: %i[m], passes: 4) do
      m = s = 0
      game_loop do
        s += 1
        [9, s].each do |v|
          m += v
        end
      end
    end
  end

  def test_calls_on_numbers_written_in_the_game_that_ruby_answers
    agrees("digits, nonzero?, ceildiv and Integer.sqrt of written numbers", reads: %i[m n], passes: 4) do
      m = n = k = 0
      game_loop do
        k += 1
        d = 1234.digits
        m = d[0] + (d.size * 10) + d[k % 4]
        n = (5.nonzero? || 2) + ((0.nonzero? || 3) * 10) + (7.ceildiv(2) * 100) + Integer.sqrt(50 + 0) + k
      end
    end
    agrees("reduce, inject and <=> of written Arrays and Ranges", reads: %i[m n], passes: 4) do
      q = [3, 1, 4]
      m = n = k = 0
      game_loop do
        k += 1
        m = q.reduce(:+) + (q.inject(:*) * 10) + (q.reduce(100, :-) * 1000)
        n = (1..4).reduce(:*) + (((1...9).inject(3, :+)) * 100) + (([1, 2] <=> [1, 3]) * 10_000) + ((q <=> [3, 1]) * 100_000) + k
      end
    end
    agrees("sort of a written Array, and the copy changed", reads: %i[m n], passes: 4) do
      q = [3, 1, 4]
      m = n = k = 0
      game_loop do
        k += 1
        a = q.sort
        a << k
        a[0] += k
        m = a[0] + (a[2] * 10) + (a[3] * 100) + a.size
        n = [9, 2, 7].sort[k % 3] + (q[0] * 10)
      end
    end
  end

  # Walks of an Array the walk changes, a Struct held across a change of its Array, names that
  # share one, and what a setter of the game's own gives back.
  def test_walks_that_change_the_array_and_names_that_share_one
    agrees("each over an Array it clears", reads: %i[m n], passes: 6, on: COMPILER) do
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        q = [3, s, 1, 4]
        q.each { |z| q.clear if z == s; n = n * 2 + z }
        m += q.size
        m %= 1009
        n %= 1009
      end
    end
    agrees("a walk inside a walk of the same Array, which grows", reads: %i[m n], passes: 6, on: COMPILER) do
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        q = [3, s, 1]
        q.each do |a|
          q.each do |b|
            q << 2 if a == b && q.size < 5
            n += a * b
          end
        end
        m += q.size
        m %= 1009
        n %= 1009
      end
    end
    agrees("each over a kept Array that shifts and grows", reads: %i[m n], passes: 6, on: COMPILER) do
      xs = [3, 1, 4, 1, 5]
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        xs.each { |z| n = n * 2 + z; xs << xs.shift + 1 if z.odd? }
        xs.each_index { |q| xs[q] = xs[q] % 50; m += xs[q] * (q + 1) }
        m %= 1009
        n %= 1009
      end
    end
    agrees("each_with_index over Structs shifted to the end", reads: %i[m n], passes: 6, on: COMPILER) do
      ps = [AnswerPlain.new(2, 1), AnswerPlain.new(4, 0), AnswerPlain.new(6, 1)]
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        ps.each_with_index { |z, i| n = n * 2 + z.x; ps.push(ps.shift) if i == s % 3 }
        m += ps[0].x
        ps.each { |q| q.x = q.x % 50; q.y = q.y % 50; m += q.x * 3 + q.y; m *= 2 }
        m %= 1009
        n %= 1009
      end
    end
    agrees("each over Structs sorted again inside it", reads: %i[m n], passes: 6, on: COMPILER) do
      ps = [AnswerPlain.new(2, 1), AnswerPlain.new(4, 0), AnswerPlain.new(6, 1)]
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        ps.each { |z| z.x = (z.x * 7 + s) % 11; ps.sort_by! { |w| w.x * 3 + w.y }; n = n * 2 + z.x }
        m += ps[0].x
        ps.each { |q| q.x = q.x % 50; q.y = q.y % 50; m += q.x * 3 + q.y; m *= 2 }
        m %= 1009
        n %= 1009
      end
    end
    agrees("two names for a kept Array, then a sorted copy", reads: %i[m n], passes: 6, on: COMPILER) do
      xs = [3, 1, 4, 1, 5]
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        r = xs
        r[s] += 1
        xs[0] += 1
        n += r.sum - xs[0]
        r = xs.sort
        r[0] += 5
        n += xs[0]
        xs.each_index { |q| xs[q] = xs[q] % 50; m += xs[q] * (q + 1) }
        m %= 1009
        n %= 1009
      end
    end
    agrees("a name picked between two Arrays", reads: %i[m n], passes: 6, on: COMPILER) do
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        a = [1, 2]
        b = [5, s]
        c = s > 1 ? a : b
        c[0] += 10
        c << 3
        n += a.sum * 3 + b.sum + a.size
        m %= 1009
        n %= 1009
      end
    end
    agrees("each_with_index that deletes where it is", reads: %i[m n], passes: 6, on: COMPILER) do
      xs = [3, 1, 4, 1, 5]
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        xs.clear
        xs << 3
        xs << s
        xs << 1
        xs << 4
        xs.each_with_index { |z, i| xs.delete_at(i) if z > s; n = n * 2 + z }
        m += xs.sum
        xs.pop while xs.size > 5
        xs << 2 while xs.size < 5
        xs.each_index { |q| xs[q] = xs[q] % 50; m += xs[q] * (q + 1) }
        m %= 1009
        n %= 1009
      end
    end
    agrees("delete_if whose block reads the size", reads: %i[m n], passes: 6, on: COMPILER) do
      xs = [3, 1, 4, 1, 5]
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        xs.clear
        xs << 3
        xs << s
        xs << 1
        xs << 4
        xs.delete_if { |z| n += xs.size; z > 1 }
        m += xs.size
        xs.pop while xs.size > 5
        xs << 2 while xs.size < 5
        xs.each_index { |q| xs[q] = xs[q] % 50; m += xs[q] * (q + 1) }
        m %= 1009
        n %= 1009
      end
    end
    agrees("a while to the size, deleting and putting in front", reads: %i[m n], passes: 6, on: COMPILER) do
      xs = [3, 1, 4, 1, 5]
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        xs.clear
        xs << 3
        xs << s
        xs << 1
        xs << 4
        i = 0
        while i < xs.size
          z = xs[i]
          if z > s
            xs.delete_at(i)
            xs.unshift(0) if z == 4
            n += i
            next
          end
          i += 1
        end
        m += xs.sum + xs.size
        xs.pop while xs.size > 5
        xs << 2 while xs.size < 5
        xs.each_index { |q| xs[q] = xs[q] % 50; m += xs[q] * (q + 1) }
        m %= 1009
        n %= 1009
      end
    end
    agrees("a Struct held across reject!", reads: %i[m n], passes: 6, on: COMPILER) do
      ps = [AnswerPlain.new(2, 1), AnswerPlain.new(4, 0), AnswerPlain.new(6, 1)]
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        z = ps[1]
        ps.reject! { |w| w.x > 20 && w.y == 1 }
        z.x += 1
        n += ps.size + z.x
        ps << ps[0].dup while ps.size < 3
        ps.each { |q| q.x = q.x % 50; q.y = q.y % 50; m += q.x * 3 + q.y; m *= 2 }
        m %= 1009
        n %= 1009
      end
    end
    agrees("a Struct held across shift", reads: %i[m n], passes: 6, on: COMPILER) do
      ps = [AnswerPlain.new(2, 1), AnswerPlain.new(4, 0), AnswerPlain.new(6, 1)]
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        z = ps[1]
        ps.shift
        z.x += 2
        n += ps[0].x
        ps << ps[0].dup
        ps.each { |q| q.x = q.x % 50; q.y = q.y % 50; m += q.x * 3 + q.y; m *= 2 }
        m %= 1009
        n %= 1009
      end
    end
    agrees("what a setter of the game's own gives back", reads: %i[m n], passes: 6, on: COMPILER) do
      def lives = @lives || 0
      def lives=(v)
        @lives = v.clamp(0, 3)
        99
      end
      def goes(s)
        r = (self.lives = s + 2)
        t = (self.lives += 1)
        self.lives -= 5 if s == 2
        r * 100 + t * 10 + lives
      end
      m = n = k = s = 0
      game_loop do
        k += 1
        s = k % 5
        n += goes(s)
        m %= 1009
        n %= 1009
      end
    end
  end

  def test_step_given_its_limit_by_name_or_given_none
    agrees("step by: and to:", reads: %i[n m], passes: 4) do
      n = m = s = 0
      game_loop do
        s = (s + 2) % 8
        n = m = 0
        0.step(by: 2, to: 6) do |i|
          next if i == s

          n += i
        end
        0.step(to: s, by: 3).each { |i| m += i + 1 }
        1.step(by: nil, to: 3) { |i| m += i * 10 }
      end
    end
    agrees("step with no limit, left by break", reads: %i[n m], passes: 6) do
      n = m = s = 0
      game_loop do
        s = (s + 1) % 6
        n = m = 0
        1.step do |i|
          break if i > s

          n += i
        end
        s.step(by: 2) do |i|
          break if i > 7

          m += i
        end
      end
    end
  end

  # Ruby reads a `step`'s limit and step once, so a round that changes what they were read from
  # changes no other round.
  def test_step_reads_its_limit_and_step_once
    agrees("a step from a local, changed in the block", reads: %i[m n k], passes: 5) do
      m = n = k = s = 0
      game_loop do
        s = (s + 1) % 5
        d = s + 1
        1.step(20, d) do |i|
          d += 1
          m += i
        end
        e = s + 1
        (1..20).step(e) do |i|
          e += 1
          n += i
        end
        f = s + 1
        1.step(by: f, to: 20) do |i|
          f += 1
          k += i
        end
        m %= 1009
        n %= 1009
        k %= 1009
      end
    end
    agrees("a step with no limit, its step changed in the block", reads: %i[m n k], passes: 5) do
      m = n = k = s = 0
      xs = [3, 1, 4]
      game_loop do
        s = (s + 1) % 5
        d = s + 1
        1.step(by: d) do |i|
          d += 1
          m += i
          break if i > 9
        end
        xs[1] = s + 1
        1.step(by: xs[1]) do |i|
          xs[1] += 1
          n += i
          break if i > 9
        end
        e = -(s + 1)
        1.step(by: e) do |i|
          e -= 1
          k += i * i
          break if i < -9
        end
        m %= 1009
        n %= 1009
        k %= 1009
      end
    end
    agrees("a step's limit changed in the block", reads: %i[m n], passes: 5) do
      m = n = s = 0
      game_loop do
        s = (s + 1) % 5
        e = s + 3
        1.step(e) do |i|
          e += 1
          m += i
        end
        t = s + 2
        0.step(to: t, by: 1) do |i|
          t += 1
          n += i
        end
        m %= 1009
        n %= 1009
      end
    end
  end

  def test_a_step_of_nought_stops_or_is_refused
    stops("a step of 0 the game works out, with no end", /step can't be 0/, passes: 3) do
      m = s = 0
      game_loop do
        s += 1
        1.step(by: s - s) do
          m += 1
          break
        end
      end
    end
    refused("a written step of 0 with no end", /stops every time it plays.*step can't be 0 \(ArgumentError\)/m) do
      m = 0
      game_loop do
        1.step(by: 0) do
          m += 1
          break
        end
      end
    end
    refused("a written step of 0 with an end", /A step of 0.*To fix this, give `step` a step above or below 0/m) do
      m = 0
      game_loop { 1.step(9, 0) { m += 1 } }
    end
    refused("a step of a String", /`step` given a String.*To fix this, give `step` whole numbers/m) do
      m = 0
      game_loop { 1.step(by: "2", to: 8) { |i| m += i } }
    end
    refused("a step of a fraction", /A step of a fraction.*To fix this/m) do
      m = 0
      game_loop { 1.step(9, 0.5) { m += 1 } }
    end
    refused("a Range step given by:", /`step` of a Range given a name.*write `\(1\.\.4\)\.step\(4\)`/m) do
      m = 0
      game_loop do
        (1..4).step(by: 4) { |i| m += i }
      end
    end
    refused("step given another keyword", /keywords other than `to:` and `by:`.*To fix this, give `step` only `to:`/m) do
      m = 0
      game_loop { 1.step(to: 9, every: 2) { m += 1 } }
    end
  end

  def test_next_in_a_ruby_loop_inside_a_game_loop
    agrees("each over a Ruby Array with next, in a while with break", reads: %i[t i]) do
      n = 5
      i = t = 0
      game_loop do
        i = t = 0
        while i < n
          i += 1
          [1, 2, 3].each do |k|
            next if k == 2

            t += k
          end
          break if i == 2
        end
      end
    end
  end

  def test_times_over_a_game_number_with_next_and_break
    agrees("n.times with next and break", reads: %i[total last]) do
      n = 10
      total = last = 0
      game_loop do
        total = last = 0
        n.times do |k|
          next if k.even?

          last = k
          break if k >= 5

          total += k
        end
      end
    end
  end

  def test_until_with_next_and_break
    agrees("until with next and break", reads: %i[i s]) do
      n = 10
      i = s = 0
      game_loop do
        i = s = 0
        until i >= n
          i += 1
          next if i == 1
          break if i == 4

          s += i
        end
      end
    end
  end

  def test_loop_do_switching_late
    agrees("loop do whose test turns game late", reads: %i[last hits]) do
      g = 10
      last = hits = 0
      game_loop do
        last = 0
        k = 0
        loop do
          k += 1
          if k > 2
            last = k
            break if k > g
          end
        end
        hits += 1
      end
    end
  end

  def test_times_with_a_while_inside
    agrees("times with next, while with break", reads: %i[s]) do
      n = 4
      s = 0
      game_loop do
        s = 0
        n.times do |a|
          next if a == 1

          b = 0
          while b < n
            b += 1
            break if b > a

            s += 10
          end
          s += 1
        end
      end
    end
  end

  def test_loop_do_inside_a_while
    agrees("loop do inside a while, entered again", reads: %i[tot]) do
      n = 3
      o = tot = 0
      game_loop do
        o = tot = 0
        while o < n
          o += 1
          c = 0
          loop do
            c += 1
            tot += 1
            break if c > o
          end
        end
      end
    end
  end

  def test_begin_end_while_with_break_is_refused
    refused("begin ... end while, with break", /`begin\ \.\./) do
      n = 10
      i = 0
      game_loop do
        i = 0
        begin
          i += 1
          break if i == 3
        end while i < n
      end
    end
  end

  def test_loop_do_reading_a_ruby_value_that_changes_is_refused
    refused("loop do over steps.next", /`to_a`\ on\ Range\ cannot\ run\ on\ the\ console\ yet/) do
      g = 10
      total = rounds = 0
      game_loop do
        total = rounds = 0
        steps = (1..100).to_a.each
        loop do
          total += steps.next
          rounds += 1
          break if total > g
        end
      end
    end
  end

  # --- Arrays of numbers ---

  def test_an_item_does_not_change_the_number_it_came_from
    agrees("pair = [a, b]; pair[0] += 1", reads: %i[a pair]) do
      a = 1
      b = 1
      pair = [a, b]
      game_loop do
        pair[0] += 1
        a += 0 if a > 100
        b += 0 if b > 100
      end
    end
  end

  def test_a_local_holding_an_item
    agrees("item = marks[0], changed under a test", reads: %i[shown]) do
      marks = Array.new(4, 0)
      passes = shown = 0
      game_loop do
        marks[0] = 5
        item = marks[0]
        item += 10 if passes == 99
        shown = item
        passes += 1
      end
    end
  end

  def test_a_setting_up_local_holding_an_item
    agrees("first = marks[0] while setting up", reads: %i[shown]) do
      marks = Array.new(4, 0)
      first = marks[0]
      passes = shown = 0
      game_loop do
        marks[0] = 5
        first += 10 if passes == 5
        shown = first
        passes += 1
      end
    end
  end

  def test_an_item_changed_under_a_test
    agrees("marks[1] += 10 under a test", reads: %i[shown marks], passes: 3) do
      marks = Array.new(4, 0)
      passes = shown = 0
      game_loop do
        marks[1] += 10 if passes == 1
        shown = marks[1]
        passes += 1
      end
    end
  end

  def test_sorting_numbers_biggest_first
    agrees("sort_by! { -n } with negatives", reads: %i[marks]) do
      marks = Array.new(4, 0)
      game_loop do
        marks[0] = -5
        marks[1] = 7
        marks[2] = -100
        marks[3] = 0
        marks.sort_by! { |n| -n }
      end
    end
  end

  def test_pushing_and_shifting_numbers
    agrees("<<, shift and the item shift hands back", reads: %i[trail took total], passes: 6) do
      trail = Array.new(capacity: 4)
      x = took = total = 0
      game_loop do
        x += 1
        took = trail.shift if trail.size == 4
        trail << x
        total = trail.sum
      end
    end
  end

  def test_a_full_array_of_numbers_stops
    stops("a push onto a full Array of numbers", /`trail` is full/, passes: 6) do
      trail = Array.new(capacity: 4)
      x = 0
      game_loop do
        x += 1
        trail << x
      end
    end
  end

  # The read is compared and then used as a number. It is always inside its Array, so the stop at a
  # read past the end never runs.
  def test_a_read_that_is_compared_then_used_as_a_number
    agrees("a compared read, used as a number", reads: %i[cursor hits], passes: 4) do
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

  def test_a_read_past_the_end_kept_in_names_stops_at_the_read
    stops("a read past the end, used two names on", /`table` has no such item/, passes: 4) do
      table = [4, 5, 6]
      at = 0
      x = 0
      game_loop do
        at += 1
        near = table[at]
        x += 100 if near == 5
        far = near
        x += far + 1
      end
    end
  end

  # Reads past the end of an Array whose nil the game handles: it gives a value for it, or tests
  # it, on the line that reads or later. Each one gives nil, as in Ruby. An instance variable, a
  # method's answer, a parameter, an Array, a Hash and an object's field carry it to the test.
  class AnswerNilHolder
    attr_reader :held

    def initialize(at)
      @at = at
      @held = nil
    end

    def take(items, place)
      @held = items[place + @at]
    end

    def give
      return 100 unless @held

      @held
    end
  end

  class AnswerNilHandled
    TABLE = [10, 20, 30].freeze

    attr_reader :out, :reader

    def initialize
      @items = [10, 20, 30]
      @queue = [5, 6, 7]
      @pair = [0, 0]
      @table = { 0 => 10, 1 => 20, 2 => 30 }
      @parts = [AnswerNilHolder.new(0), AnswerNilHolder.new(1)]
      @at = @out = 0
      @kept = @reader = nil
    end

    def next_place
      @at = (@at + 1) % 6
      @items[0] = 10 + @at
      @table[0] = 10 + @at
    end

    # Plays the form named +shape+, which is known while the game builds.
    def play(shape)
      case shape
      when :or then @out += @items[@at] || 7
      when :or_later
        value = @items[@at]
        @out += value || 7
      when :nil_question then @out += 1 if @items[@at].nil?
      when :equal_nil then @out += 1 if @items[@at] == nil # rubocop:disable Style/NilComparison -- the form
      when :assigned_in_if
        if (value = @items[@at])
          @out += value
        end
      when :tested_in_if
        value = @items[@at]
        if value
          @out += value
        end
      when :unless_test
        value = @items[@at]
        @out += 1 unless value
      when :not_of_the_read then @out += 1 if !@items[@at] # rubocop:disable Style/NegatedIf -- the form
      when :choice then @out += @items[@at] ? 1 : 100
      when :and_of_two_reads then @out += 1 if @items[@at] && @items[@at] > 0
      when :safe_navigation then @out += @items[@at]&.abs || 7
      when :case_with_when_nil
        case @items[@at]
        when nil then @out += 100
        when 20 then @out += 1
        end
      when :case_with_when_nil_after_a_class
        case @items[@at]
        when Integer then @out += 1
        when nil then @out += 100
        end
      when :case_with_when_nil_class
        case @items[@at]
        when NilClass then @out += 100
        when 20 then @out += 1
        end
      when :case_with_in_nil_after_a_class
        case @items[@at]
        in Integer then @out += 1
        in nil then @out += 100
        end
      when :fetch_with_value then @out += @items.fetch(@at, 7)
      when :while_assigned
        place = 0
        while (value = @items[place])
          @out += value
          place += 1
        end
      when :until_nil
        place = 0
        place += 1 until @items[place].nil?
        @out += place
      when :two_at_once
        first, second = @items[@at], @items[@at + 1]
        @out += (first || 0) + (second || 0)
      when :at_or then @out += @items.at(@at) || 7
      when :slice_or then @out += @items.slice(@at) || 7
      when :dig_or then @out += @items.dig(@at) || 7
      when :negative_place then @out += @items[-@at - 1] || 7
      when :given_another_name
        value = @items[@at]
        other = value
        @out += other || 7
      when :pop_or
        value = @queue.pop
        @out += value || 7
      when :shift_while
        while (value = @queue.shift)
          @out += value
        end
        @out += 1
      when :max_or
        @queue.pop
        @out += @queue.max || 7
      when :first_where_there_is_one
        @queue.pop
        @out += @queue.first unless @queue.empty?
      when :table_or then @out += TABLE[@at] || 7
      end
    end

    # Plays a form that keeps the read and tests it after.
    def play_kept(shape)
      case shape
      when :return_unless then return_unless
      when :return_if_nil then return_if_nil
      when :and_test
        value = @items[@at]
        @out += 1 if value && value > 15
      when :next_if_nil then next_if_nil
      when :next_unless then next_unless
      when :break_unless then break_unless
      when :pop_then_if
        value = @queue.pop
        add(value) if value
      when :shift_then_return then shift_then_return
      when :first_then_return then first_then_return
      when :max_then_if
        @queue.pop
        most = @queue.max
        @out += most if most
      when :case_later
        value = @items[@at]
        case value
        when nil then @out += 100
        else @out += value
        end
      when :compare_after_guard then compare_after_guard
      when :compare_after_and
        value = @items[@at]
        @out += 1 if value && value == 20
      when :safe_navigation_later
        value = @items[@at]
        @out += value&.abs || 7
      when :unused_then_guard then unused_then_guard
      when :read_again_after_a_test
        value = @items[@at]
        value = @items[@at + 1] if value
        @out += value if value
      when :changed_after_guard then changed_after_guard
      when :one_name_of_two_reads
        value = @at > 1 ? @items[@at] : @items[@at + 1]
        @out += value if value
      end
    end

    # Plays a form that keeps the read somewhere else before it is tested.
    def play_elsewhere(shape)
      case shape
      when :ivar_tested_in_another_method
        @kept = @items[@at]
        use_kept
      when :ivar_returns_if_nil
        @kept = @items[@at]
        use_kept_or_return
      when :ivar_or
        @kept = @items[@at]
        @out += @kept || 7
      when :ivar_same_method
        @kept = @items[@at]
        @out += @kept if @kept
      when :ivar_on_the_next_pass
        use_kept
        @kept = @items[@at]
      when :answer_tested
        value = pick
        @out += value if value
      when :answer_or then @out += pick || 7
      when :answer_returns_unless then answer_returns_unless
      when :answer_of_a_return
        value = pick_or_one
        @out += value if value
      when :answer_two_methods_deep
        value = pick_through
        @out += value if value
      when :answer_of_a_choice
        value = pick_by_choice
        @out += value if value
      when :parameter_tested then add_if(@items[@at])
      when :parameter_kept_tested
        value = @items[@at]
        add_if(value)
      when :in_an_array_made_there
        both = [@items[@at], 1]
        value = both[0]
        @out += value if value
      when :in_an_array_of_the_object
        @pair[0] = @items[@at]
        value = @pair[0]
        @out += value if value
      when :in_fields_of_objects
        @parts.each { |part| part.take(@items, @at) }
        @parts.each { |part| @out += part.give }
      when :field_asked_for_nil
        @parts.each { |part| part.take(@items, @at) }
        @parts.each { |part| @out += 1 if part.held.nil? }
      when :in_a_hash
        seen = { a: @items[@at] }
        value = seen[:a]
        @out += value if value
      when :read_for_another
        @reader = @items[@at]
      end
    end

    # Plays a read of a Hash the game changes, which gives nil for a key it lacks.
    def play_hash(shape)
      case shape
      when :hash_or then @out += @table[@at] || 7
      when :hash_kept
        value = @table[@at]
        @out += 1
      when :hash_equal then @out += 1 if @table[@at] == 20
      when :hash_nil then @out += 1 if @table[@at].nil?
      when :hash_fetch then @out += @table.fetch(@at, 7)
      when :hash_dig then @out += @table.dig(@at) || 7
      when :hash_key then @out += @table[@at] if @table.key?(@at)
      end
    end

    private def add(number) = @out += number

    private def add_if(value)
      return unless value

      @out += value
    end

    private def return_unless
      value = @items[@at]
      return unless value

      @out += value
    end

    private def return_if_nil
      value = @items[@at]
      return if value.nil?

      @out += value
    end

    private def next_if_nil
      2.times do |step|
        value = @items[@at + step]
        next if value.nil?

        @out += value
      end
    end

    private def next_unless
      2.times do |step|
        value = @items[@at + step]
        next unless value

        @out += value
      end
    end

    private def break_unless
      5.times do |step|
        value = @items[@at + step]
        break unless value

        @out += value
      end
    end

    private def shift_then_return
      value = @queue.shift
      return unless value

      @out += value
    end

    private def first_then_return
      @queue.pop
      value = @queue.first
      return unless value

      @out += value
    end

    private def compare_after_guard
      value = @items[@at]
      return unless value

      @out += 1 if value == 20
    end

    private def unused_then_guard
      value = @items[@at]
      @out += 1
      return unless value

      @out += value
    end

    private def changed_after_guard
      value = @items[@at]
      return unless value

      value += 1
      @out += value
    end

    private def use_kept
      @out += @kept if @kept
    end

    private def use_kept_or_return
      return if @kept.nil?

      @out += @kept
    end

    private def pick = @items[@at]

    private def pick_or_one
      return @items[@at] if @at > 0

      1
    end

    private def pick_through = pick

    private def pick_by_choice = @at > 0 ? @items[@at] : 1

    private def answer_returns_unless
      value = pick
      return unless value

      @out += value
    end
  end

  def test_a_read_past_the_end_that_the_game_handles_where_it_reads_gives_nil
    %i[or or_later nil_question equal_nil assigned_in_if tested_in_if unless_test not_of_the_read choice
       and_of_two_reads safe_navigation case_with_when_nil case_with_when_nil_after_a_class case_with_when_nil_class
       case_with_in_nil_after_a_class
       fetch_with_value while_assigned until_nil two_at_once at_or
       slice_or dig_or negative_place given_another_name pop_or shift_while max_or first_where_there_is_one
       table_or].each do |shape|
      agrees("a read past the end, #{shape}", reads: %i[out], passes: 8) do
        past = AnswerNilHandled.new
        out = 0
        game_loop do
          past.next_place
          past.play(shape)
          out = past.out
        end
      end
    end
  end

  def test_a_read_past_the_end_kept_and_tested_later_gives_nil
    %i[return_unless return_if_nil and_test next_if_nil next_unless break_unless pop_then_if shift_then_return
       first_then_return max_then_if case_later compare_after_guard compare_after_and safe_navigation_later
       unused_then_guard read_again_after_a_test changed_after_guard one_name_of_two_reads].each do |shape|
      agrees("a read past the end, #{shape}", reads: %i[out], passes: 8) do
        past = AnswerNilHandled.new
        out = 0
        game_loop do
          past.next_place
          past.play_kept(shape)
          out = past.out
        end
      end
    end
  end

  def test_a_read_past_the_end_carried_to_its_test_gives_nil
    %i[ivar_tested_in_another_method ivar_returns_if_nil ivar_or ivar_same_method ivar_on_the_next_pass
       answer_tested answer_or answer_returns_unless answer_of_a_return answer_two_methods_deep answer_of_a_choice
       parameter_tested parameter_kept_tested in_an_array_made_there in_an_array_of_the_object in_fields_of_objects
       field_asked_for_nil in_a_hash].each do |shape|
      agrees("a read past the end, #{shape}", reads: %i[out], passes: 8) do
        past = AnswerNilHandled.new
        out = 0
        game_loop do
          past.next_place
          past.play_elsewhere(shape)
          out = past.out
        end
      end
    end
  end

  def test_a_read_past_the_end_given_by_an_attribute_and_tested_by_the_caller_gives_nil
    agrees("an attr_reader's answer, tested by the caller", reads: %i[out], passes: 8) do
      past = AnswerNilHandled.new
      out = 0
      game_loop do
        past.next_place
        past.play_elsewhere(:read_for_another)
        out += past.reader || 7
      end
    end
  end

  # A Hash the game changes keeps whether each key is there, so a key it lacks gives nil at no cost,
  # and the game goes on with it as in Ruby.
  def test_a_read_of_a_changed_hash_for_a_key_it_lacks_gives_nil
    %i[hash_or hash_kept hash_equal hash_nil hash_fetch hash_dig hash_key].each do |shape|
      agrees("a Hash read, #{shape}", reads: %i[out], passes: 8) do
        past = AnswerNilHandled.new
        out = 0
        game_loop do
          past.next_place
          past.play_hash(shape)
          out = past.out
        end
      end
    end
  end

  # Reads past the end of an Array whose nil the game does not test: the game stops at the read,
  # where Ruby goes on with nil until a line cannot take it.
  AnswerCrate = Struct.new(:hp)

  class AnswerHolderOfFoe
    attr_accessor :foe

    def initialize(foe) = @foe = foe
  end

  class AnswerTotal
    def cut(items) = items.pop
  end

  AnswerCar = Data.define(:speed)

  class AnswerFoe
    attr_reader :hp

    def initialize(hp) = @hp = hp
    def heal = @hp += 1
  end

  class AnswerNilNotHandled
    TABLE = [10, 20, 30].freeze
    WORD = "abc"
    PRICES = { 0 => 10, 1 => 20, 2 => 30 }.freeze
    CARS = { 0 => AnswerCar.new(speed: 1), 1 => AnswerCar.new(speed: 2) }.freeze

    attr_reader :out

    def initialize
      @items = [10, 20, 30]
      @prices = { 0 => 10, 1 => 20, 2 => 30 }
      @queue = [5]
      @held = [0, 0]
      @halves = [0.5, 1.5]
      @foes = [AnswerFoe.new(1), AnswerFoe.new(2)]
      @spare = [AnswerFoe.new(3)]
      @at = @out = @kept = @copy = @down = 0
    end

    def next_place
      @at = (@at + 1) % 6
      @down -= 1
      @items[0] = 10 + @at
      @halves[0] = @at * 0.5
      @foes[0].heal
    end

    def play(shape)
      case shape
      when :compared_with_a_number then compared_with_a_number
      when :compared_unequal then compared_unequal
      when :compared_on_a_later_line then compared_on_a_later_line
      when :compared_with_a_variable then compared_with_a_variable
      when :case_without_when_nil then case_without_when_nil
      when :asked_of_include then asked_of_include
      when :kept_and_not_used then kept_and_not_used
      when :used_where_there_is_one then used_where_there_is_one
      when :used_after_a_test_of_the_place then used_after_a_test_of_the_place
      when :used_on_a_later_line then used_on_a_later_line
      when :on_the_right_of_a_test then on_the_right_of_a_test
      when :put_in_an_array then put_in_an_array
      when :written_back then written_back
      when :turned_to_a_number then turned_to_a_number
      when :given_to_a_method_that_ignores_it then given_to_a_method_that_ignores_it
      when :answer_of_a_method_dropped then answer_of_a_method_dropped
      when :field_copied_on then field_copied_on
      when :read_by_at then read_by_at
      when :popped then popped
      when :shifted then shifted
      when :first_of_none then first_of_none
      when :last_of_none then last_of_none
      when :greatest_of_none then greatest_of_none
      when :sample_of_none then sample_of_none
      when :item_of_a_table then item_of_a_table
      when :letter_of_a_string then letter_of_a_string
      when :letter_compared then letter_compared
      when :key_compared then key_compared
      when :key_of_a_table then key_of_a_table
      when :key_of_records then key_of_records
      when :fraction_read then fraction_read
      when :either_end then either_end
      when :from_the_end then from_the_end
      when :tested_letter then tested_letter
      when :object_not_tested then object_not_tested
      when :object_deleted then object_deleted
      when :number_deleted then number_deleted
      end
    end

    def compared_with_a_number
      @out += 1 if @items[@at] == 20
    end

    def compared_unequal
      @out += 1 if @items[@at] != 20
    end

    def compared_on_a_later_line
      value = @items[@at]
      @out += 1 if value == 20
    end

    def compared_with_a_variable
      wanted = 20
      @out += 1 if @items[@at] == wanted
    end

    def case_without_when_nil
      case @items[@at]
      when 20 then @out += 1
      end
    end

    def asked_of_include
      @out += 1 if [20, 30].include?(@items[@at])
    end

    def kept_and_not_used
      _value = @items[@at]
      @out += 1
    end

    def used_where_there_is_one
      value = @items[@at]
      @out += value if @at < 3
    end

    def used_after_a_test_of_the_place
      value = @items[@at]
      @out += 1 if @at < 3 && value > 0
    end

    def used_on_a_later_line
      value = @items[@at]
      @out += 1
      @kept = value + 1
    end

    def on_the_right_of_a_test
      value = @items[@at]
      @out += 1 if @at.positive? && value > 5
    end

    def put_in_an_array
      value = @items[@at]
      @held[0] = value
    end

    def written_back
      value = @items[@at]
      @items[1] = value
    end

    def turned_to_a_number
      @out += @items[@at].to_i
    end

    def given_to_a_method_that_ignores_it
      ignore(@items[@at])
    end

    def answer_of_a_method_dropped
      pick
      @out += 1
    end

    def field_copied_on
      @kept = @items[@at]
      @copy = @kept
    end

    def read_by_at
      _value = @items.at(@at)
      @out += 1
    end

    def popped
      _value = @queue.pop
      @out += 1
    end

    def shifted
      _value = @queue.shift
      @out += 1
    end

    def first_of_none
      @queue.pop
      _value = @queue.first
    end

    def last_of_none
      @queue.pop
      value = @queue.last
      @out += value if @at < 2
    end

    def greatest_of_none
      @queue.pop
      _value = @queue.max
    end

    def sample_of_none
      @queue.pop
      _value = @queue.sample
    end

    def item_of_a_table
      value = TABLE[@at]
      @out += value if @at < 3
    end

    def letter_of_a_string
      _letter = WORD[@at]
      @out += 1
    end

    def letter_compared
      @out += 1 if WORD[@at] == "b"
    end

    def fraction_read
      @out += 1 if @halves[@at] == 0.5
    end

    def either_end
      @out += 1 if @items[@down] == 20
    end

    def from_the_end
      @queue << @at if @queue.size < 3 && @at == 1
      @out += 1 if @queue[-4] == 20
    end

    def tested_letter
      letter = WORD[@at]
      return unless letter

      @out += 1
    end

    def object_deleted
      @out += @spare.delete_at(@at).hp
    end

    def number_deleted
      @out += @items.delete_at(@at)
    end

    def object_not_tested
      @out += @foes[@at].hp
    end

    def key_compared
      @out += 1 if @prices[@at] == 20
    end

    def key_of_a_table
      value = PRICES[@at]
      @out += value if @at < 3
    end

    def key_of_records
      @out += CARS[@at].speed
    end

    private def ignore(_given) = @out += 1

    private def pick = @items[@at]
  end

  def test_a_read_past_the_end_that_the_game_does_not_test_stops_at_the_read
    # Each form, with how many lines under its `def` the read is.
    { compared_with_a_number: 1, compared_unequal: 1, compared_on_a_later_line: 1, compared_with_a_variable: 2,
      case_without_when_nil: 1, asked_of_include: 1, kept_and_not_used: 1, used_where_there_is_one: 1,
      used_after_a_test_of_the_place: 1, used_on_a_later_line: 1, on_the_right_of_a_test: 1, put_in_an_array: 1,
      written_back: 1, turned_to_a_number: 1, given_to_a_method_that_ignores_it: 1, field_copied_on: 1,
      read_by_at: 1, popped: 1, shifted: 1, first_of_none: 2, last_of_none: 2, greatest_of_none: 2,
      sample_of_none: 2, item_of_a_table: 1, letter_of_a_string: 1, letter_compared: 1, key_compared: 1,
      key_of_a_table: 1, key_of_records: 1 }.each do |shape, under|
      line = AnswerNilNotHandled.instance_method(shape).source_location[1] + under
      stops("a read past the end, #{shape}", /:#{line}: .*gives nil in Ruby\. The game stops/, passes: 8) do
        past = AnswerNilNotHandled.new
        out = 0
        game_loop do
          past.next_place
          past.play(shape)
          out = past.out
        end
      end
    end
  end

  # The read is in the method, so the stop names its line, not the line that drops the answer.
  def test_a_method_answer_past_the_end_that_the_caller_drops_stops_at_the_read
    line = AnswerNilNotHandled.instance_method(:pick).source_location[1]
    stops("a method's answer past the end, dropped", /:#{line}: .*gives nil in Ruby/, passes: 8) do
      past = AnswerNilNotHandled.new
      out = 0
      game_loop do
        past.next_place
        past.play(:answer_of_a_method_dropped)
        out = past.out
      end
    end
  end

  def test_the_stop_at_a_key_a_hash_lacks_names_the_key_and_how_to_go_on
    numbers = "`@prices` has no such key, so `@prices[@at]` gives nil in Ruby. The game stops, because it does not " \
              "test this read for nil. To fix this, write a value to use instead (`(@prices[@at] || 0)`, or " \
              "`@prices.fetch(@at, 0)`), or test the key first (`if @prices.key?(@at)`)."
    records = "`CARS` has no such key, so `CARS[@at]` gives nil in Ruby. The game stops, because it does not test " \
              "this read for nil. To fix this, test the answer for nil (`if (item = CARS[@at])`), or test the key " \
              "first (`if CARS.key?(@at)`)."
    { key_compared: numbers, key_of_records: records }.each do |shape, words|
      stops("a key a Hash lacks, #{shape}", Regexp.new(Regexp.escape(words)), passes: 8) do
        past = AnswerNilNotHandled.new
        out = 0
        game_loop do
          past.next_place
          past.play(shape)
          out = past.out
        end
      end
    end
  end

  # Each fix is written so that the line takes it as it stands, and fits the read: a fraction's
  # value, both ends of an index that can go below zero, the size a number counted from the end
  # needs, and the index alone where a test of the answer cannot help.
  def test_the_stop_suggests_a_fix_that_fits_the_read
    { fraction_read: "(`(@halves[@at] || 0.0)`), or test the index first (`if @at < @halves.size`).",
      either_end: "or test the index first (`if @down >= -@items.size && @down < @items.size`).",
      from_the_end: "or test the index first (`if @queue.size >= 4`).",
      last_of_none: "write a value to use instead (`(@queue.last || 0)`), or test first (`unless @queue.empty?`).",
      tested_letter: "`WORD` has no such letter, so `WORD[@at]` gives nil in Ruby. The game stops, because `if` and " \
                     "`||` cannot find nil in place of a letter yet. To fix this, test the index first " \
                     "(`if @at < WORD.size`).",
      object_not_tested: "`@foes` has no such item, so `@foes[@at]` gives nil in Ruby. The game stops, because it " \
                         "does not test this read for nil. To fix this, test the answer for nil " \
                         "(`if (item = @foes[@at])`), or test the index first (`if @at < @foes.size`).",
      object_deleted: "`@spare` has no item at this place, so `@spare.delete_at(@at)` gives nil in Ruby. The game " \
                      "stops, because it does not test this read for nil. To fix this, test the answer for nil " \
                      "(`if (item = @spare.delete_at(@at))`), or compare the place with `@spare.size` before this " \
                      "line.",
      number_deleted: "test the answer for nil (`if (item = @items.delete_at(@at))`), or compare the place with " \
                      "`@items.size` before this line." }.each do |shape, words|
      stops("the fix for #{shape}", Regexp.new(Regexp.escape(words)), passes: 8) do
        past = AnswerNilNotHandled.new
        out = 0
        game_loop do
          past.next_place
          past.play(shape)
          out = past.out
        end
      end
    end
  end

  # The fixes the stops above suggest, typed as they are written.
  class AnswerNilFixed
    TABLE_SIZE = 3
    WORD = "abc"
    CARS = { 0 => AnswerCar.new(speed: 1), 1 => AnswerCar.new(speed: 2) }.freeze

    attr_reader :out

    def initialize
      @items = [10, 20, 30]
      @prices = { 0 => 10, 1 => 20, 2 => 30 }
      @queue = [5]
      @halves = [0.5, 1.5]
      @foes = [AnswerFoe.new(1), AnswerFoe.new(2)]
      @at = @out = @down = 0
      @sum = 0.0
    end

    def next_place
      @at = (@at + 1) % 6
      @down -= 1
      @down = 2 if @down < -5
      @items[0] = 10 + @at
      @halves[0] = @at * 0.5
      @foes[0].heal
      @queue << @at if @queue.size < 3 && @at.odd?
    end

    def play(fix)
      case fix
      when :value then @out += 1 if (@items[@at] || 0) == 20
      when :index then index
      when :fraction_value then fraction_value
      when :both_ends then both_ends
      when :from_the_end then from_the_end
      when :pop_value then @out += (@queue.pop || 0)
      when :not_empty then not_empty
      when :hash_value then @out += (@prices[@at] || 0)
      when :hash_fetch then @out += @prices.fetch(@at, 0)
      when :hash_key then hash_key
      when :record_answer then record_answer
      when :record_key then record_key
      when :object_index then object_index
      when :object_deleted then object_deleted
      when :number_deleted then number_deleted
      when :letter_index then letter_index
      end
    end

    private def index
      if @at < @items.size
        @out += @items[@at]
      end
    end

    private def fraction_value
      @sum += (@halves[@at] || 0.0)
      @out = @sum.to_i
    end

    private def both_ends
      if @down >= -@items.size && @down < @items.size
        @out += @items[@down]
      end
    end

    private def from_the_end
      if @queue.size >= 3
        @out += @queue[-3]
      end
    end

    private def not_empty
      unless @queue.empty?
        @out += @queue.pop
      end
    end

    private def hash_key
      if @prices.key?(@at)
        @out += @prices[@at]
      end
    end

    private def record_answer
      if (item = CARS[@at])
        @out += item.speed
      end
    end

    private def record_key
      if CARS.key?(@at)
        @out += CARS[@at].speed
      end
    end

    private def object_index
      if @at < @foes.size
        @out += @foes[@at].hp
      end
    end

    private def object_deleted
      if (item = @foes.delete_at(@at))
        @out += item.hp
        @foes << item
      end
    end

    private def number_deleted
      if (item = @queue.delete_at(@at))
        @out += item
      end
    end

    private def letter_index
      if @at < WORD.size
        @out += WORD[@at].ord
      end
    end
  end

  def test_each_fix_a_stop_suggests_plays_as_ruby_does
    %i[value index fraction_value both_ends from_the_end pop_value not_empty hash_value hash_fetch hash_key
       record_answer record_key object_index object_deleted number_deleted letter_index].each do |fix|
      agrees("a suggested fix, #{fix}", reads: %i[out], passes: 12) do
        fixed = AnswerNilFixed.new
        out = 0
        game_loop do
          fixed.next_place
          fixed.play(fix)
          out = fixed.out
        end
      end
    end
  end

  # A letter of a String picked by a number the game works out, held against a value: Ruby's own
  # `===` or `==` of a String or a Range would answer for the object that stands for the letter.
  class AnswerLetters
    WORD = "abc"
    FIRST_LETTERS = %w[a b].freeze

    attr_reader :out

    def initialize = @at = @out = 0
    def next_place = @at = (@at + 1) % 3

    def play(shape)
      case shape
      when :when_a_letter then when_a_letter
      when :when_two then when_two
      when :when_a_range then when_a_range
      when :when_a_class then when_a_class
      when :when_splat then when_splat
      when :in_a_letter then in_a_letter
      when :letter_on_the_right then @out += 1 if "b" == WORD[@at]
      when :unequal_on_the_right then @out += 1 if "b" != WORD[@at]
      when :class_on_the_left then @out += 1 if String === WORD[@at]
      when :kept_and_cased then kept_and_cased
      when :when_past_the_end then when_past_the_end
      when :in_past_the_end then in_past_the_end
      end
    end

    private def when_a_letter
      case WORD[@at]
      when "b" then @out += 1
      when "c" then @out += 10
      when "bb" then @out += 100
      end
    end

    private def when_two
      case WORD[@at]
      when "a", "c" then @out += 1
      else @out += 10
      end
    end

    private def when_a_range
      case WORD[@at]
      when "a"..."b" then @out += 1
      when "c".."d" then @out += 100
      else @out += 10
      end
    end

    private def when_a_class
      case WORD[@at]
      when Integer then @out += 1
      when String then @out += 10
      end
    end

    private def when_splat
      case WORD[@at]
      when *FIRST_LETTERS then @out += 1
      else @out += 10
      end
    end

    private def in_a_letter
      case WORD[@at]
      in "b" then @out += 1
      in "a" | "c" then @out += 10
      end
    end

    private def kept_and_cased
      letter = WORD[@at]
      case letter
      when "b" then @out += 1
      else @out += 10
      end
    end

    private def when_past_the_end
      case WORD[@at + 1]
      when "b" then @out += 1
      when nil then @out += 100
      else @out += 10
      end
    end

    private def in_past_the_end
      case WORD[@at + 1]
      in "b" then @out += 1
      in nil then @out += 100
      in "a" | "c" then @out += 10
      end
    end
  end

  def test_a_letter_picked_by_a_number_is_matched_as_ruby_matches_it
    %i[when_a_letter when_two when_a_range when_a_class when_splat in_a_letter letter_on_the_right
       unequal_on_the_right class_on_the_left kept_and_cased when_past_the_end in_past_the_end].each do |shape|
      agrees("a letter, #{shape}", reads: %i[out], passes: 6) do
        letters = AnswerLetters.new
        out = 0
        game_loop do
          letters.next_place
          letters.play(shape)
          out = letters.out
        end
      end
    end
  end

  def test_a_letter_given_to_a_method_that_reads_it_as_text_is_refused
    refused("include? given a letter", /`include\?` given a letter picked by a number/) do
      word = "abc"
      at = 0
      out = 0
      game_loop do
        at = (at + 1) % 3
        out += 1 if %w[a b].include?(word[at])
      end
    end
  end

  # `(0...n)` counts in the loop's own number, as `n.times` does, and goes round nowhere for an
  # `n` of 0 or below, as Ruby's does.
  def test_a_range_from_zero_to_a_number_below_zero_goes_round_nowhere
    agrees("(0...n) for n below, at and above zero", reads: %i[each_seen any_seen mapped indexed], passes: 10) do
      at = -4
      each_seen = any_seen = mapped = indexed = 0
      game_loop do
        at += 1
        (0...at).each { |i| each_seen += i + 1 }
        any_seen += 1 if (0...at).any? { |i| i == 2 }
        mapped += (0...at).map { |i| i }.size
        (0...at).each_with_index { |i, n| indexed += i + n }
      end
    end
  end

  # A walk counted by an Array's size reads with no check of the place only while nothing in it can
  # shorten that Array: not a change made through another name of it, and not a wait, which is when
  # a `once_a_frame` block runs.
  def test_a_walk_that_takes_items_out_through_another_name_reads_nil_past_the_end
    %i[times range repeat shift method].each do |shape|
      agrees("a walk of one of two Arrays, popped through the other name, #{shape}", reads: %i[seen], passes: 8) do
        xs = [10, 20, 30, 40]
        zs = [7, 8, 9]
        cur = xs
        at = seen = 0
        out = AnswerTotal.new
        game_loop do
          at = (at + 1) % 4
          xs[0] = 10 + at
          xs << 40 while xs.size < 4
          zs << 9 while zs.size < 3
          cur = at == 3 ? zs : xs
          case shape
          when :times then cur.size.times { |i| xs.pop if i == 1; seen += cur[i] || 100 }
          when :range then (0...cur.size).each { |i| xs.pop if i == 1; seen += cur[i] || 100 }
          when :repeat then repeat(cur.size) { |i| xs.pop if i == 1; seen += cur[i] || 100 }
          when :shift then cur.size.times { |i| xs.shift if i == 1; seen += cur[i] || 100 }
          when :method then cur.size.times { |i| out.cut(xs) if i == 1; seen += cur[i] || 100 }
          end
        end
      end
    end
    %i[times range repeat method].each do |shape|
      stops("a walk popped through another name, its read not tested, #{shape}", /has no such item/, passes: 4) do
        xs = [10, 20, 30, 40]
        zs = [7, 8, 9]
        cur = xs
        at = seen = 0
        out = AnswerTotal.new
        game_loop do
          at = (at + 1) % 4
          xs << 40 while xs.size < 4
          zs << 9 while zs.size < 3
          cur = at == 3 ? zs : xs
          case shape
          when :times then cur.size.times { |i| xs.pop if i == 1; seen += cur[i] }
          when :range then (0...cur.size).each { |i| xs.pop if i == 1; seen += cur[i] }
          when :repeat then repeat(cur.size) { |i| xs.pop if i == 1; seen += cur[i] }
          when :method then cur.size.times { |i| out.cut(xs) if i == 1; seen += cur[i] }
          end
        end
      end
    end
  end

  def test_a_walk_that_waits_while_once_a_frame_takes_items_out_reads_nil_past_the_end
    %i[times range repeat each each_with_index].each do |shape|
      agrees("a walk that waits while items are taken out, #{shape}", reads: %i[seen], passes: 12) do
        xs = [10, 20, 30, 40]
        done = false
        seen = 0
        once_a_frame { xs.pop if xs.size > 1 }
        game_loop do
          unless done
            case shape
            when :times then xs.size.times { |i| wait_vblank if i == 1; seen += xs[i] || 100 }
            when :range then (0...xs.size).each { |i| wait_vblank if i == 1; seen += xs[i] || 100 }
            when :repeat then repeat(xs.size) { |i| wait_vblank if i == 1; seen += xs[i] || 100 }
            when :each then xs.each { |item| wait_vblank if item == 20; seen += item }
            when :each_with_index then xs.each_with_index { |item, i| wait_vblank if i == 1; seen += item }
            end
            done = true
          end
        end
      end
    end
    %i[times range repeat].each do |shape|
      stops("a walk that waits, its read not tested, #{shape}", /has no such item/, passes: 12) do
        xs = [10, 20, 30, 40]
        done = false
        seen = 0
        once_a_frame { xs.pop if xs.size > 1 }
        game_loop do
          unless done
            case shape
            when :times then xs.size.times { |i| wait_vblank if i == 1; seen += xs[i] }
            when :range then (0...xs.size).each { |i| wait_vblank if i == 1; seen += xs[i] }
            when :repeat then repeat(xs.size) { |i| wait_vblank if i == 1; seen += xs[i] }
            end
            done = true
          end
        end
      end
    end
  end

  # An object read past the end, or taken from an empty Array, is nil where a line asks it for
  # nil, through whatever names, fields and Arrays it goes on the way.
  class AnswerHunt
    attr_reader :out

    def initialize
      @foes = [AnswerFoe.new(1), AnswerFoe.new(20)]
      @crates = [AnswerCrate.new(3), AnswerCrate.new(40)]
      @stack = [AnswerCrate.new(5), AnswerCrate.new(60)]
      @queue = [@foes[0], @foes[1]]
      @waiting = [@foes[0]]
      @target = nil
      @holder = AnswerHolderOfFoe.new(@foes[0])
      @at = @out = 0
    end

    def next_place
      @at = (@at + 1) % 3
      @foes[0].heal
      @crates[0].hp += 1
      @queue.push(@foes[@at % 2]) if @at == 1 && @queue.size < 3
    end

    def play(shape)
      case shape
      when :tested_where_read then tested_where_read
      when :kept_in_a_local then kept_in_a_local
      when :returned_early then returned_early
      when :safe_navigation then @out += (@foes[@at]&.hp || 100)
      when :asked_nil then asked_nil
      when :another_instead then @out += (@foes[@at] || @foes[0]).hp
      when :two_names then two_names
      when :popped then popped
      when :shifted then shifted
      when :first_and_last then first_and_last
      when :popped_to_a_method then hit(@queue.pop)
      when :while_popped then while_popped
      when :until_empty then until_empty
      when :kept_in_a_name then kept_in_a_name
      when :kept_in_a_field then kept_in_a_field
      when :field_of_one_taken then field_of_one_taken
      when :moved_on then moved_on
      when :returned_by_a_method then returned_by_a_method
      when :picked_by_a_test then picked_by_a_test
      when :matched then matched
      when :given_nil_by_the_game then given_nil_by_the_game
      when :struct_changed then struct_changed
      when :struct_popped then struct_popped
      when :deleted_at then deleted_at
      when :sampled then sampled
      end
    end

    def tested_where_read
      if (foe = @foes[@at])
        @out += foe.hp
      else
        @out += 100
      end
    end

    def kept_in_a_local
      foe = @foes[@at]
      foe.heal if foe
      @out += @foes[1].hp
    end

    def returned_early
      return unless (foe = @foes[@at])

      @out += foe.hp
    end

    def asked_nil
      if @foes[@at].nil?
        @out += 100
      else
        @out += @foes[@at].hp
      end
    end

    def two_names
      first = @foes[@at]
      second = first
      @out += second.hp if second
      @out += 100 if first.nil?
    end

    def popped
      foe = @queue.pop
      @out += foe.hp if foe
    end

    def shifted
      foe = @queue.shift
      @out += foe.hp if foe
    end

    def first_and_last
      oldest = @queue.first
      newest = @queue.last
      @queue.pop
      @out += oldest.hp if oldest
      @out += newest.hp if newest
    end

    def hit(foe)
      return unless foe

      @out += foe.hp
    end

    def while_popped
      while (foe = @queue.pop)
        @out += foe.hp
      end
    end

    def until_empty
      foe = @queue.pop
      foe&.heal
      @out += @foes[0].hp
    end

    def kept_in_a_name
      @target = @queue.pop if @at == 2
      @out += @target.hp if @target
      @target&.heal
    end

    def kept_in_a_field
      @holder.foe = @foes[@at]
      @out += @holder.foe.hp if @holder.foe
    end

    def field_of_one_taken
      @holder.foe = @queue.pop
      @out += @holder.foe&.hp || 100
    end

    def moved_on
      foe = @foes[@at]
      @waiting << foe if foe && @waiting.size < 3
      last = @waiting.pop
      @out += last.hp if last
    end

    def the_foe_at(place) = @foes[place]

    def returned_by_a_method
      foe = the_foe_at(@at)
      @out += foe.hp if foe
    end

    def picked_by_a_test
      foe = @at > 0 ? @foes[@at] : nil
      @out += foe.hp if foe
    end

    def matched
      case @foes[@at]
      when nil then @out += 100
      else @out += 1
      end
    end

    # nil because the game gave the name nil, beside nil because the read was past the end.
    def given_nil_by_the_game
      foe = @foes[@at]
      foe = nil if @at == 1
      @out += foe ? foe.hp : 100
    end

    def struct_changed
      crate = @crates[@at]
      crate.hp += 2 if crate
      @out += @crates[0].hp + @crates[1].hp
    end

    def struct_popped
      crate = @stack.pop
      @out += crate.hp if crate
      @stack << AnswerCrate.new(@at) if @at == 0 && @stack.size < 3
    end

    def deleted_at
      foe = @queue.delete_at(@at)
      @out += foe.hp if foe
    end

    def sampled
      foe = @queue.sample
      @out += 1 if foe
      @queue.pop
    end
  end

  def test_an_object_read_past_the_end_is_nil_where_a_line_asks_for_nil
    %i[tested_where_read kept_in_a_local returned_early safe_navigation asked_nil another_instead two_names popped
       shifted first_and_last popped_to_a_method while_popped until_empty kept_in_a_name kept_in_a_field
       field_of_one_taken moved_on returned_by_a_method picked_by_a_test matched given_nil_by_the_game
       struct_changed struct_popped deleted_at sampled].each do |shape|
      agrees("an object or nil, #{shape}", reads: %i[out], passes: 7) do
        hunt = AnswerHunt.new
        out = 0
        game_loop do
          hunt.next_place
          hunt.play(shape)
          out = hunt.out
        end
      end
    end
  end

  # An object read past the end and kept in a field of another object is nil there too, asked
  # through the field.
  class AnswerSeeker
    attr_accessor :hp, :target, :next_one

    def initialize(hp)
      @hp = hp
      @target = nil
      @next_one = nil
    end
  end

  AnswerHook = Struct.new(:who, :k)

  class AnswerAim
    attr_reader :out

    def initialize
      @seekers = [AnswerSeeker.new(5), AnswerSeeker.new(6), AnswerSeeker.new(7)]
      @foes = [AnswerFoe.new(50), AnswerFoe.new(60)]
      @links = [AnswerHook.new(nil, 1), AnswerHook.new(nil, 2)]
      @queue = [AnswerFoe.new(8), AnswerFoe.new(9)]
      @at = @out = 0
    end

    def next_place
      @at = (@at + 1) % 5
      @foes[0].heal
    end

    def play(shape)
      case shape
      when :written_at_an_index then written_at_an_index
      when :next_unless_the_field then next_unless_the_field
      when :read_back_at_a_picked_place then read_back_at_a_picked_place
      when :written_through_a_name then written_through_a_name
      when :of_the_same_class then of_the_same_class
      when :in_a_record then in_a_record
      when :in_a_record_made_with_it then in_a_record_made_with_it
      when :linked then linked
      when :popped_into_a_field then popped_into_a_field
      end
    end

    def written_at_an_index
      @seekers[@at % 2].target = @foes[@at]
      @seekers.each { |seeker| @out += seeker.target ? 1 : 100 }
    end

    def next_unless_the_field
      @seekers.each { |seeker| seeker.target = @foes[@at] }
      @seekers.each do |seeker|
        next unless seeker.target

        @out += seeker.target.hp
      end
    end

    def read_back_at_a_picked_place
      @seekers.each { |seeker| seeker.target = @foes[@at] }
      found = @seekers[@at % 2].target
      @out += found ? found.hp : 1000
    end

    def written_through_a_name
      seeker = @seekers[@at % 2]
      seeker.target = @foes[@at]
      @out += seeker.target ? seeker.target.hp : 1000
    end

    def of_the_same_class
      @seekers.each { |seeker| seeker.next_one = @seekers[@at] }
      @seekers.each { |seeker| @out += seeker.next_one ? seeker.next_one.hp : 1000 }
    end

    def in_a_record
      @links[@at % 2].who = @foes[@at]
      @links.each { |link| @out += link.who ? link.who.hp : 1000 }
    end

    def in_a_record_made_with_it
      link = AnswerHook.new(@foes[@at], @at)
      @out += link.who ? link.who.hp : 1000
      @links[0] = link
      @out += @links[0].who&.hp || 7
    end

    def linked
      first = @seekers[@at]
      first.next_one = @seekers[@at + 1] if first
      seeker = @seekers[0]
      while seeker
        @out += seeker.hp
        seeker = seeker.next_one
      end
    end

    def popped_into_a_field
      @seekers[0].target = @queue.pop
      @out += @seekers[0].target ? 1 : 1000
    end
  end

  def test_an_object_field_given_a_read_past_the_end_is_nil_where_it_is_asked
    %i[written_at_an_index next_unless_the_field read_back_at_a_picked_place written_through_a_name of_the_same_class
       in_a_record in_a_record_made_with_it linked popped_into_a_field].each do |shape|
      agrees("an object field, #{shape}", reads: %i[out], passes: 7) do
        aim = AnswerAim.new
        out = 0
        game_loop do
          aim.next_place
          aim.play(shape)
          out = aim.out
        end
      end
    end
  end

  # A slot taken out of an Array is given to a new object only when no name holds it: one that
  # still does reads the object it was given, not the new one.
  def test_an_object_taken_out_and_still_held_is_not_the_next_one_made
    agrees("a popped object held while new ones are made", reads: %i[held newest], passes: 12) do
      queue = [AnswerCrate.new(1)]
      kept = nil
      made = 1
      held = newest = 0
      game_loop do
        kept = queue.pop if made % 3 == 1
        made += 1
        queue << AnswerCrate.new(made * 10) if queue.size < 2
        held = kept.hp if kept
        latest = queue.last
        newest = latest.hp if latest
      end
    end
  end

  def test_an_object_deleted_and_still_held_is_not_the_next_one_made
    agrees("delete_at held while new ones are made", reads: %i[held newest], passes: 14) do
      queue = [AnswerFoe.new(1), AnswerFoe.new(2)]
      kept = nil
      made = held = newest = 0
      game_loop do
        made += 1
        kept = queue.delete_at(made % 3) if made % 4 == 1
        queue << AnswerFoe.new(made * 10) if queue.size < 2
        held = kept ? kept.hp : -1
        latest = queue.last
        newest = latest.hp if latest
      end
    end
  end

  def test_nil_a_game_gives_an_object_field_beside_nil_past_the_end
    agrees("a field given nil, and a read past the end", reads: %i[out], passes: 9) do
      foes = [AnswerFoe.new(1), AnswerFoe.new(2)]
      holder = AnswerHolderOfFoe.new(foes[0])
      at = out = 0
      game_loop do
        at = (at + 1) % 4
        holder.foe = foes[at]
        holder.foe = nil if at == 1
        out += holder.foe ? holder.foe.hp : 100
      end
    end
  end

  def test_two_object_reads_past_the_end_are_equal
    agrees("two reads past the end compared", reads: %i[out], passes: 6) do
      foes = [AnswerFoe.new(1), AnswerFoe.new(2)]
      at = out = 0
      game_loop do
        at = (at + 1) % 3
        one = foes[at + 2]
        other = foes[at + 3]
        out += 1 if one == other
        out += 10 if one.equal?(other)
        out += 100 if one.nil? && other.nil?
      end
    end
  end

  def test_a_number_taken_out_at_a_place_past_the_end_is_nil_where_a_line_asks_for_nil
    agrees("delete_at of numbers, tested", reads: %i[out left], passes: 8) do
      items = [10, 20, 30, 40]
      at = out = left = 0
      game_loop do
        at = (at + 1) % 4
        taken = items.delete_at(at)
        out += taken || 1
        items << 5 if items.size < 2
        left = items.size
      end
    end
  end

  # An Array of objects holds no nil, and objects of one class, so neither is kept in silence.
  def test_nil_or_another_class_given_to_an_array_of_objects_is_refused
    refused("nil pushed onto an Array of objects", /is given a NilClass/) do
      queue = [AnswerFoe.new(1)]
      at = 0
      game_loop do
        at = (at + 1) % 3
        queue << nil if at == 1 && queue.size < 3
        foe = queue[at]
        at += foe.hp if foe
      end
    end
    refused("two classes in one Array read at a place", /AnswerFoe and AnswerCrate|one class|class/) do
      things = [AnswerFoe.new(1), AnswerCrate.new(2)]
      at = out = 0
      game_loop do
        at = (at + 1) % 3
        thing = things[at]
        out += thing.hp if thing
      end
    end
  end

  # The stop names the read as the game wrote it, and the two ways to go on past the end.
  def test_the_stop_at_a_read_past_the_end_names_the_read_and_how_to_go_on
    words = "`@items` has no such item, so `@items[@at]` gives nil in Ruby. The game stops, because it does not " \
            "test this read for nil. To fix this, write a value to use instead (`(@items[@at] || 0)`), or test the " \
            "index first (`if @at < @items.size`)."
    stops("a read by index", Regexp.new(Regexp.escape(words)), passes: 8) do
      past = AnswerNilNotHandled.new
      out = 0
      game_loop do
        past.next_place
        past.play(:kept_and_not_used)
        out = past.out
      end
    end
  end

  def test_the_stop_at_a_pop_of_an_empty_array_names_the_pop_and_how_to_go_on
    words = "`@queue` is empty, so `@queue.pop` gives nil in Ruby. The game stops, because it does not test this " \
            "read for nil. To fix this, write a value to use instead (`(@queue.pop || 0)`), or test first " \
            "(`unless @queue.empty?`)."
    stops("a pop", Regexp.new(Regexp.escape(words)), passes: 4) do
      past = AnswerNilNotHandled.new
      out = 0
      game_loop do
        past.next_place
        past.play(:popped)
        out = past.out
      end
    end
  end

  # Handing a read to a block, or looping while a read kept in a name is there, is refused while
  # the game builds, as it was before.
  class AnswerNilRefused
    attr_reader :out

    def initialize
      @items = [10, 20, 30]
      @at = @out = 0
    end

    def next_place
      @at = (@at + 1) % 6
      @items[0] = 10 + @at
    end

    def handed_to_a_block
      with(@items[@at]) { |value| @out += value if value }
    end

    def looped_while_there
      place = 0
      value = @items[place]
      while value
        @out += value
        place += 1
        value = @items[place]
      end
    end

    private def with(value)
      yield value
    end
  end

  def test_a_read_handed_to_a_block_is_refused
    refused("a read given to a block", /A value of this kind given to a block/) do
      past = AnswerNilRefused.new
      out = 0
      game_loop do
        past.next_place
        past.handed_to_a_block
        out = past.out
      end
    end
  end

  def test_a_loop_while_a_read_kept_in_a_name_is_there_is_refused
    refused("while value", /A loop on a number with no comparison/) do
      past = AnswerNilRefused.new
      out = 0
      game_loop do
        past.next_place
        past.looped_while_there
        out = past.out
      end
    end
  end

  # Two of one class, whose method's local is kept in one variable: what one is given past the end
  # of an Array says nothing of what the other holds.
  class AnswerHeldNumber
    attr_reader :held

    def initialize = @held = 0

    def fill(number)
      own = number
      own += 1 if own == 99
      @held = own
      nil
    end
  end

  def test_a_number_past_the_end_given_to_one_object_is_not_taken_for_another_s
    agrees("one asked for nil, the other the end of a Range", reads: %i[out], passes: 12) do
      one = AnswerHeldNumber.new
      two = AnswerHeldNumber.new
      items = [1, 2, 3]
      ends = [2, 1, 2]
      at = turn = out = 0
      game_loop do
        at = (at + 1) % 5
        turn = turn == 2 ? 0 : turn + 1
        items[0] = at
        ends[0] = at & 1
        one.fill(items[at])
        out += 1 if one.held.nil?
        two.fill(ends[turn])
        (0..two.held).each { |n| out += n }
      end
    end
  end

  # A letter read at a place the game works out, kept in a name and never used.
  class AnswerUnusedLetter
    WORD = "abc"

    attr_reader :out

    def initialize = @at = @out = 0

    def step
      @at = (@at + 1) % 3
      _letter = WORD[@at]
      @out += 1
    end
  end

  def test_a_letter_read_at_a_worked_out_place_and_never_used
    agrees("a letter no line uses", reads: %i[out], passes: 4) do
      word = AnswerUnusedLetter.new
      out = 0
      game_loop do
        word.step
        out = word.out
      end
    end
  end

  # Every object of Ruby has `rand`, as have `Kernel` and `Random`. Each range here has one number,
  # so what is drawn is known.
  class AnswerDraws
    attr_reader :sum

    def initialize = @sum = 0

    def step
      @sum += rand(7..7)
      @sum += self.rand(30...31)
      @sum += Random.rand(200..200)
      @sum += Kernel.rand(1000..1000)
      @sum += ::Kernel.rand(3000..3000)
      @sum += rand(1) + rand(-1)
      @sum += 10_000 if rand < 1
      @sum += 20_000 if rand(0) < 1
      @sum += 40_000 if Random.rand < 1
    end
  end

  def test_rand_in_a_method_of_a_plain_class
    agrees("rand in a class of the game's", reads: %i[out], passes: 3) do
      draws = AnswerDraws.new
      out = 0
      game_loop do
        draws.step
        out = draws.sum
      end
    end
  end

  # `rand` below or between numbers the game works out. Ruby's draws are other numbers, so a case
  # reads what is true of every draw: how many fell outside the range, and which ends came.
  AnswerSpeeds = Data.define(:slowest, :fastest)
  ANSWER_SPEEDS = [AnswerSpeeds.new(slowest: 2, fastest: 5), AnswerSpeeds.new(slowest: 10, fastest: 14),
                   AnswerSpeeds.new(slowest: 7, fastest: 7)].freeze

  # What is true of the draws from one range: `outside` counts the wrong ones, and `ends` is 11
  # once both ends came.
  class AnswerRangeSeen
    attr_reader :outside, :ends

    def initialize = @outside = @ends = @low_came = @high_came = 0

    def start = @low_came = @high_came = 0

    def note(drawn, low, high)
      @outside += 1 if drawn < low || drawn > high
      @low_came = 1 if drawn == low
      @high_came = 1 if drawn == high
      @ends = (@low_came * 10) + @high_came
    end
  end

  # Draws from the speeds of the model picked last, each class below in its own way.
  class AnswerDriver
    attr_reader :low, :high

    def initialize(random)
      @random = random
      @model = 0
      @kept = ANSWER_SPEEDS[0]
      @low = 2
      @high = 5
    end

    def pick(model)
      @model = model
      @kept = ANSWER_SPEEDS[model]
      @low = ANSWER_SPEEDS[model].slowest
      @high = ANSWER_SPEEDS[model].fastest
    end

    def draw = rand(ANSWER_SPEEDS[@model].slowest..ANSWER_SPEEDS[@model].fastest)
  end

  class AnswerDriverOfKeptRecord < AnswerDriver
    def draw = rand(@kept.slowest..@kept.fastest)
  end

  class AnswerDriverOfLocals < AnswerDriver
    def draw
      low = ANSWER_SPEEDS[@model].slowest
      high = ANSWER_SPEEDS[@model].fastest
      rand(low..high)
    end
  end

  class AnswerDriverOfArguments < AnswerDriver
    def draw = between(@low, @high)
    def between(low, high) = rand(low..high)
  end

  class AnswerDriverWithoutTheEnd < AnswerDriver
    def high = @high + 1 - 1
    def draw = rand(@low...(@high + 1))
  end

  class AnswerDriverBelow < AnswerDriver
    def low = 0
    def high = @high - 1
    def draw = rand(@high)
  end

  class AnswerDriverByKernel < AnswerDriver
    def draw = Kernel.rand(@low..@high)
  end

  class AnswerDriverByRandom < AnswerDriver
    def draw = Random.rand(@low..@high)
  end

  class AnswerDriverBySetupsRandom < AnswerDriver
    def draw = @random.rand(@low..@high)
  end

  # Every draw of `driver.draw` is in the range of the model of that pass, and both its ends come.
  private def draws_inside_the_range(kind)
    agrees("rand of numbers worked out: #{kind}", reads: %i[outside ends], passes: 3) do
      driver = kind.new(Random.new(5))
      drawn = AnswerRangeSeen.new
      turn = outside = ends = 0
      game_loop do
        driver.pick(turn)
        drawn.start
        90.times { drawn.note(driver.draw, driver.low, driver.high) }
        outside = drawn.outside
        ends = drawn.ends
        turn = (turn + 1) % 3
      end
    end
  end

  def test_rand_in_a_method_between_numbers_of_a_record = draws_inside_the_range(AnswerDriver)
  def test_rand_in_a_method_between_numbers_of_a_kept_record = draws_inside_the_range(AnswerDriverOfKeptRecord)
  def test_rand_in_a_method_between_two_locals = draws_inside_the_range(AnswerDriverOfLocals)
  def test_rand_in_a_method_another_method_calls_between_its_arguments = draws_inside_the_range(AnswerDriverOfArguments)
  def test_rand_in_a_method_up_to_a_number_left_out = draws_inside_the_range(AnswerDriverWithoutTheEnd)
  def test_rand_in_a_method_below_a_number_worked_out = draws_inside_the_range(AnswerDriverBelow)
  def test_kernel_rand_between_numbers_worked_out = draws_inside_the_range(AnswerDriverByKernel)
  def test_random_rand_between_numbers_worked_out = draws_inside_the_range(AnswerDriverByRandom)
  def test_rand_of_a_random_of_setup_between_numbers_worked_out = draws_inside_the_range(AnswerDriverBySetupsRandom)

  # The same draw written in the loop, in a `func` and in a scene.
  def test_rand_in_the_loop_between_numbers_worked_out
    agrees("rand(low..high) in the loop", reads: %i[outside ends], passes: 3) do
      drawn = AnswerRangeSeen.new
      turn = outside = ends = 0
      game_loop do
        drawn.start
        90.times do
          drawn.note(rand(ANSWER_SPEEDS[turn].slowest..ANSWER_SPEEDS[turn].fastest), ANSWER_SPEEDS[turn].slowest, ANSWER_SPEEDS[turn].fastest)
        end
        outside = drawn.outside
        ends = drawn.ends
        turn = (turn + 1) % 3
      end
    end
  end

  def test_rand_in_the_loop_below_a_number_worked_out
    agrees("rand(n) and rand(low...high) in the loop", reads: %i[outside ends others], passes: 3) do
      drawn = AnswerRangeSeen.new
      other = AnswerRangeSeen.new
      turn = outside = ends = others = 0
      game_loop do
        low = ANSWER_SPEEDS[turn].slowest
        high = ANSWER_SPEEDS[turn].fastest
        drawn.start
        other.start
        90.times do
          drawn.note(rand(high), 0, high - 1)
          other.note(rand(low...(high + 1)), low, high)
        end
        outside = drawn.outside + other.outside
        ends = drawn.ends
        others = other.ends
        turn = (turn + 1) % 3
      end
    end
  end

  def test_rand_in_a_func_and_in_a_scene_between_numbers_worked_out
    agrees("rand(low..high) in a func and a scene", reads: %i[outside ends others], passes: 3) do
      drawn = AnswerRangeSeen.new
      other = AnswerRangeSeen.new
      driver = AnswerDriver.new(nil)
      turn = outside = ends = others = 0
      mode = :play
      func(:draw_some) do
        drawn.start
        90.times { drawn.note(rand(driver.low..driver.high), driver.low, driver.high) }
      end
      scene(:play) do
        other.start
        90.times { other.note(driver.draw, driver.low, driver.high) }
      end
      game_loop do
        driver.pick(turn)
        call :draw_some
        call mode
        outside = drawn.outside + other.outside
        ends = drawn.ends
        others = other.ends
        turn = (turn + 1) % 3
      end
    end
  end

  # Two numbers picked on one line, in a loop whose lines the build reads twice.
  def test_rand_between_two_locals_of_a_loop
    agrees("times { low = ; high = ; rand(low..high) }", reads: %i[outside ends], passes: 3) do
      drawn = AnswerRangeSeen.new
      turn = outside = ends = 0
      game_loop do
        drawn.start
        90.times do
          low = ANSWER_SPEEDS[turn].slowest
          high = ANSWER_SPEEDS[turn].fastest
          drawn.note(rand(low..high), low, high)
        end
        outside = drawn.outside
        ends = drawn.ends
        turn = (turn + 1) % 3
      end
    end
  end

  # The `if` round the call is a test on the way to the draw, as one round the draw itself is.
  def test_rand_in_a_func_called_under_a_test_stops_where_nothing_is_left_to_draw
    stops("func { rand(n) }, called under an if", /`rand` was given 0, which it does not take.*To fix this/, passes: 3) do
      numbers = [9, 0]
      turn = out = 0
      func(:draw_one) { out = rand(numbers[turn]) }
      game_loop do
        call :draw_one if out < 100
        turn = 1
      end
    end
  end

  def test_rand_in_a_func_called_under_no_test_is_refused_a_number_that_leaves_nothing
    refused("func { rand(n) }, called under an if and under none", /`rand` can be given 0, which it does not take/) do
      numbers = [9, 0]
      turn = out = 0
      func(:draw_one) { out = rand(numbers[turn]) }
      game_loop do
        call :draw_one if out < 100
        call :draw_one
        turn = 1
      end
    end
  end

  # The test is two routines up from the draw, and every call of the routine between is under it.
  def test_rand_in_a_func_under_a_test_two_calls_up_stops_where_nothing_is_left_to_draw
    stops("func { rand(n) }, under an if two calls up", /`rand` was given 0, which it does not take.*To fix this/, passes: 3) do
      numbers = [9, 0]
      turn = out = 0
      func(:draw_one) { out = rand(numbers[turn]) }
      func(:draw_for_the_pass) { call :draw_one }
      game_loop do
        call :draw_for_the_pass if out < 100
        turn = 1
      end
    end
  end

  def test_rand_in_a_func_two_calls_up_under_no_test_is_refused
    refused("func { rand(n) }, one call two up under no if", /`rand` can be given 0, which it does not take/) do
      numbers = [9, 0]
      turn = out = 0
      func(:draw_one) { out = rand(numbers[turn]) }
      func(:draw_for_the_pass) { call :draw_one }
      game_loop do
        call :draw_for_the_pass if out < 100
        call :draw_for_the_pass
        turn = 1
      end
    end
  end

  # Two routines that call each other: the one call from outside them is what tells.
  def test_rand_in_a_func_that_calls_itself_through_another_under_a_test_of_the_caller
    stops("two funcs that call each other, called under an if", /`rand` was given 0, which it does not take.*To fix this/, passes: 3) do
      numbers = [9, 0]
      turn = out = left = 0
      func(:draw_one) do
        out = rand(numbers[turn])
        left -= 1
        call :draw_again if left > 0
      end
      func(:draw_again) { call :draw_one }
      game_loop do
        left = 2
        call :draw_one if out < 100
        turn = 1
      end
    end
  end

  def test_rand_in_a_func_that_calls_itself_through_another_under_no_test_is_refused
    refused("two funcs that call each other, called under no if", /`rand` can be given 0, which it does not take/) do
      numbers = [9, 0]
      turn = out = left = 0
      func(:draw_one) do
        out = rand(numbers[turn])
        left -= 1
        call :draw_again if left > 0
      end
      func(:draw_again) { call :draw_one }
      game_loop do
        left = 2
        call :draw_one
        turn = 1
      end
    end
  end

  # A `call` of a Symbol the game works out runs the routine too, and under no test here.
  def test_rand_in_a_func_also_called_by_name_under_no_test_is_refused
    refused("func { rand(n) }, called under an if and by name", /`rand` can be given 0, which it does not take/) do
      numbers = [9, 0]
      turn = out = 0
      job = :draw_one
      func(:draw_one) { out = rand(numbers[turn]) }
      func(:draw_none) { out = 1 }
      func(:run_job) { call job }
      game_loop do
        call :draw_one if out < 100
        call :run_job
        job = turn > 0 ? :draw_none : :draw_one
        turn = 1
      end
    end
  end

  # Ruby gives nil for `rand(5..3)`, a fraction for `rand(0)` and 0 to 2 for `rand(-3)`. The game
  # stops on each, since the number it would give is another one.
  class AnswerDrawsAtLast
    attr_reader :drawn

    def initialize(numbers)
      @numbers = numbers
      @turn = @drawn = 0
    end

    def below
      @drawn = rand(@numbers[@turn])
      @turn = 1
    end

    def between
      @drawn = rand(5..@numbers[@turn])
      @turn = 1
    end
  end

  def test_rand_in_a_method_stops_where_the_numbers_leave_nothing_to_draw
    { "0" => [9, 0], "-3" => [9, -3] }.each do |written, numbers|
      stops("rand(n), n = #{written} on the second pass", /`rand` was given #{written}, which it does not take.*To fix this/, passes: 3) do
        draws = AnswerDrawsAtLast.new(numbers)
        out = 0
        game_loop do
          draws.below if out < 100
          out = draws.drawn
        end
      end
    end
    stops("rand(5..n), n = 3 on the second pass", /`rand` was given 3, which it does not take.*To fix this/, passes: 3) do
      draws = AnswerDrawsAtLast.new([9, 3])
      out = 0
      game_loop do
        draws.between if out < 100
        out = draws.drawn
      end
    end
  end

  # A range the build can list, whose numbers are not all whole or have no end, says what it was
  # given in the words of a range, in a method and in the loop.
  class AnswerDrawsOfOddRanges
    def initialize
      @speeds = [2.5, 4.5]
      @lows = [1, 3]
      @turn = 0
    end

    def fractions = rand(1..@speeds[@turn])
    def endless = rand(@lows[@turn]..)
  end

  def test_rand_of_a_range_that_is_not_of_whole_numbers_says_what_it_was_given
    words = /needs a range of whole numbers, like 0\.\.9 or 0\.\.\.10\. You gave 1\.\.2\.5\./
    refused("a method's rand(1..@speeds[@turn])", words) do
      draws = AnswerDrawsOfOddRanges.new
      out = 0
      game_loop { out = draws.fractions }
    end
    refused("rand(1..speeds[t]) in the loop", words) do
      speeds = [2.5, 4.5]
      t = out = 0
      game_loop do
        out = rand(1..speeds[t])
        t = 1
      end
    end
  end

  def test_rand_of_a_range_with_no_end_says_what_it_was_given
    words = /needs a range of whole numbers, like 0\.\.9 or 0\.\.\.10\. You gave 1\.\.\./
    refused("a method's rand(@lows[@turn]..)", words) do
      draws = AnswerDrawsOfOddRanges.new
      out = 0
      game_loop { out = draws.endless }
    end
    refused("rand(lows[t]..) in the loop", words) do
      lows = [1, 3]
      t = out = 0
      game_loop do
        out = rand(lows[t]..)
        t = 1
      end
    end
  end

  # A game may name a module of its own `Kernel`, and its `rand` is then its own.
  module OwnKernel
    module Kernel
      def self.rand(number) = number * 10
    end

    class Tens
      def of(number) = Kernel.rand(number)
    end
  end

  def test_a_games_own_module_named_kernel_draws_nothing
    agrees("the game's own Kernel.rand", reads: %i[m], passes: 3, on: COMPILER) do
      tens = OwnKernel::Tens.new
      m = 0
      game_loop { m += tens.of(5) }
    end
  end

  # Setup's count of a class's objects is known, so the room the game keeps them in holds them all
  # and the game names no size.
  AnswerTurn = Struct.new(:low)

  class AnswerTurns
    attr_reader :total

    def initialize
      @tallies = Array.new(20) { AnswerTurn.new(0) }
      @depth = 0
      @total = 0
    end

    def step
      @tallies[@depth].low += @depth
      @total += @tallies[@depth].low
      @depth = (@depth + 1) % 20
    end

    # As #step, and one Array item in every thirty is a new object.
    def step_replacing
      step
      @tallies[@depth] = AnswerTurn.new(@total % 7) if @total % 30 < 10
    end
  end

  def test_twenty_objects_setup_made_in_a_class_need_no_room_set
    agrees("twenty objects in a class", reads: %i[out], passes: 25) do
      tallies = AnswerTurns.new
      out = 0
      game_loop do
        tallies.step
        out = tallies.total
      end
    end
  end

  def test_twenty_objects_setup_made_in_the_game_block_need_no_room_set
    agrees("twenty objects in the game block", reads: %i[out], passes: 25) do
      tallies = Array.new(20) { AnswerTurn.new(0) }
      depth = 0
      out = 0
      game_loop do
        tallies[depth].low += depth
        out += tallies[depth].low
        depth = (depth + 1) % 20
      end
    end
  end

  def test_a_game_that_makes_more_objects_than_its_twenty_needs_no_room_set
    agrees("twenty objects and more made", reads: %i[out], passes: 60) do
      tallies = AnswerTurns.new
      out = 0
      game_loop do
        tallies.step_replacing
        out = tallies.total
      end
    end
  end

  AnswerDot = Struct.new(:x, :y)

  # A class made in play whose setup made as many objects as a room holds with no size given, and
  # one fewer and one more: each needs a slot over them for the object made.
  def test_seven_objects_with_one_made_anew_need_no_room_set = agrees_replacing_one_of(7)
  def test_eight_objects_with_one_made_anew_need_no_room_set = agrees_replacing_one_of(8)
  def test_nine_objects_with_one_made_anew_need_no_room_set = agrees_replacing_one_of(9)

  private def agrees_replacing_one_of(count)
    agrees("#{count} objects, one made anew each pass", reads: %i[m], passes: 20) do
      dots = Array.new(count) { |i| AnswerDot.new(i, i) }
      t = 0
      m = 0
      game_loop do
        t += 1
        dots[t % count] = AnswerDot.new(t, 1)
        m = 0
        dots.each { |dot| m += (dot.x * 3) + dot.y }
      end
    end
  end

  def test_equality_questions_on_game_numbers
    agrees("uniq and index", reads: %i[m n]) do
      a = 3
      b = 3
      m = n = 0
      game_loop do
        a += 1 if pressed(:a)
        m = [a, b].uniq.size
        n = [b, a].index(a)
      end
    end
  end

  # --- `sample` ---

  # The game's random numbers are not Ruby's, so each case holds `sample` to the item at a place
  # `rand` draws from the same seed, and to the draw after it: one number is drawn, once.
  def test_sample_is_the_item_at_a_random_place
    agrees("sample", reads: %i[same after colored], passes: 6) do
      numbers = [30, 10, 40, 15, 90]
      colors = %i[red green blue]
      pass = same = after = colored = 0
      game_loop do
        pass += 1
        seed pass
        one = numbers.sample
        next_one = rand(1000)
        seed pass
        same += 1 if one == numbers[rand(0...numbers.size)]
        after += 1 if next_one == rand(1000)
        colored += 1 if %i[red green blue].include?(colors.sample)
      end
    end
  end

  def test_sample_of_an_array_the_game_changes
    agrees("sample, changed items", reads: %i[same sum], passes: 6) do
      numbers = [30, 10, 40]
      pass = same = sum = 0
      game_loop do
        pass += 1
        numbers[pass % 3] += 1
        seed pass
        one = numbers.sample
        seed pass
        same += 1 if one == numbers[rand(0...3)]
        sum = numbers.sum
      end
    end
  end

  def test_sample_of_an_array_that_grows_and_empties
    agrees("sample, changed size", reads: %i[same empty size], passes: 14) do
      numbers = Array.new(capacity: 4)
      pass = same = empty = size = 0
      game_loop do
        pass += 1
        if pass % 7 < 4 then numbers << (pass * 3)
        elsif !numbers.empty? then numbers.shift
        end
        seed pass
        one = numbers.sample
        empty += 1 if one.nil?
        seed pass
        same += 1 if numbers.size == 3 && one == numbers[rand(0...3)]
        same += 10 if one && numbers.include?(one)
        size = numbers.size
      end
    end
  end

  def test_sample_of_one_of_two_arrays_one_of_them_empty
    agrees("sample, picked Array", reads: %i[empty found], passes: 6) do
      full = [4, 6]
      none = []
      pass = empty = found = 0
      game_loop do
        pass += 1
        from = pass.odd? ? full : none
        one = from.sample
        if one.nil? then empty += 1
        elsif one.between?(4, 6) then found += 1
        end
      end
    end
  end

  def test_sample_of_an_empty_array
    agrees("sample, empty Array", reads: %i[given], passes: 3) do
      none = []
      given = 0
      game_loop { given += none.sample || 5 }
    end
  end

  def test_sample_of_structs
    # Which of the three moves is by chance, so only their sum is held to Ruby's.
    agrees("sample, Structs", reads: %i[total], passes: 6, wrong_by_name: %i[points]) do
      points = [AnswerPlain.new(1, 2), AnswerPlain.new(3, 4), AnswerPlain.new(5, 6)]
      total = 0
      game_loop do
        points.sample.x += 10
        total = points.sum { |point| point.x }
      end
    end
  end

  def test_sample_of_structs_that_come_and_go
    agrees("sample, Structs that come and go", reads: %i[empty held named], passes: 12, wrong_by_name: %i[points one]) do
      points = Array.new(capacity: 4)
      pass = empty = held = named = 0
      game_loop do
        pass += 1
        if pass % 6 < 3 then points << AnswerPlain.new(pass, 0)
        elsif !points.empty? then points.shift
        end
        one = points.sample
        one.y += 1 if one
        empty += 1 if one.nil?
        named += points.sample ? 1 : 100
        held = points.size
        named += 1000 if (points.sample&.x || 0).zero?
      end
    end
  end

  def test_sample_given_a_count_or_a_generator_is_refused
    refused("sample(2)", /argument `2` of `sample` is not built.*write `numbers\.sample`/m) do
      numbers = [1, 2, 3]
      kept = 0
      game_loop { kept = numbers.sample(2).size }
    end
    refused("sample(random:)", /argument `random: random` of `sample` is not built.*write `numbers\.sample`/m) do
      numbers = [1, 2, 3]
      random = Random.new(4)
      kept = 0
      game_loop { kept = numbers.sample(random: random) }
    end
  end

  # --- Arrays of Structs ---

  # A name that can be either of two Arrays of Structs cannot be given a thing yet.
  def test_a_thing_added_to_a_name_that_holds_one_of_two_arrays_of_structs_is_refused
    refused("a, b = b, a then a << s", /`a` or `b` holds one of several Arrays of AnswerPoint.*under a name of its own/m) do
      a = Array.new(capacity: 4)
      b = Array.new(capacity: 4)
      game_loop do
        a << AnswerPoint.new(1, 1, 0) if a.size < 2
        a, b = b, a
      end
    end
  end

  def test_a_thing_kept_past_its_walk
    agrees("last = s after a walk", reads: %i[out]) do
      pts = Array.new(capacity: 4)
      out = 0
      game_loop do
        pts.clear
        pts << AnswerPoint.new(10, 0, 0)
        pts << AnswerPoint.new(20, 0, 0)
        last = nil
        pts.each { |s| last = s }
        out = last.x
      end
    end
  end

  def test_a_thing_kept_under_a_test
    agrees("pick = s if s.x == 10", reads: %i[out], passes: 1) do
      pts = Array.new(capacity: 4)
      out = 0
      game_loop do
        pts << AnswerPoint.new(10, 0, 0)
        pts << AnswerPoint.new(20, 0, 0)
        pick = nil
        pts.each { |s| pick = s if s.x == 10 }
        out = pick.x
      end
    end
  end

  def test_things_compared
    agrees("==, eql? and equal? between things", reads: %i[same alike one], passes: 1) do
      pts = Array.new(capacity: 4)
      same = alike = one = 0
      game_loop do
        pts << AnswerPoint.new(10, 0, 0)
        pts << AnswerPoint.new(10, 0, 0)
        pts.each { |a| pts.each { |b| same += 1 if a == b } }
        pts.each { |a| alike += 1 if a.eql?(a) }
        pts.each { |a| pts.each { |b| one += 1 if a.equal?(b) } }
      end
    end
  end

  def test_a_thing_from_a_local_or_with_tap
    agrees("a thing put in from a local, or changed with tap", reads: %i[pts], passes: 1) do
      pts = Array.new(capacity: 4)
      game_loop do
        s = AnswerPoint.new(10, 0, 0)
        pts << s
        pts << AnswerPoint.new(1, 0, 0).tap { |p| p.x = 9 }
      end
    end
  end

  def test_things_moved_between_arrays
    agrees("a.each { |s| b << s }", reads: %i[out out2]) do
      a = Array.new(capacity: 4)
      b = Array.new(capacity: 4)
      out = out2 = 0
      game_loop do
        a.clear
        b.clear
        a << AnswerPoint.new(10, 0, 0)
        a.each { |s| b << s }
        out = b.size
        b.each { |s| out2 = s.x }
      end
    end
  end

  # Ruby makes y a Float the first time it adds one; the game keeps a field one kind, so it says
  # where to write `.to_f`.
  def test_a_fraction_added_to_a_whole_field
    agrees("s.y += s.vy, vy given 0.5 in a walk", reads: %i[started]) do
      pts = Array.new(capacity: 4)
      started = 0
      game_loop do
        if started == 0
          pts << AnswerPoint.new(10, 0, 0)
          started = 1
        end
        pts.each do |s|
          s.vy = 0.5
          s.y += s.vy
        end
      end
    end
  end

  def test_an_array_filled_while_building
    agrees("filled while building, read in the game", reads: %i[out]) do
      walls = Array.new(capacity: 4)
      walls << AnswerPoint.new(1, 2, 3)
      walls << AnswerPoint.new(4, 5, 6)
      out = 0
      game_loop { walls.each { |w| out += w.x } }
    end
  end

  def test_two_shifts_in_a_walk
    agrees("two shifts in one turn of a walk", reads: %i[out]) do
      pts = Array.new(capacity: 4)
      out = 0
      game_loop do
        pts.clear
        pts << AnswerPoint.new(1, 0, 0)
        pts << AnswerPoint.new(2, 0, 0)
        pts << AnswerPoint.new(3, 0, 0)
        pts.each do |s|
          pts.shift if s.x == 1
          pts.shift if s.x == 1
        end
        out = pts.size
      end
    end
  end

  def test_first_of_an_array
    agrees("pts.first.x", reads: %i[out]) do
      pts = Array.new(capacity: 4)
      out = 0
      game_loop do
        pts.clear
        pts << AnswerPoint.new(7, 0, 0)
        out = pts.first.x
      end
    end
  end

  def test_delete_if_in_a_walk
    agrees("delete_if inside each", reads: %i[out], passes: 1) do
      pts = Array.new(capacity: 4)
      out = 0
      game_loop do
        pts << AnswerPoint.new(1, 0, 0)
        pts << AnswerPoint.new(2, 0, 0)
        pts.each { pts.delete_if { |t| t.x == 2 } }
        out = pts.size
      end
    end
  end

  def test_a_structs_method_calling_another
    agrees("step asks speed", reads: %i[out], passes: 3) do
      ms = Array.new(capacity: 2)
      out = started = 0
      game_loop do
        if started == 0
          ms << AnswerMover.new(4, 0)
          started = 1
        end
        ms.each(&:step)
        ms.each { |m| out = m.x }
      end
    end
  end

  def test_a_field_called_index
    agrees("a member named index", reads: %i[out out2], passes: 1) do
      cards = Array.new(capacity: 4)
      out = out2 = 0
      game_loop do
        cards << AnswerCard.new(1, 2, 7)
        cards.each { |c| out = c.index }
        cards.each { |c| c.index += 1 }
        cards.each { |c| out2 = c.index }
      end
    end
  end

  def test_members_named_as_a_things_own_words
    agrees("members named left, move, capacity and rate", reads: %i[boxes total], passes: 2) do
      boxes = Array.new(capacity: 4)
      total = started = 0
      game_loop do
        if started == 0
          boxes << AnswerBox.new(1, 2, 3, 4)
          started = 1
        end
        boxes.each do |b|
          b.left += b.rate
          b.move += 1
          total = b.left + b.move + b.capacity
        end
      end
    end
  end

  def test_two_sorts_on_one_line
    agrees("two sort_by! on one line", reads: %i[first]) do
      sparks = Array.new(capacity: 4)
      first = started = 0
      game_loop do
        if started == 0
          [[3, 10], [1, 30], [2, 20]].each { |x, y| sparks << AnswerPoint.new(x, y, 0) }
          started = 1
        end
        sparks.sort_by! { |s| -s.y }; sparks.sort_by! { |s| -s.x }
        first = 0
        sparks.each { |s| first = s.x if first == 0 }
      end
    end
  end

  def test_sort_by_several_fields
    agrees("sort_by! { [s.y, -s.x] }", reads: %i[o1 o2 o3 o4]) do
      sparks = Array.new(capacity: 6)
      started = o1 = o2 = o3 = o4 = 0
      game_loop do
        if started == 0
          [[1, 20], [2, 10], [3, 20], [4, 10]].each { |x, y| sparks << AnswerPoint.new(x, y, 0) }
          started = 1
        end
        sparks.sort_by! { |s| [s.y, -s.x] }
        sparks.each_with_index do |s, at|
          o1 = s.x if at == 0
          o2 = s.x if at == 1
          o3 = s.x if at == 2
          o4 = s.x if at == 3
        end
      end
    end
  end

  def test_a_sort_in_a_routine_called_in_a_walk
    agrees("sort in a func called inside a walk", reads: %i[visits started]) do
      sparks = Array.new(capacity: 4)
      visits = started = 0
      func :order do
        sparks.sort_by!(&:y)
      end
      game_loop do
        if started == 0
          [[1, 30], [2, 20], [3, 10]].each { |x, y| sparks << AnswerPoint.new(x, y, 0) }
          started = 1
        end
        visits = 0
        sparks.each do |s|
          visits = (visits * 10) + s.x
          call :order if s.x == 1
        end
      end
    end
  end

  # AnswerLow's `<=>` is in a game file, so the build reads it as game code, as a real game's is.
  def test_sort_by_the_structs_own_order
    agrees("sort! by the Struct's <=>", reads: %i[a b]) do
      s = Array.new(capacity: 3)
      started = a = b = 0
      game_loop do
        if started == 0
          [[30, 2], [10, 1], [50, 0]].each { |x, y| s << AnswerLow.new(x, y) }
          started = 1
        end
        s.sort!
        s.each_with_index do |t, at|
          a = t.x if at == 0
          b = t.x if at == 2
        end
      end
    end
  end

  # No two are level where the answer is read: Ruby does not say which of two level things is first.
  def test_sort_with_a_comparing_block
    agrees("sort! { |p, q| q.y <=> p.y }", reads: %i[a]) do
      s = Array.new(capacity: 3)
      started = a = 0
      game_loop do
        if started == 0
          [[30, 2], [10, 3], [50, 2]].each { |x, y| s << AnswerLow.new(x, y) }
          started = 1
        end
        s.sort! { |p, q| q.y <=> p.y }
        s.each_with_index { |t, at| a = t.x if at == 0 }
      end
    end
  end

  def test_max_of_things_takes_the_first_of_ties
    agrees("max of Comparable things, and max with a block", reads: %i[a b]) do
      s = Array.new(capacity: 3)
      started = a = b = 0
      game_loop do
        if started == 0
          [[30, 2], [10, 1], [50, 2]].each { |x, y| s << AnswerLow.new(x, y) }
          started = 1
        end
        a = s.max.x
        b = s.max { |p, q| p.x <=> q.x }.x
      end
    end
  end

  def test_eql_compares_every_field
    agrees("eql? against the min", reads: %i[a]) do
      s = Array.new(capacity: 3)
      started = a = 0
      game_loop do
        if started == 0
          s << AnswerLow.new(1, 2)
          s << AnswerLow.new(3, 2)
          started = 1
        end
        a = 0
        first = s.min
        s.each { |t| a += 1 if t.eql?(first) }
      end
    end
  end

  # The order a game can sort by is fields compared one by one, so the refusal shows the
  # same order written that way, `other.y <=> y`.
  def test_a_turned_round_order
    agrees("sort! by -(y <=> other.y)", reads: %i[started a]) do
      s = Array.new(capacity: 3)
      started = a = 0
      game_loop do
        if started == 0
          [[30, 2], [10, 3], [50, 2]].each { |x, y| s << AnswerHigh.new(x, y) }
          started = 1
        end
        s.sort!
        s.each_with_index { |t, at| a = t.x if at == 0 }
      end
    end
  end

  def test_min_of_two_is_refused
    agrees("min(2)", reads: %i[b]) do
      s = Array.new(capacity: 3)
      started = b = 0
      game_loop do
        if started == 0
          s << AnswerLow.new(1, 2)
          started = 1
        end
        b = s.min(2).size
      end
    end
  end

  def test_an_order_that_changes_a_field_is_refused
    refused("<=> with a side effect", /<=>/) do
      s = Array.new(capacity: 3)
      started = 0
      game_loop do
        if started == 0
          s << AnswerCounted.new(1, 2, 0)
          started = 1
        end
        s.sort!
      end
    end
  end

  def test_clamp_between_two_things
    agrees("clamp between two different things", reads: %i[started a]) do
      s = Array.new(capacity: 3)
      started = a = 0
      game_loop do
        if started == 0
          s << AnswerLow.new(1, 2)
          started = 1
        end
        a = s.min.clamp(s.max, s.min).x
      end
    end
  end

  def test_clamp_a_thing_by_a_range_of_things
    agrees("clamp by a Range of things", reads: %i[started a b], passes: 3) do
      s = Array.new(capacity: 3)
      started = a = b = 0
      game_loop do
        if started == 0
          s << AnswerLow.new(1, 2)
          s << AnswerLow.new(7, 9)
          started = 1
        end
        a = s.first.clamp(s.last..s.last).x
        b = s.last.clamp(s.first..s.last).x
      end
    end
  end

  def test_clamp_a_thing_by_an_exclusive_range_stops
    stops("clamp by an exclusive Range of things", /cannot clamp with an exclusive range \(ArgumentError\)/, passes: 1) do
      s = Array.new(capacity: 3)
      started = a = 0
      game_loop do
        if started == 0
          s << AnswerLow.new(1, 2)
          s << AnswerLow.new(7, 9)
          started = 1
        end
        a = s.first.clamp(s.first...s.last).x
      end
    end
  end

  def test_a_full_array_of_structs_stops
    stops("a push onto a full Array of Structs", /`pts` is full/, passes: 1) do
      pts = Array.new(capacity: 2)
      game_loop do
        pts << AnswerPoint.new(1, 0, 0)
        pts << AnswerPoint.new(2, 0, 0)
        pts << AnswerPoint.new(3, 0, 0)
      end
    end
  end

  def test_a_push_in_a_walk_with_room
    agrees("a push in a walk is one of the things at once", reads: %i[nines newest pts], passes: 1) do
      pts = Array.new(capacity: 4)
      nines = newest = 0
      2.times { |n| pts << AnswerPoint.new(n, 0, 0) }
      game_loop do
        pts.each do |s|
          if s.x == 0
            pts << AnswerPoint.new(9, 0, 0)
            nines = pts.count { |t| t.x == 9 }
            pts.reverse_each { |t| newest = t.x if newest == 0 }
          end
        end
      end
    end
  end

  def test_a_shift_then_a_push_in_a_walk_of_a_full_array
    agrees("shift then << in a walk of a full Array", reads: %i[pts], passes: 1) do
      pts = Array.new(capacity: 4)
      4.times { |n| pts << AnswerPoint.new(n, 0, 0) }
      game_loop do
        pts.each do |s|
          if s.x == 0
            pts.shift
            pts << AnswerPoint.new(9, 0, 0)
          end
        end
      end
    end
  end

  def test_an_object_pushing_into_arrays_it_is_handed
    agrees("initialize pushes into handed Arrays", reads: %i[notes pts], passes: 4) do
      notes = Array.new(capacity: 8)
      pts = Array.new(capacity: 8)
      game_loop do
        AnswerHanded.new(notes, pts, 7)
        # Never true: these lines tell the build both are Arrays the game changes.
        if notes.size > 8
          notes << 1
          pts << AnswerPoint.new(1, 0, 0)
        end
      end
    end
  end

  # --- a block written `&:name` ---

  def test_an_order_by_a_method_of_the_struct_answers_as_ruby
    agrees("draw_in_order by a method's name", reads: %i[seen], passes: 3) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      squares = Array.new(capacity: 4)
      draw_in_order(squares, &:nearness)
      seen = 0
      game_loop do
        squares << AnswerDrawn.new(8, 8, 1) if squares.size < 3
        squares.each { |square| square.near += 1 }
        seen = 0
        squares.each { |square| seen += square.nearness }
      end
    end
  end

  def test_an_order_by_a_method_that_changes_the_game_is_refused
    refused("draw_in_order by a method that writes", /A `draw_in_order` block that changes the game/) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      squares = Array.new(capacity: 4)
      draw_in_order(squares, &:advance)
      game_loop { squares << AnswerDrawn.new(8, 8, 1) if squares.empty? }
    end
  end

  def test_an_order_of_an_array_written_below_the_game_loop_is_refused
    refused("draw_in_order of an Array below game_loop", /To fix this, write `draw_in_order` above `game_loop`, outside every `scene` and `func`\./) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      squares = Array.new(capacity: 4)
      game_loop do
        draw_in_order(squares) { |square| square.y }
        squares << AnswerDrawn.new(8, 8, 1) if squares.empty?
      end
    end
  end

  def test_an_order_of_an_array_written_in_a_scene_is_refused
    refused("draw_in_order of an Array in a scene", /To fix this, write `draw_in_order` above `game_loop`, outside every `scene` and `func`\./) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      squares = Array.new(capacity: 4)
      scene(:one) { draw_in_order(squares) { |square| square.y } }
      game_loop do
        squares << AnswerDrawn.new(8, 8, 1) if squares.empty?
        call :one
      end
    end
  end

  def test_an_order_of_an_array_and_a_number_is_refused
    refused("draw_in_order of an Array and a number", /draw_in_order puts things in order.*5 is not one/m) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      squares = Array.new(capacity: 4)
      draw_in_order(squares, 5)
      game_loop { squares << AnswerDrawn.new(8, 8, 1) if squares.empty? }
    end
  end

  def test_an_order_of_an_array_and_a_name_is_refused
    refused("draw_in_order of an Array and a name", /draw_in_order puts things in order.*:hero is not one/m) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      squares = Array.new(capacity: 4)
      draw_in_order(squares, :hero)
      game_loop { squares << AnswerDrawn.new(8, 8, 1) if squares.empty? }
    end
  end

  # A name Ruby answers through method_missing is one the console cannot run yet, not one missing.
  def test_an_order_by_a_name_method_missing_answers_is_refused_as_not_built
    refused("draw_in_order by method_missing", /`ghost`, asked of an AnswerGhost in `draw_in_order`, cannot run on the console yet\./) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      squares = Array.new(capacity: 4)
      draw_in_order(squares) { |square| square.ghost }
      game_loop { squares << AnswerGhost.new(8, 8) if squares.empty? }
    end
  end

  # An order asks its method of the things the Array has, and nowhere else: an empty place reads 0,
  # where this method stops the game.
  def test_an_order_asks_its_method_of_the_arrays_things_alone
    agrees("an order's method and the empty places", reads: %i[seen], passes: 4) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      squares = Array.new(capacity: 4)
      draw_in_order(squares, &:row_of_a_thing)
      passes = 0
      seen = 0
      game_loop do
        squares << AnswerDrawn.new(8, 8, 5) if squares.empty? && passes == 0
        squares << AnswerDrawn.new(16, 16, 4) if passes == 1
        squares.each { |square| square.near = 0 if passes == 2 && square.near == 5 }
        squares.delete_if { |square| square.near == 0 }
        passes += 1
        seen = squares.size
      end
    end
  end

  # A method the order asks stops the game where Ruby raises, though the number it gives is a field.
  def test_an_order_by_a_method_that_raises
    stops("an order's method that raises", /too near/) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      squares = Array.new(capacity: 4)
      draw_in_order(squares, &:row)
      game_loop do
        squares << AnswerDrawn.new(8, 8, -1) if squares.empty?
      end
    end
  end

  def test_two_arrays_in_one_order_by_a_method
    agrees("two Arrays ordered by a method", reads: %i[seen], passes: 3) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      nearer = Array.new(capacity: 4)
      further = Array.new(capacity: 4)
      draw_in_order(nearer, further, &:nearness)
      seen = 0
      game_loop do
        nearer << AnswerDrawn.new(8, 8, 3) if nearer.empty?
        further << AnswerDrawn.new(16, 16, 1) if further.empty?
        seen = nearer.size + further.size
      end
    end
  end

  # A key that reads a table by a field, or counts over a loop, works out its number and changes
  # nothing of the game's.
  def test_an_order_by_a_number_read_from_a_table_or_counted_in_a_loop
    agrees("orders by a table and a loop", reads: %i[seen xs nears], passes: 3) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      squares = Array.new(capacity: 4)
      others = Array.new(capacity: 4)
      weights = [3, 1, 2, 4]
      draw_in_order(squares) { |square| weights[square.near] }
      draw_in_order(others, &:tripled)
      seen = xs = nears = 0
      game_loop do
        squares << AnswerDrawn.new(8 * squares.size, 8, squares.size) if squares.size < 3
        others << AnswerDrawn.new(8 * others.size, 24, others.size) if others.size < 3
        seen = squares.size + others.size
        xs = nears = 0
        squares.each { |square| xs = (xs * 100) + square.x }
        squares.each { |square| nears = (nears * 10) + square.near }
      end
    end
  end

  # Ruby has a call's arguments before the call, so a new thing's fields see the Array without it,
  # however the line that adds it reads the Array.
  def test_a_drawn_thing_added_is_given_what_the_array_held_before_the_add
    agrees("size and empty? in the arguments", reads: %i[xs nears], passes: 5) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      squares = Array.new(capacity: 8)
      xs = nears = 0
      game_loop do
        if squares.size < 6
          squares << AnswerDrawn.new(8 * squares.size, 8, squares.empty? ? 3 : 1)
          squares.push(AnswerDrawn.new(8 * squares.size, 16, squares.size)) << AnswerDrawn.new(8 * squares.size, 24, 2)
        end
        xs = nears = 0
        squares.each { |square| xs = (xs * 100 + square.x) % 100_000 }
        squares.each { |square| nears = (nears * 10 + square.near) % 100_000 }
      end
    end

    agrees("a method, a field of a thing in a walk", reads: %i[xs nears], passes: 5) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      @squares = Array.new(capacity: 8)
      def make = AnswerDrawn.new(8 * @squares.size, 8, @squares.size)
      xs = nears = 0
      game_loop do
        @squares << make if @squares.empty?
        @squares.each do |square|
          @squares << AnswerDrawn.new(square.x + (8 * @squares.size), 8, square.near + @squares.size) if @squares.size < 4
        end
        xs = nears = 0
        @squares.each { |square| xs = (xs * 100 + square.x) % 100_000 }
        @squares.each { |square| nears = (nears * 10 + square.near) % 100_000 }
      end
    end
  end

  def test_an_item_added_is_worked_out_from_what_the_array_held_before_the_add
    agrees("numbers: <<, unshift and []=", reads: %i[all], passes: 5) do
      numbers = Array.new(capacity: 8)
      all = 0
      game_loop do
        numbers << numbers.size << (numbers.sum + 1) if numbers.size < 4
        numbers.unshift(numbers.size + numbers.first) if numbers.size < 6
        numbers[0] = numbers.size + numbers.last
        all = 0
        numbers.each { |n| all = (all * 16 + n) % 100_000 }
      end
    end

    agrees("points: << and []=", reads: %i[all], passes: 5) do
      points = Array.new(capacity: 6)
      all = 0
      game_loop do
        points << AnswerPoint.new(8 * points.size, points.empty? ? 1 : points.last.x, points.size) if points.size < 4
        points[0] = AnswerPoint.new(points.size + points.first.x, points.sum(&:vy), 0)
        all = 0
        points.each { |point| all = (all * 100 + point.x + point.y + point.vy) % 100_000 }
      end
    end
  end

  def test_an_order_by_a_name_the_struct_does_not_have_is_refused
    refused("draw_in_order by a name no AnswerDrawn answers", /`nothing_here`, asked of an AnswerDrawn in `draw_in_order`/) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      squares = Array.new(capacity: 4)
      draw_in_order(squares, &:nothing_here)
      game_loop { squares << AnswerDrawn.new(8, 8, 1) if squares.empty? }
    end
  end

  def test_an_order_by_a_private_method_of_the_struct_is_refused
    refused("draw_in_order by a private method", /`secret`, asked of an AnswerDrawn in `draw_in_order`/) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      squares = Array.new(capacity: 4)
      draw_in_order(squares) { |square| square.secret }
      game_loop { squares << AnswerDrawn.new(8, 8, 1) if squares.empty? }
    end
  end

  def test_a_light_shape_written_by_name_is_refused
    refused("a light's shape by name", /A block written `&:abs`/) do
      screen :tiled
      image(:square, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :square
      background :room, tiles: :set, map: ["#" * 32] * 32
      light = spotlight at: [120, 80], radius: 20
      light.shape(&:abs)
      game_loop {}
    end
  end

  def test_a_row_bend_written_by_name_is_refused
    refused("a row bend by name", /A block written `&:abs`/) do
      screen :tiled
      image(:square, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :square
      room = background :room, tiles: :set, map: ["#" * 32] * 32
      room.scroll_each_row(&:abs)
      game_loop {}
    end
  end

  private def list_names(node)
    own = node.kind == :list_new ? [node.name] : []
    own + node.children.flat_map { |child| list_names(child) }
  end

  # A part made as above `VBlank.game`, with no game being built. An earlier test on this thread
  # can leave a builder it made by hand current, so the part is made as plain Ruby on purpose.
  private def made_with_no_game(&) = VBlank::Builder::Session.running_as_plain_ruby(&)

  # Game code walking +dots+, an Array of points made outside the game's block, moving each.
  private def walked_outside_dots(dots)
    proc do
      n = 0
      game_loop do
        dots.each { |dot| dot.x += 1 }
        n = dots[0].x
      end
    end
  end

  # The game asking the EQUALITY_QUESTIONS case +name+ of game numbers each pass.
  private def equality_question(name)
    case name
    when "[a, b].uniq"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = [a, b].uniq.size
        end
      end
    when "[1, 2].uniq { n + a }"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = [1, 2].uniq { |i| i + a }.size
        end
      end
    when "[a, b].tally"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = [a, b].tally.size
        end
      end
    when "[a, b].group_by"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = [a, b].group_by { |i| i }.size
        end
      end
    when "[1, 2].group_by { n + a }"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = [1, 2].group_by { |i| i + a }.size
        end
      end
    when "[a, b].index(7)"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = [a, b].index(7)
        end
      end
    when "[a, b].find_index(7)"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = [a, b].find_index(7)
        end
      end
    when "[a, b].rindex(7)"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = [a, b].rindex(7)
        end
      end
    when "[1, 7].index(a)"
      proc do
        a = 3
        b = 7
        n = 0
        asked = 0
        kept = 0
        game_loop do
          a += 1
          n = [1, 7].index(a)
          asked = n.nil? ? 1 : 0
          kept = n || -1
        end
      end
    when "[a, b] - [7]"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = ([a, b] - [7]).size
        end
      end
    when "[a, b] & [7]"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = ([a, b] & [7]).size
        end
      end
    when "[a, b] | [7]"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = ([a, b] | [7]).size
        end
      end
    when "[1, 7] - [a]"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = ([1, 7] - [a]).size
        end
      end
    when "[a, b].difference([7])"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = [a, b].difference([7]).size
        end
      end
    when "[a, b].intersection([7])"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = [a, b].intersection([7]).size
        end
      end
    when "[a, b].union([7])"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = [a, b].union([7]).size
        end
      end
    when "[a, b].intersect?([7])"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = [a, b].intersect?([7]) ? 1 : 2
        end
      end
    when "[a, b].delete(7)"
      proc do
        a = 3
        b = 7
        n = 0
        game_loop do
          a += 1
          n = [a, b].delete(7)
        end
      end
    when "[p, q].index(q)", "[p, q].uniq", "[p, q] - [q]"
      struct_equality_question(name)
    when "sizes.counts.uniq"
      proc do
        sizes = AnswerNamedSizes.new
        n = 0
        game_loop do
          sizes.counts[0] += 1
          n = sizes.counts.uniq.size
        end
      end
    end
  end

  def test_two_values_of_one_return
    agrees("a, b = a method that returns two values", reads: %i[a b c d e f g h i], passes: 6) do
      board = AnswerPairs.new
      n = a = b = c = d = e = f = g = h = i = 0
      game_loop do
        n += 1
        h, i = board.from_block(n % 4)
        a, b = board.place(n % 4)
        c, d = board.swapped(n % 4)
        e, f = board.nothing_or(n % 4)
        e = e.nil? ? 1 : 2
        pair = board.through((n + 1) % 4)
        g = (pair[0] * 100) + pair[1]
      end
    end
  end

  def test_two_values_of_a_return_from_inside_a_loop
    agrees("return at, value from inside each", reads: %i[a b], passes: 6) do
      board = AnswerPairs.new
      n = a = b = 0
      game_loop do
        n += 1
        a, b = board.first_over(9 + (n % 3))
      end
    end
  end

  def test_two_values_from_more_than_one_return
    agrees("return 0, 0 if, then [at, value] last", reads: %i[a b c d e f g h], passes: 6) do
      board = AnswerPairs.new
      n = a = b = c = d = e = f = g = h = 0
      game_loop do
        n += 1
        a, b = board.guarded(n % 4)
        c, d = board.held((n + 1) % 4)
        e, f = board.sides((n + 2) % 4)
        g, h = board.guarded(a)
        h, g = board.guarded(g % 4)
      end
    end
  end

  def test_two_values_from_returns_of_other_kinds
    agrees("returns that put nil in one place of the two, or in the other", reads: %i[a b h], passes: 6) do
      board = AnswerPairs.new
      n = a = b = h = 0
      game_loop do
        n += 1
        x, y = board.guarded_nil(n % 4)
        a = x.nil? ? 9 : x
        b = y.nil? ? 9 : y
        pair = board.guarded(n % 4)
        h = (pair[0] * 100) + pair[1]
      end
    end
  end

  # A name and a number cannot be kept in one Array that two places give, so the pair is refused.
  def test_a_pair_of_a_name_and_a_number_from_two_returns_is_refused
    refused("return [:red, at] and [:blue, cell]", /holds whole numbers and Symbols, in a place that holds several Arrays/) do
      board = AnswerPairs.new
      n = c = d = 0
      game_loop do
        n += 1
        color, d = board.named(n % 4)
        c = color == :red ? 1 : 2
      end
    end
    refused("three kinds in one Array", /holds whole numbers, fractions and Symbols, in a place that holds several Arrays/) do
      board = AnswerPairs.new
      n = d = 0
      game_loop do
        n += 1
        d = board.three_kinds(n % 4)[2]
      end
    end
  end

  # A way out that gives no Array, where another gives one, is refused: nil or one number.
  def test_a_way_out_that_gives_no_array_is_refused
    refused("return nil, then [number, number + 1]", /can be nil.*`left, right = z.none_or\(n % 4\) \|\| \[0, 0\]`/m) do
      z = AnswerPassesOn.new
      n = a = 0
      game_loop do
        n += 1
        if (left, right = z.none_or(n % 4))
          a = left + right
        end
      end
    end
    refused("return at, then [at, at]", /holds an Array, then is given whole numbers/) do
      board = AnswerPairs.new
      n = e = 0
      game_loop do
        n += 1
        one, = board.sized(n % 4)
        e = one.nil? ? 9 : one
      end
    end
  end

  # A method that gives back another's answer gives the whole of it, to a call that takes it apart
  # and to one that keeps it.
  def test_an_answer_passed_on_is_whole_however_it_is_taken
    agrees("where(n) = spot(n), taken apart and kept", reads: %i[a b c d e f], passes: 6) do
      z = AnswerPassesOn.new
      n = a = b = c = d = e = f = 0
      game_loop do
        n += 1
        a, b = z.where(n)
        t = z.where(n)
        c = t.size
        d, = z.at(n % 4)
        e = z.at(n % 4).size
        pair = z.at((n + 1) % 4)
        f = pair[0] + pair[1]
      end
    end
  end

  # The refusal of an answer that can be nil writes out the forms that build, which do.
  def test_two_values_of_an_answer_that_can_be_nil_are_refused_naming_what_builds
    refused("return nil unless, then [number, number + 1]", /can be nil.*`answer = z.hit\(n % 4\)`.*`x, y = z.hit\(n % 4\) \|\| \[0, 0\]`/m) do
      z = AnswerPassesOn.new
      n = a = 0
      game_loop do
        n += 1
        x, y = z.hit(n % 4)
        a = x + y
      end
    end
    refused("a bare return, of fractions", /can be nil.*`x, y = z.bare\(n % 4\) \|\| \[0.0, 0.0\]`/m) do
      z = AnswerPassesOn.new
      n = a = 0
      game_loop do
        n += 1
        x, y = z.bare(n % 4)
        a = (x + y).to_i
      end
    end
    agrees("answer = then inside if, and || [0, 0]", reads: %i[a b c d], passes: 6) do
      z = AnswerPassesOn.new
      n = a = b = c = d = 0
      game_loop do
        n += 1
        answer = z.hit(n % 4)
        if answer
          a, b = answer
        end
        c, d = z.hit(n % 4) || [0, 0]
      end
    end
  end

  def test_a_fraction_beside_whole_numbers_names_the_fraction_to_write
    refused("return 0, 0 if, then [number / 2.0, number * 1.5]", /holds whole numbers, then is given a fraction.*`return 0.0, 0.0`/m) do
      z = AnswerPassesOn.new
      n = a = 0
      game_loop do
        n += 1
        x, y = z.half(n % 4)
        a = (x + y).to_i
      end
    end
  end

  # The items are all read before any is written, so an Array is taken apart into its own places.
  def test_an_array_taken_apart_into_its_own_places
    agrees("xs[1], xs[0] = xs, and t[1], t[0] = t for a picked t", reads: %i[a b c d e f g], passes: 6) do
      n = a = b = c = d = e = f = g = 0
      xs = [1, 2, 3]
      ys = [4, 5]
      zs = [7, 8]
      game_loop do
        n += 1
        xs[1], xs[0] = xs
        a = xs[0]
        b = xs[1]
        c = xs[2]
        t = n.even? ? ys : zs
        t[1], t[0] = t
        d = ys[0]
        e = ys[1]
        f = zs[0]
        g = zs[1]
      end
    end
  end

  # A way out with fewer items than the targets gives nil for the rest, as Ruby does.
  def test_a_way_out_shorter_than_the_targets_gives_nil
    agrees("return [n] if, then [n, n + 1], taken apart", reads: %i[a b], passes: 7) do
      z = AnswerPassesOn.new
      n = a = b = 0
      game_loop do
        n += 1
        x, y = z.short(n % 4)
        a = x
        b = y.nil? ? -1 : y
      end
    end
  end

  # An item an Array may not have is read only for a target that a line reads, so a short way out
  # stops nothing for the others.
  def test_a_short_way_out_stops_nothing_for_a_target_no_line_reads
    agrees("a, _ = and c, b = with b never read", reads: %i[a c d], passes: 7) do
      z = AnswerPassesOn.new
      n = a = c = d = 0
      game_loop do
        n += 1
        a, _ = z.short(n % 4)
        c, b = z.short((n + 1) % 4)
        d = a + c
      end
    end
  end

  # One item asked for nil leaves the others numbers, which a verb that draws one takes.
  def test_a_nil_item_of_two_values_leaves_the_other_a_number
    VBlank.build("Two", console: :gba, out: nil, err: nil) do
      screen :tiled
      z = AnswerPassesOn.new
      n = a = b = 0
      draw_number a, 8, 8, :white
      draw_number b, 8, 24, :white
      game_loop do
        n += 1
        x, y = z.short(n % 4)
        a = x
        b = y.nil? ? -1 : y
      end
    end
  end

  # A short way out whose missing item is used with no test stops the game on the line that takes it
  # apart.
  def test_a_short_way_out_used_as_a_number_stops
    stops("x, y = a short Array, y used as a number", /has no item for `y`, so `y` is nil in Ruby/, passes: 6) do
      z = AnswerPassesOn.new
      n = a = 0
      game_loop do
        n += 1
        x, y = z.short(n % 4)
        a = x + y
      end
    end
  end

  # The value of a multiple assignment is its right side, all of it.
  def test_the_value_of_a_multiple_assignment_is_the_whole_answer
    agrees("t = (a, b = three(n)), and as a method's last line", reads: %i[a b c d e f g h], passes: 6) do
      z = AnswerPassesOn.new
      n = a = b = c = d = e = f = g = h = 0
      game_loop do
        n += 1
        t = (a, b = z.three(n % 4))
        c = t.size
        d = t[2]
        whole = z.first_two(n % 4)
        e = whole.size
        f = whole[2]
        g, h = z.three(n % 4)
      end
    end
  end

  def test_two_values_of_returns_at_different_depths
    agrees("return from two loops, a block and the last line, and a, b = turn(b, a)", reads: %i[a b c d], passes: 12) do
      z = AnswerPassesOn.new
      n = a = b = 0
      c = 1
      d = 5
      game_loop do
        n += 1
        a, b = z.deep(n % 11)
        c, d = z.turn(d, c)
      end
    end
  end

  def test_two_values_of_an_array_the_game_picks_or_changes
    agrees("a, b = a ternary of Arrays, an if, a name for one, an Array game code changes", reads: %i[a b c d e f g h i], passes: 6) do
      n = a = b = c = d = e = f = g = h = i = 0
      spot = [1, 2]
      game_loop do
        n += 1
        a, b = n > 3 ? [n, 2] : [2, n]
        c, d = if n.odd? then [n, 4] else [4, n] end
        pair = [n, 6]
        pair = [6, n] if n > 2
        e, f = pair
        spot[0] += 1
        g, = spot
        h, i = spot
      end
    end
  end

  def test_a_number_worked_out_from_two_draws_is_set_after_the_later_one
    agrees("Pt.new(ninth + tenth) of ten draws", reads: %i[seen], passes: 3) do
      _a = rand(1..1)
      _b = rand(1..1)
      _c = rand(1..1)
      _d = rand(1..1)
      _e = rand(1..1)
      _f = rand(1..1)
      _g = rand(1..1)
      _h = rand(1..1)
      ninth = rand(3..3)
      tenth = rand(4..4)
      made = AnswerPlain.new(ninth + tenth, 0)
      seen = 0
      game_loop do
        seen = made.x
        made.x += 1
      end
    end
  end

  # `start_over` puts back what setup gave, a number drawn as much as one written.

  def test_start_over_puts_back_the_name_of_a_draw
    agrees("x = rand, stepped, start_over on the third pass", reads: %i[a], passes: 8) do
      a = 0
      passes = 0
      part :play
      x = rand(4..4)
      game_loop do
        passes += 1
        x += 1
        a = x
        start_over :play if passes == 3
      end
    end
  end

  def test_start_over_puts_back_a_draw_plus_one
    agrees("x = rand + 1, stepped, start_over on the third pass", reads: %i[a], passes: 8) do
      a = 0
      passes = 0
      part :play
      x = rand(4..4) + 1
      game_loop do
        passes += 1
        x += 1
        a = x
        start_over :play if passes == 3
      end
    end
  end

  def test_start_over_puts_back_a_draw_changed_above_the_loop
    agrees("x = rand; x += 1, stepped, start_over on the third pass", reads: %i[a], passes: 8) do
      a = 0
      passes = 0
      part :play
      x = rand(4..4)
      x += 1
      game_loop do
        passes += 1
        x += 1
        a = x
        start_over :play if passes == 3
      end
    end
  end

  def test_start_over_puts_back_a_struct_field_of_a_draw
    agrees("Pt.new(rand, 0), its field stepped, start_over on the third pass", reads: %i[a], passes: 8) do
      a = 0
      passes = 0
      part :play
      made = AnswerPlain.new(rand(4..4), 0)
      game_loop do
        passes += 1
        made.x += 1
        a = made.x
        start_over :play if passes == 3
      end
    end
  end

  def test_start_over_puts_back_an_array_item_of_a_draw
    agrees("[rand, 0], its item stepped, start_over on the third pass", reads: %i[a], passes: 8) do
      a = 0
      passes = 0
      part :play
      row = [rand(4..4), 0]
      game_loop do
        passes += 1
        row[0] += 1
        a = row[0]
        start_over :play if passes == 3
      end
    end
  end

  # An object in an Array goes back with the part whose line made the object, as one a name holds
  # does.

  def test_start_over_puts_back_the_fields_of_structs_in_an_array
    agrees("[Pt.new, Pt.new], every y stepped, start_over on the third pass", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      part :play
      list = [AnswerPlain.new(1, 2), AnswerPlain.new(3, 4)]
      game_loop do
        list.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
        a = list[1].y
        b = list[0].y
      end
    end
  end

  def test_start_over_puts_back_the_fields_of_structs_a_block_made
    agrees("Array.new(2) { Pt.new }, start_over on the third pass", reads: %i[a], passes: 6) do
      a = 0
      passes = 0
      part :play
      list = Array.new(2) { |n| AnswerPlain.new(1 + (n * 2), 2 + (n * 2)) }
      game_loop do
        list.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
        a = list[1].y
      end
    end
  end

  def test_start_over_puts_back_the_fields_of_objects_of_a_class_in_an_array
    agrees("[Holder.new], a field of what each made, start_over on the third pass", reads: %i[a], passes: 6) do
      a = 0
      passes = 0
      part :play
      list = [AnswerSetKeeper.new, AnswerSetKeeper.new]
      game_loop do
        list.each { |keeper| keeper.hits += 1 }
        passes += 1
        start_over :play if passes == 3
        a = list[1].hits
      end
    end
  end

  def test_start_over_puts_back_the_fields_of_structs_in_a_frozen_array
    agrees("[Pt.new, Pt.new].freeze, start_over on the third pass", reads: %i[a], passes: 6) do
      a = 0
      passes = 0
      part :play
      list = [AnswerPlain.new(1, 2), AnswerPlain.new(3, 4)].freeze
      game_loop do
        list.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
        a = list[1].y
      end
    end
  end

  def test_start_over_puts_back_the_fields_of_structs_made_in_the_block_of_a_part
    agrees("part(:play) { list = [Pt.new, Pt.new] }, start_over on the third pass", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      list = nil
      part(:play) { list = [AnswerPlain.new(1, 2), AnswerPlain.new(3, 4)] }
      rest = [AnswerPlain.new(5, 6)]
      game_loop do
        list.each { |pt| pt.y += 1 }
        rest[0].y += 1
        passes += 1
        start_over :play if passes == 3
        a = list[1].y
        b = rest[0].y
      end
    end
  end

  def test_start_over_puts_back_structs_added_to_an_array_on_later_lines_of_the_part
    agrees("list << Pt.new above the loop, a field given again there", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      part :play
      list = []
      list << AnswerPlain.new(1, 2)
      2.times { |n| list << AnswerPlain.new(3, n) }
      list[2].y = 4
      game_loop do
        list.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
        a = list[2].y
        b = list[0].y
      end
    end
  end

  # The part is that of the line that made the object, whatever part the Array was made in.
  def test_start_over_leaves_the_structs_of_an_array_that_lines_of_no_part_made
    agrees("list above the part line, one more struct below it", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      list = [AnswerPlain.new(1, 2)]
      part :play
      list << AnswerPlain.new(3, 4)
      game_loop do
        list.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
        a = list[0].y
        b = list[1].y
      end
    end
  end

  def test_start_over_leaves_a_struct_a_name_above_the_part_line_holds_too
    agrees("pt above the part line, list = [Pt.new, pt] below it", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      pt = AnswerPlain.new(3, 4)
      part :play
      list = [AnswerPlain.new(1, 2), pt]
      game_loop do
        list.each { |each| each.y += 1 }
        passes += 1
        start_over :play if passes == 3
        a = pt.y
        b = list[0].y
      end
    end
  end

  def test_start_over_leaves_a_struct_whose_name_above_the_part_line_holds_it_no_more
    agrees("pt above the part line, list = [Pt.new, pt] below it, pt = nil", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      pt = AnswerPlain.new(3, 4)
      part :play
      list = [AnswerPlain.new(1, 2), pt]
      pt = nil
      game_loop do
        list.each { |each| each.y += 1 }
        passes += 1
        start_over :play if passes == 3
        a = list[1].y
        b = list[0].y
      end
    end
  end

  def test_start_over_leaves_an_object_a_block_took_from_above_the_part_line
    agrees("keeper above the part line, list = [0, 1].map { ... keeper }", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      keeper = AnswerSetKeeper.new
      part :play
      list = [0, 1].map { |n| n == 0 ? AnswerSetKeeper.new : keeper }
      keeper = nil
      game_loop do
        list.each { |each| each.hits += 1 }
        passes += 1
        start_over :play if passes == 3
        a = list[1].hits
        b = list[0].hits
      end
    end
  end

  # Ruby reports one line for them all, so which statement made the Struct cannot be told.
  def test_start_over_of_structs_in_an_array_on_one_line_with_the_part_line_is_refused
    refused("part :play; list = [Pt.new]", /of an object in the Array .list.*make each object on the line .list = \[AnswerPlain\.new\(\.\.\.\)/m) do
      passes = 0
      part :play; list = [AnswerPlain.new(1, 2), AnswerPlain.new(3, 4)] # rubocop:disable Style/Semicolon -- the case
      game_loop do
        list.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
      end
    end
  end

  # A second name taken from the Array: the words name the object's own class, and what they say to
  # write is the case after this one.
  def test_start_over_of_a_struct_a_name_takes_from_an_array_is_refused
    refused("boss = list[1]", /of the object in .boss.*.boss = AnswerPlain\.new\(\.\.\.\)/m) do
      passes = 0
      part :play
      list = [AnswerPlain.new(1, 2), AnswerPlain.new(3, 4)]
      boss = list[1]
      game_loop do
        boss.y += 1
        passes += 1
        start_over :play if passes == 3
      end
    end
  end

  def test_start_over_puts_back_a_struct_made_on_the_line_of_its_name_and_put_in_an_array
    agrees("boss = Pt.new; list = [Pt.new, boss]", reads: %i[a], passes: 6) do
      a = 0
      passes = 0
      part :play
      boss = AnswerPlain.new(3, 4)
      list = [AnswerPlain.new(1, 2), boss]
      game_loop do
        list.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
        a = boss.y
      end
    end
  end

  def test_start_over_of_a_struct_two_arrays_hold_is_refused
    refused("other = [list[1]]", /\(.y.\).*keep the object in one local of the game block, .thing = AnswerPlain\.new\(\.\.\.\)/m) do
      passes = 0
      part :play
      list = [AnswerPlain.new(1, 2), AnswerPlain.new(3, 4)]
      other = [list[1]]
      game_loop do
        other[0].y += 1
        passes += 1
        start_over :play if passes == 3
      end
    end
  end

  # What the words of the last refusal say to write.
  def test_start_over_puts_back_a_struct_one_name_holds_and_two_arrays_use
    agrees("thing = Pt.new; list = [Pt.new, thing]; other = [thing]", reads: %i[a], passes: 6) do
      a = 0
      passes = 0
      part :play
      thing = AnswerPlain.new(3, 4)
      list = [AnswerPlain.new(1, 2), thing]
      other = [thing]
      game_loop do
        other[0].y += 1
        passes += 1
        start_over :play if passes == 3
        a = list[1].y
      end
    end
  end

  def test_start_over_in_a_game_that_adds_objects_to_an_array_is_refused
    refused("list << Pt.new in the loop", /adds objects to the Array .list. or takes them out.*make every object .* above .game_loop./m) do
      passes = 0
      part :play
      list = [AnswerPlain.new(1, 2), AnswerPlain.new(3, 4)]
      game_loop do
        list << AnswerPlain.new(5, 6) if list.size < 4
        list.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
      end
    end
  end

  # What the words of the last refusal say to write.
  def test_start_over_puts_back_an_array_made_whole_with_a_count_of_the_objects_in_use
    agrees("Array.new(4) { Pt.new } and used, walked by each_with_index", reads: %i[a b used], passes: 8) do
      a = 0
      b = 0
      passes = 0
      part :play
      used = 2
      list = Array.new(4) { |n| AnswerPlain.new(n, 2) }
      game_loop do
        list.each_with_index { |item, n| item.y = 6 if n == used }
        used += 1 if used < 4
        list.each_with_index { |item, n| item.y += 1 if n < used }
        passes += 1
        start_over :play if passes == 3
        a = list[1].y
        b = list[2].y
      end
    end
  end

  def test_start_over_in_a_game_that_reads_an_object_at_a_place_it_works_out_is_refused
    refused("list[at].y += 1", /reads an object of the Array .list. at a place it works out.*.list\.each_with_index \{ \|item, n\|/m) do
      passes = 0
      part :play
      list = [AnswerPlain.new(1, 2), AnswerPlain.new(3, 4)]
      game_loop do
        at = passes % 2
        list[at].y += 1
        passes += 1
        start_over :play if passes == 3
      end
    end
  end

  # What the words of the last refusal say to write.
  def test_start_over_puts_back_an_object_picked_by_its_place_in_a_walk
    agrees("list.each_with_index { |item, n| item.y += 1 if n == at }", reads: %i[a b], passes: 8) do
      a = 0
      b = 0
      passes = 0
      part :play
      list = [AnswerPlain.new(1, 2), AnswerPlain.new(3, 4)]
      game_loop do
        at = passes % 2
        list.each_with_index { |item, n| item.y += 1 if n == at }
        passes += 1
        start_over :play if passes == 3
        a = list[0].y
        b = list[1].y
      end
    end
  end

  # A number of the game block itself: the words name it, and the local to write in its place
  # (test_start_over_puts_back_the_last_number_setup_gave plays one).
  def test_start_over_of_a_number_the_game_block_itself_holds_is_refused
    refused("@score", /\(.@score.\).*write .score. in place of .@score./m) do
      part :play
      @score = 3
      game_loop do
        @score += 1
        start_over :play if @score == 6
      end
    end
  end

  # The `part` line and the local's line are one line of the file.

  def test_maker_part_puts_back_objects_made_by_a_block_on_the_part_line
    agrees("part :play; list = [...].map on one line", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      part :play; list = [3, 13].map { |n| AnswerHolding.new([13], n) }
      game_loop do
        list.each { |box| box.n += 1 }
        passes += 1
        start_over :play if passes == 3
        a = list[0].n
        b = list[1].n
      end
    end
  end

  # An Array inside an object goes with the statement that made the object.

  def test_maker_part_puts_back_an_array_in_a_struct_that_was_pushed
    agrees("a Struct holding an Array, pushed in the part", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      list = []
      part :play
      list << AnswerHolding.new([13], 3)
      game_loop do
        list.each { |box| box.n += 1 }
        list[0].items[0] += 1
        passes += 1
        start_over :play if passes == 3
        a = list[0].n
        b = list[0].items[0]
      end
    end
  end

  def test_maker_part_puts_back_an_array_an_object_made_in_initialize
    agrees("an object holding an Array, pushed in the part", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      list = []
      part :play
      list << AnswerArmed.new(3)
      game_loop do
        list.each { |foe| foe.step }
        passes += 1
        start_over :play if passes == 3
        a = list[0].hp
        b = list[0].pos[0]
      end
    end
  end

  def test_maker_part_leaves_the_array_of_an_object_made_above_and_popped_below
    agrees("pool above the part, list = [pool.pop]", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      pool = [AnswerArmed.new(3)]
      part :play
      list = [pool.pop]
      game_loop do
        list.each { |foe| foe.step }
        passes += 1
        start_over :play if passes == 3
        a = list[0].hp
        b = list[0].pos[0]
      end
    end
  end

  # The answer key puts back an Array a name holds but not the Arrays inside it, so these answers
  # are worked out by hand: they go back as the numbers of a part do.
  def test_maker_part_puts_back_nested_arrays_written_whole_in_the_part
    seen = (1..6).map do |count|
      player = played_game(count, :compiled) do
        a = 0
        b = 0
        passes = 0
        part :play
        grid = [[3], [13]]
        game_loop do
          grid[0][0] += 1
          grid[1][0] += 1
          passes += 1
          start_over :play if passes == 3
          a = grid[0][0]
          b = grid[1][0]
        end
      end
      [player[:a], player[:b]]
    end
    assert_equal [[4, 14], [5, 15], [3, 13], [4, 14], [5, 15], [6, 16]], seen
  end

  # An Array made empty or blank says nothing of what is put in it later.

  def test_maker_part_puts_back_what_is_pushed_to_an_array_new_in_the_part
    agrees("list = Array.new above, pushes on both sides", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      list = Array.new
      list << AnswerPlain.new(0, 3)
      part :play
      list << AnswerPlain.new(0, 13)
      game_loop do
        list.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
        a = list[0].y
        b = list[1].y
      end
    end
  end

  def test_maker_part_puts_back_what_is_put_in_a_blank_array_made_above
    agrees("Array.new(2) above the part, filled in it", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      list = Array.new(2)
      part :play
      list[0] = AnswerPlain.new(0, 3)
      list[1] = AnswerPlain.new(0, 13)
      game_loop do
        list.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
        a = list[0].y
        b = list[1].y
      end
    end
  end

  def test_maker_part_puts_back_what_is_pushed_to_an_array_of_a_capacity_made_above
    agrees("Array.new(capacity: 4) above, pushes in the part", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      list = Array.new(capacity: 4)
      part :play
      list << AnswerPlain.new(0, 3)
      list << AnswerPlain.new(0, 13)
      game_loop do
        list.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
        a = list[0].y
        b = list[1].y
      end
    end
  end

  def test_maker_part_leaves_what_another_part_put_in_a_blank_array
    agrees("Array.new(2) in :play, filled in :other", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      part :play
      list = Array.new(2)
      part :other
      list[0] = AnswerPlain.new(0, 3)
      list[1] = AnswerPlain.new(0, 13)
      game_loop do
        list.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
        a = list[0].y
        b = list[1].y
      end
    end
  end

  def test_maker_part_leaves_a_struct_array_new_was_handed_from_above
    agrees("pt above, Array.new(1, pt) below, pt = nil", reads: %i[a], passes: 6) do
      a = 0
      b = 0
      passes = 0
      pt = AnswerPlain.new(0, 3)
      part :play
      list = Array.new(1, pt)
      pt = nil
      seen = 0
      game_loop do
        list.each { |pt| pt.y += 1 }
        seen += 1
        passes += 1
        start_over :play if passes == 3
        a = list[0].y
      end
    end
  end

  # An object put in a field of an older object goes with the statement that made it.

  def test_maker_part_puts_back_a_struct_put_in_a_field_of_an_older_struct
    agrees("box above, box.y = Pt.new in the part", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      box = AnswerPlain.new(0, nil)
      other = AnswerPlain.new(0, nil)
      part :play
      box.y = AnswerPlain.new(0, 3)
      other.y = AnswerPlain.new(0, 13)
      game_loop do
        box.y.y += 1
        other.y.y += 1
        passes += 1
        start_over :play if passes == 3
        a = box.y.y
        b = other.y.y
      end
    end
  end

  def test_maker_part_puts_back_objects_an_older_object_added_in_the_part
    agrees("spawner above, spawner.add in the part", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      spawner = AnswerGrower.new
      part :play
      spawner.add(3)
      spawner.add(13)
      game_loop do
        spawner.made.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
        a = spawner.made[0].y
        b = spawner.made[1].y
      end
    end
  end

  def test_maker_part_leaves_a_struct_made_above_and_held_by_a_struct_of_the_part
    agrees("pt above, box = Box.new(pt) in the part, pt = nil", reads: %i[a], passes: 6) do
      a = 0
      b = 0
      passes = 0
      pt = AnswerPlain.new(0, 3)
      part :play
      box = AnswerHolding.new(pt, 0)
      pt = nil
      seen = 0
      game_loop do
        box.items.y += 1
        seen += 1
        passes += 1
        start_over :play if passes == 3
        a = box.items.y
      end
    end
  end

  def test_maker_part_more_objects_than_a_walk_writes_out_is_refused_with_the_count
    refused("65 Structs walked by each", /Array .list., which holds 65 objects.*Arrays of 64 or fewer.*rest = Array\.new\(1\)/m) do
      passes = 0
      part :play
      list = Array.new(65) { |n| AnswerPlain.new(0, n) }
      game_loop do
        list.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
      end
    end
  end

  # What the words of the last refusal say to write.

  def test_maker_part_puts_back_objects_kept_in_arrays_of_a_walks_size
    agrees("Array.new(64) and Array.new(1)", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      part :play
      list = Array.new(64) { |n| AnswerPlain.new(0, n) }
      rest = Array.new(1) { AnswerPlain.new(0, 90) }
      game_loop do
        list.each { |pt| pt.y += 1 }
        rest.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
        a = list[63].y
        b = rest[0].y
      end
    end
  end

  def test_maker_part_a_swap_is_refused_as_moving_objects
    refused("list[0], list[1] = list[1], list[0]", /moves objects from one place to another in the Array .list.*swap what is in their fields.*list\[0\]\.y, list\[1\]\.y =/m) do
      passes = 0
      part :play
      list = [AnswerPlain.new(0, 3), AnswerPlain.new(0, 13)]
      game_loop do
        list[0], list[1] = list[1], list[0] if passes == 1
        passes += 1
        start_over :play if passes == 3
      end
    end
  end

  # What the words of the last refusal say to write.

  def test_maker_part_puts_back_fields_swapped_in_place
    agrees("list[0].y, list[1].y swapped", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      part :play
      list = [AnswerPlain.new(0, 3), AnswerPlain.new(0, 13)]
      game_loop do
        list.each { |pt| pt.y += 1 }
        list[0].y, list[1].y = list[1].y, list[0].y if passes == 1
        passes += 1
        start_over :play if passes == 3
        a = list[0].y
        b = list[1].y
      end
    end
  end

  def test_maker_part_puts_back_structs_beside_a_scene_given_to_a_name
    agrees("title = scene(:title), after the Array", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      part :play
      list = [AnswerPlain.new(0, 3), AnswerPlain.new(0, 13)]
      title = scene(:title) { }
      game_loop do
        list.each { |pt| pt.y += 1 }
        passes += 1
        start_over :play if passes == 3
        a = list[0].y
        b = list[1].y
      end
    end
  end

  def test_maker_part_nested_arrays_filled_after_the_part_line_are_refused
    refused("grid << [3] below the part line", /inside .grid.*make all of .grid. on one line/m) do
      passes = 0
      grid = []
      part :play
      grid << [3]
      game_loop do
        grid[0][0] += 1
        passes += 1
        start_over :play if passes == 3
      end
    end
  end

  def test_maker_part_an_array_made_above_and_handed_to_a_holder_is_refused
    refused("pt = [3] above, box = Box.new(pt)", /inside .box.*on the line that makes the AnswerHolding/m) do
      passes = 0
      pt = [3]
      part :play
      box = AnswerHolding.new(pt, 0)
      pt = nil
      game_loop do
        box.items[0] += 1
        passes += 1
        start_over :play if passes == 3
      end
    end
  end

  def test_maker_part_an_array_filled_by_another_name_in_a_later_part_is_refused
    refused("g2 = grid, g2 << [13] in :play", /inside .grid.*make all of .grid. on one line/m) do
      passes = 0
      grid = [[3]]
      g2 = grid
      part :play
      g2 << [13]
      game_loop do
        grid[1][0] += 1
        passes += 1
        start_over :play if passes == 3
      end
    end
  end

  def test_maker_part_an_array_given_to_an_older_object_is_refused
    refused("box.items = [13] in the part", /inside .box.*on the line that makes the AnswerHolding/m) do
      passes = 0
      box = AnswerHolding.new(nil, 0)
      part :play
      box.items = [13]
      game_loop do
        box.items[0] += 1
        passes += 1
        start_over :play if passes == 3
      end
    end
  end

  # What the words of the last refusal say to write.

  def test_maker_part_puts_back_an_array_given_on_the_line_of_its_holder
    agrees("box = Box.new([13]) in the part", reads: %i[a], passes: 6) do
      a = 0
      b = 0
      passes = 0
      part :play
      box = AnswerHolding.new([13], 0)
      game_loop do
        box.items[0] += 1
        passes += 1
        start_over :play if passes == 3
        a = box.items[0]
      end
    end
  end

  # A load puts back what a kept part's lines made, and nothing else. The Ruby run has no save
  # memory, so these answers are worked out by hand: saved on pass 2, loaded on pass 5.

  private def read_after_load(&game)
    [2, 4, 5].map { |passes| played_game(passes, :compiled, &game).then { |player| [player[:a], player[:b]] } }
  end

  def test_maker_part_a_load_puts_back_an_array_in_a_pushed_struct
    seen = read_after_load do
      a = 0
      b = 0
      m = 0
      list = []
      part :play
      list << AnswerHolding.new([13], 3)
      files = save_data(:game) { keep part: :play }
      game_loop do
        m += 1
        list.each { |box| box.n += 1 }
        list[0].items[0] += 1
        files[0].save if m == 2
        files[0].load if m == 5
        a = list[0].n
        b = list[0].items[0]
      end
    end
    assert_equal [[5, 15], [7, 17], [5, 15]], seen
  end

  def test_maker_part_a_load_leaves_the_array_of_an_object_made_above_and_popped_below
    seen = read_after_load do
      a = 0
      b = 0
      m = 0
      pool = [AnswerArmed.new(3)]
      part :play
      list = [pool.pop]
      ticks = 0
      files = save_data(:game) { keep part: :play }
      game_loop do
        m += 1
        ticks += 1
        list.each { |foe| foe.step }
        files[0].save if m == 2
        files[0].load if m == 5
        a = list[0].hp
        b = list[0].pos[0]
      end
    end
    assert_equal [[5, 15], [7, 17], [8, 18]], seen
  end

  def test_maker_part_a_load_of_objects_of_two_parts_read_at_a_worked_out_place_is_refused
    refused("list[at].x in a kept part", /AnswerPlain objects of different parts are kept together.*make every AnswerPlain .* in one part/m) do
      m = 0
      list = [AnswerPlain.new(0, 3)]
      part :play
      list << AnswerPlain.new(0, 13)
      files = save_data(:game) { keep part: :play }
      game_loop do
        m += 1
        list[m % 2].x += 1
        files[0].save if m == 2
      end
    end
  end

  def test_maker_part_a_load_puts_back_objects_of_one_part_read_at_a_worked_out_place
    seen = read_after_load do
      a = 0
      b = 0
      m = 0
      part :play
      list = [AnswerPlain.new(0, 3), AnswerPlain.new(0, 13)]
      files = save_data(:game) { keep part: :play }
      game_loop do
        m += 1
        list.each { |pt| pt.y += 1 }
        list[m % 2].x += 1
        files[0].save if m == 2
        files[0].load if m == 5
        a = list[0].y
        b = list[1].y
      end
    end
    assert_equal [[5, 15], [7, 17], [5, 15]], seen
  end

  def test_maker_part_a_load_leaves_objects_made_above_the_part_read_at_a_worked_out_place
    seen = read_after_load do
      a = 0
      b = 0
      m = 0
      list = [AnswerPlain.new(0, 3), AnswerPlain.new(0, 13)]
      part :play
      files = save_data(:game) { keep part: :play }
      game_loop do
        m += 1
        list.each { |pt| pt.y += 1 }
        list[m % 2].x += 1
        files[0].save if m == 2
        files[0].load if m == 5
        a = list[0].y
        b = list[1].y
      end
    end
    assert_equal [[5, 15], [7, 17], [8, 18]], seen
  end

  def test_start_over_keeps_a_number_worked_out_from_a_draw_that_no_line_changes
    agrees("x = rand + 1, only read, start_over on the third pass", reads: %i[a b], passes: 6) do
      a = 0
      b = 0
      passes = 0
      part :play
      x = rand(4..4) + 1
      game_loop do
        passes += 1
        b += 1
        a = x
        start_over :play if passes == 3
      end
    end
  end

  def test_start_over_puts_back_a_draw_that_two_names_hold
    agrees("r = rand; x = r; x stepped, start_over on the third pass", reads: %i[a b], passes: 8) do
      a = 0
      b = 0
      passes = 0
      part :play
      r = rand(4..4)
      x = r
      game_loop do
        passes += 1
        x += 1
        a = x
        b = r
        start_over :play if passes == 3
      end
    end
  end

  def test_start_over_puts_back_an_item_of_a_draw_at_a_computed_place
    agrees("[rand, 0], row[i] stepped, start_over on the third pass", reads: %i[a], passes: 8) do
      a = 0
      passes = 0
      i = 0
      part :play
      row = [rand(4..4), 0]
      game_loop do
        passes += 1
        row[i] += 1
        a = row[0]
        start_over :play if passes == 3
      end
    end
  end

  def test_start_over_puts_back_a_struct_field_of_a_draw_plus_one
    agrees("Pt.new(rand + 1, 0), its field stepped, start_over on the third pass", reads: %i[a], passes: 8) do
      a = 0
      passes = 0
      part :play
      made = AnswerPlain.new(rand(4..4) + 1, 0)
      game_loop do
        passes += 1
        made.x += 1
        a = made.x
        start_over :play if passes == 3
      end
    end
  end

  def test_start_over_puts_back_the_last_number_setup_gave
    agrees("x = 3, read by a loop of setup, x = 5, start_over on the third pass", reads: %i[a seen], passes: 8) do
      a = 0
      seen = 0
      passes = 0
      part :play
      x = 3
      repeat(1) { seen += x }
      x = 5
      game_loop do
        passes += 1
        x += 1
        a = x
        start_over :play if passes == 3
      end
    end
  end

  def test_start_over_puts_back_a_fraction_worked_out_from_a_draw
    agrees("x = rand.to_f + 0.5, stepped, start_over on the third pass", reads: %i[a], passes: 8) do
      a = 0.0
      passes = 0
      part :play
      x = rand(4..4).to_f + 0.5
      game_loop do
        passes += 1
        x += 1.0
        a = x
        start_over :play if passes == 3
      end
    end
  end

  def test_start_over_on_a_line_of_setup_puts_back_what_the_part_holds_at_that_line
    agrees("start_over of a part in setup, then the part's number worked out from it", reads: %i[v0 v3], passes: 4) do
      v0 = 0
      v1 = 3
      part :p
      v3 = 8
      part :q
      start_over :p
      v0 = v3 + v1
      v3 = v0 + 1
      repeat(2) { start_over :p, :q }
      game_loop do
        start_over :p if v0 > 100
        v0 += 0
        v3 += 0
      end
    end
  end

  def test_two_start_overs_in_setup_of_one_part_each_keep_its_numbers_and_play_puts_back_the_end
    agrees("x and row changed between two start_overs of setup, start_over on the third pass", reads: %i[a b], passes: 8) do
      a = 0
      b = 0
      passes = 0
      part :play
      x = 8
      row = [3, 7]
      start_over :play
      x = x - 5
      row[0] = x + row[1]
      start_over :play
      x = x * 1
      row[1] = row[0] + x
      game_loop do
        passes += 1
        x += 1
        row[1] += 1
        a = x
        b = row[1]
        start_over :play if passes == 3
      end
    end
  end

  def test_start_over_in_a_func_that_setup_and_the_game_loop_call
    agrees("call :new_game in setup and on the third pass, with a number of the part set after", reads: %i[a b], passes: 8) do
      a = 0
      b = 0
      passes = 0
      part :play
      lives = 0
      part :other
      func(:new_game) { start_over :play; lives = 3 }
      call :new_game
      game_loop do
        passes += 1
        lives += 1
        a = lives
        call :new_game if passes == 3
        b = passes
      end
    end
  end

  def test_start_over_of_two_parts_in_funcs_that_call_funcs
    agrees("func calls func that starts :p and :q, before and after the numbers are set", reads: %i[a b c], passes: 8) do
      a = 0
      b = 0
      c = 0
      passes = 0
      part :p
      x = 8
      part :q
      y = 5
      func(:one) { start_over :p, :q }
      func(:two) { call :one; x += 1 }
      call :two
      x = x + y
      y = y + 2
      call :two
      y = y + x
      part :main
      game_loop do
        passes += 1
        x += 1
        y += 1
        call :two if passes == 3
        a = x
        b = y
        c = passes
      end
    end
  end

  def test_start_over_in_a_func_leaves_the_numbers_setup_gave
    agrees("call :new_game; y = x; x = 5 and func { x += 1; start_over }", reads: %i[a b c d], passes: 8) do
      a = 0
      b = 0
      c = 0
      d = 0
      passes = 0
      part :play
      x = 8
      z = 8
      func(:new_game) { start_over :play }
      func(:step) { z += 1; start_over :play }
      call :new_game
      y = x
      x = 5
      call :step
      part :main
      game_loop do
        passes += 1
        x += 1
        y += 1
        z += 1
        a = x
        b = y
        c = z
        call :new_game if passes == 3
        d = passes
      end
    end
  end

  def test_start_over_of_a_scene_in_a_func_setup_calls
    agrees("func { start_over :level } called in setup and play", reads: %i[a b], passes: 8) do
      a = 0
      b = 0
      passes = 0
      part :p
      x = 8
      mode = :level
      scene(:level) { x += 1 }
      func(:again) { start_over :level, :p; x += 2 }
      call :again
      x = x + 4
      part :main
      game_loop do
        passes += 1
        call mode
        a = x
        call :again if passes == 3
        b = passes
      end
    end
  end

  def test_start_over_in_an_else_and_a_case_of_setup
    agrees("repeat { if i == 0 ... else start_over } and case i when 1", reads: %i[a b], passes: 8) do
      a = 0
      b = 0
      passes = 0
      part :p
      x = 3
      y = 4
      repeat(2) do |i|
        if i == 0 then x = 9 else start_over :p end
      end
      repeat(2) do |i|
        case i
        when 1 then start_over :p
        else y = y + x
        end
      end
      y = y + 1
      part :main
      game_loop do
        passes += 1
        x += 1
        y += 1
        start_over :p if passes == 3
        a = x
        b = y
      end
    end
  end

  def test_start_over_puts_back_an_array_a_repeat_wrote_in_setup
    agrees("repeat { row[1] = rand }, start_over on the third pass", reads: %i[a], passes: 8) do
      a = 0
      passes = 0
      part :play
      row = [3, 7]
      repeat(1) { row[1] = rand(30..30) }
      game_loop do
        passes += 1
        row[1] += 1
        a = row[1]
        start_over :play if passes == 3
      end
    end
  end

  def test_start_over_puts_back_an_array_a_func_grew_in_setup
    agrees("func { row << 5 }, start_over on the third pass", reads: %i[a n], passes: 8) do
      a = 0
      n = 0
      passes = 0
      part :play
      row = [3, 7]
      func(:grow) { row << 5 }
      call :grow
      game_loop do
        passes += 1
        row << 1 if passes < 3
        row[2] += 1
        a = row[2]
        n = row.size
        start_over :play if passes == 3
      end
    end
  end

  # A number a line above the loop changed, then an item or a field holds: each place its own.

  def test_a_drawn_number_stepped_on_its_line_and_then_held_by_an_item_changes_alone
    agrees("r = rand; r += 1; row = [r, 0]; row[0] += 2", reads: %i[a b]) do
      r = rand(4..4)
      r += 1
      row = [r, 0]
      a = 0
      b = 0
      game_loop do
        row[0] += 2
        a = row[0]
        b = r
      end
    end
  end

  def test_a_drawn_number_stepped_by_times_and_then_held_by_an_item_changes_alone
    agrees("r = rand; 3.times { r += 1 }; row = [r, 0]; row[0] += 2", reads: %i[a b]) do
      r = rand(4..4)
      3.times { r += 1 }
      row = [r, 0]
      a = 0
      b = 0
      game_loop do
        row[0] += 2
        a = row[0]
        b = r
      end
    end
  end

  def test_an_item_holds_the_number_a_repeat_left_and_changes_alone
    agrees("n = 4; repeat { n += 1 }; row = [n, 0]; row[0] += 2", reads: %i[a b]) do
      n = 4
      repeat(3) { n += 1 }
      row = [n, 0]
      a = 0
      b = 0
      game_loop do
        row[0] += 2
        a = row[0]
        b = n
      end
    end
  end

  def test_a_field_holds_the_number_a_repeat_left_and_changes_alone
    agrees("n = 4; repeat { n += 1 }; q = Pt.new(n); q.x += 2", reads: %i[a b]) do
      n = 4
      repeat(1) { n += 1 }
      q = AnswerPoint.new(n, 0, 0)
      a = 0
      b = 0
      game_loop do
        q.x += 2
        a = q.x
        b = n
      end
    end
  end

  def test_a_hash_item_of_a_draw_changes_alone
    agrees("h = { x: r }; h[:x] += 2", reads: %i[a b]) do
      r = rand(4..4)
      h = { x: r }
      a = 0
      b = 0
      game_loop do
        h[:x] += 2
        a = h[:x]
        b = r
      end
    end
  end

  # A drawn number two places hold that setup changes away from its own line: the console puts it
  # in a place right after the draw, so it cannot tell which side of the change a place was.

  CHANGED_AWAY_FROM_ITS_LINE = "holds too and `repeat`"

  def test_a_name_takes_the_drawn_number_a_repeat_left
    agrees("r = rand; repeat { r += 1 }; x = r", reads: %i[a]) do
      r = rand(4..4)
      repeat(3) { r += 1 }
      x = r
      a = 0
      game_loop do
        x += 1
        a = x + r
      end
    end
  end

  def test_a_drawn_number_a_repeat_changes_after_a_name_takes_it_is_refused
    refused("x = r; repeat { r += 1 }", CHANGED_AWAY_FROM_ITS_LINE) do
      r = rand(4..4)
      x = r
      repeat(3) { r += 1 }
      a = 0
      game_loop do
        x += 1
        a = x + r
      end
    end
  end

  def test_a_drawn_number_a_func_changes_before_a_field_takes_it_is_refused
    refused("func r += 1; call; q = Pt.new(r)", CHANGED_AWAY_FROM_ITS_LINE) do
      r = rand(4..4)
      func(:step_up) { r += 1 }
      call :step_up
      q = AnswerPoint.new(r, 0, 0)
      a = 0
      game_loop do
        q.x += 2
        a = q.x + r
      end
    end
  end

  def test_a_drawn_number_an_every_changes_before_an_item_takes_it_is_refused
    refused("every { r += 1 }; row = [r, 0]", CHANGED_AWAY_FROM_ITS_LINE) do
      r = rand(4..4)
      every(1) { r += 1 }
      row = [r, 0]
      a = 0
      game_loop do
        a = row[0]
        r += 10
      end
    end
  end

  def test_a_drawn_number_a_repeat_changes_before_an_item_takes_it_is_refused
    refused("repeat { r += 1 }; row = [r, 0]; row[0] += 2", CHANGED_AWAY_FROM_ITS_LINE) do
      r = rand(4..4)
      repeat(3) { r += 1 }
      row = [r, 0]
      a = 0
      game_loop do
        row[0] += 2
        a = row[0] + r
      end
    end
  end

  # A number worked out from one (`r + 1`) is the number as it was: worked out before the
  # `repeat` it is kept from before it, and after the `repeat` it is from the number then.

  def test_a_number_worked_out_from_a_draw_after_a_repeat_agrees
    agrees("repeat { r += 1 }; q = Pt.new(r + 1)", reads: %i[a]) do
      r = rand(3..3)
      repeat(3) { r += 1 }
      q = AnswerPoint.new(r + 1, 0, 0)
      a = 0
      game_loop do
        a = (q.x * 100) + r
      end
    end
  end

  def test_a_number_worked_out_from_a_draw_before_a_repeat_agrees
    agrees("q = Pt.new(r + 1); repeat { r += 1 }", reads: %i[a]) do
      r = rand(3..3)
      q = AnswerPoint.new(r + 1, 0, 0)
      repeat(3) { r += 1 }
      a = 0
      game_loop do
        a = (q.x * 100) + r
      end
    end
  end

  # A field, item, Hash value or object that holds a number worked out from one the game changes
  # holds the number as it was, in every place that holds it.

  def test_a_struct_field_holds_the_number_worked_out_before_the_loop_changes_it
    agrees("r = 3; repeat { r += 1 }; q = Pt.new(r + 1); r += 20", reads: %i[a], passes: 3) do
      r = 3
      repeat(2) { r += 1 }
      q = AnswerPoint.new(r + 1, 0, 0)
      a = 0
      game_loop do
        r += 20
        a = (q.x * 1000) + r
      end
    end
  end

  def test_two_fields_of_one_worked_out_number_are_two_numbers
    agrees("m = r + 1; q = Pt.new(m); s = Pt.new(m); q.x += 40", reads: %i[a], passes: 3) do
      r = 3
      repeat(2) { r += 1 }
      m = r + 1
      q = AnswerPoint.new(m, 0, 0)
      s = AnswerPoint.new(m, 0, 0)
      a = 0
      game_loop do
        r += 20
        q.x += 40
        a = (q.x * 10_000) + (s.x * 100) + r
      end
    end
  end

  def test_an_item_and_a_hash_value_hold_the_number_a_func_changes
    agrees("row = [r + 1, 1]; h = { x: r * 2 }; func r += 20", reads: %i[a b], passes: 3) do
      r = rand(3..3)
      func(:go) { r += 20 }
      row = [r + 1, 1]
      h = { x: r * 2 }
      a = 0
      b = 0
      game_loop do
        call :go
        a = (row[0] * 1000) + r
        b = (h[:x] * 1000) + r
      end
    end
  end

  def test_an_object_holds_the_number_an_every_changes
    agrees("b = Box.new(r + 1); every r += 20", reads: %i[a], passes: 3) do
      r = 3
      repeat(2) { r += 1 }
      box = AnswerCarrier.new(r + 1)
      a = 0
      game_loop do
        every(1) { r += 20 }
        a = (box.x * 1000) + r
      end
    end
  end

  def test_a_data_that_holds_a_number_worked_out_from_one_the_game_changes_is_refused
    refused("s = Data.new(r + 1); r += 20", "keeps the number it was made with") do
      r = 3
      repeat(2) { r += 1 }
      s = AnswerFixed.new(r + 1)
      a = 0
      game_loop do
        r += 20
        a = (s.x * 1000) + r
      end
    end
  end

  # A place that holds a number worked out from a draw is a place like any other: its object can
  # be added to an Array, taken out, sorted and searched.

  def test_an_object_at_a_worked_out_drawn_position_whose_array_grows
    agrees("stars = Array.new(3) { Pt.new(rand * 10) }; <<", reads: %i[a], passes: 4) do
      stars = Array.new(3) { AnswerPoint.new(rand(2..2) * 10, 5, 0) }
      a = 0
      game_loop do
        stars << AnswerPoint.new(4, 5, 0) if stars.size < 5
        stars.each { |star| star.x += 1 }
        a = stars.sum { |star| star.x }
      end
    end
  end

  def test_an_object_at_a_worked_out_drawn_position_whose_array_shrinks
    agrees("stars = Array.new(3) { Pt.new(rand * 10) }; reject!", reads: %i[a], passes: 4) do
      stars = Array.new(3) { AnswerPoint.new(rand(2..2) * 10, 5, 0) }
      a = 0
      game_loop do
        stars.reject! { |star| star.x > 21 } if stars.size > 2
        stars.each { |star| star.x += 1 }
        a = stars.sum { |star| star.x } + (stars.size * 1000)
      end
    end
  end

  def test_an_object_at_a_worked_out_drawn_position_whose_array_is_read_at_a_number
    agrees("stars = Array.new(3) { Pt.new(rand * 10) }; stars[i].x", reads: %i[a], passes: 4) do
      stars = Array.new(3) { AnswerPoint.new(rand(2..2) * 10, 5, 0) }
      i = 0
      a = 0
      game_loop do
        stars[i].x += 1
        a = stars.sum { |star| star.x }
        i += 1 if i < 2
      end
    end
  end

  def test_an_object_at_a_worked_out_drawn_position_whose_array_holds_a_cursor
    agrees("stars = Array.new(3) { Pt.new(rand * 10) }; cur = other", reads: %i[a], passes: 4) do
      stars = Array.new(3) { AnswerPoint.new(rand(2..2) * 10, 5, 0) }
      i = 0
      a = 0
      game_loop do
        cur = stars[i]
        cur = stars[2] if i > 0
        cur.x += 1
        a = stars.sum { |star| star.x }
        i += 1 if i < 2
      end
    end
  end

  def test_an_object_at_a_worked_out_drawn_position_whose_array_is_sorted
    agrees("stars = Array.new(3) { Pt.new(rand * 10) }; sort_by!", reads: %i[a], passes: 4) do
      stars = Array.new(3) { AnswerPoint.new(rand(2..2) * 10, 5, 0) }
      a = 0
      game_loop do
        stars[0].x += 1
        stars.sort_by! { |star| -star.x }
        a = (stars[0].x * 100) + stars[2].x
      end
    end
  end

  def test_an_object_at_a_worked_out_drawn_position_whose_array_is_searched
    agrees("stars = Array.new(3) { Pt.new(rand * 10) }; find", reads: %i[a], passes: 4) do
      stars = Array.new(3) { AnswerPoint.new(rand(2..2) * 10, 5, 0) }
      a = 0
      game_loop do
        found = stars.find { |star| star.x >= 0 }
        found.x += 1 if found
        a = stars.sum { |star| star.x }
      end
    end
  end

  def test_an_object_at_a_worked_out_drawn_position_whose_array_gives_its_least
    agrees("stars = Array.new(3) { Pt.new(rand * 10) }; min_by", reads: %i[a], passes: 4) do
      stars = Array.new(3) { AnswerPoint.new(rand(2..2) * 10, 5, 0) }
      a = 0
      game_loop do
        least = stars.min_by { |star| star.x }
        least.x += 1
        a = stars.sum { |star| star.x }
      end
    end
  end

  def test_an_array_of_numbers_beside_a_place_worked_out_from_its_draw_is_changed_and_grows
    agrees("s = [rand, 0]; q = Pt.new(s[0] + 1); s[i] += 5; t << 4", reads: %i[a b], passes: 4) do
      s = [rand(7..7), 0]
      t = [rand(3..3), 0]
      q = AnswerPoint.new(s[0] + 1, t[0] * 2, 0)
      i = 0
      a = 0
      b = 0
      game_loop do
        s[i] += 5
        t << 4 if t.size < 4
        a = (q.x * 1000) + s[0]
        b = (q.y * 1000) + t.size
        i = 1
      end
    end
  end

  def test_a_data_that_holds_a_worked_out_draw_nothing_changes
    agrees("r = rand + 3; q = Data.new(r + 1)", reads: %i[a]) do
      a = 0
      r = rand(2..2) + 3
      q = AnswerFixed.new(r + 1)
      game_loop do
        a = q.x
      end
    end
  end

  def test_a_data_only_setup_reads_where_the_loop_steps_its_source
    agrees("q = Data.new(r + 1); b = q.x; r += 20", reads: %i[a]) do
      r = 3
      repeat(2) { r += 1 }
      q = AnswerFixed.new(r + 1)
      b = q.x
      a = 0
      game_loop do
        r += 20
        a = (b * 1000) + r
      end
    end
  end

  def test_a_test_worked_out_from_a_number_keeps_its_answer
    agrees("q = Pt.new(r > 25); r += 20", reads: %i[a], passes: 3) do
      r = 20
      repeat(2) { r += 1 }
      q = AnswerPoint.new(r > 25, 0, 0)
      a = 0
      game_loop do
        r += 20
        a = q.x ? 1 : 2
      end
    end
  end

  def test_a_number_worked_out_from_a_var_or_a_sprite_keeps_what_it_was
    agrees("v = var(:v, 3); q = Pt.new(v + 1); y = v + 2; sprite s.x + 1", reads: %i[a b], passes: 3) do
      image :dot, "#" => :white do
        "#"
      end
      v = var(:v, 3) # `var`: the case is a number worked out from a `var` line's variable
      s = sprite :dot, at: [3, 4]
      q = AnswerPoint.new(v + 1, s.x + 1, 0)
      y = v + 2
      a = 0
      b = 0
      game_loop do
        v += 20
        s.x += 30
        a = (q.x * 100) + y
        b = q.y
      end
    end
  end

  # An Array that holds a number worked out from a draw, and that the game changes, keeps its
  # numbers in a list of its own, given them after the draws.

  def test_a_changed_array_holds_numbers_worked_out_from_a_draw
    agrees("row = [rand + 1, rand, 7]; each_index { row[i] += 1 }", reads: %i[a b]) do
      row = [rand(3..3) + 1, rand(2..2), 7]
      twice = Array.new(3, rand(5..5) * 2)
      a = 0
      b = 0
      game_loop do
        row.each_index { |i| row[i] += 1 }
        twice[0] += 1
        a = row.sum
        b = (twice[0] * 100) + twice[1]
      end
    end
  end

  def test_an_array_of_worked_out_draws_is_written_at_a_number_the_game_changes
    agrees("row = Array.new(3) { rand + 1 }; row[i] += 1", reads: %i[a], passes: 3) do
      row = Array.new(3) { rand(3..3) + 1 }
      i = 0
      a = 0
      game_loop do
        row[i] += 1
        a = (row[0] * 100) + row[1]
        i = 1
      end
    end
  end

  def test_an_array_holds_its_own_copy_of_a_name_worked_out_from_a_draw
    agrees("y = rand + 1; row = [y, 5]; row[0] += 1", reads: %i[a]) do
      y = rand(3..3) + 1
      row = [y, 5]
      a = 0
      game_loop do
        row[0] += 1
        a = (row[0] * 100) + y
      end
    end
  end

  def test_an_array_of_a_worked_out_draw_grows
    agrees("row = [rand * 2]; row << 4 if row.size < 3", reads: %i[a], passes: 3) do
      row = [rand(3..3) * 2]
      a = 0
      game_loop do
        row << 4 if row.size < 3
        a = row.sum
      end
    end
  end

  def test_a_changed_array_holds_a_fraction_worked_out_from_a_draw
    agrees("row = [rand * 0.5, 5]; row[0] += 0.5", reads: %i[a]) do
      row = [rand(3..3) * 0.5, 5]
      a = 0.0
      game_loop do
        row[0] += 0.5
        a = row[0] + row[1]
      end
    end
  end

  # What a scene's `||=` or `once` makes is the scene's, with what its `initialize` made.

  def test_start_over_puts_back_a_struct_made_in_the_initialize_of_an_object_a_scene_keeps
    agrees("@play ||= an object that makes a Struct, start_over on the third pass", reads: %i[out], passes: 8) do
      out = 0
      passes = 0
      mode = :play
      scene :play do
        @play ||= AnswerPointKeeper.new
        @play.point.x += 1
        @play.point.y += @play.point.x
        passes += 1
        out = (@play.point.x * 100) + @play.point.y
        start_over :play if passes == 3
      end
      game_loop { call mode }
    end
  end

  def test_start_over_puts_back_an_object_whose_initialize_makes_a_set
    agrees("@play ||= an object that makes a Set, start_over on the third pass", reads: %i[out], passes: 8) do
      out = 0
      passes = 0
      mode = :play
      scene :play do
        @play ||= AnswerSetKeeper.new
        passes += 1
        @play.hits += passes
        out = @play.hits
        start_over :play if passes == 3
      end
      game_loop { call mode }
    end
  end

  # No line of a game changes a Set on the console, with a part put back or without.
  def test_start_over_with_a_set_the_game_adds_to_is_refused
    refused("@play.lucky.add", /`add` on Set/) do
      passes = 0
      mode = :play
      scene :play do
        @play ||= AnswerSetKeeper.new
        passes += 1
        @play.lucky.add(passes)
        start_over :play if passes == 3
      end
      game_loop { call mode }
    end
  end

  def test_start_over_puts_back_objects_with_a_struct_and_a_set_held_by_locals_of_a_part
    agrees("play = an object that makes a Struct, start_over on the third pass", reads: %i[out], passes: 8) do
      out = 0
      passes = 0
      part :play
      play = AnswerPointKeeper.new
      sets = AnswerSetKeeper.new
      game_loop do
        play.point.x += 1
        sets.hits += 2
        passes += 1
        out = (play.point.x * 100) + sets.hits
        start_over :play if passes == 3
      end
    end
  end

  def test_start_over_puts_back_what_a_once_of_a_scene_made
    agrees("play = once { an object that makes a Struct }", reads: %i[out], passes: 8) do
      out = 0
      passes = 0
      mode = :play
      scene :play do
        play = once { AnswerPointKeeper.new }
        play.point.x += 1
        passes += 1
        out = play.point.x
        start_over :play if passes == 3 || passes == 5
      end
      game_loop { call mode }
    end
  end

  def test_start_over_puts_back_objects_arrays_and_later_objects_of_what_a_scene_keeps
    agrees("@play ||= an object of objects", reads: %i[out], passes: 8) do
      out = 0
      passes = 0
      mode = :play
      scene :play do
        @play ||= AnswerNestKeeper.new(3)
        @play.keeper.point.y += 1
        @play.items[1] += 10
        @play.spare.point.x += 100
        passes += 1
        out = (@play.spare.point.x * 100) + (@play.items[1] * 10) + @play.keeper.point.y
        start_over :play if passes == 3
      end
      game_loop { call mode }
    end
  end

  # Only the scene named goes back, and what the game loop itself keeps is in no scene.
  def test_start_over_leaves_what_another_scene_and_the_game_loop_keep
    agrees("two scenes and the loop keep an object each", reads: %i[out other kept], passes: 9) do
      out = other = kept = 0
      passes = 0
      mode = :play
      scene :play do
        @play ||= AnswerPointKeeper.new
        @play.point.x += 1
        out = @play.point.x
        start_over :play if passes == 5
        mode = :rest
      end
      scene :rest do
        @rest ||= AnswerPointKeeper.new
        @rest.point.x += 1
        other = @rest.point.x
        mode = :play
      end
      game_loop do
        @kept ||= AnswerPointKeeper.new
        @kept.point.x += 1
        kept = @kept.point.x
        passes += 1
        call mode
      end
    end
  end

  # Either scene can be the one that makes it, so which one it goes back with cannot be told.
  def test_start_over_with_an_object_two_scenes_make_is_refused
    refused("@play ||= in two scenes", /where setup makes a field the game changes \(`x`\)/) do
      passes = 0
      mode = :one
      scene :one do
        @play ||= AnswerPointKeeper.new
        @play.point.x += 1
        mode = :two
      end
      scene :two do
        @play ||= AnswerPointKeeper.new
        passes += 1
        start_over :one if passes == 2
        mode = :one
      end
      game_loop { call mode }
    end
  end

  # Ruby makes a new object for the one scene, and the other goes on with the old one.
  def test_start_over_with_an_object_another_scene_keeps_too_is_refused
    refused("@held ||= a holder of @play", /`start_over` or `keep part:` in a game/) do
      out = 0
      passes = 0
      mode = :one
      scene :one do
        @play ||= AnswerPointKeeper.new
        @play.point.x += 1
        passes += 1
        start_over :one if passes == 2
        mode = :two
      end
      scene :two do
        @held ||= AnswerHolder.new(@play)
        out = @held.held.point.x
        mode = :one
      end
      game_loop { call mode }
    end
  end

  def test_start_over_puts_back_an_array_of_a_worked_out_draw
    agrees("part; row = [rand + 1, 5]; row[0] += 1; start_over", reads: %i[a], passes: 4) do
      part :play
      row = [rand(3..3) + 1, 5]
      passes = 0
      a = 0
      game_loop do
        passes += 1
        a = (row[0] * 100) + row[1]
        row[0] += 1
        start_over :play if passes == 2
      end
    end
  end

  # A line of setup may write what a number was worked out from after a place was given it: the
  # place's copy is taken ahead of that line.

  def test_a_var_given_another_number_after_a_field_was_worked_out_from_it
    agrees("q = Pt.new(v + 1); v = 9", reads: %i[a], passes: 3) do
      v = var(:v, 3) # `var`: the case is a number worked out from a `var` line's variable
      q = AnswerPoint.new(v + 1, 5, 0)
      v = 9
      a = 0
      game_loop do
        q.x += 1
        a = (q.x * 100) + v
      end
    end
  end

  def test_a_var_added_to_after_an_array_was_worked_out_from_it
    agrees("row = [v + 1, 5]; v += 3; row[0] += 1", reads: %i[a], passes: 3) do
      v = var(:v, 3) # `var`: as above, held by an Array
      row = [v + 1, 5]
      v += 3
      a = 0
      game_loop do
        row[0] += 1
        a = (row[0] * 100) + v
      end
    end
  end

  def test_a_draw_given_another_number_after_a_repeat_and_a_field_worked_out_from_it
    agrees("repeat { r += 1 }; q = Pt.new(r + 1); r = 9", reads: %i[a], passes: 3) do
      r = rand(3..3)
      repeat(2) { r += 1 }
      q = AnswerPoint.new(r + 1, 5, 0)
      r = 9
      a = 0
      game_loop do
        q.x += 1
        a = (q.x * 100) + r
      end
    end
  end

  # A routine setup calls is built after the setting up, so what it writes is known from the
  # build before. A place holds the number from before the call.

  def test_a_number_held_before_setup_calls_a_routine_keeps_what_it_was
    agrees("repeat { r += 1 }; q = Pt.new(r + 1); call :up", reads: %i[a], passes: 3) do
      r = 3
      repeat(1) { r += 1 }
      func(:up) { r += 1 }
      q = AnswerPoint.new(r + 1, 0, 0)
      row = [r, r * 2]
      h = { x: r }
      call :up
      a = 0
      game_loop do
        a = (q.x * 10_000) + (row[0] * 1000) + (row[1] * 10) + (h[:x] * 100_000) + r
      end
    end
  end

  def test_a_number_held_before_a_repeat_that_calls_a_routine_that_calls_another
    agrees("q = Pt.new(r + 1); repeat { call :up }, where :up calls :more", reads: %i[a], passes: 3) do
      r = 3
      repeat(1) { r += 1 }
      func(:up) { call :more }
      func(:more) { r += 1 }
      q = AnswerPoint.new(r + 1, r, 0)
      repeat(2) { call :up }
      a = 0
      game_loop do
        a = (q.x * 10_000) + (q.y * 100) + r
      end
    end
  end

  def test_a_plain_number_worked_out_around_a_repeat_agrees
    agrees("s = Pt.new(r + 1); repeat { r += 1 }; q = Pt.new(r + 1)", reads: %i[a]) do
      r = 4
      s = AnswerPoint.new(r + 1, 0, 0)
      repeat(3) { r += 1 }
      q = AnswerPoint.new(r + 1, 0, 0)
      a = 0
      game_loop do
        s.x += 1
        a = (s.x * 10_000) + (q.x * 100) + r
      end
    end
  end

  # A line that gives a variable a new number leaves every place that was given the old one with
  # the old one, as Ruby does: a field, an item, a Hash value, an object.

  def test_a_field_keeps_a_worked_out_draw_a_later_line_changes
    agrees("r = rand + 3; q = Pt.new(r); r += 3", reads: %i[a]) do
      r = rand(4..4) + 3
      q = AnswerPoint.new(r, 1, 0)
      r += 3
      a = 0
      game_loop do
        a = (q.x * 100) + r
      end
    end
  end

  def test_a_field_keeps_a_counted_number_a_later_line_changes
    agrees("repeat { n += 1 }; q = Pt.new(n); n += 5", reads: %i[a]) do
      n = 4
      repeat(3) { n += 1 }
      q = AnswerPoint.new(n, 1, 0)
      n += 5
      a = 0
      game_loop do
        q.x += 20
        a = (q.x * 100) + n
      end
    end
  end

  def test_holders_between_two_changes_of_a_draw_keep_the_first
    agrees("r += 3; [r] and { x: r } and Box.new(r); r = 9", reads: %i[a b c]) do
      r = rand(3..3)
      r += 3
      row = [r, 1]
      h = { x: r }
      box = AnswerCarrier.new(r)
      r = 9
      a = 0
      b = 0
      c = 0
      game_loop do
        a = (row[0] * 100) + r
        b = h[:x]
        c = box.x
      end
    end
  end

  def test_a_hash_value_and_the_name_that_took_it_change_apart
    agrees("h = { k: r }; y = h[:k]; h[:k] += 3", reads: %i[a b]) do
      r = rand(4..4) + 3
      h = { k: r }
      y = h[:k]
      h[:k] += 3
      h[:k] += 3
      a = 0
      b = 0
      game_loop do
        a = (y * 100) + r
        b = h[:k]
      end
    end
  end

  def test_a_field_worked_out_before_a_repeat_keeps_its_number
    agrees("q = Pt.new(r + 1); repeat { r += 1 }; q.x += 20", reads: %i[a]) do
      r = rand(4..4) + 3
      q = AnswerPoint.new(r + 1, 1, 0)
      repeat(2) { r += 1 }
      a = 0
      game_loop do
        q.x += 20
        a = (q.x * 100) + r
      end
    end
  end

  def test_a_data_that_holds_a_number_a_later_line_changes_is_refused
    refused("s = Fixed.new(r); r += 3", "cannot change holds") do
      r = rand(4..4) + 3
      s = AnswerFixed.new(r)
      r += 3
      a = 0
      game_loop do
        a = (s.x * 100) + r
      end
    end
  end

  # --- words setup makes on a tiled screen ---
  #
  # A line of setup follows a number written in the call, and draws any String made before the call
  # as Ruby holds it.

  # Thirty letters, worked out.
  WORDS_OF_TIMES = "A" * 30

  # A game written inside a method can make its words from that method's own local.
  def test_words_made_from_a_local_outside_the_game_are_drawn
    row = 3
    words = "OPTION#{row}"
    agrees("words from a local outside the game", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      draw_text words, 0, 0, :white
      draw_text "AN #{words}", 0, 8, :white if words == "OPTION3"
      game_loop { n += 1 }
    end
  end

  def test_words_ruby_repeats_are_drawn
    agrees("\"A\" * 30", reads: %i[n], passes: 2) do
      screen :tiled, allow_crowded_rows: true # thirty letters on one row, on purpose
      n = 0
      draw_text "A" * 30, 0, 0, :white
      game_loop { n += 1 }
    end
  end

  def test_words_a_constant_holds_that_ruby_repeated_are_drawn
    agrees("a constant of \"A\" * 30", reads: %i[n], passes: 2) do
      screen :tiled, allow_crowded_rows: true # thirty letters on one row, on purpose
      n = 0
      draw_text WORDS_OF_TIMES, 0, 0, :white
      game_loop { n += 1 }
    end
  end

  def test_words_ruby_joins_are_drawn
    agrees("join", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      w = %w[PRESS START].join(" ")
      draw_text w, 0, 0, :white
      game_loop { n += 1 }
    end
  end

  def test_words_ruby_adds_together_are_drawn
    agrees("a + \" START\"", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      a = "PRESS"
      draw_text a + " START", 0, 0, :white
      game_loop { n += 1 }
    end
  end

  def test_words_ruby_upcases_are_drawn
    agrees("upcase", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      draw_text "hi".upcase, 0, 0, :white
      game_loop { n += 1 }
    end
  end

  def test_words_picked_from_a_list_of_words_are_drawn
    agrees("names[1]", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      names = %w[ONE TWO]
      draw_text names[1], 0, 0, :white
      game_loop { n += 1 }
    end
  end

  def test_words_ruby_pads_are_drawn
    agrees("ljust", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      draw_text "HI".ljust(6, "."), 0, 0, :white
      game_loop { n += 1 }
    end
  end

  def test_words_ruby_formats_are_drawn
    agrees("format", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      draw_text format("%03d", 7), 0, 0, :white
      game_loop { n += 1 }
    end
  end

  def test_words_ruby_makes_with_a_block_are_drawn
    agrees("map with a block, and with &:", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      names = %w[one two]
      draw_text names.map(&:upcase).join("/"), 0, 0, :white
      draw_text names.map { |name| name + "!" }.join, 0, 8, :white
      game_loop { n += 1 }
    end
  end

  def test_words_made_of_a_block_s_own_words_are_drawn
    agrees("each_with_index, w + \"!\"", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      mark = "!"
      %w[ONE TWO].each_with_index { |w, i| draw_text w + mark + i.to_s, 0, i * 8, :white }
      game_loop { n += 1 }
    end
  end

  # A Struct whose fields setup fills with words.
  WordsRow = Struct.new(:title)

  def test_words_a_name_set_more_than_once_holds_are_drawn
    agrees("w = w * 3, w += \"!\"", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      w = "A"
      w = w * 3
      w += "!"
      draw_text w, 0, 0, :white
      game_loop { n += 1 }
    end
  end

  def test_words_an_instance_variable_set_more_than_once_holds_are_drawn
    agrees("@w += \"!\"", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      @w = "A"
      @w += "!"
      draw_text @w, 0, 0, :white
      game_loop { n += 1 }
    end
  end

  def test_words_a_method_of_the_game_gives_are_drawn
    agrees("def title", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      def title = "AB"
      draw_text title, 0, 0, :white
      game_loop { n += 1 }
    end
  end

  def test_words_a_method_of_the_game_makes_from_what_it_is_handed_are_drawn
    agrees("def greet(name)", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      def greet(name) = "HI " + name
      draw_text greet("BOB"), 0, 0, :white
      game_loop { n += 1 }
    end
  end

  def test_words_a_method_of_several_lines_gives_are_drawn
    agrees("a method of several lines", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      def boxed
        w = +"B"
        w << "A"
        w + "C"
      end
      draw_text boxed, 0, 0, :white
      game_loop { n += 1 }
    end
  end

  def test_words_a_block_of_several_lines_makes_are_drawn
    agrees("a block of two lines", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      w = %w[A B].map do |c|
        d = c + "!"
        d * 2
      end.join
      draw_text w, 0, 0, :white
      game_loop { n += 1 }
    end
  end

  def test_words_array_new_makes_are_drawn
    agrees("Array.new(3) { \"A\" }.join", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      draw_text Array.new(3) { "A" }.join, 0, 0, :white
      draw_text Array.new(2, "-").join, 0, 8, :white
      game_loop { n += 1 }
    end
  end

  def test_words_a_struct_s_field_setup_fills_holds_are_drawn
    agrees("a Struct's field", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      row = WordsRow.new("ONE")
      draw_text row.title, 0, 0, :white
      other = WordsRow.new("X")
      other.title = "TWO"
      draw_text other.title, 0, 8, :white
      game_loop { n += 1 }
    end
  end

  # A count of rounds that the game never changes.
  WORDS_ROUNDS = 3

  def test_words_added_in_a_block_of_the_game_itself_are_drawn
    agrees("game.part, and a list's size", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      game = self
      list = %w[A B]
      w = +"A"
      game.part(:hud) { w << "B" }
      list.size.times { w << "C" }
      draw_text w, 0, 0, :white
      game_loop { n += 1 }
    end
  end

  def test_words_added_to_a_fixed_number_of_times_are_drawn
    agrees("3.times { w += \"B\" }", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      w = "A"
      3.times { w += "B" }
      draw_text w, 0, 0, :white
      game_loop { n += 1 }
    end
    agrees("3.times { w << \"B\" }", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      w = +"A"
      3.times { w << "B" }
      draw_text w, 0, 0, :white
      game_loop { n += 1 }
    end
    agrees("WORDS_ROUNDS.times", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      w = +"A"
      WORDS_ROUNDS.times { w << "B" }
      WORDS_ROUNDS.times { w += "C" }
      draw_text w, 0, 0, :white
      game_loop { n += 1 }
    end
    agrees("%w[B C].each { |c| w += c }", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      w = "A"
      %w[B C].each { |c| w += c }
      draw_text w, 0, 0, :white
      game_loop { n += 1 }
    end
  end

  def test_words_of_a_multiple_assignment_are_drawn
    agrees("a, b = \"A\", \"B\"", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      a, b = "A", "B"
      draw_text a, 0, 0, :white
      draw_text b + a, 0, 8, :white
      game_loop { n += 1 }
    end
  end

  def test_words_a_method_with_a_default_gives_are_drawn
    agrees("def mark(a = \"X\")", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      def mark(a = "X", b = a + "Y") = b + "!"
      draw_text mark, 0, 0, :white
      draw_text mark("Z"), 0, 8, :white
      game_loop { n += 1 }
    end
  end

  # Words made before the call are drawn as Ruby holds them, whatever they were made from.

  def test_words_made_from_a_changed_number_before_the_call_show_as_ruby_holds_them
    agrees('label = "S #{score}"', reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 0
      label = "S #{score}"
      draw_text label, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
    agrees("w += score.to_s", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 0
      w = "A"
      w += score.to_s
      draw_text w, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
    agrees("set under a test of score", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 0
      w = "A"
      w = "B" if score > 3
      draw_text w, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
    agrees("a, b = \"A\", score.to_s", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 3
      a, b = "A", score.to_s
      draw_text b + a, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
  end

  def test_words_a_method_of_the_game_makes_from_a_changed_number_show_as_ruby_holds_them
    agrees("a method that reads @score", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      @score = 0
      def label = "S #{@score}"
      draw_text label, 0, 0, :white
      game_loop do
        n += 1
        @score += 1
      end
    end
    agrees("a method that calls one that reads @score", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      @score = 0
      def label = "S #{@score}"
      def title = label + "!"
      draw_text title, 0, 0, :white
      game_loop do
        n += 1
        @score += 1
      end
    end
    agrees("a method that calls itself", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 0
      def stars(count) = count > 0 ? stars(count - 1) + "A" : ""
      draw_text stars(3), 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
    agrees("a default that reads @score", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      @score = 3
      def mark(a = @score.to_s) = a + "!"
      draw_text mark, 0, 0, :white
      game_loop do
        n += 1
        @score += 1
      end
    end
    agrees("a lambda's words", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 0
      status = -> { "S #{score}" }
      draw_text status.call, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
    agrees("a lambda that reads nothing", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 0
      title = -> { "AB" }
      draw_text title.call, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
  end

  def test_words_a_block_of_setup_makes_from_a_changed_number_show_as_ruby_holds_them
    agrees("a block with a line that reads score", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 0
      w = %w[A B].map do |c|
        d = c + score.to_s
        d * 2
      end.join
      draw_text w, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
    agrees("w + label in each", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 0
      label = "S #{score}"
      %w[ONE TWO].each_with_index { |w, i| draw_text w + label, 0, i * 8, :white }
      game_loop do
        n += 1
        score += 1
      end
    end
  end

  def test_words_of_a_block_over_a_list_a_method_writes_into_show_as_ruby_holds_them
    agrees("names.each, names written by a method", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      names = %w[ONE TWO]
      change = ->(list) { list[1] = "SIX" }
      names.each_with_index { |w, i| draw_text w, 0, i * 8, :white }
      game_loop do
        n += 1
        change.call(names)
      end
    end
  end

  # What stays refused: a call whose own argument reads what the game changes, in a form the line
  # does not follow. The refusal names what is read.

  def test_words_added_to_a_changed_number_in_the_call_are_refused
    refused("a + score.to_s", /`draw_text` given words that read `score`, which the game changes/) do
      screen :tiled
      score = 0
      a = "S "
      draw_text a + score.to_s, 0, 0, :white
      game_loop { score += 1 }
    end
    refused('"S " + score.to_s', /`draw_text` given words that read `score`, which the game changes/) do
      screen :tiled
      score = 0
      draw_text "S " + score.to_s, 0, 0, :white
      game_loop { score += 1 }
    end
    refused("format", /`draw_text` given words that read `score`, which the game changes/) do
      screen :tiled
      score = 0
      draw_text format("S %d", score), 0, 0, :white
      game_loop { score += 1 }
    end
  end

  def test_words_picked_by_a_changed_number_in_the_call_are_refused
    refused("names[pick]", /`draw_text` given words that read `pick`, which the game changes/) do
      screen :tiled
      pick = 0
      names = %w[ONE TWO]
      draw_text names[pick], 0, 0, :white
      game_loop { pick = 1 - pick }
    end
    refused("score > 5 ? \"A\" : \"B\"", /`draw_text` given words that read `score`, which the game changes/) do
      screen :tiled
      score = 0
      draw_text score > 5 ? "A" : "B", 0, 0, :white
      game_loop { score += 1 }
    end
  end

  def test_words_of_a_list_the_game_writes_into_are_refused
    refused("names[1], names written", /`draw_text` given words that read `names`, which the game changes/) do
      screen :tiled
      names = %w[ONE TWO]
      draw_text names[1], 0, 0, :white
      game_loop { names[1] = "SIX" }
    end
    refused("names[0], names[1] written", /`draw_text` given words that read `names`, which the game changes/) do
      screen :tiled
      names = %w[ONE TWO]
      draw_text names[0], 0, 0, :white
      game_loop { names[1] = "SIX" }
    end
    refused("names.join, names written", /`draw_text` given words that read `names`, which the game changes/) do
      screen :tiled
      names = %w[ONE TWO]
      draw_text names.join(" "), 0, 0, :white
      game_loop { names[1] = "SIX" }
    end
    refused("names[1], written by a lambda", /`draw_text` given words that read `names`, which the game changes/) do
      screen :tiled
      names = %w[ONE TWO]
      change = ->(list) { list[1] = "SIX" }
      draw_text names[1] + "!", 0, 0, :white
      game_loop { change.call(names) }
    end
    refused("a Hash a lambda writes", /`draw_text` given words that read `names`, which the game changes/) do
      screen :tiled
      names = { a: "ONE" }
      change = ->(table) { table[:a] = "TWO" }
      draw_text names[:a], 0, 0, :white
      game_loop { change.call(names) }
    end
  end

  def test_words_a_name_or_a_field_the_game_sets_again_holds_are_refused
    refused("label set again in the loop", /`draw_text` given words that read `label`, which the game changes/) do
      screen :tiled
      label = "ONE"
      draw_text label, 0, 0, :white
      game_loop { label = "TWO" }
    end
    refused("@label set again in the loop", /`draw_text` given words that read `@label`, which the game changes/) do
      screen :tiled
      @label = "ONE"
      draw_text @label, 0, 0, :white
      game_loop { @label = "TWO" }
    end
    refused("a field the game writes", /`draw_text` given words that read `row.title`, which the game changes/) do
      screen :tiled
      row = WordsRow.new("ONE")
      draw_text row.title, 0, 0, :white
      game_loop { row.title = "TWO" }
    end
    refused("a field the game writes through a list", /`draw_text` given words that read `row.title`, which the game changes/) do
      screen :tiled
      row = WordsRow.new("ONE")
      rows = [row]
      draw_text row.title, 0, 0, :white
      game_loop { rows[0].title = "TWO" }
    end
  end

  def test_words_repeated_a_changed_number_of_times_in_the_call_are_refused
    refused("\"P\" * (lives + 1)", /`draw_text` given words that read `lives`, which the game changes/) do
      screen :tiled
      lives = 3
      draw_text "P" * (lives + 1), 0, 0, :white
      game_loop { lives -= 1 }
    end
    refused("Array.new with score", /`draw_text` given words that read `score`, which the game changes/) do
      screen :tiled
      score = 0
      draw_text Array.new(3) { score.to_s }.join, 0, 0, :white
      game_loop { score += 1 }
    end
    refused("map with a changed number", /`draw_text` given words that read `score`, which the game changes/) do
      screen :tiled
      score = 0
      draw_text [1, 2].map { |i| "#{i}:#{score}" }.join, 0, 0, :white
      game_loop { score += 1 }
    end
    refused("a number in a block of setup", /`draw_text` given words that read `score`, which the game changes/) do
      screen :tiled
      score = 0
      2.times { |i| draw_text "#{i} #{score}", 0, i * 8, :white }
      game_loop { score += 1 }
    end
  end

  def test_words_a_struct_s_field_setup_fills_from_a_changed_number_show_as_ruby_holds_them
    agrees("a field setup fills from score", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 0
      row = WordsRow.new("S #{score}")
      draw_text row.title, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
  end

  def test_words_added_to_a_changed_number_of_times_before_the_call_show_as_ruby_holds_them
    agrees("score.to_s.length.times", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 100
      w = +"A"
      score.to_s.length.times { w << "B" }
      draw_text w, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
    agrees("each over a list holding score", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 3
      w = +"A"
      [score].each { |k| k.times { w << "B" } }
      draw_text w, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
    agrees("score.times { w += \"B\" }", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 3
      w = "A"
      score.times { w += "B" }
      draw_text w, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
    agrees("score.times { w << \"B\" }", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 3
      w = +"A"
      score.times { w << "B" }
      draw_text w, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
    agrees("a loop inside a fixed loop", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 3
      w = +"A"
      2.times { score.times { w << "B" } }
      draw_text w, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
    agrees("0.upto(score)", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 3
      w = +"A"
      0.upto(score) { w << "B" }
      draw_text w, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
    agrees("each over a range up to score", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 3
      w = +"A"
      (1..score).each { w << "B" }
      draw_text w, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
    agrees("a for up to score", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 3
      w = +"A"
      for _ in 1..score do w << "B" end
      draw_text w, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
    agrees("a while on score", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 3
      w = +"A"
      i = 0
      while i < score
        w << "B"
        i += 1
      end
      draw_text w, 0, 0, :white
      game_loop do
        n += 1
        score += 1
      end
    end
    agrees("score.times, score rolled", reads: %i[n], passes: 2) do
      screen :tiled
      n = 0
      score = 3
      w = +"A"
      score.times { w << "B" }
      draw_text w, 0, 0, :white
      game_loop do
        n += 1
        roll :score, 1..4
      end
    end
  end

  # The EQUALITY_QUESTIONS cases on a Ruby Array of two Structs, one with a field game code changes:
  # Ruby compares Structs by their fields.
  private def struct_equality_question(name)
    case name
    when "[p, q].index(q)"
      proc do
        p = AnswerPoint.new(1, 0, 0)
        q = AnswerPoint.new(2, 0, 0)
        n = 0
        game_loop do
          p.x += 1
          n = [p, q].index(q)
        end
      end
    when "[p, q].uniq"
      proc do
        p = AnswerPoint.new(1, 0, 0)
        q = AnswerPoint.new(2, 0, 0)
        n = 0
        game_loop do
          p.x += 1
          n = [p, q].uniq.size
        end
      end
    when "[p, q] - [q]"
      proc do
        p = AnswerPoint.new(1, 0, 0)
        q = AnswerPoint.new(2, 0, 0)
        n = 0
        game_loop do
          p.x += 1
          n = ([p, q] - [q]).size
        end
      end
    end
  end

  def test_a_local_given_a_number_that_may_be_nil_and_false
    agrees("x is nil, a number and false", reads: %i[truths nils falses nots sum other], passes: 13, on: COMPILER) do
      passes = truths = nils = falses = nots = sum = other = 0
      held = 3
      game_loop do
        passes += 1
        held = passes % 4 == 1 ? nil : passes
        x = held
        x = false if passes % 3 == 0
        truths += 1 if x
        nils += 1 if x.nil?
        falses += 1 if x == false
        nots += 1 if !x
        sum += x || 5
        y = false
        y = held if passes % 3 == 0
        other = (y || 5) + (y.nil? ? 100 : 0) + (y == false ? 200 : 0) + (y ? 400 : 0)
      end
    end
  end

  def test_an_answer_that_is_a_number_nil_or_false
    agrees("a number or nil, then false", reads: %i[a b passed], passes: 13, on: COMPILER) do
      asker = AnswerNilNumberFalse.new
      a = b = passed = 0
      game_loop do
        asker.pass
        a = asker.ask(asker.number_first)
        b = asker.ask(asker.and_answer)
        passed += 1 if asker.and_answer
      end
    end
  end

  def test_an_answer_that_is_false_then_a_number_nil_or_false
    agrees("false, then a number or nil", reads: %i[a b], passes: 13, on: COMPILER) do
      asker = AnswerNilNumberFalse.new
      a = b = 0
      game_loop do
        asker.pass
        a = asker.ask(asker.false_first)
        b = asker.ask(asker.early_answer)
      end
    end
  end

  def test_a_field_given_a_number_that_may_be_nil_and_false
    agrees("a field holds nil, a number and false", reads: %i[a b], passes: 13, on: COMPILER) do
      asker = AnswerNilNumberFalse.new
      a = b = 0
      game_loop do
        asker.pass
        asker.keep_number_first
        a = asker.ask(asker.field)
        asker.keep_false_first
        b = asker.ask(asker.field)
      end
    end
  end

  def test_an_argument_that_is_a_number_nil_or_false
    agrees("asked of open && held", reads: %i[a b], passes: 13, on: COMPILER) do
      asker = AnswerNilNumberFalse.new
      passes = a = b = 0
      held = 3
      game_loop do
        passes += 1
        held = passes % 4 == 1 ? nil : passes
        a = asker.ask(passes % 3 != 0 && held)
        b = asker.ask(passes % 3 == 0 ? false : held)
      end
    end
  end

  # A spark drawn as a sprite, in an Array a game takes the oldest of.
  ShiftedSpark = Struct.new(:x, :y) { drawn_as :shifted_spark }

  def self.spark_picture(game)
    game.instance_eval do
      screen :tiled
      image(:shifted_spark, "#" => :yellow) { Minitest::Test::SOLID_TILE }
    end
  end

  def test_shift_on_an_empty_array_of_drawn_things_changes_nothing
    agrees("shift on an empty drawn Array", reads: %i[left sum], passes: 9, on: COMPILER) do
      TestPlainRubyAnswers.spark_picture(self)
      sparks = Array.new(capacity: 2)
      sparks << ShiftedSpark.new(5, 5)
      passes = left = sum = 0
      game_loop do
        passes += 1
        sparks.shift
        sparks.shift if passes == 6
        left = sparks.size
        sparks << ShiftedSpark.new(passes, 5) if passes > 3
        sparks << ShiftedSpark.new(passes + 1, 5) if passes == 5
        sparks.each { |spark| sum = (sum * 10) + spark.x }
      end
    end
  end

  def test_the_answer_of_shift_on_an_array_of_drawn_things_tested
    agrees("the answer of shift on a drawn Array, tested", reads: %i[taken kept none left], passes: 8, on: COMPILER) do
      TestPlainRubyAnswers.spark_picture(self)
      sparks = Array.new(capacity: 3)
      passes = taken = kept = none = left = 0
      game_loop do
        passes += 1
        sparks << ShiftedSpark.new(0, 5) if passes.odd?
        taken += 1 if sparks.shift
        none += 1 if sparks.shift.nil?
        sparks << ShiftedSpark.new(3, 5) if passes == 5
        kept = !sparks.shift ? 1 : 2
        taken += 10 if passes > 2 && sparks.shift
        none += 10 unless sparks.shift
        left = sparks.size
      end
    end
  end

  def test_shift_on_an_empty_array_of_drawn_things_in_a_routine
    agrees("shift on an empty drawn Array in a routine", reads: %i[taken left], passes: 6, on: COMPILER) do
      TestPlainRubyAnswers.spark_picture(self)
      sparks = Array.new(capacity: 2)
      sparks << ShiftedSpark.new(5, 5)
      passes = taken = left = 0
      func(:take) do
        taken += 1 if sparks.shift
        sparks.shift
      end
      game_loop do
        passes += 1
        call :take
        left = sparks.size
        sparks << ShiftedSpark.new(9, 5) if passes == 3
      end
    end
  end

  # Words are read as the screen is drawn, after the pass, so what they read keeps its own room.
  def test_words_on_the_local_of_a_method_called_twice
    shows("words on the local of a method called twice") do
      screen :tiled
      n = 0
      mode = :list
      def mark(x, col)
        a = x + 1
        draw_text "A", col * 16, 0, :white if a == 4
      end
      scene(:list) do
        mark(n, 0)
        mark(n + 1, 1)
      end
      game_loop do
        n = 3
        call mode
      end
    end
  end

  # Words show what was so on their line, whatever the pass writes after it.
  def test_words_keep_the_test_their_line_saw
    shows("words whose test reads a local set again after them") do
      screen :tiled
      n = 0
      mode = :list
      scene(:list) do
        a = n + 1
        draw_text "A", 0, 0, :white if a == 4
        a = n * 5
      end
      game_loop do
        n = 3
        call mode
      end
    end
  end

  def test_words_in_an_else_keep_the_test_their_line_saw
    shows("words in an else whose test reads a local set again after them") do
      screen :tiled
      n = 0
      mode = :list
      scene(:list) do
        a = n
        if a == 3
          draw_text "A", 0, 0, :white
        else
          draw_text "B", 16, 0, :white
        end
        a = 3
      end
      game_loop do
        n = 1
        call mode
      end
    end
  end

  def test_a_number_keeps_what_its_line_saw
    shows("a number whose local is set again after it") do
      screen :tiled
      n = 0
      mode = :list
      scene(:list) do
        a = n + 1
        draw_number a, 64, 0, :white
        a = 5
      end
      game_loop do
        n = 3
        call mode
      end
    end
  end

  def test_a_number_in_a_string_keeps_what_its_line_saw
    shows("a number inside a String whose local is set again after it") do
      screen :tiled
      n = 0
      mode = :list
      scene(:list) do
        a = n + 1
        draw_text "#{a}", 0, 0, :white, digits: 1
        a = 5
      end
      game_loop do
        n = 3
        call mode
      end
    end
  end

  def test_words_keep_what_their_line_saw_where_a_routine_called_after_changes_it
    shows("a number and words before a call that changes what they read") do
      screen :tiled
      n = 0
      mode = :list
      func(:bump) { n += 10 }
      scene(:list) do
        draw_number n, 64, 0, :white
        draw_text "A", 0, 0, :white if n == 3
        call :bump
      end
      game_loop do
        n = 3
        call mode
      end
    end
  end

  def test_words_go_when_a_later_pass_does_not_draw_them
    shows("words a later pass does not draw", passes: 6) do
      screen :tiled
      n = 0
      mode = :list
      scene(:list) do
        a = n + 1
        draw_text "A", 0, 0, :white if a == 4
        draw_text "B", 16, 0, :white
        a = 0
      end
      game_loop do
        n += 1 if n < 4
        call mode
      end
    end
  end

  # A number named by a Symbol is read on its line, as one given by its value is. Plain Ruby
  # draws the name itself, so the number the line reads is given.
  def test_a_number_named_by_a_symbol_shows_what_its_line_read
    shows("a number named by a Symbol in a scene", drawn: [[:number, 0, 64, 0]]) do
      screen :tiled
      score = var :score, 0
      mode = :list
      scene(:list) do
        draw_number :score, 64, 0, :white
        score = 7
      end
      game_loop do
        score = 0
        call mode
      end
    end
  end

  # A line above the game loop runs in no pass, and its words follow the game (text.md).
  def test_words_keep_what_their_line_saw_where_a_later_round_changes_it
    shows("words in a round of a loop that a later round changes what they read") do
      screen :tiled
      n = 0
      mode = :list
      scene(:list) do
        a = n
        3.times do
          a += 1
          draw_text "A", 0, 0, :white if a == 4
        end
      end
      game_loop do
        n = 3
        call mode
      end
    end
  end

  def test_words_of_a_method_go_when_a_later_pass_does_not_call_it
    shows("words of a method that a later pass does not call", passes: 6) do
      screen :tiled
      n = 0
      mode = :list
      def say(x)
        a = x
        draw_text "A", 0, 0, :white if a > 0
        a = 0
        t = 0
        45.times { |i| t = t + x + i }
        t
      end
      sum = 0
      scene(:list) do
        sum = say(n) if n < 3
        sum += say(n + 1) if n < 2
        draw_text "B", 16, 0, :white
      end
      game_loop do
        n += 1 if n < 4
        call mode
      end
    end
  end

  def test_words_in_the_game_loop_show_what_their_line_saw
    shows("words straight in the game loop, whose test and number a later line changes", passes: 4) do
      screen :tiled
      n = 0
      flag = 0
      game_loop do
        n += 1 if n < 3
        flag = n % 2
        draw_text "A", 0, 0, :white if flag == 1
        draw_number n, 16, 0, :white
        flag = 0
        n += 0
      end
    end
  end

  def test_words_declared_above_the_loop_follow_the_game
    shows("a number declared above the game loop", drawn: [[:number, 7, 64, 0]]) do
      screen :tiled
      n = 3
      draw_number n, 64, 0, :white
      game_loop { n = 7 }
    end
  end

  def test_a_number_on_the_local_of_a_walks_round
    shows("a number drawn from the local of a walk's round") do
      screen :tiled
      n = 0
      sink = 0
      mode = :list
      scene(:list) do
        2.times do |i|
          a = n + i
          draw_number a, i * 48, 0, :white
        end
        t = n * 11
        sink = t + 1
      end
      game_loop do
        n = 3
        call mode
      end
    end
  end

  # A long method is one routine for the calls that build the same lines. A `func` is walked
  # after the loop, so a routine of the loop's that it shared would write a local the loop holds
  # across the `call`.
  def test_a_long_method_a_func_calls_leaves_the_callers_local_alone
    agrees("a long method called in the loop and in a func", reads: %i[a c k], passes: 3) do
      @sum = 0
      @step = 0

      def work
        t = @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        @sum += t
        0
      end

      func :again do
        work
      end

      def keep(x)
        y = x + 5
        call :again
        y
      end
      a = c = k = 0
      game_loop do
        k += 1
        @step = k
        work
        c = keep(k)
        a = @sum
      end
    end
  end

  # A method that calls itself is walked into a routine of its own, and each call keeps its own
  # arguments and locals, as Ruby's does.
  def test_self_call_a_method_that_calls_itself_twice_and_adds_the_answers
    agrees("a tree counted by two inner calls", reads: %i[a b k], passes: 3) do
      def count(n)
        return 1 if n > 7

        1 + count(n * 2) + count((n * 2) + 1)
      end
      a = b = k = 0
      game_loop do
        k += 1
        a = count(k)
        b = count(k) + (100 * count(k + 1))
      end
    end
  end

  def test_self_call_a_local_and_an_argument_are_kept_across_the_inner_call
    agrees("a local read and an argument changed after the inner call", reads: %i[a b k], passes: 3) do
      def weigh(n)
        return 0 if n <= 0

        tens = n * 10
        weigh(n - 1) + tens
      end

      def step_down(n)
        return 0 if n <= 0

        n -= 1
        inner = step_down(n)
        (inner * 3) + n
      end
      a = b = k = 0
      game_loop do
        k += 2
        a = weigh(k)
        b = step_down(k)
      end
    end
  end

  def test_self_call_a_loop_around_the_inner_call_keeps_its_own_count
    agrees("each, times and while around the inner call", reads: %i[a b c k], passes: 3) do
      def walk_each(n)
        return 1 if n <= 0

        total = 0
        (1..3).each { |i| total = (total * 2) + walk_each(n - 1) + i }
        total
      end

      def walk_times(n)
        return 1 if n <= 0

        total = 0
        3.times { |i| total += walk_times(n - i - 1) * (i + 1) }
        total
      end

      def walk_while(n)
        return 1 if n <= 0

        total = 0
        i = 0
        while i < 3
          total += walk_while(n - 1) + i
          i += 1
        end
        total
      end
      a = b = c = k = 0
      game_loop do
        k += 1
        a = walk_each(k)
        b = walk_times(k)
        c = walk_while(k)
      end
    end
  end

  def test_self_call_two_methods_that_call_each_other
    agrees("ping and pong", reads: %i[a b k], passes: 4) do
      def ping(n) = n <= 0 ? 0 : 1 + pong(n - 1)
      def pong(n) = n <= 0 ? 0 : 10 + ping(n - 1)
      a = b = k = 0
      game_loop do
        k += 1
        a = ping(k)
        b = pong(k * 2)
      end
    end
  end

  def test_self_call_return_from_inside_a_loop_of_a_method_that_calls_itself
    agrees("return out of a loop", reads: %i[a k], passes: 5) do
      def first_over(n, most)
        return -1 if n > 40

        (1..4).each do |i|
          return n + i if n + i > most
        end
        first_over((n * 2) + 1, most)
      end
      a = k = 0
      game_loop do
        k += 5
        a = first_over(1, k)
      end
    end
  end

  def test_self_call_fractions_through_a_method_that_calls_itself
    agrees("halving a fraction", reads: %i[a b k], passes: 3) do
      def halved(x, n)
        return x if n <= 0

        y = x * 0.5
        halved(y, n - 1) + y
      end
      a = b = 0.0
      k = 0
      game_loop do
        k += 1
        a = halved(8.0, k)
        b = halved(3.5, k + 1)
      end
    end
  end

  def test_self_call_true_false_and_nil_from_a_method_that_calls_itself
    agrees("answers that are true, false or nil", reads: %i[a b c k], passes: 4) do
      def even_down?(n)
        return true if n == 0
        return false if n == 1

        even_down?(n - 2)
      end

      def found(n)
        return nil if n <= 0
        return n if n % 7 == 0

        found(n - 1)
      end
      a = b = c = k = 0
      game_loop do
        k += 3
        a = even_down?(k) ? 1 : 2
        b = found(k) || -1
        c = found(k % 5).nil? ? 5 : 6
      end
    end
  end

  def test_self_call_a_name_handed_to_a_method_that_calls_itself
    agrees("two sides taking turns", reads: %i[a b k], passes: 4) do
      def score(side, depth)
        return side == :red ? 1 : 2 if depth <= 0

        other = side == :red ? :black : :red
        (score(other, depth - 1) * 10) + score(side, depth - 2)
      end
      a = b = k = 0
      game_loop do
        k += 1
        a = score(:red, k)
        b = score(:black, k)
      end
    end
  end

  def test_self_call_a_fill_that_spreads_over_an_array
    agrees("a flood fill", reads: %i[cells filled k], passes: 3) do
      def spread(cells, at)
        return 0 if at < 0 || at >= 16
        return 0 unless cells[at] == 0

        cells[at] = 2
        count = 1
        count += spread(cells, at - 1) if at % 4 > 0
        count += spread(cells, at + 1) if at % 4 < 3
        count += spread(cells, at - 4)
        count + spread(cells, at + 4)
      end
      cells = [0, 0, 1, 0, 0, 1, 1, 0, 0, 0, 0, 0, 1, 1, 0, 1]
      filled = k = 0
      game_loop do
        k += 1
        cells.each_with_index { |cell, at| cells[at] = 0 if cell == 2 }
        filled = spread(cells, k)
      end
    end
  end

  def test_self_call_a_method_called_for_what_it_does
    agrees("a walk whose answer nothing reads", reads: %i[total k], passes: 3) do
      def walk(n)
        @seen = 0
        return if n <= 0

        total_of(n)
        walk(n - 1)
        walk(n - 2)
      end

      def total_of(n)
        @total += n
      end
      @total = 0
      total = k = 0
      game_loop do
        k += 1
        walk(k)
        total = @total
      end
    end
  end

  # A method of a part, of a scene, and of each Struct of an Array calls itself: which object each
  # call is on is its own too.
  def test_self_call_a_part_s_method
    agrees("a part counts down through itself", reads: %i[m n k], passes: 3) do
      first = AnswerStepper.new(2)
      second = AnswerStepper.new(5)
      m = n = k = 0
      game_loop do
        k += 1
        m = first.climb(k)
        n = second.climb(k + 1)
      end
    end
  end

  def test_self_call_a_method_of_each_struct_of_an_array
    agrees("each mover walks down", reads: %i[total k], passes: 3) do
      movers = [AnswerWalker.new(1), AnswerWalker.new(4), AnswerWalker.new(9)]
      total = k = 0
      game_loop do
        k += 1
        total = 0
        movers.each { |mover| total += mover.weight(k) }
      end
    end
  end

  def test_self_call_a_part_handed_to_a_call_of_itself
    agrees("a chain of parts walked", reads: %i[m k], passes: 4) do
      last = AnswerLink.new(3, nil)
      middle = AnswerLink.new(2, last)
      first = AnswerLink.new(1, middle)
      m = k = 0
      game_loop do
        k += 1
        last.value += k
        m = first.sum(first)
      end
    end
  end

  # In Ruby each call has an Array of its own. The build keeps one, so it refuses a method that
  # still reads its Array after an inner call.
  def test_self_call_an_array_made_by_each_call
    refused("moves collected at each depth", /`best` calls itself, and makes an Array that it still reads/) do
      def best(n)
        return n if n <= 0

        tries = []
        tries << n
        tries << (n * 3)
        deeper = best(n - 1)
        tries[0] + tries[1] + deeper
      end
      a = k = 0
      game_loop do
        k += 1
        a = best(k)
      end
    end
  end

  # A long method is one routine for the calls that build the same lines. The method that calls
  # itself is walked once, so a routine it shared with lines outside would write a local of a
  # caller the walk had not met.
  def test_self_call_a_long_method_it_calls_leaves_the_callers_local_alone
    agrees("a long method called outside and inside a method that calls itself", reads: %i[a c k], passes: 3) do
      @sum = 0
      @step = 0

      def work
        t = @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        t += @step
        @sum += t
        0
      end

      def walk(n)
        return 0 if n <= 0

        work + walk(n - 1) + 1
      end

      def keep(x)
        y = x + 5
        walk(2)
        y
      end
      a = b = c = k = 0
      game_loop do
        k += 1
        @step = k
        work
        b = walk(k)
        c = keep(k)
        a = @sum + b
      end
    end
  end

  # What says that a local is nil is one of a call's own numbers, as the local is.
  def test_self_call_a_local_that_is_an_object_or_nil
    agrees("an object or nil", reads: %i[a b c k], passes: 6) do
      def seen(n)
        return 1 if n <= 0

        p = nil
        p = AnswerPlain.new(n, 1) if n.odd?
        d = seen(n - 1)
        d + (p ? p.x : 50)
      end

      def safe(n)
        return 1 if n <= 0

        p = nil
        p = AnswerPlain.new(n, 1) if n.odd?
        d = safe(n - 1)
        d + (p&.x || 50)
      end

      def asked(n)
        return 1 if n <= 0

        p = n.odd? ? AnswerPlain.new(n, 1) : nil
        d = asked(n - 1)
        d + (p.nil? ? 50 : p.x)
      end
      a = b = c = k = 0
      game_loop do
        k += 1
        a = seen(k)
        b = safe(k)
        c = asked(k)
      end
    end
  end

  def test_self_call_a_local_record_or_nil_and_a_field_that_can_be_nil
    agrees("a Data or nil, and a field or nil", reads: %i[a b k], passes: 6) do
      def held(n)
        return 1 if n <= 0

        p = nil
        p = AnswerFixedPoint.new(n, 1) if n.odd?
        d = held(n - 1)
        d + (p ? p.x : 50)
      end

      def field(n)
        return 1 if n <= 0

        p = AnswerPlain.new(n, nil)
        p.y = n * 3 if n.odd?
        d = field(n - 1)
        d + (p.y || 50) + p.x
      end
      a = b = k = 0
      game_loop do
        k += 1
        a = held(k)
        b = field(k)
      end
    end
  end

  def test_self_call_a_local_object_or_nil_set_in_a_loop
    agrees("an object or nil set in a loop", reads: %i[a k], passes: 6) do
      def last_odd(n)
        return 1 if n <= 0

        p = nil
        n.times { |i| p = AnswerPlain.new(i, n) if i.odd? }
        d = last_odd(n - 1)
        d + (p ? p.x + p.y : 50)
      end
      a = k = 0
      game_loop do
        k += 1
        a = last_odd(k)
      end
    end
  end

  def test_self_call_an_object_or_nil_handed_to_a_call_of_itself
    agrees("an object or nil as an argument", reads: %i[a k], passes: 6) do
      def carry(p, n)
        return 0 if n <= 0

        q = n.odd? ? AnswerPlain.new(n, 2) : nil
        d = carry(q, n - 1)
        d + (p ? p.x : 7) + (q ? q.y : 3)
      end
      a = k = 0
      game_loop do
        k += 1
        a = carry(nil, k)
      end
    end
  end

  def test_self_call_a_local_number_name_or_true_that_is_nil_at_some_depths
    agrees("a number, a name, a flag or nil", reads: %i[a b c d k], passes: 6) do
      def number(n)
        return 1 if n <= 0

        v = nil
        v = n * 2 if n.odd?
        d = number(n - 1)
        d + (v || 50)
      end

      def name(n)
        return 1 if n <= 0

        v = nil
        v = :red if n.odd?
        d = name(n - 1)
        d + (v == :red ? 2 : v ? 3 : 50)
      end

      def flag(n)
        return 1 if n <= 0

        v = nil
        v = n > 2 if n.odd?
        d = flag(n - 1)
        d + (v.nil? ? 50 : v ? 2 : 3)
      end

      def mixed(n)
        return 1 if n <= 0

        v = n.odd? ? true : n
        d = mixed(n - 1)
        d + (v == true ? 100 : v)
      end
      a = b = c = d = k = 0
      game_loop do
        k += 1
        a = number(k)
        b = name(k)
        c = flag(k)
        d = mixed(k)
      end
    end
  end

  def test_self_call_a_nil_local_of_a_method_that_calls_itself_through_another
    agrees("an object or nil kept across a call through another", reads: %i[a k], passes: 6) do
      def even_turn(n)
        return 1 if n <= 0

        p = nil
        p = AnswerPlain.new(n, 1) if n > 2
        d = odd_turn(n - 1)
        d + (p ? p.x : 50)
      end

      def odd_turn(n)
        return 2 if n <= 0

        q = n.odd? ? n : nil
        d = even_turn(n - 1)
        d + (q || 9)
      end
      a = k = 0
      game_loop do
        k += 1
        a = even_turn(k)
      end
    end
  end

  def test_a_method_outside_every_class_given_an_object_or_number_that_may_be_nil
    agrees("what may be nil handed to a method outside every class", reads: %i[a k], passes: 4) do
      def shown(p, v)
        (p ? p.x : 7) + (v || 30)
      end
      a = k = 0
      game_loop do
        k += 1
        q = k.odd? ? AnswerPlain.new(k, 2) : nil
        v = nil
        v = k if k > 2
        a = shown(q, v)
      end
    end
  end

  # Each argument is a variable of its own kind, though all are made on the one line that calls.
  def test_self_call_one_argument_a_whole_number_and_another_a_fraction
    agrees("a count beside a number halved on the way down", reads: %i[a k], passes: 5) do
      def settle(n, v)
        return v if n <= 0

        settle(n - 1, n.even? ? v * 0.5 : v + 1)
      end
      a = k = 0
      game_loop do
        k += 1
        a = settle(k, k).to_i
      end
    end
  end

  # The loop is written out as one that only a `break` ends, and its test comes after the line
  # that puts its index back.
  def test_self_call_inside_a_loop_with_a_test_at_its_head
    agrees("`until` and `while` around the inner call", reads: %i[a b k], passes: 4) do
      def down(n)
        total = 0
        until n <= 0
          total += down(n - 2) + 1
          n -= 1
        end
        total
      end

      def up(n)
        total = 0
        at = 0
        while at < n
          total += up(at - 1) + 1
          at += 1
        end
        total
      end
      a = b = k = 0
      game_loop do
        k += 1
        a = down(k)
        b = up(k)
      end
    end
  end

  # An Array written where it is read, and done with there, is no Array a call keeps.
  def test_self_call_an_array_written_out_and_read_at_once
    agrees("sort, include?, min_by and an index", reads: %i[a b c d k], passes: 4) do
      def middle(n)
        return 0 if n <= 0

        inner = middle(n - 1)
        [inner, n, 3].sort[1]
      end

      def found(n)
        return 0 if n <= 0

        inner = found(n - 1)
        inner + ([1, 3, n].include?(3) ? 1 : 0)
      end

      def nearest(n)
        return 0 if n <= 0

        inner = nearest(n - 1)
        inner + [n, 4, 2].min_by { |each| (each - n).abs }
      end

      def picked(n)
        return 0 if n <= 0

        inner = picked(n - 1)
        inner + [n, inner][n % 2]
      end
      a = b = c = d = k = 0
      game_loop do
        k += 1
        a = middle(k)
        b = found(k)
        c = nearest(k)
        d = picked(k)
      end
    end
  end

  # A helper's local is one variable for every line that walks it in one routine, unless a call
  # of the routine comes between: then each needs its own.
  def test_self_call_a_helper_whose_local_is_held_across_a_call_of_the_method
    agrees("a helper called twice, its local read after the inner call", reads: %i[a b k], passes: 4) do
      def deeper(n)
        kept = n * 7
        below = climb(n - 1)
        kept + below
      end

      def scaled(n)
        twice = n * 2
        twice + 1
      end

      def climb(n)
        return 0 if n <= 0

        first = scaled(n)
        second = deeper(n)
        third = scaled(second)
        (first + third) % 1000
      end
      a = b = k = 0
      game_loop do
        k += 1
        a = climb(k)
        b = climb(k + 2) + scaled(k)
      end
    end
  end

  # A number a line gives a local between two `repeat`s the console runs is stored ahead of the
  # one that writes it.
  def test_a_number_set_before_a_repeat_that_writes_the_local_reaches_it
    agrees("x set to 5 between a repeat that reads it and one that adds to it", reads: %i[x y out]) do
      x = 1
      y = 0
      repeat(1) { y = x }
      x = 5
      repeat(1) { x += 3 }
      out = x
      game_loop {}
    end
  end

  # A name read from a table or an Array and handed straight to a verb. The verb is built for the
  # names that can be there, so each case holds one that could be missed: a fallback, a write
  # below the line, a second place the variable is set, nil.
  def test_a_name_read_from_a_table_and_handed_to_a_verb
    agrees("a font read from an Array and from a Hash of setup", reads: %i[a b c], passes: 4) do
      faces = %i[default tiny]
      by_turn = { 0 => :tiny, 1 => :default }.freeze
      n = a = b = c = 0
      game_loop do
        n += 1
        a = text_width("1234", font: faces[n % 2])
        b = text_width("1234", font: by_turn[n % 2])
        c = text_width("1234", font: by_turn.fetch((n + 1) % 2))
      end
    end
    agrees("a fallback of fetch that no item of the Hash is", reads: %i[a], passes: 4) do
      by_turn = { 0 => :default }.freeze
      n = a = 0
      game_loop do
        n += 1
        a = text_width("1234", font: by_turn.fetch(n % 2, :tiny))
      end
    end
    refused("a block given to fetch, whose answer the Hash does not hold", "block given to `fetch`") do
      by_turn = { 0 => :default }.freeze
      n = a = 0
      game_loop do
        n += 1
        a = text_width("1234", font: by_turn.fetch(n % 2) { :tiny })
      end
    end
  end

  def test_a_name_that_a_line_below_the_read_writes
    agrees("an Array the game changes below the read", reads: %i[a], passes: 6) do
      faces = %i[default default]
      n = a = 0
      game_loop do
        n += 1
        a = text_width("1234", font: faces[n % 2])
        faces[1] = :tiny if n > 2
      end
    end
    agrees("a field of a thing in an Array, written below the read", reads: %i[a], passes: 6) do
      signs = [AnswerSign.new(:default), AnswerSign.new(:default)]
      n = a = 0
      game_loop do
        n += 1
        a = text_width("1234", font: signs[n % 2].font)
        signs[1].font = :tiny if n > 2
      end
    end
    agrees("a Hash the game changes below the read", reads: %i[a], passes: 6) do
      by_turn = { 0 => :default, 1 => :default }
      n = a = 0
      game_loop do
        n += 1
        a = text_width("1234", font: by_turn[n % 2])
        by_turn[1] = :tiny if n > 2
      end
    end
    agrees("an Array that holds no name the verb takes where the read is built", reads: %i[a], passes: 6) do
      faces = %i[none none]
      n = a = 0
      game_loop do
        n += 1
        a = text_width("1234", font: faces[n % 2]) if n > 2
        faces[0] = :tiny if n == 2
        faces[1] = :default if n == 2
      end
    end
  end

  def test_a_hash_of_setup_given_a_key_while_the_game_plays
    agrees("each read of a Hash given a key the game did not write in setup", reads: %i[a b c d], passes: 6) do
      t = { 0 => 1 }
      n = a = b = c = d = 0
      game_loop do
        n += 1
        a += t.key?(n % 2) ? 1 : 10
        b += t[n % 2] || 100
        c += t.fetch(n % 2, 100) + t.size + (t.empty? ? 1000 : 0)
        t.each { |k, v| d += k + v }
        t[1] = 9 if n == 2
      end
    end
    agrees("a key asked of a Hash that loses it while the game plays", reads: %i[a b], passes: 6) do
      t = { 0 => 1, 1 => 2 }
      n = a = b = 0
      game_loop do
        n += 1
        a += t.include?(n % 3) ? 1 : 10
        b += t.has_key?(n % 2) ? 1 : 10
        t.delete(1) if n == 2
      end
    end
    agrees("a key that may be nil asked of a Hash given a key", reads: %i[a], passes: 6) do
      t = { 0 => 1 }
      keys = [0, 1, nil].freeze
      n = a = 0
      game_loop do
        n += 1
        a += t.member?(keys[n % 3]) ? 1 : 10
        t[1] = 9 if n == 2
      end
    end
  end

  # Each pick of one line takes its name from a line below, which is not read yet where the line is.
  def test_two_names_picked_on_one_line_that_lines_below_write
    agrees("two picks written below", reads: %i[shown], passes: 6) do
      inks = %i[none none]
      fonts = %i[none none]
      t = shown = 0
      game_loop do
        t += 1
        if inks[t % 2] != :none && fonts[t % 2] != :none
          draw_text "12", 20, 20, inks[t % 2], font: fonts[t % 2]
          shown += 1
        end
        inks[1] = :red
        fonts[1] = :tiny
      end
    end
  end

  def test_a_name_the_verb_refuses_that_a_line_below_the_read_writes
    stops("a refused name written below a read that holds no name the verb takes where it is built", "nope", passes: 6) do
      faces = %i[none none]
      good = bad = :default
      n = a = 0
      game_loop do
        n += 1
        good = :tiny if n == 1
        bad = :nope if n == 1
        a = text_width("1234", font: faces[n % 2]) if faces[n % 2] != :none
        faces[0] = bad if n == 3
        faces[1] = good if n == 2
      end
    end
  end

  def test_a_name_read_from_a_table_that_is_also_set_elsewhere
    agrees("a local read from a table and set to another name below the read", reads: %i[a b], passes: 6) do
      faces = %i[default default]
      n = a = b = 0
      face = :default
      game_loop do
        n += 1
        a = text_width("1234", font: face)
        face = faces[n % 2]
        b = text_width("1234", font: face)
        face = :tiny if n > 2
      end
    end
    agrees("a method that gives a name from a table or another", reads: %i[a], passes: 6) do
      sign = AnswerSign.new(:tiny)
      faces = %i[default default]
      n = a = 0
      game_loop do
        n += 1
        a = text_width("1234", font: sign.pick(faces, n))
      end
    end
  end

  def test_nil_read_from_a_table_of_names
    agrees("a key the Hash lacks, tested before the verb", reads: %i[a], passes: 4) do
      by_turn = { 0 => :tiny }.freeze
      n = a = 0
      game_loop do
        n += 1
        face = by_turn[n % 2]
        a = face ? text_width("1234", font: face) : 7
      end
    end
    stops("a key the Hash lacks, handed to the verb", "nil", passes: 4) do
      by_turn = { 0 => :tiny }.freeze
      n = a = 0
      game_loop do
        n += 1
        a = text_width("1234", font: by_turn[n % 2])
      end
    end
  end

  # Nothing in the game writes the sprite's x but its own line, which gives it another number each
  # pass.
  def test_a_sprite_that_is_never_moved_starts_at_the_place_worked_out_each_pass
    agrees("sprite made at a worked-out place, never moved", reads: %i[x], passes: 4) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      x = i = 0
      places = [10, 20, 30]
      scene :only do
        i = (i + 1) % 3
        b = sprite :dot, at: [places[i] + (places[i] / 2), 30]
        x = b.x
      end
      mode = 0
      game_loop do
        case mode
        when 0 then call :only
        end
      end
    end
  end

  # A `sprite` line of the game loop runs each pass, so it is a new sprite at its `at:` each time.
  def test_a_sprite_line_in_the_game_loop_starts_the_sprite_again_each_pass
    agrees("sprite made and moved in the game loop", reads: %i[x], passes: 4) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      x = 0
      game_loop do
        b = sprite :dot, at: [40, 30]
        b.x += 2
        x = b.x
      end
    end
  end

  def test_a_sprite_line_in_the_game_loop_starts_at_the_place_worked_out_each_pass
    agrees("sprite made at a worked-out place in the game loop", reads: %i[x], passes: 4) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      x = i = 0
      game_loop do
        i += 1
        b = sprite :dot, at: [i, 30]
        x = b.x
      end
    end
  end

  def test_a_sprite_line_in_a_test_of_the_game_loop_starts_the_sprite_only_where_it_runs
    agrees("sprite made on one pass of the game loop, moved on the next", reads: %i[x], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      x = i = 0
      b = nil
      game_loop do
        i += 1
        if i == 2 || i == 5
          b = sprite :dot, at: [i * 10, 30]
        end
        if b
          b.x += 1
          x = b.x
        end
      end
    end
  end

  # A scene that reads the sprite its own line makes below is walked once ahead, and the line's verb
  # does not run again in the walk that stays (RubyCompiler::Rehearsal). The line is a new sprite
  # each time it runs all the same.
  def test_a_sprite_a_scene_moves_above_its_own_line_is_made_again_each_pass
    agrees("sprite moved above the line that makes it", reads: %i[x], passes: 4) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      x = 0
      b = nil
      scene :only do
        b.x += 1 if b
        x = b.x if b
        b = sprite :dot, at: [40, 30]
      end
      mode = 0
      game_loop do
        case mode
        when 0 then call :only
        end
      end
    end
  end

  # The walk ahead and the walk that stays work the place out in variables of their own, and the
  # place read is the last sprite's, which the walk ahead does not know of.
  def test_a_sprite_line_that_places_it_beside_the_last_one_follows_it
    agrees("sprite made beside the one the line made before", reads: %i[x n], passes: 5) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      x = n = 0
      b = nil
      scene :only do
        n += 1
        x = b.x + n if b
        b = sprite :dot, at: [x, 30]
      end
      mode = 0
      game_loop do
        case mode
        when 0 then call :only
        end
      end
    end
  end

  # A number the line works its place out in is kept for the sprite, whatever comes after the line.
  def test_a_sprite_a_method_makes_each_pass_stands_where_its_line_works_out
    agrees("a sprite made by a method each pass", reads: %i[x], passes: 4) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = x = 0
      def made_at(across) = sprite(:dot, at: [across, 20])
      game_loop do
        pass += 1
        s = made_at(pass * 2)
        s.x += 1
        x = s.x
      end
    end
  end

  # Each `unless` reads its sprite above the line that makes it, one kept in a local and one in a
  # field. The bodies are walked in another order from one build to the next, and each sprite is
  # still the one its own line makes.
  def test_a_local_and_a_field_each_made_unless_set_hold_their_own_sprites
    agrees("a local and a field, each made once", reads: %i[a b], passes: 5) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      a = b = 0
      foe = nil
      @me = nil
      func :make do
        foe = sprite :dot, at: [30, 9] unless foe
        @me = sprite :dot, at: [60, 50] unless @me
        foe.x += 1
        @me.x += 2
        a = foe.x
        b = @me.x
      end
      game_loop { call :make }
    end
  end

  # One line of a method makes a sprite for each object it is called on.
  def test_a_field_a_method_makes_unless_set_holds_each_objects_own_sprite
    agrees("one line, a sprite for each object", reads: %i[a b], passes: 5) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      a = b = 0
      ship = AnswerShownShip.new(self)
      foe = AnswerShownShip.new(self)
      func :make do
        ship.show_at 30
        foe.show_at 60
        a = ship.across
        b = foe.across
      end
      game_loop { call :make }
    end
  end

  # The picture and the hiding are TestWalkedAheadLines', the turn and the size
  # TestSpriteTurnAndSizeMadeByAScene's.
  def test_a_sprite_made_again_below_the_lines_that_move_it_has_its_place_back
    agrees("place back at the line", reads: %i[x y seen], passes: 5) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      x = y = seen = pass = 0
      b = nil
      scene :only do
        pass += 1
        if b
          b.x += 3
          b.y += 4
          x = b.x
          y = b.y
        end
        if pass.odd?
          b = sprite :dot, at: [40, 30]
          seen += b.x + b.y
        end
      end
      mode = 0
      game_loop do
        case mode
        when 0 then call :only
        end
      end
    end
  end

  # A sprite's place is nil until the line that makes it has run, whichever body asks.
  def test_a_test_of_a_sprite_another_func_makes_is_nil_until_it_is_made
    agrees("sprite tested in another func", reads: %i[seen], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      me = nil
      func(:make) { me = sprite :dot, at: [3, 4] }
      func(:look) { seen += me ? 1 : 10 }
      game_loop do
        pass += 1
        call :look
        call :make if pass == 3
      end
    end
  end

  # A field two bodies each give a sprite holds the one the body that ran last gave it, and nil
  # before either ran.
  def test_a_field_two_funcs_each_give_a_sprite_holds_the_last_one_given
    agrees("field two funcs make", reads: %i[seen touched], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = touched = 0
      @me = nil
      wall = sprite :dot, at: [60, 50]
      func(:left) { @me = sprite :dot, at: [20, 30] }
      func(:right) { @me = sprite :dot, at: [57, 50] }
      func :look do
        if @me
          @me.x += 1
          seen += @me.x
          touched += 1 if @me.overlaps?(wall)
        else
          seen += 1000
        end
      end
      game_loop do
        pass += 1
        call :look
        call :right if pass == 3
        call :left if pass == 5
      end
    end
  end

  # The same field of a part, given sprites that setup made.
  def test_a_field_of_a_part_two_funcs_each_give_a_sprite_of_setup
    agrees("part's field two funcs give", reads: %i[seen], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      near = sprite :dot, at: [20, 30]
      far = sprite :dot, at: [60, 50]
      hand = Struct.new(:held).new(nil)
      func(:take_near) { hand.held = near }
      func(:take_far) { hand.held = far }
      func(:look) { seen += hand.held ? hand.held.x : 1 }
      game_loop do
        pass += 1
        call :look
        call :take_near if pass == 3
        call :take_far if pass == 5
      end
    end
  end

  # `overlaps?` handed a field that two bodies each give a sprite asks the one it holds.
  def test_overlaps_of_a_field_two_funcs_each_give_a_sprite
    agrees("overlaps? of a field two funcs give", reads: %i[seen turned], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = turned = 0
      hero = sprite :dot, at: [60, 50]
      near = sprite :dot, at: [62, 50]
      far = sprite :dot, at: [20, 30]
      @me = nil
      func(:take_near) { @me = near }
      func(:take_far) { @me = far }
      func :look do
        seen += hero.overlaps?(@me) ? 1 : 10
        turned += @me.overlaps?(hero) ? 1 : 10
      end
      game_loop do
        pass += 1
        call :take_near if pass == 1 || pass == 6
        call :take_far if pass == 4
        call :look
      end
    end
  end

  def test_overlaps_of_a_place_that_holds_nil_stops_the_game
    stops("overlaps? given nil", /`overlaps\?` is given nil, and it needs a sprite/, passes: 4) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      hero = sprite :dot, at: [60, 50]
      near = sprite :dot, at: [62, 50]
      far = sprite :dot, at: [20, 30]
      @me = nil
      func(:take_near) { @me = near }
      func(:take_far) { @me = far }
      func(:look) { seen += hero.overlaps?(@me) ? 1 : 10 }
      game_loop do
        pass += 1
        call :look
        call :take_near if pass == 2
        call :take_far if pass == 3
      end
    end
  end

  # One body makes the sprite and another sets the place back to nil: a field, a Struct's field and
  # a local, and a local given a sprite of setup's.
  def test_a_place_one_func_gives_a_sprite_and_another_sets_back_to_nil
    agrees("made by one func, nil by another", reads: %i[a b c d], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = b = c = d = 0
      item = sprite :dot, at: [60, 50]
      @me = nil
      hand = Struct.new(:held).new(nil)
      foe = kept = nil
      func(:make_me) { @me = sprite :dot, at: [20, 30] }
      func(:make_held) { hand.held = sprite :dot, at: [30, 30] }
      func(:make_foe) { foe = sprite :dot, at: [40, 30] }
      func(:keep) { kept = item }
      func :drop do
        @me = nil
        hand.held = nil
        foe = nil
        kept = nil
      end
      func :look do
        a += @me ? @me.x : 1
        b += hand.held ? hand.held.x : 1
        c += foe ? foe.x : 1
        d += kept ? kept.x : 1
      end
      game_loop do
        pass += 1
        call :look
        if pass == 3
          call :make_me
          call :make_held
          call :make_foe
        end
        call :keep if pass == 2 || pass == 7
        call :drop if pass == 5
      end
    end
  end

  # One line makes a sprite in each round of a loop, and the field holds the last one made until a
  # `func` sets it back to nil.
  def test_a_field_given_a_sprite_in_each_round_and_set_back_to_nil
    agrees("rounds make, a func sets nil", reads: %i[seen], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      @me = nil
      func(:make) { [10, 40].each { |v| @me = sprite :dot, at: [v, 50] } }
      func(:drop) { @me = nil }
      func(:look) { seen += @me ? @me.x : 1 }
      game_loop do
        pass += 1
        call :look
        call :make if pass == 3
        call :drop if pass == 6
      end
    end
  end

  # ...also where another `func` gave the field a sprite of its own first.
  def test_a_field_given_a_sprite_and_then_one_in_each_round
    agrees("one sprite, then rounds", reads: %i[seen], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      @me = nil
      func(:make) { @me = sprite :dot, at: [60, 50] }
      func(:look) { seen += @me ? @me.x : 100 }
      func(:make_more) { [10, 30].each { |x| @me = sprite :dot, at: [x, 50] } }
      game_loop do
        pass += 1
        call :make if pass == 3
        call :look
        call :make_more if pass == 5
      end
    end
  end

  # A place given a sprite on one side of a test holds nil where that side did not run: a local of
  # the pass, one of a method, a field, and a field that a method called on that side sets.
  def test_a_place_given_a_sprite_on_one_side_of_a_test_is_nil_on_the_other
    agrees("sprite given on one side", reads: %i[a b c d e], passes: 7) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = b = c = d = e = 0
      me = sprite :dot, at: [20, 30]
      @kept = @taken = nil
      def take(one) = @taken = one
      def nearest(one, pass)
        found = nil
        found = one if pass.even?
        found
      end
      game_loop do
        pass += 1
        near = nil
        near = me if pass > 3
        a += near ? near.x : 1000
        inner = nil
        if pass > 2
          inner = me if pass > 5
        end
        b += 1 if inner.nil?
        c += nearest(me, pass) ? 1 : 100
        d += @kept ? 1 : 100
        @kept = me if pass == 4
        e += @taken ? 1 : 100
        take(me) if pass == 5
      end
    end
  end

  # A place that takes a copy of a sprite whose line has not run takes nil: a field, a Struct's
  # field, a local of setup's and one of the pass, on one side of a test.
  def test_a_copy_of_a_sprite_not_made_yet_is_nil
    agrees("copy of a sprite not made", reads: %i[a b c d], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = b = c = d = 0
      @me = @copy = nil
      hand = Struct.new(:held).new(nil)
      foe = kept = nil
      func(:make_me) { @me = sprite :dot, at: [20, 30] }
      func(:make_foe) { foe = sprite :dot, at: [40, 30] }
      func :look do
        @copy = @me if pass > 3
        a += @copy ? 1 : 10
        hand.held = @me if pass > 2
        b += hand.held ? hand.held.x : 10
        kept = foe if pass > 3
        c += kept ? kept.x : 10
        near = nil
        near = foe if pass.even?
        d += near ? 1 : 10
      end
      game_loop do
        pass += 1
        call :look
        call :make_me if pass == 5
        call :make_foe if pass == 6
      end
    end
  end

  def test_overlaps_of_a_place_given_a_sprite_on_one_side_of_a_test
    agrees("overlaps? of a place given on one side", reads: %i[a b], passes: 5) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = b = 0
      hero = sprite :dot, at: [60, 50]
      near = sprite :dot, at: [62, 50]
      @held = nil
      game_loop do
        pass += 1
        @held = near if pass == 1
        a += hero.overlaps?(@held) ? 1 : 10
        close = nil
        close = near if pass > 2
        b += 1 if close && hero.overlaps?(close)
      end
    end
  end

  # A local and a field that one `func` gives a sprite setup made are nil until it has run, though
  # the sprite itself is there from the first frame.
  def test_a_place_one_func_gives_a_sprite_of_setup_is_nil_before
    agrees("sprite of setup given by a func", reads: %i[a b c d e], passes: 7) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = b = c = d = e = 0
      item = sprite :dot, at: [20, 30]
      held = nil
      @kept = @passed_on = nil
      def holding?(one) = one ? 1 : 100
      func(:pick_up) { held = item }
      func(:keep) { @kept = item }
      func(:pass_on) { @passed_on = @kept }
      func :look do
        a += held ? held.x : 1000
        b += 1 if @kept.nil?
        c += holding?(@kept)
        d += held&.x || 1000
        e += @passed_on ? 1 : 100
      end
      game_loop do
        pass += 1
        call :look
        call :pick_up if pass == 3
        call :keep if pass == 4
        call :pass_on if pass == 2 || pass == 6
      end
    end
  end

  # Where the other side of the test holds a line no build makes, the build answers that test, and
  # the game plays the rest.
  def test_a_place_given_a_sprite_of_setup_whose_other_side_cannot_be_built
    agrees("sprite of setup, other side refused", reads: %i[seen late], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = late = 0
      item = sprite :dot, at: [20, 30]
      held = other = nil
      func(:pick_up) { held = item }
      func(:make_other) { other = sprite :dot, at: [60, 50] }
      func :look do
        if held
          seen += held.x
        else
          seen += File.read("none").size
        end
        late += other ? 1 : 100
      end
      game_loop do
        pass += 1
        call :pick_up if pass == 1
        call :look
        call :make_other if pass == 4
      end
    end
  end

  # Two places that a `func` each gives a sprite of its own are equal while both are nil: a local, a
  # field and a Struct's field, asked in each way, and with one set back to nil.
  def test_two_places_given_a_sprite_each_are_equal_while_both_are_nil
    agrees("two places both nil", reads: %i[a b c d e f g], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = b = c = d = e = f = g = 0
      me = foe = nil
      @near = nil
      hand = Struct.new(:held).new(nil)
      func(:make_me) { me = sprite :dot, at: [60, 50] }
      func(:make_foe) { foe = sprite :dot, at: [90, 50] }
      func(:make_near) { @near = sprite :dot, at: [20, 30] }
      func(:make_held) { hand.held = sprite :dot, at: [30, 30] }
      func(:drop) { @near = nil }
      func :look do
        a += me == foe ? 1 : 100
        b += me != foe ? 1 : 100
        c += me.equal?(foe) ? 1 : 100
        case me
        when foe then d += 1
        else d += 100
        end
        e += @near == hand.held ? 1 : 100
        f += 1 if me && me == foe
        g += foe == me ? 1 : 100
      end
      game_loop do
        pass += 1
        call :look
        call :make_me if pass == 3
        call :make_foe if pass == 5
        call :make_near if pass == 2
        call :drop if pass == 6
        call :make_held if pass == 7
      end
    end
  end

  # A place that a `func` gives a sprite of setup's is not equal to that sprite before it is given,
  # though the sprite is there from the first frame.
  def test_a_place_is_not_equal_to_a_sprite_of_setup_before_it_is_given_it
    agrees("place and sprite of setup", reads: %i[a b c d e f g], passes: 7) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = b = c = d = e = f = g = 0
      item = sprite :dot, at: [20, 30]
      held = nil
      @kept = @other = nil
      items = [item, sprite(:dot, at: [60, 50])]
      pair = Struct.new(:one, :two)
      def same?(one, two) = one == two
      func(:pick_up) { held = item }
      func(:keep) { @kept = item }
      func(:keep_other) { @other = item }
      func :look do
        a += held == item ? 1 : 100
        b += item != held ? 1 : 100
        c += 1 if @kept.equal?(item)
        d += same?(@kept, held) ? 1 : 100
        e += @kept == @other ? 1 : 100
        f += pair.new(@kept, 1) == pair.new(item, 1) ? 1 : 100
        g += items.count { |each| each == held }
      end
      game_loop do
        pass += 1
        call :look
        call :pick_up if pass == 3
        call :keep if pass == 2
        call :keep_other if pass == 5
      end
    end
  end

  # The one compare of the game is of two Structs, whose members are the place and the sprite.
  def test_two_structs_that_hold_a_place_and_a_sprite_of_setup_are_not_equal_before_it_is_given_it
    agrees("structs of a place and a sprite", reads: %i[a], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = 0
      item = sprite :dot, at: [20, 30]
      @kept = nil
      pair = Struct.new(:one, :two)
      func(:keep) { @kept = item }
      func(:look) { a += pair.new(@kept, 1) == pair.new(item, 1) ? 1 : 100 }
      game_loop do
        pass += 1
        call :look
        call :keep if pass == 3
      end
    end
  end

  # Two tables of the same numbers are equal in Ruby, though they are two things of the build's, and
  # a background is kept in no place that can say nil. Neither is compared by which one it is.
  def test_two_tables_or_a_background_compared_are_refused
    refused("two tables", /`==` on .*cannot run on the console yet/) do
      screen :tiled
      ta = table :ta, [1, 2, 3]
      tb = table :tb, [1, 2, 3]
      seen = 0
      game_loop { seen += ta == tb ? 1 : 100 }
    end
    refused("backgrounds in Structs", /cannot run on the console yet/) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      tiles :ground, "g" => :dot
      pass = seen = 0
      board = other = nil
      pair = Struct.new(:one, :two)
      func(:make) { board = background :board, tiles: :ground, map: ["g"] }
      func(:make_other) { other = background :other, tiles: :ground, map: ["g"] }
      func(:look) { seen += pair.new(board, 1) == pair.new(other, 1) ? 1 : 100 }
      game_loop do
        pass += 1
        call :look
        call :make if pass == 2
        call :make_other if pass == 4
      end
    end
  end

  # A place that holds one of several sprites is compared with a sprite by which one it holds.
  def test_a_place_that_holds_one_of_several_sprites_compared_with_one
    agrees("one of several and a sprite", reads: %i[a b c d], passes: 9) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = b = c = d = 0
      near = sprite :dot, at: [20, 30]
      far = sprite :dot, at: [60, 50]
      @me = @kept = nil
      func(:take_near) { @me = near }
      func(:take_far) { @me = far }
      func(:keep) { @kept = near }
      func :look do
        a += @me == near ? 1 : 100
        b += near == @me ? 1 : 100
        c += far != @me ? 1 : 100
        d += 1 if @me && @me == @kept
      end
      game_loop do
        pass += 1
        call :look
        call :take_near if pass == 2 || pass == 7
        call :take_far if pass == 4
        call :keep if pass == 8
      end
    end
  end

  # Where the side a compare had never taken holds a line no build makes, the build answers the
  # compare, and the game plays the rest.
  def test_a_compare_of_a_sprite_whose_other_side_cannot_be_built
    agrees("compare, other side refused", reads: %i[seen], passes: 5) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      item = sprite :dot, at: [20, 30]
      held = nil
      func(:pick_up) { held = item }
      func :look do
        if held == item
          seen += held.x
        else
          seen += File.read("none").size
        end
      end
      game_loop do
        pass += 1
        call :pick_up if pass == 1
        call :look
      end
    end
  end

  # A place given a sprite that another `func` made holds nil until it is given it, though the
  # sprite is there before. The three places are a local, a field and a Struct's field.
  def test_a_place_given_a_sprite_another_func_made_is_nil_until_then
    agrees("given what another func made", reads: %i[a b c d e], passes: 9) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = b = c = d = e = 0
      me = foe = nil
      @near = nil
      hand = Struct.new(:held).new(nil)
      func(:make) { me = sprite :dot, at: [60, 50] }
      func(:give) { foe = me }
      func(:give_near) { @near = me }
      func(:give_held) { hand.held = foe }
      func(:drop) { foe = nil }
      func :look do
        a += foe ? foe.x : 1
        b += @near.nil? ? 1 : 100
        c += hand.held ? 100 : 1
        d += me == foe ? 1 : 100
        e += me ? 100 : 1
      end
      game_loop do
        pass += 1
        call :make if pass == 3
        call :give_near if pass == 2 || pass == 7
        call :give if pass == 5
        call :give_held if pass == 6
        call :drop if pass == 8
        call :look
      end
    end
  end

  # Two bodies give one place a sprite, one of them only while it holds none, and a body written
  # between them reads it. Both orders of the two.
  def test_a_place_made_unless_it_is_there_and_given_by_another_func
    agrees("made unless there, given first", reads: %i[a b], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = b = 0
      item = sprite :dot, at: [20, 30]
      me = nil
      func(:take) { me = item }
      func(:look) { a += me ? me.x : 1 }
      func(:make) { me = sprite :dot, at: [60, 50] unless me }
      func(:look_again) { b += 1 if me.nil? }
      game_loop do
        pass += 1
        call :look
        call :look_again
        call :make if pass == 3
        call :take if pass == 5
        call :make if pass == 6
      end
    end
    agrees("made first, given unless there", reads: %i[a], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = 0
      @me = nil
      func(:make) { @me = sprite :dot, at: [60, 50] }
      func(:look) { a += @me ? @me.x : 1 }
      func(:other) { @me ||= sprite :dot, at: [90, 9] }
      game_loop do
        pass += 1
        call :look
        call :other if pass == 3
        call :make if pass == 5
      end
    end
  end

  # A place that a body gives what a place of several holds, or nil, and another body a sprite.
  def test_a_place_given_what_a_place_of_several_holds_and_a_sprite
    agrees("given what a place of several holds", reads: %i[a b], passes: 10) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = b = 0
      @near = nil
      far = nil
      func(:look) { a += 1 unless far }
      func(:hand_on) { @near = far }
      func(:drop) { far = nil }
      func(:make_near) { @near = sprite :dot, at: [28, 44] }
      func(:make_far) { far = sprite :dot, at: [37, 41] }
      func(:look_near) { b += @near ? @near.x : 1 }
      game_loop do
        pass += 1
        call :look
        call :look_near
        call :hand_on if pass == 2 || pass == 7
        call :make_near if pass == 4
        call :make_far if pass == 6
        call :drop if pass == 8
        call :hand_on if pass == 9
      end
    end
  end

  # A `func` that sets a place back to nil is written above the one that gives it its sprite.
  def test_a_place_set_to_nil_by_a_func_above_the_one_that_makes_its_sprite
    agrees("nil written above", reads: %i[a b], passes: 9) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = b = 0
      me = nil
      @foe = nil
      func :drop do
        me = nil
        @foe = nil
      end
      func(:make) { me = sprite :dot, at: [60, 50] }
      func(:make_foe) { @foe = sprite :dot, at: [90, 50] }
      func :look do
        a += me ? 100 : 1
        b += @foe ? @foe.y : 1
      end
      game_loop do
        pass += 1
        call :look
        call :make if pass == 2 || pass == 7
        call :make_foe if pass == 3
        call :drop if pass == 5
      end
    end
  end

  # Each item of a written-out Array is the sprite its place holds as the line runs, or nil.
  def test_a_written_out_array_of_places_that_hold_one_of_several_sprites
    agrees("walked and asked", reads: %i[a b c d e f moved], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = b = c = d = e = f = moved = 0
      bat = sprite :dot, at: [20, 30]
      owl = sprite :dot, at: [21, 90]
      foe = me = nil
      func(:give) { foe = pass > 5 ? owl : bat }
      func(:make) { me = sprite :dot, at: [60, 50] }
      func(:drop) { foe = nil }
      func :look do
        [bat, foe].each { |thing| thing.x += 1 if thing }
        moved = bat.x
        a += [me, foe].count { |thing| thing }
        b += [me, foe].all? ? 1 : 100
        c += [*[foe], owl].sum { |thing| thing ? thing.y : 1 }
        [foe, me].each_with_index { |thing, at| d += at + 1 if thing }
        found = [me, foe].find { |thing| thing && thing.y < 60 }
        e += found ? found.y : 1
        [foe, me].each do |thing|
          next unless thing
          next if thing.y == 50

          f += thing.y
        end
      end
      game_loop do
        pass += 1
        call :look
        call :make if pass == 2
        call :give if pass == 3 || pass == 6
        call :drop if pass == 5
      end
    end
  end

  # An Array, a Hash or a name takes the sprite a place holds, and keeps it when the place is given
  # another or nil.
  def test_a_sprite_taken_from_a_place_stays_when_the_place_is_given_another
    agrees("taken, then changed", reads: %i[a b c d], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = b = c = d = 0
      bat = sprite :dot, at: [20, 30]
      owl = sprite :dot, at: [21, 90]
      foe = nil
      func(:give) { foe = pass > 4 ? owl : bat }
      func :look do
        things = [foe, bat]
        named = { one: foe, two: bat }
        kept = foe
        foe = owl if pass > 1
        a += things[0] ? things[0].y : 1
        b += named[:one] ? named[:one].y : 1
        c += kept ? kept.y : 1
        foe = nil if pass == 3 || pass == 6
        named.each_value { |thing| d += thing ? thing.y : 1 }
      end
      game_loop do
        pass += 1
        call :look
        call :give if pass > 3
      end
    end
  end

  # `foe || bat` is what `foe` holds, one of two sprites, or `bat` while `foe` is nil.
  def test_one_of_several_sprites_or_another
    agrees("one of several or another", reads: %i[a b c], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = b = c = 0
      bat = sprite :dot, at: [20, 30]
      owl = sprite :dot, at: [21, 90]
      me = foe = nil
      func(:make) { me = sprite :dot, at: [60, 50] }
      func(:give) { foe = pass > 5 ? owl : me }
      func(:drop) { foe = nil }
      func :look do
        chosen = foe || bat
        chosen.x += 1
        a += chosen.x
        b += (foe || me || bat).y
        c += foe ? 100 : 1
      end
      game_loop do
        pass += 1
        call :look
        call :make if pass == 2
        call :give if pass == 3 || pass == 6
        call :drop if pass == 5
      end
    end
  end

  # `foe` is given a sprite in one body and tested in another, and an Array holds it besides. No
  # test of it, or of another sprite, answers otherwise for that.
  def test_a_sprite_place_in_a_written_out_array_leaves_every_nil_test_right
    { each: true, splat: false }.each do |written, straight|
      agrees("tested beside an Array, #{written}", reads: %i[seen other], passes: 7) do
        screen :tiled
        image(:dot, "#" => :white) { "########\n" * 8 }
        pass = seen = other = 0
        bat = sprite :dot, at: [20, 30]
        me = foe = nil
        func(:make) { me = sprite :dot, at: [60, 50] }
        func(:give) { foe = me }
        func :look do
          (straight ? [bat, foe] : [bat, *[foe]]).each { |thing| thing.x += 1 if thing }
          seen += foe ? 1 : 100
          other += me ? 1 : 100
        end
        game_loop do
          pass += 1
          call :look
          call :make if pass == 2
          call :give if pass == 4
        end
      end
    end
  end

  # An Array built of two others cannot hold a place of several sprites yet. That gives up the
  # tests of that place only: those of `me` are played.
  def test_a_place_the_build_cannot_put_in_an_array_leaves_other_nil_tests_right
    agrees("tested beside a refused place", reads: %i[other missing], passes: 7) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = other = missing = 0
      bat = sprite :dot, at: [20, 30]
      me = foe = nil
      func(:make) { me = sprite :dot, at: [60, 50] }
      func(:give) { foe = me }
      func :look do
        ([bat] + [foe]).each { |thing| thing.x += 1 if thing }
        other += me ? 1 : 100
        missing += 1 if me.nil?
      end
      game_loop do
        pass += 1
        call :look
        call :make if pass == 2
        call :give if pass == 4
      end
    end
  end

  # The refused line is in a test that asks for `me` first and is no wider than it. Giving up that
  # test leaves the one of `baz` played.
  def test_a_refused_line_beside_a_test_of_two_sides_leaves_other_nil_tests_right
    agrees("refused under ||", reads: %i[other], passes: 7) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = other = 0
      bat = sprite :dot, at: [60, 50]
      me = foe = baz = nil
      func(:make) { foe = sprite :dot, at: [50, 90] }
      func(:give) { me = foe }
      func(:give_bat) { baz = bat }
      func :look do
        if me || pass > 0
          seen += 1
        else
          seen += File.read("none").size
        end
        other += baz ? 2 : 20
      end
      game_loop do
        pass += 1
        call :look
        call :give_bat if pass == 2
        call :make if pass == 4
        call :give if pass == 4
      end
    end
  end

  def test_two_sprites_at_one_place_are_not_equal
    agrees("compared at one place", reads: %i[same other], passes: 4) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = same = other = 0
      me = foe = nil
      func(:make) { me = sprite :dot, at: [20, 30] }
      func(:make_foe) { foe = sprite :dot, at: [20, 30] }
      game_loop do
        pass += 1
        call :make if pass == 2
        call :make_foe if pass == 3
        same += me == foe ? 1 : 10
        other += me != foe ? 1 : 10
      end
    end
  end

  def test_two_sprites_at_one_place_are_two_items_of_an_array
    agrees("told apart by uniq and -", reads: %i[distinct left keys], passes: 3) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      me = sprite :dot, at: [20, 30]
      foe = sprite :dot, at: [20, 30]
      distinct = [me, foe, me].uniq.size
      left = ([me, foe] - [me]).size
      keys = { me => 1, foe => 2 }.size
      game_loop { distinct += 0 }
    end
  end

  def test_each_way_to_ask_a_sprite_for_nil_agrees
    agrees("each way to ask", reads: %i[a b c d e f g h], passes: 5) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = a = b = c = d = e = f = g = h = 0
      @me = nil
      func(:make) { @me = sprite :dot, at: [3, 4] }
      func(:look) do
        a += 1 unless @me
        b += 1 if @me.nil?
        c += 1 if @me == nil
        d += 1 if @me != nil && pass > 1
        e += 1 if !@me || pass == 4
        f += 1 if nil == @me
        g = @me&.x || 7
        case @me
        when nil then h += 1
        else h += 10
        end
        @me&.x += 1
      end
      game_loop do
        pass += 1
        call :look
        call :make if pass == 3
      end
    end
  end

  # An Array, a lambda and a method are given the sprite as they always are, and a test in them asks
  # the sprite itself.
  def test_a_sprite_that_may_be_nil_goes_through_an_array_a_lambda_and_a_method
    agrees("nil test through other names", reads: %i[seen moved x], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = moved = x = 0
      me = nil
      def there?(thing) = thing ? true : false
      func(:make) { me = sprite :dot, at: [3, 4] }
      func(:nudge) do
        push = ->(one) { one.x += 1 }
        [me].each { |one| push.call(one) }
        x = me.x
      end
      func(:look) do
        seen += 1 if there?(me)
        [me].each { |one| moved += one ? 1 : 10 }
      end
      game_loop do
        pass += 1
        call :look
        call :make if pass == 3
        call :nudge if pass > 3
      end
    end
  end

  # As above, but every line of the side can be built, and a check of the finished game refuses what
  # it does: this screen draws no rectangle. The sprite refused is the first of the two.
  def test_a_side_a_check_refuses_leaves_a_later_sprites_tests_right
    agrees("one side refused by a check", reads: %i[foes], passes: 5) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = foes = seen = 0
      me = foe = nil
      func(:make) { me = sprite :dot, at: [3, 4] }
      func(:spawn) { foe = sprite :dot, at: [50, 4] }
      func(:look) do
        if me
          seen += 1
        else
          fill_rect 0, 0, 8, 8, :white
        end
        foes += foe ? 1 : 10
      end
      game_loop do
        pass += 1
        call :make if pass == 1
        call :look
        call :spawn if pass == 3
      end
    end
  end

  # The side taken before the sprite is made may hold a line no build makes. Then that sprite's
  # tests are answered while the game builds, and another sprite's are still played.
  def test_a_side_that_cannot_be_built_leaves_the_other_sprites_tests_right
    agrees("one side refused", reads: %i[foes], passes: 5) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = foes = seen = 0
      me = foe = nil
      func(:make) { me = sprite :dot, at: [3, 4] }
      func(:spawn) { foe = sprite :dot, at: [50, 4] }
      func(:look) do
        if me
          seen += 1
        else
          seen += File.read("none").size
        end
        foes += foe ? 1 : 10
      end
      game_loop do
        pass += 1
        call :make if pass == 1
        call :look
        call :spawn if pass == 3
      end
    end
  end

  # --- `fetch` of an Array of records at a place the game works out ---

  FETCHED_MODELS = [AnswerModel.new(speed: 2, size: 5), AnswerModel.new(speed: 3, size: 6), AnswerModel.new(speed: 4, size: 7)].freeze
  FETCHED_FRAMES = [AnswerFrame.new(1, 20).freeze, AnswerFrame.new(3, 40).freeze, AnswerFrame.new(5, 60).freeze].freeze
  FETCHED_LOOSE = [AnswerLooseFrame.new(1, 20), AnswerLooseFrame.new(3, 40), AnswerLooseFrame.new(5, 60)].freeze

  def self.fetched_model_speed(at) = FETCHED_MODELS.fetch(at).speed
  def self.fetched_model(at) = FETCHED_MODELS.fetch(at)

  # A place from the front and one from the end, for every item, in the loop, a method and a `func`.
  def test_fetch_of_records_gives_the_item_brackets_give
    agrees("MODELS.fetch(i).speed", reads: %i[i out back called met inside], passes: 7) do
      i = out = back = called = met = inside = 0
      func(:look) { inside = (inside * 2) + FETCHED_MODELS.fetch(i).size }
      game_loop do
        i = (i + 1) % 3
        out = (out * 2) + FETCHED_MODELS.fetch(i).speed
        back = (back * 2) + FETCHED_MODELS.fetch(-1 - i).speed + FETCHED_MODELS.fetch(i - 3).size
        called += FETCHED_MODELS.fetch(i).reach
        met = (met * 2) + TestPlainRubyAnswers.fetched_model_speed(i) + TestPlainRubyAnswers.fetched_model(i - 3).size
        call :look
      end
    end
    agrees("FRAMES.fetch(i).x", reads: %i[i out back called], passes: 7) do
      i = out = back = called = 0
      game_loop do
        i = (i + 1) % 3
        out = (out * 2) + FETCHED_FRAMES.fetch(i).x
        back = (back * 2) + FETCHED_FRAMES.fetch(-1 - i).y
        called += FETCHED_FRAMES.fetch(i).reach
      end
    end
    agrees("a Struct setup did not freeze", reads: %i[i out back called], passes: 7) do
      i = out = back = called = 0
      game_loop do
        i = (i + 1) % 3
        out = (out * 2) + FETCHED_LOOSE.fetch(i).x
        back = (back * 2) + FETCHED_LOOSE.fetch(-1 - i).y
        called += FETCHED_LOOSE.fetch(i).reach
      end
    end
  end

  # The item is the one at the place as it was, whatever the place is by the time it is read.
  def test_fetch_of_records_kept_and_read_later
    { "Data" => FETCHED_MODELS, "Struct" => FETCHED_FRAMES }.each do |kind, items|
      agrees("item = #{kind}.fetch(i), read after i changes", reads: %i[i out], passes: 7) do
        i = out = 0
        game_loop do
          item = items.fetch(i)
          i = (i + 1) % 3
          out = (out * 2) + item.reach
        end
      end
      agrees("@item = #{kind}.fetch(i), read on the next pass", reads: %i[i out], passes: 7) do
        i = out = 0
        @item = items.fetch(0)
        game_loop do
          out = (out * 2) + @item.reach
          i = (i + 1) % 3
          @item = items.fetch(i - 3)
        end
      end
      agrees("holder.item = #{kind}.fetch(i)", reads: %i[i out], passes: 7) do
        i = out = 0
        holder = AnswerHoldsItem.new(items.fetch(0))
        game_loop do
          out = (out * 2) + holder.item.reach
          i = (i + 1) % 3
          holder.item = items.fetch(i)
        end
      end
    end
  end

  # Ruby raises an IndexError past either end, for records as for numbers.
  def test_fetch_past_either_end_stops_the_game
    numbers = [2, 3, 4].freeze
    four = [2, 3, 4, 5].freeze
    [numbers, four, FETCHED_MODELS, FETCHED_FRAMES, FETCHED_LOOSE].each do |items|
      size = items.size
      whole = items.first.is_a?(Integer)
      { "the size" => size, "past the size" => size + 5, "one below minus the size" => -size - 1, "far below" => -size - 9 }.each do |name, last|
        stops("fetch at #{name} of #{items.first.class}", /index outside of array bounds: -#{size}\.\.\.#{size} \(IndexError\)/, passes: 2) do
          i = 0
          out = 0
          game_loop do
            out = whole ? items.fetch(i) : items.fetch(i).reach
            i = last
          end
        end
      end
      agrees("fetch at each end of #{items.first.class}", reads: %i[i out], passes: 4) do
        i = -size
        out = 0
        game_loop do
          out = (out * 2) + (whole ? items.fetch(i) : items.fetch(i).reach)
          i = i == -size ? -1 : size - 1
        end
      end
    end
  end

  # The value given for a place with no item, and the block that works one out.
  def test_fetch_with_something_to_give_where_there_is_no_item
    [FETCHED_MODELS, FETCHED_FRAMES, FETCHED_LOOSE].each do |items|
      agrees("#{items.first.class}: fetch(i, item)", reads: %i[i out], passes: 9) do
        i = -5
        out = 0
        game_loop do
          i += 1
          out = (out * 2) + items.fetch(i, items[1]).reach
        end
      end
      agrees("#{items.first.class}: fetch(i, nil)", reads: %i[i out], passes: 9) do
        i = -5
        out = 0
        game_loop do
          i += 1
          item = items.fetch(i, nil)
          out = (out * 2) + (item ? item.reach : 1)
        end
      end
      agrees("#{items.first.class}: fetch(i) { item }", reads: %i[i out runs], passes: 9) do
        i = -5
        out = runs = 0
        game_loop do
          i += 1
          item = items.fetch(i) do |at|
            runs += 10 + at
            items[2]
          end
          out = (out * 2) + item.reach
        end
      end
    end
    agrees("numbers: fetch(i) { number }", reads: %i[i out runs known], passes: 9) do
      numbers = [2, 3, 4].freeze
      i = -5
      out = runs = known = 0
      game_loop do
        i += 1
        out = (out * 2) + numbers.fetch(i) { |at| at * 3 }
        known += numbers.fetch(1) { runs += 1 } + numbers.fetch(7) { |at| at + i }
      end
    end
  end

  # The place may be proven to have an item, the value may be made on the line, and the block may
  # write the game's names and be handed the place as it was.
  def test_fetch_with_a_value_made_on_the_line_and_a_block_that_writes
    agrees("fetch(i, FETCHED[0]) of a constant", reads: %i[i out made sure], passes: 7) do
      i = out = made = sure = 0
      game_loop do
        out = (out * 2) + FETCHED_LOOSE.fetch(i - 2, FETCHED_LOOSE[1]).x + FETCHED_MODELS.fetch(i - 2, FETCHED_MODELS[1]).speed
        made += FETCHED_MODELS.fetch(i - 1, AnswerModel.new(speed: i, size: 100)).reach
        sure += FETCHED_LOOSE.fetch(i % 3, FETCHED_LOOSE[0]).x + FETCHED_MODELS.fetch(i % 3) { FETCHED_MODELS[0] }.speed
        i += 1
      end
    end
    agrees("fetch(i) { |at| k = 5; i = -1; at }", reads: %i[i out], passes: 9) do
      numbers = [2, 3, 4].freeze
      i = out = 0
      game_loop do
        k = 0
        found = numbers.fetch(i) do |at|
          k = 5
          i = -1
          at * 3
        end
        out = (out * 2) + found + k
        i += 1
      end
    end
  end

  # What is no record or nil, and a jump out of the block, are refused with what to write.
  def test_fetch_that_cannot_give_one_kind_of_answer_says_what_to_write
    fix = /if i >= -FETCHED_MODELS\.size && i < FETCHED_MODELS\.size`\. Then read the item with `FETCHED_MODELS\[i\]`/
    refused("fetch(i, 0) of records", /`fetch` that gives an Integer where .* AnswerModel .*#{fix}/m) do
      i = out = 0
      game_loop do
        i += 1
        out = FETCHED_MODELS.fetch(i, 0)
      end
    end
    refused("fetch(i, another record)", /`fetch` that gives an AnswerFrame where .* AnswerModel .*#{fix}/m) do
      i = out = 0
      game_loop do
        i += 1
        out = FETCHED_MODELS.fetch(i, FETCHED_FRAMES[0]).reach
      end
    end
    refused("fetch(i) { 0 } of records", /`fetch` that gives an Integer where .* AnswerModel .*#{fix}/m) do
      i = out = 0
      game_loop do
        i += 1
        out = FETCHED_MODELS.fetch(i) { 0 }
      end
    end
    refused("next in the block", /`next` in the block given to `fetch`.*#{fix}/m) do
      i = out = 0
      game_loop do
        i += 1
        out = FETCHED_MODELS.fetch(i) { next FETCHED_MODELS[0] }.speed
      end
    end
  end

  # Sprites kept in an Array, picked by a number.
  def test_fetch_of_sprites
    agrees("foes.fetch(i).x += 1", reads: %i[i first second other], passes: 7) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      foes = [sprite(:square, at: [0, 0]), sprite(:square, at: [20, 0]), sprite(:square, at: [40, 0])].freeze
      i = first = second = other = 0
      game_loop do
        i = (i + 1) % 3
        foes.fetch(i).x += 1
        foes.fetch(-1 - i).x += 2
        foes.fetch(i + 1, foes[0]).x += 3
        foes.fetch(i + 1) { |at| foes[at - 2] }.x += 4
        first = foes[0].x
        second = foes[1].x
        other = foes[2].x
      end
    end
    { "at the size" => 3, "below minus the size" => -4 }.each do |name, last|
      stops("foes.fetch #{name}", /index outside of array bounds: -3\.\.\.3 \(IndexError\)/, passes: 3) do
        screen :tiled
        image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
        foes = [sprite(:square, at: [0, 0]), sprite(:square, at: [20, 0]), sprite(:square, at: [40, 0])].freeze
        i = 0
        game_loop do
          foes.fetch(i).x += 1
          i = last
        end
      end
    end
  end

  # A sprite picked by a number is one of the Array's kind, given by the block or as the value.
  def test_fetch_of_sprites_given_a_sprite_picked_by_a_number
    agrees("foes.fetch(i) { |at| foes[at % 2] }", reads: %i[i first second other], passes: 7) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      foes = [sprite(:square, at: [0, 0]), sprite(:square, at: [20, 0]), sprite(:square, at: [40, 0])].freeze
      i = first = second = other = 0
      game_loop do
        foes.fetch(i) { |at| foes[at % 2] }.x += 1
        first = foes[0].x
        second = foes[1].x
        other = foes[2].x
        i += 1
      end
    end
    agrees("foes.fetch(i) { foes.fetch(i - 3) }", reads: %i[i first second other], passes: 7) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      foes = [sprite(:square, at: [0, 0]), sprite(:square, at: [20, 0]), sprite(:square, at: [40, 0])].freeze
      i = first = second = other = 0
      game_loop do
        foes.fetch(i) { foes.fetch(i - 3) }.x += 1
        first = foes[0].x
        second = foes[1].x
        other = foes[2].x
        i = (i + 1) % 6
      end
    end
    agrees("foes.fetch(i, foes[k % 3])", reads: %i[i k first second other], passes: 7) do
      screen :tiled
      image(:square, "#" => :red) { (["#" * 8] * 8).join("\n") }
      foes = [sprite(:square, at: [0, 0]), sprite(:square, at: [20, 0]), sprite(:square, at: [40, 0])].freeze
      i = k = first = second = other = 0
      game_loop do
        foes.fetch(i, foes[k % 3]).x += 1
        foes.fetch(1, foes[k % 3]).x += 1
        first = foes[0].x
        second = foes[1].x
        other = foes[2].x
        k += 1
        i += 1
      end
    end
  end

  # A value of another kind than the numbers, names or words is the answer past the end.
  def test_fetch_of_plain_values_given_a_value_of_another_kind
    agrees("[1, 2].fetch(i, :none) and words", reads: %i[i out], passes: 7) do
      i = out = 0
      game_loop do
        number = [1, 2].fetch(i, :none)
        word = %w[aa bb].fetch(i, "zz")
        other = [1, 2].fetch(i, "zz")
        name = %i[a b].fetch(i, 3)
        out = (out * 3) + (number == :none ? 0 : number) + (word == "zz" ? 2 : 0) + (other == "zz" ? 4 : other)
        out += name == 3 ? 8 : 1
        out &= 0xFFFF
        i += 1
      end
    end
    agrees("an Array the game changes, fetch(i, :a)", reads: %i[i out], passes: 6) do
      xs = [1, 2]
      i = out = 0
      game_loop do
        item = xs.fetch(i, :a)
        xs[0] = i
        out = (out * 3) + (item == :a ? 2 : 1)
        i += 1
      end
    end
    stops("[1, 2].fetch(i, :none) as a number", /can't be coerced|:none/, passes: 4) do
      i = out = 0
      game_loop do
        out += [1, 2].fetch(i, :none)
        i += 1
      end
    end
  end

  # The test a refusal says to write gets Ruby's answer at places past both ends.
  def test_fetch_refusals_give_a_test_of_both_ends_that_works
    refused("advice for -1 - i", /if -1 - i >= -FETCHED_MODELS\.size && -1 - i < FETCHED_MODELS\.size`/) do
      i = out = 0
      game_loop do
        i += 1
        out = FETCHED_MODELS.fetch(-1 - i, 0)
      end
    end
    refused("advice for i - 3", /if i - 3 >= -FETCHED_MODELS\.size && i - 3 < FETCHED_MODELS\.size`/) do
      i = out = 0
      game_loop do
        i += 1
        out = FETCHED_MODELS.fetch(i - 3, 0)
      end
    end
    refused("advice for a place never below nought", /if i & 7 < FETCHED_MODELS\.size`/) do
      i = out = 0
      game_loop do
        i += 1
        out = FETCHED_MODELS.fetch(i & 7, 0)
      end
    end
    agrees("the advice for -1 - i, from below minus the size", reads: %i[i out], passes: 8) do
      i = -12
      out = 0
      game_loop do
        i += 2
        out = (out * 2) + if -1 - i >= -FETCHED_MODELS.size && -1 - i < FETCHED_MODELS.size
                            FETCHED_MODELS[-1 - i].speed
                          else
                            1
                          end
      end
    end
    agrees("the advice for i - 3, from below minus the size", reads: %i[i out], passes: 8) do
      i = -6
      out = 0
      game_loop do
        i += 2
        out = (out * 2) + (i - 3 >= -FETCHED_MODELS.size && i - 3 < FETCHED_MODELS.size ? FETCHED_MODELS[i - 3].speed : 1)
      end
    end
  end

  # What is refused says what to write, and a place that is nil stops the game, block or none.
  def test_fetch_with_a_block_that_cannot_be_built_or_a_nil_place
    refused("fetch(i, value) { }", /`fetch` given a value and a block.*remove the value: `FETCHED_MODELS\.fetch\(i\) \{ \.\.\. \}`/m) do
      i = out = 0
      game_loop do
        i += 1
        out = FETCHED_MODELS.fetch(i, FETCHED_MODELS[0]) { FETCHED_MODELS[1] }.speed
      end
    end
    refused("[1, 2].fetch(i, &pick)", /`&pick` given to `fetch`.*write the block there: `\[1, 2\]\.fetch\(i\) \{ \|at\| \.\.\. \}`/m) do
      pick = ->(at) { at }
      i = out = 0
      game_loop do
        i += 1
        out = [1, 2].fetch(i, &pick)
      end
    end
    stops("fetch(j) { } where j is nil", /no implicit conversion from nil to integer \(TypeError\)/, passes: 3) do
      i = out = 0
      game_loop do
        j = nil
        j = 1 if i > 0
        out = FETCHED_MODELS.fetch(j) { FETCHED_MODELS[0] }.speed
        i += 1
      end
    end
    stops("fetch of a place that index did not find", /no implicit conversion from nil to integer \(TypeError\)/, passes: 3) do
      missing = FETCHED_MODELS.index { |model| model.speed == -1 }
      i = out = 0
      game_loop do
        i += 1
        out = FETCHED_MODELS.fetch(missing).speed if i == 2
      end
    end
    stops("fetch of a place that index did not find, in an Array the game changes", /no implicit conversion from nil to integer \(TypeError\)/, passes: 3) do
      numbers = [3, 4]
      missing = numbers.index(9)
      i = out = 0
      game_loop do
        i += 1
        numbers[0] = i
        out = numbers.fetch(missing) if i == 2
      end
    end
    agrees("fetch(j) { } where j is a number by then", reads: %i[i out], passes: 4) do
      i = out = 0
      game_loop do
        j = nil
        j = i + 1 if i >= 0
        out = (out * 2) + FETCHED_MODELS.fetch(j) { FETCHED_MODELS[0] }.speed
        i += 1
      end
    end
  end

  # An Array of objects the game adds to.
  def test_fetch_of_objects_the_game_adds
    agrees("shots.fetch(i)", reads: %i[n out other], passes: 6) do
      shots = [AnswerLooseFrame.new(1, 2)]
      n = out = other = 0
      game_loop do
        n += 1
        shots << AnswerLooseFrame.new(n, 5) if n < 4
        out = (out * 2) + shots.fetch(n % 2).x + shots.fetch(-1).reach
        shots.fetch(0).x += 1
        other = (other * 2) + shots.fetch(n, shots[0]).x + shots.fetch(n) { shots[1] }.x
      end
    end
    { "at the size" => 2, "below minus the size" => -3 }.each do |name, last|
      stops("shots.fetch #{name}", /index outside of array bounds \(IndexError\)/, passes: 3) do
        shots = [AnswerLooseFrame.new(1, 2)]
        i = out = 0
        game_loop do
          shots << AnswerLooseFrame.new(3, 5) if shots.size < 2
          out = shots.fetch(i).x
          i = last
        end
      end
    end
  end
end
