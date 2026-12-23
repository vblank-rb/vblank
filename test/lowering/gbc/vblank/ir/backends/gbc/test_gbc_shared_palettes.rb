# frozen_string_literal: true

require "test_helper"
require "stringio"

# A field and a status bar drawn from the same four colours, faded through the same lists, beside
# seven other lists: eight in all, which a Color holds only where the two share a palette.
class TestGBCSharedPalettes < Minitest::Test
  OTHERS = [%i[red blue yellow], %i[green blue yellow], %i[blue yellow cyan], %i[yellow cyan magenta],
            %i[cyan magenta white], %i[magenta white red], %i[white red yellow]].freeze

  def test_a_bar_that_shares_its_fields_colours_takes_no_palette_of_its_own
    build(:shared)
  end

  def test_two_that_follow_one_recolored_list_take_one_palette
    build(:recolored)
  end

  # A field and a bar in each of two scenes, under names of their own, beside seven other lists
  # that both scenes draw: nine lists, so each scene brings its own colors in, and a scene's eight
  # palettes hold its pair only as one.
  def test_a_field_and_bar_in_each_of_two_scenes_take_one_palette_a_scene
    build_in_two_scenes
  end

  def test_the_bar_costs_no_write_and_no_compare_of_its_own
    shared = profile(:shared)
    field_alone = profile(:field_alone)

    assert_operator palette_write_share(field_alone), :>, 0, "the field's palette is written every pass"
    assert_equal palette_write_share(field_alone), palette_write_share(shared), "the writes of palettes"
    # A comparison is a few instructions in the game loop itself, so it shows only in all the work
    # of a frame. The emulator counts every cycle, and the two games differ in the bar's setting
    # alone, so the two shares are the same number.
    assert_equal field_alone.idle_share, shared.idle_share, "the part of each frame spent asleep"
  end

  private

  def build_in_two_scenes
    lists = OTHERS
    VBlank.game("Two", consoles: %i[gbc]) do
      screen :tiled
      colors :shared, %i[transparent red green blue]
      colors :step0, %i[transparent white red green]
      colors :step1, %i[transparent white white red]
      image :faded, width: 8, height: 8, colors: :shared, data: ([:red] * 24) + ([:green] * 24) + ([:blue] * 16)
      drawn = { "#" => :faded }
      lists.each_with_index do |(a, b, c), at|
        image :"still#{at}", width: 8, height: 8, colors: [:transparent, a, b, c], data: ([a] * 24) + ([b] * 24) + ([c] * 16)
        drawn[at.to_s] = :"still#{at}"
      end
      tiles :ground, drawn
      rows = Array.new(32) { ("##{(0...lists.length).to_a.join}" * 4)[0, 32] }
      state = var :state, 0
      pass = var :pass, 0
      [%i[one first bar_one step0], %i[two second bar_two step1]].each do |name, field_name, bar_name, step|
        scene(name) do
          field = background field_name, tiles: :ground, map: rows
          status_bar bar_name, tiles: :ground, map: ["#" * 32, "#" * 32], top: screen_height - 16,
                               shares_colors_with: field
          field.draw_with({ shared: [step] }, showing: pass & 1)
        end
      end
      game_loop do
        pass += 1
        state = (pass / 8) & 1
        call({ 0 => :one, 1 => :two }, number: :state)
      end
    end.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
  end

  def profile(kind) = build(kind, others: 5).profile(out: StringIO.new, frames: 24)

  def palette_write_share(result)
    result.runtime.select { |spent| spent.routine.to_s.start_with?("rt_background_colors") }.sum(&:share)
  end

  def build(kind, others: OTHERS.length)
    lists = OTHERS.first(others)
    VBlank.game("Nine", consoles: %i[gbc]) do
      screen :tiled
      colors :shared, %i[transparent red green blue]
      colors :step0, %i[transparent white red green]
      colors :step1, %i[transparent white white red]
      image :faded, width: 8, height: 8, colors: :shared, data: ([:red] * 24) + ([:green] * 24) + ([:blue] * 16)
      drawn = { "#" => :faded }
      lists.each_with_index do |(a, b, c), at|
        image :"still#{at}", width: 8, height: 8, colors: [:transparent, a, b, c], data: ([a] * 24) + ([b] * 24) + ([c] * 16)
        drawn[at.to_s] = :"still#{at}"
      end
      tiles :ground, drawn
      field = background :field, tiles: :ground, map: Array.new(32) { ("##{(0...lists.length).to_a.join}" * 4)[0, 32] }
      bar_settings = kind == :shared ? { shares_colors_with: field } : {}
      bar = status_bar :score, tiles: :ground, map: ["#" * 32, "#" * 32], top: screen_height - 16, **bar_settings
      pass = 0
      case kind
      when :recolored
        field.draw_with({ shared: :shared })
        bar.draw_with({ shared: :shared })
        game_loop do
          pass += 1
          recolor :shared, %i[step0 step1], showing: pass % 3
        end
      else
        game_loop do
          pass += 1
          field.draw_with({ shared: %i[step0 step1] }, showing: pass % 3)
        end
      end
    end.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
  end
end
