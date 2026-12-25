# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error at each line of a game that asks for something the console it is built for
        # cannot do. The message names what the line asks for and the console, then why:
        #
        # > <what the line asks for>, and a <console> cannot: <why>
        #
        # The part after `cannot:` is that console's own answer for the verb, and it names the
        # part of the hardware the console lacks (each console's page lists every verb's answer).
        # A game built for more than one console hears, on each build, only what that console
        # cannot do. The Game Boy Advance does every verb, so a game for it alone never sees this.
        #
        # To fix it, take the line out of the build for that console (ask `built_for?` around
        # it), do the same thing another way the console can, or build the game for other
        # consoles only.
        #
        # One warning here is about sprites, not a verb. A console that draws only so many sprites
        # on one row of the screen leaves the rest of that row out:
        #
        # > <count> pieces of sprites stand on row <row> of the screen at once. A <console> draws
        # > <most> on any one row and leaves the rest out of it. To fix this, move some of them to
        # > another row, or use fewer letters there.
        #
        # A console that also draws only so many pixels of sprites on a row (the Sega Genesis) is
        # told of both:
        #
        # > <count> sprites stand on row <row> of the screen at once, <pixels> pixels across. A
        # > <console> draws <most> sprites and <most> pixels on any one row and leaves the rest out
        # > of it. To fix this, move some of them to another row, or use fewer letters there.
        #
        # It is given for sprites that never move, such as a line of tiled text, since those are
        # the ones the build can count. Sprites that one pass never shows together, such as two
        # messages in the arms of one `if`, count as the larger of them.
        #
        #--
        # A game told at each line that asks for something its console cannot do, in the words that
        # console's answers have for the verb: an error, before anything is made. What a console
        # cannot do is the answers' to say (Console::Answers#refusals), and this only reports it.
        # Nothing is shown differently on any console, so nothing is only warned of but a crowded
        # row (below).
        #
        # It asks the console the program was made for, through its kit, so a game for two
        # consoles hears on each build only what that console cannot do. The Advance does every
        # verb and has every part of one, so a game for it alone is never told anything here.
        #
        # One thing is not a verb's: a console that draws only so many sprites on one row of the
        # screen leaves the rest out of that row. Where sprites that never move — a line of tiled
        # text, say — put more than that on a row, that row is named.
        #++
        class ConsoleAnswers
          NAME = :console_answers
          PLAIN_NAME = "something the console cannot do"

          # +leaves_unmade+ says nothing of what only the console's own build does not make yet,
          # for a program a computer's build plays.
          def initialize(leaves_unmade: false)
            @leaves_unmade = leaves_unmade
          end

          def detect(program)
            return [] unless program.kind == :program

            # A build for a computer reads as many players as any build reads, not the console's
            # controllers (Nodes::Program#described_build).
            console = program.described_build
            nodes = program.walk.to_a
            refusals = Console.for(console.name).answers.refusals(nodes, console)
            refusals = refusals.reject { |refusal| refusal.because == :not_made } if @leaves_unmade
            refused = refusals.map do |refusal|
              Finding.new(check: NAME, severity: :error, node: refusal.node, message: refusal.words)
            end
            refused + crowded_rows(program, nodes, console)
          end

          # The rows +drawn+ has more on than the console draws where +program+ did not, one for
          # each scene. A build that draws some of +program+'s words another way (IR::TextLines)
          # adds these to what #detect found in +program+.
          def rows_newly_crowded(program, drawn)
            console = drawn.described_build
            already = scene_rows(program, program.walk.to_a, console).flat_map do |of_scene|
              of_scene.crowded.map { |crowded| [of_scene.scene, crowded.row, crowded.only_with_full_numbers] }
            end.to_set
            scene_rows(drawn, drawn.walk.to_a, console).filter_map do |of_scene|
              new = of_scene.crowded.reject do |crowded|
                already.include?([of_scene.scene, crowded.row, crowded.only_with_full_numbers])
              end
              crowded_finding(of_scene, row_to_warn_of(new), drawn, console) unless new.empty?
            end
          end

          private

          # What one sprite takes of one row of the screen: how many of the console's sprite pieces,
          # and how many pixels of sprite across.
          Taken = Data.define(:pieces, :pixels)

          NOTHING_TAKEN = Taken.new(pieces: 0, pixels: 0)

          # A scene's sprites that never move (+objects+), the most they take of each row of the
          # screen (+on_row+: row => { sprite's name => Taken }), and +crowded+, the rows of them
          # with more than the console draws shown at once (CrowdedRow), highest first.
          SceneRows = Data.define(:scene, :objects, :on_row, :crowded)

          # A row with more shown at once than the console draws: its number, what it holds then
          # (Taken), and whether it is over only when every live number fills all its places. A
          # number that is shorter leaves its first places blank, and a blank place takes nothing.
          CrowdedRow = Data.define(:row, :held, :only_with_full_numbers)

          # Rows of the screen where sprites that never move — their place and picture written in
          # the program — come to more than +console+ draws on one row in one scene, each row named
          # once. Only what one pass can show is counted (ShownTogether). A console whose rows the
          # build does not count (Console::Description#sprites_a_row) is told nothing.
          def crowded_rows(program, nodes, console)
            scene_rows(program, nodes, console).filter_map do |of_scene|
              crowded = row_to_warn_of(of_scene.crowded)
              crowded_finding(of_scene, crowded, program, console) if crowded
            end
          end

          # The one of a scene's +rows+ a warning names: the highest that loses sprites whatever
          # the numbers are, and else the highest.
          def row_to_warn_of(rows) = rows.find { |crowded| !crowded.only_with_full_numbers } || rows.first

          def scene_rows(program, nodes, console)
            return [] unless console.sprites_a_row

            pictures = nodes.select { |node| node.kind == :bitmap }.to_h { |node| [node.name, node] }
            shown = ShownTogether.new(program)
            places = {} # picture name => the entries a console that counts pixels cuts it into
            nodes.select { |node| node.kind == :object && fixed?(node) }.group_by(&:scene).map do |scene, objects|
              on_row = Hash.new { |rows, row| rows[row] = {} } # row => { sprite's name => what it takes of it }
              unreached = {} # a digit's place a number need not reach => what it takes of each row until then
              objects.each do |obj|
                next unless pictures[obj.poses.first]

                take_rows(on_row, obj, pictures, console, places)
                blank = unreached_poses(obj)
                unreached[obj.name] = rows_taken(obj, blank, pictures, console, places) if blank
              end
              SceneRows.new(scene: scene, objects: objects, on_row: on_row,
                            crowded: each_crowded_row(on_row, unreached, shown, console))
            end
          end

          def crowded_finding(of_scene, crowded, program, console)
            Finding.new(check: NAME, severity: :warning,
                        node: blamed_on_row(of_scene.objects, of_scene.on_row.fetch(crowded.row), program),
                        message: crowded_words(crowded, console))
          end

          # What a digit's place shows while its number is too short to reach it (the names of
          # pictures, none where the place is hidden until then), or nil for a sprite that always
          # shows what it shows.
          def unreached_poses(obj) = (obj.words[1] if obj.words && obj.words.first.nil?)

          # Adds to each row of +on_row+ that +obj+ covers the most it takes of it. A console that
          # counts pixels of sprite on a row (the Genesis) takes one piece for each entry of its
          # table a picture is cut into, and that entry's whole width; any other counts pieces
          # eight pixels wide.
          def take_rows(on_row, obj, pictures, console, places)
            unless console.sprite_pixels_drawn_a_line
              picture = pictures.fetch(obj.poses.first)
              taken = Taken.new(pieces: (picture.width + 7) / 8, pixels: picture.width)
              (obj.y.value...(obj.y.value + picture.height)).each { |row| on_row[row][obj.name] = taken }
              return
            end

            rows_taken(obj, obj.poses, pictures, console, places).each { |row, taken| on_row[row][obj.name] = taken }
          end

          # The most of each row (row => Taken) that +obj+ takes showing any of +poses+, its pieces
          # and its pixels each, since the picture with the most of one need not have the most of
          # the other. An entry wholly to the side of the screen is never sent to a console that
          # counts pixels, so it is not counted: a sprite that never moves in the program never
          # moves on the screen.
          def rows_taken(obj, poses, pictures, console, places)
            poses.filter_map { |name| pictures[name] }.reduce({}) do |most, picture|
              most.merge(rows_of_picture(obj, picture, console, places)) do |_, one, other|
                Taken.new(pieces: [one.pieces, other.pieces].max, pixels: [one.pixels, other.pixels].max)
              end
            end
          end

          # What +obj+ takes of each row (row => Taken) on a console that counts pixels, showing
          # +picture+.
          def rows_of_picture(obj, picture, console, places)
            entries = places[picture.name] ||= Backends::SpriteLines.picture_places(
              Assets::Image.of(picture), piece_height: Backends::SpritePieces::SIZE, shape: console.sprite_piece_shape
            )
            entries.each_with_object({}) do |(across, down, width, height), rows|
              left = obj.x.value + across
              next if left + width <= 0 || left >= console.screen_width

              top = obj.y.value + down
              (top...(top + height)).each do |row|
                before = rows.fetch(row, NOTHING_TAKEN)
                rows[row] = Taken.new(pieces: before.pieces + 1, pixels: before.pixels + width)
              end
            end
          end

          # Each row on the screen with more than the console draws shown at once (CrowdedRow),
          # highest first. A row whose sprites fit all together is not asked which of them show
          # together.
          def each_crowded_row(on_row, unreached, shown, console)
            return enum_for(__method__, on_row, unreached, shown, console) unless block_given?

            answers = {} # what a row holds => its answer, since rows holding the same answer the same
            on_row.keys.select { |row| row.between?(0, console.screen_height - 1) }.sort.each do |row|
              full = on_row.fetch(row)
              short = full.to_h { |name, taken| [name, unreached[name]&.fetch(row, NOTHING_TAKEN) || taken] }
              held, fits_short = answers.fetch([full, short]) do
                over = held_past_row(full, shown, console)
                answers[[full, short]] = [over, over && !held_past_row(short, shown, console)]
              end
              yield CrowdedRow.new(row: row, held: held, only_with_full_numbers: fits_short) if held
            end
          end

          # What of +taken+ shows at once where that is more than a row holds, or nil.
          def held_past_row(taken, shown, console)
            return unless over_row?(sum_taken(taken.values), console)

            pieces = shown.largest(taken.keys) { |name| taken.fetch(name).pieces }
            held = sum_taken(taken.values_at(*pieces))
            return held if over_row?(held, console)
            return unless console.sprite_pixels_drawn_a_line

            pixels = shown.largest(taken.keys) { |name| taken.fetch(name).pixels }
            held = sum_taken(taken.values_at(*pixels))
            held if over_row?(held, console)
          end

          def sum_taken(all) = Taken.new(pieces: all.sum(&:pieces), pixels: all.sum(&:pixels))

          def over_row?(taken, console)
            taken.pieces > console.sprites_a_row ||
              (!console.sprite_pixels_drawn_a_line.nil? && taken.pixels > console.sprite_pixels_drawn_a_line)
          end

          def crowded_words(crowded, console)
            row = crowded.row
            taken = crowded.held
            fix = "To fix this, move some of them to another row, or use fewer letters there."
            unless console.sprite_pixels_drawn_a_line
              return "#{taken.pieces} pieces of sprites stand on row #{row} of the screen at once. A " \
                     "#{console.title} draws #{console.sprites_a_row} on any one row and leaves the rest out of it. #{fix}"
            end

            draws = "A #{console.title} draws #{console.sprites_a_row} sprites and " \
                    "#{console.sprite_pixels_drawn_a_line} pixels on any one row and leaves the rest out of it."
            if crowded.only_with_full_numbers
              return "If every number fills all its places, row #{row} of the screen can hold #{taken.pieces} " \
                     "sprites at once, #{taken.pixels} pixels across. #{draws} To fix this, give each number a " \
                     "smaller `digits:`. If the numbers need all their places, move some of them to another row."
            end

            "#{taken.pieces} sprites stand on row #{row} of the screen at once, #{taken.pixels} pixels across. " \
              "#{draws} #{fix}"
          end

          # The sprite a crowded row's finding names, the one furthest right of those on it, which
          # is where the row runs out.
          def blamed_on_row(objects, taken, program)
            blamed = objects.select { |obj| taken.key?(obj.name) }.max_by { |obj| obj.x.value }
            blamed.respond_to?(:source) ? blamed : program
          end

          def fixed?(obj)
            [obj.x, obj.y].all? { |part| part.kind == :int } && (obj.pose.kind == :int || !obj.words.nil?)
          end
        end
      end
    end
  end
end
