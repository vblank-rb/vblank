# frozen_string_literal: true

require "tmpdir"

module VBlank
  module Diagnostics
    # Measures a built ROM's real per-frame cost on the emulator — the "analyze" half of
    # the cost tooling, opposite the static estimate in {IR::CostModel}. It runs the ROM
    # and reads how many of a frame's ~228 scanlines a frame actually burns, which is the
    # measured number the static estimate can only guess at. The reading is the frame's
    # wall-clock work — the CPU executing plus the stall while a DMA engine copies — so a
    # DMA-heavy frame reads its true cost, not just the CPU part.
    #
    # A game costs what the player makes it cost, and that is what shapes this file. A game
    # standing still can be the cheapest frame it ever draws — examples/raycaster.rb read
    # 225 of 228 doing nothing and 228 the moment the view turned, because turning brings
    # nearer walls and taller columns into view. So the profiler does not read one frame
    # doing nothing. It holds each button the game reads, in turn, and then all of them at
    # once, reads every frame over a window, and reports the worst frame it found and what
    # was held to find it.
    #
    # All at once is the one that finds the worst frame. A game tests its buttons one after
    # another, and each test guards work of its own, so a frame with two buttons down runs
    # both bodies. Holding them singly finds the dearest single body, which is not the worst
    # frame — see #key_combinations for what that was costing.
    #
    # An Advance cartridge's alone. It reads what the Advance's build and hardware keep, and only
    # Cartridge::ROM and the Advance's Profiler reach it; a Color cartridge's profile is GBCProfiler's.
    module Analyzer
      module_function

      # A full frame is 228 scanlines; work past that can't finish before the next frame,
      # so the frame rate drops. The measurement cannot count past a frame's worth, though,
      # so as it nears that ceiling it stops being an exact number.
      FRAME_SCANLINES = 228
      # At or above this the reading is no longer an exact count. That is a fact about the
      # MEASUREMENT and shows nothing yet about whether the program fits — a frame can very
      # nearly fill and still meet every one. It means "go and count the frames instead".
      SATURATED = 200
      SETTLE = 8            # Frames to run before reading, so the game reaches steady state
      WINDOW = 30           # Frames read per attempt; the worst is its cost and the middle its typical
      FPS_WINDOW = 90       # Emulated frames to count game frames over, for a saturated scene's real rate

      # The op kinds that read a button, so the profiler can ask a program which buttons it
      # cares about instead of holding all ten.
      INPUT_KINDS = %i[held pressed pulled].freeze

      # +scanlines+ is the measured per-frame wall-clock cost (CPU plus DMA-stall) of the
      # worst frame found; +fps+ is the counted game frame rate, measured only when the
      # scanline reading saturates, because that is the only time it is needed. It settles
      # what the reading cannot: 60 means every pass met its frame. +keys+ is what was held
      # to find that frame — empty when the game is at its worst doing nothing.
      #
      # +per_pass+ is what a whole pass of the game loop cost, and it is the only reading that
      # keeps meaning something once a game is over budget. A video frame holds 228 scanlines and
      # no more, so a pass that overruns spreads itself across two of them and each reads a full
      # frame: the per-frame number stops at the ceiling and stays there however far past it the
      # game goes. Counting the work over a window and dividing by the passes in that window has
      # no ceiling — a game taking two frames a pass reads about 456, one taking four reads about
      # 912. Measured only when the per-frame reading saturates, since below that a pass is a
      # frame and the two numbers are the same. See #measure_passes.
      # +tearing+ is what the display really showed, on the one screen where that can be
      # asked: how many rows went up before the game had finished them (see {Tearing}). It is
      # the one verdict the report could never check, only estimate.
      #
      # +typical+ is the middle frame of the same window, and it answers a different question
      # from +scanlines+. A game whose frame is the same every time has one answer and both
      # numbers give it. A game with work that only happens sometimes — a per-pixel collision
      # that walks only when two sprites really touch — has two, and they are far apart:
      # measured on examples/pacman.rb, a typical frame costs 2.48 and the worst of a hundred
      # and fifty costs 4.11, with the dear ones happening twice. The model prices both
      # questions too (what every frame pays, and what the worst one does), so having both
      # measured is what lets each be held against the estimate that means the same thing.
      Result = Data.define(:scanlines, :typical, :fps, :keys, :per_pass, :tearing) do
        def initialize(scanlines:, typical: nil, fps: nil, keys: [], per_pass: nil,
                       tearing: Tearing::Reading.none)
          super
        end

        def saturated?
          scanlines >= SATURATED
        end

        def percent
          (scanlines * 100.0 / FRAME_SCANLINES).round
        end

        def held?
          !keys.empty?
        end

        # The reading as the plain hash the cost report folds in, so the report stays free of
        # this module's types. The tearing reading travels as its three numbers for the same
        # reason, and as nothing at all where the screen could not be asked.
        def for_report
          { scanlines: scanlines, typical: typical, fps: fps, saturated: saturated?,
            per_pass: per_pass, keys: keys,
            torn_rows: tearing.rows, torn_from: tearing.first, torn_to: tearing.last }
        end
      end

      # How many scenes to profile by default when the dev names none — enough to cover a
      # normal game, few enough to keep a run quick.
      SCENE_CAP = 10

      # Measure +rom_path+ on the emulator with +keys+ held throughout. Settles the game
      # into steady state, then reads every frame over a window and keeps the worst.
      #
      # The worst is the honest one twice over. A frame that fits reads the same each time,
      # so the peak is simply its steady cost. A frame that overruns splits across two video
      # frames — one reads a full 228 and the next reads only the leftover — so a reading
      # taken at the wrong moment can look cheap when the game is dropping frames. And a
      # game whose work follows the player, or grows on its own, is only expensive some of
      # the time. Returns a {Result} with no fps (that needs the counter run).
      #
      # The same window's middle frame comes back beside it, for the other question — what a
      # frame usually costs rather than what the worst one did. See {Result}.
      def measure(rom_path, keys: [])
        measure_holding(rom_path, Array(keys), {}, nil)
      end

      # Profile a program's scenes. A scene the player only reaches after input is measured
      # by booting straight into it (below), so no button-scripting is needed. Returns a
      # Hash of scene name => {Result}. +only+ narrows to named scenes; nil profiles all,
      # up to SCENE_CAP. A game with no scenes profiles as a whole under the +nil+ key.
      #
      # +options+ are the build options the game was built with ({BuildRecord#build_options}),
      # because the measuring ROMs are built here from the program and have to be built the
      # same way — a differently-built ROM has a frame rate the shipped game does not.
      #
      # +keys+ pins what the player is doing: nil sweeps the buttons the game reads (the
      # default), a list holds exactly those and nothing else.
      def profile(program, options: {}, only: nil, keys: nil)
        dispatch = scenes(program)
        return { nil => measure_program(program, options: options, keys: keys) } unless dispatch

        names = pick_scenes(dispatch[:scenes], only)
        names.to_h do |name|
          value = dispatch[:scenes].fetch(name)
          variant = boot_into(program, dispatch[:selector], value)
          [name, measure_program(variant, options: options, keys: keys,
                                 stays_in: { var: dispatch[:selector], value: value })]
        end
      end

      # A game's scene dispatch, read from its case node: { selector: <var>, scenes:
      # { name => value } }. nil when the game has no scenes (a single game loop).
      def scenes(program)
        node = program.walk.find { |n| n.kind == :case }
        return nil unless node

        map = node.clauses.each_with_object({}) do |(value, func), acc|
          acc[func.to_s.delete_prefix("_scene_").to_sym] = value
        end
        { selector: node.var, scenes: map }
      end

      # The screens of a game on the plain Ruby compiler whose game loop runs them with `update`, where a variable of
      # the game says which is up (`shown.update if showing == number`): { name => [[variable, value], ...] }, what to
      # hold to play each screen on its own. Empty where no screen is run so.
      #
      # Each `update` is built as `set up = N` and a `case` on `up` of that one screen, under the `if`s that test the
      # variable picking it. The tests are read off that: each `variable == number` above the run is a word to hold. A
      # variable the game keeps a copy of at the start of a pass (`showing = now`) is held where it is copied from,
      # since the copy is written again as the pass starts. A screen run under any other kind of test is left out,
      # and is measured by no one: nothing says what to hold.
      def compiled_scene_holds(program)
        copied_from = {}
        program.walk.each do |node|
          next unless node.kind == :set && node.value.kind == :var_ref

          (copied_from[node.var] ||= []) << node.value.name
        end
        holds = {}
        each_screen_run(program, []) do |name, guards|
          words = guards.map { |variable, value| [single_source(variable, copied_from), value] }
          holds[name] = words if !words.empty? && !holds.key?(name)
        end
        holds
      end

      # Yields the name of each screen run in +node+'s statements, and the `variable == number` tests it is under.
      # +guards+ are the tests above +node+.
      def each_screen_run(node, guards, &)
        node.children.each_with_index do |child, at|
          if child.kind == :case && child.clauses.size == 1 && set_before_as_selector?(node.children, at, child)
            yield child.clauses.first.last.to_s.delete_prefix("_scene_").to_sym, guards
          end
          inner = child.kind == :if ? guards + [equality_guard(child.cond)].compact : guards
          each_screen_run(child, inner, &)
        end
      end

      # Is the statement before +at+ in +siblings+ the `set` of +run+'s selector to the number +run+ runs?
      def set_before_as_selector?(siblings, at, run)
        before = at.positive? && siblings[at - 1]
        before && before.kind == :set && before.var == run.var && before.value.kind == :int &&
          before.value.value == run.clauses.first.first
      end

      # [variable, number] where +test+ is `variable == number` (either way round), else nil.
      def equality_guard(test)
        return nil unless test.kind == :binop && test.op == :==

        pair = [test.lhs, test.rhs]
        variable = pair.find { |side| side.kind == :var_ref }
        number = pair.find { |side| side.kind == :int }
        variable && number && [variable.name, number.value]
      end

      # +variable+, followed back through the copies of one variable the game makes of another, to the one copied
      # from when each is copied from one place only.
      def single_source(variable, copied_from)
        seen = []
        while copied_from[variable]&.uniq&.size == 1 && !seen.include?(variable)
          seen << variable
          variable = copied_from.fetch(variable).first
        end
        variable
      end

      # The scenes to profile: the named ones (raising on an unknown name), or all up to
      # the cap when none are named.
      def pick_scenes(scene_map, only)
        return scene_map.keys.first(SCENE_CAP) unless only

        unknown = only.map(&:to_sym) - scene_map.keys
        unless unknown.empty?
          raise ArgumentError, "no scene named #{unknown.first}. This game's scenes are: #{scene_map.keys.join(', ')}."
        end
        only.map(&:to_sym)
      end

      # A fresh copy of +program+ that boots straight into a scene, by overriding the
      # selector variable's boot value. The scene dispatch reads that variable each frame,
      # so the game starts in the chosen scene. Not the shipped ROM — a throwaway for
      # measuring.
      #
      # The whole game is present and every variable starts at its declared default, but
      # state a scene would normally get from the transition into it (a level loaded, a
      # score set, enemies spawned by another scene) is not set — the scene runs on its
      # boot defaults. So this measures a scene's baseline cost; a scene whose cost depends
      # on that state needs a setup step (a future feature). Top-level boot setup, done
      # before the game loop rather than inside a scene, does run.
      #
      # Overrides the last boot-time set of the selector, so a game that sets it more than
      # once at start still ends up in the chosen scene.
      # Answers a copy: this rewrites where the game starts, and measuring one scene must not
      # leave the caller's program booting into it — least of all when the next scene is about
      # to be measured from the same tree.
      def boot_into(program, selector, value)
        booted = program.copy
        init = booted.children.select { |node| node.kind == :set && node.var == selector }.last
        unless init
          raise ArgumentError,
                "cannot boot into a scene: this game never sets its scene variable #{selector.inspect} at " \
                "start. Declare it with `var #{selector.inspect}, 0` before the game loop."
        end
        init.value = IR::Build.int(value)
        booted
      end

      # Measure a program and report its worst frame — the reading a player would actually
      # meet. Each attempt (nothing held, then each button the game reads) gets its own
      # windowed reading; the dearest one wins and carries the buttons that produced it.
      #
      # A reading well clear of the ceiling is exact and that is the end of it; one near the
      # ceiling is not, so the winning attempt is run again with a hidden per-frame counter
      # and its frames are counted directly. That count is what decides whether it fits —
      # it can just as well come back at the full rate.
      #
      # +stays_in+ is the scene this reading is about ({ var:, value: }): a held button that
      # moves the game out of that scene measured a different scene, so that attempt is
      # thrown away rather than reported under the wrong name. Buttons the caller pinned are
      # held as asked and never thrown away — that is what pinning them means.
      def measure_program(program, options: {}, keys: nil, stays_in: nil)
        measuring = build_for_measuring(program, options)
        pinned = keys ? Array(keys).map(&:to_sym) : nil
        attempts = pinned ? [pinned] : key_combinations(program)
        # Only a screen with one framebuffer can be asked whether it tore — see {Tearing}.
        tearing = Tearing.measurable?(program)
        worst = in_temp_rom(measuring[:rom]) do |path|
          readings = attempts.filter_map do |held|
            measure_holding(path, held, measuring[:vars], pinned ? nil : stays_in, tearing: tearing)
          end
          worst_reading(readings)
        end
        return worst unless worst.saturated?

        counted = measure_passes(program, options, keys: worst.keys)
        Result.new(scanlines: worst.scanlines, typical: worst.typical, fps: counted[:fps],
                   per_pass: counted[:per_pass], keys: worst.keys, tearing: worst.tearing)
      end

      # How much dearer a held button has to read before the reading is attributed to it.
      #
      # Two runs of the same program are not bit-identical to a fraction of a scanline: holding
      # a button moves nothing about the work, but it does move where the reading lands. Without
      # a floor, the dearest attempt wins by that sliver and the report says "the worst frame
      # found while holding LEFT" about a button that costs nothing — which is worse than saying
      # nothing, because it points a reader at the wrong thing.
      #
      # Set from the wobble, which is what it has to clear, and not from what a player could
      # feel. Measured on programs that read a button and do nothing with it, over frames from a
      # fraction of a scanline to several: the difference is three cycles, it is the same three
      # however much the frame costs, and it goes the safe way — holding the button reads
      # slightly cheaper, never dearer. So the floor sits a few times above three cycles, which
      # is still far below the smallest real difference anything in the corpus shows.
      #
      # It used to be a quarter of a scanline, chosen as "far below anything a player could
      # feel" — a hundred times the wobble, and a hundred times too big. A quarter of a scanline
      # is more than the whole frame of a game that hands its drawing to the console, so for
      # those the dearer reading was always discarded and the game was scored standing still,
      # against an estimate pricing a frame with its buttons down. What a player can feel is the
      # wrong question here anyway: this picks which of two measurements to keep, and keeping a
      # sliver too many costs nothing while discarding a real frame is a corpus-wide error.
      WORTH_BLAMING = 0.01

      # The reading to report: nothing held unless a button really made it dearer. The
      # buttons-free attempt comes first, so it is the one to beat.
      def worst_reading(readings)
        at_rest = readings.first
        return readings.max_by(&:scanlines) unless at_rest && at_rest.keys.empty?

        dearest = readings.max_by(&:scanlines)
        dearest.scanlines - at_rest.scanlines > WORTH_BLAMING ? dearest : at_rest
      end

      # One windowed reading with +held+ down throughout, or nil when it does not count:
      # the buttons moved the game out of the scene being measured, so the frames read
      # belong to some other scene. Nothing held is always kept — it is the baseline, and
      # a scene that leaves on its own is no worse measured than it was before.
      def measure_holding(path, held, vars, stays_in, tearing: false)
        probe = Emulator.probe(path)
        probe.step(SETTLE, keys: held)
        watch = scene_var_address(vars, stays_in, held)
        frames = []
        torn = Tearing::Reading.none
        WINDOW.times do
          frames << frame_scanlines(probe.frame_cost(keys: held))
          # Each measured frame leaves the probe at the frame boundary with the game halted,
          # which is where the picture it just showed can be held against the picture it had
          # finished drawing. The worst frame of the window is the one to report, the same
          # call the cost reading makes.
          torn = worst_tear(torn, Tearing.read(probe)) if tearing
          return nil if watch && probe.read32(watch) != stays_in[:value]
        end
        Result.new(scanlines: frames.max, typical: median(frames), fps: nil, keys: held, tearing: torn)
      ensure
        probe&.close
      end

      # The middle frame of a window. The MEDIAN rather than the mean, because the thing being
      # kept out is a rare dear frame and a mean would carry a share of it — two collisions in a
      # hundred and fifty move a mean by enough to matter and move a median by nothing.
      def median(frames)
        return nil if frames.empty?

        sorted = frames.sort
        sorted[sorted.length / 2]
      end

      # The worse of two tearing readings: the one that showed more of the picture stale. An
      # unmeasured reading loses to any measured one, so a window that could be read at all
      # reports what it read.
      def worst_tear(a, b)
        return b unless a.measured?
        return a unless b.measured?

        b.rows > a.rows ? b : a
      end

      # What one measured frame cost, from the probe's two clocks — the LARGER of them,
      # because each one is blind to something the other sees and neither can overstate a
      # frame.
      #
      # The wall-clock reading is the frame minus the time the CPU spent asleep, so it counts
      # the stall while a DMA engine copies, which the CPU-executing count cannot see. But it
      # is measured by summing the sleeps, and a program the hardware wakes over and over —
      # one bending a background is woken 228 times a frame — has its waking time counted
      # into a sleep and comes out below the cycles it demonstrably executed. Bending
      # examples/lake.rb reads 29 that way against 38 executed.
      #
      # So take whichever is higher. A DMA-heavy frame reads its stall; an interrupt-heavy one
      # reads its CPU; an ordinary one reads the same either way.
      def frame_scanlines(cost)
        [cost.active_scanlines, cost.busy_scanlines].max
      end

      # Where to watch for the game leaving the scene being measured: the address of the
      # scene variable the dispatch tests each frame. nil when there is nothing to watch —
      # no scene, or no button held that could move it.
      def scene_var_address(vars, stays_in, held)
        return nil if held.empty? || stays_in.nil?

        vars[stays_in[:var]]
      end

      # What to hold, one attempt at a time: nothing, then each button the program reads,
      # then all of them together. The game decides which buttons matter — a game that reads
      # none is measured at rest, and no attempt holds a button the game would ignore.
      #
      # The last attempt is the worst frame, and without it this could not reach one. A game
      # tests its buttons one after another and each test guards its own work, so a frame
      # with two buttons down does both of their bodies. Holding them one at a time finds the
      # dearest single body and stops there — which is not the worst frame, and is not the
      # frame the estimate prices either, since a static count cannot know that a player
      # will not hold two directions at once and charges every guarded body.
      #
      # examples/maze.rb is the plainest case: its frame is four held-direction tests, so
      # holding all four costs about four times holding one, and standing still costs almost
      # nothing at all. Scored against the one-button reading the estimate looked three times
      # too dear and was the worst thing in the corpus; scored against the frame it is
      # actually pricing it is within a tenth, and so are examples/sheet.rb, examples/level.rb
      # and the four tiled ones this was found on.
      #
      # All of them together and not every combination: the guards are independent, so the
      # dearest frame holds everything at once, and that is one more run rather than two to
      # the power of however many buttons the game reads.
      def key_combinations(program)
        buttons = buttons_read(program)
        singly = buttons.map { |button| [button] }
        [[]] + singly + (buttons.length > 1 ? [buttons] : [])
      end

      # The buttons this program reads, in the order it first reads them.
      def buttons_read(program)
        program.walk.filter_map { |node| node.button if INPUT_KINDS.include?(node.kind) }.uniq
      end

      # What a game costs once it is too big for its frame, with +keys+ held throughout — the
      # same buttons the winning reading was taken under, or the count would answer about a
      # different game. Two numbers out of one run, and the second is the one that matters.
      #
      # A hidden counter ticks once per game-loop iteration. Over a window of emulated frames its
      # rise is how many passes the game made, so the frame rate is passes * 60 / window.
      #
      # That rate is coarse by construction, and it is worth being plain about why. A loop waits
      # for the screen, so a pass takes a whole number of frames and the rate can only land on
      # 60, 30, 20, 15. "30" therefore covers everything from one frame of work to two — a game
      # that got a third faster reads exactly the same as one that did not move at all, which is
      # no use to anybody trying to make it faster.
      #
      # So the work is added up too. Each video frame holds 228 scanlines and no more, so a frame
      # reading is capped; the sum over a window is not, and dividing it by the passes in that
      # window gives what one pass really cost. A game taking two frames a pass comes out about
      # 456, one taking four about 912, and the number keeps its meaning however far over budget
      # the game is. Below saturation a pass is a frame and this agrees with the per-frame
      # reading, so it is measured only where it shows something new.
      #
      # Empty when there is no game loop to count.
      # The cartridge measured is the cartridge that ships. The passes used to be counted by
      # adding a variable and an instruction to the loop, which is the worst place to do it: one
      # extra instruction can tip a routine out of the console's quick memory, and what got kept
      # there is half of what this report is for. The emulator counts arrivals at the loop's own
      # first instruction instead, so nothing is added.
      def measure_passes(program, options = {}, keys: [])
        measuring = build_for_measuring(program, options)
        loop_span = measuring[:rom].built&.routines&.[](Cartridge::BuildRecord::FRAME_ROUTINE) or return {}

        in_temp_rom(measuring[:rom]) do |path|
          probe = Emulator.probe(path)
          begin
            probe.watch_arrivals(loop_span.begin)
            probe.step(SETTLE, keys: keys)
            before = probe.arrivals
            # Step the window a frame at a time rather than in one go, so the same run that counts
            # the passes also adds up the work — one emulator run answers both questions, and both
            # answers are then about the same frames rather than about two different runs.
            work = FPS_WINDOW.times.sum { frame_scanlines(probe.frame_cost(keys: keys)) }
            # A difference, so whether a pass is in flight at either end cancels out.
            elapsed = probe.arrivals - before
          ensure
            # Shut before the folder holding the cartridge goes, which Windows refuses while the
            # emulator has the file open.
            probe.close
          end
          next {} unless elapsed.positive?

          { fps: (elapsed * 60.0 / FPS_WINDOW).round(1), per_pass: (work / elapsed).round(1) }
        end
      end

      # The counted frame rate on its own, for a caller that wants only that.
      def measure_fps(program, options = {}, keys: [])
        measure_passes(program, options, keys: keys)[:fps]
      end

      # A measuring ROM and where its variables live. The addresses come from the very
      # backend that built the ROM, so a reading of the scene variable (or the hidden frame
      # counter) is a reading of this ROM's memory and not a guess.
      def build_for_measuring(program, options = {})
        backend = IR::Backends::GBA.new(**options)
        # With its build record, so the run can be told where the game loop is and count the
        # passes it makes without anything being added to the program.
        rom = Cartridge::ROM.assemble(backend.lower(program), title: "PROFILE", built: backend.build_record(program))
        { rom: rom, vars: backend.var_addresses }
      end

      def in_temp_rom(rom)
        Dir.mktmpdir do |dir|
          path = File.join(dir, "profile.gba")
          rom.write(path)
          return yield(path)
        end
      end
    end
  end
end
