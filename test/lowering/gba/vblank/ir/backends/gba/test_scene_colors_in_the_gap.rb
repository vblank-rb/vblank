# frozen_string_literal: true

require "test_helper"

require "stringio"
require "tmpdir"

# A sprite of a screen's own, whose picture is in colours of its own.
class GapColorsShelf < VBlank::Scene
  def initialize(prefix)
    @names = (0...15).map { |at| :"#{prefix}#{at}" }
    @names.each_with_index { |name, at| sprite name, at: [10 + (at * 14), 40] }
  end

  def update = nil
end

# A thing the game sorts into front-to-back order on every pass: the sort is work the game does in the gap after
# each wait, before the screen's colours go in.
GapColorsThing = Struct.new(:x, :y) do
  drawn_as :gap_block

  def flip_over = self.y = 127 - y
end

# Changing which screen is up sends the arriving screen's sprite colours in the gap between pictures, the part of
# each frame when nothing is drawn. A gap that is already nearly spent before the colours go in must not push
# them down into the picture: the rows above would show the old colours and the rows below the new. Only the
# sprites read these colours, so only they are held off while the colours go in.
class TestSceneColorsInTheGap < Minitest::Test
  # How many things the game sorts each pass. The more, the less of the gap is left when the colours
  # go in: putting them in order is most of the pass's work, so a few dozen fill the gap. Which
  # count leaves the send ending just past the gap depends on how fast the code is, so a range is
  # played, and the test says it reached the case it is about.
  CROWDED = (56..80).step(2).to_a
  FEW = 20

  DISPLAY_SETTINGS = 0x04000000
  SPRITES_ON = 0x1000
  SCREEN_OFF = 0x80

  private def rom(things_sorted)
    built = VBlank.game "GAPCOLORS", consoles: %i[gba] do
      screen :tiled
      %w[a b].each do |prefix|
        15.times do |at|
          colors = (0...15).to_h do |place|
            [("123456789abcdef"[place]), format("#%02X%02X%02X", 40 + (prefix == "a" ? 0 : 90) + (at * 6), 20 + (place * 14), 200 - (at * 10))]
          end
          image(:"#{prefix}#{at}", **colors) { "123456789abcdef1\n" * 8 }
        end
      end
      image(:gap_block, "#" => :red) { "########\n" * 8 }
      things = Array.new(capacity: things_sorted)
      draw_in_order(things)
      first = scene(GapColorsShelf, "a")
      second = scene(GapColorsShelf, "b")
      now = 0
      pass = 0
      game_loop do
        pass += 1
        now = 1 if pass == things_sorted + 5
        things << GapColorsThing.new((pass * 13) % 200, (pass * 37) % 120) if pass <= things_sorted
        things.each(&:flip_over)
        tint :red, 30
        showing = now
        first.update if showing == 0
        second.update if showing == 1
      end
    end
    built.build_rom(out: StringIO.new, err: StringIO.new, profile: false)
  end

  # What the display showed at the end of each pass from just before the screen changes: how many colour writes
  # landed on a row being drawn while the sprites were on, and whether the sprites were on.
  Shown = Data.define(:colors_on_drawn_rows, :sprites_on)

  private def passes_around_the_switch(things_sorted)
    require_emulator!
    Dir.mktmpdir do |dir|
      path = File.join(dir, "gap_colors.gba")
      rom(things_sorted).write(path)
      probe = RubyGBAEmulator::Probe.new(path)
      probe.watch_display
      settings = 0
      (things_sorted + 11).times.filter_map do |pass|
        already = probe.display_writes.size
        probe.step(1)
        torn = probe.display_writes.drop(already).count do |write|
          settings = write.value if write.kind == :register && write.address == DISPLAY_SETTINGS
          write.kind == :colour && write.on_screen? && settings.anybits?(SPRITES_ON) && settings.nobits?(SCREEN_OFF)
        end
        Shown.new(colors_on_drawn_rows: torn, sprites_on: settings.anybits?(SPRITES_ON)) if pass >= things_sorted + 3
      end
    end
  end

  def test_screen_colors_sent_late_in_the_gap_never_land_on_a_drawn_row_while_the_sprites_show
    played = CROWDED.to_h { |things| [things, passes_around_the_switch(things)] }

    assert_equal [0], played.values.flatten.map(&:colors_on_drawn_rows).uniq,
                 "the new colours reached rows of a picture that was showing the old ones"
    assert(played.values.any? { |passes| passes.any? { |pass| !pass.sprites_on } },
           "no count of things pushed the send past the gap, so the test did not reach what it is about")
  end

  def test_screen_colors_sent_inside_the_gap_leave_no_picture_without_its_sprites
    passes = passes_around_the_switch(FEW)

    assert_equal 0, passes.sum(&:colors_on_drawn_rows)
    assert(passes.all?(&:sprites_on), "a send that fit in the gap switched the sprites off for a picture")
  end

  # In a border the sprites cannot go off, since the border is sprites. The game's own start eight rows down, and
  # a border takes at most eight lists of three colours, so the send is over before it reaches them.
  BORDER_ROWS = 8

  private def bordered_rom(things_sorted)
    game = VBlank.game "GAPBORDER", consoles: %i[gbc gba], variants: { gba: :color_screen } do
      screen :tiled
      border("#" => :blue, "." => :yellow) { "#.\n.#\n" }
      image(:gap_block, "#" => :white) { "########\n" * 8 }
      names = %i[red green cyan magenta orange gray]
      8.times do |at|
        image(:"a#{at}", "#" => names.rotate(at)[0], "o" => names.rotate(at)[1], "x" => names.rotate(at)[2]) { "#o#xx#o#\n" * 8 }
        image(:"b#{at}", "#" => names.rotate(at + 3)[0], "o" => names.rotate(at + 3)[1], "x" => names.rotate(at + 3)[2]) { "#o#xx#o#\n" * 8 }
      end
      crowd = pool :crowd, x: 0, y: 0, capacity: things_sorted, image: :gap_block
      draw_in_order(crowd)
      things_sorted.times { |at| crowd.spawn(x: 150, y: (at * 37) % 100) }
      state = 0
      pass = 0
      scene(:one) { 8.times { |at| sprite :"a#{at}", at: [at * 12, at * 16] } }
      scene(:two) { 8.times { |at| sprite :"b#{at}", at: [at * 12, at * 16] } }
      game_loop do
        pass += 1
        state = 1 if pass == 40
        crowd.each { |thing| thing.y = 127 - thing.y }
        tint :red, 30
        call({ 0 => :one, 1 => :two }, number: :state)
      end
    end
    game.build_rom(console: :gba, out: StringIO.new, err: StringIO.new, profile: false)
  end

  def test_in_a_border_the_screen_colors_are_sent_above_the_games_first_row
    require_emulator!
    rows = (80..90).step(2).flat_map do |things|
      Dir.mktmpdir do |dir|
        path = File.join(dir, "gap_border.gba")
        bordered_rom(things).write(path)
        probe = RubyGBAEmulator::Probe.new(path)
        probe.step(30)
        probe.watch_display
        probe.step(30)
        probe.display_writes.select { |write| write.kind == :colour && write.on_screen? }.map(&:row)
      end
    end

    assert_operator rows.max.to_i, :<, BORDER_ROWS, "the colours reached rows of the game's screen: #{rows.uniq.sort}"
  end
end
