# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

# What a cut costs on the Color, where the scene that takes over puts up a background of a map
# bigger than the console's grid and a status bar, both of which the game has moved. A background
# goes up at the scroll the game holds for it (IR::SceneHandover#writes_on_put_up), and the pass
# then writes the scroll again, as every pass does.
#
# The budget of a cut is what the console has to do for it: the view of the map worked out once, and
# one scroll and one bar written more than in a pass with no cut. Costs are the emulator's cycles,
# read from the cartridge as it plays, so the machine's load does not change them.
class TestGBCPutUpCost < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  # The game's own count of the pass the second scene takes over, the console's count of that pass
  # (one more, the first wait being the setting up's), and an ordinary pass before it.
  CUT_AT = 30
  CUT_PASS = CUT_AT + 1
  ORDINARY_PASS = 26
  # The colors in turn over the map's columns, and a map wider and taller than the console's grid.
  COLORS = %i[red green blue yellow cyan magenta white orange].freeze
  MAP = Array.new(40) { |row| Array.new(64) { |col| ((col + (row / 3) + (col / 8)) % COLORS.length).to_s }.join }.freeze
  # A scroll that leaves the view on the map's corner, and one that takes it some cells away by the
  # cut.
  STAYS = [0, 0].freeze
  MOVES = [3, 1].freeze
  # A scroll that takes the view a cell further every pass.
  A_CELL_A_PASS = [8, 0].freeze

  VBlank::Testing::InRactors.share_constants(self)

  # The awake cycles of a pass, and the cycles of each instruction, by its place in the cartridge.
  PassCost = Data.define(:awake, :spent, :places) do
    def at(label) = spent.fetch((places.fetch(label).bank * 0x10000) + places.fetch(label).address, 0)
  end

  def test_a_cut_works_out_the_view_of_a_big_map_once
    moved = cost_of(CUT_PASS, scroll: MOVES)
    plain = cost_of(CUT_PASS, scroll: nil)

    assert_operator plain.at("rt_big_whole"), :>, 0
    assert_equal plain.at("rt_big_whole"), moved.at("rt_big_whole")
  end

  def test_a_cut_costs_one_scroll_and_one_bar_more_than_a_pass_without_one
    ordinary = cost_of(ORDINARY_PASS, scroll: STAYS).awake - cost_of(ORDINARY_PASS, scroll: nil).awake
    cut = cost_of(CUT_PASS, scroll: STAYS).awake - cost_of(CUT_PASS, scroll: nil).awake

    # An ordinary pass writes the scroll and the bar once, and a cut writes them twice.
    assert_operator cut, :<=, 2 * ordinary,
                    "cycles the two moves add to a cut, against twice what they add to a pass without one"
  end

  # Most passes of a smooth scroll leave the view on its cell. Such a pass works nothing out, not
  # even which way the view moved.
  def test_a_view_that_stays_on_its_cell_works_nothing_out
    assert_operator cost_of(ORDINARY_PASS, scroll: A_CELL_A_PASS).at("rt_big_step"), :>, 0
    assert_equal 0, cost_of(ORDINARY_PASS, scroll: STAYS).at("rt_big_step")
  end

  # The pass +pass+ of the game played on its own cartridge. With +scroll+ the game moves the view
  # by that much each pass and its bar to another row. With none it moves neither, so a scene goes
  # up where it was declared.
  private def cost_of(pass, scroll:)
    rom = cut_game(scroll).build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
    places = rom.built.code
    sleeps = VBlank::Diagnostics::GBCProfiler::SLEEPS.filter_map { |label| places[label] }
                                                     .map { |place| (place.bank * 0x10000) + place.address }
    passes_at = rom.built.runtime.fetch(GBC::Runtime::Frame::PASSES)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      rom.write(path)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      # Work memory holds what it held at power-on until the cartridge clears it, a few frames in.
      10.times { core.run_frame }
      core.run_frame while core.bus_read32(passes_at) < pass - 1
      spent = Hash.new(0)
      spent.merge!(core.profile_gb(1)[:spent]) { |_key, a, b| a + b } while core.bus_read32(passes_at) < pass
      PassCost.new(awake: spent.sum { |key, cycles| sleeps.include?(key) ? 0 : cycles }, spent: spent, places: places)
    ensure
      core&.destroy
    end
  end

  # Two scenes, each with a background of the big map and a status bar, the second taking over on
  # pass CUT_AT.
  private def cut_game(scroll)
    colors = COLORS
    map = MAP
    cut = CUT_AT
    VBlank.game("CUT", consoles: %i[gbc]) do
      screen :tiled
      colors.each_with_index { |color, i| image(:"c#{i}", "#" => color) { Array.new(8) { "#" * 8 }.join("\n") } }
      tiles :t, colors.each_index.to_h { |i| [i.to_s, :"c#{i}"] }
      state = var :state, 0
      pass = var :pass, 0
      %i[lower upper].each do |name|
        scene(name) do
          field = background :field, tiles: :t, map: map
          bar = status_bar :hud, tiles: :t, map: ["6" * 32, "7" * 32], top: 120
          if scroll
            field.scroll_by(*scroll)
            bar.move_to 96
          end
        end
      end
      game_loop do
        pass += 1
        state = 1 if pass == cut
        call({ 0 => :lower, 1 => :upper }, number: :state)
      end
    end
  end
end
