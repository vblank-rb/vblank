# frozen_string_literal: true

require "test_helper"

# What a game's fades leave in the part of a Color cartridge that is always in view
# (Runtime::Picture#emit_tint): the tables of the walk it makes and no other, and, in a game too big
# for that part, the walk kept in a bank.
class TestGBCWalkRoutines < Minitest::Test
  SHARE_ROUTINES = %w[rt_tint_add rt_tint_wanted rt_tint_tables_kept].freeze
  AMOUNTS = [4, 8, 11, 14, 17, 20, 23, 27].freeze

  private def program_of(&game)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program
  end

  # A background and a sprite faded by the words named, an amount moving every pass, and +filler+
  # bytes of tables of the game's own that it reads.
  private def faded(share: false, steps: false, filler: 0)
    program_of do
      screen :tiled
      image :stripes, width: 8, height: 8, data: Array.new(64) { |i| %i[red green blue][i % 3] }
      tiles :ground, "#" => :stripes
      background :field, tiles: :ground, map: ["#" * 32] * 32
      sprite :stripes, at: [40, 40]
      amounts = table :amounts, AMOUNTS
      pads = (0...(filler + 999) / 1000).map do |n|
        table :"pad#{n}", Array.new([filler - (n * 1000), 1000].min) { |i| (i + n) % 100 }, width: :byte
      end
      pass = var :pass, 0
      total = var :total, 0
      game_loop do
        pass += 1
        level = amounts[pass & 7]
        pads.each { |pad| total += pad[pass & 7] }
        fade(:white, by: level) if steps
        fade(:black, level * 3) if share
      end
    end
  end

  private def code_of(program) = VBlank::IR::Backends::GBC.new.build(program, title: "FADES").built.code

  private def assert_carries_no_share_routine(code)
    SHARE_ROUTINES.each { |label| refute code.key?(label), "#{label} can never run here" }
  end

  def test_a_game_that_only_counts_steps_carries_nothing_of_the_percentage_fade
    code = code_of(faded(steps: true))

    assert_carries_no_share_routine(code)
    assert code.key?("rt_tint_channels")
  end

  def test_a_game_with_both_carries_both
    code = code_of(faded(share: true, steps: true))

    (SHARE_ROUTINES + ["rt_tint_channels"]).each { |label| assert code.key?(label), label }
  end

  def test_a_game_with_a_percentage_fade_alone_carries_no_count_of_steps
    code = code_of(faded(share: true))

    refute code.key?("rt_tint_channels")
    assert code.key?("rt_tint_add")
  end

  private def timed_fade_by_channel
    program_of do
      screen :tiled
      image :stripes, width: 8, height: 8, data: Array.new(64) { |i| %i[red green blue][i % 3] }
      tiles :ground, "#" => :stripes
      background :field, tiles: :ground, map: ["#" * 32] * 32
      frame = var :frame, 0
      game_loop do
        frame += 1
        fade_out :white, frames: 12, by_channel: true if frame == 2
        fade_in frames: 12 if frame == 20
      end
    end
  end

  def test_a_timed_fade_by_channel_keeps_no_percentage_fade_alive
    assert_carries_no_share_routine(code_of(timed_fade_by_channel))
  end

  def test_games_that_count_steps_play_as_on_the_interpreter
    game_player.run(faded(steps: true), frames: 12)
    game_player.run(timed_fade_by_channel, frames: 40)
    game_player.run(faded(share: true, steps: true), frames: 12)
  end

  def test_a_game_that_fits_keeps_the_walk_in_view
    code = code_of(faded(steps: true))

    refute code.key?("rt_tint_walk")
    assert_equal 0, code.fetch("rt_tint_colors").bank
  end

  Linker = VBlank::IR::Backends::GBC::Linker

  # Filler that leaves the game over by a few bytes, less than the walk takes: the room one build
  # leaves in view, to within the few bytes of whatever follows its last label there, and a margin.
  private def filler_that_banks_the_walk(**fades)
    used = code_of(faded(**fades)).values.map(&:address).select { |address| address < Linker::BANK_SIZE }.max
    Linker::BANK_SIZE - used + 32
  end

  def test_a_game_a_little_too_big_keeps_the_walk_in_a_bank_and_nothing_else
    code = code_of(faded(steps: true, filler: filler_that_banks_the_walk(steps: true)))

    assert_operator code.fetch("rt_tint_walk").bank, :>, 0
    assert_operator code.fetch("rt_tint_colors").bank, :>, 0
    assert_operator code.fetch("rt_tint_channels").bank, :>, 0
    assert_equal 0, code.fetch("rt_tint_owed").bank, "what every pass reaches stays in view"
    assert_empty code.keys.grep(/\Atable .* part /), "no table goes to a bank while the walk is enough"
  end

  def test_a_walk_kept_in_a_bank_plays_as_on_the_interpreter
    both = { share: true, steps: true }
    program = faded(filler: filler_that_banks_the_walk(**both), **both)

    assert_operator code_of(program).fetch("rt_tint_walk").bank, :>, 0
    game_player.run(program, frames: 12)
  end
end
