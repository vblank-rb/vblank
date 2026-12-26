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
  # (#read_line). Where the board starts with no face, the faces are named above the read and
  # written below it, so where it is walked no face has been put there yet.
  READS = ["a Hash of setup, with fetch", "an Array of setup", "an Array the game changes", "a field of a thing in an Array",
           "an Array that starts with no face", "a field that starts with no face"].freeze

  # The line of the board that faces +piece+ by what +read+ finds at +square+.
  private def read_line(read)
    case read
    when "a Hash of setup, with fetch" then proc { |piece, square| piece.face FACE_OF.fetch(square + 1) }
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
    when "an Array that starts with no face"
      proc do |piece, square, _, _, empty|
        face = FACE_OF.fetch(square + 1)
        piece.face empty[3 - square] if empty[3 - square] != :none
        empty[square] = face
      end
    when "a field that starts with no face"
      proc do |piece, square, _, _, _, blanks|
        face = FACE_OF.fetch(square + 1)
        piece.face blanks[3 - square].face if blanks[3 - square].face != :none
        blanks[square].face = face
      end
    end
  end

  # A board built with +read+, in a game that names +others+ Symbols that no square is given. A
  # piece can face those too where +faced+, so then each is a name `face` takes.
  private def board(read, others, faced: false)
    line = read_line(read)
    proc do
      screen :tiled
      FACE_NAMES.each { |name| image(name, "#" => :red) { "########\n" * 8 } }
      modes = (0...others).map { |at| :"mode_#{at}" }
      faces = FACE_NAMES.to_h { |name| [name, name] }.merge(faced ? modes.to_h { |name| [name, :dot] } : {})
      pieces = (0...4).map { |at| sprite :"piece_#{at}", at: [at * 12, 0], facing: faces }
      standing = %i[dot dot dot dot]
      stones = (0...4).map { Stone.new(:dot) }
      empty = %i[none none none none]
      blanks = (0...4).map { Stone.new(:none) }
      mode = :mode_0
      n = 0
      game_loop do
        n += 1
        mode = modes[n % modes.size]
        instance_exec(pieces[n % 4], n % 4, standing, stones, empty, blanks, &line) if mode != :mode_1
      end
    end
  end

  # Each name a line is built for is a test and the verb in the program, so the program's size
  # counts those names. It does not count a name that was tried and then dropped, though trying
  # it walked the verb too.
  private def size_of(read, others, faced: false) = built_program(:compiled, &board(read, others, faced: faced)).walk.count

  # The stops the program of a board built with +read+ has for a name `face` does not take.
  private def refused_name_stops(read)
    built_program(:compiled, &board(read, 30)).walk.select { |node| node.kind == :stop && node.message.include?("which it does not take") }
                                              .map { |node| node.message[/given [:\w]+/] }.uniq.sort
  end

  READS.each do |read|
    define_method(:"test_a_face_from_#{read.tr(' []', '___')}_is_built_for_its_own_names_alone") do
      assert_equal size_of(read, 3), size_of(read, 30)
    end
  end

  READS.each do |read|
    define_method(:"test_a_piece_that_can_face_more_than_#{read.tr(' []', '___')}_holds_is_built_for_what_it_holds") do
      assert_equal size_of(read, 8), size_of(read, 8, faced: true)
    end
  end

  def test_a_face_from_a_table_takes_only_the_faces_of_the_table
    assert_empty refused_name_stops("a Hash of setup, with fetch")
  end

  def test_a_board_that_starts_with_no_face_stops_for_no_name_it_cannot_hold
    assert_equal ["given :none", "given nil"], refused_name_stops("an Array that starts with no face")
  end
end
