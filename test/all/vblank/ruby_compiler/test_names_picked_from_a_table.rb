# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# What a verb is built with when the name it is given is read from a table or an Array of the
# game's: the names that can be there, however many other Symbols the game has. A small board
# whose pieces are sprites picked by number, faced by what stands on their squares.
class TestNamesPickedFromATable < Minitest::Test
  include RubyAnswers

  FACE_OF = { 1 => :dot, 2 => :ring, 3 => :cross, 4 => :box }.freeze
  FACE_NAMES = FACE_OF.values.freeze
  Stone = Struct.new(:face)

  # Each way a face reaches `face` with no variable of the game's between, as the walk meets it
  # (#read_line).
  READS = ["a Hash of setup, with fetch", "a Hash of setup, with []", "an Array of setup", "an Array the game changes",
           "a field of a thing in an Array"].freeze

  # The line of the board that faces +piece+ by what +read+ finds at +square+.
  private def read_line(read)
    case read
    when "a Hash of setup, with fetch" then proc { |piece, square| piece.face FACE_OF.fetch(square + 1) }
    when "a Hash of setup, with []" then proc { |piece, square| piece.face FACE_OF[square + 1] }
    when "an Array of setup" then proc { |piece, square| piece.face FACE_NAMES[square] }
    when "an Array the game changes"
      proc do |piece, square, standing|
        standing[square] = FACE_NAMES[square]
        piece.face standing[3 - square]
      end
    when "a field of a thing in an Array"
      proc do |piece, square, _, stones|
        stones[square].face = FACE_NAMES[square]
        piece.face stones[3 - square].face
      end
    end
  end

  # A board built with +read+, in a game that names +others+ Symbols that are no face.
  private def board(read, others)
    line = read_line(read)
    proc do
      screen :tiled
      FACE_NAMES.each { |name| image(name, "#" => :red) { "########\n" * 8 } }
      pieces = (0...4).map { |at| sprite :"piece_#{at}", at: [at * 12, 0], facing: FACE_NAMES.to_h { |name| [name, name] } }
      modes = (0...others).map { |at| :"mode_#{at}" }
      standing = %i[dot dot dot dot]
      stones = (0...4).map { Stone.new(:dot) }
      mode = :mode_0
      n = 0
      game_loop do
        n += 1
        mode = modes[n % modes.size]
        instance_exec(pieces[n % 4], n % 4, standing, stones, &line) if mode != :mode_1
      end
    end
  end

  # Each name a line is built for is a test and the verb in the program, so the program's size is
  # the work the names cost.
  private def size_of(read, others) = built_program(:compiled, &board(read, others)).walk.count

  READS.each do |read|
    define_method(:"test_a_face_from_#{read.tr(' []', '___')}_is_built_for_its_own_names_alone") do
      assert_equal size_of(read, 3), size_of(read, 30)
    end
  end

  def test_a_face_from_a_table_takes_only_the_faces_of_the_table
    program = built_program(:compiled, &board("a Hash of setup, with fetch", 30))

    assert_equal 0, program.walk.count { |node| node.kind == :stop && node.message.include?("which it does not take") }
  end
end
