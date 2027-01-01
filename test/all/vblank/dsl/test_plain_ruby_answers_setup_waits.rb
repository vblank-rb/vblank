# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

require_relative "../../../ruby_answers_parts"

# Plain Ruby held to Ruby's own answers (see test_plain_ruby_answers.rb) where the setting up
# waits for frames that run `once_a_frame` blocks, which change the numbers its lines use
# (RubyCompiler::SetupWrites).
class TestPlainRubyAnswersSetupWaits < Minitest::Test
  include RubyAnswers

  def test_a_var_set_again_after_the_waits
    agrees("f = 0 after three waits", reads: %i[k]) do
      f = var(:f, 0)
      once_a_frame { f += 1 }
      3.times { wait_vblank }
      f = 0
      k = f + 0
      game_loop do
        k += 0
      end
    end
  end

  def test_a_wait_leaves_another_object_of_the_same_field_alone
    agrees("one object moved by the block, another read", reads: %i[k]) do
      star = AnswerFrameMover.new
      hero = AnswerFrameMover.new
      once_a_frame { star.move }
      wait_vblank
      k = hero.at
      game_loop do
        k += 0
      end
    end
  end

  def test_a_lambda_made_after_the_wait_and_not_called
    agrees("a lambda only made after the wait", reads: %i[k]) do
      x = 1
      once_a_frame { x += 1 }
      wait_vblank
      st = -> { x = 50 }
      k = x
      game_loop do
        k += 0
      end
    end
  end

  def test_a_block_that_only_reads_an_object
    agrees("x += s.at with a block that reads s", reads: %i[k]) do
      s = AnswerFrameMover.new
      x = 1
      once_a_frame { s.at }
      wait_vblank
      x += s.at
      k = x
      game_loop do
        k += 0
      end
    end
  end

  def test_a_title_method_that_waits
    agrees("a method that counts frames in a field and waits", reads: %i[k]) do
      def title
        @f = 0
        once_a_frame { @f += 1 }
        3.times { wait_vblank }
      end
      title
      k = 1
      game_loop do
        k += 0
      end
    end
  end

  def test_a_number_the_block_changes_read_after_the_wait
    agrees("x read after one wait", reads: %i[k]) do
      x = 1
      once_a_frame { x += 1 }
      wait_vblank
      k = x * 10
      game_loop do
        k += 0
      end
    end
  end

  def test_a_number_added_to_and_set_after_a_wait
    agrees("x += 10 between two waits, then x = 100", reads: %i[k m]) do
      x = 1
      once_a_frame { x += 1 }
      wait_vblank
      x += 10
      wait_vblank
      k = x
      x = 100
      wait_vblank
      m = x
      game_loop do
        k += 0
        m += 0
      end
    end
  end

  def test_a_number_the_block_reads_set_after_a_wait
    agrees("x = 100 between two waits, read by the block", reads: %i[k]) do
      x = 1
      y = 0
      once_a_frame { y += x }
      wait_vblank
      x = 100
      wait_vblank
      k = y
      game_loop do
        k += 0
      end
    end
  end

  def test_a_wait_in_a_repeat
    agrees("repeat(v) of a wait", reads: %i[k]) do
      v = var(:v, 2)
      x = 1
      once_a_frame { x += 1 }
      repeat(v) { wait_vblank }
      k = x
      game_loop do
        k += 0
      end
    end
  end

  def test_a_wait_in_a_method
    agrees("a method that waits", reads: %i[k]) do
      def pause = wait_vblank
      x = 1
      once_a_frame { x += 1 }
      pause
      k = x
      game_loop do
        k += 0
      end
    end
  end

  def test_a_wait_asked_of_self_and_by_send
    agrees("self.wait_vblank and send(:wait_vblank)", reads: %i[k m]) do
      x = 1
      once_a_frame { x += 1 }
      self.wait_vblank
      k = x
      send(:wait_vblank) # rubocop:disable VBlank/ReachAround -- the case is a game that waits this way
      m = x
      game_loop do
        k += 0
        m += 0
      end
    end
  end

  # The number given before the wait is what the variable starts at, and each line after that
  # gives the local another variable's number is stored where it stands.
  def test_a_number_set_before_a_wait_and_given_a_variable_after
    agrees("x += 2 then x = y then x = z after a wait", reads: %i[k]) do
      x = 1
      y = 2
      z = 3
      once_a_frame { y += 3 }
      wait_vblank
      x += 2
      x = y
      x = z
      k = x
      game_loop do
        k += 0
      end
    end
  end

  # A random setup: a number stored over one the console worked out.
  def test_random_setup_2903
    agrees("random setup 2903", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x = y }
      x = x
      wait_vblank
      z = x
      func(:f1) { m = (m * 3 + x) % 100_003 }
      call :f1
      x -= 7
      repeat(1) { m = (m * 3 + y) % 100_003 }
      repeat(1) { m = (m * 3 + y) % 100_003 }
      game_loop do
        out += 0
        out = m
      end
    end
  end

  # A random setup: a number stored over one the console worked out.
  def test_random_setup_2820
    agrees("random setup 2820", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x = x + 5 }
      once_a_frame { x -= 8 }
      x += 1
      wait_vblank
      wait_vblank
      func(:f1) { m = (m * 3 + x + y * 5) % 100_003 }
      call :f1
      repeat(1) { m = (m * 3 + x) % 100_003 }
      repeat(1) { m = (m * 3 + x) % 100_003 }
      game_loop do
        out += 0
        out = m
      end
    end
  end

  # A random setup: a number stored over one the console worked out.
  def test_random_setup_2746
    agrees("random setup 2746", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x += 6 }
      once_a_frame { x = 7 }
      wait_vblank
      func(:f1) do
        m = (m * 3 + x) % 100_003
        x = y + 3
      end
      call :f1
      repeat(2) { m = (m * 3 + x + y * 5) % 100_003 }
      m = (m * 3 + z + x) % 100_003
      m = (m * 3 + z + x) % 100_003
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: a number stored over one the console worked out.
  def test_random_setup_902
    agrees("random setup 902", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x = 5 }
      wait_vblank
      2.times { y = 5 }
      y -= 2
      func(:f1) do
        m = (m * 3 + z + x) % 100_003
        z = 9
      end
      call :f1
      2.times { z -= 1 }
      repeat(1) { m = (m * 3 + z + x) % 100_003 }
      m = (m * 3 + y) % 100_003
      m = (m * 3 + y) % 100_003
      game_loop do
        out += 0
        out = m
      end
    end
  end

  # A random setup: a number stored over one the console worked out.
  def test_random_setup_1803
    agrees("random setup 1803", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x = y + 8 }
      once_a_frame { x = x }
      x += 7
      wait_vblank
      wait_vblank
      func(:f1) do
        m = (m * 3 + x) % 100_003
        z = y + 8
      end
      call :f1
      call :f1
      wait_vblank
      repeat(1) { m = (m * 3 + x) % 100_003 }
      repeat(1) { m = (m * 3 + x) % 100_003 }
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: a number stored over one the console worked out.
  def test_random_setup_711
    agrees("random setup 711", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x -= 5 }
      wait_vblank
      wait_vblank
      wait_vblank
      repeat(v) { wait_vblank }
      func(:f1) { m = (m * 3 + x) % 100_003 }
      call :f1
      wait_vblank
      x = 7
      repeat(1) { m = (m * 3 + x + y * 5) % 100_003 }
      repeat(1) { m = (m * 3 + x + y * 5) % 100_003 }
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: a number stored over one the console worked out.
  def test_random_setup_1884
    agrees("random setup 1884", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { y = x + 6 }
      once_a_frame { z += 2 }
      m = (m * 3 + x + y * 5) % 100_003
      x -= 3
      wait_vblank
      wait_vblank
      func(:f1) { m = (m * 3 + y) % 100_003 }
      call :f1
      repeat(1) { m = (m * 3 + z + x) % 100_003 }
      repeat(1) { m = (m * 3 + z + x) % 100_003 }
      game_loop do
        x += 1
        out = m
      end
    end
  end

  # A random setup: a number stored over one the console worked out.
  def test_random_setup_846
    agrees("random setup 846", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { y += 8 }
      func(:f1) do
        m = (m * 3 + x + y * 5) % 100_003
        x = z
      end
      call :f1
      repeat(v) do
        x += 4
        x -= 6
      end
      wait_vblank
      func(:f2) { m = (m * 3 + y) % 100_003 }
      call :f2
      repeat(1) { m = (m * 3 + y) % 100_003 }
      repeat(1) { m = (m * 3 + y) % 100_003 }
      game_loop do
        x += 1
        out = m
      end
    end
  end

  # A random setup: a number a frame block changed at a wait.
  def test_random_setup_2851
    agrees("random setup 2851", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x = x + 6 }
      repeat(2) { m = (m * 3 + z + x) % 100_003 }
      x = y
      x = x
      repeat(1) { m = (m * 3 + z + x) % 100_003 }
      repeat(1) { m = (m * 3 + z + x) % 100_003 }
      game_loop do
        out += 0
        out = m
      end
    end
  end

  # A random setup: a number a frame block changed at a wait.
  def test_random_setup_1844
    agrees("random setup 1844", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x += 9 }
      repeat(v) { m = (m * 3 + z + x) % 100_003 }
      m = (m * 3 + x) % 100_003
      x += 1
      repeat(1) { m = (m * 3 + x) % 100_003 }
      repeat(1) { m = (m * 3 + x) % 100_003 }
      game_loop do
        x += 1
        out = m
      end
    end
  end

  # A random setup: a number a frame block changed at a wait.
  def test_random_setup_206
    agrees("random setup 206", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x += 3 }
      x -= 2
      repeat(3) { m = (m * 3 + x) % 100_003 }
      x += 8
      wait_vblank
      wait_vblank
      repeat(1) { m = (m * 3 + x) % 100_003 }
      repeat(1) { m = (m * 3 + x) % 100_003 }
      game_loop do
        out += 0
        out = m
      end
    end
  end

  # A random setup: a number a frame block changed at a wait.
  def test_random_setup_1436
    agrees("random setup 1436", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { y = x + 5 }
      once_a_frame { y = x }
      repeat(3) do
        z -= 4
        m = (m * 3 + y) % 100_003
      end
      x += 5
      y = 8
      repeat(1) { m = (m * 3 + y) % 100_003 }
      repeat(1) { m = (m * 3 + y) % 100_003 }
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: a number a frame block changed at a wait.
  def test_random_setup_909
    agrees("random setup 909", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x = x + 4 }
      once_a_frame { x += 6 }
      z += 8
      repeat(3) { m = (m * 3 + z + x) % 100_003 }
      x = 2
      repeat(1) { m = (m * 3 + x + y * 5) % 100_003 }
      repeat(1) { m = (m * 3 + x + y * 5) % 100_003 }
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: a number a frame block changed at a wait.
  def test_random_setup_793
    agrees("random setup 793", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x -= 4 }
      x += 7
      x += 1
      repeat(2) { m = (m * 3 + z + x) % 100_003 }
      x -= 1
      z += 7
      func(:fin) { m = (m * 3 + x) % 100_003 }
      call :fin
      func(:fin2) { m = (m * 3 + x) % 100_003 }
      call :fin2
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: a number a frame block changed at a wait.
  def test_random_setup_1888
    agrees("random setup 1888", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x = y }
      repeat(v) { m = (m * 3 + z + x) % 100_003 }
      2.times { x = 7 }
      func(:f1) { x -= 8 }
      call :f1
      repeat(1) { m = (m * 3 + x + y * 5) % 100_003 }
      repeat(1) { m = (m * 3 + x + y * 5) % 100_003 }
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: a number a frame block changed at a wait.
  def test_random_setup_2723
    agrees("random setup 2723", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x = y + 5 }
      x -= 6
      repeat(3) { y += 2 }
      x = x
      x = 5
      repeat(1) { m = (m * 3 + z + x) % 100_003 }
      x -= 4
      repeat(1) { m = (m * 3 + z + x) % 100_003 }
      repeat(1) { m = (m * 3 + z + x) % 100_003 }
      game_loop do
        x += 1
        out = m
      end
    end
  end

  def test_a_flag_the_block_reads_set_after_a_wait
    agrees("a flag set after the wait", reads: %i[m]) do
      x = 1
      going = false
      once_a_frame { x += 1 if going }
      wait_vblank
      going = true
      m = x
      game_loop do
        m += 0
      end
    end
  end

  def test_a_symbol_the_block_reads_set_after_a_wait
    agrees("a Symbol set after the wait", reads: %i[m]) do
      x = 1
      mode = :off
      once_a_frame { x += 1 if mode == :on }
      wait_vblank
      mode = :on
      m = x
      game_loop do
        m += 0
      end
    end
  end

  def test_a_fraction_the_block_reads_set_after_a_wait
    agrees("a fraction set after the wait", reads: %i[m]) do
      x = 1
      x = 1.0
      step = 0.5
      once_a_frame { x += step }
      wait_vblank
      step = 100.0
      m = x
      game_loop do
        m += 0
      end
    end
  end

  def test_a_nil_the_block_reads_set_after_a_wait
    agrees("nil given a number after the wait", reads: %i[m]) do
      x = 1
      n = nil
      once_a_frame { x += 1 if n }
      wait_vblank
      n = 5
      m = x
      game_loop do
        m += 0
      end
    end
  end

  def test_a_var_flag_the_block_reads_set_after_a_wait
    agrees("a var flag set after the wait", reads: %i[m]) do
      x = 1
      going = var(:going, false)
      once_a_frame { x += 1 if going }
      wait_vblank
      going = true
      m = x
      game_loop do
        m += 0
      end
    end
  end

  def test_a_var_symbol_the_block_reads_set_after_a_wait
    agrees("a var Symbol set after the wait", reads: %i[m]) do
      x = 1
      mode = var(:mode, :off)
      once_a_frame { x += 1 if mode == :on }
      wait_vblank
      mode = :on
      m = x
      game_loop do
        m += 0
      end
    end
  end

  def test_a_flag_a_routine_of_the_block_reads_set_after_a_wait
    agrees("a flag a func reads", reads: %i[m]) do
      x = 1
      going = false
      func(:step) { x += 1 if going }
      once_a_frame { call :step }
      wait_vblank
      going = true
      m = x
      game_loop do
        m += 0
      end
    end
  end

  def test_a_field_the_block_reads_changed_after_a_wait
    refused("a field changed after the wait", "after a wait") do
      x = 1
      s = AnswerFrameMover.new
      once_a_frame { x += s.at }
      wait_vblank
      s.move
      m = x
      game_loop do
        m += 0
      end
    end
  end

  def test_an_instance_variable_the_block_reads_set_after_a_wait
    refused("@step set after the wait", "after a wait") do
      x = 1
      @step = 1
      once_a_frame { x += @step }
      wait_vblank
      @step = 100
      m = x
      game_loop do
        m += 0
      end
    end
  end

  def test_an_item_the_block_reads_set_after_a_wait
    refused("an item set after the wait", "after a wait") do
      x = 1
      a = [1, 2]
      once_a_frame { x += a[0] }
      wait_vblank
      a[0] = 100
      m = x
      game_loop do
        m += 0
      end
    end
  end

  def test_a_field_changed_after_a_wait_that_no_block_reads
    agrees("a field the loop alone reads", reads: %i[m]) do
      s = AnswerFrameMover.new
      a = [1, 2]
      x = 1
      once_a_frame { x += 1 }
      wait_vblank
      s.move
      a[0] = 100
      m = s.at + a[0] + x
      game_loop do
        m += 0
      end
    end
  end

  def test_a_field_the_block_reads_changed_before_the_wait
    agrees("a field changed before the wait", reads: %i[m]) do
      s = AnswerFrameMover.new
      x = 1
      once_a_frame { x += s.at }
      s.move
      wait_vblank
      m = x
      game_loop do
        m += 0
      end
    end
  end

  def test_a_block_declared_below_a_wait
    agrees("a block below the wait", reads: %i[k m]) do
      x = 1
      wait_vblank
      once_a_frame { x += 1 }
      k = x
      wait_vblank
      m = x
      game_loop do
        k += 0
        m += 0
      end
    end
  end

  def test_a_test_in_a_sum_of_a_flag_the_block_writes
    refused("10 + (b ? 7 : 2) after two waits", "A test on a value the game works out") do
      b = false
      once_a_frame { b = !b }
      wait_vblank
      wait_vblank
      k = 10 + (b ? 7 : 2)
      game_loop do
        k += 0
      end
    end
  end

  def test_a_test_after_a_wait_names_the_line_of_the_block
    block = __LINE__ + 3
    refused("an if after a wait", "test_plain_ruby_answers_setup_waits.rb:#{block} writes `x`") do
      x = 1
      once_a_frame { x += 1 }
      wait_vblank
      if x > 1
        x = 0
      end
      game_loop do
        x += 0
      end
    end
  end

  def test_a_change_after_a_wait_names_the_line_of_the_block
    block = __LINE__ + 4
    refused("an item set after the wait", "block uses `a[0]` at test_plain_ruby_answers_setup_waits.rb:#{block}") do
      a = [1, 2]
      x = 1
      once_a_frame { x += a[0] }
      wait_vblank
      a[0] = 100
      game_loop do
        x += 0
      end
    end
  end

  def test_a_local_given_another_value_twice_after_waits
    agrees("a flag set and cleared between waits", reads: %i[m]) do
      x = 1
      going = false
      once_a_frame { x += 10 if going }
      wait_vblank
      going = true
      wait_vblank
      going = false
      wait_vblank
      m = x
      game_loop do
        m += 0
      end
    end
  end

  def test_a_colour_set_again_after_a_wait_that_no_block_reads
    agrees("a colour given again after the wait", reads: %i[k]) do
      screen :bitmap
      x = 1
      c = :red
      once_a_frame { x += 1 }
      wait_vblank
      clear_screen c
      c = :blue
      draw_rect_at 0, 0, 4, 4, c
      k = x
      game_loop do
        k += 0
      end
    end
  end

  def test_a_test_behind_a_sum_of_a_flag_the_block_writes
    refused("(m * 3 + (b ? 7 : 2)) after a wait", "A test on a value the game works out") do
      b = false
      m = 1
      once_a_frame { b = false }
      wait_vblank
      m = (m * 3 + (b ? 7 : 2)) % 100_003
      game_loop do
        m += 0
      end
    end
  end

  def test_an_item_the_block_writes_set_after_a_wait
    refused("an item the block adds to, added to after the wait", "after a wait") do
      a = [1, 2]
      x = 0
      once_a_frame { a[0] += 1 }
      wait_vblank
      a[0] += 6
      wait_vblank
      x = a[0] + 7
      k = x
      game_loop do
        k += 0
      end
    end
  end

  def test_a_field_the_block_writes_beside_one_it_reads
    agrees("o.at moved by the block, and never set", reads: %i[k]) do
      o = AnswerFrameMover.new
      once_a_frame { o.move }
      wait_vblank
      wait_vblank
      k = 1
      game_loop do
        k += 0
      end
    end
  end

  def test_a_field_the_block_does_not_read_set_after_a_wait
    agrees("ship.lives set after the block moved ship.x", reads: %i[k]) do
      ship = AnswerFrameShip.new(1, 3)
      once_a_frame { ship.x += 1 }
      3.times { wait_vblank }
      ship.lives = 5
      k = ship.lives
      game_loop do
        k += 0
      end
    end
  end

  def test_a_field_a_method_of_the_block_does_not_read_set_after_a_wait
    agrees("clock.start after the block ticked it", reads: %i[k]) do
      clock = AnswerFrameClock.new
      once_a_frame { clock.tick }
      wait_vblank
      clock.start
      k = 0
      k = clock.lives
      game_loop do
        k += 0
      end
    end
  end

  def test_an_item_the_block_does_not_read_set_after_a_wait
    agrees("a[2] set after the block added to a[0]", reads: %i[k]) do
      a = [0, 1, 2]
      once_a_frame { a[0] += 1 }
      wait_vblank
      a[2] = 9
      k = a[2]
      game_loop do
        k += 0
      end
    end
  end

  def test_a_key_the_block_does_not_read_set_after_a_wait
    agrees("h[:lives] set after the block read h[:blink]", reads: %i[k]) do
      h = { blink: 1, lives: 3 }
      n = 0
      once_a_frame { n += h[:blink] }
      wait_vblank
      h[:lives] = 4
      k = h[:lives]
      game_loop do
        k += 0
      end
    end
  end

  def test_a_field_a_block_only_sets_set_after_a_wait_is_refused
    refused("ship.x set after the block set it", "`ship.x` used above the loop") do
      ship = AnswerFrameShip.new(1, 3)
      g = 0
      out = 0
      once_a_frame do
        g += 1
        ship.x = 7 if g == 1
      end
      wait_vblank
      ship.x = 100
      game_loop { out = g }
    end
  end

  def test_an_item_a_block_only_sets_set_after_a_wait_is_refused
    refused("a[0] set after the block set it", "A change to `a[0]` after a wait") do
      a = [1, 2]
      g = 0
      out = 0
      once_a_frame do
        g += 1
        a[0] = 7 if g == 1
      end
      wait_vblank
      a[0] = 100
      game_loop { out = g }
    end
  end

  def test_a_field_a_block_sets_through_a_method_set_after_a_wait_is_refused
    refused("@ticks set after the block reset it", "`@ticks` is used here, above the loop, after the console changes it") do
      w = AnswerFrameClock.new
      g = 0
      out = 0
      once_a_frame do
        g += 1
        w.reset if g == 1
      end
      wait_vblank
      w.tick
      game_loop { out = g }
    end
  end

  def test_an_item_a_block_only_sets_leaves_the_other_items_to_the_setting_up
    agrees("a[1] set after the block set a[0]", reads: %i[out]) do
      a = [1, 2]
      g = 0
      once_a_frame do
        g += 1
        a[0] = 7 if g == 1
      end
      wait_vblank
      a[1] = 100
      out = 0
      game_loop { out = a[0] + a[1] }
    end
  end

  def test_a_change_on_the_waits_own_line_names_a_line_of_the_game
    line = __LINE__ + 5
    refused("a[0] set on the line of the wait", "rb:#{line}: A change to `a[0]` after a wait") do
      a = [1]
      x = 0
      once_a_frame { x += a[0] }
      wait_vblank; a[0] = 2; game_loop { x += 0 }
    end
  end

  def test_a_field_the_block_reads_set_after_a_wait_names_the_line
    line = __LINE__ + 7
    refused("ship.x set after the block read it", "rb:#{line}: A change to `ship.x` after a wait") do
      ship = AnswerFrameShip.new(1, 3)
      n = 0
      once_a_frame { n += ship.x }
      wait_vblank
      ship.lives = 4
      ship.x = 7
      game_loop do
        n += 0
      end
    end
  end

  def test_an_item_picked_by_the_game_stands_for_the_whole_array
    refused("a[2] set after the block read a[i]", "A change to `a[2]` after a wait") do
      a = [0, 1, 2]
      i = var(:i, 0)
      n = 0
      once_a_frame { n += a[i] }
      wait_vblank
      a[2] = 9
      game_loop do
        n += 0
      end
    end
  end

  def test_an_array_the_block_walks_stands_for_each_item
    refused("a[2] set after the block summed a", "A change to `a[2]` after a wait") do
      a = [0, 1, 2]
      n = 0
      once_a_frame { n += a.sum }
      wait_vblank
      a[2] = 9
      game_loop do
        n += 0
      end
    end
  end

  def test_a_struct_the_block_compares_stands_for_every_field
    refused("ship.lives set after the block compared the ship", "A change to `ship.lives` after a wait") do
      ship = AnswerFrameShip.new(1, 3)
      other = AnswerFrameShip.new(1, 3)
      n = 0
      once_a_frame { n += 1 if ship == other }
      wait_vblank
      ship.lives = 5
      game_loop do
        n += 0
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_766
    agrees("random setup 766", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x = 9 }
      wait_vblank
      wait_vblank
      z -= 1
      m = (m * 3 + x) % 100_003
      m = (m * 3 + x) % 100_003
      game_loop do
        out += 0
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_1597
    agrees("random setup 1597", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { y = x + 8 }
      y = x + 4
      wait_vblank
      wait_vblank
      m = (m * 3 + y) % 100_003
      m = (m * 3 + y) % 100_003
      game_loop do
        x += 1
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_2329
    agrees("random setup 2329", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { z = 8 }
      x = x
      wait_vblank
      z += 4
      x += 4
      m = (m * 3 + z + x) % 100_003
      m = (m * 3 + z + x) % 100_003
      game_loop do
        x += 1
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_2129
    agrees("random setup 2129", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x = y + 2 }
      repeat(2) { z = 7 }
      x = y + 4
      wait_vblank
      m = (m * 3 + x) % 100_003
      m = (m * 3 + x) % 100_003
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_1915
    agrees("random setup 1915", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x = z + 5 }
      y -= 8
      repeat(v) { wait_vblank }
      y = z + 5
      m = (m * 3 + x) % 100_003
      m = (m * 3 + x) % 100_003
      game_loop do
        x += 1
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_6
    agrees("random setup 6", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x -= 2 }
      z = y
      repeat(v) do
        z -= 6
        wait_vblank
      end
      y = x + 9
      m = (m * 3 + y) % 100_003
      m = (m * 3 + y) % 100_003
      game_loop do
        out += 0
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_355
    agrees("random setup 355", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x += 6 }
      x = 9
      repeat(v) { wait_vblank }
      x += 3
      m = (m * 3 + x + y * 5) % 100_003
      m = (m * 3 + x + y * 5) % 100_003
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_2184
    agrees("random setup 2184", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { y = x + 7 }
      z = 9
      repeat(v) { wait_vblank }
      wait_vblank
      x = x
      m = (m * 3 + y) % 100_003
      m = (m * 3 + y) % 100_003
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_2948
    agrees("random setup 2948", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { z += 2 }
      x = x + 9
      wait_vblank
      x = z
      repeat(1) { m = (m * 3 + x) % 100_003 }
      repeat(1) { m = (m * 3 + x) % 100_003 }
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_824
    agrees("random setup 824", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { y = x }
      x = z + 5
      wait_vblank
      z += 2
      x += 4
      z = y + 7
      m = (m * 3 + z + x) % 100_003
      m = (m * 3 + z + x) % 100_003
      game_loop do
        x += 1
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_2812
    agrees("random setup 2812", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x = x + 6 }
      wait_vblank
      wait_vblank
      draw_number x, 0, 0, :white
      m = (m * 3 + z + x) % 100_003
      m = (m * 3 + z + x) % 100_003
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_2705
    agrees("random setup 2705", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x = y + 2 }
      wait_vblank
      m = (m * 3 + x) % 100_003
      z = x
      wait_vblank
      wait_vblank
      m = (m * 3 + x) % 100_003
      m = (m * 3 + x) % 100_003
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_402
    agrees("random setup 402", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { y = x + 2 }
      z += 7
      x += 5
      repeat(3) do
        z = x
        wait_vblank
      end
      wait_vblank
      v += 1
      m = (m * 3 + y) % 100_003
      m = (m * 3 + y) % 100_003
      game_loop do
        out += 0
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_1082
    agrees("random setup 1082", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { y = x }
      repeat(v) do
        x = x
        x = 1
      end
      z = x + 1
      wait_vblank
      m = (m * 3 + z + x) % 100_003
      m = (m * 3 + y) % 100_003
      m = (m * 3 + y) % 100_003
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_1546
    agrees("random setup 1546", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x += 2 }
      x -= 9
      repeat(v) { wait_vblank }
      x = x + 2
      z += 8
      wait_vblank
      m = (m * 3 + x + y * 5) % 100_003
      m = (m * 3 + x + y * 5) % 100_003
      game_loop do
        x += 1
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_2790
    agrees("random setup 2790", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { y = x }
      x = 3
      x = y
      m = (m * 3 + y) % 100_003
      repeat(2) do
        x += 3
        wait_vblank
      end
      z -= 4
      m = (m * 3 + y) % 100_003
      m = (m * 3 + y) % 100_003
      game_loop do
        x += 1
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_1265
    agrees("random setup 1265", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x -= 7 }
      y += 4
      z = x
      wait_vblank
      func(:fin) { m = (m * 3 + x) % 100_003 }
      call :fin
      func(:fin2) { m = (m * 3 + x) % 100_003 }
      call :fin2
      game_loop do
        out += 0
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_2403
    agrees("random setup 2403", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x = y }
      v += 1
      repeat(v) do
        z = x + 7
        m = (m * 3 + x) % 100_003
      end
      wait_vblank
      x = x
      m = (m * 3 + z + x) % 100_003
      m = (m * 3 + z + x) % 100_003
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_1352
    agrees("random setup 1352", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { y = 6 }
      wait_vblank
      m = (m * 3 + z + x) % 100_003
      z += 9
      2.times { z = x + 6 }
      x = x + 2
      m = (m * 3 + y) % 100_003
      m = (m * 3 + y) % 100_003
      game_loop do
        out += 0
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_2417
    agrees("random setup 2417", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x += 4 }
      x = x + 5
      wait_vblank
      x += 5
      repeat(2) do
        x = y + 1
        wait_vblank
      end
      y += 5
      y += 3
      m = (m * 3 + x) % 100_003
      m = (m * 3 + x) % 100_003
      game_loop do
        x += 1
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_229
    agrees("random setup 229", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { z += 9 }
      wait_vblank
      m = (m * 3 + z + x) % 100_003
      x = z + 9
      repeat(1) { m = (m * 3 + z + x) % 100_003 }
      repeat(1) { m = (m * 3 + z + x) % 100_003 }
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_2809
    agrees("random setup 2809", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x += 1 }
      x += 3
      repeat(v) { wait_vblank }
      func(:f1) { y = y }
      call :f1
      x += 8
      m = (m * 3 + x + y * 5) % 100_003
      m = (m * 3 + x + y * 5) % 100_003
      game_loop do
        x = 0
        out = m
      end
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_572
    agrees("random setup 572", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x = x + 6 }
      x = z + 2
      z = x + 3
      2.times { x = x }
      x = x + 5
      repeat(v) do
        z += 1
        wait_vblank
      end
      m = (m * 3 + x) % 100_003
      m = (m * 3 + x) % 100_003
      game_loop do
        x += 1
        out = m
      end
    end
  end

  def test_a_field_a_block_counts_set_after_a_wait_is_refused
    refused("@ticks put after the block counted it", "A change to `w.ticks` after a wait") do
      w = AnswerFrameClock.new
      out = 0
      once_a_frame { w.tick }
      wait_vblank
      w.put(5)
      game_loop { out = w.ticks }
    end
  end

  def test_a_field_a_block_counts_set_between_two_waits_by_a_method_is_refused
    refused("@ticks put between two waits", "A change to `w.ticks` after a wait") do
      w = AnswerFrameClock.new
      out = 0
      once_a_frame { w.tick }
      wait_vblank
      w.put(5)
      wait_vblank
      game_loop { out = w.ticks }
    end
  end

  def test_a_field_a_block_counts_set_between_two_waits_by_its_writer_is_refused
    refused("@ticks set between two waits", "A change to `w.ticks` after a wait") do
      w = AnswerFrameClock.new
      out = 0
      once_a_frame { w.tick }
      wait_vblank
      w.ticks = 5
      wait_vblank
      game_loop { out = w.ticks }
    end
  end

  def test_a_field_a_block_counts_at_two_waits_with_nothing_setting_it_between
    agrees("two waits, no set between", reads: %i[out], passes: 3) do
      w = AnswerFrameClock.new
      out = 0
      once_a_frame { w.tick }
      wait_vblank
      wait_vblank
      game_loop { out = w.ticks }
    end
  end

  # A random setup: numbers setup and the console both change.
  def test_random_setup_124
    agrees("random setup 124", reads: %i[out], passes: 3) do
      out = 0
      screen :bitmap
      v = var(:v, 2)
      x = 1
      y = 2
      z = 3
      m = 0
      once_a_frame { x = z + 5 }
      once_a_frame { x += 1 }
      wait_vblank
      x = x
      x -= 7
      x -= 6
      repeat(1) { m = (m * 3 + x) % 100_003 }
      repeat(1) { m = (m * 3 + x) % 100_003 }
      game_loop do
        x = 0
        out = m
      end
    end
  end
end
