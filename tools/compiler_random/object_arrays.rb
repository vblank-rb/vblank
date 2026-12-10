# frozen_string_literal: true

require_relative "program"

# A state of a machine the generated programs step through, frozen in a frozen Array of them.
GeneratedBeat = Data.define(:ticks, :after, :hurts)

# A frozen Struct the generated programs read at a place.
GeneratedPin = Struct.new(:x, :y)

# An object the generated programs keep in an Array and change.
GeneratedFoe = Struct.new(:x, :hp)

# The same, as a class of the game's own.
class GeneratedBeacon
  def initialize(x, hp)
    @x = x
    @hp = hp
  end

  attr_accessor :x, :hp
end

module CompilerRandom
  # Arrays of records and of objects: frozen Arrays of Data and of frozen Structs read at masked,
  # checked and worked-out places, records kept in locals; Arrays of Structs read and written at a
  # place, added to, taken from, sorted and walked while their fields change, two names for one
  # object, and one object in an Array twice.
  class ObjectArrays < Program
    READS = %i[a b c t].freeze
    PASSES = 8

    # The most foes at once is five; a pass may hold one more made and left, and one that was just
    # taken out.
    ROOMS = { GeneratedFoe => 40, GeneratedBeacon => 40 }.freeze

    NAMES = %w[a b c].freeze
    MOST_DEPTH = 2

    def initialize(random)
      super
      @klass = pick(%w[GeneratedFoe GeneratedBeacon])
    end

    private

    def setup
      NAMES.each { |name| line("#{name} = #{rand(-3..5)}") }
      line("t = 0")
      line("tab = [GeneratedBeat.new(3, 1, false), GeneratedBeat.new(5, 2, true), GeneratedBeat.new(2, 3, false), GeneratedBeat.new(4, 0, true)].freeze")
      line("pins = [GeneratedPin.new(3, 4).freeze, GeneratedPin.new(-7, 9).freeze, GeneratedPin.new(2, -1).freeze].freeze")
      line("foes = [#{Array.new(rand(1..4)) { "#{@klass}.new(#{small}, #{small})" }.join(', ')}]")
      line("spare = #{@klass}.new(#{small}, #{small})")
      line("other = foes[0]")
      line("st = tab[#{rand(0..3)}]")
    end

    def pass
      line("a += 1")
      rand(4..8).times { statement(0, []) }
      settle
    end

    def settle
      NAMES.each { |name| line("#{name} = #{name}.clamp(-200, 200)") }
      line("foes.each { |foe| foe.x = foe.x.clamp(-50, 50); foe.hp = foe.hp.clamp(-50, 50) }")
      line("other.x = other.x.clamp(-50, 50)")
      line("spare.x = spare.x.clamp(-50, 50)")
      line("foes.each { |foe| t = ((t * 3) + foe.x + (foe.hp * 5)) % 100_003 }")
      line("t = ((t * 3) + foes.size + other.x + (spare.hp * 7) + st.ticks + (st.hurts ? 1 : 0)) % 100_003")
      line("t += 1 if !foes.empty? && other.equal?(foes[0])")
      line("t += 2 if foes.size > 1 && foes[0].equal?(foes[-1])")
    end

    def number(loops) = pick([*NAMES, *NAMES, *loops, small, small])

    def condition(loops)
      pick(["#{number(loops)} > #{small}", "foes.size > #{rand(0..3)}", "foes.empty?", "#{number(loops)}.even?", "st.hurts", "st.ticks > #{rand(1..4)}",
            "(foes.empty? ? 0 : foes[0].x) > #{small}", "foes.size < 5"])
    end

    def foe(loops) = "foes[(#{number(loops)}) % foes.size]"

    def statement(depth, loops)
      kinds = %i[record record record record kept foe foe foe change change sort name walk]
      kinds += %i[if loop] if depth < MOST_DEPTH
      case pick(kinds)
      when :record then record(loops)
      when :kept then kept_record(loops)
      when :foe then foe_read(loops)
      when :change then change(loops)
      when :sort then sort
      when :name then names(loops)
      when :walk then walk(loops)
      when :if
        line("if #{condition(loops)}")
        block(depth + 1, loops)
        if rand(0..1).zero?
          line("else")
          block(depth + 1, loops)
        end
        line("end")
      when :loop
        at = fresh("i")
        line("#{pick(%w[2 3 (a&3)])}.times do |#{at}|")
        block(depth + 1, [*loops, at])
        line("end")
      end
    end

    # Walks over the foes that change fields or answer one value.
    def walk(loops)
      n = number(loops)
      line(pick(["foes.each { |foe| foe.x += #{small}; b += foe.hp.clamp(-9, 9) }", "a += foes.count { |foe| foe.hp > #{small} }", "b += foes.sum { |foe| foe.x.clamp(-9, 9) }", "c += 1 if foes.any? { |foe| foe.x > #{n} }",
                 "c += 1 if foes.all? { |foe| foe.hp < #{n} }", "foes.each_with_index { |foe, at| foe.x += at }", "foes.each { |foe| foe.hp = foe.x - foe.hp }"]))
    end

    # A record read at a place: masked, checked against the size, worked out and possibly past
    # either end, tested for nil.
    def record(loops)
      n = number(loops)
      case rand(0..6)
      when 0 then line("a += tab[(#{n}) & 3].ticks")
      when 1 then line("b += tab[(#{n}).clamp(0, 3)].after")
      when 2 then line("c += 1 if tab[(#{n}) % tab.size].hurts")
      when 3
        r = fresh("r")
        line("#{r} = tab[#{n}]")
        line("a += #{r} ? #{r}.ticks : 100")
      when 4 then line("b += 1 if tab[#{n}].nil?")
      when 5 then line("c += pins[(#{n}) % pins.size].x + pins[(#{n}).abs % 3].y")
      when 6 then line("t += tab[#{n} % 4].ticks if tab[(#{n}) & 3].after > #{small}")
      end
    end

    # A record kept in a local, given another at a known place and at a worked-out one.
    def kept_record(loops)
      line(pick(["st = tab[#{rand(0..3)}]", "st = tab[st.after]", "st = tab[(st.after + #{number(loops)}) & 3]", "st = tab[#{number(loops)} & 3] if #{condition(loops)}", "a += st.ticks", "b += st.after", "c += 1 if st.hurts",
                 "st = pins.size > 2 ? tab[2] : st"]))
    end

    def foe_read(loops)
      guard = "unless foes.empty?"
      n = number(loops)
      line(pick(["#{foe(loops)}.x += #{n} #{guard}", "#{foe(loops)}.hp = #{foe(loops)}.x % 7 #{guard}", "a += #{foe(loops)}.hp #{guard}", "b = (b + #{foe(loops)}.x).clamp(-200, 200) #{guard}", "foes[0].x += 1 #{guard}", "foes[-1].hp -= 1 #{guard}",
                 "c += foes[#{n} & 1].x if foes.size > 1"]))
    end

    def change(loops)
      n = number(loops)
      line(pick(["foes << #{@klass}.new(#{n}, #{small}) if foes.size < 5", "foes.pop", "foes.shift", "foes.clear if #{condition(loops)}", "foes.delete_at(#{n} % foes.size) unless foes.empty?", "foes.delete_if { |foe| foe.hp < #{small} }",
                 "foes.delete_if { |foe| foe.x > #{n} }", "foes << spare if foes.size < 5", "foes[0] = spare unless foes.empty?", "foes[#{n} % foes.size] = #{@klass}.new(#{small}, #{n}) unless foes.empty?"]))
    end

    def sort
      line(pick(["foes.sort_by!(&:x)", "foes.sort_by! { |foe| foe.hp }", "foes.sort_by! { |foe| -foe.x }", "foes.sort! { |one, two| one.x <=> two.x }", "foes.sort! { |one, two| two.hp <=> one.hp }"]))
    end

    # Two names for one object, and one object twice in an Array.
    def names(loops)
      n = number(loops)
      line(pick(["other = foes[#{n} % foes.size] unless foes.empty?", "other.x += #{small}", "other.hp = other.x % 5", "foes << other if foes.size < 5", "foes[#{n} % foes.size] = other unless foes.empty?", "spare = other if #{condition(loops)}",
                 "spare, other = other, spare", "(held = foes[0]; foes[0] = foes[-1]; foes[-1] = held) unless foes.empty?", "a += other.hp + spare.x"]))
    end
  end
end
