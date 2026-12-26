# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

require_relative "../../../ruby_answers_parts"

# A point a method that calls itself hands on, a new one at each call.
SelfCallDot = Struct.new(:x, :y)

# Plain Ruby held to Ruby's own answers (see test_plain_ruby_answers.rb) where a routine can
# call itself again before it has finished: a scene's call of a routine the game picks as it plays,
# and a method that calls itself and changes something made outside it.
class TestPlainRubyAnswersSelfCalling < Minitest::Test
  include RubyAnswers

  # A part made above the game loop counts, in a number, the screens kept with `||=` in a scene.
  # Ruby makes each screen once, so the count goes up once, while building, as it would above
  # the loop: it names a routine, and reads as the number it reached. The screen's `initialize`
  # changes the count of `drains`, an object the once did not make, so the once runs as the game
  # plays (OnceAllowList) and a routine's name cannot be made from the count: refused, with where
  # else to make the part.
  def test_a_number_another_part_changes_while_a_kept_part_is_made_stays_ruby_s
    agrees("@screen ||= AnswerDrainedScreen.new(drains) in a scene", reads: %i[m n], passes: 3) do
      drains = AnswerDrains.new
      m = n = 0
      func(:answer_drain1) { m += 1 }
      mode = :answer_kept_drain
      scene(:answer_kept_drain) do
        @screen ||= AnswerDrainedScreen.new(drains)
        call @screen.routine
        n = drains.drains
        mode = :answer_kept_drain
      end
      game_loop { call mode }
    end
  end

  # The same count kept by the right side of `||=` from a class method, any calls down: refused the
  # same way.
  def test_a_number_another_part_changes_in_a_kept_right_side_stays_ruby_s
    agrees("@routine ||= drains.declare in a scene", reads: %i[m n], passes: 3) do
      drains = AnswerDrains.new
      m = n = 0
      func(:answer_drain1) { m += 2 }
      mode = :answer_kept_declare
      scene(:answer_kept_declare) do
        @routine ||= drains.declare
        call @routine
        n = drains.drains
        mode = :answer_kept_declare
      end
      game_loop { call mode }
    end
  end

  # The same count kept in a Struct's field made above the game loop: the once uses `point`, which a
  # once that runs while the game builds cannot use, so it runs as the game plays, and is refused
  # the same way.
  def test_a_field_changed_while_a_kept_part_is_made_stays_ruby_s
    agrees("@screen ||= AnswerPointCountedScreen.new(point) in a scene", reads: %i[m n], passes: 3) do
      point = AnswerPoint.new(0, 0, 0)
      m = n = 0
      func(:answer_drain1) { m += 3 }
      mode = :answer_kept_point_drain
      scene(:answer_kept_point_drain) do
        @screen ||= AnswerPointCountedScreen.new(point)
        call @screen.routine
        n = point.x
        mode = :answer_kept_point_drain
      end
      game_loop { call mode }
    end
  end

  # What a method is handed is the caller's, so a change an inner call makes to it stays, as in
  # Ruby: an object made in the game loop, its copy, the object a field holds, a keyword argument.
  def test_self_call_an_object_handed_in_keeps_what_the_inner_call_changed
    agrees("an object of the loop, a dup, a field's object and a keyword", reads: %i[a b c d k], passes: 4) do
      def fill(q, n)
        return if n <= 0

        q.x += n
        fill(q, n - 1)
      end

      def fill_bag(bag, n)
        return if n <= 0

        bag.held.x += n
        fill_bag(bag, n - 1)
      end

      def fill_keyword(n, into:)
        return if n <= 0

        into.y += n * 2
        fill_keyword(n - 1, into: into)
        into.vy += into.y
      end
      a = b = c = d = k = 0
      game_loop do
        k += 1
        q = AnswerPoint.new(0, 0, 0)
        fill(q, k)
        a = q.x
        r = q.dup
        fill(r, k)
        b = (r.x * 100) + q.x
        bag = AnswerBag.new(AnswerPoint.new(1, 0, 0))
        fill_bag(bag, k)
        c = bag.held.x
        fill_keyword(k, into: q)
        d = (q.y * 100) + q.vy
      end
    end
  end

  def test_self_call_a_method_of_an_object_keeps_what_the_inner_call_changed
    agrees("an object whose own method calls itself", reads: %i[a k], passes: 4) do
      a = k = 0
      game_loop do
        k += 1
        tally = AnswerDownTally.new(0)
        tally.down(k)
        a = tally.total
      end
    end
  end

  def test_self_call_two_methods_that_call_each_other_change_one_object
    agrees("ping and pong handed one object", reads: %i[a k], passes: 4) do
      def ping(q, n)
        return if n <= 0

        q.x += n
        pong(q, n - 1)
        q.y += q.x
      end

      def pong(q, n)
        return if n <= 0

        q.x += n * 2
        ping(q, n - 1)
      end
      a = k = 0
      game_loop do
        k += 2
        q = AnswerPoint.new(0, 0, 0)
        ping(q, k)
        a = (q.x * 100) + q.y
      end
    end
  end

  def test_self_call_a_best_so_far_object_handed_to_a_search
    agrees("a best so far handed down a search", reads: %i[a k], passes: 3) do
      def search(best, n, score)
        if n <= 0
          if score > best.x
            best.x = score
            best.y = score * 2
          end
          return
        end

        search(best, n - 1, (score * 2) + 1)
        search(best, n - 1, score + 3)
      end
      a = k = 0
      game_loop do
        k += 1
        best = AnswerPoint.new(-100, 0, 0)
        search(best, k, 0)
        a = (best.x * 10) + best.y
      end
    end
  end

  # A local of the caller that a lambda handed to the method changes is changed, not put back.
  def test_self_call_a_local_a_handed_lambda_changes_keeps_the_change
    agrees("a lambda over the caller's local, handed down", reads: %i[a k], passes: 4) do
      def walk(n, seen)
        return if n <= 0

        seen.call(n)
        walk(n - 1, seen)
      end

      def total(n)
        sum = 0
        walk(n, ->(x) { sum += x })
        sum
      end
      a = k = 0
      game_loop do
        k += 1
        a = total(k)
      end
    end
  end

  # Ruby works out every argument before the method starts, so a call that hands on its own
  # parameters in another order swaps them.
  def test_self_call_arguments_handed_on_in_another_order
    agrees("two objects and two numbers swapped at each call", reads: %i[a b k], passes: 4) do
      def turns(q, w, n)
        return if n <= 0

        q.x = (q.x + n) % 101
        turns(w, q, n - 1)
        w.x = ((w.x * 3) + n) % 101
      end

      def swapped(left, right, n) = n <= 0 ? (left * 100) + right : swapped(right, left + 1, n - 1)

      def both(n)
        q = AnswerPoint.new(n, 0, 0)
        w = AnswerPoint.new(1, 2, 0)
        turns(q, w, n)
        (q.x * 100) + w.x
      end
      a = b = k = 0
      game_loop do
        k += 1
        a = both(k)
        b = swapped(1, 2, k)
      end
    end
  end

  # An answer that is nil on some calls and a fraction on others, joined with another fraction.
  def test_self_call_an_answer_that_is_a_fraction_or_nil
    agrees("a fraction or nil from the calls", reads: %i[a k], passes: 7) do
      def halves(n)
        return nil if n <= 0
        return 1.25 if n % 3 == 0

        halves(n - 1)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((halves(k % 5) || 2.5) * 4).to_i
      end
    end
  end

  # An Enumerator made before the game keeps one place, which every call moves on.
  def test_self_call_an_enumerator_of_setup_moved_on_at_each_call
    agrees("next on a setup Enumerator at each depth", reads: %i[a k], passes: 4) do
      def take(n)
        return 0 if n <= 0

        x = @cells.next
        x + (take(n - 1) * 2)
      end
      @cells = [4, 7, 1, 8, 2, 3, 9, 6, 5, 4, 7, 1].each
      a = k = 0
      game_loop do
        k += 1
        a = take(k & 3)
      end
    end
  end

  # A method walked inside another's walk keeps numbers of its own, however the two share places.
  def test_self_call_routines_walked_one_inside_another
    agrees("an inner walk for a setup object, and a sum that calls itself", reads: %i[a k], passes: 5) do
      walked = AnswerWalked.new
      a = k = 0
      game_loop do
        k += 1
        a = walked.start(k)
      end
    end
  end

  # A number is the one routine's whose walk made it, and only entering that routine again puts it
  # back: what a lambda writes to it from another routine's calls stays.
  def test_self_call_a_walker_that_calls_the_outer_method_through_a_lambda
    agrees("a count of a tree, its walker calling itself", reads: %i[a k], passes: 5) do
      def size(n)
        return 1 if n <= 0

        t = 1
        each_kid(n, ->(c) { t += size(c) })
        t
      end

      def each_kid(k, f)
        return if k <= 0

        f.call(k - 1)
        each_kid(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = size(k)
      end
    end

    agrees("a longest path", reads: %i[a k], passes: 5) do
      def longest(at, n)
        return 0 if n <= 0

        best = 0
        each_step(at, n, ->(to) { found = longest(to, n - 1); best = found if found > best })
        best + 1
      end

      def each_step(at, k, f)
        return if k <= 0

        f.call(at + k)
        each_step(at, k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = longest(0, k)
      end
    end

    agrees("the best score so far", reads: %i[a k], passes: 5) do
      def each_move(at, f)
        return if at > 5

        f.call(at) if @cells[at].odd?
        each_move(at + 1, f)
      end

      def score(depth, at)
        return @cells[at] if depth <= 0

        best = -99
        each_move(at, ->(move) { worth = -score(depth - 1, move + 1); best = worth if worth > best })
        best
      end
      @cells = [3, 1, 4, 1, 5, 9, 2, 6]
      a = k = 0
      game_loop do
        k += 1
        a = score(k % 3, 0)
      end
    end
  end

  # A loop's turn that a lambda reads in another routine's calls.
  def test_self_call_a_loop_around_a_walker_that_calls_itself
    agrees("times around a walker, in the game loop and in a method", reads: %i[a b k], passes: 5) do
      def walk(k, f)
        return if k <= 0

        f.call(k)
        walk(k - 1, f)
      end

      def sums(n)
        t = 0
        n.times { |i| walk(n, ->(v) { t += i + v }) }
        3.times do |i|
          break if i == 2

          walk(n, ->(v) { t += i * v })
        end
        t
      end
      a = b = k = 0
      game_loop do
        k += 1
        k.times { |i| walk(k, ->(v) { b += i }) }
        a = sums(k) + b
      end
    end
  end

  def test_self_call_a_lambda_over_a_local_of_a_method_entered_again_by_another_road
    agrees("a method, its walker, and the walker calling the method", reads: %i[a k], passes: 6) do
      def total(n)
        t = 0
        add = ->(v) { t += v }
        return 1 if n <= 0

        add.call(total(n - 1))
        t + spread(n, add)
      end

      def spread(k, f)
        return 0 if k <= 0

        f.call(k)
        spread(k - 1, f) + total(k - 2)
      end
      a = k = 0
      game_loop do
        k += 1
        a = total(k)
      end
    end
  end

  # A number belongs to the routine that sets it, not to the one being walked when it was first
  # made: a field copied for a walker's lambda to read is set by the method that made the lambda.
  def test_self_call_a_field_a_walker_reads_through_a_lambda_after_an_inner_call
    agrees("a field added up after the inner call", reads: %i[a k], passes: 5) do
      def down(n, z)
        return 0 if n <= 0

        r = down(n - 1, SelfCallDot.new(n, n))
        walk(n, ->(_v) { r += z.y })
        r
      end

      def walk(k, f)
        return if k <= 0

        f.call(k)
        walk(k - 1, f)
      end
      @point = SelfCallDot.new(2, 3)
      a = k = 0
      game_loop do
        k += 1
        a = down(k, @point)
      end
    end

    agrees("the larger of the two", reads: %i[a k], passes: 5) do
      def down(n, z)
        return 0 if n <= 0

        r = down(n - 1, SelfCallDot.new(n, n + 4))
        walk(n, ->(_v) { r = [r, z.y].max })
        r
      end

      def walk(k, f)
        return if k <= 0

        f.call(k)
        walk(k - 1, f)
      end
      @point = SelfCallDot.new(2, 3)
      a = k = 0
      game_loop do
        k += 1
        a = down(k, @point)
      end
    end

    agrees("the field and an inner call in one sum", reads: %i[a k], passes: 4) do
      def down(n, z)
        return 0 if n <= 0

        t = 0
        walk(n, ->(v) { t += z.y + down(v - 1, SelfCallDot.new(v, n)) })
        t
      end

      def walk(k, f)
        return if k <= 0

        f.call(k)
        walk(k - 1, f)
      end
      @point = SelfCallDot.new(2, 3)
      a = k = 0
      game_loop do
        k += 1
        a = down(k, @point)
      end
    end
  end
end
