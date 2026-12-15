# frozen_string_literal: true

# A test of several comparisons joined by `&&` or `||`, over the fields of the things in an Array,
# against the same tests written as nested `if`s (or `if` and `elsif`). A console branches from one
# comparison to the next, so the joined form costs no more than the nested one: it makes no 1 or 0
# of any comparison and keeps no answer.
module JoinedTestCostGames
  Thing = Struct.new(:kind, :shown, :frames)

  # What the games below are built from: a name for the form, and the plain Ruby game it is.
  FORMS = {
    and_joined: proc do
      things = Array.new(capacity: 8)
      started = hits = 0
      game_loop do
        if started == 0
          8.times { |i| things << Thing.new(i % 3, i % 2, i) }
          started = 1
        end
        things.each { |t| hits += 1 if t.kind == 1 && t.shown == 1 && t.frames > 0 }
        wait_vblank
      end
    end,
    and_nested: proc do
      things = Array.new(capacity: 8)
      started = hits = 0
      game_loop do
        if started == 0
          8.times { |i| things << Thing.new(i % 3, i % 2, i) }
          started = 1
        end
        things.each do |t|
          if t.kind == 1
            if t.shown == 1
              hits += 1 if t.frames > 0
            end
          end
        end
        wait_vblank
      end
    end,
    or_joined: proc do
      things = Array.new(capacity: 8)
      started = hits = 0
      game_loop do
        if started == 0
          8.times { |i| things << Thing.new(i % 3, i % 2, i) }
          started = 1
        end
        things.each { |t| hits += 1 if t.kind == 1 || t.shown == 1 || t.frames > 5 }
        wait_vblank
      end
    end,
    or_nested: proc do
      things = Array.new(capacity: 8)
      started = hits = 0
      game_loop do
        if started == 0
          8.times { |i| things << Thing.new(i % 3, i % 2, i) }
          started = 1
        end
        things.each do |t|
          if t.kind == 1
            hits += 1
          elsif t.shown == 1
            hits += 1
          elsif t.frames > 5
            hits += 1
          end
        end
        wait_vblank
      end
    end
  }.freeze

  # The bytes of the cartridge that are not padding.
  def self.size_of(rom)
    bytes = rom.respond_to?(:bytes) ? rom.bytes : rom.buffer
    bytes.each_byte.count { |byte| !byte.zero? && byte != 0xFF }
  end

  def self.cartridge_bytes(console, form)
    size_of(VBlank.build("JOINED COST", console: console, plain_ruby: :compiled, out: StringIO.new, err: StringIO.new, &FORMS.fetch(form)))
  end

  # The game as a program, for the run that checks it against the interpreter.
  def self.program(console, form)
    VBlank.game("JOINED COST", consoles: [console], plain_ruby: :compiled, &FORMS.fetch(form)).program(console: console)
  end

  def assert_joined_costs_no_more_than_nested(console)
    %i[and or].each do |join|
      joined = JoinedTestCostGames.cartridge_bytes(console, :"#{join}_joined")
      nested = JoinedTestCostGames.cartridge_bytes(console, :"#{join}_nested")
      assert_operator joined, :<=, nested, "#{join}: joined #{joined} bytes, nested #{nested} bytes on #{console}"
    end
  end

  def assert_joined_plays_as_the_interpreter(console)
    %i[and_joined or_joined].each { |form| game_player.run(JoinedTestCostGames.program(console, form), frames: 12) }
  end
end
