# frozen_string_literal: true

require "test_helper"

# A sprite is declared once, where its line is written, and words or a number on a tiled screen
# are a sprite a letter. A long walk is otherwise a loop the game runs, which would declare one
# round's sprites and show them for the last round's number, so a walk that declares any is
# written out however many rounds it has.
class TestLongWalkOfSprites < Minitest::Test
  MOST = VBlank::RubyCompiler::Loops::MOST_ROUNDS_WRITTEN_OUT
  PAST = MOST + 1
  LETTERS = 3

  # A line of letters for each of +count+, none with a space, which has no sprite.
  private def words(count)
    (0...count).map { |n| [n / 26 / 26, n / 26, n].map { |digit| ("A".ord + (digit % 26)).chr }.join }
  end

  private def built(&block)
    b = Builder.new
    b.instance_eval(&block)
    b.finalize_program
    b.program
  end

  # A scene of +count+ lines, each shown for its own number, showing number +message+.
  private def lines_shown(count, message)
    lines = words(count)
    built do
      screen :tiled
      shown = 0
      mode = :list
      scene(:list) do
        lines.each_with_index { |line, at| draw_text line, 8, 8, :white if shown == at }
      end
      game_loop do
        shown = message
        call mode
      end
    end
  end

  private def declared(program) = program.walk.select { |node| node.kind == :object }.map(&:name)

  private def drawn(program)
    program.walk.select { |node| node.kind == :present_objects }.flat_map(&:names).uniq
  end

  private def assert_declares_what_it_draws(sprites, program)
    assert_equal sprites, declared(program).size
    assert_equal declared(program).sort, drawn(program).sort
  end

  private def picture(program)
    screen = game_player.run(program, frames: 6).screen
    (8...16).flat_map { |y| (8...40).map { |x| screen.pixel(x, y) } }
  end

  def test_more_lines_than_a_walk_writes_out_declare_what_they_draw
    [PAST, 100, 120].each do |count|
      assert_declares_what_it_draws count * LETTERS, lines_shown(count, 0)
    end
  end

  # A line that is the same every round is one set of sprites, so its walk stays the game's loop.
  def test_a_line_that_is_the_same_every_round_stays_the_games_loop
    [PAST, 100, 200].each do |count|
      program = built do
        screen :tiled
        score = 7
        mode = :list
        scene(:list) do
          count.times do
            draw_text "ABC", 8, 8, :white if score > 3
            draw_number score, 40, 8, :white, digits: 2
          end
        end
        game_loop do
          score += 1 if pressed(:a)
          call mode
        end
      end

      assert_declares_what_it_draws LETTERS + 2, program
    end
  end

  def test_a_line_shown_only_where_next_does_not_leave_its_round_stays_the_games_loop
    program = built do
      screen :tiled
      w = 0
      mode = :list
      scene(:list) do
        200.times do |i|
          next if i != w

          draw_text "ABC", 8, 8, :white
        end
      end
      game_loop do
        w = 3
        call mode
      end
    end

    assert_declares_what_it_draws LETTERS, program
  end

  # The line's place reads a number a later line of the round changes, so each round needs its own.
  def test_a_line_whose_place_the_round_changes_afterwards_declares_each_rounds_sprites
    program = built do
      screen :tiled
      mode = :list
      scene(:list) do
        x = 0
        PAST.times do
          draw_text "A", x, 8, :white
          x += 2
        end
      end
      game_loop { call mode }
    end

    assert_declares_what_it_draws PAST, program
  end

  # Work is counted as what the program holds, which each line adds to alike.
  def test_the_program_grows_with_the_lines
    short, long = [MOST, MOST * 2].map { |count| lines_shown(count, 0).walk.count }

    assert_operator long, :<=, (short * 2) + MOST
  end

  def test_a_line_past_the_most_a_walk_writes_out_shows_its_own_words
    word = words(PAST).last
    alone = built do
      screen :tiled
      draw_text word, 8, 8, :white
      game_loop {}
    end

    assert_equal picture(alone), picture(lines_shown(PAST, MOST))
  end

  def test_a_long_while_declares_what_it_draws
    lines = words(PAST)
    program = built do
      screen :tiled
      mode = :list
      scene(:list) do
        at = 0
        while at < lines.size
          draw_text lines[at], 8, (at % 16) * 8, :white
          at += 1
        end
      end
      game_loop { call mode }
    end

    assert_declares_what_it_draws PAST * LETTERS, program
  end

  def test_a_long_for_over_rows_declares_what_it_draws
    lines = words(PAST)
    program = built do
      screen :tiled
      mode = :list
      scene(:list) do
        for row in 0...lines.size do draw_text lines[row], 8, (row % 16) * 8, :white end
      end
      game_loop { call mode }
    end

    assert_declares_what_it_draws PAST * LETTERS, program
  end

  def test_a_long_walk_of_numbers_declares_what_it_draws
    lines = words(PAST)
    program = built do
      screen :tiled
      score = 7
      mode = :list
      scene(:list) do
        lines.each_index { |at| draw_number score, 8, (at % 16) * 8, :white, digits: 2 if score == at }
      end
      game_loop do
        score += 1
        call mode
      end
    end

    assert_declares_what_it_draws PAST * 2, program
  end

  # The line that declares the sprite can be in a method the walk calls.
  class LinesByMethod < VBlank::Scene
    LINES = Ractor.make_shareable((0...65).map { |n| "A#{('A'.ord + (n % 26)).chr}" })

    def update
      LINES.each_with_index { |line, at| show(line, at) }
    end

    def show(line, at) = draw_text(line, 8, (at % 16) * 8, :white)
  end

  def test_a_long_walk_that_draws_in_a_method_declares_what_it_draws
    program = built do
      screen :tiled
      lines = scene LinesByMethod
      game_loop { lines.update }
    end

    assert_declares_what_it_draws LinesByMethod::LINES.size * 2, program
  end

  # A round a sprite, asked for by the last four rounds alone: no console lacks the places.
  def test_a_long_while_of_sprites_makes_each_round_s_own
    program = built do
      screen :tiled
      image :dot, width: 8, height: 8, data: Array.new(64, :red)
      mode = :list
      scene(:list) do
        at = 0
        while at < PAST
          sprite :dot, at: [(at - (MOST - 4)) * 16, 8] if at > MOST - 4
          at += 1
        end
      end
      game_loop { call mode }
    end
    screen = game_player.run(program, frames: 4).screen

    assert_declares_what_it_draws 4, program
    assert_equal Color.resolve(:red), screen.pixel(16, 8)
    assert_equal Color.resolve(:red), screen.pixel(64, 8)
  end

  # A `map` whose Array nothing reads is `each`.
  def test_a_long_map_used_as_a_line_declares_what_it_draws
    rows = words(PAST)
    mapped = built do
      screen :tiled
      shown = 0
      mode = :list
      scene(:list) do
        at = 0
        rows.map do |line|
          draw_text line, 8, 8, :white if shown == at
          at += 1
        end
        nil
      end
      game_loop do
        shown = MOST
        call mode
      end
    end
    eached = built do
      screen :tiled
      shown = 0
      mode = :list
      scene(:list) do
        at = 0
        rows.each do |line|
          draw_text line, 8, 8, :white if shown == at
          at += 1
        end
        nil
      end
      game_loop do
        shown = MOST
        call mode
      end
    end

    assert_declares_what_it_draws PAST * LETTERS, mapped
    assert_equal eached.walk.count, mapped.walk.count
    assert_equal picture(eached), picture(mapped)
  end

  def test_a_long_map_whose_array_is_used_and_draws_the_same_words_builds
    items = (0...PAST).to_a
    program = built do
      screen :tiled
      mode = :list
      total = 0
      scene(:list) do
        sizes = items.map do |item|
          draw_text "ABC", 8, 8, :white
          item
        end
        total = sizes.size
      end
      game_loop { call mode }
    end

    assert_declares_what_it_draws LETTERS, program
  end

  def test_a_long_map_whose_array_is_used_and_draws_words_that_change_is_refused
    rows = words(PAST)
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built do
        screen :tiled
        mode = :list
        widths = 0
        scene(:list) do
          sizes = rows.map do |line|
            draw_text line, 8, 8, :white
            line.size
          end
          widths = sizes.size
        end
        game_loop { call mode }
      end
    end
    assert_match(/draw in an `each`/, error.message)
  end
end
