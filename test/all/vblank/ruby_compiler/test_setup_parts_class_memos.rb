# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "open3"
require "tmpdir"

# A ball setup makes, for the line that checks who made it.
class ClassMemosBall
  attr_accessor :x

  def initialize = @x = 0
end

ClassMemosPoint = Struct.new(:x)

# Makes a Struct of its own, and asks a class for the one it keeps.
class ClassMemosPlayer
  attr_reader :own, :shared

  def initialize
    @own = ClassMemosPoint.new(0)
    @shared = ClassMemos.point
  end
end

# A class that keeps a ball, a Struct and a list in itself, made when first asked for.
class ClassMemos
  def self.list = (@list ||= [0, 0])

  def self.ball = (@ball ||= ClassMemosBall.new)

  def self.point = (@point ||= ClassMemosPoint.new(0))

  def self.forget
    @list = @ball = @point = nil
  end
end

# An object or list a class made when a line first asked for it is that line's, and one it held
# before the line is older (SetupParts#older_than_line?).
class TestSetupPartsClassMemos < Minitest::Test
  include RubyAnswers

  # A class's instance variables belong to the Ractor that made the class.
  runs_on_the_main_ractor!

  REFUSED_WORDS = /`start_over` or `keep part:` in a game where setup makes a field the game changes/

  def setup = ClassMemos.forget

  def teardown = ClassMemos.forget

  # What `t` held after each of the first six passes of the game.
  private def values_by_pass(&game)
    program = built_program(:compiled, &game)
    (1..6).map { |passes| game_player.run(program, frames: passes)[:t] }
  end

  def test_an_object_a_class_makes_when_first_asked_on_the_line_is_made_again_by_start_over
    assert_equal [1, 2, 3, 1, 2, 3], values_by_pass {
      t = 0
      part :play
      ball = [ClassMemos.ball].find { true }
      game_loop do
        ball.x += 1
        t = ball.x
        start_over :play if ball.x == 3
      end
    }
  end

  def test_a_list_a_class_makes_when_first_asked_on_the_line_is_made_again_by_start_over
    assert_equal [1, 2, 3, 1, 2, 3], values_by_pass {
      t = 0
      part :play
      list = [ClassMemos.list].find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    }
  end

  def test_a_struct_an_object_makes_for_itself_is_made_again_by_start_over
    assert_equal [1, 2, 3, 1, 2, 3], values_by_pass {
      t = 0
      part :play
      player = ClassMemosPlayer.new
      game_loop do
        player.own.x += 1
        t = player.own.x
        start_over :play if player.own.x == 3
      end
    }
  end

  # Ruby makes the player again, and the class hands it the same Struct with the number the game
  # left in it.
  def test_a_struct_a_class_keeps_and_an_object_holds_is_refused
    refused("class Struct", /where setup makes a field the game changes \(`x`\)/, on: :compiled) do
      part :play
      player = ClassMemosPlayer.new
      game_loop do
        player.shared.x += 1
        start_over :play if player.shared.x == 3
      end
    end
  end

  # The same object, in an Array: Ruby would put what the class keeps in the Array it makes again.
  def test_an_object_a_class_keeps_and_an_array_holds_is_refused
    { "Struct" => ["ClassMemosPoint", -> { [ClassMemosPoint.new(0), ClassMemos.point] }],
      "object" => ["ClassMemosBall", -> { [ClassMemosBall.new, ClassMemos.ball] }] }.each do |name, (kind, make)|
      ClassMemos.forget
      refused(name, /`@?x`\).*keep the object in one local of the game block, `thing = #{kind}\.new\(\.\.\.\)`/m, on: :compiled) do
        part :play
        list = make.call
        game_loop do
          list[1].x += 1
          start_over :play if list[1].x == 3
        end
      end
    end
  end

  # What the words of the last refusal say to write.
  def test_a_struct_one_local_holds_and_an_array_uses_is_made_again_by_start_over
    assert_equal [1, 2, 3, 1, 2, 3], values_by_pass {
      t = 0
      part :play
      thing = ClassMemosPoint.new(0)
      list = [ClassMemosPoint.new(0), thing]
      game_loop do
        list[1].x += 1
        t = list[1].x
        start_over :play if list[1].x == 3
      end
    }
  end

  # Ruby names the file of a constant as the command line does: `game.rb`, with no folder.
  def test_a_struct_a_class_keeps_is_refused_in_a_game_run_from_its_own_folder
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, "game.rb"), <<~GAME)
        require "vblank"
        Point = Struct.new(:x)
        class Memo
          def self.point = (@point ||= Point.new(0))
        end
        class Player
          attr_reader :shared
          def initialize = @shared = Memo.point
        end
        VBlank.game("MEMO", consoles: %i[gba]) do
          screen :bitmap
          part :play
          player = Player.new
          game_loop do
            player.shared.x += 1
            start_over :play if player.shared.x == 3
          end
        end.program
      GAME
      output, status = Open3.capture2e(RbConfig.ruby, "-I", VBlank.root.join("lib").to_s, "game.rb", chdir: folder)
      refute_predicate status, :success?
      assert_match REFUSED_WORDS, output
    end
  end

  # Asked for before the line, the class held the list already, so the line did not make it.
  def test_a_list_a_class_held_before_the_line_is_refused
    refused("class list", /#{REFUSED_WORDS}.*make the object with `list = \[\.\.\.\]`/m, on: :compiled) do
      ClassMemos.list
      t = 0
      part :play
      list = [ClassMemos.list].find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    end
  end
end
