# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A row of the screen with more sprites than the console draws, on a console that counts
        # them: the Game Boy Color, the Super Nintendo and the Sega Genesis. Some sprites on such a
        # row lose pieces. The Game Boy Advance has a limit of its own too, in time per row
        # (GBATEK, "OBJs per line"). It is not counted yet, so it is not checked there.
        #
        # The build stops where it knows the picture is wrong: sprites that never hide and never
        # move lose a part that a player can see.
        #
        # > Row <number> of the screen holds <number> sprite pieces.
        #
        # Where it cannot know that, it warns: a sprite on the row can hide or move, or a test on a
        # line of text cannot be read, but they can all stand there at once.
        #
        # > Row <number> of the screen can hold <number> sprite pieces.
        #
        # A Super Nintendo's row can also be past its limit of strips, and a Sega Genesis's past its
        # pixels across, and the message then counts those. A console's sprite table has places for
        # so many pieces in all, and past them a piece is not drawn:
        #
        # > The sprites on the screen take <number> places in the sprite table.
        #
        # A row that loses only see-through pixels, or pixels behind another sprite, is told
        # nothing. Arrays of Structs and places that the game works out are not counted here:
        # `vblank run` tells of those rows as they happen.
        #
        # To fix this, put fewer sprites on the row. `screen :tiled, allow_crowded_rows: true`
        # turns the check off, for a game whose author has seen the row and accepts it.
        #
        #--
        # The words are the run's (Backends::CrowdedRows.message), so a row reads the same at
        # build and as the game plays. The count is Backends::SpriteLines', over the pictures cut as
        # the build cuts them (SpriteLines.places_built), which asks the console's build where it
        # cuts its own way. It is asked only for a row that the widths of the pictures can fill.
        #++
        class CrowdedSpriteRows
          NAME = :crowded_sprite_rows
          PLAIN_NAME = "a row with more sprites than the console draws"
          TOPIC = :sprites

          # The most ways of showing their pictures that the certain sprites of a row are tried in.
          MOST_POSE_CHOICES = 64

          # What can hide a sprite, put something over one, or change a colour a player compares it
          # with. A program with one of these has no row the build is sure of.
          COVERS_OR_RECOLORS = %i[layers place_bar hide_sprites fade tint pixelate shade_outside show_light_now inside
                                  see_through see_through_layer see_through_split draw_place fill_face raw
                                  affine_background box_background background_colors color_list_holds copy_tiles
                                  copy_owed_tiles tile_run load_sprite_tiles show_held_tiles picture_groups
                                  show_picture_group load_table_group].freeze

          # A sprite of the game's setting up: where it stands as the game starts, the pictures it
          # can show, and +certain+ where nothing can hide, move, turn or recolour it.
          Standing = Data.define(:object, :x, :y, :poses, :certain)

          # A row past the limit: the scene it is of, the row (CrowdedRows::Row, each sprite
          # known by its place in the scene's Standing list), +certain+ where the build stops for
          # it, and +only_full_numbers+ where only numbers that fill all their places put it past.
          Crowd = Data.define(:scene, :standing, :row, :certain, :only_full_numbers)

          # A sprite table with too few places for a scene's sprites: the sprites, how many places
          # they take of +most+, the places in the Standing list of those that lose pixels, and
          # +certain+ where the build stops for it.
          FullTable = Data.define(:scene, :standing, :taken, :most, :losing, :certain)

          def detect(program)
            return [] unless program.kind == :program

            analysis = analysis_of(program) or return []
            (findings(analysis.crowds, program) + analysis.full_tables.map { |table| table_finding(table, program) }).uniq(&:message)
          end

          # Must the console's build of +program+ come before this check? A console whose build cuts
          # the sprite pictures in ways of its own (Console::Kit#build_cuts_sprite_pictures?) has to
          # be asked for the cuts, and lowering the game here to learn them would lower it twice. So
          # the check waits where something can be past a limit at all.
          def waits_for_build?(program)
            return false unless program.kind == :program

            analysis = analysis_of(program) or return false
            analysis.build_cuts_pictures? && analysis.can_pass_limit?
          end

          # The rows +drawn+ has that +program+ did not, one warning for each scene. A build that
          # draws some of +program+'s words another way (IR::TextLines) adds these to what #detect
          # found in +program+. They are warnings, since the build chose the drawing and not the
          # author, and it has been made by then.
          def rows_newly_crowded(program, drawn)
            already = crowds(program).map { |crowd| [crowd.scene, crowd.row.line, crowd.only_full_numbers] }.to_set
            new = crowds(drawn).reject { |crowd| already.include?([crowd.scene, crowd.row.line, crowd.only_full_numbers]) }
            findings(new.map { |crowd| crowd.with(certain: false) }, drawn)
          end

          private

          # One finding for each scene: the row that stops the build where one does, else the
          # highest that is past whatever its numbers are, else the highest.
          def findings(crowds, program)
            named = crowds.group_by(&:scene).values.map do |of_scene|
              of_scene.min_by { |crowd| [crowd.certain ? 0 : 1, crowd.only_full_numbers ? 1 : 0, crowd.row.line] }
            end
            named.map { |crowd| finding(crowd, program) }.uniq(&:message)
          end

          def crowds(program) = analysis_of(program)&.crowds || []

          def analysis_of(program)
            console = program.described_build
            limit = Backends::SpriteLines::Limit.of(console)
            return unless console.sprites_a_row && limit && !program.crowded_rows_allowed

            Analysis.new(program, console, limit)
          end

          def finding(crowd, program)
            arrays = program.array_names
            names = SpriteWords.sprite_names(program)
            row = crowd.row.named { |at| SpriteWords.standing_words(crowd.standing[at].object, arrays, names) }
            console = program.described_build
            message = Backends::CrowdedRows.message(row, limit: Backends::SpriteLines::Limit.of(console),
                                                         console_title: console.title, note: note_on(crowd),
                                                         certain: crowd.certain)
            report(crowd, crowd.row.losing, message, program)
          end

          # What a finding about the sprite table of the screen the +scenes+ show is about.
          def self.table_subject(scenes) = [:sprite_table, scenes]

          def table_finding(table, program)
            arrays = program.array_names
            names = SpriteWords.sprite_names(program)
            losing = table.losing.map { |at| SpriteWords.standing_words(table.standing[at].object, arrays, names) }.uniq
            note = "These sprites never hide and never move, so they always lose pieces." if table.certain
            message = Backends::CrowdedRows.table_message(taken: table.taken, most: table.most, losing: losing, note: note,
                                                          console_title: program.described_build.title, certain: table.certain,
                                                          fewer_pieces: table.standing.size <= table.most)
            report(table, table.losing, message, program).with(subject: self.class.table_subject([table.scene].compact))
          end

          def report(crowd, losing, message, program)
            blamed = crowd.standing[losing.first].object
            Finding.new(check: NAME, severity: crowd.certain ? :error : :warning,
                        node: blamed.respond_to?(:source) ? blamed : program, message: message)
          end

          # What the build knows of a row that the run does not.
          def note_on(crowd)
            return "These sprites never hide and never move, so this row always loses pieces." if crowd.certain
            return unless crowd.only_full_numbers

            "This happens only if every number fills all its places. A smaller `digits:` on each number stops it."
          end

          # The crowded rows of one program on one console.
          class Analysis
            def initialize(program, console, limit)
              @program = program
              @console = console
              @limit = limit
              @pictures = program.walk.select { |node| node.kind == :bitmap }.to_h { |node| [node.name, node] }
              @images = {}
              @places = {}
            end

            def crowds
              scene_groups.flat_map { |scene, sprites| crowds_of(scene, sprites) }
            end

            # The scenes whose sprites take more places of the sprite table than it has (FullTable).
            # A console whose lowering warns of its own where it cannot be sure, counting the
            # pictures as it cuts them, takes only a certain answer here.
            def full_tables
              entries = @console.sprite_pieces_drawn_a_screen or return []

              scene_groups.filter_map do |scene, sprites|
                next unless table_can_fill?(sprites, entries)

                table = table_of(scene, sprites, entries)
                table if table && (table.certain || !@console.lowering_warns_of_full_sprite_table)
              end
            end

            # Can a row, or the sprite table, be past what the console draws? Asked of the pictures
            # alone (#most_by_line), so that no build is made to answer it.
            def can_pass_limit?
              entries = @console.sprite_pieces_drawn_a_screen
              scene_groups.any? do |_, sprites|
                (entries && table_can_fill?(sprites, entries)) || rows_past_limit(most_by_line(sprites), sprites).any?
              end
            end

            def build_cuts_pictures? = console_kit.build_cuts_sprite_pictures?

            private

            def console_kit = @console_kit ||= Console.for(@console.name)

            def shown = @shown ||= ShownTogether.new(@program)

            # Can +sprites+ take more places than the table's +entries+? A picture takes no more
            # places than its squares of 8×8, or four for each piece the game made it of. Where
            # the console's lowering warns of its own of a table that can fill, only sprites that
            # never hide or move are reported here, so only theirs are counted.
            def table_can_fill?(sprites, entries)
              counted = @console.lowering_warns_of_full_sprite_table ? sprites.select(&:certain) : sprites
              counted.sum { |sprite| sprite.poses.map { |name| most_places(name) }.max } > entries
            end

            def most_places(name)
              image = image_of(name)
              image.pieces ? image.pieces.size * 4 : ((image.width + 7) / 8) * ((image.height + 7) / 8)
            end

            # The sprites that can show in each scene, or in the game where it has none, in the
            # order of the sprite table.
            def scene_groups
              @scene_groups ||= begin
                by_scene = standing_sprites.group_by { |sprite| sprite.object.scene }
                everywhere = by_scene.fetch(nil, [])
                scenes = by_scene.keys.compact
                groups = scenes.empty? ? { nil => everywhere } : scenes.to_h { |scene| [scene, everywhere + by_scene.fetch(scene)] }
                groups.reject { |_, sprites| sprites.empty? }.transform_values { |sprites| front_first(sprites) }
              end
            end

            def table_of(scene, sprites, entries)
              most = sprites.each_with_index.to_h { |sprite, at| [at, sprite.poses.map { |name| places_taken(sprite, name) }.max] }
              place = sprites.each_index.to_h { |at| [sprites[at].object.name, at] }
              together = shown.largest(place.keys) { |name| most.fetch(place.fetch(name)) }.map { |name| place.fetch(name) }.sort
              taken = together.sum { |at| most.fetch(at) }
              return if taken <= entries

              sure = together.select { |at| sprites[at].certain }
              fewest = sure.sum { |at| sprites[at].poses.map { |name| places_taken(sprites[at], name) }.min }
              certain = fewest > entries && lost_however_posed?(sprites, sure) { |poses| table_losses(sprites, sure, poses, entries, sure: true) }
              chosen = certain ? sure : together
              losing = table_losses(sprites, chosen, poses_of_most_places(sprites, chosen), entries, sure: certain)
              return if losing.empty?

              FullTable.new(scene: scene, standing: sprites, taken: chosen.sum { |at| most.fetch(at) }, most: entries,
                            losing: losing, certain: certain)
            end

            def places_taken(sprite, name)
              Backends::SpriteLines.pieces_taking([[sprite.x, sprite.y, places(name)]], screen_width: @console.screen_width,
                                                                                        screen_height: @console.screen_height,
                                                                                        entry_reach: entry_reach).size
            end

            # Which sprites of +chosen+ showing +poses+ lose a pixel that would be seen because the
            # sprite table has no place for a piece of them.
            def table_losses(sprites, chosen, poses, entries, sure:)
              placed = chosen.zip(poses).map { |at, pose| [sprites[at].x, sprites[at].y, places(pose)] }
              cuts = Backends::SpriteLines.left_out(placed, limit: nil, table_entries: entries,
                                                            table_from: @console.sprite_table_filled_from, entry_reach: entry_reach,
                                                            screen_width: @console.screen_width, screen_height: @console.screen_height)
              (0...placed.size).select do |index|
                cuts[index]&.keys&.any? { |line| seen_missing?(line, index, placed, poses, cuts, sure) }
              end.map { |index| chosen[index] }
            end

            # The sprites that stand at a place written in the program as the game starts: a line of
            # text, a number, or a declared sprite that is shown from the start.
            def standing_sprites
              setup = setup_values
              @program.walk.select { |node| node.kind == :object }.filter_map { |node| standing(node, setup) }
            end

            def standing(node, setup)
              x = start_value(node.x, setup)
              y = start_value(node.y, setup)
              return unless x && y && shown_from_start?(node, setup)

              poses = node.pose.kind == :int ? [node.poses[node.pose.value]] : node.poses
              return unless poses.all? { |name| @pictures.key?(name) }

              Standing.new(object: node, x: x, y: y, poses: poses, certain: certain?(node))
            end

            # A line of text shown under a test counts as able to show. A declared sprite counts
            # where its own switch starts on.
            def shown_from_start?(node, setup)
              return true unless node.declared

              shown = own_visibility(node) || node.active
              factors(shown).all? { |factor| factor.kind != :var_ref || setup[factor.name] != 0 }
            end

            def factors(node) = ShownTogether.factors(node)

            def start_value(node, setup)
              case node.kind
              when :int then node.value
              when :var_ref then setup[node.name]
              end
            end

            def setup_values = @setup_values ||= Movement.start_values(@program)

            def frame_at = @frame_at ||= @program.children.index { |node| node.kind == :loop } || @program.children.length

            def moved
              @moved ||= begin
                frame = @program.children[frame_at]
                running = frame ? Movement.moved_names(@program, frame) : Set.new
                running
              end
            end

            def gates = @gates ||= Movement.scene_dispatch_tests(@program)

            def own_visibility(node) = Movement.visibility_without_scene_test(node, gates)

            # Nothing hides, moves, turns or recolours it, and nothing in the program can cover it.
            def certain?(node)
              return false if covered_or_recolored?

              shown = own_visibility(node) or return false
              return false unless factors(shown).all? { |factor| always_on?(factor) || words_on_every_pass?(factor, node) }
              return false if node.scene && !scene_exits.shown_until_button?(node.scene)
              return false unless [node.x, node.y, node.angle, node.scale].all? { |part| Movement.fixed?(part, moved) }

              node.angle.kind == :int && node.angle.value.zero? && node.scale.kind == :int && node.scale.value == 65_536 &&
                node.recolor.kind == :int && node.recolor.value == -1 && !node.layer_pick && !node.in_front &&
                !node.follows && !node.follows_each && !node.over_picture
            end

            def always_on?(factor)
              case factor.kind
              when :int then factor.value != 0
              when :var_ref then !moved.include?(factor.name) && setup_values[factor.name].to_i != 0
              else false
              end
            end

            # A line of text written straight in the game loop, or in its scene, has a flag that
            # says whether that pass wrote it (__words_shown_N). Is it written on every pass that
            # could show the line, and not only until the player presses a button?
            def words_on_every_pass?(factor, node)
              return false unless factor.kind == :var_ref && factor.name.start_with?("__words_shown_")
              return false if scene_exits.halts_without_button?

              writes = writes_of(factor.name)
              return false unless writes.all? { |write| write.kind == :set && write.value.kind == :int }

              bodies = [@program.children[frame_at], funcs[node.scene]].compact
              bodies.any? { |body| body.children.any? { |one| writes.include?(one) && one.value.value == 1 } }
            end

            # The statements that write the variable +name+. The program is read once for them all.
            def writes_of(name)
              @writes ||= @program.walk.each_with_object({}) do |statement, writes|
                Movement.written_by(statement).each { |written| (writes[written] ||= []) << statement }
              end
              @writes.fetch(name, [])
            end

            def funcs = @funcs ||= @program.children.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }

            def scene_exits = @scene_exits ||= SceneExits.new(@program)

            def covered_or_recolored?
              return @covered unless @covered.nil?

              @covered = !@program.start_file.nil? || @program.walk.any? do |node|
                COVERS_OR_RECOLORS.include?(node.kind) ||
                  (node.kind == :background && (node.from_file || node.in_front)) ||
                  (node.kind == :present_objects && !node.orders.empty?)
              end
            end

            # The order of the sprite table, the sprite in front first: the one the game declared
            # last is in front.
            def front_first(sprites)
              sprites.each_with_index.sort_by { |sprite, index| [table_places.fetch(sprite.object.name, index), index] }
                     .reverse.map(&:first)
            end

            # Each sprite's place in the order the program fills the sprite table, by its name.
            def table_places
              @table_places ||= (@program.walk.find { |node| node.kind == :present_objects }&.names || []).each_with_index.to_h
            end

            def crowds_of(scene, sprites)
              rows_possibly_over_limit(sprites).filter_map do |line, together|
                chosen = together.sort
                full = fullest_poses(line, sprites, chosen)
                row = lost_on(line, sprites, chosen, full, sure: false) or next

                sure = chosen.select { |at| sprites[at].certain }
                certain = !sure.empty? && lost_however_shown?(line, sprites, sure)
                row = lost_on(line, sprites, sure, fullest_poses(line, sprites, sure), sure: true) if certain
                Crowd.new(scene: scene, standing: sprites, row: with_mends(row, sprites), certain: certain,
                          only_full_numbers: !certain && blank_places_save?(line, sprites, chosen))
              end
            end

            # +row+ told the changes that make it whole, as a play tells it.
            def with_mends(row, sprites)
              line = row.line
              entries = @console.sprite_pieces_drawn_a_screen
              taken = sprites.sum { |sprite| sprite.poses.map { |name| places_taken(sprite, name) }.max }
              choices = row.taken.to_h { |at, amount| [at, choices_of(line, sprites, at, amount)] }
              row.with_mends(choices, @limit, entries ? [entries - taken, 0].max : 0)
            end

            def choices_of(line, sprites, at, amount)
              sprite = sprites[at]
              name = fullest_poses(line, sprites, [at]).first
              node = @pictures.fetch(name)
              alike = sprites.count { |other| other.poses == sprite.poses }
              stays = [sprite.object.x, sprite.object.y].all? { |part| Movement.fixed?(part, moved) } &&
                      (sprite.x % 8).zero? && (sprite.y % 8).zero?
              Backends::CrowdedRows::Choices.of(amount, picture: name, alike: alike, left: sprite.x, width: node.width,
                                                        height: node.height, places: places(name).size,
                                                        sides_only: drawn_at_sides_only?(name), stays_put: stays,
                                                        screen_width: @console.screen_width,
                                                        tallest: @console.sprite_piece_shape == :rectangles ? 32 : piece_height)
            end

            # Does the picture +name+ draw in no column but its first and last eight?
            def drawn_at_sides_only?(name)
              image = image_of(name)
              (8...(image.width - 8)).none? { |column| (0...image.height).any? { |row| color_at(name, column, row) } }
            end

            # The rows where the sprites one pass shows together are past the limit, each with the
            # most of them. A console whose build cuts pictures its own way is asked for its pieces
            # only where the pictures alone leave a row possible.
            def rows_possibly_over_limit(sprites)
              return [] if build_cuts_pictures? && rows_past_limit(most_by_line(sprites), sprites).first.nil?

              rows_past_limit(takes_by_line(sprites), sprites).to_a
            end

            def rows_past_limit(rows, sprites)
              rows.lazy.filter_map do |line, on_row|
                together = shown_together(on_row, sprites)
                [line, together] if together
              end
            end

            # Each row of the screen => each sprite on it (its place in +sprites+) => the most it
            # takes of the row in any of its pictures, by the pieces they are drawn in.
            def takes_by_line(sprites)
              by_line(sprites) { |sprite, name| takes_of(sprite, name) }
            end

            # The same before the console's build has cut anything: no cut takes more
            # (SpriteLines.most_taken_by_line).
            def most_by_line(sprites)
              return takes_by_line(sprites) unless build_cuts_pictures?

              by_line(sprites) do |sprite, name|
                Backends::SpriteLines.most_taken_by_line(image_of(name), sprite.x, sprite.y,
                                                         cut_rows: cut_rows(name),
                                                         screen_width: @console.screen_width,
                                                         screen_height: @console.screen_height)
              end
            end

            def by_line(sprites)
              rows = Hash.new { |all, line| all[line] = {} }
              sprites.each_with_index do |sprite, at|
                sprite.poses.uniq.each do |name|
                  yield(sprite, name).each do |line, taken|
                    on_row = rows[line]
                    on_row[at] = on_row.key?(at) ? on_row[at].most_of(taken) : taken
                  end
                end
              end
              rows.sort_by(&:first).to_h
            end

            def cut_rows(name) = (@cut_rows ||= {})[name] ||= console_kit.sprite_cut_lines(image_of(name))

            # What +sprite+ showing the picture +name+ takes of each row.
            def takes_of(sprite, name)
              @takes ||= {}
              @takes[[sprite.x, sprite.y, name]] ||=
                Backends::SpriteLines.taken_by_line(places(name), sprite.x, sprite.y, screen_width: @console.screen_width,
                                                                                      screen_height: @console.screen_height)
            end

            # Of +on_row+ (a sprite's place => what it takes of a row), the sprites that one pass
            # shows together where they are past the limit, or nil. Rows holding the same answer
            # the same, by name: a sprite has a place of its own in each scene's list.
            def shown_together(on_row, sprites)
              @together ||= {}
              key = on_row.map { |at, taken| [sprites[at].object.name, taken] }
              place = on_row.keys.to_h { |at| [sprites[at].object.name, at] }
              @together.fetch(key) do
                @together[key] = units.filter_map do |unit, most|
                  next unless on_row.each_value.sum { |taken| taken.count(unit) } > most

                  held = shown.largest(place.keys) { |name| on_row.fetch(place.fetch(name)).count(unit) }
                  held if held.sum { |name| on_row.fetch(place.fetch(name)).count(unit) } > most
                end.first
              end&.map { |name| place.fetch(name) }
            end

            def units
              { pieces: @limit.pieces, strips: @limit.slivers, pixels: @limit.pixels }.compact
            end

            # Each sprite of +chosen+ in the picture that takes the most of row +line+, the widest
            # of those that take the same.
            def fullest_poses(line, sprites, chosen)
              chosen.map do |at|
                sprites[at].poses.max_by do |name|
                  taken = takes_of(sprites[at], name)[line] || Backends::CrowdedRows::Taken.nothing
                  [taken.strips, taken.pixels, taken.pieces, places(name).sum { |_, _, wide, _| wide }]
                end
              end
            end

            # Each sprite of +chosen+ in the picture that takes the most places of the sprite table.
            def poses_of_most_places(sprites, chosen)
              chosen.map { |at| sprites[at].poses.max_by { |name| places_taken(sprites[at], name) } }
            end

            # The row +line+ with the sprites of +chosen+ showing +poses+, where the console leaves
            # out of it a pixel a player would see; nil where it does not. +sure+ asks for a pixel
            # that is seen for certain, whatever a background has behind it.
            def lost_on(line, sprites, chosen, poses, sure:)
              placed = chosen.zip(poses).map { |at, pose| [sprites[at].x, sprites[at].y, places(pose)] }
              rows, cuts = rows_and_cuts(placed)
              row = rows[line] or return
              losing = (0...placed.size).select { |index| seen_missing?(line, index, placed, poses, cuts, sure) }
              return if losing.empty?

              row.with(taken: row.taken.transform_keys { |index| chosen[index] }, losing: losing.map { |index| chosen[index] })
            end

            # The crowded rows of +placed+ (line => Row) and what each sprite of it has left out,
            # worked out once for the rows that hold the same sprites.
            def rows_and_cuts(placed)
              @rows_and_cuts ||= {}
              @rows_and_cuts[placed] ||= [
                Backends::SpriteLines.crowded_rows(placed, limit: @limit, screen_width: @console.screen_width,
                                                           screen_height: @console.screen_height, entry_reach: entry_reach)
                                     .to_h { |row| [row.line, row] },
                Backends::SpriteLines.left_out(placed, limit: @limit, screen_width: @console.screen_width,
                                                       screen_height: @console.screen_height, entry_reach: entry_reach)
              ]
            end

            def lost_however_shown?(line, sprites, chosen)
              lost_however_posed?(sprites, chosen) { |poses| lost_on(line, sprites, chosen, poses, sure: true) }
            end

            # Does the block answer yes (and not nothing) for every way the sprites of +chosen+ can
            # show their pictures?
            def lost_however_posed?(sprites, chosen)
              choices = chosen.map { |at| sprites[at].poses.uniq }
              return false if choices.empty? || choices.reduce(1) { |all, one| all * one.size } > MOST_POSE_CHOICES

              choices.first.product(*choices.drop(1)).all? do |poses|
                answer = yield(poses)
                answer && !(answer.respond_to?(:empty?) && answer.empty?)
              end
            end

            # Is the row past the limit only by places that a number need not fill? Such a place
            # shows its blank picture until the number reaches it, or nothing.
            def blank_places_save?(line, sprites, chosen)
              return false unless chosen.any? { |at| sprites[at].object.unreached_poses }

              shown = chosen.reject { |at| sprites[at].object.unreached_poses&.empty? }
              short = shown.map { |at| sprites[at].object.unreached_poses&.first || fullest_poses(line, sprites, [at]).first }
              lost_on(line, sprites, shown, short, sure: false).nil?
            end

            # Does the sprite at +index+ of +placed+ miss a pixel of +line+ that would be seen: one
            # it draws, in front of the others that draw there, where what shows instead is of
            # another colour?
            def seen_missing?(line, index, placed, poses, cuts, sure)
              left, top, = placed[index]
              missing = cuts[index]&.fetch(line, nil) or return false
              missing.any? do |across, wide, from|
                ((across + from)...(across + wide)).any? do |column|
                  at = left + column
                  next false unless at.between?(0, @console.screen_width - 1) &&
                                    Backends::SpriteLines.left_out_at?(cuts[index], column, line)

                  color = color_at(poses[index], column, line - top) or next false
                  next false if (0...index).any? { |front| color_under(front, at, line, placed, poses) }

                  color != shown_instead(index, at, line, placed, poses, cuts, sure)
                end
              end
            end

            def color_under(index, at, line, placed, poses)
              left, top, = placed[index]
              color_at(poses[index], at - left, line - top)
            end

            # What shows at column +at+ of +line+ where the sprite at +index+ is left out: the next
            # sprite behind that draws there and keeps it, or else what is behind the sprites, given
            # as the sprite's own colour where that can be what is there, nil where it cannot.
            def shown_instead(index, at, line, placed, poses, cuts, sure)
              ((index + 1)...placed.size).each do |behind|
                next if cuts[behind] && Backends::SpriteLines.left_out_at?(cuts[behind], at - placed[behind].first, line)

                color = color_under(behind, at, line, placed, poses)
                return color if color
              end
              color = color_under(index, at, line, placed, poses)
              color if behind_colors(sure).include?(color)
            end

            # The colours that can be behind the sprites. With no background it is the backdrop.
            # With one, a sure answer takes each colour of its tiles too, and any other answer
            # takes it that a lost pixel is seen.
            def behind_colors(sure)
              backgrounds = @backgrounds ||= @program.walk.select { |node| node.kind == :background }
              return backdrop_colors if backgrounds.empty?

              sure ? backdrop_colors | tile_colors(backgrounds) : Set.new
            end

            def backdrop_colors
              @backdrop_colors ||= @program.walk.select { |node| node.kind == :screen }.map { |node| node.backdrop.to_i }.to_set
            end

            def tile_colors(backgrounds)
              @tile_colors ||= backgrounds.flat_map(&:tiles).uniq.each_with_object(Set.new) do |name, colors|
                node = @pictures[name] or next
                image = image_of(name)
                (node.width * node.height).times { |at| colors << (image.color_at(at) & 0x7FFF) if image.drawn_at?(at) }
              end
            end

            def color_at(name, column, row)
              image = image_of(name)
              return unless column >= 0 && row >= 0 && column < image.width && row < image.height

              at = (row * image.width) + column
              image.color_at(at) & 0x7FFF if image.drawn_at?(at)
            end

            def image_of(name) = @images[name] ||= Assets::Image.of(@pictures.fetch(name))

            def places(name)
              @places[name] ||= Backends::SpriteLines.places_built(@program, name, nil) ||
                                Backends::SpriteLines.picture_places(image_of(name), piece_height: piece_height,
                                                                                     shape: @console.sprite_piece_shape)
            end

            def piece_height
              @piece_height ||= (@program.sprite_piece_size_on(@console.name) || [Backends::SpritePieces::SIZE] * 2).last
            end

            def entry_reach
              return @entry_reach if defined?(@entry_reach)

              @entry_reach = Backends::SpriteLines.entry_reach(@program, piece_height: piece_height)
            end
          end
        end
      end
    end
  end
end
