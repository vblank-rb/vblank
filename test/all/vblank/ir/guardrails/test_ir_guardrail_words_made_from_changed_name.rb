# frozen_string_literal: true

require "test_helper"

# Words a method of a scene class makes from its own field, which play changes.
class MadeWordsScene < VBlank::Scene
  def initialize
    @score = 0
    draw_text label, 0, 0, :white
  end

  def label = "S #{@score}"
  def update = (@score += 1)
end

# Methods of the game's that read a field play writes, each in a form the line cannot follow.
class MadeWordsBoat
  attr_accessor :score

  def initialize = (@score = 0)
  def padded = "S#{@score}".rjust(4)
  def joined = ["S", @score].join
  def remembered = (@remembered ||= "S#{@score}")
  def titled = padded + "!"
  def asked = "S#{score}".chomp
  def fixed = "B".rjust(3)
end

MadeWordsRow = Struct.new(:score) do
  def label = "S#{score}".rjust(4)
  def title = self.score.to_s.center(5)
  def still = "Q".rjust(2)
end

# `draw_text` in setup shows a String as Ruby holds it. Where setup made the String on an earlier
# line, or in a method, from a number that the game changes, the build warns of it.
class TestIRGuardrailWordsMadeFromChangedName < Minitest::Test
  VBlank::Testing::InRactors.share_constants(self)

  WARNING = /line (\d+) can make these words from `(\w+)`, which the game changes/
  METHOD_WARNING = /`(\w+)` reads `(@?\w+)`, which the game changes/

  HANDED_WARNING = /:(\d+): this line hands `(\w+)` a value from `(\S+)`, which the game changes/
  BLOCK_WARNING = /:(\d+): this block goes over `(\S+)`, which the game changes/

  # The line of this file that ends with +mark+.
  private def line_marked(mark) = (File.readlines(__FILE__).index { |line| line.rstrip.end_with?(mark) } + 1).to_s

  # What the build of +game+ prints.
  private def said(&game)
    out = StringIO.new
    VBlank.game("MADEWORDS", consoles: %i[gba], &game).build_rom(console: :gba, out: out, err: out, profile: false)
    out.string.gsub(/\s+/, " ")
  end

  def test_words_made_on_an_earlier_line_from_a_changed_number_are_warned_of
    text = said do
      screen :tiled
      score = 0
      label = "S #{score}"
      draw_text label, 0, 0, :white
      game_loop { score += 1 }
    end

    assert_equal "score", text[WARNING, 2]
    assert_match(/write it in the `draw_text` call/, text)
  end

  def test_words_added_to_a_changed_number_on_an_earlier_line_are_warned_of
    text = said do
      screen :tiled
      score = 0
      w = +"S "
      w += score.to_s
      draw_text w, 0, 0, :white
      game_loop { score += 1 }
    end

    assert_equal "score", text[WARNING, 2]
  end

  def test_words_put_into_the_call_s_words_are_warned_of
    text = said do
      screen :tiled
      score = 0
      label = "S #{score}"
      draw_text "X #{label}", 0, 0, :white
      game_loop { score += 1 }
    end

    assert_equal "score", text[WARNING, 2]
  end

  def test_nothing_is_warned_where_the_call_writes_the_number_or_the_game_keeps_it
    written = said do
      screen :tiled
      score = 0
      draw_text "S #{score}", 0, 0, :white
      game_loop { score += 1 }
    end
    kept = said do
      screen :tiled
      level = 1
      score = 0
      label = "L #{level}"
      draw_text label, 0, 0, :white
      game_loop { score += 1 }
    end

    refute_match WARNING, written
    refute_match WARNING, kept
  end

  # A game written inside a method, with words made from that method's own local: play cannot
  # change what a line outside the game made.
  def test_words_made_outside_the_game_are_drawn_with_no_warning
    refute_match WARNING, said_of_words_made_outside(3)
  end

  def test_words_the_game_makes_again_in_a_local_of_the_method_are_warned_of
    assert_equal "score", said_of_words_made_again_inside(3)[WARNING, 2]
  end

  private def said_of_words_made_outside(row)
    words = "A#{row}"
    said do
      screen :tiled
      draw_text words, 0, 0, :white
      draw_text "X #{words}", 0, 8, :white if words == "A3"
      game_loop {}
    end
  end

  private def said_of_words_made_again_inside(row)
    words = "A#{row}"
    said do
      screen :tiled
      score = 0
      words = "S #{score}"
      draw_text words, 0, 0, :white
      game_loop { score += 1 }
    end
  end

  # A block that takes each row apart puts into the words only what goes to the names it writes.
  def test_nothing_is_warned_where_the_changed_number_goes_to_a_name_the_words_leave_out
    pairs = said do
      screen :tiled
      score = 0
      [["HI", score]].each { |w, n| draw_text w, 8, 8, :white }
      game_loop { score += 1 }
    end
    hash = said do
      screen :tiled
      score = 0
      { "HI" => score }.each { |w, n| draw_text w, 8, 8, :white }
      game_loop { score += 1 }
    end
    numbered = said do
      screen :tiled
      score = 0
      [["HI", score]].each { draw_text _1, 8, _2, :white }
      game_loop { score += 1 }
    end
    nested = said do
      screen :tiled
      score = 0
      [["HI", score]].each_with_index { |(w, n), i| draw_text w, 8, i * 8, :white }
      game_loop { score += 1 }
    end
    counted = said do
      screen :tiled
      score = 0
      [score].each_with_index { |n, i| draw_text "#{i}", 8, 8, :white }
      game_loop { score += 1 }
    end

    [pairs, hash, numbered, nested, counted].each { |text| refute_match BLOCK_WARNING, text }
  end

  def test_the_name_handed_the_changed_number_is_warned_of
    pairs = said do
      screen :tiled
      score = 0
      [["HI", "S#{score}"]].each { |w, n| draw_text n, 8, 8, :white }
      game_loop { score += 1 }
    end
    hash = said do
      screen :tiled
      score = 0
      { "HI" => "S#{score}" }.each { |w, n| draw_text n, 8, 8, :white }
      game_loop { score += 1 }
    end
    numbered = said do
      screen :tiled
      score = 0
      [["HI", "S#{score}"]].each { draw_text _2, 8, 8, :white }
      game_loop { score += 1 }
    end
    nested = said do
      screen :tiled
      score = 0
      [["HI", "S#{score}"]].each_with_index { |(w, n), i| draw_text n, 8, i * 8, :white }
      game_loop { score += 1 }
    end

    [pairs, hash, numbered, nested].each { |text| assert_equal "score", text[BLOCK_WARNING, 2] }
  end

  # Brackets inside brackets, or beside another name, take apart the row's item and not the row.
  def test_the_name_handed_a_number_deeper_in_a_row_is_warned_of
    nested = said do
      screen :tiled
      score = 0
      [[["HI", "S#{score}"], 8]].each { |(w, n), y| draw_text n, 8, y, :white }
      game_loop { score += 1 }
    end
    mapped = said do
      screen :tiled
      score = 0
      [[["HI", "S#{score}"], 8]].map { |(w, n), y| draw_text n, 8, y, :white }
      game_loop { score += 1 }
    end
    key = said do
      screen :tiled
      score = 0
      { ["HI", "S#{score}"] => 8 }.each { |(w, n), y| draw_text n, 8, y, :white }
      game_loop { score += 1 }
    end
    second = said do
      screen :tiled
      score = 0
      [[8, ["HI", "S#{score}"], 4]].each { |y, (w, n)| draw_text n, 8, y, :white }
      game_loop { score += 1 }
    end

    [nested, mapped, key, second].each { |text| assert_equal "score", text[BLOCK_WARNING, 2] }
  end

  def test_nothing_is_warned_of_the_other_name_deeper_in_a_row
    nested = said do
      screen :tiled
      score = 0
      [[["HI", "S#{score}"], 8]].each { |(w, n), y| draw_text w, 8, y, :white }
      game_loop { score += 1 }
    end
    second = said do
      screen :tiled
      score = 0
      [[8, ["HI", "S#{score}"], 4]].each { |y, (w, n)| draw_text w, 8, y, :white }
      game_loop { score += 1 }
    end

    [nested, second].each { |text| refute_match BLOCK_WARNING, text }
  end

  # A name the block sets again may hold what any other name of the row did.
  def test_a_name_the_block_sets_again_counts_the_whole_row
    set_again = said do
      screen :tiled
      score = 0
      [["HI", "S#{score}"]].each do |w, n|
        w = w + n
        draw_text w, 8, 8, :white
      end
      game_loop { score += 1 }
    end
    added_to = said do
      screen :tiled
      score = 0
      [["HI", "S#{score}"]].each do |w, n|
        w += n
        draw_text w, 8, 8, :white
      end
      game_loop { score += 1 }
    end
    appended = said do
      screen :tiled
      score = 0
      [["HI".dup, "S#{score}"]].each do |w, n|
        w << n
        draw_text w, 8, 8, :white
      end
      game_loop { score += 1 }
    end

    [set_again, added_to, appended].each { |text| assert_equal "score", text[BLOCK_WARNING, 2] }
  end

  # One line back is all the build looks, so these say nothing.
  def test_nothing_is_warned_where_the_line_that_made_the_words_reads_no_number_itself
    lambda_words = said do
      screen :tiled
      score = 0
      status = -> { "S #{score}" }
      draw_text status.call, 0, 0, :white
      game_loop { score += 1 }
    end

    refute_match WARNING, lambda_words
  end

  def test_words_a_method_of_the_game_s_own_makes_are_warned_of
    bare = said do
      screen :tiled
      @score = 0
      def label = "S #{@score}"
      draw_text label, 0, 0, :white
      game_loop { @score += 1 }
    end
    asked = said do
      screen :tiled
      @score = 0
      def label = "S #{@score}"
      draw_text self.label() + "!", 0, 0, :white
      game_loop { @score += 1 }
    end
    written = said do
      screen :tiled
      @score = 0
      def label = "S #{@score}"
      draw_text "#{label}!", 0, 0, :white
      game_loop { @score += 1 }
    end
    through = said do
      screen :tiled
      @score = 0
      def label = "S #{@score}"
      def title = label + "!"
      draw_text title, 0, 0, :white
      game_loop { @score += 1 }
    end
    in_a_part = said do
      screen :tiled
      @score = 0
      def label = "S #{@score}"
      part(:hud) { draw_text label, 0, 0, :white }
      game_loop { @score += 1 }
    end
    in_a_scene = said do
      screen :tiled
      title = scene MadeWordsScene
      game_loop { title.update }
    end

    [bare, asked, written, through, in_a_part, in_a_scene].each do |text|
      assert_equal %w[label @score], text.match(METHOD_WARNING)&.captures, text
      assert_match(/write it in the `draw_text` call/, text)
    end
  end

  def test_words_a_method_of_an_object_makes_in_a_form_the_line_cannot_follow_are_warned_of
    padded = said do
      screen :tiled
      boat = MadeWordsBoat.new
      draw_text boat.padded, 0, 0, :white
      game_loop { boat.score += 1 }
    end
    joined = said do
      screen :tiled
      @boat = MadeWordsBoat.new
      draw_text "X #{@boat.joined}", 0, 0, :white
      game_loop { @boat.score += 1 }
    end
    remembered = said do
      screen :tiled
      boat = MadeWordsBoat.new
      draw_text boat.remembered, 0, 0, :white
      game_loop { boat.score += 1 }
    end
    titled = said do
      screen :tiled
      boat = MadeWordsBoat.new
      draw_text boat.titled, 0, 0, :white
      game_loop { boat.score += 1 }
    end
    asked = said do
      screen :tiled
      boat = MadeWordsBoat.new
      draw_text boat.asked, 0, 0, :white
      game_loop { boat.score += 1 }
    end
    member = said do
      screen :tiled
      row = MadeWordsRow.new(0)
      draw_text row.label, 0, 0, :white
      game_loop { row.score += 1 }
    end
    member_of_self = said do
      screen :tiled
      row = MadeWordsRow.new(0)
      draw_text row.title, 0, 0, :white
      game_loop { row.score += 1 }
    end

    assert_equal %w[padded @score], padded.match(METHOD_WARNING)&.captures, padded
    assert_equal %w[joined @score], joined.match(METHOD_WARNING)&.captures, joined
    assert_equal %w[remembered @score], remembered.match(METHOD_WARNING)&.captures, remembered
    assert_equal %w[padded @score], titled.match(METHOD_WARNING)&.captures, titled
    assert_equal %w[asked @score], asked.match(METHOD_WARNING)&.captures, asked
    assert_equal %w[label score], member.match(METHOD_WARNING)&.captures, member
    assert_equal %w[title score], member_of_self.match(METHOD_WARNING)&.captures, member_of_self
  end

  def test_nothing_is_warned_of_a_method_that_reads_no_changed_field
    fixed = said do
      screen :tiled
      @level = 1
      score = 0
      boat = MadeWordsBoat.new
      row = MadeWordsRow.new(0)
      def label = "L #{@level}".rjust(5)
      draw_text label, 0, 0, :white
      draw_text boat.fixed, 0, 8, :white
      draw_text boat.padded, 0, 16, :white
      draw_text row.still, 0, 24, :white
      draw_text %w[a b].map(&:upcase).join, 0, 40, :white
      game_loop do
        score += 1
        row.score += 1
      end
    end
    other = said do
      screen :tiled
      boat = MadeWordsBoat.new
      moved = MadeWordsBoat.new
      draw_text boat.padded, 0, 0, :white
      game_loop { moved.score += 1 }
    end

    refute_match METHOD_WARNING, fixed
    refute_match METHOD_WARNING, other
  end

  # The line follows a number that a method gives, so it shows the number as it changes.
  def test_nothing_is_warned_of_a_method_whose_number_the_line_follows
    text = said do
      screen :tiled
      @score = 0
      def points = @score
      draw_text "S #{points}", 0, 0, :white
      game_loop { @score += 1 }
    end

    refute_match METHOD_WARNING, text
  end

  def test_a_line_under_a_test_is_warned_of_as_a_line_that_can_make_the_words
    text = said do
      screen :tiled
      score = 0
      w = "S5"
      w = "S #{score}" if score > 3
      draw_text w, 0, 0, :white
      game_loop { score += 1 }
    end

    assert_equal "score", text[WARNING, 2]
  end

  def test_nothing_is_warned_where_the_words_are_another_item_of_what_the_line_made
    hash = said do
      screen :tiled
      score = 0
      h = { a: "S #{score}", b: "X" }
      draw_text h[:b], 0, 0, :white
      game_loop { score += 1 }
    end
    array = said do
      screen :tiled
      score = 0
      a = ["S #{score}", "X"]
      draw_text a[1], 0, 0, :white
      game_loop { score += 1 }
    end
    splat = said do
      screen :tiled
      score = 0
      *a, w = score, "S5"
      draw_text w, 0, 0, :white
      game_loop { score += 1 }
    end

    [hash, array, splat].each { |text| refute_match WARNING, text }
  end

  def test_words_of_the_item_the_line_made_from_the_number_are_warned_of
    hash = said do
      screen :tiled
      score = 0
      h = { a: "S #{score}", b: "X" }
      draw_text h[:a], 0, 0, :white
      game_loop { score += 1 }
    end
    splat = said do
      screen :tiled
      score = 0
      *a, w = "S5", "T #{score}"
      draw_text w, 0, 0, :white
      game_loop { score += 1 }
    end

    [hash, splat].each { |text| assert_equal "score", text[WARNING, 2] }
  end

  # A painted screen draws its words where the line is, as it always did.
  def test_nothing_is_warned_on_a_painted_screen
    text = said do
      screen :bitmap
      score = 0
      label = "S #{score}"
      draw_text label, 0, 0, :white
      game_loop { score += 1 }
    end

    refute_match WARNING, text
  end
  def test_a_line_that_hands_a_method_a_changed_number_is_warned_of
    handed = said do
      screen :tiled
      score = 0
      def label(number, row) = draw_text("SCORE #{number}", 8, row, :white)
      label(score, 8) # the score is handed to label
      game_loop { score += 1 }
    end
    by_name = said do
      screen :tiled
      hp = 3
      def row(label:, value:) = draw_text("#{label} #{value}", 8, 8, :white)
      row(label: "HP", value: hp)
      game_loop { hp -= 1 }
    end

    assert_equal [line_marked("# the score is handed to label"), "label", "score"], handed.match(HANDED_WARNING)&.captures, handed
    assert_equal %w[row hp], by_name.match(HANDED_WARNING)&.captures&.drop(1), by_name
  end

  def test_a_block_that_goes_over_a_changed_number_is_warned_of
    listed = said do
      screen :tiled
      score = 0
      [score].each { |n| draw_text "S #{n}", 0, 0, :white }
      game_loop { score += 1 }
    end
    counted = said do
      screen :tiled
      lives = 2
      lives.times { draw_text "L #{it}", 0, it * 8, :white }
      game_loop { lives += 1 }
    end
    outer = said do
      screen :tiled
      names = %w[AB CD]
      names.each_with_index { |name, i| 1.times { draw_text "#{name}", 0, i * 8, :white } }
      game_loop { names[0] = "EF" }
    end

    assert_equal "score", listed[BLOCK_WARNING, 2], listed
    assert_equal "lives", counted[BLOCK_WARNING, 2], counted
    assert_equal "names", outer[BLOCK_WARNING, 2], outer
  end

  def test_nothing_is_warned_of_a_method_or_a_block_handed_what_the_game_does_not_change
    literals = said do
      screen :tiled
      level = 4
      score = 0
      def label(number, row) = draw_text("P #{number}", 0, row, :white)
      def item(name, price) = draw_text("#{name} #{price}", 0, 40, :white)
      label(1, 0)
      label(level, 8)
      3.times { |i| label(i, 16 + (i * 8)) }
      item("SWORD", 40)
      { "BOW" => 25 }.each_with_index { |(name, price), i| draw_text "#{name} #{price}", 0, 48 + (i * 8), :white }
      [level].each { |n| draw_text "L #{n}", 0, 56, :white }
      game_loop { score += 1 }
    end
    # A splat, and a method that calls a method, are not followed.
    hidden = said do
      screen :tiled
      score = 0
      def label(number, row) = draw_text("P #{number}", 0, row, :white)
      def outer(number) = label(number, 16)
      pair = [score, 0]
      label(*pair)
      outer(score)
      game_loop { score += 1 }
    end

    [literals, hidden].each do |text|
      refute_match HANDED_WARNING, text
      refute_match BLOCK_WARNING, text
      refute_match WARNING, text
      refute_match METHOD_WARNING, text
    end
  end
end
