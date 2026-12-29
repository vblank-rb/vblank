# frozen_string_literal: true

# Sets of shapes for a run's ordering (IR::PlaceRun#order_statements), and a program that orders
# them one set after another and keeps each set's answer, so the ordering is asked about shapes
# written down as numbers rather than through a picture.
module PlaceOrderProgram
  Build = VBlank::IR::Build
  Run = VBlank::IR::PlaceRun

  # One set: where it is seen from, and its shapes, each [x, y, z, radius]. Numbers as the run
  # keeps them: fixed point with 16 bits of fraction.
  Shapes = Data.define(:name, :eye, :balls)

  # One set's answer: the shapes in the order they are drawn in, and each shape's group.
  Ordered = Data.define(:order, :owners) do
    # The groups, each its shapes' numbers.
    def groups = owners.each_index.group_by { |shape| owners[shape] }.values.sort
  end

  ONE = 65_536
  MOST = (1 << 31) - 1
  LEAST = -(1 << 31)

  module_function

  # +shapes+ (each [x, y, z, radius] in whole units) as a set seen from +eye+.
  def set(name, *shapes, eye: [0, 0, -20])
    Shapes.new(name: name, eye: eye.map { _1 * ONE }, balls: shapes.map { |ball| ball.map { (_1 * ONE).round } })
  end

  # The cases written by hand, none of more than +most+ shapes.
  def written(most)
    row = ->(count, step, radius) { Array.new(count) { |k| [k * step, 0, 10, radius] } }
    [
      set("one shape", [3, 0, 5, 1]),
      set("two that touch, the second to the left", [10.5, 0, 10, 1], [9.5, 0, 10, 1]),
      set("a lone shape, then two that touch", [100, 0, 10, 1], [10.5, 0, 10, 1], [9.5, 0, 10, 1]),
      set("three in a line, the middle one last", [0, 0, 10, 1], [3, 0, 10, 1], [1.5, 0, 10, 1]),
      set("shapes the same distance away", [5, 0, 0, 1], [-5, 0, 0, 1], [0, 5, 0, 1], [0, -5, 0, 1], eye: [0, 0, 0]),
      set("just touching", [0, 0, 10, 1], [2, 0, 10, 1]),
      set("just apart", [0, 0, 10, 1], [2.1, 0, 10, 1]),  # past what the run's scaled numbers round off
      # Numbers as the run keeps them, too small to be scaled. A radius is taken 2 larger for what
      # scaling rounds off, so two of 5 reach exactly 14 apart.
      Shapes.new(name: "touching at one point", eye: [0, 0, -20], balls: [[0, 0, 0, 5], [14, 0, 0, 5]]),
      Shapes.new(name: "two joined by one touching both", eye: [0, 0, -20],
                 balls: [[0, 0, 0, 5], [28, 0, 0, 5], [14, 0, 0, 5]]),
      set("one that holds the others", [1, 1, 30, 1], [-1, 0, 30, 1], [0, 0, 30, 200], [50, 0, 30, 1]),
      set("very small beside very large", [0, 0, 10, 0.001], [3000, 0, 10, 2000], [-20, 0, 10, 0.001]),
      Shapes.new(name: "numbers at the limits", eye: [LEAST, MOST, 0],
                 balls: [[MOST, 0, 0, ONE], [LEAST, 0, 0, ONE], [0, MOST, LEAST, MOST], [0, 0, 0, 0]]),
      Shapes.new(name: "very far apart", eye: [0, 0, 0],
                 balls: [[1 << 30, 0, 0, ONE], [-(1 << 30), 0, 0, ONE], [1 << 29, 1, 1, ONE]]),
      set("a full room, each touching the next", *row.call(most, 1.5, 1)),
      set("a full room, written from the right", *row.call(most, 1.5, 1).reverse),
      set("a full room, all apart", *row.call(most, 4, 1)),
      set("a full room on one spot", *Array.new(most) { [1, 2, 10, 1] })
    ]
  end

  # +count+ sets drawn from +seed+: some crowded, some spread out, of shapes of many sizes.
  def drawn(count, most, seed: 20)
    random = Random.new(seed)
    Array.new(count) do |number|
      spread = [2, 6, 20, 200].sample(random: random) * ONE
      largest = [ONE / 4, ONE, 8 * ONE].sample(random: random)
      shapes = random.rand(1..[most, [8, 24, 64].sample(random: random)].min)
      at = -> { random.rand(-spread..spread) }
      Shapes.new(name: "drawn set #{number} of seed #{seed}", eye: [at.call, at.call, at.call - spread],
                 balls: Array.new(shapes) { [at.call, at.call, at.call, random.rand(1..largest)] })
    end
  end

  # +count+ sets drawn from +seed+ with numbers of every size a game's can be, a few bits to all
  # thirty-two, where sums and squares wrap.
  def wild(count, most, seed: 31)
    random = Random.new(seed)
    Array.new(count) do |number|
      spread = (1 << [4, 10, 17, 24, 29, 31].sample(random: random)) - 1
      shapes = random.rand(1..[most, [3, 12, 64, most].sample(random: random)].min)
      at = -> { random.rand(-spread..spread) }
      radius = -> { random.rand(0..[spread, 64 * ONE].min) >> random.rand(0..12) }
      Shapes.new(name: "wild set #{number} of seed #{seed}", eye: [at.call, at.call, at.call],
                 balls: Array.new(shapes) { [at.call, at.call, at.call, radius.call] })
    end
  end

  # The program ordering +sets+ in a run of +most+ shapes at the most, its answers in the list
  # :results, two numbers a shape, and :done then 1.
  def program(sets, most:, console: nil)
    run = Run.new(faces: 1, things: most, viewer_parts: VBlank::IR::PlaceDrawing::VIEWER_PARTS.length)
    Build.program(
      Build.table(:sets, sets.flat_map { |set| [set.balls.length, *set.eye, *set.balls.flatten] }, width: :word, signed: true),
      Build.list_new(:results, sets.sum { _1.balls.length } * 2, width: :half, full_of: 0),
      *run.lists.map { |name, items, width| Build.list_new(name, items, width: width, full_of: 0) },
      *[:from, :to, :done, *run.variables].map { |name| Build.set(name, 0) },
      Build.func(Run.order_routine, *run.order_statements),
      Build.repeat(Build.int(sets.length), :set, *order_next_set),
      Build.set(:done, 1),
      Build.loop_(Build.wait_vblank),
      console: console,
    )
  end

  def order_next_set
    things = Build.var_ref(Run.name_of(:things))
    read = ->(distance) { Build.table_get(:sets, Build.binop(:+, Build.var_ref(:from), distance)) }
    part = ->(number) { read.call(Build.binop(:+, Build.binop(:*, Build.var_ref(:i), 4), Build.int(number))) }
    answer = lambda do |number, list|
      place = Build.binop(:+, Build.var_ref(:to), Build.binop(:+, Build.binop(:*, Build.var_ref(:i), 2), Build.int(number)))
      Build.list_set(:results, place, Build.list_get(Run.name_of(list), Build.var_ref(:i)))
    end
    [Build.set(Run.name_of(:things), read.call(Build.int(0))),
     *%i[eye_x eye_y eye_z].each_with_index.map { |name, number| Build.set(Run.name_of(name), read.call(Build.int(number + 1))) },
     Build.add(:from, 4),
     Build.repeat(things, :i,
                  *%i[middle_x middle_y middle_z radius].each_with_index.map do |list, number|
                    Build.list_set(Run.name_of(list), Build.var_ref(:i), part.call(number))
                  end),
     Build.add(:from, Build.binop(:*, things, 4)),
     Build.call(Run.order_routine),
     Build.repeat(things, :i, answer.call(0, :thing_order), answer.call(1, :owner)),
     Build.add(:to, Build.binop(:*, things, 2))]
  end

  # Each of +sets+'s answers out of the run +run+ of their program.
  def answers(run, sets)
    numbers = run.list(:results)
    at = 0
    sets.map do |set|
      mine = numbers[at, set.balls.length * 2].each_slice(2).to_a
      at += set.balls.length * 2
      Ordered.new(order: mine.map(&:first), owners: mine.map(&:last))
    end
  end
end
