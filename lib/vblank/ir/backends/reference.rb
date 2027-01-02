# frozen_string_literal: true

require "set"

require_relative "reference/copy_watch"
require_relative "reference/framebuffer"
require_relative "reference/list_value"
require_relative "reference/mixer"
require_relative "reference/named_sounds"
require_relative "reference/player"
require_relative "reference/sound_program"
require_relative "reference/reading_back"
require_relative "reference/save_writing"
require_relative "reference/sprite_blocks"
require_relative "reference/turned_box"

module VBlank
  module IR
    module Backends
      # The reference backend: runs an IR::Node program directly, in Ruby, against
      # simulated hardware:
      # control flow, variable ops and arithmetic against an in-memory variable
      # store, drawing into a fake screen, reading a fake gamepad. So a program's
      # logic *and* its visible behavior can be checked in-process, with no ROM and
      # no emulator.
      #
      # Why this exists when we have a real emulator
      #
      # The emulator tells you what the ROM *does*. On its own it cannot tell you
      # whether that is what the program *meant* — there is nothing to check the ROM
      # against, so the ROM defines its own correctness. A bug where the lowering
      # faithfully emits the wrong thing is then invisible: the emulator renders it,
      # the pixel is whatever the ROM drew, and the test is green. Running the same
      # program here gives a second, independent answer. Where the two disagree,
      # something is wrong and a person has to look. That is a whole class of bug
      # neither one can find alone, and it's what test/differential.rb is built on.
      #
      # It is also far cheaper: there is no ROM to assemble and no emulator to boot,
      # so a run costs a fraction of the console path. That is what lets the suite
      # check behavior in bulk instead of sparingly. And it is the only thing keeping
      # the IR honest about being target-agnostic: with a single backend, "the IR
      # doesn't assume ARM" is a hope, because nothing would notice if it did.
      #
      # One caveat worth knowing before you trust it. This is an oracle for what a
      # program means, not a model of every rounding decision real hardware makes.
      # It can be the wrong one: where it and the console disagree, the bug is
      # sometimes here. Read a disagreement as "these two disagree", not as "the
      # console is wrong".
      #
      # The simulated hardware is deliberately small: a bitmap #screen (see
      # Framebuffer) that the draw ops write into, and a set of held buttons that
      # the input ops read. Other hardware (sound, tiled backgrounds, sprites, the
      # paged bitmap modes) is layered on in its own right.
      class Reference
        include SaveWriting
        include PureValues

        # The error every backend raises for a program that goes wrong (IR::ProgramError), under
        # the name the interpreter has always given it.
        ProgramError = IR::ProgramError

        # A table as this backend needs it: the numbers themselves, because it reads them
        # to run the program. What the asset is lives in IR::Assets, shared with every
        # backend; a table has no shared shape, since the one that lowers to a cartridge
        # keeps where the numbers were packed instead of the numbers.
        TableValues = Data.define(:values, :signed)

        # A generous cap so an accidental infinite loop can't hang a test forever.
        # It's the runaway guard, not the usual stop — see DEFAULT_FRAMES. A run counting
        # frames spends it per frame, and a frame that draws a whole view is a few thousand
        # steps, so there's room to spare in one and none of it can be taken from the frames
        # that come after.
        DEFAULT_MAX_STEPS = 1_000_000

        # How many frames a game loop runs when the caller caps neither `frames:`
        # nor `max_steps:`. A non-halting loop otherwise grinds all the way to the
        # step budget (thousands of frames) when a handful is all a test needs — so
        # the default is small and deliberately cheap. A test that needs to play
        # further (gameplay reaching some state) passes a larger `frames:`.
        DEFAULT_FRAMES = 20

        # The frame rate this backend models: a timer running at H Hz overflows
        # H/FRAME_RATE times per frame. The console runs at ~59.7fps; 60 is the clean
        # model both backends treat "a frame" as, so their timer counts line up.
        FRAME_RATE = 60

        # A background's map is a fixed grid of cells on the console — 32 or 64 a side —
        # however few the author actually filled in. That matters as soon as the
        # background scrolls: the visible window moves over the whole grid, so past the
        # filled-in part you see empty cells (the backdrop), and the picture only comes
        # round again at the grid's edge. Wrapping at the author's own map size instead
        # would repeat a small map across the screen forever, which the console never
        # does. Which size a map gets is {IR::TileMap}'s answer, shared with every other
        # backend so they cannot disagree about where a background comes round.

        attr_reader :vars, :log, :frame, :screen_mode, :buffered, :audio, :save

        # Which player the person at this interpreter is, from 1: what `drawing_for_local_player`
        # hands the game. A test sets another to see what that machine would draw.
        attr_writer :local_player

        # What the run made a noise about, read back through the mixer that kept it. The
        # interpreter holds no audio state of its own: {Mixer} keeps the voices and {Player}
        # keeps the tune, and these stay here because a test asks the interpreter what happened
        # rather than asking its parts.
        def peak_voices = @mixer.peak

        # The names of the samples sounding right now — see {Mixer#sounding}.
        def active_samples = @mixer.sounding + @player.chip_sounding

        # Every frame's slice of sound, oldest first, each the signed samples the cartridge's
        # mixer writes for that frame (see Mixer#mix). Empty for a program with no recording.
        def mixed_sound = @mixer.slices

        # ...and as a build for a computer mixes it: all sixteen bits of a program with a 16-bit
        # recording, and the same slices as #mixed_sound for any other (see Mixer#full_depth_slices).
        def full_depth_sound = @mixer.full_depth_slices

        # ...and whose each of them is — see {Mixer#owners}.
        def sound_owners = @mixer.owners

        # The place each log entry started a recording on — see {Mixer#places_by_entry}.
        def sound_places = @mixer.places_by_entry

        # Which entries of #audio a looped sound made coming round — see {Mixer#rounds}.
        def sound_rounds = @mixer.rounds

        # What this run could not play — see {Mixer#drops}.
        def sound_drops = @mixer.drops

        # The level a currently-sounding sample is playing at — see {Mixer#volume_of}.
        def volume_of(name) = @mixer.volume_of(name)

        # How far through its own shape a sounding note is — see {Mixer#level_of}. What a test
        # reads to watch a note fall away rather than stop.
        def level_of(name) = @mixer.level_of(name)

        # How loud each sounding voice plays, out of 512 — see {Mixer#loudness_by_voice}. Asked by the
        # checked run of a console that plays each recording on a voice of its own sound chip
        # (PS1::CheckedRun), which holds its voices' loudness to these after every pass.
        def loudness_by_voice = @mixer.loudness_by_voice

        # Every voice of the mix, as it is now — see {Mixer#places}. Asked by the checked run of a
        # console that plays each recording on a voice of its own sound chip (SNES::CheckedRun),
        # which holds the voice's registers to these.
        def recording_places = @mixer.places

        # The sprites this run is drawing, each knowing which one the game declared it for.
        #
        # One Hash per sprite on screen as the last frame left it — +:name+, +:x+, +:y+ and
        # +:picture+, which is the one of its pictures the pose selector picked. Name a sprite
        # and only its rows come back.
        #
        # Worth having because the finished picture cannot answer several ordinary questions: it
        # cannot tell a sprite the game switched off from one drawn in the backdrop colour, from
        # one behind a background, or from one a pixel off the edge. A sprite that is not being
        # drawn is left out, which is the answer a test wants.
        #
        # The same question the console answers, so a test reads the same way against either
        # (see {Verifier#sprites}) — with one thing deliberately missing. The console has 128
        # places to put a sprite in and its table holds which place each row is in; there are no
        # places here, and naming one was the thing worth removing. So a row gives whose it is
        # and what it is showing, and nothing about where the framework put it.
        #
        # Rows this cannot name come back with a nil +:name+ — a glyph of tiled text, say, which
        # is drawn as a sprite the author named nothing for.
        #
        # @param name [Symbol, nil] keep only this declared sprite's rows; nil for every row
        # @return [Array<Hash>]
        def sprites(name = nil)
          rows = @drawn.map do |on|
            VBlank::Diagnostics::DrawnSprite.new(name: on[:name], x: on[:x], y: on[:y], picture: on[:picture])
          end
          return rows if name.nil?

          known = @objects.each_value.filter_map(&:declared).uniq
          unless known.include?(name)
            raise ArgumentError, "This game has no sprite #{name.inspect}. " \
                                 "Its sprites are: #{known.map(&:inspect).join(', ')}."
          end
          rows.select { |row| row.name == name }
        end

        # Every sprite placed for the frame shown, each a Diagnostics::PlacedSprite, which says too
        # whether a player can see any of it. A test asks it what is on the screen.
        def placed_sprites
          layer_off = sprite_layer_off?
          @drawn.map do |on|
            pixels = layer_off ? [] : pixels_painted_by(on)
            seen = pixels.any? { |x, y| !pixel_hides_sprite?(x, y, on[:object]) }
            VBlank::Diagnostics::PlacedSprite.new(name: on[:name], x: on[:x], y: on[:y], picture: on[:picture],
                                                  seen: seen, covered: !seen && pixels.any?, object: on[:object].name)
          end
        end

        # Is a painted screen up that shows none of the sprites placed, as in a game that has tiled
        # screens too and no sprite over a painted picture (#exec_present_objects)?
        def sprite_layer_off? = painted_beside_tiles? && !@present_over_picture

        # The sprites drawn, back-most layer first and in drawing order inside each. A console's sprite
        # table has to hold them this way round (Lowering::Picture#emit_layer_changing_sprites), where
        # #sprites keeps a run the game orders together whichever layer each of its sprites is in now.
        def sprites_by_depth
          sprites.each_with_index.sort_by { |_, at| [@obj_layer[at][:level], at] }.map(&:first)
        end

        # The rows of the picture's sprites with more on them than the console draws, top row first
        # (CrowdedRows::Row), each sprite known by the author's words for it (:name, an Array's
        # local, "the text"), with those that lose pixels a player would see there, and the changes
        # that would make the row whole. None on a console that counts no sprites on a row. A play
        # asks it after any frame; it is worked out only then.
        def crowded_rows
          drawn, sprites = @line_sprites
          return [] if drawn.nil? || sprite_layer_off?

          limit = SpriteLines::Limit.of(@console)
          rows = SpriteLines.crowded_rows(sprites, limit: limit,
                                                   table_entries: @console.sprite_pieces_drawn_a_screen,
                                                   table_from: @console.sprite_table_filled_from, entry_reach: @sprite_entry_reach,
                                                   screen_width: @screen.width, screen_height: @screen.height) do |at, column, row|
            sprite_drawn_at?(drawn[at][:picture], column, row)
          end
          return [] if rows.empty?

          lossy = rows.reject { |row| row.losing.empty? }.map(&:line)
          pictures = nil
          free = free_table_places(sprites)
          rows.map do |row|
            losing = row.losing.select do |at|
              seen_missing?(at, row.line, drawn) { pictures ||= compared_pictures(cut_window(drawn, lossy), drawn) }
            end
            row_with_mends(row.with(losing: losing), limit, free)
          end
        end

        # +row+ (its sprites by their places in the picture) told what makes it whole, its sprites
        # by the block's words for them.
        private def row_with_mends(row, limit, free)
          drawn, sprites = @line_sprites
          alike = drawn.map { |on| on[:picture] }.tally
          choices = row.taken.to_h { |at, taken| [at, sprite_choices(drawn[at], sprites[at], taken, alike.fetch(drawn[at][:picture]))] }
          row.with_mends(choices, limit, free).named { |at| sprite_words_of(drawn[at]) }
        end

        # What `vblank run` says of the picture shown, for a play to ask after a frame: a message
        # for a full sprite table that loses pieces, then one for each crowd of a row
        # (#crowded_rows) whose sprites lose pixels a player would see, the fullest first. None
        # where the game's screen has `allow_crowded_rows: true`, and none on a console that counts
        # no sprites on a row. The answer is kept while the picture and its sprites stay the same.
        #
        # A run that tells as it plays gives its +telling+ (CrowdedRows::Telling), and gets only
        # what that has not told yet, a fuller row of sprites it has told among it.
        def crowded_row_messages(telling = nil)
          return [] if @line_sprites.nil? || @program_played.crowded_rows_allowed || sprite_layer_off?
          # Where no sprite has a piece left out there is nothing to tell, found without copying the
          # picture. A test's play asks after every frame.
          return [] if @line_sprites.first.none? { |on| on[:left_out] }
          if telling
            rows = row_messages(telling.rows, most: CrowdedRows::MOST_TOLD + 1, tell_fuller: true)
            return [*table_messages(telling.tables), *rows]
          end

          shown = crowding_on_screen
          return @crowd_messages if shown == @crowding_shown

          @crowding_shown = shown
          @crowd_messages = [*table_messages, *row_messages]
        end

        # A crowd not within one told already is the only one looked over, so a row that stays
        # crowded costs one row of the picture, not one for each line it covers. +already+ is the
        # crowds a run has told, which those told now join, holding no more than +most+ of them;
        # given neither, every crowd is told. With +tell_fuller+, a fuller row of sprites told
        # already is told again.
        private def row_messages(already = [], most: nil, tell_fuller: false)
          drawn, sprites = @line_sprites
          limit = SpriteLines::Limit.of(@console)
          return [] unless limit

          rows = rows_with_cuts(drawn, sprites)
          return [] if rows.empty?

          free = free_table_places(sprites)
          comparison = RowComparison.new(rows.map(&:line)) { |lines| compared_pictures(cut_window(drawn, lines), drawn) }
          held = SpriteLines.pieces_held(sprites, screen_width: @screen.width, screen_height: @screen.height,
                                                  table_entries: @console.sprite_pieces_drawn_a_screen,
                                                  table_from: @console.sprite_table_filled_from, entry_reach: @sprite_entry_reach)
          fuller_limit = (limit if tell_fuller)
          if fuller_limit
            rows = rows.map do |named|
              taken = SpriteLines.taken_on(named.line, held, @screen.width)
              CrowdedRows::Row.new(line: named.line, taken: taken, losing: []).named { |at| sprite_words_of(drawn[at]) }
            end
          end
          told = CrowdedRows.untold(rows, already, most: most || rows.size, fuller_limit: fuller_limit) do |named|
            row = CrowdedRows::Row.new(line: named.line, taken: SpriteLines.taken_on(named.line, held, @screen.width), losing: [])
            next unless row.past(limit)

            losing = row.taken.keys.sort.select do |at|
              drawn[at][:left_out]&.key?(row.line) && seen_missing?(at, row.line, drawn) { comparison.pictures_of(row.line) }
            end
            row_with_mends(row.with(losing: losing), limit, free) unless losing.empty?
          end
          whole = IR::Guardrails::SpriteWords.whole_square_words(@program_played) unless told.empty?
          told.map { |row| CrowdedRows.message(row, limit: limit, console_title: @console.title, whole_squares: whole) }
        end

        # The rows with something left out of a sprite, each only told what stands on it: its
        # sprites by the block's words for them.
        private def rows_with_cuts(drawn, sprites)
          lines = drawn.flat_map { |on| on[:left_out]&.keys || [] }.uniq
          return [] if lines.empty?

          standing = lines.to_h { |line| [line, {}] }
          SpriteLines.pieces_held(sprites, screen_width: @screen.width, screen_height: @screen.height,
                                           table_entries: @console.sprite_pieces_drawn_a_screen,
                                           table_from: @console.sprite_table_filled_from, entry_reach: @sprite_entry_reach)
                     .each do |at, _, left, top, wide, tall|
            # A piece wholly off the left edge stands on no row, as SpriteLines.taken_on counts.
            next unless left > -wide

            words = sprite_words_of(drawn[at])
            (top...(top + tall)).each { |line| standing[line]&.[]=(words, true) }
          end
          standing.map { |line, on_line| CrowdedRows::Row.new(line: line, taken: on_line, losing: []) }
        end

        # The pictures of the rows compared (#compared_pictures). A few rows are asked alone, one
        # for each crowd told, so each is painted alone; past that many, all are painted at once.
        class RowComparison
          ROWS_PAINTED_ALONE = 6

          def initialize(lines, &paint)
            @lines = lines
            @paint = paint
            @painted = {}
          end

          def pictures_of(line)
            return @all if @all

            @painted[line] ||= @painted.size < ROWS_PAINTED_ALONE ? @paint.call([line]) : (@all = @paint.call(@lines))
          end
        end

        # The rectangle round every cell left out of the sprites of +drawn+ on +lines+.
        private def cut_window(drawn, lines)
          left = @screen.width
          right = 0
          drawn.each do |on|
            next unless (cuts = on[:left_out])

            lines.each do |line|
              cuts[line]&.each do |across, wide, from|
                left = [left, on[:x] + across + from].min
                right = [right, on[:x] + across + wide].max
              end
            end
          end
          [left.clamp(0, @screen.width), lines.min, right.clamp(0, @screen.width), lines.max + 1]
        end

        # All that decides the answer of #crowded_row_messages: where each sprite stands and in
        # what colours, and the picture.
        private def crowding_on_screen
          drawn, sprites = @line_sprites
          what = drawn.map do |on|
            colors = object_color_list(on[:object], on[:picture]) if @bitmaps.key?(on[:picture])
            [on[:object].name, on[:picture], on[:x], on[:y], colors]
          end
          [what, sprites, screen.to_a, screen.effects]
        end

        # A message where the sprites take more places of the sprite table than it has and a
        # player sees pixels missing for it.
        private def table_messages(already = [])
          drawn, sprites = @line_sprites
          entries = @console.sprite_pieces_drawn_a_screen or return []
          taken = places_taken(sprites)
          return [] if taken <= entries

          dropped = SpriteLines.left_out(sprites, limit: nil, table_entries: entries, table_from: @console.sprite_table_filled_from,
                                                  entry_reach: @sprite_entry_reach,
                                                  screen_width: @screen.width, screen_height: @screen.height)
          lines = dropped.flat_map { |cut| cut&.keys || [] }.uniq
          return [] if lines.empty?

          pictures = nil
          losing = dropped.each_index.select do |at|
            dropped[at]&.keys&.any? do |line|
              seen_missing?(at, line, drawn) { pictures ||= compared_pictures([0, lines.min, @screen.width, lines.max + 1], drawn) }
            end
          end
          return [] if losing.empty?

          names = losing.map { |at| sprite_words_of(drawn[at]) }.uniq
          return [] if already.include?(names)

          already << names
          [CrowdedRows.table_message(taken: taken, most: entries, losing: names, console_title: @console.title,
                                     fewer_pieces: drawn.size <= entries)]
        end

        private def places_taken(sprites)
          SpriteLines.pieces_taking(sprites, screen_width: @screen.width, screen_height: @screen.height,
                                             entry_reach: @sprite_entry_reach).size
        end

        private def free_table_places(sprites)
          entries = @console.sprite_pieces_drawn_a_screen
          entries ? [entries - places_taken(sprites), 0].max : 0
        end

        private def sprite_words_of(on)
          @sprite_naming ||= [@program_played.array_names, IR::Guardrails::SpriteWords.sprite_names(@program_played)]
          (@sprite_words ||= {})[on[:object].name] ||= IR::Guardrails::SpriteWords.standing_words(on[:object], *@sprite_naming)
        end

        # What the sprite +on+, standing as +sprite+ ([x, y, places]) and taking +taken+ of a row,
        # could be instead (CrowdedRows::Choices). +alike+ sprites are drawn with its picture.
        private def sprite_choices(on, sprite, taken, alike)
          @stay_put ||= IR::Movement.sprites_that_stay_put(@program_played)
          picture = @bitmaps[on[:picture]]
          x, y, places = sprite
          stays = @stay_put.include?(on[:object].name) && (x % 8).zero? && (y % 8).zero?
          CrowdedRows::Choices.of(taken, picture: on[:picture], alike: alike,
                                         left: x, width: picture ? picture.width : 8, height: picture ? picture.height : 8,
                                         places: places.size, sides_only: !picture.nil? && drawn_at_sides_only?(on[:picture]),
                                         stays_put: stays, screen_width: @screen.width,
                                         tallest: @console.sprite_piece_shape == :rectangles ? 32 : @sprite_piece_height)
        end

        # Does the picture +name+ draw in no column but its first and last eight?
        private def drawn_at_sides_only?(name)
          @drawn_at_sides_only ||= {}
          return @drawn_at_sides_only[name] if @drawn_at_sides_only.key?(name)

          picture = @bitmaps.fetch(name)
          middle = 8...(picture.width - 8)
          @drawn_at_sides_only[name] = (0...picture.height).none? { |row| middle.any? { |column| sprite_drawn_at?(name, column, row) } }
        end

        # Does the sprite at +at+ of +drawn+ (front-most first) miss a pixel of the screen row
        # +line+ that a player would see: one it draws and the console leaves out, with none in
        # front of it, where the pictures the block gives (#compared_pictures) show two colours?
        # Under a full fade or tint, and outside a light that shows nothing, every colour shows as
        # one. The block is asked only for such a pixel, since building the pictures costs more
        # than the rest of the look.
        private def seen_missing?(at, line, drawn)
          on = drawn[at]
          cuts = on[:left_out]
          return false unless cuts && cuts[line]

          cuts[line].any? do |across, wide, from|
            ((across + from)...(across + wide)).any? do |column|
              x = on[:x] + column
              next false unless x >= 0 && x < @screen.width && SpriteLines.left_out_at?(cuts, column, line) &&
                                sprite_drawn_at?(on[:picture], column, line - on[:y])
              next false if drawn.first(at).any? do |front|
                @bitmaps.key?(front[:picture]) && sprite_drawn_at?(front[:picture], x - front[:x], line - front[:y])
              end

              cell = (line * @screen.width) + x
              next false unless @screen.cell_shown?(x, line)

              with_cuts, whole = yield
              @screen.shown_as(with_cuts[cell], x, line) != @screen.shown_as(whole[cell], x, line)
            end
          end
        end

        # The picture as it is stored, and as it would be with nothing left out of a sprite, each
        # built the same way from what is on screen now, as the colours of its cells. Only the
        # cells inside +window+ ([left, top, right, bottom]) are built; the rest hold anything.
        private def compared_pictures(window, drawn)
          paint_owed_repaint
          cut = drawn.any? { |on| on[:left_out] }
          with_cuts = picture_with(@obj_layer, window)
          [with_cuts, cut ? picture_with(@obj_layer.map { |obj| obj.merge(left_out: nil) }, window) : with_cuts]
        end

        private def picture_with(layer, window)
          layer = layer.select { |obj| reaches_rows?(obj, window[1], window[3]) }
          return painted_picture_with(layer, window) if @present_over_picture && painted_screen?

          picture = framebuffer_like_screen(fill: @backdrop)
          picture.paint_only(window)
          kept_layer = @obj_layer
          kept_places = @obj_prev.dup
          begin
            @obj_layer = layer
            drawing_into(picture) { repaint_view }
          ensure
            @obj_layer = kept_layer
            @obj_prev.replace(kept_places)
          end
          picture.to_a
        end

        # Can the sprite +obj+ draw on a row from +top+ up to +bottom+? A turned one draws in a box
        # twice its height, half a picture out above and below.
        private def reaches_rows?(obj, top, bottom)
          tall = @bitmaps.key?(obj[:image]) ? @bitmaps[obj[:image]].height : @screen.height
          over = obj[:transform] ? tall : 0
          obj[:y] - over < bottom && obj[:y] + tall + over > top
        end

        # The same for sprites over a picture the game painted: they are a layer in front of it.
        private def painted_picture_with(layer, window)
          front = Framebuffer.new(width: @screen.width, height: @screen.height, fill: nil)
          front.paint_only(window)
          drawing_into(front) { layer.each { |obj| paint_snapshot_object(obj) } }
          drawn = front.to_a
          cells = @screen.painted_cells
          left, top, right, bottom = window
          (top...bottom).each do |y|
            ((y * @screen.width) + left...(y * @screen.width) + right).each { |at| cells[at] = drawn[at] if drawn[at] }
          end
          cells
        end

        # Whether the cartridge's motor is running on the frame the screen shows now (`rumble`,
        # #exec_rumble): never on a console whose cartridge has no motor.
        def motor_on? = @motor_on

        # Is the screen shown in blocks now (`pixelate`)? A test that reads words off it asks.
        def picture_in_blocks? = @block > 1

        # Every sound and song that started, by the name the game gave it, and whether it was
        # heard, in the order they started (NamedSounds).
        def sounds_started = @named_sounds.starts

        # The sound program's timeline (IR::SoundTimeline) of the program played, nil before one is:
        # where each blank and wake falls, in the clock of the console the program was played as.
        attr_reader :sound_timeline

        # Which song is playing, by its name, or nil for none (Player#playing). A song the pass
        # named is playing from the next frame boundary, as the player takes it up there.
        def music_playing = @player.playing

        # Every entry of #audio the sound program has timed, each a TimedSound with the moment of
        # the wake that made it, in moment order (SoundProgram#timed): what a build's sound is held
        # to sample by sample. The game's own sound in a pass not yet over is not in it yet.
        def timed_audio = @sound ? @sound.timed : []

        # The moment of each wake of the sound program that ran, by its number from 1, for a game
        # that changes its sound driver's clock (SoundProgram#wake_moments); empty for any other.
        def sound_wake_moments = @sound ? @sound.wake_moments : []

        # Whether the pass the run stopped in asked for a sound `now: true`.
        def sound_call_in_stopped_pass? = @sound ? @sound.called_since_last_end? : false

        # Every number the program wrote to the music's volume (IR::Tunes::LEVEL), oldest first,
        # the one it starts with among them.
        attr_reader :level_writes

        # The entries of #audio the end of the run added for the game's own sounds of the pass it
        # stopped in (SoundProgram#own_sounds_at_run_end): the last ones of the log.
        def own_sounds_at_run_end = @sound ? @sound.own_sounds_at_run_end : []

        # Before a run: stamp the plain sound requests of the passes ending at these blanks (frame
        # => moment) at the moment given and not at the blank, and the requests sent at a row (row
        # stamp => moment) at the moment given (SoundProgram#move_stamps).
        def move_request_stamps(moves, rows: {})
          @request_stamp_moves = moves
          @row_stamp_moves = rows
          self
        end

        # Before a run: make the slice of mixed sound +lines+ screen lines before the blank that
        # ends its picture, in place of where the console does
        # (Console::Description#mix_lines_before_blank). For a test that holds a wrong model of the
        # mix to the cartridge and sees it fail.
        def mix_lines_before_blank(lines)
          @mix_lines_before_blank = lines
          self
        end

        # Before a run: the game's own `play_sample` and `stop_sample` are requests the sound
        # program plays at the wake that hears them, as it plays a beep, in a game whose sound
        # driver names a timer. For a build whose sound processor takes them as requests, and for
        # its checked run (Genesis::CheckedRun#prepare_interpreter); a build that plays a
        # recording as the call is made keeps the plain interpreter.
        def recording_calls_heard_at_wake
          @recording_calls_at_wake = true
          self
        end

        # A sprite's picture and which of its lists of colours draws it, -1 for none of them.
        PoseShown = Data.define(:picture, :recolor)

        # For a checked run of a console that brings a sprite's pose into video memory over more
        # than one pass. The block is asked about each sprite as it is drawn, with its name and, by
        # keyword, the number of the drawing, the picture its pose picks and its list of colours'
        # number, and gives a PoseShown to draw in their place, or nil. Only the drawing changes:
        # nothing the game reads does.
        def show_poses_instead(&block)
          @pose_shown = block
          self
        end

        # Before a run: where each timer wake +moves+ numbers falls, in place of the grid's moment
        # (IR::SoundTimeline#with_moved_wakes).
        def move_wakes(moves)
          @wake_moves = moves
          self
        end

        # Before a run: the moment each `now: true` call is made at, in the order the game
        # makes them, in frames (SoundProgram#move_calls).
        def move_sound_calls(moments)
          @sound_call_moves = moments
          self
        end

        # Before a run: the moment each `play` and `stop` of a recording is made at, in the order
        # the game makes them, in frames. A recording a call after a blank its pass spans starts
        # after that blank, as the console's does (SoundProgram#play_here).
        def move_recording_calls(moments)
          @recording_call_moves = moments.dup
          self
        end

        # A recording a pass starts is not mixed for as many frames as the block gives, nil or
        # nought for none, told the pass and which of the game's own sounds it is. For the
        # check of a console that starts some sounds of a pass frames into it
        # (PS1::CheckedRun#start_recordings_late_after_reads).
        def start_recordings_late(&frames)
          @mixer.start_late { |sound| frames.call(@frame + 1, sound) }
        end

        # The moment each request sent at a row was stamped at, in the order sent
        # (SoundProgram#row_stamps).
        def row_request_stamps = @sound ? @sound.row_stamps : []

        # Each sound effect a timer wake took in, with that wake's number
        # (Reference::SoundProgram#heard_effects).
        def heard_effects = @sound ? @sound.heard_effects : []

        # The number of each timer wake on which the effects' count came round
        # (Reference::SoundProgram#effect_tick_wakes).
        def effect_tick_wakes = @sound ? @sound.effect_tick_wakes : []

        # +save+ is the cartridge's save memory (an IR::SaveImage) — it outlives the
        # interpreter, so passing the same one to two Reference.new(...).run calls models
        # a power cycle (the second boot sees what the first one saved). Defaults to a
        # fresh one: a brand-new cartridge, and untouched by programs that persist nothing.
        def initialize(save: SaveImage.new)
          unless save.is_a?(SaveImage)
            raise ArgumentError, "save: must be a VBlank::IR::SaveImage. To make an empty save memory, " \
                                 "write VBlank::IR::SaveImage.new."
          end

          @save = save
          @vars = Hash.new(0)      # variable store; an unwritten variable reads as 0
          @level_writes = []       # every number written to the music's volume, oldest first
          @funcs = {}              # name -> :func node
          @console = nil # until a program names which (see #size_screen_for)
          # the fake screen the draw ops write into, sized by that program
          @screen = Framebuffer.new(width: 0, height: 0)
          @held = Set.new          # buttons down right now
          @pulls = {}              # part pulls a test gave, by name (IR::Buttons.pulls)
          @seen = Set.new          # buttons down at the last frame the screen showed
          @pressed = Set.new       # buttons that went down since the last pass took its presses
          @connected = 1           # players connected: the highest who has held a button (IR::Buttons.masks)
          @local_player = 1        # which player the person at this machine is (see #local_player=)
          @screen_frame = 0        # frames the screen has shown, which a pass may span several of
          @input_script = nil      # optional ->(frame) { buttons } to drive input over time
          @frames_script = nil     # optional ->(pass) { frames } to set that a pass ran late
          @frames_setting_up = 0   # frames the screen was off for before the first (see #frames_setting_up)
          @motor_on = false        # the cartridge's motor, on the frame shown now (see #motor_on?)
          @clock_started = nil     # the moment the cartridge's clock read at power-on, or nil for no clock
          @clock_set = true        # ...and whether it was ever set (see #clock_at)
          @clock_keeps_date = nil  # ...and whether it keeps the date, when not the console's chip
          @handed_file = nil       # the file the program is handed as it starts, or nil for none (see #hand_file)
          @frame = 0               # passes of the game loop finished (see @screen_frame for frames shown)
          @screen_mode = nil       # the mode a `screen` op selected, if any
          @backdrop = 0            # the colour shown wherever nothing is drawn (`screen ... backdrop:`), black unless set
          @buffered = false        # whether that mode opted into double buffering
          @log = []               # observable events: [:vblank, n], [:halt]
          @defined_sounds = {}     # name -> musical params (from define_sound)
          @data = {}               # name -> bytes (embedded data blobs)
          @bitmaps = {}            # name -> { width:, height: } (a blob that has a shape)
          @tile_runs = {}          # name -> the TileRun whose tiles are painted from a list
          @sprite_tile_sets = {}   # name -> [the SpriteTiles, each tile's 64 places] (see #exec_load_sprite_tiles)
          @tile_poses = {}         # picture name -> the TilePose drawn from a set's tiles
          @sprite_tile_loads = 0   # loads of sprite tiles this pass has made
          @tile_colors = {}        # name -> its pixels as colors, decoded once (nil = see-through)
          @first_color_phase = nil  # which pixels of a tile that keeps its first colour are painted now (#with_first_color_phase)
          @backing = {}            # name -> { width:, height:, pixels: } (saved patch under a moving object)
          @objects = {}            # name -> :object node (a composited moving picture)
          @recolor_maps = {}       # [a picture, a list it is drawn with] -> an Assets::Recolor
          @bg_swaps = {}           # [a background, which of its steps] -> each own list's colours in that step
          @bg_nodes = []           # :background nodes, in order (the static scene under the objects)
          @bg_by_name = {}         # name -> :background node (for scrolling that background's window)
          @scene_fb = nil          # the settled scene (backdrop + backgrounds), built once, to restore under objects
          @scene = nil             # the scene that last took over (see #take_over)
          @obj_prev = {}           # object name -> [x, y] it was last drawn at (to erase before redrawing)
          @drawn = []              # ...and what this frame put on screen: which picture, where, whose
          @line_sprites = nil      # ...and, on a console that counts them, the same as rows hold them (#crowded_rows)
          @crowding_shown = @crowd_messages = @sprite_naming = @sprite_words = @stay_put = @drawn_at_sides_only = nil
          @sprites_hidden = false  # is the next frame drawn without its sprites? (see #exec_hide_sprites)
          @drawings = 0            # how many times the sprites have been drawn (see #show_poses_instead)
          @pose_shown = @recolors_shown = nil
          @repaints = false        # must the whole view be rebuilt every frame? (decided in collect_definitions)
          @bg_scroll = {}          # background name -> [x, y] its window is currently offset to
          @bg_box = {}             # background name -> [left, top, right, bottom] it is held to, if it is
          @bar_top = {}            # status bar name -> the screen row its top was last placed at
          @bar_covers = {}         # status bar name -> whether it hides the sprites from its top down
          @bg_maps = {}            # ...and this run's own copy of its cells, once any of them has changed
          @held_tiles = []         # cell changes waiting for the next show_held_tiles (see #exec_set_tile)
          @row_bends = {}          # background name -> :scroll_rows node giving each row its own offset
          @bend_rows = {}          # background name -> every row's offset, worked out once a pass
          @shade = nil             # the :shade_outside node of the game's light, if it has one
          @bg_affine = {}          # background name -> the Turn it is being drawn under this frame
          @bg_colors = {}          # ...and which of the lists of colours it was given is drawing it
          @color_lists = {}        # a list of colours that can hold other colours -> its declaration
          @picture_groups = {}     # sprite pictures in groups -> the declaration (see #refuse_pictures_not_up!)
          @groups_up = {}          # ...and the group each of its slots holds, PictureGroups::NONE for none
          @table_groups = {}       # tables in groups -> the declaration (see #refuse_table_not_loaded!)
          @table_set_of = {}       # ...each grouped table -> the set of groups it is in
          @table_group_loaded = {} # ...and the group each set has loaded, nil for none
          @held_colors = {}        # ...and which of its other sets it holds now
          @obj_layer = []          # sprites to composite over a scrolling scene, in draw order (later = in front)
          @fade_placed = nil       # [layer, toward, amount] while a fade sits under a layer rather than over everything
          @names_at_or_above = {}  # layer -> the names of everything in it and in front of it
          @block = 1               # how many pixels a block of the picture is each way (see #exec_pixelate)
          @block_kept = []         # ...and the names of what is left as drawn all the same (see #place_blocks)
          @sprites_kept_from_blocks = false # ...and whether every sprite is too (see #place_blocks)
          @bar_in_blocks = false   # ...and whether a status bar is in them with the rest (see #paint_status_bar)
          @lists = {}              # name -> ListValue (a bounded, run-time-sized collection)
          @layer_stack = []        # the layers the program declared, backmost first
          @see_through = nil       # ...and which of them you can see through, and by how much
          @bg_shown = []           # the backgrounds painted onto the screen so far, in that order
          @put_up_once = Set.new.compare_by_identity # every background declaration that has ever been put up
          @tables = {}             # name -> { values:, signed: } (a read-only ROM table)
          @shadings = {}           # name -> Shade (a game's shading, see Nodes::Shading)
          @shaded_pictures = {}    # name -> the Bitmap of a picture given as numbers into a shading's colours
          @timers = {}            # name -> { hz:, running:, parts: } (a hardware timer; see #accrue_timer)
          @timer_handlers = {}    # name -> on_timer node whose body runs on each overflow
          @sound_log = SoundLog.new # every sound made, in order (#audio), handed on to the sound program as it is timed
          @audio = @sound_log.entries # observable audio: [:enabled], [:beep, ..], [:note, ..]
          # Sound is not kept here. The voices several recorded sounds share are {Mixer}'s, and
          # the tune walking its parts is {Player}'s — which holds the mixer, because a recorded
          # part's note sounds on one of its voices. Both write what happened into the one audio
          # log above, so everything a run made a noise about stays in order.
          @named_sounds = NamedSounds.new { @screen_frame }
          @mixer = Mixer.new(log: @sound_log, named_sounds: @named_sounds)
          @player = Player.new(mixer: @mixer, log: @sound_log, named_sounds: @named_sounds)
          @on_vblank = nil         # optional ->(frame) { } called each vblank, to watch a run frame by frame
        end

        # Execute a program (or any statement node) until it ends naturally, hits
        # a `halt`, runs the requested number of `frames:`, or exhausts the step
        # budget — whichever comes first. Returns self so callers can chain and
        # then inspect variables.
        #
        # Pass `frames:` to play a game loop for exactly N frames and stop with the
        # Nth frame fully drawn (a settled screen, never a torn mid-frame) — the
        # natural way to say "play this far in", and how the emulator tests express it
        # too. It's the stop condition when given, and every one of those frames is
        # played however much work each takes: `max_steps` is then the budget for one
        # frame (it starts again at each vblank), guarding the runaway case of a frame
        # that never reaches one. A frame that spends the whole budget raises, since
        # there's no boundary ahead to stop cleanly on. The exception is a program that
        # never reaches a vblank at all (an unpaced `frame_sync: :manual` loop): it has no
        # frames for `frames:` to count, so the budget stops it and #stopped_at_budget?
        # returns true.
        #
        # Cap neither and a game loop stops after DEFAULT_FRAMES — small and cheap,
        # since a handful of frames is all most tests need; pass a larger `frames:`
        # to play further. Passing `max_steps:` alone opts back into a whole-run step
        # budget: it stops the run wherever it has got to (at the next frame boundary
        # if the program has frames), and #stopped_at_budget? then returns true.
        def run(node, max_steps: nil, frames: nil) = prepare_run(node, max_steps: max_steps, frames: frames).call

        # Does everything #run does before its first statement now, every walk of the whole tree
        # among it, and gives back the lambda that executes the program (Playthroughs::LoweredGame
        # says why a run has the two apart).
        def prepare_run(node, max_steps: nil, frames: nil)
          as_built = node
          node = StartFile.filled(node, @handed_file) if node.kind == :program
          @read_program = (node if node.kind == :program)
          frames = DEFAULT_FRAMES if frames.nil? && max_steps.nil?
          @frames_limit = frames
          @max_steps = max_steps || DEFAULT_MAX_STEPS
          # Past a whole-run budget a frame-based program runs on to the next frame boundary
          # (so it stops on a complete screen, never a torn mid-frame); the hard cap bounds
          # the rare case where that boundary never comes (a loop that stops calling vblank).
          # Neither applies to a run counting frames, which has a per-frame budget instead.
          @hard_cap = @max_steps * 2
          @steps = 0
          @stopped_at_budget = false
          @over_budget = false
          @uses_frames = false # set once the program reaches its first vblank (advance_frame)
          @waits_for_frames = false # does the program wait for the screen anywhere? (#run)
          @setting_up_uncounted = @frames_setting_up # counted at the first frame (#store_frame_counters)
          @loops_running = [] # the game loops running, innermost last (#place_pass_end_before_halt)
          @match_joined = false # whether a match's players and seed are in the game yet (#join_match_at_first_wait)
          @rumble_left = 0 # frames the motor has still to run for (#exec_rumble)
          @rumble_bits = 0 # ...and its pattern, the next frame's bit at the top
          @motor_on = false
          size_screen_for(node)
          collect_definitions(node)
          start_mixer_clock(node)
          @save.use_memory!(node)
          refuse_too_many_layers!(node)
          refuse_too_many_sprites!(node)
          refuse_painted_picture_with_other_poses!(node) # Must come before the next: the lowerings' order
          refuse_poses_with_different_colors!(node, as_built)
          refuse_two_see_through_layers!(node)
          # How the picture stacks: what scenery and objects there are, in what order,
          # and how deep each sits. Scenery in front of an object means the save-under
          # trick cannot hold — what was saved from under an object is no longer what
          # ends up over it — so the whole view is rebuilt each frame instead, the same
          # way a scrolling scene is.
          @picture = IR::Stacking.picture(node)
          @handover = IR::SceneHandover.of(node)
          # Does the game show both a painted screen and one drawn from tiles, at different
          # times? Then the painted one is left alone by what rebuilds the other (see
          # #request_repaint).
          @changes_screen_kind = IR::Modes.resolve(node).crosses_display_systems?
          # Does it show sprites over a painted screen (see #show_objects_over_picture)? Then the
          # statement that places them is kept, for the gap where a two-page screen publishes a
          # page (#advance_frame).
          @present_over_picture = (IR::SpritesOverPicture.frame_sprite_step(node) if IR::SpritesOverPicture.any?(node))
          # Which part of the display each fade in this program uses. Settled here rather
          # than asked per fade, because the answer is about the whole program (see
          # IR::Fading) and a fade walked over frames runs on every one of them.
          @fading = IR::Fading.resolve(node)
          @repaints ||= IR::Stacking.scenery_over_objects?(@picture.depths,
                                                           scenery: @picture.scenery,
                                                           objects: @picture.objects)
          # An effect placed in the stack reaches what is behind it and leaves what is in
          # front alone, so it has to be applied while the picture is built rather than
          # over the finished one. That is the rebuild path too.
          @repaints ||= node.walk.any? { |child| child.kind == :fade && child.under }
          # ...and so is a picture shown in blocks: each part of it is put into blocks by
          # itself, before the parts go over one another.
          @repaints ||= node.walk.any? { |child| child.kind == :pixelate }
          place_blocks(node)
          @repaints ||= see_through_picture_changes?(node)
          # A see-through sprite is mixed with the scenery under it and never with another
          # sprite, so a screen that has one keeps its scenery apart (see
          # Framebuffer#keep_scenery).
          @screen.keep_scenery if see_through_sprites?
          # A program that waits for frames shows nothing until the first one has been set up:
          # everything set up before the game loop reaches the screen by work done between
          # frames, so the picture is held off until then — the console does the same (see
          # Backends::GBA::Drawing#initial_forced_blank_bit). A program that never waits has
          # no first frame to wait for, and shows what it draws as it draws it.
          @waits_for_frames = node.walk.any? { |child| child.kind == :wait_vblank }
          @screen.held = @waits_for_frames
          executing = lambda do
            catch(:halt) { exec(node) }
            self
          ensure
            end_run
          end
        ensure
          end_run unless executing # nothing will be executed
        end

        def end_run
          finish_sound
          @save.restore_power # a cut is for one run, so the next run turns the console on again
        end
        private :end_run

        # What the last pass sent is stamped and the game's own sound played, after the blanks and
        # wakes of that pass where the run was told its length (#play_sound_through_stopped_pass).
        def finish_sound
          return unless @sound
          unless @stopped_pass_frames && @frames_limit && @frame >= @frames_limit
            return @sound.finish_run(@screen_frame)
          end

          ending = @screen_frame + @stopped_pass_frames
          (@screen_frame + 1...ending).each { |blank| play_blank_sound(blank) }
          @sound.run_wakes_short_of(ending)
          @sound.finish_run(@screen_frame, ending)
        end

        # The screen is the one the program was built for (Program#described_console): a game laid
        # out on a smaller console's screen is drawn on that screen here too. A tree made by hand
        # with no program at its root is played the way a program naming no console is.
        def size_screen_for(node)
          program = node.kind == :program ? node : Build.program
          @console = program.described_console
          IR::Buttons.refuse_keys_without_keyboard!(@held.to_a, @console)
          # Whose build's sprite pieces the lines count (#sprite_piece_places).
          @program_played = program
          # How tall a piece of a sprite is on that console, for the lines it counts (#mark_slices_left_out).
          @sprite_piece_height = (program.sprite_piece_size_on(@console.name) || [SpritePieces::SIZE] * 2).last
          # And how far past the screen's edge one still takes an entry of its table.
          @sprite_entry_reach = SpriteLines.entry_reach(program, piece_height: @sprite_piece_height)
          width, height = @console.screen_size
          unless [@screen.width, @screen.height] == [width, height]
            @screen = Framebuffer.new(width: width, height: height, color_bits: @console.color_bits)
          end
          @screen.see_through_mixer = @see_through_mixer
          @screen.dims = @console.fades_by_brightness
          @screen.shown_rows = @console.shown_rows
        end

        # A picture the size of the screen, for painting part of the scene onto by itself.
        def framebuffer_like_screen(fill:) = Framebuffer.new(width: @screen.width, height: @screen.height, fill: fill)
        private :size_screen_for, :framebuffer_like_screen, :finish_sound

        # The picture, painted up to date first if a repaint is owed (see #request_repaint).
        # A light that shows nothing outside it shows the backdrop there as it stands when the
        # picture is read (Framebuffer#backdrop=), as the console's display does.
        def screen
          paint_owed_repaint
          @screen.backdrop = @backdrop
          @screen
        end

        # A variable's stored number now (0 if it was never written); #var and #[] give the game's.
        def raw_var(name)
          @vars[name]
        end

        # #var, #[], #list, #pool and #game_state: a game's own state read back by the names it
        # gave it, in its own units.
        include ReadingBack

        # The program the last #run played, or nil for a tree with no program at its root.
        attr_reader :read_program
        private :read_program

        # True if run() stopped because it hit the step budget rather than a
        # `halt` or the natural end — i.e. it was still looping when we cut it off.
        def stopped_at_budget?
          @stopped_at_budget
        end

        # Set which buttons are held down right now, replacing any previous set.
        # This is the simplest way for a test to supply input: hold some buttons,
        # then run. Returns self so it can be chained before #run.
        def hold(*buttons, **pulls)
          @held = to_button_set(pulls.empty? ? buttons : [*buttons, pulls])
          count_connected_players
          self
        end

        # Drive input that changes over time. The block is called for each frame the
        # screen shows, with its number (1, 2, 3, …), and returns the buttons held for
        # that frame — the headless equivalent of a player working the pad frame
        # by frame. Needed to observe edges (see `pressed`). A pass set to take several
        # frames (#frames_each_pass) calls it once for each of them, so a tap can start
        # and end inside one slow pass. Returns self.
        def input_each_frame(&block)
          @input_script = block
          self
        end

        # Watch a run frame by frame: the block is called at each vblank with the frame
        # number, with #screen holding the image that just settled — for capturing a run
        # to preview it (turn a sequence of frames into a picture or animation). Purely an
        # observer; it changes nothing about how the program runs. Returns self.
        def each_vblank(&block)
          @on_vblank = block
          self
        end

        # Watch the notes start: the block is called with a place of the mix and the voice
        # (Mixer::Voice) a note or sound has just started on it. Purely an observer, for a lowering
        # that holds what a note started at. Returns self.
        def on_voice_start(&block)
          @mixer.on_voice_start = block
          self
        end

        # Watch the mix: the block is called at each blank, after the sound program's wakes before
        # it and before the mix of that blank (and the shapes stepped after it), with the blank's
        # number. Purely an observer, for a lowering whose sound unit works between the blanks.
        # Returns self.
        def before_each_mix(&block)
          @on_before_mix = block
          self
        end

        # Set that a pass ran late. The block is called at each pass with the pass number
        # (1, 2, 3, …) and gives back how many frames that pass took — one on a program
        # that keeps up, more on one that does not. Every one of them moves the music, the mix
        # and the buttons on, as the console's interrupt does; what the game reads of it (the
        # catching up `once_a_frame` and a beat do) is held at the same cap the console holds it
        # at, so a block that gives a hundred has a body caught up ten times.
        #
        # This is here because being late is the one thing this interpreter cannot find out
        # for itself: it has no clock, a frame is over when the program asks for it, and a pass
        # can never overrun one. That is the right answer for an oracle — but it leaves
        # everything a program does about being late untestable here, and what a program
        # does about being late is exactly the interesting part. So a test sets it instead,
        # the way it sets which buttons are held.
        #
        # What it moves, and it is only this: how many frames the pass just ended answers
        # for. A `once_a_frame` body runs that many times, a beat in frames counts that
        # many, a one-shot's counter jumps that far, a song moves on that many frames, a
        # recording the game plays is that many frames further through, and the buttons are
        # read that many times (the input script is called once for each).
        # It does not make the interpreter slow — a timer still accrues a pass's worth, and
        # `frames:` still counts passes.
        # Nothing here pretends to be a clock; it pins what a program means when the console
        # tells it the truth. Returns self.
        def frames_each_pass(&block)
          @frames_script = block
          self
        end

        # Fill each face of a place the way a console's chip does, not by #exec_fill_face's own rule:
        # +filler+ is handed what the face is (#exec_fill_face works out the picture, the corners, the
        # edges and the perspective as it always does) and paints it on the screen. A console whose
        # graphics chip fills faces by rules of its own has its checked run tell the interpreter so,
        # and every number the place's drawing works out is still the interpreter's; only the pixels
        # inside a face are the chip's (PS1::CheckedRun). Returns self.
        def fill_faces_with(filler)
          @face_filler = filler
          self
        end

        # Fade faces into fog the way a console does, not by the plain meaning of `fog`: +source+
        # is asked for each fogged face's fog (#of, given the fill's fog and corners), which gives
        # nil for a face it leaves as it is, or the colour each of its pixels takes (#color_at).
        # A console whose build rounds fog has its check tell the interpreter so
        # (GBA::FaceFogShades). Returns self.
        def fog_faces_with(source)
          @face_fog = source
          self
        end

        # Draw places the way a console does, not by the framework's own statements. +drawer+ is
        # asked of each `draw_place` line whether it takes it (takes?(line)); for one it does, the
        # statements under the line run as ever except the calls that draw faces, and then the
        # drawer is handed the screen and a PlaceDrawing::Request (draw_place(screen, request)),
        # everything the line asks for worked out. A shape the line passes over whole, being out
        # of view, is not handed over. A console that turns a place's corners with a chip of its
        # own has its checked run tell the interpreter so. `screen_spot` is worked out as ever.
        # Returns self.
        def draw_places_with(drawer)
          @place_drawer = drawer
          self
        end

        # Draw each stretched column the way a console's chip does, not by #exec_draw_column_at's
        # own rule: +filler+ is handed the picture, the column of it, and where the column stands,
        # every number still the interpreter's, and paints it on the screen (PS1::CheckedRun).
        # Returns self.
        def fill_columns_with(filler)
          @column_filler = filler
          self
        end

        # Mix each see-through layer the way a console's chip does, not by Framebuffer#mix_see_through's
        # own rule: +mixer+'s mix(color, under, near, far) gives the colour a pixel of the layer shows over
        # what is under it, at its two shares in sixteenths. Which pixels are mixed, with what and at what
        # shares, is still the interpreter's; only the arithmetic is the chip's (PS1::CheckedRun). Returns
        # self.
        def mix_see_through_with(mixer)
          @see_through_mixer = mixer
          @screen.see_through_mixer = mixer
          self
        end

        # Play the sound on after a run stops at its frame limit, through the pass it stops in,
        # which is +frames+ long. No game code runs. A console whose sound is woken while the game
        # waits has played that pass's wakes by the time it is read, so its checked run says how
        # long the pass was, by the console's own count of blanks (PS1::CheckedRun). Every blank
        # before the one ending the pass does its work, and so does every timer wake before that
        # blank. Nothing of that blank is played: its wake is the first to hear what the pass
        # asked for. Returns self.
        def play_sound_through_stopped_pass(frames)
          @stopped_pass_frames = frames
          self
        end

        # The sound log entries made by moving the sound on past the end of a run: +done+, those
        # of the steps a console finished, and +begun+, those of every step it began.
        PastRunEnd = Data.define(:done, :begun)

        # Move the sound on +steps+ times after a run, for a checker that read a console which did
        # so through the pass the run stopped in, +done+ of them to the end, while +frames+ screen
        # frames went by. A step is a wake of the driver's timer where the game's sound is on one,
        # and a screen frame's sound otherwise. Nothing that pass asked for is taken up, but what
        # went with a `now: true` call on a driver's timer, at the call's moment. No game code
        # runs. The music's volume stays as the last pass to end left it. For a console that reads
        # it where the game keeps it, +level_writes_before+ says for each step how many of
        # #level_writes had been made as it began, and each step plays at the last of those.
        #
        # For a console whose driver is woken by a timer of its own and changes no clock: not for a
        # driver woken by the blank (SoundTimeline#driver_on_blank?) or one that switches clocks.
        #
        # Gives the entries logged (PastRunEnd), or nil where the frames cannot hold that many
        # steps, or the game makes no sound. It moves the sound program on, so it is the last thing
        # done with a run: read everything else first.
        def play_sound_past_run_end(steps:, done:, frames:, level_writes_before: nil)
          return unless @sound

          @sound.drop_requests_of_stopped_pass
          before = @audio.size
          levels = level_writes_before&.map { |count| @level_writes[count - 1] if count.positive? }
          after_done = @sound_timeline.timer? ? play_wakes_past_run_end(steps, done, frames) : play_blanks_past_run_end(steps, done, frames, levels)
          after_done && PastRunEnd.new(done: @audio[before...after_done], begun: @audio.drop(before))
        end

        # Set that setting up took +count+ frames with the screen off, before the first frame it
        # shows. A console whose screen draws nothing while it is off — the Color's — reads its
        # buttons and plays its music from the screen's interrupt, which those frames never raise,
        # so they move nothing on but `frames_since_power_on`, which counts them at the first
        # frame. (A screen that is on while the game sets up is #frames_each_pass's first pass.)
        # Returns self.
        def frames_setting_up(count)
          @frames_setting_up = count
          self
        end

        # Give the cartridge a clock, reading +time+ at power-on, the way #hold gives it buttons.
        # It moves on one of the console's frames for every frame the screen shows — a little more
        # than a sixtieth of a second (Console::Description#frame_seconds), so a run of sixty frames sees a
        # second go by — however many passes of the game loop those took. With
        # +set: false+ the clock is there and was never set, which a game can ask (`clock.set?`).
        #
        # A run never told reads no clock at all (`clock.present?` is false), which is what a
        # cartridge without the chip reads — so nothing a test checks ever depends on the time it
        # happens to be when the test runs. A console whose clock is always there
        # (Console::Description#clock_always_present, the PC's) reads one set at IR::Clock::UNTOLD_START.
        #
        # The chip is the one the program's console carries: on a console whose chip keeps no date
        # (Console::Description#clock_keeps_date) it counts days from the day +time+ names, the game
        # reads no date until it sets one, and +set: false+ is a chip that stopped, which setting
        # the clock starts again. +keeps_date+ sets which kind of chip it is instead,
        # for a run checked against a cartridge for another console than the one the program was
        # built for. Returns self.
        def clock_at(time, set: true, keeps_date: nil)
          @clock_started = time
          @clock_set = set
          @clock_keeps_date = keeps_date
          self
        end

        # Hand the program a file as it starts (IR::StartFile): +bytes+, a String of the file's
        # bytes, which a game built with its data pack left out reads its pack from. A program that
        # reads one is played with the file's numbers in place (StartFile.filled), and stops with a
        # ProgramError when it is handed none or the wrong one; a program that reads none never
        # looks at it. Returns self.
        def hand_file(bytes)
          @handed_file = bytes
          self
        end

        # Play the game as one machine of a match (Network::Lockstep) of +players+ players and the seed
        # +seed+, so a tape of the match replays it. Two things make a match's game another game than
        # the same presses played alone, and both happen at the end of the first pass, the one the game
        # sets itself up in (the computer builds' first wait):
        #
        # - every machine adds the match's seed to the game's random numbers, once (rg_game_mix_seed),
        #   so a game that chose `seed 7` keeps its own choice and every machine draws the same numbers.
        #   A game that draws no random numbers has nothing to add it to.
        # - every machine is handed a number for each player of the match from the first buttons it
        #   reads, so `players_connected` counts them all from then, whoever has pressed a button. Alone,
        #   a player counts from the first press (#count_connected_players).
        #
        # The interpreter does both at that moment (#join_match_at_first_wait). Returns self.
        def play_as_match(seed:, players:)
          @match_seed = seed
          @match_players = players
          self
        end

        # Add +seed+ to the game's random numbers once it has set itself up, at the end of its first pass,
        # as a match adds its seed (#play_as_match) but with no other player: so one build plays as many
        # runs of the random numbers as there are seeds, and a game that chose `seed 7` keeps its
        # choice. The computer builds do the same at their first wait (Computer::Lowering#mix_seed,
        # `--seed` to the windowless program). Returns self.
        def mix_seed_after_setup(seed)
          @match_seed = seed
          self
        end

        private

        # Can what is seen through a layer change while nothing moves? Then the picture is one
        # that is built again from the scenery, like a scrolled one, and the sprites have to
        # be kept for that build rather than painted once onto a picture that stays.
        #
        # Two things do it. A see-through amount the game works out, which is told again
        # before each frame (the only program with a :see_through statement). And a fade the
        # display itself does, in a program with a see-through layer: the display blends two
        # layers or fades the picture, never both, so the layer is solid while the fade is on
        # and see-through again when it lifts (see #exec_fade).
        #
        # A picture that stays cannot hold either. Its sprites are painted onto it once and
        # are not kept to paint again, and the copy of the scenery it keeps to put back where
        # a sprite was (see #scene_framebuffer) is painted into a buffer of its own, which
        # knows of no fade and holds the layer as it was seen through when the copy was made.
        def see_through_picture_changes?(program)
          return false unless @see_through

          program.walk.any? do |child|
            child.kind == :see_through || (child.kind == :fade && !@fading.palette_walk?(child))
          end
        end

        # Is anything in the see-through layer a sprite?
        def see_through_sprites?
          !@see_through.nil? && @objects.each_value.any? { |obj| @see_through.key?(obj.layer) }
        end

        # Refuse a program the console could not show, before drawing a frame of it.
        #
        # This interpreter is the answer key: a game's own tests run here because it is
        # fast and needs no emulator, and what it shows has to be what the console would
        # show. Nothing stops it painting five background layers — it has no layers, only
        # a picture — so without this a game got a green suite here and a failed build
        # from the cartridge later, over a fact about the console that was knowable from
        # the program all along.
        #
        # The rules and their words live with the guardrails Checks::LayerRefusals lists, which the build
        # and the cartridge lowering both ask as well, so all three refuse the same
        # programs in the same sentence.
        def refuse_too_many_layers!(node)
          refusal = Guardrails::Checks::LayerRefusals.message(node)
          raise ProgramError, refusal if refusal
        end

        # The same answer about sprites: this picture has room for any number of them, and a
        # game for a console can keep only so many places. See Guardrails::Checks::TooManySprites.
        def refuse_too_many_sprites!(node)
          refusal = Guardrails::Checks::TooManySprites.new.refusal_message(node)
          raise ProgramError, refusal if refusal
        end

        # ...and about a sprite's colors: this picture paints each of a sprite's pictures in
        # whatever colors it holds, and the console draws them all from one list. See
        # Guardrails::Checks::PosesWithDifferentColors.
        #
        # +as_built+ is +node+ before the file it is handed was read into it (StartFile.filled): the
        # check tells a pose drawn in the bank its frame names by what the build left to read from
        # the file, which the filled program no longer holds. Without it, a sprite following such
        # poses whose frames name two banks would be refused here and played by the build for a
        # computer, which the check lets through. The colours are compared as filled.
        def refuse_poses_with_different_colors!(node, as_built)
          refusal = Guardrails::Checks::PosesWithDifferentColors.new.refusal_message(node, as_built: as_built)
          raise ProgramError, refusal if refusal
        end

        # ...and about a picture the game paints from a list: this picture could show it as one
        # pose of several, and no console's build lays one out beside other poses. See
        # Guardrails::Checks::PaintedPictureWithOtherPoses.
        def refuse_painted_picture_with_other_poses!(node)
          refusal = Guardrails::Checks::PaintedPictureWithOtherPoses.new.refusal_message(node)
          raise ProgramError, refusal if refusal
        end

        # ...and about see-through layers: this picture could blend any number at once, and
        # the console blends one a screen. See Guardrails::Checks::SeeThroughPerScreen.
        def refuse_two_see_through_layers!(node)
          refusal = Guardrails::Checks::SeeThroughPerScreen.new.refusal_message(node)
          raise ProgramError, refusal if refusal
        end

        # Register every definition in the tree up front — funcs, named sound
        # effects, songs and timer handlers — so an op can refer to one defined later in
        # the program (a forward reference), the same resolve-names-first move the GBA
        # lowering makes with labels. A handler is armed here rather than where it is
        # written, since it is its timer's from power-on (see Nodes::OnTimer.of).
        def collect_definitions(node)
          @timer_handlers = Nodes::OnTimer.of(node)
          timeline = IR::SoundTimeline.of(node, @console, mix_lines_before_blank: @mix_lines_before_blank)
          timeline = timeline.with_moved_wakes(@wake_moves) if @wake_moves
          @sound_timeline = timeline
          @player.first_fm_channel = IR::Tunes.first_fm_channel(node)
          @chip_plays = IR::ChipSounds.of(node, @console)
          @chip_calls = 0 # the plays so far, which says whose voice the next one takes
          @player.set_chip_plays(@chip_plays, @console.frame_seconds)
          @sound = SoundProgram.new(player: @player, log: @sound_log, timeline: timeline, keeps_last_request: IR::Tunes.keeps_last_request?(node))
          @sound.move_stamps(@request_stamp_moves, rows: @row_stamp_moves || {}) if @request_stamp_moves
          @sound.move_calls(@sound_call_moves) if @sound_call_moves
          if timeline.driver_wakes?
            @player.count_on_timer(Player::TimerCounting.of(node, timeline.wakes_a_second, console: @console,
                                                          on_blank: timeline.driver_on_blank?))
          end
          node.walk do |n|
            case n.kind
            when :func
              @funcs[n.name] = n
            when :define_sound
              @defined_sounds[n.name] = n.effect
            when :song
              @player.declare(n)
            when :song_list
              @player.declare_list(n.name, n.songs)
            when :sound_effect_list
              @player.declare_effects(n.name, n.effects)
            when :sample
              @mixer.declare(n)
            when :list_new
              # A list is room the cartridge sets aside, so it is there, empty, from power-on —
              # wherever it is declared. A scene that shows tiles painted from a list declared
              # inside it puts them up as it takes over, before its declaration has run once.
              # Empty even for a list full of a value: it is the declaration that fills it, on
              # every backend, and the console's memory holds nothing in particular before then.
              @lists[n.name] ||= ListValue.empty_of(n)
            when :table
              @tables[n.name] = TableValues.new(values: n.values, signed: n.signed)
            when :shading
              @shadings[n.name] = Shade.new(n)
            when :data
              @data[n.name] = n.bytes
            when :bitmap
              @data[n.name] = n.pixels
              @bitmaps[n.name] = Assets::Image.of(n)
              @shaded_pictures[n.name] = n if n.shading
            when :tile_run
              # Tiles the game paints from a list: see-through until the first copy.
              @tile_runs[n.name] = n
              n.tiles.each { |tile| @bitmaps[tile] = blank_run_tile(n) }
              store_run_picture(n, Array.new(n.width * n.height, 0)) if n.picture
              @repaints = true
            when :sprite_tiles
              # Sprite tiles the game loads: see-through until the first load.
              @sprite_tile_sets[n.name] = [n, Array.new(n.count) { Array.new(64, 0) }]
            when :tile_pose
              @tile_poses[n.name] = n
            when :backing_buffer
              # Reserve the patch. `pixels` stays nil until the first save_region
              # fills it — a restore before any save has nothing to put back.
              @backing[n.name] = { width: n.width, height: n.height, pixels: nil }
            when :color_list
              @color_lists[n.name] = n
            when :picture_groups
              @picture_groups[n.name] = n
              @groups_up[n.name] = Array.new(n.slots, Nodes::PictureGroups::NONE)
            when :table_groups
              @table_groups[n.name] = n
              @table_group_loaded[n.name] = nil
              n.tables.each { |table| @table_set_of[table] = n.name }
            when :object
              # Register the object, so present_objects can find its picture and the
              # variables holding where it is and whether it's shown.
              @objects[n.name] = n
            when :layers
              # The stack of depths, known before anything is drawn: a background can
              # name a layer that puts it behind one declared earlier, and the painting
              # has to know that when it starts rather than halfway through.
              @layer_stack = n.names
              @see_through = n.see_through.to_h { |layer| [layer.name, layer] } unless n.see_through.empty?
            when :background
              # Remember every background so present_objects can redraw them under the
              # objects each frame (that clean redraw is what erases the previous frame),
              # and by name so scroll_background can re-window that one.
              @bg_nodes << n
              @bg_by_name[n.name] = n
              # One that follows several lists the game changes looks different whenever one of them
              # is told what to hold, so it is rebuilt from the map as a recoloured one is. So is
              # one held above a row, which the clean picture put back under a moving sprite lacks,
              # since a stamp would reach past its row (#stamp_background), and one with cells in
              # front of the sprites, painted over them as the view is built
              # (#paint_cells_in_front).
              @repaints = true if n.follows_several? || n.above_row || n.cells_in_front?
            when :scroll_background, :place_bar, :box_background
              # A program that scrolls even once can put its background at a non-zero
              # offset, so the whole scene has to be repainted every frame — the static
              # save-under trick objects normally ride on no longer holds. Remember that
              # here so present_objects and scroll_background take the repaint path.
              @repaints = true
            when :scroll_rows
              # A bending background is a moving background: each row sits somewhere new
              # every frame, so the scene has to be repainted like a scrolled one.
              # Declared once and standing from then on (last wins if repeated), which is
              # why it is collected here rather than run as a statement.
              @row_bends[n.name] = n
              @repaints = true
            when :shade_outside
              # A light stands from its declaration, like a bend, and is read again before
              # every frame (see #work_out_shade). It darkens the picture as it is shown, so
              # nothing painted has to be painted again for it.
              @shade = n
            when :affine_background
              # A turned or resized background repaints for the same reason a scrolled one
              # does: every pixel of it can land somewhere new. Present anywhere in the
              # tree at all (even a branch never taken) is enough to know the scene needs
              # full repaints, the same over-approximation scroll_background makes.
              @repaints = true
            when :set_tile, :show_map, :background_colors
              # A background whose cells can change is a background that can look
              # different next frame, so the settled-scene shortcut no longer holds and
              # the picture is rebuilt from the map each frame — the same
              # over-approximation, for the same reason. A whole map handed over at once
              # is the same story on a larger scale, and so is the whole of it drawn from
              # another list of colours.
              @repaints = true
            end
          end
          # A pose drawn from a set shows its tiles as they are now: see-through, to begin with.
          @tile_poses.each_value { |pose| store_tile_pose_picture(pose) }
        end

        def count_step!
          @steps += 1
          return if @steps <= @max_steps

          # A run counting frames has spent the whole budget inside one frame, since the
          # count starts again at every vblank (advance_frame). So this frame is never
          # going to reach one, and there's no settled boundary ahead to stop on. Say so
          # rather than hand back a part-played run: a run that stopped early looks exactly
          # like one that finished, and a test then reads a world frozen mid-frame.
          #
          # A program that has never reached a vblank at all is a different thing and not an
          # error: it has no frames to count, so `frames:` was moot and the budget is its only
          # stop — an unpaced loop (frame_sync: :manual with no wait) is meant to be run that
          # way. That one falls through to the whole-run stop below, which is what it always got.
          raise ProgramError, frame_never_ended_message if @frames_limit && @uses_frames

          @stopped_at_budget = true
          # A frame-based program doesn't stop here — mid-frame would leave a torn,
          # half-drawn screen. Mark it over budget and let it run on to the next frame
          # boundary, where advance_frame stops it with the in-flight frame complete. A
          # program with no frames, or one past the hard cap (its next vblank never came),
          # stops right here.
          @over_budget = true
          throw :halt unless @uses_frames && @steps <= @hard_cap
        end

        # Which frame is in flight: @frame is bumped at the vblank that starts a frame, so the
        # work running now belongs to frame @frame. (A program stuck before its first vblank
        # never gets here — see count_step!.)
        def frame_never_ended_message
          "frame #{@frame} of this run never ended. The program ran #{@max_steps} steps in " \
            "that one frame and did not wait for the screen. A frame ends at that wait, so this " \
            "frame cannot end. Look for a loop in the frame that never stops. If the frame is " \
            "only a heavy one, pass a larger `max_steps:`. With `frames:`, that budget is for " \
            "one frame."
        end

        # What each kind of statement does, one method per kind, called by name in #exec_by_kind —
        # read by the coverage test that holds the interpreter to every kind. A declaration is
        # gathered before the program runs, so it does nothing where it is written
        # (#exec_declaration).
        STATEMENT_KINDS = (%i[
          program set add sub copy negate abs negate_abs clamp save_init save_store save_write save_erase
          save_load_list save_store_list if loop inside repeat break_repeat next_repeat every after list_new list_push list_drop list_set list_fill list_copy list_pack
          list_sort blit blit_pose save_region restore_region call call_one_of case halt stop wait_vblank
          hide_sprites rumble screen clear_screen pixel fill_rect draw_rect_at draw_column_at
          draw_place fill_face draw_text draw_digit background scroll_background place_bar box_background
          affine_background background_colors color_list_holds show_picture_group load_table_group scroll_rows shade_outside
          show_light_now camera fade tint pixelate see_through present_objects set_tile set_tile_block show_held_tiles
          show_map copy_tiles copy_owed_tiles load_sprite_tiles enable_sound beep noise wave stop_wave
          play_song play_from_list play_sound_effect stop_music hold_music sound_clock play_sample stop_sample
          timer_start timer_stop on_timer set_clock
        ] + Nodes.of_role(:declaration)).freeze

        # A statement, by its kind. A `case` over literal kinds is one table lookup and a call.
        # +kind+ is the node's, handed on by #exec, which has already read it.
        def exec_by_kind(node, kind = node.kind)
          case kind
          when :program then exec_program(node)
          when :set then exec_set(node)
          when :add then exec_add(node)
          when :sub then exec_sub(node)
          when :copy then exec_copy(node)
          when :negate then exec_negate(node)
          when :abs then exec_abs(node)
          when :negate_abs then exec_negate_abs(node)
          when :clamp then exec_clamp(node)
          when :save_init then exec_save_init(node)
          when :save_store then exec_save_store(node)
          when :save_write then exec_save_write(node)
          when :save_erase then exec_save_erase(node)
          when :save_load_list then exec_save_load_list(node)
          when :save_store_list then exec_save_store_list(node)
          when :if then exec_if(node)
          when :loop then exec_loop(node)
          when :inside then exec_inside(node)
          when :repeat then exec_repeat(node)
          when :break_repeat then exec_break_repeat(node)
          when :next_repeat then exec_next_repeat(node)
          when :every then exec_every(node)
          when :after then exec_after(node)
          when :list_new then exec_list_new(node)
          when :list_push then exec_list_push(node)
          when :list_drop then exec_list_drop(node)
          when :list_set then exec_list_set(node)
          when :list_fill then exec_list_fill(node)
          when :list_pack then exec_list_pack(node)
          when :list_copy then exec_list_copy(node)
          when :list_sort then exec_list_sort(node)
          when :blit then exec_blit(node)
          when :blit_pose then exec_blit_pose(node)
          when :save_region then exec_save_region(node)
          when :restore_region then exec_restore_region(node)
          when :call then exec_call(node)
          when :call_one_of then exec_call_one_of(node)
          when :case then exec_case(node)
          when :halt then exec_halt(node)
          when :stop then exec_stop(node)
          when :wait_vblank then exec_wait_vblank(node)
          when :hide_sprites then exec_hide_sprites(node)
          when :rumble then exec_rumble(node)
          when :screen then exec_screen(node)
          when :clear_screen then exec_clear_screen(node)
          when :pixel then exec_pixel(node)
          when :fill_rect then exec_fill_rect(node)
          when :draw_rect_at then exec_draw_rect_at(node)
          when :draw_column_at then exec_draw_column_at(node)
          when :draw_place then exec_draw_place(node)
          when :fill_face then exec_fill_face(node)
          when :draw_text then exec_draw_text(node)
          when :draw_digit then exec_draw_digit(node)
          when :background then exec_background(node)
          when :scroll_background then exec_scroll_background(node)
          when :place_bar then exec_place_bar(node)
          when :box_background then exec_box_background(node)
          when :affine_background then exec_affine_background(node)
          when :background_colors then exec_background_colors(node)
          when :color_list_holds then exec_color_list_holds(node)
          when :show_picture_group then exec_show_picture_group(node)
          when :load_table_group then exec_load_table_group(node)
          when :scroll_rows then exec_scroll_rows(node)
          when :shade_outside then exec_shade_outside(node)
          when :show_light_now then exec_show_light_now(node)
          when :camera then exec_camera(node)
          when :fade then exec_fade(node)
          when :tint then exec_tint(node)
          when :pixelate then exec_pixelate(node)
          when :see_through then exec_see_through(node)
          when :present_objects then exec_present_objects(node)
          when :set_tile then exec_set_tile(node)
          when :set_tile_block then exec_set_tile_block(node)
          when :show_held_tiles then exec_show_held_tiles(node)
          when :show_map then exec_show_map(node)
          when :copy_tiles then exec_copy_tiles(node)
          when :copy_owed_tiles then exec_copy_owed_tiles(node)
          when :load_sprite_tiles then exec_load_sprite_tiles(node)
          when :enable_sound then exec_enable_sound(node)
          when :beep then exec_beep(node)
          when :noise then exec_noise(node)
          when :wave then exec_wave(node)
          when :stop_wave then exec_stop_wave(node)
          when :play_song then exec_play_song(node)
          when :play_from_list then exec_play_from_list(node)
          when :play_sound_effect then exec_play_sound_effect(node)
          when :stop_music then exec_stop_music(node)
          when :hold_music then exec_hold_music(node)
          when :sound_clock then exec_sound_clock(node)
          when :play_sample then exec_play_sample(node)
          when :stop_sample then exec_stop_sample(node)
          when :timer_start then exec_timer_start(node)
          when :timer_stop then exec_timer_stop(node)
          when :on_timer then exec_on_timer(node)
          when :set_clock then exec_set_clock(node)
          else exec_declaration_or_refuse(node)
          end
        end

        def exec(node)
          count_step!
          # The interpreter is a portable-only backend: it faithfully models every
          # target-neutral op but refuses a hardware-only one (opaque native bytes it
          # can't run) rather than skipping it — a silent skip would make the oracle's
          # screen diverge from the console's. Which kinds are hardware-only comes from
          # IR::Portability, so a kind newly tagged there is refused here automatically,
          # with no new branch to add.
          kind = node.kind
          if Portability.hardware_only?(kind)
            raise ProgramError,
                  "the reference backend can't run #{kind.inspect} — it's a hardware-only op the " \
                  "interpreter can't model; keep it out of code you run headlessly"
          end
          paint_owed_repaint if @picture_owed && !defers_repaint?(node)
          exec_by_kind(node, kind)
        end

        def exec_program(node)
          node.children.each { |child| exec(child) }
        end

        # A declaration: gathered before the program runs (see #collect_definitions), so nothing
        # happens where it is written, just as a func body runs only when something calls it.
        def exec_declaration(_node) = nil

        def exec_declaration_or_refuse(node)
          return exec_declaration(node) if Nodes.of_role(:declaration).include?(node.kind)

          raise ProgramError, "the reference backend cannot execute #{node.kind.inspect} (#{node.category}) yet"
        end

        def exec_set(node)
          @vars[node.var] = eval_value(node.value)
          record_level_write(node.var)
        end

        # Keeps the number just written to +name+ where it is the music's volume (#level_writes).
        private def record_level_write(name)
          @level_writes << @vars[name] if name == IR::Tunes::LEVEL
        end

        def exec_add(node)
          @vars[node.var] = Int32.add(@vars[node.var], eval_value(node.operand))
        end

        def exec_sub(node)
          @vars[node.var] = Int32.sub(@vars[node.var], eval_value(node.operand))
        end

        def exec_copy(node)
          @vars[node.dest] = @vars[node.src]
          record_level_write(node.dest)
        end

        def exec_negate(node)
          @vars[node.var] = Int32.neg(@vars[node.var])
        end

        def exec_abs(node)
          # |v|: flip it only when it's negative.
          v = @vars[node.var]
          @vars[node.var] = v.negative? ? Int32.neg(v) : v
        end

        def exec_negate_abs(node)
          # -|v|: flip it only when it's positive.
          v = @vars[node.var]
          @vars[node.var] = v.positive? ? Int32.neg(v) : v
        end

        def exec_clamp(node)
          @vars[node.var] = clamp_value(@vars[node.var], eval_value(node.min),
                                          eval_value(node.max))
        end

        def exec_if(node)
          if eval_value(node.cond).zero?
            node.else&.children&.each { |child| exec(child) }
          else
            node.children.each { |child| exec(child) }
          end
        end

        # In the order the console runs a game loop's frame boundary (IR::Frames.loop_in_console_order).
        def exec_loop(node)
          order = IR::Frames.console_order_of(node, @console)
          order.before.each { |child| exec(child) }
          @loops_running << order
          loop { order.each_time.each { |child| exec(child) } }
        ensure
          @loops_running.pop
        end

        # A pass that halts ends as every pass does, with its sprites and scroll placed, where its
        # console places them at the end of a pass (IR::Frames::ConsoleLoop#pass_end).
        def place_pass_end_before_halt
          order = @loops_running.last
          order&.pass_end&.each { |child| exec(child) }
        end

        def exec_inside(node)
          # Hold every cell the children paint inside these edges. The screen answers that
          # question once, for everything, which is why the interpreter needs no per-shape
          # arithmetic here and the other backend does.
          # ...and give back whatever area was in force before, not "anywhere": a routine
          # with an area of its own may be called from inside another's, and the caller's
          # edges still hold for what it draws after the call — as they do on the console,
          # where they are baked into every shape there.
          outer = @screen.area
          @screen.draw_inside(node.x, node.y, node.w, node.h)
          begin
            node.children.each { |child| exec(child) }
          ensure
            @screen.restore_area(outer)
          end
        end

        def exec_repeat(node)
          # A counted loop: the index counts 0..count-1. Evaluate count once,
          # like a for-loop bound. count_step! guards the step budget even when the
          # body is empty.
          count = eval_value(node.count)
          i = 0
          while i < count
            count_step!
            @vars[node.index] = i
            # Checked BEFORE the body, so a loop that is already finished on its first pass
            # runs the body no times at all — the same reading on both backends.
            break if node.stop_when && !eval_value(node.stop_when).zero?
            if jumps_in?(node)
              break if exec_turn_with_jumps(node) == :break
            else
              node.children.each { |child| exec(child) }
            end
            i += 1
          end
        end

        # A `break` or `next` belongs to the innermost repeat around it (IR::LoopJumps), so each is
        # thrown to the nearest catch of its name. Only a loop with a jump of its own catches.
        def exec_break_repeat(_node) = throw(:break_repeat)
        def exec_next_repeat(_node) = throw(:next_repeat)

        # One turn of +node+'s body, which a jump can leave part way: :break once a `break` ran.
        def exec_turn_with_jumps(node)
          left = true
          catch(:break_repeat) do
            catch(:next_repeat) { node.children.each { |child| exec(child) } }
            left = false
          end
          left ? :break : nil
        end

        def jumps_in?(node) = (@loops_with_jumps ||= {}.compare_by_identity).fetch(node) { @loops_with_jumps[node] = LoopJumps.jumps_in?(node) }

        def exec_every(node)
          # A repeating timer, counted in frames rather than in times this code ran: a pass of
          # the game loop is one frame on a program that keeps up and more on one that does
          # not, and a beat given in seconds has to be that many seconds either way. Taking
          # the period off rather than clearing to nought keeps the remainder, so a beat that
          # overshoots does not drift further every time.
          @vars[node.counter] = Int32.add(@vars[node.counter], last_pass_frames)
          if @vars[node.counter] >= node.period
            @vars[node.counter] = Int32.sub(@vars[node.counter], node.period)
            node.children.each { |child| exec(child) }
          end
        end

        def exec_after(node)
          # A one-shot timer, likewise — and the test is reached rather than LANDED ON,
          # because a pass worth two frames can step over the frame it was waiting for.
          if @vars[node.counter] < node.frames
            @vars[node.counter] = Int32.add(@vars[node.counter], last_pass_frames)
            node.children.each { |child| exec(child) } if @vars[node.counter] >= node.frames
          end
        end

        def exec_list_new(node)
          # Create (or reset) the named list, empty, at its capacity and element width.
          @lists[node.name] = ListValue.of(node)
        end

        def exec_call(node)
          # A call that draws faces, made for a line a drawer has taken (#exec_draw_place).
          return @place_reached = true if @calls_drawn_by_drawer&.include?(node.target)
          return send_kept_faces if node.target == PlaceRun.send_faces_routine && @place_drawer&.sends_faces?

          call_func(node.target)
        end

        def exec_halt(node)
          place_pass_end_before_halt
          stop_motor
          @log << [:halt]
          throw :halt
        end

        # The game stops with the message the build kept (Nodes::Stop).
        # Each number the line held is read as it stops, and put where the message holds a place.
        def exec_stop(node)
          numbers = (node.values || []).map { |each| eval_value(each) }
          raise ProgramError, Nodes::Stop.filled(node.message, numbers)
        end

        def exec_wait_vblank(node)
          advance_frame
          @sprite_tile_loads = 0 # the gap copied this pass's loads (see #exec_load_sprite_tiles)
        end

        # +backdrop+ is the colour the screen shows wherever nothing is drawn: a scene's arrival
        # sets its own (IR::SceneHandover::Arrival#backdrop), and the game's own `screen` its own.
        def exec_screen(node, backdrop: @handover.backdrop_of(node))
          # Remember the chosen mode; the fake screen already models the bitmap the
          # draw ops assume. Double buffering (node.buffered) asks it for a second
          # page: the display shows one picture while the program draws into the other,
          # and they trade places at the frame boundary. A frame's drawing therefore
          # lands on one of the two, so a program that adds to what is already there
          # puts half its additions on each page. See Framebuffer#paged=.
          #
          # Handing over to another kind of screen replaces the whole display (see
          # IR::SceneHandover), so the old picture is wiped and nothing is up any more: a
          # scene's scenery is put up again when it comes back rather than taken as still
          # there. A switch between single- and double-buffered bitmap keeps the same
          # surface, so it wipes nothing.
          crossing = IR::SceneHandover.crossing?(@screen_mode, node.mode)
          if crossing
            @backdrop = backdrop unless backdrop.nil? # nil: the backdrop follows a list, and stays as it has it
            @screen.clear(@backdrop)
            @screen.over_picture = nil
            reset_scenery_state
          else
            show_backdrop(backdrop, first_screen: @screen_mode.nil?)
          end
          @screen_mode = node.mode
          # A tear-free screen is two pages only where the console keeps two; one that only ever
          # shows a picture whole keeps one, and a single paint is on every frame there.
          @buffered = (node.buffered || false) && @console.painted_pages == 2
          @screen.paged = @buffered
          @screen.tint_by_display = tint_by_display? # a tint in force is mixed this screen's way
          @screen.show_in_blocks(painted_screen? ? @block : 1) # the size of a block outlasts the screen it was set on
          put_up_always_up if crossing && IR::SceneHandover.tiles?(node.mode)
        end

        # The colour wherever nothing is drawn becomes +color+: the picture is painted again over it
        # where anything is up, sprites as much as scenery, so every empty place shows it at once
        # and nothing is taken off the screen, as the console shows its backdrop colour the moment
        # it is given another. Nil leaves it as it is (IR::SceneHandover#backdrop_follows_list?).
        #
        # Under the game's first `screen` line (+first_screen+) the sprites are not repainted: the
        # console shows none of them before the picture after that one.
        def show_backdrop(color, first_screen: false)
          return if color.nil? || color == @backdrop

          @backdrop = color
          @scene_fb = nil
          sprites_up = !first_screen && !@obj_layer.empty?
          @bg_shown.empty? && !sprites_up ? @screen.clear(@backdrop) : request_repaint
        end

        # Arrive on the screen a scene draws on, for a scene that names none: one reached from
        # a screen of another kind crosses back to its own, the same as if it had named it. Its
        # backdrop is the game's, or black on a painted screen (Arrival#backdrop).
        def cross_to_scene_screen(arrival)
          screen = IR::Modes::SCREEN_OF_MODE.fetch(arrival.mode)
          unless IR::SceneHandover.crossing?(@screen_mode, screen)
            # The scene's screen is up from here, whether or not a line named one, so a screen of
            # another kind after it takes over.
            @screen_mode ||= screen
            return show_backdrop(arrival.backdrop)
          end

          exec_screen(Build.screen(screen, buffered: arrival.mode == IR::Modes::BUFFERED), backdrop: arrival.backdrop)
        end

        # Put up again what every screen drawn from tiles shows, once a screen of another kind
        # has replaced the display (see IR::SceneHandover#always_up): nothing else would, since
        # a line in the setting up does not run again. As declared — every changed cell and the
        # map chosen were left behind with the display. A background whose line has not run yet
        # stays down until it does.
        def put_up_always_up
          always = @handover.always_up
          always.scenery.each do |bg|
            @bg_maps.delete(bg.name)
            put_up_background(bg) if @put_up_once.include?(bg)
          end
          always.map_choices.each { |var| @vars[var] = 0 }
          (always.painted_tiles + always.painted_pictures).each { |run| copy_run_tiles(run) }
        end

        def exec_clear_screen(node)
          @screen.clear(resolve_color(node.color))
        end

        def exec_pixel(node)
          @screen.set_pixel(eval_value(node.x), eval_value(node.y), resolve_color(node.color))
        end

        def exec_fill_rect(node)
          @screen.fill_rect(eval_value(node.x), eval_value(node.y),
                            eval_value(node.w), eval_value(node.h),
                            resolve_color(node.color))
        end

        def exec_draw_rect_at(node)
          # A rectangle whose position and size are all computed at run time. A width
          # or height of zero or less covers no pixels, so nothing is drawn.
          @screen.fill_rect(eval_value(node.x), eval_value(node.y),
                            eval_value(node.w), eval_value(node.h), resolve_color(node.color))
        end

        def exec_scroll_rows(node)
          # A standing declaration, gathered up front (collect_definitions) — the rows are
          # worked out in the gap between frames, not where it is written (#work_out_bends).
          # Reaching it inline repaints, so a program that never waits for the screen, whose
          # rows are worked out as they are painted (#bend_offset_at), still shows the bend.
          request_repaint
        end

        # A standing declaration, gathered up front (collect_definitions) and worked out at
        # every frame boundary — reaching the line itself does nothing.
        def exec_shade_outside(_node); end

        # The light worked out again here: the picture being drawn is read with it, as the
        # console's display reads rows handed to it while it draws.
        def exec_show_light_now(_node) = work_out_shade

        # Where the light is on each row, worked out in the gap before a frame, the moment the
        # console works its table out: every row's span from the program's own expressions,
        # and how far the rest of the row is darkened, in the display's sixteenths. A light that
        # shows nothing outside it is on while that is more than none.
        def work_out_shade
          return unless @shade

          spans = Array.new(@screen.height) do |row|
            @vars[@shade.row] = row
            @shade.children.each { |child| exec(child) } # what the light works out once a row, before its edges
            [eval_value(@shade.left), eval_value(@shade.right)]
          end
          @screen.shade_outside(spans, FadeSteps.sixteenths(eval_value(@shade.amount)), shuts_out: @shade.shuts_out)
        end

        def exec_camera(node)
          @screen.camera_to(eval_value(node.x), eval_value(node.y))
        end

        # The sound switched on, and the main volume the game named for everything it plays
        # (Program#main_volume), which a console with one writes as it switches its sound on: the
        # log says it only where the game named one.
        def exec_enable_sound(node)
          @sound_log << [:enabled, *@read_program&.main_volume]
          @player.preload_chip_voices
        end

        # Shake the player's hands (Nodes::Rumble): the motor runs on the frames the screen shows
        # from the next on (#step_motor), as the console's interrupt runs it as each frame starts.
        # Nothing on a console whose cartridge has no motor.
        def exec_rumble(node)
          return unless @console.rumbles

          @rumble_left = IR::Rumble.frames(eval_value(node.frames))
          @rumble_bits = eval_value(node.pattern) & 0xFF
        end

        # One frame of the motor, read from the pattern as IR::Rumble reads it, while the rumble
        # lasts; off once it has run out.
        def step_motor
          return @motor_on = false unless @rumble_left.positive?

          @motor_on, @rumble_bits = IR::Rumble.step(@rumble_bits)
          @rumble_left -= 1
        end

        # A game that halts or goes wrong shakes nothing from then on.
        def stop_motor
          @rumble_left = 0
          @motor_on = false
        end

        # The game's own sound on a voice is played at its stamp, as the pass's end stamps it
        # (SoundProgram#deliver): what it is worked out from is read here, as the code reaches it.
        def exec_beep(node)
          tone = resolve_effect(node)
          name = node.tone if node.tone.is_a?(Symbol)
          @sound.deliver(:own_sound, [[:beep, tone], Player::BEEP_CHANNEL, name, tone.frequency])
        end

        def exec_noise(node)
          @sound.deliver(:own_sound, [[:noise, resolve_noise(node)], nil, node.preset, nil])
        end

        def exec_wave(node)
          entry = [:wave, { shape: node.shape, frequency: node.frequency, volume: node.volume }]
          @sound.deliver(:own_sound, [entry, Player::WAVE_CHANNEL, nil, node.frequency])
        end

        def exec_stop_wave(node)
          @sound.deliver(:own_sound, [[:stop_wave], Player::WAVE_CHANNEL, nil, nil])
        end

        # Names the tune; the sound program picks it up at the wake after its stamp (SoundProgram),
        # or here when the game set `now: true`.
        def exec_play_song(node)
          return @sound.deliver(:song, [node.name], at_row: row_stamp(node)) unless starts_here?(node)
          return deliver_at_call(:song, [node.name]) if stamped_at_call?

          @sound.play_here(@screen_frame, level: level_at_call) do
            @player.request_song(node.name)
            start_song_here
          end
        end

        # The number is worked out here and handed over: which song a game picks can be an
        # expression, and evaluating one is the interpreter's business, not the player's.
        def exec_play_from_list(node)
          which = eval_value(node.which)
          return @sound.deliver(:song_in_list, [node.name, which], at_row: row_stamp(node)) unless starts_here?(node)
          return deliver_at_call(:song_in_list, [node.name, which]) if stamped_at_call?

          @sound.play_here(@screen_frame, level: level_at_call) { start_song_here if @player.request_song_at(node.name, which) }
        end

        # The music volume set as a sound is started where the game asks, which goes with the call.
        def level_at_call = @vars.fetch(IR::Tunes::LEVEL, nil)

        def start_song_here
          @player.start_song_here(level: level_at_call,
                                  rounds_ticks: @console.call_rounds_ticks)
        end

        def exec_play_sound_effect(node)
          which = eval_value(node.which)
          return @sound.deliver(:effect, [node.name, which], at_row: row_stamp(node)) unless starts_here?(node)
          return deliver_at_call(:effect, [node.name, which]) if stamped_at_call?

          @sound.play_here(@screen_frame, level: level_at_call) { @player.request_effect(node.name, which, at_call: true) }
        end

        # Whether +node+'s sound is asked `now: true` and is started so. Before the game loop
        # a driver the blank wakes has no wake to move it on, so there it waits for the first one,
        # as a request with no `now:` does.
        def starts_here?(node)
          return false unless node.at_call

          !(@console.blank_wake_makes_at_call_requests && @sound_timeline.timer? && @loops_running.empty?)
        end

        # Whether a request with `now: true` is stamped at its call and taken up by the
        # timer's next wake, rather than played where the game asks. In a game that changes its
        # clock, a build that holds a timer's requests to the pass's end lists them on either
        # clock, so a call there is stamped for a wake of the blank too.
        def stamped_at_call?
          listed = @sound_timeline.switching? && @console.timer_requests_wait_for_pass_end
          (@sound_timeline.timer? || @sound_timeline.driver_on_blank? || listed) && !@console.timer_at_call_requests_unstamped
        end

        # The moment a request sent at a row (`sent_after_rows:`) is stamped with: that many screen
        # lines after the blank that started this pass (IR::SoundTimeline#row). Nil for a plain
        # request.
        def row_stamp(node) = node.sent_after_rows && @sound_timeline.row(@screen_frame, node.sent_after_rows)

        def exec_stop_music(node)
          @sound.deliver(:stop, [])
        end

        def exec_hold_music(node)
          @sound.deliver(:hold, [node.held])
        end

        def exec_sound_clock(node)
          @sound.deliver(:clock, [node.to_timer, node.first_wake_after])
        end

        # A recording started where the game called for it. Played as the call is made, which the
        # console's blanks in a pass that spans several would not agree with where the cartridge's
        # call is after one of them (#move_recording_calls): then the blanks before it do not
        # hear it, and its entry is timed at the call.
        #
        # The call takes up no request of the pass: the cartridge's routine for a recording never
        # touches the request list. A call with no moment left in the list is not moved.
        #
        # Where the recording is heard at a wake (#recording_calls_wait_for_wake?), the game's call
        # is a request the sound program plays at the wake that hears it, as it plays a beep
        # (#deliver_recording_call): the cartridge's sound code takes the request at its next wake.
        def exec_play_sample(node)
          return exec_chip_play(node) if @chip_plays&.play?(node.name)

          moved = @recording_call_moves&.shift
          return deliver_recording_call { @mixer.start(node) } if !moved && recording_calls_wait_for_wake?
          return @mixer.start(node) unless moved

          @sound.play_here(@screen_frame, moved, with_requests: false) { @mixer.start(node) }
        end

        def exec_stop_sample(node)
          return exec_chip_stop(node) if @chip_plays&.play?(node.name)

          moved = @recording_call_moves&.shift
          return deliver_recording_call { @mixer.stop(node.name) } if !moved && recording_calls_wait_for_wake?
          return @mixer.stop(node.name) unless moved

          @sound.play_here(@screen_frame, moved, with_requests: false) { @mixer.stop(node.name) }
        end

        # A play of a sound an FM chip makes (IR::ChipSounds): the game writes the chip, so it is
        # logged as its own sound is. The mixer sounds its recording, which is what the interpreter
        # is heard to play, and logs none of it.
        def exec_chip_play(node)
          volume = IR::ChipSounds.volume(node.volume)
          return if volume.zero? # a muted play takes no voice and cuts nothing off

          frequency = IR::ChipSounds.frequency(@chip_plays, node.name, node.pitch)
          position = @chip_calls % @chip_plays.channels.size
          @chip_calls += 1
          @mixer.start_chip(node, position)
          @sound.deliver(:own_sound, [[:chip_play, node.name, volume, frequency, position], nil, node.name, frequency])
        end

        def exec_chip_stop(node)
          @mixer.stop_chip(node.name)
          @sound.deliver(:own_sound, [[:chip_stop, node.name], nil, node.name, nil])
        end

        # Whether the game's play and stop of a recording are heard at a wake
        # (#recording_calls_heard_at_wake) in a game whose sound driver names a timer.
        def recording_calls_wait_for_wake? = @recording_calls_at_wake && @sound_timeline.timer?

        # A request with `now: true` on the timer. The music volume goes first, as it is now,
        # so one the pass set before the call is heard with it (SoundProgram#deliver_at_call).
        def deliver_at_call(kind, details)
          send_music_level
          @sound.deliver_at_call(@screen_frame, kind, details)
        end

        # The game's music volume sent to the sound program. A program that never called
        # `music_volume` has no level, rather than a level of 0.
        def send_music_level
          level = @vars.fetch(IR::Tunes::LEVEL, nil)
          @sound.deliver(:level, [level]) unless level.nil?
        end

        # +play+, a recording's start or stop, handed to the sound program to run at the wake that
        # hears it (SoundProgram#deliver, :recording).
        def deliver_recording_call(&play) = @sound.deliver(:recording, [play])

        def exec_timer_start(node)
          # Start (or restart) a timer: it now runs at hz overflows/sec, from no part of an
          # overflow at all (advance_frame moves it on each frame; see #accrue_timer).
          @timers[node.name] = { hz: node.hz, running: true, parts: 0 }
        end

        def exec_timer_stop(node)
          @timers[node.name]&.[]=(:running, false)
        end

        # Reaching the line does nothing: the handler was armed before the run began (see
        # #collect_definitions), and advance_frame runs its body on each overflow.
        def exec_on_timer(_node); end

        # The mix runs at the cartridge's clock: the nearest the console's sample clock can keep
        # to the rate the program's recordings ask for (Console::SampleClock). How many samples
        # a frame holds is a fact about the hardware the sound plays on, not about the program,
        # and this mix exists to make the very bytes that hardware is handed. A program that
        # mixes nothing has no clock.
        def start_mixer_clock(program)
          return unless IR::Mixing.mixes?(program)

          @mixer.start_clock(clock: @console.sample_clock(IR::Mixing.requested_rate(program)),
                             shapes: IR::Mixing.shapes_any_note?(program), voices: @console.recordings_at_once,
                             levels: @console.mix_levels,
                             full_depth: IR::Mixing.full_depth?(program))
        end

        # The match's players and seed into the game, at the first wait of the run and never again
        # (#play_as_match), or a playing's own seed (#mix_seed_after_setup). Only a game that keeps
        # random numbers has them to add the seed to, as only such a game's computer build has the
        # routine that adds it (Computer::Lowering#mix_seed).
        def join_match_at_first_wait
          return if (@match_players.nil? && @match_seed.nil?) || @match_joined

          @match_joined = true
          @connected = [@connected, @match_players].max if @match_players
          stream = Builder::Randomness::RNG_STATE
          return unless @read_program && Reach.variables(@read_program).include?(stream)

          @vars[stream] = Int32.add(@vars[stream], @match_seed)
        end

        # One vblank: snapshot the current buttons as "previous" (so an edge can
        # be spotted), advance the frame counter, and pull the next frame's input
        # if a script is driving it.
        def advance_frame
          join_match_at_first_wait

          # A console that sends the frame's scroll from a copy as the wait ends has placed it
          # already, so the bends go out beside it (#work_out_bends).
          work_out_bends if @console.sprites_placed_before_wait

          # A light that takes turns goes off with the pass that switched it off: the scene it is
          # off in takes the display's mixing for its own as it starts. It comes back on only
          # from the light worked out at this gap, a frame later (see IR::LightScenes and
          # GBA::Raster#emit_light_leaving). A game whose light never takes turns has no switch.
          @screen.light_off = @vars.fetch(IR::LightScenes::ON, 1).zero?
          lift_placed_fade_for_light

          # A frame boundary is the one safe moment to swap the pages of a tear-free
          # screen, so it happens FIRST — before either stop below. The frame whose
          # drawing just finished is the one being published, and a run that stops here
          # has to stop with that frame on screen rather than with the one before it.
          if @buffered
            paint_owed_repaint # the page being published has to be the finished one
            @screen.flip_pages
            # Sprites over the picture are placed in this same gap, from the numbers the pass
            # just finished, and the console shows them with the page it publishes here. So they
            # are placed now, before a run that stops here, rather than only where the program
            # asks for it after the wait — where they are placed again from the same numbers.
            exec_present_objects(@present_over_picture) if @present_over_picture
          end

          # This is a frame boundary: if we're past the budget, stop HERE — the frame just
          # drawn is complete, and the next one's clear/draws haven't started, so the screen
          # is settled. Reaching a vblank also marks the program as frame-based (see count_step!).
          throw :halt if @over_budget

          # Same settled-boundary stop once we've played the requested number of frames:
          # @frame counts frames already completed, so at == the limit the next frame's
          # draws haven't begun. Not a budget cutoff — it ran exactly as asked, so
          # #stopped_at_budget? stays false.
          throw :halt if @frames_limit && @frame >= @frames_limit

          # A new frame starts here, so the step budget starts again with it: when a run is
          # counting frames, the budget guards one frame rather than the whole run. Counting
          # the run instead makes the budget the real stop condition on any program whose
          # frames cost more than a few thousand steps — it cuts the run short wherever it
          # has got to, and `frames:` silently means nothing.
          @steps = 0 if @frames_limit

          @uses_frames = true
          @screen.held = false # the first frame is set up, so the picture goes on
          @frame += 1
          took = scripted_pass_frames
          # A running timer overflows hz times a second, so it gains hz FRAME_RATE-ths of an
          # overflow this frame (see #accrue_timer) — the whole ones are what timer_ticks reads
          # back, and each whole overflow crossed this frame runs its on_tick handler once.
          accrue_every_timer
          # The mix, the tune and every sounding note's shape all move on once for every frame
          # that really passed, not once for the pass: the console does all of it from the
          # screen's own interrupts, which keep real time. So a recording a game plays ends after
          # as many frames as it lasts, however long the game takes a pass.
          #
          # In the console's order, which is not the order of a frame's own parts. The tune and
          # the shapes are moved on as the screen finishes a picture, just before the game's pass
          # starts; the mix is made as the next picture starts, after the pass. So what the game
          # plays or stops in its pass is in the very next slice, and a note the tune starts has
          # climbed before it is heard (see GBA::Mixer#emit_envelope_step) — and a sound the game
          # starts with a shape takes its shape's first step as it is played, so it has climbed
          # before it is heard too (Mixer#start).
          #
          # The sound program runs lazily, here, through every blank the pass spanned, with every
          # request the pass sent stamped (SoundProgram), the music volume it left among them.
          send_music_level
          @sound.end_pass(@screen_frame, @screen_frame + took)
          (@screen_frame + 1..@screen_frame + took).each do |blank|
            play_blank_sound(blank)
            step_motor
          end
          @sound.flush_calls
          read_buttons(took)
          @log << [:vblank, @frame]
          @on_vblank&.call(@frame)
          store_frame_counters(took)
          work_out_bends unless @console.sprites_placed_before_wait
          work_out_shade
          note_places_at_wait unless @console.sprites_placed_before_wait
        end

        # What the sound program, the mix and the shapes do for the blank numbered +blank+.
        #
        # On the timer clock, the wakes inside a frame run before the mix of the slice its blank
        # ends, so a recording keyed on one is heard from that slice. A console that mixes before
        # the blank (Console::Description#mix_lines_before_blank) has only the wakes up to the mix
        # in it, and the rest are heard in the next. The game's own sound is in that slice too.
        #
        # Where the mix is in the blank's handler itself (SoundTimeline#mixes_in_blank?), the
        # blank's wake and then the shapes come before it, as the retail driver has them: it
        # starts notes before it mixes, and takes a note's first envelope step in the same call
        # that mixes it (MP2K: m4aSoundMain runs MPlayMain, then SoundMainRAM, whose loop adds
        # the attack; pokeemerald's src/m4a.c and src/m4a_1.s). So a note a wake on the blank
        # starts is heard from that slice.
        def play_blank_sound(blank)
          @sound.run_calls_before(blank)
          @sound.run_wakes_before(blank)
          @sound.play_own_sound_before(blank)
          if @sound_timeline.mixes_in_blank?
            @sound.wake_at_blank(blank)
            @mixer.step_envelopes
            @on_before_mix&.call(blank)
            @mixer.mix
          else
            @on_before_mix&.call(blank)
            @mixer.mix
            @sound.run_wakes_after_mix(blank)
            @sound.wake_at_blank(blank)
            @mixer.step_envelopes
          end
          @mixer.count_down_late_starts
          @sound.time_blank(blank)
        end

        # A sound woken by the blanks, moved on over the next +steps+ of them
        # (#play_sound_past_run_end), each at its volume in +levels+, if given. The log's size
        # after the first +done+, or nil where fewer than +steps+ blanks went by.
        private def play_blanks_past_run_end(steps, done, frames, levels)
          return if steps > frames

          sizes = [@audio.size]
          (1..steps).each do |blank|
            @sound.play_music_at(levels[blank - 1]) if levels&.at(blank - 1)
            play_blank_sound(@screen_frame + blank)
            sizes << @audio.size
          end
          sizes[done]
        end

        # A sound woken by the driver's timer, moved on over +frames+ screen frames with no more
        # than +steps+ more wakes (#play_sound_past_run_end). The log's size after the first +done+
        # of them, or nil where the frames hold fewer than +steps+ wakes: no wake due after the
        # blank that would end the last of them can have run.
        private def play_wakes_past_run_end(steps, done, frames)
          first = @sound.woken
          before = @audio.size
          @sound.stop_waking_after(first + steps, marking: first + done)
          (1..frames).each { |blank| play_blank_sound(@screen_frame + blank) }
          @sound.run_wakes_short_of(@screen_frame + frames + 1)
          return unless @sound.woken == first + steps

          done.zero? ? before : @sound.marked_log_size
        end

        # The buttons are read on every frame the screen showed, not once a pass — the console
        # reads them from the screen's own interrupt, which keeps real time whatever the game
        # is doing. A pass that took +took+ frames reads them that many times, asking the
        # input script for each frame by its number on the screen, and every button that went
        # down on any of them is a press for the pass about to start. So a tap shorter than a
        # slow pass is still one press, and a press held across the whole pass is still one.
        # A program that keeps up reads once a pass, which is what it always did.
        def read_buttons(took)
          @pressed = Set.new
          took.times do
            @screen_frame += 1
            @held = to_button_set(Array(@input_script.call(@screen_frame))) if @input_script
            count_connected_players
            @pressed |= @held - @seen
            @seen = @held
          end
        end

        # How many frames this pass took, kept where the other backend keeps it so that a
        # program can read the same two names on either.
        #
        # One unless a test sets otherwise, and it is worth saying why rather than leaving it to
        # be discovered. This interpreter has no clock. A frame is over when the program ends
        # it, so a pass can never overrun one and there is nothing for it to find out. That is
        # the right answer for what it is — an oracle for what a program means, not for how long
        # a console takes over it — so being late is SET for it, by #frames_each_pass, rather
        # than measured. How long a pass really takes is still the console's question alone.
        # How many frames the pass that just ended took, for whatever reads it. A program with no
        # frames at all has never set it, and then a beat is worth one pass, which is what it was
        # worth before any of this existed.
        def last_pass_frames
          step = @vars[IR::Frames::STEP]
          step.nil? || step.zero? ? 1 : step
        end

        # What the test set this pass as worth: at least one, the frame it ran in. Every frame of
        # it is a frame the screen showed, so the music, the mix and the buttons move on by all of
        # them, as the console's interrupt moves them whatever the game is doing.
        def scripted_pass_frames
          return 1 unless @frames_script

          [@frames_script.call(@frame).to_i, 1].max
        end

        # ...and what the game reads of it is held at the cap the console holds it at
        # (IR::Frames::MOST) — so a body asked to catch up can never be asked to catch up further
        # here than it would there — while the count of frames shown takes every one.
        def store_frame_counters(took)
          @vars[IR::Frames::COUNT] += took + @setting_up_uncounted
          @setting_up_uncounted = 0 # counted once, at the first frame
          @vars[IR::Frames::SEEN] = @vars[IR::Frames::COUNT]
          @vars[IR::Frames::STEP] = took.clamp(1, IR::Frames::MOST)
        end

        # Every row of every bend, worked out once a pass, in the gap between frames the game
        # waits at, where the console works them out into the table its display is fed from
        # (GBA::Raster). A pass the console took several frames over is still one gap, so it is
        # one here too however many frames #frames_each_pass sets the pass as answering for. The
        # block is asked 160 times here and nowhere else: painting the picture reads what was
        # worked out, however many times the picture is built. That matters because a block may
        # change the game — count, roll a random number — and one asked more often here than on
        # the console would play a different game.
        #
        # In the console's order: every bend's top row first, then the rest of each bend in
        # turn, which leaves each bend's row at one past the bottom of the screen.
        #
        # The picture changes every frame even when the program draws nothing, since the bend
        # is worked out from whatever its block reads, so it is asked for again here.
        #
        # It comes last in the frame boundary, after anybody watching the run has been shown the
        # frame — the same moment a run that stops here would have stopped at, so a picture read
        # after a run is the one a watcher saw. On a console that places a pass's scroll before
        # its wait (Description#sprites_placed_before_wait) it comes first instead, so a row's
        # bend and its scroll are from one pass and show on one frame.
        #
        # A bend written for a background the game does not have is never asked: there are no
        # rows of it to work out. Nor is one for a background on no screen, declared only in a
        # routine no run calls (Stacking.scenery_reached, which the picture is made of).
        def work_out_bends
          bends = @row_bends.select { |name, _| @picture.scenery.any? { |bg| bg.name == name } }
          return if bends.empty?

          bends.each { |name, bend| @bend_rows[name] = [run_bend_for_row(bend, 0)] }
          bends.each do |name, bend|
            (1...@screen.height).each { |py| @bend_rows[name] << run_bend_for_row(bend, py) }
            @vars[bend.row] = @screen.height
          end
          # Worked out ahead of the first wait of all, no pass has put anything up to repaint.
          request_repaint if @uses_frames
        end

        # Where row +py+ of a bending background sits, as the gap between frames last worked it
        # out. Before the first gap there is nothing kept, and then it is the console's two
        # answers: a program that waits for the screen has its table at nought until that gap
        # (GBA::Raster#emit_boot_row_feeds), so every row sits flat; one that never waits has no
        # gap at all, and the console works each row out as it draws it, so this does too.
        def bend_offset_at(name, py)
          rows = @bend_rows[name]
          return rows[py] if rows
          return 0 if @waits_for_frames

          bend = @row_bends[name]
          bend ? run_bend_for_row(bend, py) : 0
        end

        def call_func(name)
          func = @funcs[name] || raise(ProgramError, "call to undefined func #{name.inspect}")
          func.children.each { |child| exec(child) }
        end

        # Advance one timer by a frame's worth of overflows, and run its on_tick handler
        # once for each whole overflow it crosses this frame.
        #
        # Counted in whole numbers, as FRAME_RATE-ths of an overflow: a frame adds +hz+ of them,
        # and the overflows are how many whole FRAME_RATEs that comes to. Adding hz / FRAME_RATE
        # as a fraction instead lands a hair under a whole overflow on exactly the frames one
        # falls due — a tenth added ten times is not quite one — so the count read one short
        # there, at most rates. Whole numbers are also all a console's processor can keep.
        def accrue_timer(name, timer)
          before = whole_overflows(timer)
          timer[:parts] += timer[:hz]
          handler = @timer_handlers[name] or return
          (whole_overflows(timer) - before).times do
            handler.children.each { |child| exec(child) }
          end
        end

        # Moves every running timer on, in the order each was first started. A tick handler can start a
        # timer: one started for the first time joins the end of the walk and moves on this frame, as a
        # timer the game's own code starts does, since this runs after that code. A Hash keeps a key's
        # place when it is set again, so a timer started again keeps its place. The computer builds'
        # runtime walks its timers the same way (rg_runtime.c, walk_timers).
        def accrue_every_timer
          place = 0
          while place < @timers.size
            name, timer = @timers.to_a[place]
            accrue_timer(name, timer) if timer[:running]
            place += 1
          end
        end

        # How many whole times +timer+ has overflowed since it was started.
        def whole_overflows(timer) = timer[:parts] / FRAME_RATE

        # Render a string with the built-in bitmap font: each set pixel of each
        # glyph becomes one painted cell, offset from the text's top-left origin.
        # Off-screen cells clip away in set_pixel, just as they do on hardware.
        def exec_draw_text(node)
          x = eval_value(node.x)
          y = eval_value(node.y)
          color = resolve_color(node.picked && eval_value(node.showing) != 0 ? node.picked : node.color)
          node.fonts.get(node.font).each_pixel(node.text) do |dx, dy|
            @screen.set_pixel(x + dx, y + dy, color)
          end
        end

        # Draw the run-time digit: work out which of 0..9 the value is and render
        # that one glyph. A value outside 0..9 draws nothing (a digit column always
        # holds a single digit, so this only guards against misuse).
        def exec_draw_digit(node)
          digit = eval_value(node.value)
          return unless (0..9).cover?(digit)

          color = resolve_color(node.color)
          node.fonts.get(node.font).each_pixel(digit.to_s) do |dx, dy|
            @screen.set_pixel(node.x + dx, node.y + dy, color)
          end
        end

        # Resolve a beep's tone + overrides into the concrete musical values that
        # played — the shared rule, so the interpreter and the ROM agree on what a
        # given beep means.
        def resolve_effect(node)
          Audio::Sound.resolve_effect(node.tone, duty: node.duty, decay: node.decay,
                                            volume: node.volume, defined: @defined_sounds)
        end

        # Resolve a noise hit's preset + overrides into the concrete musical values
        # that played — the shared rule, so the interpreter and the ROM agree on
        # what a given hit means.
        def resolve_noise(node)
          Audio::Sound.resolve_noise(node.preset, pitch: node.pitch, decay: node.decay,
                                             volume: node.volume, metallic: node.metallic)
        end

        # Multi-way dispatch: call the scene/func for the clause whose value equals
        # the variable. Values are distinct, so this runs at most one scene.
        #
        # The read is outside the loop and has to be. A scene's usual last act is to set
        # the variable to the next scene, and re-reading it per clause would then run that
        # one too, in the same pass. Every clause answers the state as it was when the
        # dispatch was reached.
        def exec_case(node)
          value = @vars[node.var]
          note = IR::Frames.note_name_at_dispatch(node, @loops_running)
          @vars[note] = value if note
          node.clauses.each do |clause_value, target|
            next unless value == clause_value

            # A scene that loads first, handed over to, has the pass it takes over on to itself
            # for its pictures; the scene up at power-on was handed over to by nobody (see
            # IR::SceneHandover::Arrival#loads_first?).
            handed_over = !@scene.nil?
            next if take_over(target) && handed_over && @handover.arrival(target).loads_first?

            call_func(target)
          end
        end

        # A scene takes the screen as it starts, by carrying out its plan (see
        # IR::SceneHandover): its screen first, since changing the kind of screen wipes what
        # was up; then the last scene's scenery down, whether or not this one has scenery of
        # its own (waiting for its first background to mark it left a file screen's backdrop up
        # over the game it handed to); then its own scenery up as declared, and what it paints
        # from lists copied in as the lists are now. Only on the frame the scene changes;
        # staying in it changes nothing. True when it took over.
        def take_over(scene)
          return false if scene == @scene

          @scene = scene
          arrival = @handover.arrival(scene)
          # Its scenery goes up as declared, so the cells the game changed of a background by
          # one of those names are forgotten now, before anything is painted: a background of
          # the same name in the scene leaving can hold tiles this scene's declaration has not.
          arrival.scenery.each { |bg| @bg_maps.delete(bg.name) }
          arrival.screen ? exec_screen(arrival.screen, backdrop: arrival.backdrop) : cross_to_scene_screen(arrival)
          if @bg_shown.any?(&:scene) || arrival.scenery.any?
            paint_owed_repaint
            take_down_scenery
          end
          # Its picture groups are left as the scene left them, since they hold what its sprites
          # can show and its sprites are left as they were too: a scene given the screen back
          # draws them again before it can change them, and a scene that loads first not until
          # the pass after. The console copies those groups in again before the sprites are
          # drawn (see GBA::PictureGroupCopying#emit_forget_sets_of).
          arrival.map_choices.each { |var| @vars[var] = 0 }
          (arrival.painted_tiles + arrival.painted_pictures).each { |run| copy_run_tiles(run) }
          arrival.scenery.each { |bg| put_up_background(bg) }
          true
        end

        # The routine at position +which+ of the list. A number below 0 or past the end names
        # none, and nothing is called.
        def exec_call_one_of(node)
          which = eval_value(node.which)
          call_func(node.targets[which]) if which.between?(0, node.targets.length - 1)
        end

        # Copy a defined bitmap onto the fake screen at (x, y).
        def exec_blit(node)
          blit_image(node.name, eval_value(node.x), eval_value(node.y))
        end

        # Draw a tiled background by stamping each cell's tile onto the fake screen.
        # The map holds an index into the tile list per cell (nil = leave it blank).
        # A tile pixel that's the backdrop color (0) is transparent — left unpainted so
        # a background layer already on screen shows through it. That's how the console
        # composites stacked layers: the backmost paints first, and each layer in front
        # only covers where it has solid pixels, letting the layers behind fill its gaps.
        def exec_background(node)
          # A scene's own scenery goes up as the scene takes over, and as declared (see
          # #take_over). Its statement is reached every frame the scene runs and changes
          # nothing, so an owed repaint can go on being owed (see #defers_repaint?).
          return if @handover.on_arrival?(node)

          paint_owed_repaint
          # ...and a scene's background on a painted screen is drawing like any other, put into
          # the one picture each time its statement runs.
          return stamp_background(node) if node.scene

          put_up_background(node)
        end

        # Stamp +node+ onto the picture, in its place in the stack.
        def put_up_background(node)
          # A held change still waiting to this background was made to cells this puts up again as
          # declared, and the console forgets it here too (GBA::HeldTiles#emit_forget_held_tiles).
          # A change waiting to any other background is kept: a box every screen shows changed
          # earlier in the pass that a scene takes over in still shows on the next frame.
          @held_tiles.reject! { |change, _, _| change.name == node.name }
          if @handover.on_arrival?(node)
            @bg_maps.delete(node.name)
            # ...and a background its scene puts up shows everywhere, whatever box it had before.
            @bg_box.delete(node.name)
          end
          # On a painted screen a layer can put this background behind one already stamped, and a
          # stamp only covers where it has solid pixels, so the ones it belongs behind are stamped
          # again over it.
          over = @bg_shown.select { |bg| behind?(node, bg) }
          @bg_shown << node
          @put_up_once << node
          put_up_early_bar unless painted_screen? || node.bar?
          put_up_where_game_left_it(node)
          # The scenery sprites are repainted over has changed, so the copy of it kept for
          # that is out of date — left, a sprite over a scene's own backdrop would carry the
          # scenery from before the backdrop went up around it.
          @scene_fb = nil
          # A background that has ever been turned or resized is painted through its
          # matrix instead (see #paint_background_window) — a plain stamp here would put
          # the picture back as originally drawn and throw the turn away. It still counts
          # as up: being on screen is what shows whose scene is showing, and a scene whose
          # only scenery turns had nothing else to show it.
          # On a screen of tiles the view is built again: which layer is in front is the order the
          # backgrounds are written in, whenever each was put up, and the sprites and the cells in
          # front stay over them. A painted screen is one picture, stamped onto, unless a stamp
          # could not show this one:
          # ...a status bar is painted from its own top rather than the screen's, and anything put
          # up while one shows would be stamped over the bar's rows.
          # ...and a fade placed in the stack reaches a background or not by where it is in the
          # stack, where a stamp paints it as drawn.
          return request_repaint if !painted_screen? || @bg_affine.key?(node.name) || node.bar? || node.above_row ||
                                    bar_showing || @bg_box.key?(node.name) || placed_fade_in_picture?

          stamp_background(node)
          in_stack_order(over).each { |bg| stamp_background(bg) }
        end

        # A status bar shown before its own line runs goes up beside the first background put up,
        # and stays up until the display is wiped, as each cartridge puts it up
        # (IR::SceneHandover#bar_shown_early). Its place is the one the game last gave it.
        def put_up_early_bar
          bar = @handover.bar_shown_early
          return unless bar && !@bg_shown.include?(bar)

          @bg_shown << bar
          @put_up_once << bar
          put_up_where_game_left_it(bar)
        end

        # A background goes up showing the scroll the game holds for it, and a bar the row it moved
        # it to (IR::SceneHandover#writes_on_put_up). A painted screen has no layer to write.
        def put_up_where_game_left_it(node)
          @bar_top.delete(node.name) if node.bar? # a console puts a bar up at its declared row...
          return if painted_screen?

          # ...and these move it from there: to where it was as the last wait ended, for one that
          # keeps that place, and to where the game has it now for any other. Before the first
          # wait no place is kept.
          return @handover.place_writes(node).each { |write| exec(write) } unless node.keeps_place_at_wait && @places_at_wait

          @places_at_wait.fetch(node.name, []).each { |write| exec(write) }
        end

        # Where each background the game moves, and each bar it moves, stands as a wait ends. A
        # console that writes them in the gap after the wait has that on its display for the whole
        # pass to come, so it is what a background going up in the pass shows
        # (IR::SceneHandover#writes_on_put_up).
        def note_places_at_wait
          @moving_backgrounds ||= @picture.scenery.filter_map do |background|
            writes = @handover.place_writes(background)
            [background.name, writes] if background.keeps_place_at_wait
          end.to_h
          @places_at_wait = @moving_backgrounds.transform_values do |writes|
            writes.map { |write| write_with_numbers_of_now(write) }
          end
        end

        # +write+, of a scroll or a bar's row, with its numbers as they are at this moment.
        def write_with_numbers_of_now(write)
          now = ->(number) { Build.int(eval_value(number)) }
          return Build.place_bar(write.name, top: now.call(write.top)) if write.kind == :place_bar

          Build.scroll_background(write.name, x: now.call(write.x), y: now.call(write.y))
        end

        # A scene's scenery replaces the scene before's, rather than being drawn over it (see
        # IR::SceneHandover). The picture goes back to the backdrop and the scenery every screen
        # shows, and the next scene's own goes up from there. On a screen of tiles the view is
        # built again from what is up. A painted screen has no layers to switch off, so the
        # scenery kept is stamped onto it again.
        #
        # A fade placed in the stack is the game's, not the scene's, and stays until the game lifts
        # it: the display's blend is left as it was when a scene takes over. The backdrop and the
        # stamps are as drawn, so while such a fade is in the picture a painted one is owed
        # again, built with the fade on what it reaches (#repaint_view).
        def take_down_scenery
          kept = @bg_shown.reject { |bg| @handover.on_arrival?(bg) }
          return if kept.length == @bg_shown.length

          @bg_shown = kept
          @scene_fb = nil
          @screen.clear(@backdrop)
          if painted_screen?
            in_stack_order(kept).each { |bg| stamp_background(bg) }
            request_repaint if placed_fade_in_picture?
          else
            request_repaint # built from what is still up, as a put-up builds it (#put_up_background)
          end
        end

        # Nothing is up any more. Set when the display is wiped under everything — the one
        # crossing between the two kinds of screen — so whatever comes back is put up again
        # rather than taken as still standing.
        def reset_scenery_state
          @bg_shown = []
          @scene_fb = nil
          # A rebuild owed for what the old screen changed is dropped with it. Built on a painted
          # screen it would draw the shared scenery over what the game paints there.
          @picture_owed = false
          @owed_weights = nil
          # ...and where each sprite was drawn on the old screen: what was under it went with that
          # screen, so nothing is put back over the new one.
          @obj_prev.clear
        end

        # The scenery on screen right now: what every screen shows, plus the active scene's
        # own. The three places that paint the picture all read this rather than the whole
        # program's, so none of them can draw a scene that is not running.
        def showing_scenery
          @handover.showing(@scene)
        end

        # Of the scenery #showing_scenery names, what is on the screen as the view is built. On a
        # screen of tiles a background is a layer the console switches on as its line runs, so one
        # that has not been put up is not there to see. A painted screen is one picture, built again
        # with all of it.
        def scenery_up
          return showing_scenery if painted_screen?

          showing_scenery.select { |bg| @bg_shown.include?(bg) }
        end

        # Put a different tile in one cell. The map a background was declared with is the
        # program and never changes; what changes is this run's own copy of it, made the
        # first time a cell of that background is written and read by everything that
        # paints from then on. A coordinate outside the map is left alone rather than
        # growing the map or writing over a neighbour.
        #
        # A held change (Nodes::SetTile#held) waits instead, with its cell worked out now, until
        # the frame boundary's show_held_tiles. With the queue full, everything waiting goes in
        # first, there and then.
        #
        # A tile picked as the program runs (Nodes::SetTile#picked_by) is worked out here, a held
        # one too, and a number that stands for no tile changes nothing.
        def exec_set_tile(node)
          tile = node.tile
          if node.picked?
            tile = tile_picked(node)
            return if tile.nil?
          end
          return unless tile_of_declaration_up?(node, tile)

          col = eval_value(node.col)
          row = eval_value(node.row)
          return change_cell(node, col, row, tile) unless node.held

          show_held_tiles if @held_tiles.length >= Nodes::ShowHeldTiles::MOST_CELLS
          @held_tiles << [node, col, row, tile]
        end

        # The tile the number +node+ is picked by stands for now, or nil for none.
        def tile_picked(node)
          at = eval_value(node.picked_by) - node.picks_from
          node.picks[at] if at >= 0
        end

        # A tile only another scene's declaration of the name has, from a line written for that
        # scene, changes nothing here.
        def tile_of_declaration_up?(node, tile) = tile.nil? || tile < background_up(node.name).tiles.length

        # A block of cells is what its children do, a cell at a time (Nodes::SetTileBlock). A block
        # put back takes each cell from the map of the declaration up, as declared, or as read from
        # the file the program was handed (StartFile.filled); a cell off the map is left alone.
        def exec_set_tile_block(node)
          return node.children.each { |child| exec(child) } unless node.restore

          declared = background_up(node.name).map
          col, row, across, down = [node.col, node.row, node.across, node.down].map { |value| eval_value(value) }
          map = mutable_map(node.name)
          changed = false
          ([row, 0].max...[row + down, map.length].min).each do |r|
            ([col, 0].max...[col + across, map[r].length].min).each do |c|
              next if map[r][c] == declared[r][c]

              map[r][c] = declared[r][c]
              changed = true
            end
          end
          request_repaint if changed
        end

        # Every held change, in the order the game made them.
        def exec_show_held_tiles(_node) = show_held_tiles

        def show_held_tiles
          waiting = @held_tiles
          @held_tiles = []
          waiting.each { |node, col, row, tile| change_cell(node, col, row, tile) if tile_of_declaration_up?(node, tile) }
        end

        def change_cell(node, col, row, tile)
          map = mutable_map(node.name)
          return unless row >= 0 && row < map.length && col >= 0 && col < map[row].length
          return if map[row][col] == tile

          map[row][col] = tile
          # The picture this backend shows is painted, not composed by a display reading
          # the map as it goes — so a changed cell has to be painted again for anything
          # to see it. Repainting the lot is the same over-approximation a scroll makes,
          # and this is an oracle: being obviously right matters more than being quick.
          request_repaint
        end

        # Hand a background a whole different map. Its cells become that map exactly as it
        # was declared — so a cell this run had changed with set_tile is back to how it was
        # drawn, which is what the console does too (the whole map is copied in over
        # whatever was there). A number naming no map leaves the cells alone, the same
        # policy set_tile takes for a cell off the edge.
        def exec_show_map(node)
          maps = background_up(node.name).maps
          which = eval_value(node.which)
          return unless maps && which >= 0 && which < maps.length

          @bg_maps[node.name] = maps[which].map(&:dup)
          request_repaint
        end

        # A run of tiles takes what its list holds now (see Nodes::TileRun): tile k is the 32
        # bytes from k × 32, each byte two pixels with the left one in the low four bits, each
        # four bits a place in the run's colours, and place 0 see-through. A slot the game
        # never filled reads as 0, which is what the console's memory under it would be
        # copied as for a list it filled from the start.
        def exec_copy_tiles(node)
          copy_run_tiles(@tile_runs.fetch(node.name))
          request_repaint
        end

        # Every run whose bit is set, in the order they were declared (see Nodes::CopyOwedTiles).
        def exec_copy_owed_tiles(node)
          per = Nodes::CopyOwedTiles::RUNS_PER_MASK
          node.runs.each_with_index do |name, i|
            copy_run_tiles(@tile_runs.fetch(name)) if @vars[node.masks.fetch(i / per)].to_i[i % per] == 1
          end
          request_repaint
        end

        def copy_run_tiles(run)
          bytes = @lists.fetch(run.list).to_a
          return copy_run_picture(run, bytes) if run.picture

          run.tiles.each_with_index do |tile, k|
            @bitmaps[tile] = run_tile_from_places(run, big_tile_places(run, bytes, k))
          end
          forget_colors_worked_out_from(run.tiles)
        end

        # Every pixel's place in tile +k+ of +run+, however many 8×8 squares the list keeps it in.
        def big_tile_places(run, bytes, k)
          side = run.tile_side
          places = Array.new(side * side, 0)
          run.squares_per_tile.times do |square|
            left = (square % (side / 8)) * 8
            top = (square / (side / 8)) * 8
            run_tile_places(run, bytes, (k * run.squares_per_tile) + square).each_with_index do |place, i|
              places[((top + (i / 8)) * side) + left + (i % 8)] = place
            end
          end
          places
        end

        # A tile's colours, and a swap of colours, are worked out once from a picture's pixels
        # and places and kept, so a picture painted again has them worked out again from what it
        # holds now — or it shows the colours its old pixels would have taken.
        def forget_colors_worked_out_from(names)
          @tile_colors.delete_if { |(name, _, _), _| names.include?(name) }
          @recolor_maps.delete_if { |(name, _), _| names.include?(name) }
        end

        # The 64 places of tile +k+ of a run's bytes, row by row.
        def run_tile_places(run, bytes, k)
          planes = run.console_format && @console.tile_planes
          return planar_tile_places(bytes, k, planes) if planes

          (0...RUN_TILE_BYTES).flat_map do |at|
            byte = (bytes[(k * RUN_TILE_BYTES) + at] || 0) & 0xFF
            [byte & 0x0F, byte >> 4]
          end
        end

        # The 64 places of tile +k+ of a list in the console's own form (`console_format: true`,
        # Console::Description#tile_planes): each pixel one bit of each plane, the leftmost in bit 7.
        def planar_tile_places(bytes, k, planes)
          first = k * planes * 8
          Array.new(64) do |pixel|
            (0...planes).sum do |plane|
              byte = bytes[first + ((plane / 2) * 16) + ((pixel / 8) * 2) + (plane % 2)] || 0
              (byte & 0xFF)[7 - (pixel % 8)] << plane
            end
          end
        end

        # A sprite's picture from its list: its tiles in the order a sprite's are kept, left to
        # right and then top to bottom, laid back out into one picture.
        def copy_run_picture(run, bytes)
          across = run.width / 8
          places = Array.new(run.width * run.height, 0)
          (across * (run.height / 8)).times do |k|
            left = (k % across) * 8
            top = (k / across) * 8
            run_tile_places(run, bytes, k).each_with_index do |place, i|
              places[((top + (i / 8)) * run.width) + left + (i % 8)] = place
            end
          end
          store_run_picture(run, places)
        end

        # The picture as everything that draws one reads it: its shape, and its pixels.
        def store_run_picture(run, places)
          picture = run_picture_from_places(run, places, width: run.width, height: run.height)
          @bitmaps[run.picture] = picture
          @data[run.picture] = picture.pixels
          forget_colors_worked_out_from([run.picture])
        end

        # A load of sprite tiles (see Nodes::LoadSpriteTiles): tiles +to+ onwards of the set take
        # tiles +at+ onwards of the table, unless either run reaches past its end; then every pose
        # of the set is drawn again from its tiles. It is in the picture of the pass that asked for it,
        # as a painted picture's `changed now: true` is, since a console that copies it between
        # frames copies it before the frame after the pass is drawn.
        def exec_load_sprite_tiles(node)
          at = eval_value(node.at)
          to = eval_value(node.to)
          set, tiles = @sprite_tile_sets.fetch(node.name)
          values = @tables.fetch(node.table).values
          return if at.negative? || to.negative? || to + node.count > set.count
          return if (at + node.count) * RUN_TILE_BYTES > values.length

          refuse_too_many_sprite_tile_loads!
          node.count.times do |k|
            bytes = values[(at + k) * RUN_TILE_BYTES, RUN_TILE_BYTES]
            tiles[to + k] = bytes.flat_map { |byte| [byte & 0x0F, (byte >> 4) & 0x0F] }
          end
          @tile_poses.each_value { |pose| store_tile_pose_picture(pose) if pose.tiles == node.name }
          request_repaint
        end

        # A pass makes at most Nodes::LoadSpriteTiles::MOST_IN_A_PASS loads, since a console copies
        # them in the gap after it; one more stops the game, on every build.
        def refuse_too_many_sprite_tile_loads!
          most = Nodes::LoadSpriteTiles::MOST_IN_A_PASS
          @sprite_tile_loads += 1
          raise ProgramError, Faults.too_many_sprite_tile_loads(most) if @sprite_tile_loads > most
        end

        # A pose drawn from a set as everything that draws a picture reads it: each piece's tile
        # where the piece puts it, see-through where no piece is.
        def store_tile_pose_picture(pose)
          set, tiles = @sprite_tile_sets.fetch(pose.tiles)
          places = Array.new(pose.width * pose.height, 0)
          pose.pieces.each do |dx, dy, tile|
            tiles.fetch(tile).each_with_index do |place, i|
              places[((dy + (i / 8)) * pose.width) + dx + (i % 8)] = place
            end
          end
          pixels = places.map { |place| place.zero? ? Graphics::Image::TRANSPARENT : set.colors.fetch(place, 0) }
          picture = Assets::Image.new(width: pose.width, height: pose.height, transparent: Graphics::Image::TRANSPARENT,
                                      pixels: pixels.pack("v*"), colors: set.colors, places: places.pack("C*"),
                                      colors_name: set.colors_name)
          @bitmaps[pose.name] = picture
          @data[pose.name] = picture.pixels
          forget_colors_worked_out_from([pose.name])
        end

        RUN_TILE_BYTES = 32

        def blank_run_tile(run) = run_tile_from_places(run, Array.new(64, 0))

        def run_tile_from_places(run, places) = run_picture_from_places(run, places, width: run.tile_side, height: run.tile_side)

        # A painted picture keeps the run's colour list as its own, because a background told
        # `draw_with` finds the colours to swap in by the list each tile was drawn from (see
        # #tile_colors). Without it the swap finds nothing and the tiles keep their colours.
        def run_picture_from_places(run, places, width:, height:)
          solid = run.first_color_solid == true
          pixels = places.map { |place| place.zero? && !solid ? Graphics::Image::TRANSPARENT : run.colors.fetch(place, 0) }
          Assets::Image.new(width: width, height: height, transparent: Graphics::Image::TRANSPARENT,
                            pixels: pixels.pack("v*"), colors: run.colors, places: places.pack("C*"),
                            colors_name: run.colors_name, first_color_solid: solid)
        end

        def mutable_map(name)
          @bg_maps[name] ||= background_up(name).map.map(&:dup)
        end

        # The declaration of the background +name+ a line that changes it by name means: the one
        # on the screen up now, for a name declared in several scenes, each with maps of its own.
        def background_up(name) = showing_scenery.find { |bg| bg.name == name } || @bg_by_name.fetch(name)

        # What a background's cells hold now: this run's own copy where any of them have
        # been changed, and the declared map where they have not.
        def map_of(node) = @bg_maps[node.name] || node.map

        # Paint one background's whole map onto the screen, cell by cell.
        def stamp_background(node)
          # A status bar is painted from its own top, with nothing under it, as the whole view is
          # built (#repaint_view), never stamped from the screen's corner. A background held above a
          # row is the same, since a stamp would reach past its row, and so is one held to a box, and
          # one under the rows of a background shown alone (#row_held_alone_by_another).
          return request_repaint if node.bar? || node.above_row || @bg_box.key?(node.name) || row_held_alone_by_another(node)

          tiles = node.tiles
          tile_w = node.tile_w
          tile_h = node.tile_h
          swapped = background_swap(node)
          set_see_through_for(node.name)
          map = map_of(node)
          across, down = grid_repeats(node, map)
          step_x = across_px(node, map) if across > 1 # where the grid comes round again, when it does
          step_y = down_px(node, map) if down > 1
          down.times do |round_down|
            across.times do |round_across|
              map.each_with_index do |row, r|
                row.each_with_index do |index, c|
                  next if index.nil?

                  stamp_tile(tiles, index, (round_across * step_x.to_i) + (c * tile_w),
                             (round_down * step_y.to_i) + (r * tile_h), tile_w, tile_h, swapped)
                end
              end
            end
          end
          @screen.set_paint_see_through(nil)
        end

        # How many times the grid is seen across the screen and down it, as [across, down]. A background
        # is a torus (see #paint_background_window): its grid of 32 or 64 cells comes round, so on a
        # screen wider or taller than the grid — a Genesis's 320 across is wider than 32 cells of 8
        # pixels — the map is seen again past the grid's edge, whether it is stamped as it is put up or
        # painted as it is scrolled. A background that is brought into view a strip at a time does not
        # come round, and is seen once, and so is a map too big for any grid (it is shown a strip at a time
        # whatever the node sets), and so are tiles that are not the console's own 8 by 8 (the interpreter's
        # alone); so is every one on a screen no wider than its grid, which is every
        # screen of the Advance, the Color and the Super Nintendo.
        def grid_repeats(node, map)
          return [1, 1] if node.streams? || !IR::TileMap.fits?(map) || node.tile_w != 8 || node.tile_h != 8

          [(@screen.width.to_f / across_px(node, map)).ceil, (@screen.height.to_f / down_px(node, map)).ceil]
        end

        def across_px(node, map) = IR::TileMap.grid(map).first * node.tile_w
        def down_px(node, map) = IR::TileMap.grid(map).last * node.tile_h

        # +nodes+ in the order the declared stack asks for (see IR::Stacking).
        def in_stack_order(nodes)
          IR::Stacking.order_by_stack(nodes, @layer_stack, &:layer)
        end

        # Does +a+ sit further back in the stack than +b+? Only when both named a layer:
        # something that named none keeps the place it had, and has no answer here.
        def behind?(a, b)
          depth_a = @layer_stack.index(a.layer)
          depth_b = @layer_stack.index(b.layer)
          depth_a && depth_b && depth_a < depth_b
        end

        # Paint one tile at (x0, y0), skipping its see-through pixels so whatever's already
        # there shows through — the per-pixel form of a tile blit that layering needs.
        def stamp_tile(tiles, index, x0, y0, tile_w, tile_h, swapped = nil)
          tile_h.times do |ty|
            tile_w.times do |tx|
              color = background_pixel(tiles, index, tx, ty, swapped)
              @screen.set_pixel(x0 + tx, y0 + ty, color) unless color.nil?
            end
          end
        end

        # Scroll a background: record where its window now sits (its run-time offset)
        # and recomposite the frame. On the console this is one register write and the
        # tile hardware redraws the layer from that offset — sprites still float on top
        # for free; here we reproduce that by repainting the scrolled scene and drawing
        # the sprites back over it (see #request_repaint).
        def exec_scroll_background(node)
          @bg_by_name.fetch(node.name) { raise ProgramError, "scroll of undeclared background #{node.name.inspect}" }
          @bg_scroll[node.name] = [eval_value(node.x), eval_value(node.y)]
          request_repaint
        end

        # Put a status bar's top at a row: kept between 0 and the bottom of the screen, where it is
        # out of view, since a bar always reaches the bottom and a row past it shows no more of it.
        def exec_place_bar(node)
          bar = @bg_by_name.fetch(node.name) { raise ProgramError, "place of undeclared status bar #{node.name.inspect}" }
          return unless bar.bar? # a background that is not a status bar has no top to place

          @bar_top[node.name] = eval_value(node.top).clamp(0, @screen.height)
          @bar_covers[node.name] = eval_value(node.covers) != 0 if node.covers
          request_repaint
        end

        # Where the status bar +bar+'s top is on the display now: where the game last placed it,
        # or the row it was declared with.
        def bar_top_shown(bar) = @bar_top.fetch(bar.name) { bar.bar_top.clamp(0, @screen.height) }

        # The status bar on screen now, or nil. The build lets one show at a time.
        #
        # A painted screen beside tiled ones has none. On the Advance the bar is a layer of tiles,
        # and the painted modes show one layer only, the picture, in memory that also takes the
        # bar's tiles and map (GBATEK, "LCD I/O Display Control", modes 3 to 5). A copy of the bar
        # could be painted into the picture, as a background is. That none is painted is
        # VBlank's choice, and every build follows it. So a bar whose line ran, or did not, never
        # keeps a background off a painted screen.
        def bar_showing = (scenery_up.find(&:bar?) unless painted_beside_tiles?)

        # How many rows from the top the backgrounds under a status bar are seen in: down to the
        # bar's top, or the whole screen while no bar shows.
        def scenery_rows
          bar = bar_showing
          bar ? bar_top_shown(bar) : @screen.height
        end

        # A status bar, painted from its top row to the bottom of the screen. Its map starts at its
        # top-left corner and never scrolls; its see-through pixels, and the rows past the end of
        # its map, leave the backdrop, since the backgrounds under it are not painted there (see
        # #scenery_rows).
        #
        # +tall+ is how many rows a block is, for a bar being put into blocks. The blocks are the one
        # grid from the screen's top, so a block can start above the bar and end inside it. Its rows
        # from the bar down show the bar's layer, where its display has the bar switched on, but read
        # at the block's first row with the bar's scroll, which is the row above the bar's map that
        # many rows (bsnes, sfc/ppu/background.cpp, PPU::Background::fetchNameTable: the line less
        # the mosaic's count, plus the scroll register as it is on the current line). The layer's
        # grid comes round there, as a scrolled background's does (IR::TileMap), so it is the
        # grid's last rows, where the bar's map has no cells and the backdrop stays.
        def paint_status_bar_rows(bar, tall = 1)
          map = map_of(bar)
          swapped = background_swap(bar)
          top = bar_top_shown(bar)
          grid_h = IR::TileMap.grid(map)[1].to_i * bar.tile_h
          (top...@screen.height).each do |py|
            my = py - (py % tall) - top
            next if (my.negative? && grid_h.zero?) || !@screen.paints_row?(py)

            my %= grid_h if my.negative?
            next unless (row = map[my / bar.tile_h])

            ty = my % bar.tile_h
            row.each_with_index do |index, col|
              px = col * bar.tile_w
              next if index.nil? || px >= @screen.width

              span = [bar.tile_w, @screen.width - px].min
              @screen.paint_row(px, py, tile_colors(bar.tiles[index], swapped), from: ty * bar.tile_w, count: span)
            end
          end
        end

        # How a background is being turned right now: the angle in degrees, the size in
        # SCALE_ONE-ths, and the point on screen it turns around — which stays still while
        # the rest of the picture swings or grows about it, and is the middle of the screen
        # unless the program named one (see Background#turns_around).
        Turn = Data.define(:angle, :size, :pivot_x, :pivot_y)

        # Turn/resize a background: record this frame's angle and size and recomposite —
        # the affine sibling of #exec_scroll_background. +angle+ wraps to 0..359 the same
        # way a hardware sprite's does, so a program that never wraps it itself (a fixed
        # rotate of, say, 370) still reads the picture the console would show.
        def exec_affine_background(node)
          @bg_by_name.fetch(node.name) { raise ProgramError, "affine transform of undeclared background #{node.name.inspect}" }
          @bg_affine[node.name] = Turn.new(angle: eval_value(node.angle) % 360, size: eval_value(node.scale),
                                           pivot_x: node.around_x, pivot_y: node.around_y)
          # A map whose named point sits at the pivot is moved that far from the screen's corner,
          # which is a scroll. A background the game scrolls too is told that scroll straight after
          # (Builder#turn_writes), and it takes this one's place.
          @bg_scroll[node.name] = node.map_shift unless node.map_shift == [0, 0]
          request_repaint
        end

        # Where +bg+'s window sits on the display now: where the game scrolled it.
        def scroll_shown(bg) = @bg_scroll[bg.name] || [0, 0]

        # Repaint one background's visible window at its current scroll offset. The map
        # is a torus, so an offset past an edge wraps around — the same thing tile
        # hardware does, done here by sampling the map (with wrapping). A background
        # that has never scrolled sits at offset (0, 0).
        #
        # This walks the screen one tile at a time, not one pixel at a time: pixels
        # side by side in a screen row come from the same tile until the next cell
        # begins, so the map lookup is done once per cell and the pixels in between are
        # painted as a run. A scrolling scene is repainted in full every frame, so this
        # inner loop is where a whole run's time goes.
        #
        # +tall+ is how many rows a block of the picture is, for a background being put
        # into blocks: every row then shows the picture row at the top of its block, and
        # is still placed by its own bend (see #paint_scenery_in_blocks). One row, which
        # is the picture as drawn, unless set.
        def rows_shown_of(bg) = bg.above_row ? [scenery_rows, bg.above_row].min : scenery_rows

        def paint_background_window(bg, tall = 1)
          turn = @bg_affine[bg.name]
          return paint_affine_background_window(bg, turn, tall) if turn
          return paint_streamed_background_window(bg, tall) if bg.streams?

          tiles = bg.tiles
          map = map_of(bg)
          tile_w = bg.tile_w
          tile_h = bg.tile_h
          swapped = background_swap(bg)
          # Wrap over the console's whole cell grid, not over the rows the author wrote
          # (see the note by IR::TileMap). Sampling a cell past those rows finds no tile
          # there, and an absent tile reads as the backdrop.
          cols, rows_of_cells = IR::TileMap.grid(map)
          map_w = cols * tile_w
          map_h = rows_of_cells * tile_h
          base_x, off_y = scroll_shown(bg)
          off_y %= map_h
          width = @screen.width

          rows_shown_of(bg).times do |py|
            next unless @screen.paints_row?(py)

            # A bending background sits somewhere different on every row: this row's own
            # sideways offset, on top of wherever the background is scrolled to.
            off_x = (base_x + bend_offset_at(bg.name, py)) % map_w # Ruby % wraps negatives into 0..map_w-1
            my = (off_y + py - (py % tall)) % map_h
            next unless (row = map[my / tile_h]) # no cell row here — the backdrop stays, and layers behind show

            ty = my % tile_h # which of the tile's own rows this screen row lands on
            px = 0
            while px < width
              mx = (off_x + px) % map_w
              tx = mx % tile_w
              span = [tile_w - tx, width - px].min # up to the next cell, or the screen edge
              index = row[mx / tile_w]
              # A tile's see-through pixels are nil in its decoded art, so they're left
              # alone and whatever is behind this layer keeps showing there.
              if tile_painted_now?(index)
                @screen.paint_row(px, py, tile_colors(tiles[index], swapped), from: (ty * tile_w) + tx,
                                                                              count: span)
              end
              px += span
            end
          end
        end

        # The window of a background whose map is brought into view a strip at a time
        # (see IR::TileMap.streams?): the same walk as #paint_background_window, except
        # that nothing comes round again. A place outside the map has no cell, so the
        # backdrop and the layers behind show there — on the left and above as much as on
        # the right and below, which is why this tests both ends rather than leaning on
        # an index that Ruby would count from the far end of a row when it is negative.
        def paint_streamed_background_window(bg, tall = 1)
          tiles = bg.tiles
          map = map_of(bg)
          tile_w = bg.tile_w
          tile_h = bg.tile_h
          swapped = background_swap(bg)
          map_w = (map.map(&:length).max || 0) * tile_w
          map_h = map.length * tile_h
          base_x, off_y = scroll_shown(bg)
          width = @screen.width

          rows_shown_of(bg).times do |py|
            my = off_y + py - (py % tall)
            next if my.negative? || my >= map_h || !@screen.paints_row?(py)

            row = map[my / tile_h]
            ty = my % tile_h
            off_x = base_x + bend_offset_at(bg.name, py)
            px = 0
            while px < width
              mx = off_x + px
              tx = mx % tile_w # Ruby % keeps this 0...tile_w for a negative place too
              span = [tile_w - tx, width - px].min
              index = mx.negative? || mx >= map_w ? nil : row[mx / tile_w]
              if tile_painted_now?(index)
                @screen.paint_row(px, py, tile_colors(tiles[index], swapped), from: (ty * tile_w) + tx,
                                                                              count: span)
              end
              px += span
            end
          end
        end

        # Repaint an affine background's window under +turn+ (see Turn: an angle, a size and
        # the point it all happens around) — the affine sibling of #paint_background_window,
        # which can only slide the window straight.
        #
        # A plain scroll walks the screen a tile at a time because every pixel in a run
        # comes from the same tile; a turn breaks that — two screen pixels side by side
        # can land on opposite sides of the map — so this asks the question PIXEL by
        # pixel instead, working backwards through the same matrix a turned sprite reads
        # (see IR::Affine): for a screen pixel this far from the center, which map pixel
        # shows there. Dividing by ONE_TH (256, a power of two) with Ruby's `/` rounds
        # down for a negative numerator exactly the way the console's shift-right would,
        # so the two backends land on the same map pixel without either one specially
        # asking for it.
        def paint_affine_background_window(bg, turn, tall = 1)
          tiles = bg.tiles
          map = map_of(bg)
          tile_w = bg.tile_w
          tile_h = bg.tile_h
          cols, rows_of_cells = IR::TileMap.grid(map)
          map_w = cols * tile_w
          map_h = rows_of_cells * tile_h
          # A turned layer is placed by its turn, which putting it up leaves as it is.
          base_x, base_y = @bg_scroll[bg.name] || [0, 0]
          swapped = background_swap(bg)
          pivot_x = turn.pivot_x
          pivot_y = turn.pivot_y
          pa, pb, pc, pd = Affine.matrix(turn.angle, turn.size)

          rows_shown_of(bg).times do |py|
            next unless @screen.paints_row?(py)

            dy = py - (py % tall) - pivot_y
            @screen.width.times do |px|
              dx = px - pivot_x
              tex_dx = ((pa * dx) + (pb * dy)) / Affine::ONE_TH
              tex_dy = ((pc * dx) + (pd * dy)) / Affine::ONE_TH
              mx = (base_x + pivot_x + tex_dx) % map_w
              my = (base_y + pivot_y + tex_dy) % map_h
              next unless (row = map[my / tile_h])

              color = background_pixel(tiles, row[mx / tile_w], mx % tile_w, my % tile_h, swapped)
              @screen.set_pixel(px, py, color) unless color.nil?
            end
          end
        end

        # How far across screen row +py+ sits, for a background given a per-row bend: the row
        # number goes into the bend's row variable, then its body runs and its offset is worked
        # out from there — the same expression the console works out for the row, asked the
        # same number of times (see #work_out_bends).
        def run_bend_for_row(bend, py)
          @vars[bend.row] = py
          bend.children.each { |child| exec(child) }
          eval_value(bend.offset)
        end

        # A tile's pixels as colors, ready to paint, row after row in one flat list —
        # so the pixel at (tx, ty) is at (ty * width) + tx. A see-through pixel is nil,
        # which is how paint_row knows to leave that cell as it is.
        #
        # Tiles are fixed at build time and a scrolling background repaints the same
        # handful of them for every row of every frame, so each one is decoded once and
        # kept. That turns the packed bytes into colors a few dozen times instead of a
        # few million. Tiles the game paints are the exception, and a copy of their list
        # throws their kept colors away (see #copy_run_tiles).
        # +swapped+ is another list of colours the tile is being drawn with this frame (see
        # #background_swap), and nil for the colours it was drawn in. A swap goes by place,
        # so a see-through pixel stays see-through however the list is written: place 0
        # means see-through in every list there is.
        #
        # +swaps+ is the list each of the layer's own lists is drawn with this frame, by own list
        # (see #background_swap); the tile takes the one for the list it was drawn from.
        def tile_colors(name, swaps = nil)
          swapped = swaps && swaps[@bitmaps.fetch(name).list_drawn_from]
          @tile_colors[[name, swapped, @first_color_phase]] ||= begin
            bmp = @bitmaps.fetch(name)
            recolor = swapped && tile_recolor(name, bmp, swapped)
            Array.new(bmp.width * bmp.height) do |i|
              # Read off the pixel as drawn, never after a swap of colours: a swap moves what
              # a place shows and leaves the place, and so what shows through, alone.
              next if bmp.tile_see_through_at?(i) || in_other_first_color_phase?(bmp, i)

              color = bmp.color_at(i)
              recolor.nil? ? color : recolor.color_for(i, color)
            end
          end
        end

        # A tile that keeps its first colour (Assets::Image#first_color_solid) is painted in two goes
        # while the view is rebuilt: the pixels at place 0 first, under every sprite, and the others
        # in the background's own place in the stack. On a Game Boy Color a sprite behind the
        # background shows through exactly the pixels whose colour number is 0 (Pan Docs, "OAM
        # Attributes" and "BG Map Attributes": BG colour 0 is always behind OBJ), and a sprite in front
        # covers them all, so place 0 is a floor under every sprite. +phase+ is :first_color_only or
        # :without_first_color while the block runs, and nil, every pixel, outside it.
        def with_first_color_phase(phase)
          @first_color_phase = phase
          yield
        ensure
          @first_color_phase = nil
        end

        # Is pixel +i+ of +bmp+ painted in the other phase of #with_first_color_phase than the one now?
        def in_other_first_color_phase?(bmp, i)
          return false unless bmp.first_color_solid && @first_color_phase

          at_place_zero = bmp.place_at(i).zero?
          @first_color_phase == :first_color_only ? !at_place_zero : at_place_zero
        end

        # The same map from a picture's own colours to another list's that an object uses
        # (see #object_recolor), kept in the same place: a tile is a picture, and the two
        # ways of reading one — by the place each pixel was drawn at, or by its colour where
        # the art recorded no places — are the picture's business rather than the layer's.
        def tile_recolor(name, bmp, swapped)
          @recolor_maps[[name, swapped]] ||= Assets::Recolor.of(bmp, swapped)
        end

        # The colours a background's tiles are drawn from this frame: the step the game last
        # named, as each of the layer's own lists to the list it is drawn with instead — or nil
        # for the ones they were drawn in, which is also what a number naming no step means, so
        # a counter that has run off the end looks right.
        def background_swap(bg)
          return followed_background_swap(bg) if bg.follows_several?

          lists = bg.recolors
          return nil if lists.empty?

          which = @bg_colors[bg.name] || Build::NO_RECOLOR
          return nil unless which >= 0 && which < lists.length

          # Kept by declaration, not by name: two scenes can each declare a background by one
          # name with lists of their own, and the number the game tells the name picks out of
          # whichever is painted.
          @bg_swaps[[bg.name, bg.scene, which]] ||= bg.list_swaps(which)
        end

        # A background that follows several lists the game changes (Background#follows_each): each
        # of its own lists to what the list it follows holds now, each list by its own number.
        # Kept by those numbers, so a screen walking its lists makes each picture's swap once.
        def followed_background_swap(bg)
          numbers = bg.lists_followed.map { |list| @held_colors.fetch(list, Build::NO_RECOLOR) }
          @bg_swaps[[bg.name, bg.scene, numbers]] ||=
            bg.followed_list_swaps(bg.lists_followed.to_h { |list| [list, colors_held_by(list)] })
        end

        # Draw this background's tiles from the list of colours numbered +which+ from now on
        # — the whole layer at once. Nothing about the map or the pictures changes; the next
        # repaint reads them through the swap.
        def exec_background_colors(node)
          @bg_by_name.fetch(node.name) do
            raise ProgramError, "colors of undeclared background #{node.name.inspect}"
          end
          @bg_colors[node.name] = eval_value(node.which)
          request_repaint
        end

        # Rebuild the whole visible screen the way tile-and-sprite hardware does: paint
        # the backdrop, then the background layers from back to front (each scrolled to
        # its own offset, so nearer layers can slide faster than far ones — parallax),
        # then the sprites over the top in draw order. A fresh repaint means last frame's
        # sprites vanish with it — no save-under needed. Both scroll_background and
        # present_objects call this, so whichever runs last in a frame leaves the
        # settled, correct image regardless of their order.
        # A repaint is owed rather than done, where it can be. Repainting the whole view is most
        # of what a frame costs here, it is asked for several times a frame (every scroll, and
        # again as the frame is presented), and a test that only reads variables never looks at
        # any of it. So asking marks it owed, and it is painted when something needs it: the
        # picture is read (#screen), something is drawn onto it or changes what it is built from
        # (#exec), or the pages of a tear-free screen trade places (#advance_frame).
        #
        # The picture that comes out is the one painting at once would have made, because
        # nothing it is built from can change while it is owed: a statement that does settles
        # it first, and a statement that repaints anyway simply takes its place. The one input
        # a statement cannot be seen changing is a variable. A see-through amount the game works
        # out reads them, so the amounts are read when the repaint is owed and the later paint
        # uses those — the numbers painting then would have used. A bending background's rows
        # are worked out once a pass and kept (#work_out_bends), so painting one reads no
        # variable at all.
        #
        # A painted screen is never built again, in a game that also has screens drawn from
        # tiles. Its picture is whatever the program painted there, a title painted once
        # among them, and building the view from scenery would wipe that — the display such a
        # screen is shown on reads the painted picture and nothing else. What asks while one
        # is up is the machinery of the game's other screens, which runs every frame whichever
        # is showing. The scenery of the screen that follows is put up as that screen arrives.
        def request_repaint
          return if painted_beside_tiles?

          @picture_owed = true
          @owed_weights = capture_see_through_weights
        end

        def paint_owed_repaint
          return unless @picture_owed

          @picture_owed = false
          repaint_view
          @owed_weights = nil
        end

        # The amounts of each see-through layer the game works out and that has something in it
        # on screen, as they stand now. A layer whose amounts are numbers written in the program
        # never changes, and one with nothing on screen is never painted, so neither is worked
        # out here — working one out can fail (a divide by a number that is still 0), and only
        # the amounts painting would read may do that.
        def capture_see_through_weights
          return nil unless @see_through

          @see_through.each_value.with_object({}) do |layer, weights|
            weights[layer.name] = live_see_through_weights(layer) unless fixed_see_through?(layer) || !layer_has_anything?(layer)
          end
        end

        # Whether anything that could be on screen now is in see-through +layer+: a background
        # showing now, or a sprite anywhere, since whether a sprite is shown is a variable too.
        def layer_has_anything?(layer)
          showing_scenery.any? { |bg| bg.layer == layer.name } ||
            @objects.each_value.any? { |object| object.layer == layer.name || object.layers&.include?(layer.name) }
        end

        # Statements that cannot change the picture or anything it is built from, so a repaint
        # owed across them is still the right one: values, variables, lists, sound, a
        # declaration reached while running (gathered before the run, so it does nothing), and
        # the control flow whose own children are asked one at a time.
        LEAVE_THE_PICTURE_OWED = %i[var list sound value data].freeze
        STEERING = %i[if else case repeat loop call call_one_of every after on_timer timer_start timer_stop
                      func wait_vblank object].freeze
        # ...and the ones that change what the picture is built from and then always repaint, so
        # an owed repaint is replaced rather than painted — plus `background`, which settles one
        # itself when it has anything to put up (see #exec_background).
        REPAINTING = %i[scroll_background place_bar box_background show_map set_tile set_tile_block show_held_tiles copy_tiles copy_owed_tiles
                        background_colors see_through present_objects background affine_background].freeze
        # ...and the ones that are mostly laid over the picture as the screen is read, and that
        # owe the picture again themselves on the occasions they change what is painted (see
        # #exec_fade).
        READ_OVER_THE_PICTURE = %i[fade tint pixelate].freeze

        def defers_repaint?(node) = self.class.defers_repaint?(node)

        # The same rule asked of the class, for a backend that has to keep it too: the native
        # one paints an owed rebuild before exactly the statements this one does.
        def self.defers_repaint?(node)
          STEERING.include?(node.kind) || REPAINTING.include?(node.kind) ||
            READ_OVER_THE_PICTURE.include?(node.kind) || LEAVE_THE_PICTURE_OWED.include?(node.category)
        end

        def repaint_view
          kept = @fade_placed ? names_above_placed_fade : nil
          set_blend_for(nil, kept)      # the backdrop is behind everything, so it blends
          @screen.clear(@backdrop)        # the backdrop the layers' transparent pixels reveal
          # A status bar first: no background is painted under it (#scenery_rows), so it is in
          # front of all of them, and every sprite is painted over it.
          bar = bar_showing
          if bar
            set_blend_for(bar.name, kept)
            paint_status_bar(bar)
          end
          levels = @picture.depths
          under = scenery_up.reject(&:bar?).sort_by.with_index { |bg, i| [levels.of_scenery(bg), i] }
          paint_first_color_under_sprites(under.first, kept)
          (0...levels.count).each do |level|
            # Scenery first, then the objects that share this level — an object is drawn
            # over the scenery it sits with, which is what lets a picture put scenery in
            # front of one object and behind another.
            under.each_with_index do |bg, at|
              next if levels.of_scenery(bg) != level

              set_blend_for(bg.name, kept)
              paint_scenery_in_its_phase(bg)
              paint_first_color_under_sprites(under[at + 1], kept)
            end
            @obj_layer.each do |obj|
              next unless obj[:level] == level

              set_blend_for(obj[:name], kept, layer: obj[:layer])
              paint_snapshot_object(obj)
              # The sprite is on the picture here now, so the next frame takes it off this place
              # (#exec_present_objects), whether or not a frame of its own drew it here.
              @obj_prev[obj[:name]] = [obj[:x], obj[:y]]
            end
          end
          paint_cells_in_front(levels, kept)
          paint_bar_over_sprites(bar, kept) if bar && @bar_covers[bar.name]
          held = scenery_up.find(&:hides_sprites)
          paint_held_over_sprites(held, kept) if held
          paint_sprites_in_front(kept)
          @screen.set_paint_fade(nil, nil)
          @screen.set_paint_see_through(nil)
        end

        # The pixels at place 0 of +bg+, a background that keeps its first colour, painted once
        # the scenery under it is (first of all, for the lowest): every sprite is then over them
        # (#with_first_color_phase), and they cover what is behind +bg+. Nothing for another +bg+.
        def paint_first_color_under_sprites(bg, kept)
          return unless bg&.first_color_solid

          set_blend_for(bg.name, kept)
          with_first_color_phase(:first_color_only) { paint_scenery(bg) }
        end

        # +bg+ at its place in the stack: all of it, or for one that keeps its first colour the pixels
        # that are not at place 0, which are painted under the sprites already.
        def paint_scenery_in_its_phase(bg)
          return paint_scenery(bg) unless bg.first_color_solid

          with_first_color_phase(:without_first_color) { paint_scenery(bg) }
        end

        # Cells in front of the sprites (Nodes::Background#in_front): once every level is painted,
        # each background's cells whose tiles are in front are painted again, back to front, so
        # their drawn pixels are over every sprite and over the other cells of every background,
        # and their see-through pixels leave what is there. It is what a console that keeps a
        # priority bit in each cell draws (the Genesis: the planes' marked cells over every sprite
        # and every cell not marked, plane A's over plane B's), with every sprite in front of every
        # background, which is the only stack such a console's build draws.
        def paint_cells_in_front(levels, kept)
          (0...levels.count).each do |level|
            scenery_up.each do |bg|
              next if bg.bar? || levels.of_scenery(bg) != level || bg.in_front.nil? || bg.in_front.empty?

              set_blend_for(bg.name, kept)
              @tiles_painted_only = bg.in_front.to_set
              begin
                paint_scenery_in_its_phase(bg)
              ensure
                @tiles_painted_only = nil
              end
            end
          end
        end

        # Sprites in front (Nodes::Object#in_front): once everything else is painted, each sprite
        # marked in front is painted again, in draw order, so its drawn pixels are over the cells in
        # front as well (#paint_cells_in_front). The frame's draw list puts them after every other
        # sprite already (Builder#move_front_sprites_last), so nothing else they are drawn over moves.
        def paint_sprites_in_front(kept)
          @obj_layer.each do |obj|
            next unless obj[:in_front]

            set_blend_for(obj[:name], kept, layer: obj[:layer])
            paint_snapshot_object(obj)
          end
        end

        # Is the tile +index+ of the background being painted to be painted now: every tile, or
        # only those in front while the cells in front are painted again (#paint_cells_in_front)?
        def tile_painted_now?(index) = !index.nil? && (@tiles_painted_only.nil? || @tiles_painted_only.include?(index))

        # A status bar that covers sprites (StatusBar#covers_sprites=): its rows painted again over
        # everything, from the backdrop up, so a sprite under it is gone and its see-through pixels
        # show the backdrop as they always do.
        def paint_bar_over_sprites(bar, kept)
          top = bar_top_shown(bar)
          set_blend_for(nil, kept)
          @screen.fill_rect(0, top, @screen.width, @screen.height - top, @backdrop)
          set_blend_for(bar.name, kept)
          paint_status_bar(bar)
        end

        # A background shown alone without sprites (`alone: :without_sprites`): its rows above its row
        # painted again over everything, from the backdrop up, so a sprite there is gone and its
        # see-through pixels show the backdrop, as on a display told to show that one layer on those
        # lines. No other background is painted there anyway (#box_shown_of).
        def paint_held_over_sprites(held, kept)
          rows = rows_shown_of(held)
          set_blend_for(nil, kept)
          @screen.fill_rect(0, 0, @screen.width, rows, @backdrop)
          set_blend_for(held.name, kept)
          paint_scenery(held)
        end

        # A fade, over the whole screen or placed in the stack.
        #
        # Over the whole screen it is a blend applied as the screen is READ, so nothing
        # that was drawn changes and the picture comes back untouched when the fade lifts.
        #
        # Placed under a layer it cannot be that, because the things in front of the line
        # have to come through unblended. So the blend is applied to each thing as the
        # picture is built, and the picture is owed again right here — a fade is usually
        # written after the frame has already been composited, and the frame that asked
        # for it is the frame that has to show it. The same goes for the fade that takes a
        # placed one's place, which has to take it back out of the picture.
        #
        # Any other fade leaves an owed repaint owed (see #request_repaint), since
        # nothing the paint reads has changed.
        def exec_fade(node)
          return fade_by_channel(node) if node.channel_direction

          amount = eval_value(node.amount)
          was_fading = fading?
          was_placed = @fade_placed
          walked = @fading.palette_walk?(node)
          steps = FadeSteps.steps(amount, fraction_bits: node.fraction_bits, walked: walked)
          @fade_placed = node.under && [node.under, node.toward, steps]
          if walked
            fade_by_tint(node, steps)
          else
            @screen.fade_steps_to(node.toward, @fade_placed ? 0 : steps, reaches: node.reaches, area: node.area)
          end
          # A fade that takes the see-through layer's blend hands it back when it lifts
          # (see #fading?), so the picture has to be built again at each of those two
          # moments — the layer is drawn solid on one side of them and see-through on the
          # other.
          request_repaint if was_placed || @fade_placed || (@see_through && fading? != was_fading)
        end

        # `fade ..., by:` and `back_by:`: each channel of every colour a number of its 31 steps
        # toward black or white, or that many back from it (Framebuffer#walked_by_channel). Only a
        # console that walks the colours makes it, so it takes the walk's place as a tint does.
        def fade_by_channel(node)
          was_fading = fading?
          was_placed = @fade_placed
          @fade_placed = nil
          number = eval_value(node.amount).clamp(0, Graphics::Color::CHANNEL_STEPS)
          @screen.fade_channels_to(node.toward, number, back: node.channel_direction == :back_by)
          request_repaint if was_placed || (@see_through && fading? != was_fading)
        end

        # A fade that moves the colors instead of asking the display to blend (see
        # IR::Fading for which fades those are and why).
        #
        # Moving every color toward black by a fraction and moving the finished picture
        # there come to the same picture, so this is a tint toward black or white, counted
        # in 256ths.
        #
        # Rounded the way the console's documented fade is, not the way a mix is. A mix keeps
        # a share of each channel and rounds that down; the documented fade takes a share
        # AWAY and rounds the share down, which leaves the channel rounded up. On a dark
        # picture that is a whole frame at the end of a fade in, flat black on one and the
        # picture on the other, so the console's walk adds the rounding back
        # (PaletteTint::DARKEN) and this walks the colors by the same rule, in five bits.
        # Toward white the two rules agree anyway. The display's own fade on the emulator
        # is worked out at eight bits instead (Framebuffer#darkened_by_display), and there a
        # dark colour reaches black a level early, so on a dark picture the two are black on
        # frames a step apart at each end.
        #
        # What it buys is everything the tint already has: the
        # display's blend unit is never told anything, so the see-through layer goes on
        # blending and the mix darkens along with both sides of it.
        #
        # The plain bitmap screen has no colors to walk — it holds a whole color in every
        # pixel — so while one is up the display fades it, in its own sixteenths, the way a
        # tint is mixed there. The fade is the same one either way, and a screen that takes
        # over while it is in force does it that screen's way (see #exec_screen).
        def fade_by_tint(node, steps)
          @screen.tint_steps_to(node.toward, steps, by_display: tint_by_display?)
        end

        # Show the picture in flat blocks of this many pixels each way, from now on. Nothing
        # painted so far changes: the size is read as the picture is next built, so the
        # picture is owed again on the occasions the size is a different one.
        #
        # What is left as drawn all the same is not this statement's to decide: a program
        # has one place for its blocks, known before it runs (see #place_blocks).
        def exec_pixelate(node)
          size = Blocks.size(eval_value(node.size), Blocks.largest_for(@console.pixel_size))
          return if size == @block

          @block = size
          return @screen.show_in_blocks(size) if painted_screen?

          request_repaint
        end

        # Where this program's blocks stop: the names of everything in the layer its
        # `pixelate` statements are placed under, and in front of it, which stay as drawn
        # whatever the size. Nothing, for a program that pixelates the whole picture.
        #
        # One place for the whole program, and two is refused. This picture could move the
        # line as it runs, and a display that keeps "in blocks" as a switch on each thing
        # could not, so neither does (see Blocks).
        def place_blocks(program)
          places = Blocks.places(program)
          raise ProgramError, Blocks.several_places_message(places) if places.size > 1

          @block_kept = places.first ? names_at_or_above(places.first) : []
          @sprites_kept_from_blocks = Blocks.keeps_sprites?(program, ProgramError)
          @bar_in_blocks = Blocks.bar_in_blocks!(program, ProgramError)
        end

        # Paint the status bar +bar+: as drawn, or in blocks while the picture is shown in them and
        # the program puts its bar there too (`status_bar: true`). Its blocks are the grid every
        # background's are, from the screen's top left (#paint_status_bar_rows).
        def paint_status_bar(bar)
          return paint_status_bar_rows(bar) unless @bar_in_blocks && in_blocks?(bar.name)

          sheet = framebuffer_like_screen(fill: nil)
          drawing_into(sheet) { paint_status_bar_rows(bar, @block) }
          width = @screen.width
          (bar_top_shown(bar)...@screen.height).each do |py|
            row = Array.new(width) { |px| sheet.stored_pixel(px - (px % @block), py) }
            @screen.paint_row(0, py, row, from: 0, count: width)
          end
        end

        # Is the thing called +name+ shown in blocks right now?
        def in_blocks?(name) = @block > 1 && !@block_kept.include?(name)

        # ...and the sprite called +name+, which a program can leave as drawn whatever the
        # size (`pixelate size, sprites: false`), as a display whose blocks reach only its
        # backgrounds shows them.
        def sprite_in_blocks?(name) = !@sprites_kept_from_blocks && in_blocks?(name)

        # Is the screen that is up one the program paints? To the display that is a single
        # background, whatever was painted on it, so it goes into blocks whole, as it is
        # read. A screen drawn from tiles is built a thing at a time.
        def painted_screen? = @screen_mode.nil? || !IR::SceneHandover.tiles?(@screen_mode)

        # Is a painted screen up in a game that has tiled screens too? Its picture is left as the
        # game paints it and never built again (#request_repaint).
        def painted_beside_tiles? = painted_screen? && @changes_screen_kind

        # Paint one background where it sits in the view: as drawn, or in blocks while the
        # picture is shown in them.
        def paint_scenery(bg)
          box = box_shown_of(bg)
          return paint_scenery_in_box(bg, box) if box
          return paint_background_window(bg) unless in_blocks?(bg.name)

          paint_scenery_in_blocks(bg)
        end

        # The part of the screen +bg+ is drawn in, as [left, top, right, bottom], or nil for all of
        # it: the box the game holds it to, and only below the row of a background shown alone
        # above it.
        def box_shown_of(bg)
          box = @bg_box[bg.name]
          row = row_held_alone_by_another(bg)
          return box unless row

          left, top, right, bottom = box || [0, 0, @screen.width, @screen.height]
          [left, [top, row].max, right, bottom]
        end

        # A background shown alone above its row (`above_row: 32, alone: true`) is what a console's
        # own status bar often is: the display is told to draw that one layer and the sprites on the
        # lines above the row, so no other background is drawn there and the bar's see-through pixels
        # show the backdrop. So every other background is held to the rows from that row down, as if
        # to a box, which is how a display that switches layers line by line shows it. The row, where
        # such a background is up and +bg+ is another, or nil.
        #
        # A painted screen beside tiled ones has no background shown alone, as it has no status
        # bar (#bar_showing).
        def row_held_alone_by_another(bg)
          return if painted_beside_tiles?

          scenery_up.find { |held| held.alone && !held.equal?(bg) }&.above_row
        end

        # A background held to a BOX, and the rule is the display's window: a switch for each pixel
        # the display draws, which leaves this layer out of every pixel outside the box. So it is
        # painted onto a sheet of its own as it would be anywhere, scrolled, bent and in blocks as
        # it is, and only the pixels inside the box are laid onto the picture. Outside, nothing of
        # it is painted, and the layers behind and the backdrop show there as they were.
        def paint_scenery_in_box(bg, box)
          left, top, right, bottom = box
          return if right <= left || bottom <= top

          sheet = framebuffer_like_screen(fill: nil)
          drawing_into(sheet) { in_blocks?(bg.name) ? paint_scenery_in_blocks(bg) : paint_background_window(bg) }
          (top...bottom).each do |py|
            row = (left...right).map { |px| sheet.stored_pixel(px, py) }
            @screen.paint_row(left, py, row, from: 0, count: right - left)
          end
        end

        # Hold a background to a box, or show it everywhere again: the box kept to the screen, as
        # [left, top, right, bottom], right and bottom just past it, or nil for everywhere. A width
        # or height of 0 or less is a box with nothing in it.
        def exec_box_background(node)
          @bg_by_name.fetch(node.name) { raise ProgramError, "box of undeclared background #{node.name.inspect}" }
          if eval_value(node.held).zero?
            @bg_box.delete(node.name)
          else
            x = eval_value(node.x)
            y = eval_value(node.y)
            width = eval_value(node.width)
            height = eval_value(node.height)
            @bg_box[node.name] = screen_box(x, y, width, height)
          end
          request_repaint
        end

        # The part of a box on the screen, as #exec_box_background keeps it: an empty one at the
        # corner where nothing of it is on the screen.
        def screen_box(x, y, width, height)
          return [0, 0, 0, 0] if width <= 0 || height <= 0

          left = x.clamp(0, @screen.width)
          right = (x + width).clamp(0, @screen.width)
          top = y.clamp(0, @screen.height)
          bottom = (y + height).clamp(0, @screen.height)
          right <= left || bottom <= top ? [0, 0, 0, 0] : [left, top, right, bottom]
        end

        # One background in blocks, and the rule is the display's own.
        #
        # The blocks are fixed to the screen. A block starts at every column and every row
        # that is a multiple of its size, and shows the colour the background has at the
        # block's top left corner — so a background that scrolls slides under a grid that
        # stays where it is. A corner that is see-through leaves the whole block
        # see-through, and what is behind shows there.
        #
        # A screen split in two keeps the one grid. Where a status bar starts, or a background
        # held above a row stops, the display switches layers between two lines and its count
        # of a block's lines goes on: Super Nintendo games split a screen that way, and their
        # blocks run through the split (bsnes, sfc/ppu/mosaic.cpp, PPU::Mosaic::scanline,
        # counts down the whole screen from its first line). A row past the split in a block
        # that starts above it shows the layers shown on that row, each read at the block's
        # first row with its own scroll, which is what the painters do.
        #
        # Down and across are done apart, because a display draws a row at a time. Down:
        # every row of a block is drawn from the picture row its top row shows (the
        # painters take how tall a block is) — but placed where the row itself sits, so a
        # background whose rows are each bent a different way keeps each row's own bend,
        # and a block of it is a sheared one. Across: each pixel of a row then takes the
        # one at the start of its block in that same row.
        #
        # So the background is painted onto a sheet of its own, rows first, and laid onto
        # the picture through the blocks. Whatever blend is in force for it applies as it
        # is laid, the same as when it is painted straight on.
        def paint_scenery_in_blocks(bg)
          sheet = framebuffer_like_screen(fill: nil)
          drawing_into(sheet) { paint_background_window(bg, @block) }
          width = @screen.width
          wide = block_width_across(bg)
          scenery_rows.times do |py|
            row = Array.new(width) { |px| sheet.stored_pixel(px - (px % wide), py) }
            @screen.paint_row(0, py, row, from: 0, count: width)
          end
        end

        # How wide a block of +bg+ is. The size, with one exception that is the emulator's
        # and is kept because the console's picture is checked against it: a background
        # that can turn is left a single pixel wide at a size of two, so its rows double
        # and its columns do not. From three up it is in blocks both ways like any other.
        def block_width_across(bg)
          bg.affine && @block == 2 ? 1 : @block
        end

        # A tint — the same idea as a whole-screen fade, toward a color a fade cannot
        # reach. Applied as the screen is read, so nothing drawn changes and the picture
        # is all still there when the amount returns to 0.
        #
        # Counted in 256ths whichever way it reaches the screen. Where the display
        # blends it, it is counted in sixteenths, and a sixteenth is sixteen 256ths.
        #
        # The display blends it only on the plain bitmap screen, which holds a whole color
        # in every pixel. Every other screen draws through a color table, and there the game
        # writes the tinted colors into the table itself, so they round the way the game's
        # own arithmetic does rather than the display's. Which one a tint is follows the
        # screen up now, and a tint left on while the game changes kind of screen is mixed
        # the new screen's way from then on (see #exec_screen), as the console puts it back.
        #
        # A tint takes the place of whatever fade was in force, a fade placed in the stack
        # included: a picture has one such effect at a time, and the last one set is it.
        # A fade that goes may have been holding a see-through layer solid, or have been
        # painted into the picture, so the picture is owed again when one does.
        def exec_tint(node)
          was_fading = fading?
          was_placed = @fade_placed
          @fade_placed = nil
          steps = FadeSteps.steps(eval_value(node.amount), fraction_bits: node.fraction_bits, walked: true)
          @screen.tint_steps_to(Graphics::Color.resolve(node.color), steps, by_display: tint_by_display?)
          request_repaint if was_placed || (@see_through && fading? != was_fading)
        end

        # Does the display mix a tint in as it draws, which only the plain bitmap screen does?
        def tint_by_display? = painted_screen? && !@buffered && @console.blends

        # Turn the blend on or off for the thing about to be painted: on for anything the
        # placed fade reaches, off for anything it leaves alone. A +name+ of nil is the
        # backdrop, which is behind everything and so is always reached.
        #
        # An object that changes layer is placed by the layer it was in as the frame was captured
        # (+layer+, from the snapshot) rather than by +kept+, which holds the names a layer's place in
        # the stack settles once.
        def set_blend_for(name, kept, layer: BY_NAME)
          set_see_through_for(name, layer: layer)
          return @screen.set_paint_fade(nil, nil) if kept.nil?
          return @screen.set_paint_fade(nil, nil) if name && (kept.include?(name) || (layer != BY_NAME && kept_by_layer?(layer)))

          @screen.set_paint_fade(@fade_placed[1], @fade_placed[2])
        end

        # Turn the see-through blend on for a thing in the see-through layer, and off for
        # everything else. The picture is painted back to front, so "blend with what is
        # already in the buffer" is the display's own "blend with the layer directly
        # beneath" — the stack does not have to be consulted a second time. The one thing
        # already in the buffer that the display would not blend with is another sprite,
        # so the screen is told when the thing is a sprite, and mixes it with the scenery it
        # keeps apart instead (see Framebuffer#keep_scenery).
        #
        # A sprite gives the layer it is in (+layer+, nil for none); a background, the backdrop or a
        # status bar is asked by +name+ (#see_through_layer_of).
        def set_see_through_for(name, layer: BY_NAME)
          layer = layer == BY_NAME ? see_through_layer_of(name) : layer && @see_through&.[](layer)
          @screen.set_paint_see_through(layer && !fading? ? see_through_weights(layer) : nil,
                                        sprite: @objects.key?(name))
        end

        # How much of a see-through layer and of what is behind it the display takes, in steps,
        # for the picture being painted: the amounts as they were when a repaint painted now
        # was owed (see #request_repaint), or as they are, so a picture whose amounts
        # the program works out — fog that thickens — is painted at the amounts it had then.
        def see_through_weights(layer)
          @owed_weights&.[](layer.name) || live_see_through_weights(layer)
        end

        def live_see_through_weights(layer)
          SeeThrough.weights(layer, eval_value(layer.shows), eval_value(layer.behind))
        end

        # The amounts have been worked out again for the frame about to be drawn. Nothing
        # to store: the paint above reads them. What this owes is the picture, since a
        # scene that neither moves nor scrolls would otherwise keep the one it was painted
        # with.
        def exec_see_through(node)
          weights = live_see_through_weights(@see_through.fetch(node.layer))
          @see_through_shown ||= {}
          return if weights == @see_through_shown[node.layer]

          @see_through_shown[node.layer] = weights
          request_repaint
        end

        # A layer whose amounts are both numbers the author wrote, which never change.
        def fixed_see_through?(layer)
          layer.shows.kind == :int && layer.behind.kind == :int
        end

        # The see-through layer the background called +name+ is in, or nil. A sprite is asked by the
        # layer it is in (#layer_of), since one the game moves with `put_in_layer` is in the layer it was
        # last put in, not the one it was declared in.
        def see_through_layer_of(name)
          return nil unless @see_through && name

          node = @bg_by_name[name]
          node && @see_through[node.layer]
        end

        # Asked of #set_see_through_for and #set_blend_for: the thing is not a sprite, and is asked by name.
        BY_NAME = :by_name

        # The layer +node+ is in now: for an object that changes layer, the one its pick names, or the
        # one it was declared in for a number that names none (as #object_level reads it); the one it was
        # declared in for anything else.
        def layer_of(node)
          return node.layer unless node.kind == :object && node.layers && !node.layers.empty?

          pick = raw_var(node.layer_pick)
          pick.between?(0, node.layers.length - 1) ? node.layers[pick] : node.layer
        end

        # Is a fade in force that takes the blend? A see-through layer asks, because a
        # display blends two layers together or moves the whole picture toward a color —
        # it is one unit and it does one of them. While such a fade runs the layer is
        # solid and darkens with everything else, and it comes back untouched when the
        # fade lifts.
        #
        # A fade that walks the colors never gets here: it leaves the blend unit alone,
        # so it sets no fade amount and there is nothing for this to find (see
        # #fade_by_tint). What is left is a fade placed in the stack, which cannot take
        # that route and does take the layer's blend.
        def fading?
          return @fade_placed[2].positive? if @fade_placed

          @screen.fade_steps.positive?
        end

        # A light that takes turns lifts a fade placed in the stack, on the pass of a scene the
        # light is on in. The two take turns scene by scene (IR::LightScenes): a light that darkens
        # asks the display for the mixing the fade holds, and any light's shape takes the place of
        # the shape that keeps a sprite out of such a fade. So a scene the light is on in has the
        # fade taken off, where every other scene leaves a fade as the game set it, and the scene
        # the fade is written in sets it again when it is given the screen back.
        #
        # Asked as each pass ends, of the switch the scene that ran set, as the console's lit scene
        # tells the display to mix nothing on every pass it runs (GBA::Drawing#emit_scene_blend).
        # A game whose light never takes turns has no switch, and nothing is lifted.
        def lift_placed_fade_for_light
          return unless @fade_placed && @vars.fetch(IR::LightScenes::ON, 0) != 0

          @fade_placed = nil
          request_repaint
        end

        # Is a fade placed in the stack changing the picture as it is built? One of no amount is
        # in force and changes nothing.
        def placed_fade_in_picture? = !@fade_placed.nil? && @fade_placed[2].positive?

        # The names the fade in force leaves alone — its layer and everything in front.
        def names_above_placed_fade = names_at_or_above(@fade_placed[0])

        # The names of everything in +layer+ and in front of it that stays in the layer it was declared in.
        # Worked out once per layer, because it depends only on the picture — so the same layer always
        # answers with the same list. A sprite that changes layer is left out: where it is now is read as
        # each frame is captured (#kept_by_layer?).
        def names_at_or_above(layer)
          @names_at_or_above[layer] ||= IR::Stacking.at_or_above(@picture, layer)
                                                    .reject { |node| node.kind == :object && node.layers && !node.layers.empty? }
                                                    .map(&:name)
        end

        # Is +layer+, the one a sprite that changes layer was in as the frame was captured, the placed
        # fade's layer or in front of it?
        def kept_by_layer?(layer)
          return false if layer.nil? || @fade_placed.nil?

          place = @picture.stack.index(layer)
          line = @picture.stack.index(@fade_placed[0])
          !place.nil? && !line.nil? && place >= line
        end

        # Draw one snapshotted object from the layer captured this frame.
        def paint_snapshot_object(obj)
          return paint_object_in_blocks(obj) if sprite_in_blocks?(obj[:name])

          recolor = recolor_of_picture(obj[:image], obj[:color_list])
          if obj[:transform]
            return blit_image_transformed(obj[:image], obj[:x], obj[:y], *obj[:transform],
                                          scales: object_scales?(@objects.fetch(obj[:name])), recolor: recolor)
          end

          blit_image(obj[:image], obj[:x], obj[:y], recolor: recolor, left_out: obj[:left_out])
        end

        # One sprite in blocks, while the picture is shown in them (see SpriteBlocks, which
        # holds the rule).
        def paint_object_in_blocks(obj)
          blocks = SpriteBlocks.new(@screen, @block)
          name = obj[:image]
          bmp = @bitmaps.fetch(name)
          color_at = picture_reader(name, recolor_of_picture(name, obj[:color_list]))
          unless obj[:transform]
            declared = @objects.fetch(obj[:name])
            boxes = object_boxes(declared).fetch(declared.poses.index(name))
            return blocks.paint_upright(obj[:x], obj[:y], boxes, &color_at)
          end

          w = bmp.width
          h = bmp.height
          pa, pb, pc, pd = Affine.matrix(obj[:transform][0] % 360, obj[:transform][1])
          # The same walk back to the picture #blit_image_transformed makes, from a place in
          # the double-size box.
          top = obj[:y] - (h / 2)
          rows = turned_rows_shown(top, w, h, object_scales?(@objects.fetch(obj[:name]))).map(&:last)
          blocks.paint_turned(obj[:x] - (w / 2), top, w * 2, h * 2, rows) do |ix, iy|
            ddx = ix - w
            ddy = iy - h
            color_at.call((((pa * ddx) + (pb * ddy)) >> 8) + (w / 2), (((pc * ddx) + (pd * ddy)) >> 8) + (h / 2))
          end
        end

        # What the picture +name+ shows at a column and row of itself: a colour, or nil
        # where it is see-through and anywhere outside it. +recolor+ is as for #blit_image.
        def picture_reader(name, recolor)
          bmp = @bitmaps.fetch(name) { raise ProgramError, "blit of undefined image #{name.inspect}" }
          pixels = @data.fetch(name)
          transparent = bmp.transparent
          lambda do |col, row|
            next nil unless col >= 0 && col < bmp.width && row >= 0 && row < bmp.height

            at = (row * bmp.width) + col
            color = pixels.getbyte(at * 2) | (pixels.getbyte((at * 2) + 1) << 8)
            next nil if transparent && color == transparent

            recolor ? recolor.color_for(at, color) : color
          end
        end

        # The boxes each pose of a sprite is drawn as, for the one thing here that has to
        # know: a sprite in blocks is put into them a box at a time (see SpriteBlocks).
        #
        # Nothing else about this picture depends on them. A sprite is its canvas at a
        # place, however a display cuts that up — trimmed to what a pose draws, or in
        # pieces when it is bigger than any one object. Blocks are the exception, because
        # each object holds the place it reads inside its own edges.
        #
        # So the cut is asked of SpriteCut, which every backend reads, and not worked out
        # a second time here: two copies of that rule would be two answers the day one of
        # them changed.
        def object_boxes(obj)
          @object_boxes ||= {}
          @object_boxes[obj.name] ||= begin
            width, height = SpriteCut.canvas_of(@bitmaps, obj.poses)
            whole = object_transformed?(obj) || obj.poses.any? { |pose| painted_picture?(pose) }
            SpriteCut.new(@bitmaps).cut(obj.poses, width: width, height: height, whole: whole).boxes
          end
        end

        # Is this picture one the game paints from a list while it runs?
        def painted_picture?(name) = @tile_poses.key?(name) || @tile_runs.each_value.any? { |run| run.picture == name }

        # The color of a background cell's pixel, or nil where the layer behind shows
        # through: an empty cell (a map hole, which the hardware shows as background-palette
        # entry 0) and a see-through pixel of a tile (see #see_through_tile_pixel?) alike.
        def background_pixel(tiles, index, x, y, swapped = nil)
          return nil if index.nil?

          tile_colors(tiles[index], swapped)[(y * @bitmaps.fetch(tiles[index]).width) + x]
        end

        # Draw this frame's objects the way sprite hardware does: composite each one
        # over the settled scene, leaving no trail. A console redraws the whole
        # picture — scene and sprites — every frame; here we get the same result more
        # cheaply by putting the clean scene back where each object was last drawn,
        # then drawing every object at its current spot. Two passes (erase all, then
        # draw all) so overlapping objects can't erase each other.
        #
        # When a background scrolls, the scene under the objects isn't fixed, so the
        # save-under trick can't restore it — instead we snapshot which objects are on
        # screen this frame and recomposite the whole view (scrolled scene, then these
        # objects on top). See #request_repaint.
        def exec_present_objects(node)
          @drawings += 1
          @drawn = @sprites_hidden ? [] : objects_on_screen(names_in_draw_order(node))
          @sprites_hidden = false
          refuse_pictures_not_up!(@drawn)
          mark_slices_left_out(@drawn)
          # Kept whichever way the picture is made, with each sprite's depth and colours as they
          # are now: a scene taking over later in this pass builds the picture again from it,
          # sprites and all, as the console goes on drawing them over what arrived.
          snapshot_object_layer
          return show_objects_over_picture if @present_over_picture && painted_screen?

          if @repaints
            request_repaint
            return
          end
          # The console's sprite layer is off while a painted screen is up, in a game that also
          # has screens drawn from tiles, so they are counted as drawn and paint nothing here. A
          # game with no such screens has sprites painted onto its picture, which this leaves.
          return if painted_screen? && @changes_screen_kind

          scene = scene_framebuffer
          node.names.each do |name|
            if (prev = @obj_prev[name])
              restore_scene_rect(scene, name, prev)
            end
            @obj_prev[name] = nil
          end
          @drawn.each do |on|
            draw_object(on[:object], on[:picture], on[:x], on[:y], left_out: on[:left_out])
            @obj_prev[on[:object].name] = [on[:x], on[:y]]
          end
        end

        # The slices of this frame's sprites a crowded line leaves out, on a console that draws only
        # so many pieces of sprites on a line of the screen, and the pieces its sprite table has no
        # room for, on one whose table holds only so many (Backends::SpriteLines, which says how
        # the console picks). Its table lists them front-most first: the deepest layer last, and
        # inside a layer the one drawn last first. Each sprite that loses a slice has it kept as
        # its +:left_out+, which drawing it reads.
        def mark_slices_left_out(drawn)
          @line_sprites = nil # what stands on the rows of this picture, for #crowded_rows
          limit = SpriteLines::Limit.of(@console)
          entries = @console.sprite_pieces_drawn_a_screen
          return if (limit.nil? && entries.nil?) || drawn.empty?

          order = drawn.each_index.sort_by { |at| [object_level(drawn[at][:object]), at] }.reverse
          sprites = order.map do |at|
            on = drawn[at]
            colors = object_color_list(on[:object], on[:picture]) if @bitmaps.key?(on[:picture])
            [on[:x], on[:y], sprite_piece_places(on[:picture], colors)]
          end
          cuts = SpriteLines.left_out(sprites, limit: limit, table_entries: entries, table_from: @console.sprite_table_filled_from,
                                               entry_reach: @sprite_entry_reach,
                                               screen_width: @screen.width, screen_height: @screen.height)
          order.zip(cuts).each { |at, lines| drawn[at][:left_out] = lines if lines }
          @line_sprites = [order.map { |at| drawn[at] }, sprites]
        end

        # Whether the sprite picture +name+ is drawn at its pixel (+column+, +row+).
        def sprite_drawn_at?(name, column, row)
          picture = @bitmaps[name] or return true

          column >= 0 && column < picture.width && row >= 0 && row < picture.height && picture.drawn_at?((row * picture.width) + column)
        end

        # Where the pieces of the picture +name+, drawn in +colors+ (nil for its own), stand in it,
        # as the console's sprite table holds them: a picture painted from a list or drawn from
        # loaded tiles by its grid or its tiles, any other as the console's build made it where it
        # says (SpriteLines.places_built), or else by what it draws.
        def sprite_piece_places(name, colors = nil)
          @sprite_piece_places ||= {}
          shape = @console.sprite_piece_shape
          @sprite_piece_places[[name, colors]] ||=
            if (run = @tile_runs.each_value.find { |r| r.picture == name })
              SpriteLines.painted_places(run.width, run.height, piece_height: @sprite_piece_height, shape: shape)
            elsif (pose = @tile_poses[name])
              SpriteLines.tile_pose_places(pose.pieces, piece_height: @sprite_piece_height)
            else
              SpriteLines.places_built(@program_played, name, colors) ||
                SpriteLines.picture_places(@bitmaps.fetch(name), piece_height: @sprite_piece_height, shape: shape)
            end
        end

        # Sprites over a picture the game paints (`sprite ..., over_picture: true`). The console
        # draws them over the painted picture as the picture goes to the screen, and never
        # into it: the picture the game paints stays as it painted it, on both pages of a
        # tear-free screen, and a sprite that moves leaves nothing behind. So they are drawn
        # here into a layer of their own, which the screen shows in front of the picture.
        # The layer is at the screen's own places: moving the view over the picture
        # (`camera`) does not move it, as it does not move a sprite on the console.
        def show_objects_over_picture
          if @drawn.empty?
            @screen.over_picture = nil
            return
          end

          layer = Framebuffer.new(width: @screen.width, height: @screen.height, fill: nil)
          drawing_into(layer) do
            @drawn.each { |on| draw_object(on[:object], on[:picture], on[:x], on[:y], left_out: on[:left_out]) }
          end
          @screen.over_picture = layer.to_a
        end

        # No sprite on the next frame. The sprites are drawn as the next pass begins, from the
        # pass that just ran, and that drawing draws none and forgets this was asked: every
        # sprite is where it was, so the drawing after puts each one back where it would have
        # been. On the console the sprite layer is switched off for that frame, which hides the
        # same things — and so a sprite showing a grouped picture whose group is not up is no
        # mistake on that frame, since nothing draws it.
        def exec_hide_sprites(_node)
          @sprites_hidden = true
        end

        # The frame's objects in the order they are drawn: as listed, except that each run the
        # program puts in order is drawn in the order its list holds (see Build#present_objects):
        # every entry the list holds, however many, a place below nought counting back from the
        # run's last sprite as a Ruby array's does. A place naming none of the run's sprites stops
        # the game, before anything of the frame is drawn.
        def names_in_draw_order(node)
          (node.orders || []).reduce(node.names) do |names, run|
            first = names.index(run.objects.first)
            ordered = @lists.fetch(run.order).to_a.map do |at|
              run.objects.fetch(at) { raise ProgramError, Faults.draw_order_names_none(at, run.objects.length) }
            end
            names[0...first] + ordered + names[(first + run.objects.length)..]
          end
        end

        # What is on screen this frame: one entry per object being drawn, saying which of its
        # pictures the pose selector picked and where it went. An object the game has switched
        # off, or one whose selector points outside its set of pictures, is simply not here —
        # which is what "not being drawn" means, and is the answer both the drawing below and a
        # test asking where something is want back.
        #
        # Worked out once a frame and kept, because two callers want it: the drawing, and
        # {#sprites}. Reading it back is how a test asks the oracle which of the things it drew
        # is the one the game named, without knowing a position or a colour in advance.
        def objects_on_screen(names)
          names.filter_map do |name|
            obj = @objects.fetch(name) { raise ProgramError, "present of undeclared object #{name.inspect}" }
            next unless eval_value(obj.active) == 1

            picture = object_pose_image(obj)
            next if picture.nil?

            picture = pose_shown_instead(obj, picture) if @pose_shown

            { object: obj, name: obj.declared, picture: picture,
              x: eval_value(obj.x), y: eval_value(obj.y) }
          end
        end

        # Draw one object's picture at (x, y): straight when it never turns or resizes,
        # through the transform when it does. Shared by the still-scene present path and
        # the scrolling-scene recomposite. +left_out+ is the slices a crowded line leaves out of it
        # (#mark_slices_left_out), or nil.
        def draw_object(obj, image, x, y, left_out: nil)
          set_see_through_for(obj.name, layer: layer_of(obj))
          recolor = object_recolor(obj, image)
          if object_transformed?(obj)
            blit_image_transformed(image, x, y, *object_transform(obj), scales: object_scales?(obj), recolor: recolor)
          else
            blit_image(image, x, y, recolor: recolor, left_out: left_out)
          end
          @screen.set_paint_see_through(nil)
        end

        # Where on the screen the sprite +on+ paints a pixel that is not see-through, as [x, y].
        def pixels_painted_by(on)
          layer = Framebuffer.new(width: @screen.width, height: @screen.height, fill: nil)
          screen = @screen
          drawing_into(layer) do
            object = on[:object]
            if object_transformed?(object)
              blit_image_transformed(on[:picture], on[:x], on[:y], *object_transform(object), scales: object_scales?(object))
            else
              blit_image(on[:picture], on[:x], on[:y], left_out: on[:left_out])
            end
          end
          layer.to_a.each_with_index.filter_map do |color, at|
            y, x = at.divmod(layer.width)
            [x, y] if color && screen.row_shown?(y)
          end
        end

        # Is what the sprite +object+ paints at (x, y) hidden: by the game's light, which leaves
        # nothing to be seen there, or by a layer painted over the sprites? A sprite `in_front` is
        # painted after every layer.
        def pixel_hides_sprite?(x, y, object)
          @screen.shut_out?(x, y) || (!object.in_front && row_hides_sprites?(y))
        end

        # Is every sprite hidden on screen row +y+ by a layer painted over them: a status bar that
        # hides sprites, from its top down, or a background shown alone without sprites, above its
        # row?
        def row_hides_sprites?(y)
          bar = bar_showing
          return true if bar && @bar_covers[bar.name] && y >= bar_top_shown(bar)

          held = scenery_up.find(&:hides_sprites)
          !held.nil? && y < rows_shown_of(held)
        end
        private :pixels_painted_by, :pixel_hides_sprite?, :row_hides_sprites?

        # The colours an object is drawn in this frame, when it is told to draw with another
        # list: each place of the picture's own list shows the colour at the same place of
        # that list. nil draws the picture as it is stored.
        def object_recolor(obj, image) = recolor_of_picture(image, object_color_list(obj, image))

        # The list of colours an object showing the picture +image+ is told to draw with now, or nil
        # for none. This is chosen where the sprites are placed, since a game can change the number
        # later in the pass.
        #
        # An object whose poses are drawn from several lists has no number: a pose drawn from a list
        # it follows (Object#follows_each) is drawn with what that list holds now, and any other
        # pose as it is stored, which is in its own list's colours.
        def object_color_list(obj, image)
          followed = obj.follows_each && image && obj.list_followed_by_pose(@bitmaps.fetch(image).colors_name)
          return colors_held_by(followed) if followed

          lists = obj.recolors
          return nil if lists.empty?

          which = @recolors_shown&.fetch(obj.name, nil) || eval_value(obj.recolor)
          return nil unless which >= 0 && which < lists.length

          swapped = lists[which]
          swapped.is_a?(Symbol) ? colors_held_by(swapped) : swapped
        end

        # +image+ as it stands drawn in the colours +swapped+. Worked out when it is painted, not
        # kept from when the list was chosen: a picture painted from a list can have changed
        # between the two, and is shown as it now is.
        def recolor_of_picture(image, swapped)
          return nil unless swapped

          @recolor_maps[[image, swapped]] ||= Assets::Recolor.of(@bitmaps.fetch(image), swapped)
        end

        # The colours a named list holds now: the set the program last chose, or the ones it was
        # declared with — which is also what a number naming no set means.
        def colors_held_by(name)
          list = @color_lists.fetch(name) { raise ProgramError, "drawn with undeclared list of colors #{name.inspect}" }
          which = @held_colors.fetch(name, Build::NO_RECOLOR)
          which >= 0 && which < list.recolors.length ? list.recolors[which] : list.colors
        end

        # A list of colours holds the set numbered +which+ from now on. Nothing is painted
        # here: everything drawn with the list reads it as it is next drawn. The backdrop is the
        # exception, being no drawing: one that follows the list (ColorList#backdrop_place) is
        # given the colour at its place now. A background that follows the list beside others
        # (Background#follows_each) is scenery, built again only when asked, so it is asked.
        def exec_color_list_holds(node)
          @held_colors[node.name] = eval_value(node.which)
          request_repaint if @bg_nodes.any? { |bg| bg.lists_followed.include?(node.name) }
          place = @color_lists.fetch(node.name).backdrop_place
          show_backdrop(colors_held_by(node.name).fetch(place) & 0x7FFF) if place
        end

        # A set of table groups has the group numbered +which+ loaded from now on, or none where the
        # number names no group. Nothing is read here: which is loaded is only asked about as a
        # table is read (#refuse_table_not_loaded!).
        def exec_load_table_group(node)
          which = eval_value(node.which)
          @table_group_loaded[node.name] = @table_groups.fetch(node.name).names_group?(which) ? which : nil
        end

        # A table in a group can be read only while its group is loaded. This backend has every table
        # in reach whatever is loaded, so it would read the numbers the game meant, and a console that
        # holds one group at a time in one place would read another group's numbers there. Stopped
        # here, in plain words, it is a failed test on every build rather than wrong numbers on one.
        def refuse_table_not_loaded!(table)
          set = @table_set_of[table] or return
          groups = @table_groups.fetch(set)
          loaded = @table_group_loaded.fetch(set)
          return if loaded && groups.groups[loaded].include?(table)

          holding = groups.groups_holding(table)
          raise ProgramError, "The game read the table :#{table}, and its group is not loaded. :#{table} is in " \
                              "#{group_words(holding)} of :#{set}, and #{loaded ? "group #{loaded}" : 'no group'} " \
                              "is loaded. To fix this, load a group that holds it before the game reads it, like " \
                              "`#{set}.load #{holding.first}`."
        end

        # "group 1", "groups 0 and 2".
        def group_words(numbers)
          return "group #{numbers.first}" if numbers.one?

          "groups #{numbers[0...-1].join(', ')} and #{numbers.last}"
        end

        # One slot of a set of picture groups holds the group numbered +which+ from now on.
        # Nothing is drawn here: the groups up are only asked about as the sprites are drawn.
        def exec_show_picture_group(node)
          @groups_up.fetch(node.name)[node.slot] = eval_value(node.which)
        end

        # Grouped pictures are up only while one of their groups is. This backend has every
        # picture in reach whatever is up, so it would draw a sprite showing a picture whose
        # group is not up exactly as the game meant — and the console, which keeps only the
        # groups up in its sprite memory, would draw it from tiles holding some other room's
        # pictures. Stopped here, in plain words, it is a failed test on every build rather than
        # garbage on one of them. So is two groups up at once that up_together never allowed,
        # since the console may have put their pictures in the same place.
        #
        # A sprite answers to the groups of its own scene and to the groups every screen has, and
        # only once its scene has taken over: until then its scene's pictures are not the ones up
        # on the console either, groups or none.
        def refuse_pictures_not_up!(drawn)
          return if @picture_groups.empty?

          @picture_groups.each_value { |groups| refuse_groups_not_together!(groups) if scene_up?(groups.scene) }
          drawn.each do |on|
            scene = on[:object].scene
            next unless scene_up?(scene)

            @picture_groups.each_value do |groups|
              next unless groups.scene.nil? || groups.scene == scene

              holding = groups.groups_holding(on[:picture])
              next if holding.empty? || holding.intersect?(up_numbers(groups))

              raise ProgramError, picture_not_up_message(on, groups, holding)
            end
          end
        end

        # Is what belongs to +scene+ (nil: every screen) up now?
        def scene_up?(scene) = scene.nil? || scene == @scene

        # The numbers of the groups of +groups+ up now: the slots' that name a group.
        def up_numbers(groups) = @groups_up.fetch(groups.name).select { |number| groups.names_group?(number) }.uniq

        def refuse_groups_not_together!(groups)
          up = up_numbers(groups)
          raise ProgramError, groups_not_together_message(groups, up) unless groups.together?(up)
        end

        def groups_not_together_message(groups, up) = Faults.groups_not_together(groups: groups.name, up: up)

        def picture_not_up_message(on, groups, holding)
          Faults.picture_not_up(sprite: on[:object].declared || on[:object].name, picture: on[:picture],
                                groups: groups.name, holding: holding, up: up_numbers(groups))
        end

        # Does this object turn or resize? It does unless both its angle and its size are
        # still the constants they default to — an object that never calls
        # turn/face_angle/scale keeps them and draws straight, so we take the cheaper
        # blit path for it.
        def object_transformed?(obj)
          !(constant?(obj.angle, 0) && constant?(obj.scale, Build::SCALE_ONE))
        end

        def constant?(node, value)
          node.kind == :int && node.value == value
        end

        # This frame's angle and size for a transformed object.
        def object_transform(obj)
          [eval_value(obj.angle), eval_value(obj.scale)]
        end

        # The objects on screen this frame dressed for compositing — each with the depth it
        # sits at and the colours it is being drawn in — as the sprite layer
        # #request_repaint paints over the scrolled scene, in draw order.
        def snapshot_object_layer
          @obj_layer = @drawn.map do |on|
            obj = on[:object]
            image = on[:picture]
            snap = { name: obj.name, image: image, x: on[:x], y: on[:y],
                     level: object_level(obj), layer: layer_of(obj), color_list: object_color_list(obj, image),
                     left_out: on[:left_out] }
            snap[:transform] = object_transform(obj) if object_transformed?(obj)
            snap[:in_front] = true if obj.in_front
            snap
          end
        end

        # How deep an object sits this frame: the layer it was put in, or the one it was
        # declared in for a number that names none of the others.
        def object_level(obj)
          return @picture.depths[obj.name] if obj.layers.nil? || obj.layers.empty?

          pick = raw_var(obj.layer_pick)
          return @picture.depths[obj.name] unless pick.between?(0, obj.layers.length - 1)

          @picture.depths[IR::Stacking.choice_name(obj, obj.layers[pick])]
        end

        # The picture +obj+ shows at this drawing where a checked run says another than +picture+,
        # its own colours' list noted for #object_color_list.
        def pose_shown_instead(obj, picture)
          (@recolors_shown ||= {}).delete(obj.name)
          recolor = obj.recolors.empty? ? -1 : eval_value(obj.recolor)
          shown = @pose_shown.call(obj.name, drawing: @drawings, picture: picture, recolor: recolor)
          return picture unless shown

          @recolors_shown[obj.name] = shown.recolor unless obj.recolors.empty?
          shown.picture
        end

        # Which of an object's poses to draw right now — its pose selector picks one
        # of its same-size pictures (facing a direction, or an animation frame). An
        # index outside the set selects nothing.
        def object_pose_image(obj)
          poses = obj.poses
          index = eval_value(obj.pose)
          poses[index] if index >= 0 && index < poses.length
        end

        # The settled scene the objects sit on — the backdrop plus every background —
        # rendered once into its own framebuffer. Backgrounds don't change once drawn,
        # so this is the clean picture we restore under a moving object each frame.
        def scene_framebuffer
          @scene_fb ||= begin
            fb = framebuffer_like_screen(fill: @backdrop) # the backdrop the empty parts of the scene show
            drawing_into(fb) { scenery_up.each { |bg| stamp_background(bg) } }
            fb
          end
        end

        # Put the clean scene back where an object was last drawn, erasing it before it's
        # redrawn at its new spot. All of an object's poses are the same size, so the
        # first pose gives the patch to restore — its own size for an upright object, or
        # the bigger square a turning object can cover at any angle.
        def restore_scene_rect(scene, name, (x, y))
          obj = @objects.fetch(name)
          width, height = SpriteCut.canvas_of(@bitmaps, obj.poses)
          if object_transformed?(obj)
            rx, ry, w, h = transformed_footprint(obj, x, y, width, height)
            restore_patch(scene, rx, ry, w, h)
            # ...and where a tall patch came round onto the other end of the screen (see
            # TurnedBox), which is the same patch a whole count of lines up or down.
            [-TurnedBox::LINES, TurnedBox::LINES].each do |round|
              restore_patch(scene, rx, ry + round, w, h) if ry + round < @screen.height && ry + round + h > 0
            end
          else
            restore_patch(scene, x, y, width, height)
          end
        end

        # Copy a width×height patch of the settled scene back onto the screen (skipping
        # any cell that falls off it), erasing whatever an object had drawn there.
        def restore_patch(scene, x, y, width, height)
          height.times { |row| @screen.put_back_row(scene, x, y + row, width) }
        end

        # Draw an image turned +degrees+ clockwise and +scale+ times its size, about its
        # own center, its untransformed top-left at (x, y) — the reference interpreter's
        # stand-in for the console's sprite rotate/scale. See {IR::Affine} for the matrix
        # both backends share.
        #
        # The hardware does not turn the picture and stamp it down. It walks the patch
        # of screen the sprite covers and, for each screen pixel, turns the other way to
        # ask "which pixel of the picture lands here?" — a pixel whose answer falls
        # outside the picture simply isn't drawn. That is what gives a turned sprite its
        # stepped edge, and it's why this reads as an inverse rotation.
        #
        # Three details have to match the hardware exactly, or the two backends disagree
        # along that edge:
        #
        #   * The patch is twice the picture's width and height, centered on it, so a
        #     corner swung out by the turn still has room (the console's "double size").
        #     That box is also the ceiling on size: at twice its size a picture fills the
        #     box exactly, and past that its edges are cut off — here and on the console.
        #   * The turn uses whole numbers in 256ths, from the same table of sines the
        #     ROM carries — not exact trigonometry.
        #   * A screen pixel is taken at its whole coordinate, not at its center, and
        #     the answer is rounded down. Sampling at pixel centers instead moves the
        #     whole shape half a pixel, which shows up as a one-pixel-thick disagreement
        #     all along one side.
        # One column of a picture, stretched to a height the program worked out.
        #
        # The stepping rule here is the specification, because both backends have to land every
        # pixel in the same place: walk down the screen and ask which row of the picture belongs
        # at each screen row. Walking the picture instead and asking where each of its rows
        # lands would leave gaps when stretching and would draw some rows twice when squashing.
        #
        # The step is held in 16ths of a picture row so the console can do it by adding rather
        # than dividing, and truncating at each step is what the console's shift does.
        FIXED = 16

        def exec_draw_column_at(node)
          height = eval_value(node.height)
          return if height <= 0

          bmp = @bitmaps.fetch(node.name) do
            raise ProgramError, "draw_column_at of undefined image #{node.name.inspect}"
          end
          pixels = @data.fetch(node.name)
          slice = eval_value(node.slice).clamp(0, bmp.width - 1)
          x = eval_value(node.x)
          top = eval_value(node.top)
          # Every pixel across the strip shows the same picture column at the same height, so
          # the walk is done once and its answer written across.
          width = node.width || 1
          if @column_filler
            return @column_filler.fill_column(@screen, picture: bmp, pixels: pixels, slice: slice, x: x, top: top,
                                                       height: height, width: width)
          end

          step = (bmp.height << FIXED) / height

          # Only the rows that show. A wall you are nose-to-nose with is many times taller
          # than the screen, and walking its rows to throw them away is work that grows with
          # how close you stand — so the walk starts on the first row that shows and stops
          # after the last, which is what lets a height be what perspective makes it.
          rows = [[-top, 0].max, [height, @screen.height - top].min].then { |a, z| a...z }

          rows.each do |row|
            source = ((row * step) >> FIXED).clamp(0, bmp.height - 1)
            at = (((source * bmp.width) + slice) * 2)
            color = pixels.getbyte(at) | (pixels.getbyte(at + 1) << 8)
            next if bmp.transparent && color == bmp.transparent

            width.times { |dx| @screen.set_pixel(x + dx, top + row, color) } # the screen clips
          end
        end

        # A place drawn as a viewer sees it: its statements hand the viewer and the view to the
        # place's routine and call it (see IR::PlaceDrawing). The interpreter works the sums out
        # itself, so that is all there is to do, unless a console's own drawer draws places
        # (#draw_places_with).
        def exec_draw_place(node)
          return node.children.each { |child| exec(child) } unless @place_drawer&.takes?(node)

          outer = @calls_drawn_by_drawer
          @calls_drawn_by_drawer = calls_a_drawer_replaces(node)
          @place_reached = false
          node.children.each { |child| exec(child) }
          @calls_drawn_by_drawer = outer
          return unless @place_reached
          return @place_drawer.keep_place(@screen, place_request(node), @vars[PlaceRun.name_of(:thing)]) if node.keeps

          @place_drawer.draw_place(@screen, place_request(node))
        end

        # The faces a drawer kept (PlaceFaces#keep_place), drawn in their order. A face it draws
        # apart is drawn by the run's own drawing of its shape, run again, as its console does it.
        private def send_kept_faces
          @place_drawer.send_faces(@screen) do |thing|
            @vars[PlaceRun.name_of(:thing)] = thing
            call_func(PlaceRun.draw_thing_routine)
          end
        end

        # The routines of +node+'s own that a drawer's drawing stands in for. A run's line draws a
        # shape whose lists it copied by a routine of another name, so every call it makes is one.
        private def calls_a_drawer_replaces(node)
          return node.walk.flat_map(&:callees) if node.from_run

          %i[draw face_drawing].map { |part| PlaceDrawing.name_of(node.place, part) }
        end

        # What +node+ asks for as its line runs, for a drawer of the console's own.
        def place_request(node)
          view = node.view
          stance = stance_now(node)
          table_of = ->(part) { @tables.fetch(PlaceDrawing.name_of(node.place, part)).values }
          PlaceDrawing::Request.new(
            line: node, view: view, viewer: node.from_run ? kept_viewer_now(node) : viewer_now(node.viewer), stance: stance,
            clip: clip_now(node, view), points: table_of.call(:points), faces: table_of.call(:faces),
            face_list: node.faces && list_for(node.faces).to_a,
            faces_used: node.faces_used && @tables.fetch(node.faces_used).values.first,
            slots: list_for(node.slots || PlaceDrawing.name_of(node.place, :slots)).to_a,
            point_lights: node.point_lights && list_for(node.point_lights).to_a,
            pictures: node.pictures.map { |name| [@bitmaps.fetch(name), @data.fetch(name)] },
            shading: (@shadings.fetch(node.shading) if node.lit)
          )
        end

        # The numbers of viewer +name+ now.
        def viewer_now(name)
          x, y, z, *arrows = PlaceDrawing::VIEWER_PARTS.map do |part|
            @vars[Messages::MadeNames.make(:viewer_part, viewer: name, part: part)]
          end
          PlaceDrawing::Stance.new(spot: [x, y, z], arrows: arrows.each_slice(3).to_a)
        end

        # The viewer a run's drawing of a kept shape is handed: the place's own variables,
        # already moved into the shape's arrows.
        def kept_viewer_now(node)
          x, y, z, *arrows = PlaceDrawing::VIEWER_PARTS.map do |part|
            @vars[PlaceDrawing.name_of(node.place, :"viewer_#{part}")]
          end
          PlaceDrawing::Stance.new(spot: [x, y, z], arrows: arrows.each_slice(3).to_a)
        end

        # Where +node+ puts its shape, its values worked out, or nil.
        def stance_now(node)
          return unless node.at

          PlaceDrawing::Stance.new(spot: node.at.map { |value| eval_value(value) },
                                   arrows: node.facing&.map { |arrow| arrow.map { |value| eval_value(value) } })
        end

        # The rectangle +node+'s faces are held to: +view+'s edges, or the line's window held inside
        # them.
        def clip_now(node, view)
          return [view.left, view.top, view.right, view.bottom] unless node.window

          left, top, right, bottom = node.window.map { |value| eval_value(value) }
          [left.clamp(view.left, view.right), top.clamp(view.top, view.bottom),
           right.clamp(view.left, view.right), bottom.clamp(view.top, view.bottom)]
        end

        # One face already on the screen, filled with its picture. What is written here is the
        # specification: every target lands every pixel where this puts it, so every step is a sum
        # IR::Int32 does, and nothing else rounds. (Nodes::FillFace says what the numbers are.)
        #
        # Walk down the screen, a row at a time, and ask each of the face's edges whether it
        # crosses the middle of that row. Two of them do, for a face that is not bent; the one
        # further left is where the row's pixels start and the other is where they stop. Along each
        # edge, where it crosses a row and where on the picture that is are worked out once at its
        # first row, and then stepped down a row at a time by adding. Across the row, the place on
        # the picture is stepped a pixel at a time the same way.
        #
        # Which rows and pixels: a pixel is filled when its middle is inside the face, counting the
        # top and left edges in and the bottom and right ones out, so two faces sharing an edge
        # neither leave a gap nor fill a pixel twice.
        #
        # Which picture, which corners: the picture's number is held to the ends of the list of
        # pictures, and a count past MOST_CORNERS is held to it; a count under three draws nothing.
        def exec_fill_face(node)
          name = node.pictures[eval_value(node.picture).clamp(0, node.pictures.length - 1)]
          picture = @bitmaps.fetch(name) { raise ProgramError, "fill_face of undefined image #{name.inspect}" }
          @screen.painting_see_through(picture.shares) { fill_face_showing(node, name, picture) }
        end

        # #exec_fill_face, showing the picture +name+.
        def fill_face_showing(node, name, picture)
          pixels = @data.fetch(name)
          count = [eval_value(node.count), Nodes::FillFace::MOST_CORNERS].min
          return if count < 3

          list = list_for(node.corners)
          corners = Array.new(count) do |k|
            Array.new(Nodes::FillFace::CORNER_NUMBERS) do |field|
              at = (k * Nodes::FillFace::CORNER_NUMBERS) + field
              check_list_index!(list, node.corners, at)
              list.get(at)
            end
          end
          left, top, right, bottom = node.edges.map { |value| eval_value(value) }
          left = [left, 0].max
          top = [top, 0].max
          right = [right, @screen.width].min
          bottom = [bottom, @screen.height].min
          spans = eval_value(node.perspective)
          fog = node.fog && (@face_fog || FaceFog).of(node.fog, corners)
          shade = node.shading && @shadings.fetch(node.shading) { raise ProgramError, "fill_face with undeclared shading #{node.shading.inspect}" }
          # A console's own model of its drawing shades as its chip does, by colour, and reads no
          # shading tables, so a picture given as numbers is its colours there.
          if @face_filler
            return @face_filler.fill_face(@screen, picture: picture, pixels: pixels, corners: corners,
                                                   edges: [left, top, right, bottom], spans: spans, shade: shade, fog: node.fog)
          end

          corners = corners.map { |corner| FaceEdges.in_perspective(corner) } unless spans == Nodes::FillFace::PERSPECTIVE_NONE
          corners = corners.map { |corner| shade.shaded_corner(corner) } if shade
          edges = FaceEdges.of(corners)
          return if edges.empty?

          shade = shade.with_places(@shaded_pictures[name]&.places_in_shading(node.shading)) if shade
          first = [edges.map(&:first_row).min, top].max
          last = [edges.map(&:past_row).max, bottom].min
          (first...last).each do |row|
            crossing = edges.select { |edge| edge.crosses?(row) }.map { |edge| edge.at(row) }
            next if crossing.length < 2

            fill_face_row(row, crossing.min_by(&:first), crossing.reverse.max_by(&:first), [left, right],
                          picture, pixels, spans, shade, fog)
          end
        end

        # The fog one face fades into (IR::Fog). Every corner has one over its distance (w), so the
        # distance of any point of the face is one over w there, which steps evenly across the
        # screen. A face whose every corner is nearer than the fog's start shows its own colors,
        # and one whose every corner is past its end is all the fog's color; in between, each
        # pixel takes the fog of its own distance.
        FaceFog = Data.define(:from, :per_amount, :color, :least, :most) do
          # The fog of a face whose corners are +corners+, or nil where it is all nearer than the
          # fog. +fog+ is Nodes::FillFace#fog.
          def self.of(fog, corners)
            from, to, color = fog
            per_amount = Fog.distance_per_amount(from, to)
            least, most = corners.map { |corner| Fog.amount(Reciprocals.distance(corner[4]), from, per_amount) }.minmax
            new(from: from, per_amount: per_amount, color: color, least: least, most: most) unless most.zero?
          end

          # Is the whole face the fog's color?
          def everywhere? = least >= Fog::FULL

          # The color +color+ shows at one over distance +w+.
          def color_at(color, w)
            return self.color if everywhere?

            Fog.mix(color, self.color, Fog.amount(Reciprocals.distance(w), from, per_amount))
          end
        end

        # A game's shading, ready to look colours up in (Nodes::Shading). A corner's light (0 to
        # FillFace::LIGHTEST) times how many levels there are is what steps across the face, and its
        # whole part is the level a pixel is drawn at.
        class Shade
          def initialize(node, picture_places: nil)
            @node = node
            @levels = node.levels
            @colors = node.colors
            @places = node.places
            @picture_places = picture_places
          end

          # The same shading for filling one picture: +picture_places+ are its pixels' numbers in
          # the shading's colours (Nodes::Bitmap#places_in_shading), or nil for a picture of
          # colours, each pixel found among the shading's colours by its colour.
          def with_places(picture_places) = picture_places ? Shade.new(@node, picture_places: picture_places) : self

          # The colour the picture's pixel +at+ (counting across the rows), of colour +color+,
          # becomes at the level +shade+ has reached: by its own number where the picture gave
          # numbers, else by its colour (#color_at).
          def pixel_color_at(at, color, shade)
            return color_at(color, shade) unless @picture_places

            @colors[@levels[Nodes::Shading.level_of(shade)][@picture_places[at]]]
          end

          # How many levels of light the shading has.
          def level_count = @levels.length

          # The corner [x, y, u, v, w, light] with its light held to 0..LIGHTEST and made its shade:
          # times the levels, so a shade's top sixteen bits are its level.
          def shaded_corner(corner)
            light = corner[5].clamp(0, Nodes::FillFace::LIGHTEST)
            corner.dup.tap { |shaded| shaded[5] = Int32.mul(light, @levels.length) }
          end

          # The row end [x, u, v, w, shade] with its shade held to the levels there are. Stepping down
          # an edge rounds each row's step down, so an edge whose shade falls slowly can end a
          # little below its lower corner's; held here, every shade stepped across the row is
          # between its ends and names a level.
          def held_row_end(row_end)
            row_end.dup.tap { |held| held[4] = held[4].clamp(0, (@levels.length << 16) - 1) }
          end

          # The colour +color+ becomes at the level +shade+ has reached; a colour the game's colours
          # do not hold stays as it is.
          def color_at(color, shade)
            place = @places[color]
            return color unless place

            @colors[@levels[Nodes::Shading.level_of(shade)][place]]
          end
        end

        # One row of a face, from where the edge +from+ crosses it to where +to+ does, each
        # [x, u, v, w, shade] (x in pixels with sixteen fraction bits): the pixels whose middles lie
        # between, each the picture's pixel at its place on the picture. +span+ is [left, right]
        # of what may be drawn.
        #
        # Without perspective (+spans+ nought) the place on the picture steps by one equal amount a
        # pixel. In perspective, u, v and w are the place over the distance and one over the
        # distance (FaceEdges.in_perspective), which do step equally; every +spans+ pixels along
        # the row (or eight, where a long stretch is cut in two: #stretch_ends), and at its end, the
        # place is worked out from them (#place_in_perspective), and between it steps equally from
        # one to the next.
        #
        # Lit with +shade+ (a Shade), each pixel's colour is looked up at its level of light, the
        # shade stepping by one equal amount a pixel whatever the perspective.
        def fill_face_row(row, from, to, span, picture, pixels, spans, shade = nil, fog = nil)
          half = 1 << 15
          start = Int32.shift_right(Int32.add(from[0], half - 1), 16)
          stop = Int32.shift_right(Int32.add(to[0], half - 1), 16)
          count = Int32.sub(stop, start)
          return if count <= 0

          from, to = [from, to].map { |row_end| shade.held_row_end(row_end) } if shade
          steps = (1..4).map { |part| Int32.div(Int32.sub(to[part], from[part]), count) }
          places = {}
          ([start, span[0]].max...[stop, span[1]].min).each do |x|
            along = Int32.sub(x, start)
            u, v = if spans == Nodes::FillFace::PERSPECTIVE_NONE
                     (0..1).map { |part| Int32.add(from[part + 1], Int32.mul(steps[part], along)) }
                   else
                     place_between(along, spans, count, places, from[3], steps[2]) { |at| place_in_perspective(from, steps, at) }
                   end
            across = Int32.bit_and(Int32.shift_right(u, 16), picture.width - 1)
            down = Int32.bit_and(Int32.shift_right(v, 16), picture.height - 1)
            at = ((down * picture.width) + across) * 2
            color = pixels.getbyte(at) | (pixels.getbyte(at + 1) << 8)
            next if picture.transparent && color == picture.transparent

            color = shade.pixel_color_at(at / 2, color, Int32.add(from[4], Int32.mul(steps[3], along))) if shade
            color = fog.color_at(color, Int32.add(from[3], Int32.mul(steps[2], along))) if fog
            @screen.set_pixel(x, row, color)
          end
        end

        # [u, v] at +along+ pixels into a row in perspective: from the places worked out exactly
        # at the stretch's two ends (#stretch_ends), one equal step a pixel between, each step the
        # difference divided by how many pixels apart they are. +places+ keeps what the block
        # worked out, by how far along. One over the distance is +w_left+ at the row's start and
        # steps +w_step+ a pixel.
        def place_between(along, spans, count, places, w_left, w_step)
          from, to = stretch_ends(along, spans, count, w_left, w_step)
          near = (places[from] ||= yield(from))
          far = (places[to] ||= yield(to))
          near.zip(far).map do |start, finish|
            Int32.add(start, Int32.mul(Int32.div(Int32.sub(finish, start), to - from), along - from))
          end
        end

        # [near, far] along the row, the ends of the stretch +along+ is in: the last multiple of
        # +spans+ at or before it and the next (or the row's end, +count+ along).
        #
        # A stretch longer than Nodes::FillFace::SPLIT_PIXELS is cut in two, the first part that
        # many pixels long, where one over the distance changes fast across it: by more than a
        # sixteenth of its value at the stretch's start over SPLIT_PIXELS pixels, either way. Stepping
        # straight across a stretch strays from the exact place most where that change is big, on a
        # face seen at a slant close by; there the stretch is as short as :every_8_pixels's, and
        # everywhere else as long as asked. How fast it changes is the row's step a pixel
        # (+w_step+), so the test is the same for every stretch of a row but for the value at the
        # start (+w_left+ stepped on). The second part is not tested again.
        def stretch_ends(along, spans, count, w_left, w_step)
          near = (along / spans) * spans
          far = [near + spans, count].min
          cut = near + Nodes::FillFace::SPLIT_PIXELS
          return [near, far] unless far > cut && fast_change?(Int32.add(w_left, Int32.mul(w_step, near)), w_step)

          along < cut ? [near, cut] : [cut, far]
        end

        # Whether one over the distance, +w+ at a stretch's start and stepping +w_step+ a pixel,
        # changes over SPLIT_PIXELS pixels by more than a sixteenth of +w+, up or down.
        def fast_change?(w, w_step)
          change = Int32.mul(w_step, Nodes::FillFace::SPLIT_PIXELS)
          limit = Int32.shift_right(w, 4)
          change > limit || change < -limit
        end

        # [u, v] exactly +along+ pixels into a row whose left end is +from+ ([x, u/z, v/z, 1/z]) and
        # whose numbers step +steps+ a pixel: the place over the distance times the distance, which
        # is one over one over the distance (IR::Reciprocals.distance).
        def place_in_perspective(from, steps, along)
          over = (1..3).map { |part| Int32.add(from[part], Int32.mul(steps[part - 1], along)) }
          distance = Reciprocals.distance(over[2])
          [Int32.mul_fix(over[0], distance, 14), Int32.mul_fix(over[1], distance, 14)]
        end

        # One edge of a face, as the fill walks down it: the first row whose middle it crosses and
        # the row past its last, and at its first row where it crosses (+x+, in pixels with sixteen
        # fraction bits) and where on the picture that is (+u+, +v+), with how far each moves a row
        # (+step_x+, +step_u+, +step_v+).
        #
        # An edge is taken from its upper end down. How far one row is along it, +along_row+, is
        # one division, kept with twenty-four fraction bits so that the steps it makes come out
        # true to a part in millions; the start is found from it too, so an edge costs one division.
        #
        # +w+ is one over the distance, which a picture in perspective steps down the edge too (and
        # then +u+ and +v+ are the place over the distance; see FaceEdges.in_perspective).
        # +shade+ is a lit face's light times its shading's levels, stepped down the edge the same way.
        FaceEdge = Data.define(:first_row, :past_row, :x, :u, :v, :w, :shade,
                               :step_x, :step_u, :step_v, :step_w, :step_shade) do
          def crosses?(row) = row >= first_row && row < past_row

          # [x, u, v, w, shade] where this edge crosses +row+.
          def at(row)
            rows = Int32.sub(row, first_row)
            [[x, step_x], [u, step_u], [v, step_v], [w, step_w], [shade, step_shade]]
              .map { |at, step| Int32.add(at, Int32.mul(step, rows)) }
          end
        end

        # The edges of a face whose corners are +corners+, each [x, y, u, v], that cross the middle
        # of a row: none for an edge that runs level, or that starts and ends between the same two
        # row middles.
        module FaceEdges
          module_function

          def of(corners)
            corners.each_index.filter_map do |k|
              top, bottom = [corners[k], corners[(k + 1) % corners.length]].sort_by { |corner| corner[1] }
              edge(top, bottom) unless top[1] == bottom[1]
            end
          end

          def edge(top, bottom)
            first_row = Int32.shift_right(Int32.add(top[1], 7), 4)
            past_row = Int32.shift_right(Int32.add(bottom[1], 7), 4)
            return nil if first_row >= past_row

            along_row = Int32.div(1 << 28, Int32.sub(bottom[1], top[1]))
            into = Int32.mul_fix(Int32.sub(Int32.add(Int32.mul(first_row, 16), 8), top[1]), along_row, 4)
            across = Int32.shift_left(Int32.sub(bottom[0], top[0]), 12)
            parts = [across, *(2..5).map { |field| Int32.sub(bottom[field], top[field]) }]
            starts = [Int32.shift_left(top[0], 12), *top[2..5]]
            x, u, v, w, shade = starts.zip(parts).map { |start, part| Int32.add(start, Int32.mul_fix(part, into, 24)) }
            step_x, step_u, step_v, step_w, step_shade = parts.map { |part| Int32.mul_fix(part, along_row, 24) }
            FaceEdge.new(first_row: first_row, past_row: past_row, x: x, u: u, v: v, w: w, shade: shade,
                         step_x: step_x, step_u: step_u, step_v: step_v, step_w: step_w, step_shade: step_shade)
          end

          # A corner [x, y, u, v, w, light] made ready for a picture in perspective: u and v over the
          # distance in place of u and v, which is u and v times w (one over the distance, with 26
          # bits of fraction) taken down 28 bits, so a quarter of u over the distance.
          def in_perspective(corner)
            x, y, u, v, w, light = corner
            [x, y, Int32.mul_fix(u, w, 28), Int32.mul_fix(v, w, 28), w, light]
          end
        end

        def blit_image_transformed(name, x, y, degrees, scale, scales:, recolor: nil)
          bmp = @bitmaps.fetch(name) { raise ProgramError, "blit of undefined image #{name.inspect}" }
          pixels = @data.fetch(name)
          transparent = bmp.transparent
          w = bmp.width
          h = bmp.height
          pa, pb, pc, pd = Affine.matrix(degrees % 360, scale)
          left = x - (w / 2) # the double-size patch: half a picture out on every side
          top = y - (h / 2)

          # Which row of the screen each row of the patch lands on is not always the row it
          # stands at (see TurnedBox).
          turned_rows_shown(top, w, h, scales).each do |iy, row|
            ddy = iy - h # offset from the patch's center, in whole pixels
            (w * 2).times do |ix|
              ddx = ix - w
              # Work back to the picture. The matrix is in 256ths, so shifting down by
              # 8 both scales it back and rounds down, exactly as the console does.
              sx = (((pa * ddx) + (pb * ddy)) >> 8) + (w / 2)
              sy = (((pc * ddx) + (pd * ddy)) >> 8) + (h / 2)
              next unless sx >= 0 && sx < w && sy >= 0 && sy < h

              at = (sy * w) + sx
              i = at * 2
              color = pixels.getbyte(i) | (pixels.getbyte(i + 1) << 8)
              next if transparent && color == transparent

              @screen.set_pixel(left + ix, row, recolor ? recolor.color_for(at, color) : color)
            end
          end
        end

        # The rows of a turned sprite's double-size patch that show, each as [the row of the
        # patch, the row of the screen]. +top+ is where the patch's first row stands, +w+ and
        # +h+ the picture's size, and +scales+ whether the sprite's size ever changes.
        def turned_rows_shown(top, w, h, scales)
          TurnedBox.rows_shown(top, h * 2, Affine.rows_reached(w, h, scales: scales), @screen.height)
        end

        # Does this object's size ever change? One that only turns reaches less of its patch.
        def object_scales?(obj) = !constant?(obj.scale, Build::SCALE_ONE)

        # The patch of screen a transformed object can cover, as [x, y, width, height].
        # This is what's put back under it before it's redrawn, so it has to hold the
        # picture at every angle and size it might have been drawn at last frame — the
        # erase can't depend on knowing which.
        #
        # An object that only turns can't reach further than half its own diagonal from
        # its center, whatever the angle, so a square that wide is enough and is cheaper
        # to walk. One that resizes has no such bound short of the whole double-size box
        # the display gives it, so that's what we clear.
        def transformed_footprint(obj, x, y, w, h)
          cx = x + (w / 2)
          cy = y + (h / 2)
          return [cx - w, cy - h, w * 2, h * 2] if object_scales?(obj)

          side = Affine.turning_reach(w, h)
          [cx - (side / 2), cy - (side / 2), side, side]
        end

        # Run a block with the draw ops pointed at +target+ instead of the visible
        # screen, then restore. Lets scene-building reuse the ordinary draw path.
        def drawing_into(target)
          saved = @screen
          @screen = target
          yield
        ensure
          @screen = saved
        end

        # Draw whichever pose the run-time index selects — the sprite facing the way
        # it moves, or a frame of an animation. An index outside the set draws
        # nothing (the selector is always within range in practice).
        def exec_blit_pose(node)
          index = eval_value(node.index)
          poses = node.poses
          return unless index >= 0 && index < poses.length

          blit_image(poses[index], eval_value(node.x), eval_value(node.y))
        end

        # Copy a defined bitmap onto the fake screen with its top-left at (x, y). Each
        # pixel is a little-endian 15-bit halfword in the stored bytes; set_pixel
        # clips any that fall off-screen, matching how the hardware framebuffer
        # behaves, and a transparent pixel is skipped so the background shows through.
        # +recolor+ maps a colour to the one it is drawn in instead (see #object_recolor), and
        # +left_out+ is a sprite's slices a crowded line leaves out (#mark_slices_left_out).
        def blit_image(name, x, y, recolor: nil, left_out: nil)
          bmp = @bitmaps.fetch(name) { raise ProgramError, "blit of undefined image #{name.inspect}" }
          pixels = @data.fetch(name)
          transparent = bmp.transparent
          width = bmp.width

          bmp.height.times do |row|
            next unless @screen.paints_row?(y + row)

            width.times do |col|
              at = (row * width) + col
              i = at * 2
              color = pixels.getbyte(i) | (pixels.getbyte(i + 1) << 8)
              next if transparent && color == transparent
              next if left_out && SpriteLines.left_out_at?(left_out, col, y + row)
              @screen.set_pixel(x + col, y + row, recolor ? recolor.color_for(at, color) : color)
            end
          end
        end

        # --- per-pixel collision (do two sprites' solid pixels actually touch?) ---

        # True when a non-transparent pixel of one posed sprite lands on a
        # non-transparent pixel of the other. Each side names its current picture (from
        # its poses and run-time pose), and where it sits; we walk only the rectangle
        # where their boxes overlap and stop at the first pixel solid in both.
        def pixels_overlap?(node)
          a = collision_sprite(node.a_poses, node.a_pose, node.a_x, node.a_y)
          b = collision_sprite(node.b_poses, node.b_pose, node.b_x, node.b_y)
          x0 = [a[:x], b[:x]].max
          y0 = [a[:y], b[:y]].max
          x1 = [a[:x] + a[:w], b[:x] + b[:w]].min
          y1 = [a[:y] + a[:h], b[:y] + b[:h]].min
          return false if x0 >= x1 || y0 >= y1

          (y0...y1).each do |y|
            (x0...x1).each do |x|
              return true if solid_pixel?(a, x - a[:x], y - a[:y]) && solid_pixel?(b, x - b[:x], y - b[:y])
            end
          end
          false
        end

        # The picture a posed sprite is showing right now, with where it sits — what
        # #pixels_overlap? needs to read its solid pixels.
        def collision_sprite(poses, pose_node, x_node, y_node)
          name = poses[eval_value(pose_node)]
          bmp = @bitmaps.fetch(name)
          { pixels: @data.fetch(name), w: bmp.width, h: bmp.height,
            transparent: bmp.transparent, x: eval_value(x_node), y: eval_value(y_node) }
        end

        # Whether pixel (col, row) of a sprite's picture is drawn (not its see-through
        # colour) — the same "skip the transparent pixel" test the blit uses.
        def solid_pixel?(sprite, col, row)
          i = ((row * sprite[:w]) + col) * 2
          color = sprite[:pixels].getbyte(i) | (sprite[:pixels].getbyte(i + 1) << 8)
          transparent = sprite[:transparent]
          transparent.nil? || color != transparent
        end

        # --- save memory (see IR::SaveImage, laid out as IR::SaveLayout defines) ---

        SAVE_WIDTHS = { byte: 1, half: 2, word: 4 }.freeze

        # Boot-load the persisted variables from save memory. When it already carries this
        # program's marker, each variable takes its saved value; otherwise (a fresh
        # cartridge) each takes its default. Either way each is written back and the marker
        # after them, which is what the console's branchless boot does — so the two write the
        # same bytes in the same order, and a power cut lands on the same one.
        def exec_save_init(node)
          saved = @save.word(SaveLayout::SAVE_VAR_MARKER_AT) == Int32.wrap(node.magic)
          node.vars.each do |v|
            at = SaveLayout.save_var_at(v.slot)
            value = saved ? @save.word(at) : Int32.wrap(v.default)
            @vars[v.name] = value
            write_save(at, value, SAVE_WIDTHS[:word])
          end
          write_save(SaveLayout::SAVE_VAR_MARKER_AT, node.magic, SAVE_WIDTHS[:word])
        end

        # Mirror one persisted variable's current value into its save slot.
        def exec_save_store(node)
          write_save(SaveLayout.save_var_at(node.slot), @vars[node.var], 4)
        end

        def exec_save_write(node)
          write_save(eval_value(node.at), eval_value(node.value), SAVE_WIDTHS.fetch(node.width))
        end

        def exec_save_erase(node)
          at = eval_value(node.at)
          on_save_memory { @save.wipe_block(at, wait: node.wait != false) }
        end

        def value_of_save_read(node)
          at = eval_value(node.at)
          width = SAVE_WIDTHS.fetch(node.width)
          on_save_memory { width == 4 ? @save.word(at) : @save.read(at, width) }
        end

        def value_of_save_sum(node)
          at = eval_value(node.at)
          length = eval_value(node.length)
          on_save_memory { @save.checksum(at, length) }
        end

        # A whole list read from save memory: what it held is gone, and it holds +count+ items
        # (held to nought and the node's most), each read as a save_read of the list's width reads
        # one and kept the way the list keeps an item.
        def exec_save_load_list(node)
          list = list_for(node.name)
          at = eval_value(node.at)
          width = SAVE_WIDTHS.fetch(node.width)
          count = eval_value(node.count).clamp(0, node.most)
          raise ProgramError, Faults.save_list_too_long(node.name, count, list.capacity) if count > list.capacity
          items = Array.new(count) do |i|
            on_save_memory { width == 4 ? @save.word(at + (i * width)) : @save.read(at + (i * width), width) }
          end
          list.replace(items)
          @vars[node.index] = 0
        end

        # Every item of a list written to save memory, in order, as a save_write of the list's
        # width writes one: the bytes go in rising order, so a power cut stops it where it would
        # stop the same writes made one at a time.
        def exec_save_store_list(node)
          at = eval_value(node.at)
          width = SAVE_WIDTHS.fetch(node.width)
          list_for(node.name).to_a.each_with_index { |item, i| write_save(at + (i * width), item, width) }
          @vars[node.index] = 0
        end

        def write_save(at, value, width) = on_save_memory { @save.write(at, value, width) }

        # Reach save memory. The power going off stops the program where it stands, and
        # something the chip cannot do stops it with the reason.
        def on_save_memory
          yield
        rescue SaveImage::PowerOff
          throw(:halt)
        rescue SaveImage::Refused => e
          raise ProgramError, e.message
        end

        # --- backing store (save the pixels under a moving object, then put them back) ---

        # Copy the buffer-sized screen patch at (x, y) into the named backing buffer.
        # An off-screen cell reads as nil (there's nothing out there to remember);
        # restore skips those, so a patch hanging off an edge round-trips cleanly.
        def exec_save_region(node)
          buf = backing_for(node.buffer)
          x = eval_value(node.x)
          y = eval_value(node.y)
          w = buf[:width]
          h = buf[:height]
          cells = Array.new(w * h)
          h.times do |row|
            w.times { |col| cells[(row * w) + col] = @screen.stored_pixel(x + col, y + row) }
          end
          buf[:pixels] = cells
        end

        # Paint a saved patch back onto the screen at (x, y). A restore before any
        # save has nothing to put back (pixels still nil). Cells that were off-screen
        # when saved (nil) are skipped rather than painted with a guessed color.
        def exec_restore_region(node)
          buf = backing_for(node.buffer)
          cells = buf[:pixels]
          return if cells.nil?

          x = eval_value(node.x)
          y = eval_value(node.y)
          w = buf[:width]
          h = buf[:height]
          h.times do |row|
            w.times do |col|
              color = cells[(row * w) + col]
              @screen.set_pixel(x + col, y + row, color) unless color.nil?
            end
          end
        end

        # The backing buffer stored under a name, or a friendly error if the program
        # never declared it.
        def backing_for(name)
          @backing[name] ||
            raise(ProgramError,
                  "backing buffer #{name.inspect} was used before it was created — " \
                  "declare it first (a sprite does this for you)")
        end

        # --- lists ---
        #
        # The bounds checks live here (not in ListValue) so a violation becomes one
        # friendly, plain-language error naming the list — the same "tell them what
        # happened and how to fix it" the DSL promises everywhere else.

        # The list stored under a name, or a friendly error if the program never
        # created it (a `list_get`/`push` before its `list :name, capacity: N`).
        def list_for(name)
          @lists[name] ||
            raise(ProgramError,
                  "list #{name.inspect} was used before it was created — " \
                  "create it first with `list #{name.inspect}, capacity: N`")
        end

        # --- what ReadingBack reads #list, #pool and #game_state from ---

        def list_items(name) = @lists[name]&.to_a
        def list_names = @lists.keys
        def variables_now = @vars

        def exec_list_push(node)
          list = list_for(node.name)
          raise ProgramError, Faults.list_full(node.name, list.capacity) if list.full?

          list.push(eval_value(node.value))
        end

        def exec_list_drop(node)
          list = list_for(node.name)
          from = node.from # :front (a shift) or :back (a pop)
          raise ProgramError, Faults.list_empty(node.name, from) if list.empty?

          from == :front ? list.shift : list.pop
        end

        def exec_list_set(node)
          list = list_for(node.name)
          index = eval_value(node.index)
          check_list_index!(list, node.name, index)
          list.set(index, eval_value(node.value))
        end

        # The same as a list_set at each index in turn, so an index outside the list is the same
        # error — said once, before anything is written.
        def exec_list_fill(node)
          count = eval_value(node.count)
          return unless count.positive?

          list = list_for(node.name)
          from = eval_value(node.from)
          [from, from + count - 1].each { |index| check_list_index!(list, node.name, index) }
          value = eval_value(node.value)
          count.times { |i| list.set(from + i, value) }
        end

        # Every item of the list written into the byte list +into+, lowest byte first, as a
        # list_set of each byte would write it, one after another: a run reaching outside +into+
        # writes the bytes before the first slot outside it and stops the game there, with the
        # same error, as the loop the step stands for does (IR::ListPacking.loops_for).
        def exec_list_pack(node)
          items = list_for(node.name).to_a
          bytes = ListPacking::WIDTH_BYTES.fetch(node.width)
          into = list_for(node.into)
          at = eval_value(node.at)
          items.each_with_index do |item, i|
            @vars[node.index] = i
            bytes.times do |b|
              index = at + (i * bytes) + b
              check_list_index!(into, node.into, index)
              into.set(index, Int32.shift_right(item, 8 * b))
            end
          end
          @vars[node.index] = 0
        end

        # The list made to hold the run of the table from +at+, held so the whole run is inside
        # the table — the same start the console copies from. Each entry is kept the way the
        # list keeps an item, so a byte the table reads as 200 reads back as -56, as the bytes
        # copied on the console do.
        def exec_list_copy(node)
          values = @tables.fetch(node.table).values
          refuse_table_not_loaded!(node.table) unless @table_set_of.empty?
          start = eval_value(node.at).clamp(0, values.length - node.count)
          list_for(node.name).replace(values[start, node.count])
        end

        # Every item put in order by the number +by+ holds at it, the smallest first (the biggest
        # with +descending+). Level items keep the order they were in: each is ordered by its
        # number and then by where it stood, so no two items are ever level. Every item is checked
        # to be a place in +by+ before anything moves, as reading +by+ there would be.
        #
        # With +shown+, every item whose value there is not 1 goes behind every item whose value is,
        # in the order they stood, and its number is not read; the items showing are ordered as
        # above behind them. One that shows again so comes in at the back of the items level with it.
        def exec_list_sort(node)
          return node.children.each { |child| exec(child) } if node.by.nil? # the items alone: the insertion sort that means it

          list = list_for(node.name)
          keys = list_for(node.by)
          items = list.to_a
          items.each { |item| check_list_index!(keys, node.by, item) }
          direction = node.descending ? -1 : 1
          shown = node.shown&.map { |value| eval_value(value) == 1 }
          placed = items.each_with_index.sort_by do |item, at|
            next [0, 0, at] if shown && !shown.fetch(item)

            [1, direction * keys.get(item), at]
          end
          list.replace(placed.map(&:first))
        end

        def value_of_list_get(node)
          list = list_for(node.name)
          index = eval_value(node.index)
          check_list_index!(list, node.name, index)
          list.get(index)
        end

        # Read table[index] from a ROM table. An out-of-range index is made safe the
        # same way the GBA lowering does it, so the two backends agree: a power-of-two
        # table wraps the index, any other size clamps it to the ends — the read always
        # lands on a real element. The value comes back exactly as authored (the table's
        # signedness only decides how the console stores/sign-extends it).
        def value_of_table_get(node)
          table = @tables.fetch(node.name) do
            raise ProgramError, "reference to undefined table #{node.name.inspect}"
          end
          refuse_table_not_loaded!(node.name) unless @table_set_of.empty?
          values = table.values
          Int32.wrap(values[safe_table_index(eval_value(node.index), values.length)])
        end

        # Clamp/wrap an index into a table's bounds (the shared out-of-range rule).
        def safe_table_index(index, count)
          if count.positive? && (count & (count - 1)).zero?
            index & (count - 1) # power of two: wrap, like an angle
          else
            index.clamp(0, count - 1)
          end
        end

        def check_list_index!(list, name, index)
          return if list.index?(index)

          raise ListIndexError, Faults.index_out_of_range(name, index, list.length)
        end

        # What each kind of value comes to, one method per kind, called by name in #value_by_kind —
        # the value half of STATEMENT_KINDS.
        VALUE_KINDS = %i[
          int var_ref neg bit_not absolute clamped binop mul_fix div_fix shift_right held pressed pulled
          players_connected local_player chance pixels_overlap data_byte table_get list_get list_len
          save_read save_sum timer_ticks clock
        ].freeze

        # A value, by its kind.
        def value_by_kind(node)
          case node.kind
          when :int then value_of_int(node)
          when :var_ref then value_of_var_ref(node)
          when :neg then value_of_neg(node)
          when :bit_not then value_of_bit_not(node)
          when :absolute then value_of_absolute(node)
          when :clamped then value_of_clamped(node)
          when :binop then value_of_binop(node)
          when :mul_fix then value_of_mul_fix(node)
          when :div_fix then value_of_div_fix(node)
          when :shift_right then value_of_shift_right(node)
          when :held then value_of_held(node)
          when :pressed then value_of_pressed(node)
          when :pulled then value_of_pulled(node)
          when :players_connected then value_of_players_connected(node)
          when :local_player then value_of_local_player(node)
          when :chance then value_of_chance(node)
          when :pixels_overlap then value_of_pixels_overlap(node)
          when :data_byte then value_of_data_byte(node)
          when :table_get then value_of_table_get(node)
          when :list_get then value_of_list_get(node)
          when :list_len then value_of_list_len(node)
          when :save_read then value_of_save_read(node)
          when :save_sum then value_of_save_sum(node)
          when :timer_ticks then value_of_timer_ticks(node)
          when :clock then value_of_clock(node)
          else
            refuse_hardware_only_value!(node)
            raise ProgramError, "not a value node: #{node.kind.inspect}"
          end
        end

        # A hardware-only value (reading the live scanline) has no meaning off the
        # console — the interpreter has no real timing to report. Refuse it plainly
        # rather than invent a number, the same stance exec takes for hardware-only
        # statements. Which value kinds are hardware-only comes from IR::Portability.
        # Asked only of a kind no arm of #value_by_kind names, which every hardware-only
        # kind is, so a value the interpreter runs never pays for the question.
        def refuse_hardware_only_value!(node)
          return unless Portability.hardware_only?(node.kind)

          raise ProgramError,
                "the reference backend can't evaluate #{node.kind.inspect} — it's a hardware-only value the " \
                "interpreter can't model; it only means something on real hardware"
        end

        # Evaluate an operand to a signed 32-bit integer. Operands are normally
        # value nodes; a bare Integer or Symbol is accepted too for convenience.
        def eval_value(operand)
          case operand
          when Integer then Int32.wrap(operand)
          when Symbol then @vars[operand]
          when Node then value_by_kind(operand)
          else raise ProgramError, "cannot evaluate operand #{operand.inspect}"
          end
        end

        def value_of_int(node)
          Int32.wrap(node.value)
        end

        def value_of_var_ref(node)
          @vars[node.name]
        end

        def value_of_neg(node)
          Int32.neg(eval_value(node.operand))
        end

        def value_of_bit_not(node)
          Int32.bit_not(eval_value(node.operand))
        end

        def value_of_absolute(node)
          v = eval_value(node.operand)
          v.negative? ? Int32.neg(v) : v
        end

        def value_of_clamped(node)
          v = eval_value(node.operand)
          clamp_value(v, eval_value(node.min), eval_value(node.max))
        end

        def value_of_binop(node)
          eval_binop(node.op, eval_value(node.lhs), eval_value(node.rhs))
        end

        def value_of_mul_fix(node)
          Int32.mul_fix(eval_value(node.lhs), eval_value(node.rhs), node.fraction_bits)
        end

        def value_of_div_fix(node)
          Int32.div_fix(eval_value(node.lhs), eval_value(node.rhs), node.fraction_bits)
        end

        def value_of_shift_right(node)
          Int32.shift_right(eval_value(node.operand), node.bits)
        end

        def value_of_held(node)
          flag_int(button_down_among?(@held, node.button, node.player))
        end

        def value_of_pressed(node)
          flag_int(button_down_among?(@pressed, node.button, node.player))
        end

        # How far a button is pulled, in percent. A build for a computer reads a gamepad's triggers
        # part pulled, which a test gives as a part pull (`hold(l2: 40)`); every other button, and
        # every button on a cartridge, whose pad is all or nothing, is FULL_PULL while held.
        def value_of_pulled(node)
          check_button!(node.button)
          if read_program&.for_computer && IR::Buttons::PULLED_BUTTONS.include?(node.button)
            name = IR::Buttons.name_for(node.button, node.player)
            return @pulls.fetch(name) { @held.include?(name) ? IR::Buttons::FULL_PULL : 0 }
          end

          flag_int(button_down_among?(@held, node.button, node.player)) * IR::Buttons::FULL_PULL
        end

        def value_of_players_connected(_node) = @connected

        # Which player the person at this interpreter is: the first, unless a test sets another.
        def value_of_local_player(_node) = @local_player

        # A player is connected from the first time one of their buttons is down, and stays so:
        # the length of the list IR::Buttons.masks hands a computer's runtime each pass.
        def count_connected_players
          @connected = IR::Buttons.masks([*@held, @pulls], @connected).length
        end

        # A chance holds when the random draw lands below the threshold.
        def value_of_chance(node)
          flag_int(eval_value(node.draw) < node.percent)
        end

        def value_of_pixels_overlap(node)
          flag_int(pixels_overlap?(node))
        end

        def value_of_data_byte(node)
          data_byte(node.name, node.index)
        end

        def value_of_list_len(node)
          list_for(node.name).length
        end

        def value_of_timer_ticks(node)
          timer_ticks(node.name)
        end

        # The clock as it reads now: where #clock_at started it, on by every frame the screen has
        # shown. That count moves only between passes, so every reading in one pass is of the same
        # moment, and a minute cannot turn over between reading the minute and the second.
        #
        # A frame is the console's, a little more than a sixtieth of a second, since a clock keeps
        # real seconds and the console's frames are what this counts in; an emulator's clock pinned
        # to a moment moves on the same way, so the two read each second turn over on one frame.
        #
        # A time the game set is kept as how far it is from this clock (see IR::Clock::OFFSET_DAYS),
        # and added on here.
        #
        # A chip that keeps no date, the Color's, reads as set only once the game has set a time
        # on it (IR::Clock.undated_set?).
        def value_of_clock(node)
          days = @vars.fetch(IR::Clock::OFFSET_DAYS, 0)
          seconds = @vars.fetch(IR::Clock::OFFSET_SECONDS, 0)
          now = clock_now
          now &&= now + (days * IR::Clock::SECONDS_A_DAY) + seconds
          set = clock_keeps_date? ? @clock_set : IR::Clock.undated_set?(@clock_set, days, seconds)
          IR::Clock.reading(node.reading, now, set: set)
        end

        # The clock's own time now, before anything the game set is added on; nil for no clock.
        def clock_now
          started = clock_started_at
          return unless started

          moved = IR::Clock.moved_on(started, @screen_frame * @console.frame_seconds)
          clock_keeps_date? ? moved : IR::Clock.undated(moved, started)
        end

        # The moment the clock read at power-on: the one #clock_at named, else where a console whose
        # clock is always there (Console::Description#clock_always_present) starts it, else nil.
        def clock_started_at
          @clock_started || (IR::Clock::UNTOLD_START if @console.clock_always_present)
        end

        # Whether the clock chip is one that keeps the date: the console's own, unless #clock_at
        # was told otherwise.
        def clock_keeps_date?
          return @clock_keeps_date unless @clock_keeps_date.nil?

          @console.clock_keeps_date
        end

        # Setting the clock keeps how far the time set is from the clock's own, to the whole
        # second, in days and the seconds left over — so the readings are the time set straight
        # away, and the part of a second the clock was into carries on as it was, as it does on
        # the console. Worked out with the calendar rather than with the formula the other
        # backends use, so that the two are checked against each other.
        def exec_set_clock(node)
          now = clock_now
          return unless now

          year, month, day, hour, minute, second = [node.year, node.month, node.day, node.hour, node.minute,
                                                    node.second].map { |part| eval_value(part) }
          midnight = Time.utc(year, month, day) - Time.utc(now.year, now.month, now.day)
          days = (midnight / IR::Clock::SECONDS_A_DAY).round
          seconds = (hour * 3600) + (minute * 60) + second - ((now.hour * 3600) + (now.min * 60) + now.sec)
          days, seconds = days + seconds.div(IR::Clock::SECONDS_A_DAY), seconds % IR::Clock::SECONDS_A_DAY
          @vars[IR::Clock::OFFSET_DAYS] = days
          @vars[IR::Clock::OFFSET_SECONDS] = seconds
          @clock_set = true
        end

        # One byte (0..255) of a named embedded blob, read straight from the
        # stored bytes — no addresses here, just an index into the data.
        def data_byte(name, index)
          bytes = @data.fetch(name) do
            raise ProgramError, "reference to undefined data #{name.inspect}"
          end
          bytes.getbyte(index) ||
            raise(ProgramError, "data_byte index #{index} is past the end of #{name.inspect}")
        end

        # How many whole times a timer has overflowed since it started, wrapped at
        # 65536 to match the 16-bit hardware counter. Zero for a timer never started.
        def timer_ticks(name)
          timer = @timers[name]
          Int32.wrap(timer ? whole_overflows(timer) % 65_536 : 0)
        end

        # A button is "held" while it's down. It's "pressed" only on the edge —
        # the first frame it goes down, i.e. down now but up at the last vblank.
        # That edge is what a game uses to fire once per tap instead of every
        # frame the button is held.
        #
        # A press is any button that went down on a frame the screen showed since the last
        # pass took its presses (see #read_buttons), the way the console collects them,
        # and nothing was down before the first frame. So a button held while the power comes
        # on is one press on the first frame, and before any frame has been reached — the
        # setting up above a game loop — nothing is pressed yet.
        def button_down_among?(buttons, button, player)
          check_button!(button) unless button == IR::Buttons::ANY
          IR::Buttons.names_asked(button, player).any? { |name| buttons.include?(name) }
        end

        # The names held among +buttons+, a test's list, which may hold part pulls (IR::Buttons.pulls),
        # kept in @pulls.
        def to_button_set(buttons)
          @pulls = IR::Buttons.pulls(buttons)
          names = IR::Buttons.held_names(buttons)
          [*names, *@pulls.keys].each { |b| check_holdable_button!(b) }
          # Asked as soon as the console is known: at once for a script's frames, and at the run's
          # start for what a test held before it (#size_screen_for).
          IR::Buttons.refuse_keys_without_keyboard!(names, @console) if @console
          Set.new(names)
        end

        # Naming an unknown button is almost always a typo, and one that would
        # silently read as "never held" — so reject it with a friendly error
        # instead of leaving a ghost bug. The vocabulary is the shared IR contract.
        def check_button!(button)
          return button if IR::Buttons.known?(button)

          raise ProgramError,
                "unknown button #{button.inspect} — known buttons are #{IR::Buttons::NAMES.join(', ')}"
        end

        def check_holdable_button!(button)
          return button if IR::Buttons.holdable?(button)

          raise ProgramError,
                "unknown button #{button.inspect} — known buttons are #{IR::Buttons::HOLDABLE.join(', ')}"
        end

        def resolve_color(color)
          Graphics::Color.resolve(color)
        end
      end
    end
  end
end
