# frozen_string_literal: true

require "test_helper"

require "tmpdir"
require "all/vblank/builder/test_words_once_run"

# Games of words made at random from a seed: two scenes and a game loop with words, numbers,
# `if`s, `case`s, methods, `next` and numbers that change between one line and the next. Each is
# played, and also run as plain Ruby against a model of the rule: a line shows what was so on its
# line, and stays until its loop or its scene runs again without it, or another scene is picked.
module RandomWordsGames
  NAMES = %w[ANN BOB CAT DOG ELK FOX GNU HEN IBEX].freeze

  # Writes the game of one seed.
  class Source
    # +paused+ games also pick another scene in the loop, and run no scene for some passes about
    # then. Those choices are drawn apart, so the rest of a seed's game is the same either way.
    def initialize(seed, paused: false)
      @random = Random.new(seed)
      @pause = (Random.new(seed + 1_000_000) if paused)
      @row = 0
      @dispatch_under_test = false
    end

    # Is the line that runs the scenes under a test?
    def dispatch_under_test? = @dispatch_under_test

    def text
      symbolic = @random.rand(2) == 0
      @states = symbolic ? %w[:sa :sb] : %w[0 1 2 3]
      lines = ["screen :tiled", "names = %w[#{NAMES.join(' ')}]", "t = 0"]
      lines += (0..3).map { |i| "v#{i} = #{@random.rand(6)}" }
      lines << "m = #{@states[0]}"
      lines += methods_written
      lines += scenes_written
      (lines + loop_written(symbolic)).join("\n") + "\n"
    end

    private def methods_written
      @methods = []
      @random.rand(3).times.flat_map do |i|
        body = ["def show#{i}(a, y)"]
        body << "  return if a == #{@random.rand(5)}" if @random.rand(2) == 0
        body << pick(["  draw_number a, 0, y, :white, digits: 1", "  draw_text \"M#{i}\", 0, y, :white",
                      "  a += 1\n  draw_number a, 0, y, :white, digits: 2\n  a = 0"])
        @methods << "show#{i}"
        body << "end"
      end
    end

    private def scenes_written
      scenes = %w[sa sb].map { |name| ["scene(:#{name}) do", *statements(3 + @random.rand(4), 2, 0, true), "end"] }
      scenes.each { |scene| scene.insert(1, "  v0 += 0") if scene.size == 2 }
      scenes.flatten
    end

    private def loop_written(symbolic)
      before = statements(@random.rand(4), 2, 0, @random.rand(2) == 0)
      # A `next` above the scenes leaves the line that runs them under its test.
      @dispatch_under_test = true if before.any? { |line| line.include?("next if") }
      dispatch = symbolic ? ["call m"] : ["case m", "when 0, 1 then call :sa", "when 2, 3 then call :sb", "end"]
      dispatch = under_test(dispatch, condition) if @random.rand(4) == 0
      if @pause
        first = 2 + @pause.rand(5)
        before += ["  m = #{@states[@pause.rand(@states.size)]} if t == #{first}",
                   "  m = #{@states[@pause.rand(@states.size)]} if t == #{first + 1 + @pause.rand(5)}"]
        from = first - 2 + @pause.rand(4)
        dispatch = under_test(dispatch, "t > #{from} && t < #{from + 2 + @pause.rand(4)}")
      end
      lines = ["game_loop do", "  t += 1", *before, *dispatch.map { |line| "  #{line}" }]
      lines + statements(@random.rand(4), 2, 0, @random.rand(2) == 0) << "end"
    end

    private def under_test(lines, test)
      @dispatch_under_test = true
      ["unless #{test}", *lines.map { |line| "  #{line}" }, "end"]
    end

    private def pick(choices) = choices[@random.rand(choices.size)]
    private def variable = "v#{@random.rand(4)}"
    private def word = Array.new(2 + @random.rand(3)) { ("A".."Z").to_a[@random.rand(26)] }.join

    private def condition
      case @random.rand(6)
      when 0 then "#{variable} == #{@random.rand(4)}"
      when 1 then "#{variable} > #{@random.rand(5)}"
      when 2 then "#{variable}.odd?"
      when 3 then "#{variable} < 4 && #{variable} != 2"
      when 4 then "t % #{2 + @random.rand(3)} == 0"
      else "#{variable} == 1 || #{variable} == 3"
      end
    end

    # A line of words on the next free row, or nil where the screen is full.
    private def draw
      y = (@row += 1) * 8 - 8
      return if y >= 144

      case @random.rand(8)
      when 0, 1 then "draw_text \"#{word}\", 0, #{y}, :white"
      when 2, 3 then "draw_number #{variable}, 0, #{y}, :white, digits: 1"
      when 4 then "draw_number #{variable} * 3 + 1, 0, #{y}, :white, digits: 2"
      when 5 then "draw_text \"N\#{#{variable}}\", 0, #{y}, :white, digits: 1"
      when 6 then "draw_text \"C\", #{variable} * 6, #{y}, :white"
      else "draw_text names[#{variable}], 0, #{y}, :white"
      end
    end

    private def change
      name = variable
      case @random.rand(4)
      when 0 then "#{name} = (#{name} + #{1 + @random.rand(3)}) % 9"
      when 1 then "#{name} = #{variable}"
      when 2 then "#{name} = #{@random.rand(9)}"
      else "#{name} = t % 7"
      end
    end

    private def statements(count, indent, depth, scene)
      count.times.flat_map { statement(indent, depth, scene) }
    end

    private def statement(indent, depth, scene)
      pad = " " * indent
      case @random.rand(14)
      when 0..3
        line = draw
        line ? [pad + line] : []
      when 4, 5
        line = draw
        line ? ["#{pad}#{line} #{pick(%w[if unless])} #{condition}"] : []
      when 6, 7 then [pad + change]
      when 8 then ["#{pad}#{change} if #{condition}"]
      when 9, 10 then depth > 1 ? [] : if_written(indent, depth, scene)
      when 11 then depth > 1 ? [] : case_written(indent, depth, scene)
      when 12 then method_call_written(pad)
      else jump_written(pad, scene)
      end
    end

    private def if_written(indent, depth, scene)
      pad = " " * indent
      lines = ["#{pad}if #{condition}", *body(indent + 2, depth + 1, scene)]
      lines += ["#{pad}else", *body(indent + 2, depth + 1, scene)] if @random.rand(2) == 0
      lines + ["#{pad}end"]
    end

    private def case_written(indent, depth, scene)
      pad = " " * indent
      ["#{pad}case #{variable}", "#{pad}when 0, 1", *body(indent + 2, depth + 1, scene),
       "#{pad}when 2, 3, 4", *body(indent + 2, depth + 1, scene),
       "#{pad}else", *body(indent + 2, depth + 1, scene), "#{pad}end"]
    end

    private def method_call_written(pad)
      return [] if @methods.empty? || @row > 15

      y = (@row += 1) * 8 - 8
      ["#{pad}#{pick(@methods)} #{variable}, #{y}#{" if #{condition}" if @random.rand(2) == 0}"]
    end

    private def jump_written(pad, scene)
      case @random.rand(3)
      when 0 then ["#{pad}next if #{condition}"]
      when 1 then scene ? ["#{pad}m = #{pick(@states)} if #{condition}"] : [pad + change]
      else [pad + change]
      end
    end

    private def body(indent, depth, scene)
      lines = statements(1 + @random.rand(2), indent, depth, scene)
      lines.empty? ? [(" " * indent) + change] : lines
    end
  end

  # The same game run as plain Ruby, keeping the rows of words the rule shows after each pass.
  class Model
    def screen(*) = nil
    def scene(name, &body) = (@scenes ||= {})[name] = body
    def game_loop(&body) = @loop = body
    def draw_text(text, x, y, *, **) = put(x, y, text)
    def draw_number(number, x, y, *, digits:, **) = put(x, y, number.to_s.rjust(digits)[-digits..])

    def call(name)
      watch(name)
      outer, @now = @now, {}
      @last = name
      @scenes[name].call
      @kept[name], @now = @now, outer
    end

    # The rows after each of +passes+ passes, each { row => text }. The sprites are placed with
    # the scene number as the console has it then: the Advance has the number the pass ended
    # with. A console that places before its wait (+lag+ none) has the number the line that runs
    # the scenes read, or, where that line is under a test (+under_test+), the number the pass
    # started with. A scene's words are dropped as the number comes to pick it again, after it
    # picked another: as a scene starts, and as each pass ends.
    def rows_after_each_pass(passes, lag, under_test:)
      @kept = {}
      @watched = nil
      names = @loop.binding
      picked = lambda do
        number = names.local_variable_get(:m)
        number.is_a?(Integer) ? { 0 => :sa, 1 => :sa, 2 => :sb, 3 => :sb }[number] : number
      end
      Array.new(passes) do
        @now = {}
        at_start = picked.call
        @loop.call
        watch(picked.call)
        placed = if lag == 1 then picked.call
                 else
                   under_test ? at_start : @last
                 end
        @now.merge(@kept.fetch(placed, {}))
      end
    end

    private def watch(scene)
      @kept.delete(scene) unless scene == @watched
      @watched = scene
    end

    private def put(x, y, text)
      @now[y / 8] = ((" " * (x / 6)) + text).rstrip.downcase
    end
  end
end

class TestWordsAgainstAModel < Minitest::Test
  include WordsOnScreen

  PASSES = 13

  # The first fourteen are games that once disagreed.
  SEEDS = [1120, 1148, 1156, 1303, 5102, 5109, 6064, 7004, 7009, 7057, 7076, 7080, 7089, 7094,
           *100..125].freeze

  # Games that pick another scene in the loop and run none for some passes about then.
  PAUSED_SEEDS = (200..215)

  SEEDS.each do |seed|
    define_method(:"test_the_words_of_random_game_#{seed}_are_those_of_the_model") { assert_model_rows(seed) }
  end

  PAUSED_SEEDS.each do |seed|
    define_method(:"test_the_words_of_random_paused_game_#{seed}_are_those_of_the_model") do
      assert_model_rows(seed, paused: true)
    end
  end

  private def assert_model_rows(seed, paused: false)
    written = RandomWordsGames::Source.new(seed, paused: paused)
    source = written.text
    model = RandomWordsGames::Model.new
    model.instance_eval(source)
    lag = framework_drawing_lag
    wanted = model.rows_after_each_pass(PASSES, lag, under_test: written.dispatch_under_test?)

    Dir.mktmpdir do |folder|
      path = File.join(folder, "random_words_#{seed}.rb")
      File.write(path, "proc do\n#{source}end\n")
      program = plain_ruby_program(&RubyVM::InstructionSequence.compile_file(path).eval)
      assert_rows(program, frames: PASSES, from: lag + 1) { |pass| wanted[pass - 1] }
    end
  end
end
