# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part setup keeps a number in.
class OlderObjectsBall
  attr_accessor :x

  def initialize = @x = 0
end

# A class whose `new` hands back one object made before, for every caller.
class OlderObjectsSharedNew
  attr_accessor :x

  def initialize = @x = 0

  def self.shared = Thread.current[:older_objects_shared] ||= allocate.tap { |ball| ball.x = 0 }

  def self.new(*) = shared
end

# A class whose `clone` hands back the object it was asked on.
class OlderObjectsCloneSelf
  attr_accessor :x

  def initialize = @x = 0

  def self.kept = Thread.current[:older_objects_clone_self] ||= new

  def clone(*) = self
end

# A class whose own `new` makes an object, as the line's own does.
class OlderObjectsOwnNew
  attr_accessor :x

  def initialize = @x = 0

  def self.new(*) = super
end

# Which part an object a call with a block gave belongs to, when the object is older than the line (SetupParts#existed_before?).
class TestSetupPartsOlderObjects < Minitest::Test
  include RubyAnswers

  # A call given a block that returns an object an earlier local reaches did not make it on that line: it keeps the part it was
  # made in, so it is refused in words, never taken for the line's own.
  def test_a_call_with_a_block_that_gives_back_an_older_object_is_refused
    refused("older ball", /`start_over` or `keep part:` in a game where setup makes a field the game changes, of the object in `ball`/, on: :compiled) do
      balls = [OlderObjectsBall.new]
      part :play
      ball = balls.find { true }
      game_loop do
        ball.x += 1
        start_over :play if ball.x == 3
      end
    end
  end

  # An object only a method holds, made before the line that finds it. (A constant's object is frozen by the test helper, so
  # a constant would be refused for that, not for its owner.)
  def self.older_ball = Thread.current[:setup_parts_older_ball] ||= OlderObjectsBall.new

  def test_a_call_with_a_block_that_gives_back_an_object_a_methods_local_holds_is_refused
    refused("method ball", /`start_over` or `keep part:` in a game where setup makes a field the game changes, of the object in `ball`/, on: :compiled) do
      TestSetupPartsOlderObjects.older_ball
      part :play
      ball = [TestSetupPartsOlderObjects.older_ball].find { true }
      game_loop do
        ball.x += 1
        start_over :play if ball.x == 3
      end
    end
  end

  # Another statement on the call's line does not end its watch before the line is over: an older
  # object is still told older.
  def test_a_call_with_a_block_on_a_line_with_another_statement_that_gives_back_an_older_object_is_refused
    refused("older ball, shared line", /`start_over` or `keep part:` in a game where setup makes a field the game changes, of the object in `ball`/, on: :compiled) do
      balls = [OlderObjectsBall.new]
      part :play
      ball = balls.find { true }; spare = 1
      game_loop do
        ball.x += spare
        start_over :play if ball.x == 3
      end
    end
  end

  REFUSED_WORDS = /`start_over` or `keep part:` in a game where setup makes a field the game changes/

  def self.older_list = Thread.current[:setup_parts_older_list] ||= [0, 0]
  def self.older_hash = Thread.current[:setup_parts_older_hash] ||= { x: 0 }
  def self.fresh_list = [0, 0]

  # What `t` held after each of the first six passes of the game.
  private def values_by_pass(&game)
    program = built_program(:compiled, &game)
    (1..6).map { |passes| game_player.run(program, frames: passes)[:t] }
  end

  # An Array only a method holds is older than the line that finds it, as an object is.
  def test_a_call_with_a_block_that_gives_back_an_array_a_method_holds_is_refused
    refused("method list", REFUSED_WORDS, on: :compiled) do
      TestSetupPartsOlderObjects.older_list
      t = 0
      part :play
      list = [TestSetupPartsOlderObjects.older_list].find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    end
  end

  def test_a_call_with_a_block_that_gives_back_a_hash_a_method_holds_is_refused
    refused("method hash", REFUSED_WORDS, on: :compiled) do
      TestSetupPartsOlderObjects.older_hash
      t = 0
      part :play
      hash = [TestSetupPartsOlderObjects.older_hash].find { true }
      game_loop do
        hash[:x] += 1
        t = hash[:x]
        start_over :play if hash[:x] == 3
      end
    end
  end

  # A `new` that gives back an object made before did not make it on the line.
  def test_a_call_with_a_block_that_gives_back_what_an_overridden_new_hands_out_is_refused
    OlderObjectsSharedNew.shared
    refused("shared new", REFUSED_WORDS, on: :compiled) do
      t = 0
      part :play
      ball = [1].map { OlderObjectsSharedNew.new }.find { true }
      game_loop do
        ball.x += 1
        t = ball.x
        start_over :play if ball.x == 3
      end
    end
  end

  def test_a_call_with_a_block_that_gives_back_a_clone_that_is_the_object_itself_is_refused
    OlderObjectsCloneSelf.kept
    refused("clone of self", REFUSED_WORDS, on: :compiled) do
      t = 0
      part :play
      ball = [OlderObjectsCloneSelf.kept].map { |each| each.clone }.find { true }
      game_loop do
        ball.x += 1
        t = ball.x
        start_over :play if ball.x == 3
      end
    end
  end

  # Shapes that build: an object the line made is the line's, so `start_over` makes it again.
  def test_an_array_a_literal_makes_on_the_line_is_made_again_by_start_over
    assert_equal [1, 2, 3, 1, 2, 3], values_by_pass {
      t = 0
      part :play
      list = [[0, 0]].find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    }
  end

  def test_an_array_a_method_makes_fresh_on_the_line_is_made_again_by_start_over
    assert_equal [1, 2, 3, 1, 2, 3], values_by_pass {
      t = 0
      part :play
      list = [TestSetupPartsOlderObjects.fresh_list].find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    }
  end

  def test_an_object_a_new_that_calls_super_makes_is_made_again_by_start_over
    assert_equal [1, 2, 3, 1, 2, 3], values_by_pass {
      t = 0
      part :play
      ball = [1].map { OlderObjectsOwnNew.new }.find { true }
      game_loop do
        ball.x += 1
        t = ball.x
        start_over :play if ball.x == 3
      end
    }
  end
  def test_an_object_new_makes_on_the_line_is_made_again_by_start_over
    assert_equal [1, 2, 3, 1, 2, 3], values_by_pass {
      t = 0
      part :play
      ball = [1].map { OlderObjectsBall.new }.find { true }
      game_loop do
        ball.x += 1
        t = ball.x
        start_over :play if ball.x == 3
      end
    }
  end

  def test_an_object_marshal_makes_on_the_line_is_made_again_by_start_over
    assert_equal [1, 2, 3, 1, 2, 3], values_by_pass {
      t = 0
      part :play
      ball = [1].map { Marshal.load(Marshal.dump(OlderObjectsBall.new)) }.find { true }
      game_loop do
        ball.x += 1
        t = ball.x
        start_over :play if ball.x == 3
      end
    }
  end

  # The whole game on one line: the build asks about `ball` before the line is over.
  def test_a_call_with_a_block_on_one_line_with_the_whole_game_gives_back_a_shared_object_is_refused
    OlderObjectsSharedNew.shared
    refused("one line", REFUSED_WORDS, on: :compiled) do
      t = 0; part :play; ball = [1].map { OlderObjectsSharedNew.new }.find { true }; game_loop { ball.x += 1; t = ball.x; start_over :play if ball.x == 3 }
    end
  end
end
