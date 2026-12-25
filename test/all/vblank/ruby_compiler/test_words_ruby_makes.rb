# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "tmpdir"

# Words setup makes with Ruby's own methods, drawn on a tiled screen, show the same letters as the
# words written out. test_plain_ruby_answers.rb holds which words build and which are refused.
class TestWordsRubyMakes < Minitest::Test
  include RubyAnswers

  # Each game is a file it loads, which declares a module: only the main Ractor may.
  runs_on_the_main_ractor!

  # Each form: the words it shows, and the lines of setup that draw them.
  SHOWN = {
    "repeated" => ["AAAA", 'draw_text "A" * 4, 8, 8, :white'],
    "joined" => ["GO ON", 'words = %w[GO ON].join(" ")', "draw_text words, 8, 8, :white"],
    "added together" => ["GO ON", 'first = "GO"', 'draw_text first + " ON", 8, 8, :white'],
    "upcased" => ["HI", 'draw_text "hi".upcase, 8, 8, :white'],
    "padded" => ["HI....", 'draw_text "HI".ljust(6, "."), 8, 8, :white'],
    "formatted" => ["007", 'draw_text format("%03d", 7), 8, 8, :white'],
    "picked from a list" => ["TWO", "names = %w[ONE TWO]", "draw_text names[1], 8, 8, :white"],
    "made by a block" => ["A!B!", 'draw_text %w[a b].map { |name| name.upcase + "!" }.join, 8, 8, :white'],
    "of a block of setup" => ["ONE!0", 'mark = "!"', "%w[ONE].each_with_index { |w, at| draw_text w + mark + at.to_s, 8, 8, :white }"],
    "interpolated in a block of setup" => ["P1", '1.times { |at| draw_text "P#{at + 1}", 8, 8, :white }'],
    "set more than once" => ["AAA!", 'w = "A"', "w = w * 3", 'w += "!"', "draw_text w, 8, 8, :white"],
    "a field set more than once" => ["AB", '@w = "A"', '@w += "B"', "draw_text @w, 8, 8, :white"],
    "a method's" => ["AB", 'def title = "AB"', "draw_text title, 8, 8, :white"],
    "a method's, handed words" => ["HI BOB", 'def greet(name) = "HI " + name', 'draw_text greet("BOB"), 8, 8, :white'],
    "a method's of several lines" => ["BAC", "def boxed", '  w = +"B"', '  w << "A"', '  w + "C"', "end", "draw_text boxed, 8, 8, :white"],
    "made by a block of several lines" => ["A!A!B!B!", "w = %w[A B].map do |c|", '  d = c + "!"', "  d * 2", "end.join", "draw_text w, 8, 8, :white"],
    "made by Array.new" => ["AAA", 'draw_text Array.new(3) { "A" }.join, 8, 8, :white'],
    "a Struct's field" => ["ONE", 'row = TitleRow.new("ONE")', "draw_text row.title, 8, 8, :white"],
    "a Struct's field setup writes" => ["TWO", 'row = TitleRow.new("ONE")', 'row.title = "TWO"', "draw_text row.title, 8, 8, :white"],
    "added to in a loop" => ["ABBCDCD", 'w = "A"', '2.times { w += "B" }', '2.times { %w[C D].each { |c| w += c } }', "draw_text w, 8, 8, :white"],
    "set by a multiple assignment" => ["BA", 'a, b = "A", "B"', "draw_text b + a, 8, 8, :white"],
    "a method's, with defaults" => ["XY!", 'def mark(a = "X", b = a + "Y") = b + "!"', "draw_text mark, 8, 8, :white"]
  }.freeze

  # A build reads its game's file, so each file stays until the test ends.
  def setup = @folder = Dir.mktmpdir

  def teardown = FileUtils.remove_entry(@folder)

  def test_words_ruby_makes_show_the_same_letters_as_the_words_written_out
    SHOWN.each do |form, (words, *lines)|
      written = words_area(["draw_text #{words.inspect}, 8, 8, :white"])
      assert_operator written.flatten.uniq.size, :>, 1, form

      assert_equal written, words_area(lines), form
    end
  end

  # What the words' part of the screen holds once a few passes have run.
  private def words_area(lines)
    module_name = "WordsRubyMakes#{@games = (@games || 0) + 1}_#{name}"
    file = File.join(@folder, "#{module_name}.rb")
    File.write(file, <<~RUBY)
      module #{module_name}
        TitleRow = Struct.new(:title)
        GAME = proc do
          screen :tiled
          #{lines.join("\n    ")}
          game_loop do
          end
        end
      end
    RUBY
    load file
    program = built_program(&Object.const_get(module_name).const_get(:GAME))
    player = game_player.run(program, frames: 4)
    Array.new(8) { |row| Array.new(64) { |column| player.screen.pixel(8 + column, 8 + row) } }
  end
end
