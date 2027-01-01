# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # A PlayStation program played in the emulator (HeadlessRun), and then the same buttons, pass for
        # pass, played on the interpreter — stopping at the first pass the two disagree on, about any
        # variable, any list or pool, or any pixel (CartridgeCheck says how).
        #
        # It takes the interpreter's calls, so a test written against Reference.new can be handed one of
        # these instead and play its game on a PlayStation with nothing else changed. The interpreter plays
        # the program on the PlayStation's screen, 320×240, and the two pictures are compared over it.
        #
        # The faces of a place are the chip's. The PlayStation's graphics chip fills them, by rules of its
        # own (Runtime::Faces says why), so the interpreter is told to fill each face the way the chip
        # does: the triangles the runtime sends for it (FacePieces) drawn by the chip's rules
        # (PolygonFill). Everything the place's drawing works out — turning, cutting at
        # the near limit, where each corner lands, `screen_spot` — is still the interpreter's own, and the
        # whole picture is still compared, every pixel with none let off.
        #
        # A `draw_place` line the maths chip's loop draws is the one thing drawn whole by the
        # console's rules in Ruby: the statements under it run as ever but for the calls that draw
        # faces, and PlaceFaces draws them (Reference#draw_places_with). `screen_spot` stays the
        # interpreter's.
        #
        # So is the mix of a see-through layer. The chip mixes in five bits a channel (SemiTransparency), and
        # the interpreter widens to eight first, so the interpreter is told to mix the chip's way: which pixels
        # are mixed, with what, at which shares, stays its own.
        class CheckedRun < HeadlessRun
          include CartridgeCheck
          include UnendedPassCheck
          include SharedPlaces::Compared

          # Besides a pool walk's own, the two variables a walk of a list of faces writes, the
          # face and how far along the list it is, for a line the maths chip's loop draws: the
          # loop reads the list itself and writes neither, while the interpreter runs the walk
          # round its drawer's one call. No game can name either, and each walk writes both
          # before it reads them.
          #
          # And the variables a run's ordering statements set, for the PlayStation orders a run with
          # a routine of its own (Runtime::PlaceOrder), which keeps those numbers in registers. No
          # game can name one, and what the ordering gives, each shape's group and the order they
          # are drawn in, is held to the statements' own by its test. The number of the shape being
          # drawn is compared: the drawing writes it after the ordering, on both sides.
          def self.uncompared_variables(program)
            rules = PlaceFaces.new(program)
            listed = rules.lines.select { |line| line.faces && rules.takes?(line) }
            names = listed.each_with_object(super) do |line, set|
              set << PlaceDrawing.name_of(line.place, :face) << PlaceDrawing.name_of(line.place, :listed)
            end
            names.merge(ordering_variables(program))
          end

          def self.ordering_variables(program)
            ordering = program.walk.find { |node| node.kind == :func && node.name == PlaceRun.order_routine }
            return [] unless ordering

            written = ordering.walk.filter_map do |node|
              case node.kind
              when :set, :add then node.var
              when :repeat then node.index
              end
            end
            written - [PlaceRun.name_of(:thing)]
          end
          private_class_method :ordering_variables

          def initialize(save: SaveImage.new)
            super
            @polygon_fill = PolygonFill.new
            @faces = FacesByChip.new(@polygon_fill)
            @columns = ColumnsByChip.new(PolygonFill.new, ColumnShapes)
          end

          # The faces drawn on the interpreter's side with +polygon_fill+ (a PS1::PolygonFill) in
          # place of the chip's own rules, cut to +clip_box+ as the program was told to cut them: a
          # test hands it a model with a rule wrong, to show the check catches one, or a box its
          # program was built with. Returns self.
          def use_polygon_fill(polygon_fill, clip_box: FacePieces::SCREEN_BOX)
            @polygon_fill = polygon_fill
            @faces = FacesByChip.new(polygon_fill, clip_box: clip_box)
            @columns = ColumnsByChip.new(polygon_fill, ColumnShapes)
            self
          end

          # Colour faces fading into fog on the interpreter's side by +model+ (a PS1::FaceFog), a
          # wrong one showing the run catches it. Returns self.
          def use_fog_model(model)
            @fog_model = model
            @faces = FacesByChip.new(@polygon_fill, fog: model)
            self
          end

          # Stretched columns drawn on the interpreter's side as the shapes +shapes+ gives, in place
          # of ColumnShapes: a wrong one shows the run catches it.
          def use_column_shapes(shapes)
            @columns = ColumnsByChip.new(PolygonFill.new, shapes)
            self
          end

          # Play +program+ on the interpreter's side in place of the one the cartridge is built
          # from: a test hands it the game with one line wrong, to show the check catches it.
          # Returns self.
          def use_program_for_interpreter(program)
            @interpreter_program = program
            self
          end

          private

          def play_on_interpreter(program, ...) = super(@interpreter_program || program, ...)

          def after_interpreter_run(interpreter)
            @interpreter_rounds = interpreter.sound_rounds
            super
          end

          # The two logs of sounds as they are held to each other. In a pass that reads a level,
          # the blanks of the read go by before the pass asks for the sounds after it, so a looped
          # sound that comes round in them is logged ahead of those; the interpreter runs the
          # whole pass before its frames, and logs it behind them. In such a pass alone the entries
          # of sounds that came round are put first on both sides, as many of each as the
          # interpreter's came round; the sounds the game asked for stay in their order.
          def logs_compared
            want = @interpreter_sounds.dup
            got = audio_played.dup
            @passes_reading_levels.each_key do |pass|
              start = pass > 1 ? moments[pass - 2]&.sounds : 0
              finish = moments[pass - 1]&.sounds
              next unless start && finish

              came_round = @interpreter_rounds.select { |at| at >= start && at < finish }
                                              .map { |at| @interpreter_sounds[at] }.tally
              [want, got].each { |log| put_rounds_first(log, start...finish, came_round) }
            end
            [want, got]
          end

          # In +range+ of +log+, the first of each entry as many as +came_round+ counts, moved to
          # the front of the range. Entries alike cannot be told apart, and need not be.
          def put_rounds_first(log, range, came_round)
            left = came_round.dup
            rounds, asked = log[range].to_a.partition do |entry|
              next false unless left.fetch(entry, 0).positive?

              left[entry] -= 1
              true
            end
            log[range] = rounds + asked unless rounds.empty?
          end

          def start_run(program)
            super
            @level_loaded = 0
            @passes_reading_levels = {} # each pass that read a level
            @started_at_blanks = {} # a pass -> the sounds started by each blank it ran on through
            @voices_reading_other_bytes = {} # a place -> [the frame, the recording] it was first seen at
            @other_bytes_difference = nil
          end

          def play_frame
            super
            return unless @places.code.key?(Runtime::Levels::LOADED)

            note_sounds_by_blank
            note_voices_reading_other_bytes
          end

          # How many of its own sounds the game had started by this blank of the pass running, and
          # whether the pass has read a level, which the runtime names as the read starts
          # (Runtime::Levels). A pass's first blank here is the one that ended the wait before it.
          # The sound log's count would not do: a looped sound coming round during a read is
          # logged too.
          def note_sounds_by_blank
            if @places.runtime.key?(Runtime::Recordings::TICKETS)
              (@started_at_blanks[passes + 1] ||= []) << read32(runtime_place(Runtime::Recordings::TICKETS))
            end
            loaded = read32(@places.code.fetch(Runtime::Levels::LOADED))
            return if loaded == @level_loaded

            @level_loaded = loaded
            @passes_reading_levels[passes + 1] = true
          end

          # Each voice that holds a recording reads that recording's bytes. A level's recordings
          # written over one still sounding would sound wrong while the log and the chip's registers
          # stay right. A frame can end between a place being taken and its voice being told where
          # to start, so a voice counts at the second frame running.
          def note_voices_reading_other_bytes
            memory = @places.sound_voicing&.memory
            return if @other_bytes_difference || !memory&.level_base

            seen = @voices_reading_other_bytes
            @voices_reading_other_bytes = {}
            held_voices.each do |voice|
              next if voice.blocks.empty? || voice.blocks.any? { |bytes| sound_ram.byteslice(voice.start, bytes.bytesize) == bytes }

              first = seen[voice.place]
              @voices_reading_other_bytes[voice.place] = [@frames_played, voice.recording]
              next unless first&.last == voice.recording

              @other_bytes_difference = "frame #{first.first}: the voice that holds #{voice.recording.inspect} starts at " \
                                        "byte #{voice.start} of sound memory, which holds something else"
            end
          end

          # A place that holds a recording: its name, the byte of sound memory its voice starts at,
          # and the bytes that recording can be kept as.
          HeldVoice = Data.define(:place, :recording, :start, :blocks)

          def held_voices
            memory = @places.sound_voicing.memory
            places_now.each_with_index.filter_map do |held, place|
              next if held.recording.zero?

              name = @places.recording_names.fetch(held.recording - 1)
              register = SPUWrites.register(Runtime::Recordings::FIRST_VOICE + place, Console::PS1Hardware::SPU_START)
              HeldVoice.new(place: place, recording: name, start: spu_registers.fetch(register) * 8,
                            blocks: memory.recording_blocks(name))
            end
          end

          # The drawer of the lines the maths chip's loop draws, made from the program, its
          # pictures kept with a border or not as the build kept them.
          def build_before_playing(program)
            super
            borders = !@built_for.equal?(program) || @rom.built.picture_borders
            @place_faces = PlaceFaces.new(program, polygon_fill: @polygon_fill, borders: borders,
                                                   fog: @fog_model || FaceFog.new)
            names = @place_faces.bordered_pictures
            bordered = program.walk.select { |node| node.kind == :bitmap && names.include?(node.name) }
            @faces.bordered_pixels = bordered.map(&:pixels)
          end

          # The faces filled the chip's way, and a see-through layer mixed the chip's way, besides
          # the frames setting up took (CartridgeCheck). And for a game on a driver's timer, the
          # sound played on to where the console is read at the end
          # (HeadlessRun#read_end_of_timer_run).
          def prepare_interpreter(interpreter)
            super
            start_recordings_late_after_reads(interpreter)
            interpreter.draw_places_with(@place_faces)
            interpreter.fill_faces_with(@faces)
            interpreter.fill_columns_with(@columns)
            interpreter.mix_see_through_with(SemiTransparency)
            interpreter.play_sound_through_stopped_pass(@stopped_pass_frames) if @stopped_pass_frames
            calls = call_moments
            interpreter.move_sound_calls(calls) unless calls.empty?
          end

          # In a pass that reads a level, a recording asked for after the read starts frames into
          # the pass, on the console. The interpreter runs the pass before its frames, so it is told
          # to start it as many blanks late as had gone by before the program started it.
          def start_recordings_late_after_reads(interpreter)
            return if @passes_reading_levels.empty?

            interpreter.start_recordings_late do |pass, sound|
              next unless @passes_reading_levels.key?(pass)

              [@started_at_blanks.fetch(pass, []).drop(1).count { |started| started < sound }, frames_took(pass) - 1].min
            end
          end

          # A call stamped on a line the console's clock does not bear out is reported ahead of what
          # follows from it, since the interpreter is played to the stamp.
          def late_moments_difference = @call_stamp_difference || super

          # The moment each request with `now: true` on the timer was made at, in the order
          # made and in the interpreter's frames: the start of the line the program stamped, which
          # is the call's own. Nil for one made before the timer's clock started, which the
          # interpreter makes at the blank that starts its pass, as the program does. A stamp the
          # console's clock does not bear out is kept to fail the run with
          # (#call_stamp_difference).
          def call_moments
            @call_stamp_difference = @unstamped_calls = nil
            clock = sound_clock or return []
            entries = clock.arrivals.select { |arrival| arrival.kind == :calling }
            stamps = clock.arrivals.select { |arrival| arrival.kind == :called }
            reads = clock.arrivals.select { |arrival| %i[count_reading count_read].include?(arrival.kind) }
            started = clock.arrivals.find { |arrival| arrival.kind == :clock_starts }
            nought = WakeOrder.new(clock.arrivals).clock_nought_blank
            unless entries.size == stamps.size
              @unstamped_calls = "#{entries.size} requests made this frame, of which #{stamps.size} were stamped"
            end
            return entries.map { nil } unless started && nought

            lines = LineClock.new(clock.raises, started.cycle)
            entries.zip(stamps).map.with_index(1) do |(entry, stamp), number|
              next nil unless stamp && entry.cycle >= started.cycle

              read = reads.select { |arrival| arrival.cycle.between?(entry.cycle, stamp.cycle) }
              call_moment(stamped_call_line(lines, read, stamp, number, nought), nought)
            end
          end

          # The line since the nought that call +number+ was on, as the program stamped it: the row
          # it stored is the call's own line, counted from the blank it stored beside it. +read+ is
          # the two arrivals either side of the program's read of the line counter, so the line must
          # be the one the clock was in then.
          def stamped_call_line(lines, read, stamp, number, nought_blank)
            row, blank = stamp.words
            line = ((blank - nought_blank) * LineClock::LINES_A_FRAME) + row
            read_between = read.map { |arrival| lines.line_at(arrival.cycle) }
            unless read.size == 2 && line.between?(*read_between)
              @call_stamp_difference ||= "request #{number} made this frame was stamped as made on line #{line} of the clock, " \
                                         "which was on line #{read_between.uniq.join(' or ')} as it was read"
            end
            line
          end

          def call_moment(line, nought_blank) = line ? nought_blank + Rational(line, LineClock::LINES_A_FRAME) : nil

          # The recordings sounding at a moment, each with its level and its loudness, as both
          # sides keep them (HeadlessRun.sounding_voices).
          def sounding_levels(run) = HeadlessRun.sounding_voices(run)

          # The sound log and the sound chip itself, past the moments: every entry of the log, and the first
          # time the game was found waiting with a register of the chip holding something other than what
          # the interpreter's log says it must, as far as the entries the program had logged then
          # (SPUWrites.after). The log agreeing is not enough: a write dropped on the way or sent to the wrong
          # register would leave the log right and the sound wrong.
          def further_difference(_program, _before)
            return @other_bytes_difference if @other_bytes_difference

            unless @stopped_pass_frames
              return self.class.sounds_difference(*logs_compared) || unended_pass_difference ||
                     wake_moments_difference || spu_difference || @unstamped_calls
            end

            # How far to play on, then up to where the run ends, then each wake, then every entry
            # at the moment the console is read, to which the interpreter has been played on.
            blank_count_difference || self.class.sounds_difference(@interpreter_sounds.take(audio_played.size), audio_played) || wake_moments_difference ||
              self.class.sounds_difference(@interpreter_sounds, in_interpreter_words(audio_as_logged + unended_own_sounds)) ||
              spu_difference || @unstamped_calls
          end

          # The length of the stopped pass comes from the program's own count of blanks, so a count
          # that lost or gained one would play the interpreter to the wrong moment. It is held to
          # the blank interrupts the emulator saw run.
          def blank_count_difference
            came = WakeOrder.new(sound_clock.arrivals).last_blank
            return if came == @blanks_counted

            "the end of the run: the program counted #{@blanks_counted} blanks and #{came} blank interrupts ran"
          end

          # An interpreter played on past the end of the run has logged more than the run's own log
          # holds, so the end's count of entries is not compared here. #further_difference compares
          # every entry of both as they stand at that moment.
          def moments_difference(interpreted)
            return super unless @stopped_pass_frames

            logged = moments.last.sounds
            super(interpreted.map { |moment| moment.frame == :end ? moment.with(sounds: logged) : moment })
          end

          # Each wake of the interpreter's timer held to the order the program's routines were
          # reached in (WakeOrder), whether it logged an entry or not: entered by the first look at
          # the wake clock at or after its line, with the blanks before its frame served, and every
          # entry the interpreter's wake made is made while the program's wake of that number runs.
          # The wakes asked of the program are those before the blank ending the pass it is held at,
          # where the interpreter is played on to that. Otherwise they are those before the last
          # blank it came to, less one frame, and before where the interpreter's run ends.
          def wake_moments_difference
            clock = sound_clock or return nil
            order = WakeOrder.new(clock.arrivals)
            nought = order.clock_nought_blank or return nil
            timeline = @interpreter_timeline or return nil
            frames = if @stopped_pass_frames
                       frames_through_last_pass + @stopped_pass_frames
                     else
                       [order.last_blank - 1, frames_through_last_pass].min
                     end
            ran_to = frames * @interpreter_frame
            wakes = (1..timeline.wakes_before(ran_to)).to_h { |number| [number, wake_at(timeline.timer_wake(number), nought)] }
            order.wake_order_difference(wakes) || console_clock_wake_difference(clock, nought, wakes) ||
              wake_entries_difference(order, wakes.keys) || wake_key_writes_difference(clock, order, wakes.keys)
          end

          # The voices a wake's entries start and let go, started and let go by writes to the sound
          # chip made inside that wake and not later (WakeMoments).
          def wake_key_writes_difference(clock, order, numbers)
            voicing = rom.built.sound_voicing or return nil
            meant = SPUWrites.each_entry_writes(audio_as_logged, voicing).to_a
            by_wake = numbers.to_h do |number|
              [number, order.entry_ordinals(number).filter_map { |ordinal| meant[ordinal] }.flat_map { |_, writes| writes }]
            end
            started = clock.arrivals.find { |arrival| arrival.kind == :clock_starts }
            moments = WakeMoments.new(clock.arrivals, LineClock.new(clock.raises, started.cycle), clock.raises, order.clock_nought_blank)
            moments.key_entry_difference(by_wake, clock.spu_writes) ||
              moments.key_on_entry_difference(meant.map(&:last), clock.spu_writes)
          end

          # The wakes held to the console's own lines (LineClock), the blanks left to the wait held
          # to the runtime's rule, and every write that starts or lets go a voice held to a wake or
          # the game stopping its sound (WakeMoments).
          def console_clock_wake_difference(clock, nought_blank, wakes)
            started = clock.arrivals.find { |arrival| arrival.kind == :clock_starts }
            moments = WakeMoments.new(clock.arrivals, LineClock.new(clock.raises, started.cycle), clock.raises, nought_blank)
            moments.deferral_difference || moments.timing_difference(wakes) || moments.key_write_difference(clock.spu_writes)
          end

          # Where +moment+ falls on the wake clock that started at blank +nought_blank+: the first
          # whole line at
          # or after it, and the frame it is in.
          def wake_at(moment, nought_blank)
            exact_line = (moment - (nought_blank * @interpreter_frame)) * WakeOrder::LINES_A_FRAME / @interpreter_frame
            WakeOrder::WakeAt.new(line: exact_line.ceil, frame: nought_blank + exact_line.floor.div(WakeOrder::LINES_A_FRAME),
                                  on_blank: (exact_line % WakeOrder::LINES_A_FRAME).zero?)
          end

          # The first wake whose entries the interpreter logged and the program's wake of the same
          # number did not log, in the same order, no more and no fewer: a wake that logs an entry
          # of its own that the interpreter's wake of its number did not is a sound played in the
          # wrong wake, however alike the whole log is.
          def wake_entries_difference(order, numbers)
            made = in_interpreter_words(audio_as_logged)
            if order.entry_count < made.size
              return "the program logged #{made.size} entries and the emulator saw #{order.entry_count} reach the sound log"
            end

            numbers.each do |number|
              want = @interpreter_timed_sounds.select { |timed| timed.wake&.timer? && timed.wake.number == number }.map(&:entry)
              logged = order.entry_ordinals(number).filter_map { |ordinal| made[ordinal] }
              next if want == logged

              return "wake #{number} of the interpreter logged #{want.inspect}, and the program's wake #{number} logged #{logged.inspect}"
            end
            nil
          end

          # A sentence for each register of a sliding voice that is not what the slide says once the
          # player has run +frames+ frames: a word of it read for each from its note's own. The
          # interpreter logs a slide only as the voice entry's slide, never a pitch a frame, so the
          # voice is held to Audio::PitchSlide itself.
          def sliding_difference(entries, voicing, held, frames, struck_after)
            return [] unless frames

            SPUWrites.sliding_after(entries, voicing).flat_map do |sliding|
              stepped = frames - struck_after.fetch(sliding.entry)
              sliding.registers_after(stepped).filter_map do |register, value|
                got = held.fetch(register)
                next if got == value

                format("register %<register>03Xh holds %<got>04Xh, %<frames>d frames into its slide the voice holds %<value>04Xh",
                       register: register, got: got, frames: stepped, value: value)
              end
            end
          end

          def spu_difference
            voicing = rom.built.sound_voicing or return nil
            # Only as far as the interpreter's log goes: past it, nothing held the program's entries.
            logged_entries = audio_as_logged.take(@interpreter_sounds.size + unheard_entries_dropped)
            stop = SPUWrites.misnamed_stop(logged_entries, voicing)
            return "entry #{stop + 1} of the sound log: the program stopped #{logged_entries[stop][1].inspect}, not the tune playing" if stop

            struck_after = frames_before_entries
            spu_reads.each_with_index do |(logged, registers), i|
              wrong = SPUWrites.after(logged_entries.take(logged), voicing).filter_map do |register, value|
                got = registers.fetch(register)
                format("register %<register>03Xh holds %<got>04Xh, the log says %<value>04Xh", register: register, got: got, value: value) if got != value
              end
              wrong.concat(sliding_difference(logged_entries.take(logged), voicing, registers, frames_at_spu_reads.fetch(i), struck_after))
              next if wrong.empty?

              where = @stopped_pass_frames && i == spu_reads.size - 1 ? "the end of the run" : "the wait at the end of pass #{i + 1}"
              return "#{where}: the sound chip: #{wrong.join(', ')}"
            end
            end_chip_difference(voicing)
          end

          # A sentence for the registers of the game's own sounds of a program that plays on
          # (#end_chip_read) that do not hold what its whole log says once the end is shown.
          def end_chip_difference(voicing)
            read = end_chip_read or return nil
            log = audio_as_logged
            own = [log.find { |entry| entry.first == :enabled }, *read.own].compact
            held = SPUWrites.after(log, voicing)
            wrong = SPUWrites.after(own, voicing).keys.filter_map do |register|
              got = read.registers.fetch(register)
              value = held.fetch(register, got)
              format("register %<register>03Xh holds %<got>04Xh, the log says %<value>04Xh", register: register, got: got, value: value) if got != value
            end
            "the end of the run: the sound chip: #{wrong.join(', ')}" unless wrong.empty?
          end

          # Reference#fill_columns_with's filler: one stretched column as the chip fills the shapes
          # the runtime sends for it (ColumnShapes).
          class ColumnsByChip
            def initialize(polygon_fill, shapes)
              @polygon_fill = polygon_fill
              @shapes = shapes
            end

            # +picture+ drawn on +screen+ (a Reference::Framebuffer): its column +slice+, +height+ rows
            # tall and +width+ wide at (+x+, +top+), each shape held to the rows drawing is held to.
            def fill_column(screen, picture:, pixels:, slice:, x:, top:, height:, width:)
              area = screen.area || [0, 0, screen.width, screen.height]
              drawing_area = [area[0], area[1], area[2] - 1, area[3] - 1]
              rows = ColumnShapes.band_rows(picture.height)
              quads = @shapes.quads(picture_height: picture.height, slice: slice, x: x, top: top, height: height,
                                    width: width, area: area)
              quads.each do |quad|
                band_rows = [rows, picture.height - quad.band].min
                # A corner names a column of a texture in eight bits, so the runtime draws from the
                # piece of the picture the column is in, and names it within that piece.
                piece_left = quad.slice - (quad.slice % ColumnShapes::PIECE_TEXELS)
                corners = quad.corners.map { |x, y, u, v| [x, y, u - piece_left, v] }
                [corners[0, 3], corners[1, 3]].each do |triangle|
                  @polygon_fill.fill(triangle, drawing_area) do |px, py, u, v, _c|
                    row = ColumnShapes.source_row(v, band: quad.band, rows: band_rows, picture_height: picture.height)
                    at = ((row * picture.width) + piece_left + u) * 2
                    color = pixels.getbyte(at) | (pixels.getbyte(at + 1) << 8)
                    screen.set_pixel(px, py, color) unless picture.transparent && color == picture.transparent
                  end
                end
              end
            end
          end

          # Reference#fill_faces_with's filler: one face as the chip fills it.
          class FacesByChip
            def initialize(polygon_fill, clip_box: FacePieces::SCREEN_BOX, fog: FaceFog.new)
              @fog = fog
              @polygon_fill = polygon_fill
              @clip_box = clip_box
              self.bordered_pixels = []
            end

            # The pixels of each picture kept with a border (PlaceFaces#bordered_pictures), told
            # apart by which they are and not by what they hold.
            def bordered_pixels=(pixels)
              @bordered = Set.new.compare_by_identity.merge(pixels)
            end

            # A fogged face of one colour (FaceFog): each corner's amount sent where its place
            # across a picture goes, one face with no perspective, and each triangle blends its
            # corners' colours.
            def fill_fogged(screen, pixels, corners, held, shade, fog)
              from, to, fog_color = fog
              from, to = @fog.ends(from, to)
              face = @fog.face(corners, from, Fog.distance_per_amount(from, to))
              color = pixels.getbyte(0) | (pixels.getbyte(1) << 8)
              triangles = FacePieces.triangles(corners: face, edges: held, spans: Nodes::FillFace::PERSPECTIVE_NONE,
                                               width: 256, height: 256, levels: shade ? shade.level_count : 0, box: @clip_box)
              area = [held[0], held[1], held[2] - 1, held[3] - 1]
              triangles.each do |triangle|
                @polygon_fill.paint_blended(screen, @fog.mixed(triangle.corners, color, fog_color), area)
              end
            end

            # The face the interpreter worked out, painted on +screen+ (a Reference::Framebuffer): its edges
            # held to the area drawing is held to, as the runtime holds them, then each triangle the
            # runtime sends filled inside them. Lit by +shade+ (a Reference::Shade), each triangle is shaded
            # by the chip: each texel multiplied by the colour stepped across it from its corners
            # (PolygonFill.modulated).
            def fill_face(screen, picture:, pixels:, corners:, edges:, spans:, shade:, fog: nil)
              area = screen.area || [0, 0, screen.width, screen.height]
              left, top, right, bottom = edges
              held = [[left, area[0]].max, [top, area[1]].max, [right, area[2]].min, [bottom, area[3]].min]
              return fill_fogged(screen, pixels, corners, held, shade, fog) if fog

              triangles = FacePieces.triangles(corners: corners, edges: held, spans: spans, width: picture.width,
                                               height: picture.height, levels: shade ? shade.level_count : 0,
                                               box: @clip_box, bordered: @bordered.include?(pixels))
              drawing_area = [held[0], held[1], held[2] - 1, held[3] - 1]
              triangles.each do |triangle|
                @polygon_fill.paint(screen, triangle.corners, drawing_area, picture, pixels,
                                    bordered: @bordered.include?(pixels))
              end
            end
          end
        end
      end
    end
  end
end
