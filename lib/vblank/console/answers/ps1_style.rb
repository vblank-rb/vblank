# frozen_string_literal: true

module VBlank
  module Console
    module Answers
      # What the PlayStation's page says of how a PlayStation game looks and what a scene affords.
      module PS1
        # How much a scene can draw in one pass at 60 and at 30 pictures a second, one row of the
        # page's table: +words+ is what is counted, +at_60+ and +at_30+ how many of them.
        SceneBudget = Data.define(:scene, :words, :at_60, :at_30)

        # Round numbers with room left for the game's own code. tools/ps1_scene_budgets.rb builds
        # the scene of each row and measures it, and a test of the PlayStation's run holds each
        # scene to its rate.
        SCENE_BUDGETS = Ractor.make_shareable([
          SceneBudget.new(:small_faces, "straight faces, about 15 pixels across", 500, 1000),
          SceneBudget.new(:large_faces, "straight faces, about 45 pixels across", 180, 400),
          SceneBudget.new(:small_faces_in_perspective, "faces in perspective, about 15 pixels across", 450, 900),
          SceneBudget.new(:large_faces_in_perspective, "faces in perspective, about 45 pixels across", 40, 100),
          SceneBudget.new(:small_faces_in_fog, "faces in fog, about 15 pixels across", 500, 1000),
          SceneBudget.new(:large_faces_in_fog, "faces in fog, about 45 pixels across", 180, 400),
          SceneBudget.new(:draw_place_calls, "`draw_place` calls with `at:`, each of a small `box`", 50, 100),
          SceneBudget.new(:draw_place_calls_as_written, "the same calls with `sorted: false`", 80, 180),
          SceneBudget.new(:turned_draw_place_calls, "`draw_place` calls with `at:` and `facing:`, of the same `box`", 35, 70),
          SceneBudget.new(:shaded_draw_place_calls, "`draw_place` calls with `at:`, each of a small `box` that a shading lights", 45, 90),
          SceneBudget.new(:turned_shaded_draw_place_calls, "the same calls with `facing:`, all turned one way", 30, 60)
        ])

        def self.scene_budget_rows
          SCENE_BUDGETS.map { |budget| "| #{budget.words} | #{budget.at_60} | #{budget.at_30} |" }.join("\n")
        end

        #--
        # The corners move because the graphics chip takes each vertex as a whole pixel, and a
        # picture bends on a slanted face because the chip maps textures with no perspective
        # correction (psx-spx, "GPU Render Polygon Commands"). Both are the console's own look.
        #++
        LOOK = <<~'MARKDOWN'
          ## What a PlayStation game looks like

          A game for the PlayStation alone is a 3D scene seen by a camera, unless its author asks for a
          flat one. A game for other consoles too has one look on all of them, unless its author asks for
          3D, or for each console to look its best. "Isometric" and "seen at an angle" do not ask for 3D.

          Give a 3D scene the console's own look:

          - Few faces and corners that show: a round thing of 8 to 12 `sides:`, a board of flat squares.
          - Plain colors or small pictures (16, 32 or 64 pixels a side), lit from above.
          - Corners that move by a pixel as the camera moves. The console draws them that way, so leave them.
          - Pictures that bend a little on a face that leans away.

          ### What a scene is made of

          - `screen :bitmap, tear_free: true` is a picture of 320 × 240. On each pass: `clear_screen`, then
            the places, then the text.
          - `place` holds shapes: `box`, `disc` and `ball`, or `point` and `face` for a shape of your own.
            Each takes a `color:` or a `picture:` (an `image`; a `ball` takes a color only). `box`, `disc`
            and `ball` come lit. For light that changes across a face, give the place a `shading`.
          - `viewer` is the camera. `orbit` circles a spot, `glide_to` moves to another view and `look_at`
            turns to a thing that moves.
          - `draw_place :name, seen_by: eye` draws a place. Make each thing that moves (a piece, a cursor
            square) a place of its own, and draw each copy of it with `at:` and `facing:`.
          - `draw_text` and `draw_number` after the places are on top of the scene. `screen_spot` gives the
            pixel where a point of the scene shows, for a mark or a label.
          - Trees, people and signs are flat squares with see-through pictures, each a place drawn with
            `facing: eye.upright_facing`. Drawn one after another, they go farthest first on their own.
          - A sky is painted before the places: bands of `fill_rect` for a blend, and far hills as a
            picture slid by `eye.heading`.
          - `places.md` tells each of these in full.

          ### Rules of the drawing

          - Shapes drawn with `at:` or `facing:`, one after another, are drawn farthest first. Thus you can
            write them in any order. A place drawn without `at:` and `facing:` is drawn where you write it,
            and it covers what was drawn before. So write a board or a floor first.
          - A place with pictures or a shading is drawn in perspective unless the call says otherwise. That
            keeps its pictures and light in place, and costs many times more on a face that is large on screen.
            So cut a big floor or wall into faces of 64 pixels or less on screen, and write `perspective: :none`
            on its `draw_place`: cheap, and it looks almost the same. Name no perspective for a larger face
            whose picture or light changes across it, or for a face that itself goes from dark to full light.
            A place of plain colors with no shading is drawn with `:none` already.
          - In a spot picked between two Arrays (`turn == 0 ? red_view : white_view`), write every number as
            a fraction: `0.0`, not `0`.
          - For clean edges, make a picture 64 pixels or less each way, and lay it once on a face. A larger
            picture, a repeated one, and one in a place that `change_picture` changes can show dots of their
            first row or column along the far edges of a face.

          ### A complete example

          A board, sixteen pieces, a camera that swings from side to side and a line of text:

          ```ruby
          Board = VBlank.game "BOARD", consoles: %i[ps1] do
            screen :bitmap, tear_free: true

            place :board do
              box size: [8, 0.4, 8], at: [0, -0.2, 0], color: :orange # its top is at height 0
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
            place(:red) { disc radius: 0.4, height: 0.2, sides: 10, color: :red }
            place(:white) { disc radius: 0.4, height: 0.2, sides: 10, color: :white }

            eye = viewer :eye, at: [-4, 6, -6]
            eye.look_at [0, 0, 0]
            to_right = true

            game_loop do
              if to_right
                eye.glide_to [4, 6, -6], looking_at: [0, 0, 0], frames: 180
              else
                eye.glide_to [-4, 6, -6], looking_at: [0, 0, 0], frames: 180
              end
              to_right = !to_right unless eye.gliding?

              clear_screen :black
              draw_place :board, seen_by: eye
              # The pieces are drawn farthest first, in any order the game writes them.
              4.times do |k|
                left = (2 * k) - 3.5
                draw_place :white, at: [left, 0, 3.5], seen_by: eye
                draw_place :white, at: [left + 1, 0, 2.5], seen_by: eye
                draw_place :red, at: [left, 0, -2.5], seen_by: eye
                draw_place :red, at: [left + 1, 0, -3.5], seen_by: eye
              end
              draw_text "RED TO PLAY", :center, 8, :white
            end
          end
          ```
        MARKDOWN

        # How much a scene affords, after LOOK on the page.
        def self.budget_words
          <<~MARKDOWN
            ### What a scene affords

            A pass of the game loop that fits in one frame gives 60 pictures a second, and one that takes two
            gives 30. Plan with these, counting the faces turned to the camera (a closed shape shows about
            half of its faces):

            | in one pass | 60 a second | 30 a second |
            |---|---|---|
            #{scene_budget_rows}

            A straight face is a plain color in a place with no shading, or any face drawn with
            `perspective: :none`. A face in perspective has a picture or a shading and is drawn without that.
            Each row is a scene of one kind alone: a scene of two kinds shares the frame between them. A board
            of 64 squares, 24 discs of 12 sides and a moving camera take under half a frame. When the 24 discs
            turn one way, the same scene takes under two thirds of a frame.

            A shape that `facing:` turns gets new light only when it faces a different way than the last shape
            drawn of its place. Under a shading, boxes that each turn their own way take about twice the time
            that they take with `lit: false`. With no shading, they take about a fifth more. To spend less time
            on this, give the line `lit: false`. Then the light turns with the shape, and in a place with a
            shading there is no light. `vblank profile` tells what a game takes.
          MARKDOWN
        end
      end
    end
  end
end
