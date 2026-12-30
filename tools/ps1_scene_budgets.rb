#!/usr/bin/env ruby
# frozen_string_literal: true

# Measures what a PlayStation scene affords, in Beetle PSX: the sizes the PlayStation's page tells
# an author (Console::Answers::PS1::SCENE_BUDGETS). It builds the scene of each row at each size and
# prints the frames of work a pass of it takes. Run it after a change to how a place is drawn:
#
#   ruby -Ilib -Iruby-ps1-emulator/lib tools/ps1_scene_budgets.rb
#
# A size can be given to try another one: `... tools/ps1_scene_budgets.rb small_faces 700`.

require "stringio"
require "vblank"

# The scenes the budgets are of. Each is the dearest kind of its row: a face lit by a shading costs
# more to draw than one in a plain color, and a camera that moves every pass has every point turned
# again every pass.
module PS1SceneBudgets
  # The side of a face in the scene's units. Seen by the camera of #faces on the 320-pixel screen,
  # one unit is about 15 pixels across.
  SMALL = 1.0
  LARGE = 3.0

  # The rows of faces: how large each face is, the perspective its drawing names (nil for none
  # named, which is the default), and whether it is in fog.
  FACE_ROWS = {
    small_faces: [SMALL, :none],
    large_faces: [LARGE, :none],
    small_faces_in_perspective: [SMALL, nil],
    large_faces_in_perspective: [LARGE, nil],
    small_faces_in_fog: [SMALL, :none, true],
    large_faces_in_fog: [LARGE, :none, true]
  }.freeze

  # The faces lie in a lattice this many across and deep, each layer of it a little off the last.
  ACROSS = 14
  DEEP = 12
  LAYER_STEP = 0.3

  # The program whose scene is +size+ of the row +scene+: that many faces in one place, or that many
  # draw_place calls of a small box.
  def self.build(scene, size)
    case scene
    when :draw_place_calls then boxes(size, sorted: true)
    when :draw_place_calls_as_written then boxes(size, sorted: false)
    when :turned_draw_place_calls then boxes(size, sorted: true, turned: true)
    when :shaded_draw_place_calls then boxes(size, sorted: true, shaded: true)
    when :turned_shaded_draw_place_calls then boxes(size, sorted: true, turned: true, shaded: true)
    when :turning_board then turning_board(size, lit: true)
    when :turning_board_unlit then turning_board(size, lit: false)
    else faces(size, *FACE_ROWS.fetch(scene))
    end
  end

  # The frames every pass of the scene took, and the frames of work in one.
  Measurement = Data.define(:passes_by_frames, :frames_of_work)

  def self.measure(scene, size)
    result = build(scene, size).profile(out: StringIO.new, frames: 30)
    Measurement.new(result.passes_by_frames, (1 - result.idle_share) * result.frames / result.passes)
  end

  # +count+ faces of side +side+, lit by a shading, all turned to a camera above and in front that
  # circles them.
  def self.faces(count, side, bend, fogged = false)
    VBlank.build("FACES", console: :ps1, out: StringIO.new, err: StringIO.new, profile: false) do
      screen :bitmap, tear_free: true
      fog from: 6.0, to: 16.0, color: :gray if fogged
      shading :dusk, colors: %i[black orange white], levels: [[0, 0, 0], [0, 1, 2]]
      place :floor, shading: :dusk do
        count.times do |i|
          layer = i / (ACROSS * DEEP)
          left = (i % ACROSS) - (ACROSS / 2) + (layer * LAYER_STEP)
          near = ((i / ACROSS) % DEEP) - (DEEP / 2) + (layer * LAYER_STEP)
          face point(left, 0.0, near + side), point(left + side, 0.0, near + side),
               point(left + side, 0.0, near), point(left, 0.0, near),
               color: i.odd? ? :orange : :white, light: [1.0, 0.6, 0.6, 1.0]
        end
      end
      eye = viewer :eye, at: [0.0, 7.0, -8.0]
      eye.look_at [0, 0, 0]
      perspective = bend ? { perspective: bend } : {}
      game_loop do
        eye.orbit :left, around: [0.0, 0.0, 0.0], by: 0.5
        clear_screen :black
        draw_place :floor, seen_by: eye, **perspective
      end
    end
  end

  # +count+ boxes in a square, each drawn by a draw_place of its own, turning where +turned+,
  # and lit by a shading where +shaded+.
  def self.boxes(count, sorted:, turned: false, shaded: false)
    VBlank.build("BOXES", console: :ps1, out: StringIO.new, err: StringIO.new, profile: false) do
      screen :bitmap, tear_free: true
      shading :dusk, colors: %i[black orange white], levels: [[0, 0, 0], [0, 1, 2]] if shaded
      place(:box, shading: (:dusk if shaded)) { box size: 0.6, color: (shaded ? :white : :red) }
      eye = viewer :eye, at: [0.0, 7.0, -8.0]
      eye.look_at [0, 0, 0]
      across = Math.sqrt(count).ceil
      xs = Array.new(count) { |i| (i % across) - ((across - 1) / 2.0) }
      zs = Array.new(count) { |i| (i / across) - ((across - 1) / 2.0) }
      # a viewer of its own, only to hold which way the boxes face
      spin = viewer :spin, at: [0, 0, 0]
      game_loop do
        eye.orbit :left, around: [0.0, 0.0, 0.0], by: 0.5
        spin.turn :right, by: 3 if turned
        clear_screen :black
        way = turned ? spin.facing : nil
        xs.each_with_index { |x, k| draw_place :box, at: [x, 0.0, zs[k]], facing: way, seen_by: eye, sorted: sorted }
      end
    end
  end

  # A board of checkers seen from a corner as the camera circles it, with +count+ pieces of twelve
  # sides on it, each turning, lit as it turns where +lit+.
  def self.turning_board(count, lit:)
    VBlank.build("BOARD", console: :ps1, out: StringIO.new, err: StringIO.new, profile: false) do
      screen :bitmap, tear_free: true
      place :board do
        box size: [8, 0.4, 8], at: [0, -0.2, 0], color: :orange
        # the dark squares, flat on its top
        8.times do |row|
          8.times do |column|
            next if (row + column).even?

            left = column - 4
            near = row - 4
            face point(left, 0, near + 1), point(left + 1, 0, near + 1),
                 point(left + 1, 0, near), point(left, 0, near), color: :gray
          end
        end
      end
      place(:piece) { disc radius: 0.4, height: 0.2, sides: 12, color: :red }
      eye = viewer :eye, at: [-4, 6, -6]
      eye.look_at [0, 0, 0]
      spin = viewer :spin, at: [0, 0, 0]
      game_loop do
        eye.orbit :left, around: [0, 0, 0], by: 0.5
        spin.turn :right, by: 3
        clear_screen :black
        draw_place :board, seen_by: eye
        count.times do |k|
          at = [(k % 8) - 3.5, 0, (k / 8) - 3.5]
          draw_place :piece, at: at, facing: spin.facing, seen_by: eye, lit: lit
        end
      end
    end
  end
end

if $PROGRAM_NAME == __FILE__
  given = ARGV.empty? ? nil : [ARGV.fetch(0).to_sym, Integer(ARGV.fetch(1))]
  rows = VBlank::Console::Answers::PS1::SCENE_BUDGETS.flat_map do |budget|
    [[budget.scene, budget.at_60], [budget.scene, budget.at_30]]
  end
  (given ? [given] : rows).each do |scene, size|
    measured = PS1SceneBudgets.measure(scene, size)
    puts format("%-30s %5d  frames of work a pass %.2f  passes by frames %s",
                scene, size, measured.frames_of_work, measured.passes_by_frames)
  end
end
