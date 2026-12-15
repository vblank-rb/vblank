# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ruby_answers"
require "made_up_original"

# Blocks written inside an unpacking routine over what is fixed when the game is built: a `map`
# inside the arguments of `table`, `each` and `times` that build a list of Data objects, a Hash
# read with `fetch`, and an Array of numbers handed to `table`. The routine runs once, so Ruby
# works each block out as Ruby does and the walk reads the result.
module InlineBlocks
  Letter = Data.define(:code, :at)
  Chunk = Data.define(:chunk, :kind, :at)
  GLYPH_AT = { 1 => 10, 2 => 20, 3 => 30 }.freeze
  SIZES = { a: [2, 3], b: [4, 5] }.freeze
  NAMES = { "Test" => { a: 7, b: 8 }, "Other" => { a: 70 } }.freeze
  FONT_WIDTHS = [{ 1 => 4, 3 => 6 }, { 2 => 5 }].freeze
  COUNT = 2
  MANY = (0...100).to_a.freeze
  Piece = Data.define(:name, :at, :width, :height, :cut)
  RULE_HEIGHT = 3

  # A helper object a layout asks for sizes, as a class method of the part does.
  class Art
    attr_reader :face_width, :face_height

    def initialize(facts)
      @facts = facts
      @face_width, @face_height = SIZES.fetch(:a)
    end

    def label_box(name) = @facts.fetch(name)
    def label_width(name) = label_box(name)[2].then { |w| w.odd? ? w + 1 : w }
  end
  PLATE = { one: [1, 2, 3, 4], two: [5, 6, 8, 9] }.freeze

  class Part
    HEIGHT = 2

    # Each letter's place follows the widths before it, worked out in a block that adds to a local.
    def self.letters
      at = 0
      drawn = FONT_WIDTHS.fetch(0).select { |code, _| code.between?(0, 9) }
      drawn.map do |code, width|
        Letter.new(code: code, at: at).tap { at += width * HEIGHT }
      end
    end

    # Pieces laid out one after another, from a helper object and blocks that add to a local.
    def self.pieces
      art = Art.new(PLATE)
      at = 0
      wanted = [[:faces, 2, art.face_width, art.face_height], [:keys, 3, 4, 5]]
      strips = wanted.map do |name, count, width, height|
        Piece.new(name: name, at: at, width: width * count, height: height, cut: nil)
             .tap { |piece| at += piece.width * piece.height }
      end
      labels = PLATE.keys.map do |name|
        x, y, _, height = art.label_box(name)
        Piece.new(name: name, at: at, width: art.label_width(name), height: height, cut: [x, y])
             .tap { |piece| at += piece.width * piece.height }
      end
      rule = Piece.new(name: :rule, at: at, width: 2, height: RULE_HEIGHT, cut: [1, 2])
      strips + labels + [rule]
    end

    def self.piece(name)
      pieces.find { |piece| piece.name == name } || raise(ArgumentError, "no #{name}")
    end

    def self.places = letters.sum { |letter| letter.at + 1 }

    def initialize(builder, release, pack)
      @b = builder
      @release = release
      @pack = pack
      @rounds = 0
    end

    def map_in_table
      letters = self.class.letters
      starts = letters.map { |letter| GLYPH_AT.fetch(letter.code) }
      from = @b.table(:inline_from, starts, width: :word)
      to = @b.table(:inline_to, letters.map(&:at), width: :word)
      @pack[:out][0] = from[1]
      @pack[:out][1] = to[1]
    end

    def chunks
      jobs = [Chunk.new(chunk: 100, kind: 0, at: 0)]
      NAMES.fetch(@release, {}).each do |name, number|
        width, height = SIZES.fetch(name)
        jobs << Chunk.new(chunk: number, kind: 1, at: width * height)
      end
      COUNT.times { |n| jobs << Chunk.new(chunk: 200 + n, kind: 2, at: n) }
      jobs
    end

    def columns_of_chunks
      jobs = chunks
      columns = Chunk.members.to_h do |field|
        values = jobs.map { |job| job.to_h.fetch(field) }
        [field, @b.table(:"inline_job_#{field}", values, width: :word)]
      end
      @pack[:out][2] = columns[:chunk][2]
      @pack[:out][3] = columns[:at][3]
      @pack[:out][4] = jobs.length
    end

    # The part's own field changes after it is made, so its object is kept in variables and its
    # `@release` is a field of those, which the release's table is still read by.
    def counted_chunks
      @rounds += 1
      jobs = chunks
      @pack[:out][0] = jobs.length + @rounds
      @pack[:out][1] = jobs[1].chunk
    end

    def widths_by_code
      widths = self.class.letters.to_h { |letter| [letter.code, letter.at] }
      (0..3).map { |code| widths.fetch(code, 0) }
    end

    def many_in_table
      doubled = @b.table(:inline_doubled, MANY.map { |n| n * 2 }, width: :word)
      @pack[:out][0] = doubled[99]
      @pack[:out][1] = doubled[1]
    end

    def pieces_by_name
      @pack[:out][5] = self.class.piece(:rule).at
      @pack[:out][6] = self.class.piece(:two).width
    end

    def table_of_a_method
      @widths = @b.table(:inline_widths, widths_by_code, width: :byte)
      @pack[:out][5] = @widths[3]
    end

    def tables_of_hash_parts
      FONT_WIDTHS.each_with_index do |widths, n|
        codes = @b.table(:"inline_font_#{n}_code", widths.keys, width: :half)
        sizes = @b.table(:"inline_font_#{n}_width", widths.values, width: :byte)
        places = widths.keys.map { |code| GLYPH_AT.fetch(code) }
        starts = @b.table(:"inline_font_#{n}_at", places, width: :word)
        @pack[:out][6 + n] = codes[widths.length - 1] + sizes[0] + starts[0]
      end
    end
  end
end

class TestUnpackingInlineBlocks < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  def test_a_map_inside_table_over_fixed_values
    assert_equal [30, 8], routine_gives(2, :map_in_table)
  end

  def test_each_and_times_that_build_a_list_of_data_objects
    assert_equal [8, 0, 5], routine_gives(3, :columns_of_chunks, first: 2)
  end

  def test_a_table_read_by_the_release_in_an_object_the_part_changes
    assert_equal [6, 7], routine_gives(2, :counted_chunks)
  end

  def test_a_map_of_more_items_than_a_game_walks_each_round_of_handed_to_table
    assert_equal [198, 2], routine_gives(2, :many_in_table)
  end

  def test_pieces_laid_out_from_a_helper_object_and_blocks_that_add_to_a_local
    assert_equal [160, 8], routine_gives(2, :pieces_by_name, first: 5)
  end

  def test_an_array_a_method_works_out_handed_to_table
    assert_equal [8], routine_gives(1, :table_of_a_method, first: 5)
  end

  def test_keys_values_and_a_map_of_a_constant_hash_handed_to_table
    assert_equal [3 + 4 + 10, 2 + 5 + 20], routine_gives(2, :tables_of_hash_parts, first: 6)
  end

  private

  # What the routine's run of +part_method+ leaves in `out`: +count+ numbers from +first+.
  def routine_gives(count, part_method, first: 0)
    Dir.mktmpdir do |folder|
      from = original(folder)
      player = played_game(2, :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 8, width: :word, signed: false
          slots.numbers :spare, count: InlineBlocks::Part.places, width: :byte, signed: false
          slots.fill_from_copy do |_copy, given, release|
            part = InlineBlocks::Part.new(self, release, given)
            case part_method
            when :map_in_table then part.map_in_table
            when :columns_of_chunks then part.columns_of_chunks
            when :counted_chunks then part.counted_chunks
            when :table_of_a_method then part.table_of_a_method
            when :pieces_by_name then part.pieces_by_name
            when :many_in_table then part.many_in_table
            else part.tables_of_hash_parts
            end
          end
        end
        out = table :out, pack[:out]
        n0 = n1 = n2 = n3 = n4 = n5 = n6 = n7 = 0
        game_loop do
          n0 = out[0]
          n1 = out[1]
          n2 = out[2]
          n3 = out[3]
          n4 = out[4]
          n5 = out[5]
          n6 = out[6]
          n7 = out[7]
        end
      end
      %i[n0 n1 n2 n3 n4 n5 n6 n7].map { |name| player[name] }[first, count]
    end
  end
end
