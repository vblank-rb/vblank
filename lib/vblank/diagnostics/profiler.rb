# frozen_string_literal: true

require "tmpdir"
require "json"
require "zlib" # a save state carries the checksum of the cartridge it was taken from
require "stringio" # the throwaway first build of a measured one says nothing

module VBlank
  module Diagnostics
    # Where a game's frames actually went, measured by running it.
    #
    # This runs the finished cartridge on the emulator and writes down which instruction the
    # console was executing, over and over, then puts those addresses back against the names of
    # the routines the author wrote. Nothing is predicted and nothing is modelled: the numbers
    # are counts of what happened.
    #
    # The two halves it needs come from different places and neither can supply the other. The
    # emulator knows where the console was and nothing about the program; the build knows where
    # every routine ended up and nothing about what ran. A routine kept in the console's quick
    # memory is why the second half cannot be recovered from the cartridge afterwards — it was
    # copied there when the game booted and runs nowhere near where it sits in the ROM.
    #
    # What is not in any routine gets a line of its own rather than being dropped or shared out.
    # It is mostly the console's own code: the routine it runs to divide, and the sleep at the
    # end of a frame. A profiler that quietly loses a fifth of a frame is worse than one that
    # says which fifth.
    class Profiler
      # How many frames to run before measuring, so a game is past its boot and into its loop.
      # A profile of a title screen is a profile of the wrong thing.
      SETTLE = 20

      # How many frames to measure over. Long enough that a game running at a third of the rate
      # still has plenty of finished frames to count, short enough to stay quick.
      FRAMES = 60

      # One routine's share of the run. +where+ is the memory it ran from, which an author never
      # chose and often wants to know: the same routine is about two and a third times faster in
      # the console's quick memory than in the cartridge.
      #
      # +share+ is its share of the instructions run and +time_share+ its share of the time the
      # console was awake, and the two are told apart because a copy into video memory makes them
      # differ. The console's copy engine stops the processor until the copy is done, so a routine
      # that starts one runs a dozen instructions and can take most of a frame. Counted only by
      # instructions, a scene sending its pictures as it arrives looks free.
      Line = Data.define(:name, :label, :samples, :share, :time_share, :where)

      # How the measured moment was reached. A profile without this is not reproducible: the same
      # cartridge measured on its title screen and measured in its boss fight are different
      # numbers about different code, and nothing in the numbers themselves shows which you have.
      Reached = Data.define(:how, :detail) do
        def to_s
          case how
          when :scene then "held in the #{detail.inspect} scene"
          when :state then "from the saved moment in #{File.basename(detail)}"
          else "as the game boots"
          end
        end

        def to_h = detail ? { how: how.to_s, detail: detail.to_s } : { how: how.to_s }
      end

      # Whether the picture held together, on the frames that were looked at. +looked+ is how
      # many, +torn+ how many of those showed a seam, +worst+ the most rows one of them showed
      # before the game had finished them. nil where the screen cannot tear at all.
      Tear = Data.define(:looked, :torn, :worst) do
        def torn? = torn.positive?
      end

      # How many frames to look at for a tear, and why it is a handful rather than all of them.
      # Reading one costs a bus read per pixel — 38,400 of them — where the profiling itself
      # costs nothing per frame. And a tear is not a rare accident: it is a frame that does more
      # drawing than fits in the gap between frames, so a game that tears tears steadily. A few
      # frames answer it; sixty would only cost sixty times as much to show the same thing.
      TEAR_FRAMES = 6

      # A finished tear-free game keeps two pictures and shows them in turn, and lost drawing
      # shows up as a pixel that alternates between them — so the reading needs the picture on
      # screen after four page swaps running. See {Flicker} for why four, and why at a swap.
      FLICKER_SWAPS = 4

      # How many frames to wait for the next page swap before deciding none is coming. A
      # swap is the end of a pass, and a pass a second long is already a game nobody plays;
      # one whose screen stops swapping (a scene that draws straight to the screen) shows a
      # picture that holds still, which cannot flicker.
      FLICKER_SWAP_WAIT = 60

      # The first pass after power-on: how many breaks between pictures it ran through, each a
      # picture later for the first picture, and how many lines before the next break it ended —
      # below nothing for one that ended a few lines into a break. Both nil for one still running
      # when the measuring stopped, which is said rather than left out: "we did not see it end"
      # must never read as "there was nothing to see".
      FirstPass = Data.define(:missed, :ended_before) do
        def self.of(pass) = pass ? new(missed: pass.missed, ended_before: pass.ended_before) : new(missed: nil, ended_before: nil)

        def finished? = !ended_before.nil?
      end

      # A finished profile. +unattributed+ is the share that ran outside every routine the build
      # knows about.
      # One kind of copy into video memory over the measured frames: what it is, how many times it
      # ran, the bytes it moved in all, and the bytes it moved a frame, on average. A copy is one
      # run of the build's marked instruction, which may be one cell or a whole row of them, so
      # what a test of how much was written asks is +bytes+.
      VideoCopyLine = Data.define(:source, :copies, :bytes, :bytes_per_frame)

      # +late_passes+ is, for each pass of the game loop that ended inside a break between
      # pictures that began while it ran, how many lines sooner it had to end. Such a pass
      # waits for the break after, a whole picture, however few lines late it was — so a game
      # whose rate halves for one line of work says why here and nowhere else.
      #
      # +power_on_pass+ is the first pass after power-on, the one the setting up is in (see
      # FirstPass). Only a run from power-on with no settling sees that pass whole, so on any other
      # it is nil. A game that sets up a little more as it grows is on time until the day it is a
      # whole picture later, and the lines say how near that day is.
      Result = Data.define(:frames, :samples, :fps, :idle_share, :lines, :unattributed, :keys,
                           :reached, :tearing, :flicker, :tick_rates, :sound_drops, :video_copies,
                           :late_passes, :split_hints, :list_touches, :variable_touches, :late_hand_overs,
                           :pages_shown_at_once, :pages_shown_part_way, :power_on_pass, :colors_short,
                           :sprites_left_out, :gap_overruns, :routine_lines, :gaps_into_picture,
                           :gap_writes_missed, :went_wrong, :sound_cut_off) do
        # +split_hints+ are the parts of routines that missed the quick memory worth making a
        # `func` of (see SplitHints), busiest first. +list_touches+ is how many times the run read
        # or wrote each list, by its name, and +variable_touches+ each variable that was touched, by its name.
        # +late_hand_overs+ are the scenes that run late on the
        # frame the game hands over to them (see HandOvers). +pages_shown_at_once+ is how many
        # pages a tear-free screen showed as soon as they were done although they were late for
        # their break, because its `late:` asked for it (see IR::LatePages) — each a frame that was
        # not a whole frame late. +pages_shown_part_way+ is how many of those it showed part way
        # down the picture, which is each a frame that can have torn; the rest were shown in the
        # break between pictures, where nothing tears. +colors_short+ is how many times a sprite
        # was drawn in another list's colours because no group was left to lend its list (see
        # .colors_short_line), each one sprite on one frame; nil for a game that lends nothing.
        # +sprites_left_out+ is how many rows were left out of the console's full table (see
        # .sprites_left_out_line), each one row on one frame; nil for a game whose rows fit it.
        # +gap_overruns+ are the passes whose gap after the wait ran past the next break (see
        # GapOverrun), in the order they ran. +routine_lines+ are the routines `lines:` asked for,
        # each with its time by line (see RoutineLines); empty where nobody asked. +gaps_into_picture+
        # are the passes whose gap after the wait changed the display while the picture was drawn
        # (see GapIntoPicture), in the order they ran; +gap_writes_missed+ how many runs of those
        # changes the emulator had no room to keep, so a list cut short says so. +went_wrong+ is
        # the number of what stopped the game in the run (IR::Backends::CartridgeFaults, kept where
        # GBA::FaultStops keeps it), nought where nothing did, nil for a game that cannot stop so.
        # +sound_cut_off+ is what a run from power-on heard of sound cut off (Clipping::Reading),
        # nil where none listened: a scene held or a saved moment is not reached from power-on.
        def initialize(split_hints: [], list_touches: {}, variable_touches: {}, late_hand_overs: [], pages_shown_at_once: 0,
                       pages_shown_part_way: 0, power_on_pass: nil, colors_short: nil, sprites_left_out: nil,
                       gap_overruns: [], routine_lines: [], gaps_into_picture: [], gap_writes_missed: 0,
                       went_wrong: nil, sound_cut_off: nil, **rest) = super

        # Whether the game stopped in the run, as a push onto a full list stops it.
        def stopped? = !went_wrong.nil? && went_wrong.nonzero?

        def dropping_frames? = fps < 59.5

        # Instructions a frame — what the game actually does, where a share only shows how that
        # work was divided up. A game asleep most of every frame can still have one routine at
        # 100 per cent of the little it runs.
        def samples_per_frame = frames.zero? ? 0.0 : samples / frames.to_f

        def to_h
          { frames: frames, samples: samples, fps: fps, idle_share: idle_share,
            keys: keys.map(&:to_s), unattributed: unattributed, reached: reached.to_h,
            late_passes: late_passes, power_on_pass: power_on_pass&.to_h,
            gap_overruns: gap_overruns.map(&:to_h),
            gaps_into_picture: gaps_into_picture.map(&:to_h), gap_writes_missed: gap_writes_missed,
            pages_shown_at_once: pages_shown_at_once,
            pages_shown_part_way: pages_shown_part_way, colors_short: colors_short,
            sprites_left_out: sprites_left_out,
            late_hand_overs: late_hand_overs.map { |late| { scene: late.scene.to_s, loads_first: late.loads_first } },
            split_hints: split_hints.map { |hint| hint.to_h.merge(routine: hint.routine.to_s) },
            routine_lines: routine_lines.map do |routine|
              routine.to_h.merge(routine: routine.routine.to_s, lines: routine.lines.map(&:to_h))
            end,
            tearing: tearing && { looked: tearing.looked, torn: tearing.torn, worst: tearing.worst },
            flicker: flicker&.measured? ? { pixels: flicker.pixels, first: flicker.first } : nil,
            timers: tick_rates.select(&:measured?).map do |tick|
              { name: tick.name.to_s, asked: tick.asked, got: tick.got }
            end,
            sound_drops: sound_drops&.measured? ? { dropped: sound_drops.dropped,
                                                    music_held: sound_drops.music_held,
                                                    voices: sound_drops.voices } : nil,
            sound_cut_off: sound_cut_off&.to_h,
            video_copies: video_copies.map do |copy|
              { source: copy.source, copies: copy.copies, bytes: copy.bytes, bytes_per_frame: copy.bytes_per_frame }
            end,
            routines: lines.map do |line|
              { name: line.name.to_s, label: line.label, samples: line.samples,
                share: line.share, time_share: line.time_share, where: line.where.to_s }
            end }
        end
      end

      # Run +rom+ and report where its frames went. +keys+ are held for the settling and the
      # measured frames alike, because a game costs what the player makes it cost and a reading
      # with nothing held is a reading of a game standing still.
      # +picture+ turns off the readings that look at the screen rather than at where the time
      # went — whether the game tore, and whether it is losing half its drawing. Exactly one of
      # those two applies to any game (see {Flicker}), and both cost a bus read per pixel, which
      # is the dearest thing here by a wide margin. The run the build makes of itself to choose
      # what goes in the quick memory wants the routine counts and nothing else, so it turns this down —
      # and the hand-over of each scene as well (see HandOvers), which it asks once itself.
      # +holding+ is words written before every frame, [address, value], to hold the game in a
      # state it reaches only in play (see FullCollections). nil starts the game from power-on;
      # a list, even an empty one, starts it the way a held game is started, so two held runs
      # compare like with like.
      # +split_hints+ chooses whether to work out which parts of the routines that missed the quick
      # memory are worth a `func` (see SplitHints). Only the printed report says so, and working
      # it out reads every address the run touched, so the build's own runs of each scene leave
      # it off.
      #
      # +press+ are buttons that go down as the measured frames begin, where +keys+ are down from
      # power-on: a button a game reads on its edge, a trigger, never fires when held from the start.
      #
      # +presses+ is a {ScenePresses}, what a scene's `measure_holding:` presses: played round
      # from the frame the game is put in its scene, on top of +keys+. Only a run held in a scene
      # (+holding+ or +scene:+) plays it.
      #
      # +lines+ asks which lines of a routine its time went to (see RoutineLines): a routine's
      # name or a list of them (a `func`'s, a scene's, or :game_loop), or true for the busiest
      # routines of the frames measured. nil asks for none.
      def self.run(rom, frames: FRAMES, settle: SETTLE, keys: [], scene: nil, from: nil,
                   picture: true, holding: nil, starting: [], clock: nil, split_hints: true, press: [], presses: nil,
                   lines: nil)
        IR::Buttons.refuse_unholdable_buttons!(Array(keys) | Array(press), Console.described(rom.console))
        RoutineLines.refuse_unknown_routines!(rom, lines)
        routines = rom.built.routines
        loaded_sets = 0 # which scenes' own routines were in the quick memory; read as the run ends
        held = Array(keys)
        pressed = held | Array(press)
        raise ArgumentError, "give `scene:` or `from:`, not both. A saved moment already says " \
                             "which scene the game was in." if from && scene
        holding = scene_state(rom, scene) + Array(holding) if scene
        reached = how_reached(scene, from)

        losses = Losses.new(sounds: rom.built.sound_drops, colors_short_at: rom.built.colors_short&.count_at,
                            sprites_left_out_at: rom.built.held_sprites&.left_out_at)
        gap_ends = gap_end_addresses(rom)
        profile, tearing, flicker, lost, counted = in_temp_rom(rom) do |path|
          probe = Emulator.probe(path)
          probe.clock_at(clock) if clock # a clock chip reading that moment (see Verifier#initialize)
          begin
            measured =
              if from
                profile_from_saved_state(probe, from, path, frames, pressed, losses, gap_ends: gap_ends)
              elsif holding
                profile_holding_words(probe, holding, frames, settle, held, losses, starting, pressed, presses,
                                      gap_ends: gap_ends)
              else
                profile_from_boot(probe, frames, settle, held, losses, pressed, gap_ends: gap_ends)
              end
            # Looked at after the profiling, from wherever it left the game — so the frames
            # judged are the same frames that were measured, doing the same work.
            # A ternary rather than `picture && ...`: with the readings off these have to come
            # back nil ("not looked at"), and `false && ...` is false, which reads as a reading.
            program = rom.built.source_program
            # Read before the picture is looked at, because looking at it steps the game on a
            # few more frames — and those frames are not the frames that were measured.
            lost_sounds = drops_in(probe, losses.sounds)
            counted = { colors_short: count_in(probe, losses.colors_short_at),
                        sprites_left_out: count_in(probe, losses.sprites_left_out_at),
                        went_wrong: count_in(probe, rom.built.runtime[IR::Backends::GBA::Runtime::Frame::FAULT]) }
            loaded_sets = sets_in(rom, probe)
            routines = rom.built.routines_with_sets(loaded_sets)
            [measured,
             picture ? tearing_in(probe, program, held) : nil,
             picture ? flicker_in(probe, program, held) : nil,
             lost_sounds,
             counted]
          ensure
            probe.close
          end
        end

        late_pages = rom.built.late_pages
        shown_at_once = count_at_sites(profile, late_pages, loaded_sets)
        gap_overruns = GapOverrun.of(profile.passes)
        # Only a run from power-on with no settling sees the first pass whole; nil on any other.
        power_on_pass = FirstPass.of(profile.passes.first) unless from || holding || settle.positive?
        build_result(profile, routines, held, reached, tearing, flicker,
                     tick_rates_in(profile, rom.built.timer_handlers), lost,
                     video_copies_in(profile, rom.built.video_copies, loaded_sets), arrays: rom.built.source_program.array_names)
          .with(split_hints: split_hints ? SplitHints.of(profile, rom) : [],
                routine_lines: lines ? RoutineLines.of(profile, rom, lines, routines: routines) : [],
                list_touches: touches_by_list(profile.touches, rom.built.lists),
                variable_touches: touches_by_variable(profile.touches, rom.built.var_addresses),
                late_hand_overs: picture ? HandOvers.late(rom, keys: held) : [],
                pages_shown_at_once: shown_at_once,
                pages_shown_part_way: count_at_sites(profile, late_pages.select { |site| site[:tears] }, loaded_sets),
                fps: pictures_per_second(profile, shown_at_once),
                power_on_pass: power_on_pass, gap_overruns: gap_overruns,
                gaps_into_picture: GapIntoPicture.of(profile.passes),
                gap_writes_missed: profile.gap_writes_missed, **counted)
      end

      # Where each gap after a game loop's wait ends, as the addresses a measured run watches (see
      # Cartridge::BuildRecord#gap_ends). One in a scene's own routine is a place only while that
      # scene's set is in, so it goes as [address, the set's number, where the word naming the sets
      # in is], and the emulator counts an arrival there only while the word says the set is in.
      def self.gap_end_addresses(rom)
        rom.built.gap_ends.map { |site| site[:set] ? [site[:at], site[:set], rom.built.scene_sets.loaded_at] : site[:at] }
      end

      # A pass whose gap after its wait ran past the next break: the screen's updates done after the
      # wait were not finished when the next break began, so that picture was lost there, however
      # many lines the pass had to spare when it went to sleep. +pass+ is which pass it was, counted
      # from one at the first the run saw; +lines+ how many lines into that break the gap ended (see
      # RubyGBAEmulator::Probe::Pass#gap_overran_by).
      GapOverrun = Data.define(:pass, :lines) do
        def self.of(passes)
          passes.each_with_index.filter_map do |pass, at|
            new(pass: at + 1, lines: pass.gap_overran_by) if pass.gap_overran_by
          end
        end
      end

      # A pass whose gap after its wait changed the display while the picture was being drawn. The
      # screen draws each row from the sprite table, the colours and the display registers as they
      # stand when it reaches that row (GBATEK, "LCD I/O Display Control", "LCD OBJ - OAM
      # Attributes"), so what the gap changes is meant to be changed in the break, before the first
      # row. A gap that starts in the break and runs on into the picture changes them part way down:
      # the rows above show the old sprites or colours and the rows below the new, and the picture
      # tears. That can happen with the pass ending in good time and the gap ending long before the
      # next break, so neither the late passes nor GapOverrun see it.
      #
      # +pass+ is which pass, counted as GapOverrun counts; +writes+ what changed late (LateWrite),
      # one for each part of the display, in the order the gap first changed them.
      GapIntoPicture = Data.define(:pass, :writes) do
        def self.of(passes)
          passes.each_with_index.filter_map do |pass, at|
            writes = LateWrite.of(pass.gap_writes_in_picture)
            new(pass: at + 1, writes: writes) unless writes.empty?
          end
        end

        def to_h = { pass: pass, writes: writes.map(&:to_h) }
      end

      # Each part of the display a gap can change late, in the words the report gives it. The display
      # registers are told apart by what they set (GBATEK, "LCD I/O"); one not named here is
      # :display_settings.
      LATE_WRITE_WORDS = { sprites: "the sprites", sprite_colors: "the sprites' colours",
                           background_colors: "the backgrounds' colours", layers_shown: "which layers show",
                           background_settings: "the backgrounds' settings",
                           background_scroll: "the backgrounds' scroll",
                           background_turn: "turned or stretched backgrounds", windows: "the windows",
                           pixelation: "pixelation", blending: "blending and fades",
                           display_settings: "the display settings" }.freeze

      # The display registers by their offset from the start of the console's registers, and the
      # part of LATE_WRITE_WORDS each is.
      LATE_WRITE_REGISTERS = [[0x00..0x01, :layers_shown], [0x08..0x0F, :background_settings],
                              [0x10..0x1F, :background_scroll], [0x20..0x3F, :background_turn],
                              [0x40..0x4B, :windows], [0x4C..0x4F, :pixelation], [0x50..0x55, :blending]].freeze

      # One part of the display a gap changed in the picture, and the rows the screen was drawing
      # from the first change to the last. +part+ is one of LATE_WRITE_WORDS' keys.
      LateWrite = Data.define(:part, :rows) do
        # +writes+ (RubyGBAEmulator::Probe::GapWrite) as one LateWrite for each part, its rows from
        # the first of them to the last.
        def self.of(writes)
          writes.group_by { |write| part_of(write.from) }.map do |part, runs|
            new(part: part, rows: runs.map { |run| run.rows.first }.min..runs.map { |run| run.rows.last }.max)
          end
        end

        def self.part_of(address)
          case address >> 24
          when 0x07 then :sprites
          when 0x05 then (address & 0x200).zero? ? :background_colors : :sprite_colors
          else LATE_WRITE_REGISTERS.find { |offsets, _| offsets.cover?(address & 0xFFFF) }&.last || :display_settings
          end
        end

        def words = LATE_WRITE_WORDS.fetch(part)
        def to_h = { part: part.to_s, rows: [rows.first, rows.last] }
      end

      # New pictures a second. The emulator counts the frames the game finished its work in by
      # whether it went to sleep in them, since a game that keeps up sleeps once a frame until
      # the screen comes round. A page shown at once although it was late is a new picture shown
      # without that sleep, so those count as well — at most one picture a frame, which is sixty.
      #
      # Counted by passes, not by frames the console slept in. Each pass of the game loop ends in a
      # sleep and makes one picture, and the emulator lists the passes (leaving out a wake that ran
      # only an interrupt's handler). Counting frames with a sleep in them counts a pass twice
      # wherever its sleep crosses from one measured frame into the next, which is what a pass that
      # ends just after a break does — it sleeps until the break after — whenever the measured
      # frames do not start at a break. A game making thirty pictures a second then read sixty, and
      # how far off it read moved with a few hundred cycles of the pass, wherever its ends fell.
      def self.pictures_per_second(profile, shown_at_once)
        return 0.0 if profile.frames.zero?

        [(60.0 * (profile.passes.size + shown_at_once) / profile.frames).round(1), 60.0].min
      end

      # How many times the run went through any of +sites+ — each an instruction the build marks as
      # running once per thing worth counting — leaving out one in a scene's own routine while
      # another scene's set was in its place (see #video_copies_in).
      def self.count_at_sites(profile, sites, loaded_sets = 0)
        sites.reject { |site| site[:set] && loaded_sets[site[:set]].zero? }.sum { |site| profile.pc.fetch(site[:at], 0) }
      end

      # Which scenes' own routines were in the quick memory, in a game that swaps them as a scene
      # takes over (see Cartridge::BuildRecord::SceneSets): scenes' sets share one room, so
      # naming what ran there needs to know whose. Read as the run ends, a bit for each set in —
      # so a run held in a scene is named by that scene's set, and a run that crossed scenes by
      # the sets in at its end. 0 for none, and for a game that swaps nothing.
      def self.sets_in(rom, probe)
        sets = rom.built.scene_sets or return 0

        probe.read32(sets.loaded_at)
      end

      # How much the game copied into video memory, counted off the same histogram the routine
      # lines come from: the instruction that starts each copy runs once per copy, so its count
      # is the number of copies, and each one moves a number of bytes the build already knows.
      # Nothing is added to the cartridge to count them. A copy that never ran in the measured
      # frames says nothing, and a game with none says nothing at all.
      #
      # A copy inside a scene's own routine is at two places, the cartridge and where scenes'
      # routines are copied to — and that second place is another scene's code while its set is
      # in, so a site there is counted only while its set is one of +loaded_sets+ (see #sets_in).
      def self.video_copies_in(profile, copies, loaded_sets = 0)
        return [] if copies.nil? || copies.empty? || profile.frames.zero?

        copies.reject { |copy| copy[:set] && loaded_sets[copy[:set]].zero? }.group_by { |copy| copy[:source] }.filter_map do |source, sites|
          runs = count_at_sites(profile, sites, loaded_sets)
          next if runs.zero?

          moved = sites.sum { |site| profile.pc.fetch(site[:at], 0) * site[:bytes] }
          VideoCopyLine.new(source: source, copies: runs, bytes: moved, bytes_per_frame: (moved / profile.frames.to_f).round)
        end.sort_by { |line| -line.bytes_per_frame }
      end

      # What the measured frames lost, counted off the console.
      #
      # The counters run from the moment the game boots, and the frames before the measuring
      # starts are not the frames being reported on — a game settles, and a saved moment brings
      # its own history along with it. So they are put back to nothing at the top of the window
      # (#clear_losses) and read here at the bottom, which makes this number about the same frames
      # every other number in the report is about.
      #
      # A program that plays no samples has no counters and comes back unmeasured, so "nothing
      # was lost" and "there was nothing to lose" stay different answers.
      def self.drops_in(probe, drops)
        return SoundDrops::Reading.unmeasured if drops.nil?

        drops.read { |address| probe.read32(address) }
      end

      # A count the console keeps in one word at +address+ — a sprite drawn in another list's
      # colours because no group was left to lend its list (see Cartridge::BuildRecord#colors_short),
      # or a row left out of a full sprite table (#held_sprites) — or nil for a game that keeps
      # no such count.
      def self.count_in(probe, address)
        address && probe.read32(address)
      end

      # The counts the console keeps of what a run lost: the sounds that did not play (a
      # SoundDrops table, or nil), where it counts sprites drawn in another list's colours (or
      # nil), and where it counts rows left out of a full sprite table (or nil).
      Losses = Data.define(:sounds, :colors_short_at, :sprites_left_out_at) do
        def initialize(sprites_left_out_at: nil, **rest) = super
      end

      def self.clear_losses(probe, losses)
        return if losses.nil?

        if (drops = losses.sounds)
          probe.write32(drops.drops_at, 0)
          probe.write32(drops.music_at, 0)
        end
        probe.write32(losses.colors_short_at, 0) if losses.colors_short_at
        probe.write32(losses.sprites_left_out_at, 0) if losses.sprites_left_out_at
      end

      # Is each timer delivering the rate it was asked for, counted off the same histogram the
      # routine lines come from. A handler's first instruction runs exactly once per tick it
      # answered, so the hits on that address are the ticks that arrived.
      #
      # The elapsed time is hardware frames over sixty, and that is the whole care of it. A
      # timer ticks in real time whatever the game does, and interrupts preempt the main loop —
      # so a game running at thirty with a handler that keeps up delivers its full rate.
      # Measuring against passes of the game loop instead would report every frame-dropping
      # game as broken.
      def self.tick_rates_in(profile, handlers)
        return [] if handlers.nil? || handlers.empty?

        seconds = profile.frames / 60.0
        handlers.map do |name, info|
          TickRate.read(name: name, asked: info[:hz], ticks: profile.pc.fetch(info[:at], 0),
                        seconds: seconds)
        end
      end

      # Is half the drawing being lost — the tear-free screen's own version of the question
      # above, and the one only a run can answer.
      #
      # The build can see that a game keeps two pictures. It cannot see whether the game puts
      # the same drawing in both, because that depends on how many frames each drawing op runs
      # on. Reading the picture on screen after four page swaps running settles it (see
      # {Flicker}).
      #
      # Read at a swap, never at a fixed number of frames. A game whose pass takes several frames
      # keeps its hidden page half drawn for frames on end — cleared at the bottom, say, and not
      # yet painted. Read then, that page disagrees with the one on screen and holds still across
      # a two-frame gap, which is what flicker looks like to the rule. But the player never sees
      # it: a page is shown only once its pass is done. Reading just after each swap reads only
      # finished pages, the pictures the player really sees, however many frames a pass takes.
      def self.flicker_in(probe, program, held)
        return nil unless Flicker.measurable?(program)

        shown = Array.new(FLICKER_SWAPS) do
          # No swap coming: the picture on screen holds still, so nothing flickers.
          return Flicker::Reading.new(pixels: 0, first: nil) unless step_to_page_swap(probe, held)

          read_shown_page(probe)
        end
        # Two swaps apart is the same page again, so each pair names the two pages in one order.
        Flicker.read(shown[0, 2], shown[2, 2])
      end

      # Steps the game a frame at a time until the screen shows the other page, and returns
      # whether it did within FLICKER_SWAP_WAIT frames. The swap is the game's own write to the
      # display's page bit, and from then until the next swap the game draws only into the other
      # page, so the page on screen is a finished one at any boundary before that.
      def self.step_to_page_swap(probe, held)
        page = shown_page_base(probe)
        FLICKER_SWAP_WAIT.times do
          probe.step(1, keys: held)
          return true if shown_page_base(probe) != page
        end
        false
      end

      # Where the page on screen starts, read off the display's page bit.
      def self.shown_page_base(probe)
        page_bit = probe.read16(Console::Hardware::REG_DISPCNT) & IR::Backends::GBA::DISPCNT_FRAME_SELECT
        page_bit.zero? ? IR::Backends::GBA::PAGE0 : IR::Backends::GBA::PAGE1
      end

      # The page on screen, straight out of video memory. A pixel there is one byte — a number
      # picking a color out of the shared table — so a word carries four of them, and reading
      # by the word is four times cheaper than reading by the pixel.
      def self.read_shown_page(probe)
        base = shown_page_base(probe)
        bytes = Tearing::WIDTH * Tearing::HEIGHT
        (0...bytes).step(4).flat_map do |at|
          word = probe.read32(base + at)
          [word & 0xFF, (word >> 8) & 0xFF, (word >> 16) & 0xFF, (word >> 24) & 0xFF]
        end
      end

      # Did the picture actually tear — the question the build can only ask, not answer.
      #
      # The build records whether a game can tear, which is a fact about the screen it chose: a
      # game that draws straight into the one picture the display is reading can, and a
      # double-buffered or tiled game cannot, however slow it is. Whether one that can does is a
      # race between the display's row and the game's, and only running it settles that.
      def self.tearing_in(probe, program, held)
        return nil unless Tearing.measurable?(program)

        readings = TEAR_FRAMES.times.map do
          probe.step(1, keys: held)
          Tearing.read(probe)
        end
        torn = readings.select(&:torn?)
        Tear.new(looked: readings.length, torn: torn.length, worst: torn.map(&:rows).max || 0)
      end

      def self.how_reached(scene, from)
        return Reached.new(how: :scene, detail: scene.to_sym) if scene
        return Reached.new(how: :state, detail: from) if from

        Reached.new(how: :boot, detail: nil)
      end

      # Measure a moment somebody played to, which is the only fully general answer.
      #
      # Booting into a scene gives the routines that scene RUNS. It does not give the state that
      # makes the scene expensive: the boss scene with nothing spawned is not the boss fight. A
      # saved state carries both — the boss, its remaining health, and the twelve fireballs on
      # screen — and it is captured by playing to the moment once, in any emulator.
      #
      # The catch, and it is handled rather than hoped about. A state is a snapshot of addresses,
      # and every one belongs to the exact cartridge it came from. Rebuild the game — change one
      # number — and everything has moved, so the state's addresses now point at whatever took
      # their place. That still reads as numbers, so it measures rubbish quietly, which is worse
      # than not running at all.
      #
      # The emulator will not catch this for us: it refuses a state from a different game (it
      # compares the title in the cartridge header) and accepts one from a different build of the
      # same game, which is the case that happens every time somebody edits a line. So the
      # cartridge's own checksum, which the state records, is compared here.
      #
      # A build is deterministic, which is what keeps this from being a nuisance: building the
      # same source twice gives the same bytes, so simply re-running a build never costs anybody
      # their saved moments. Only a real change moves the addresses, and that is exactly when the
      # state has stopped meaning anything.
      def self.profile_from_saved_state(probe, state_path, rom_path, frames, held, losses = nil, gap_ends: [])
        check_state_matches!(probe, state_path, rom_path)
        probe.load_state(state_path)
        clear_losses(probe, losses) # the state brought the moment's own history with it
        probe.profile(frames: frames, keys: held, gap_ends: gap_ends)
      end

      def self.check_state_matches!(probe, state_path, rom_path)
        raise ArgumentError, "there is no saved moment at #{state_path}." unless File.file?(state_path)

        said = probe.state_identity(state_path)
        raise ArgumentError, "#{File.basename(state_path)} is not a saved moment this can " \
                             "read." unless said

        ours = Zlib.crc32(File.binread(rom_path))
        return if said[:rom_crc32] == ours

        raise ArgumentError, <<~MSG.chomp
          #{File.basename(state_path)} was saved from a different build of this game, so it cannot be measured.

          A saved moment holds addresses, and this build put everything somewhere else. Reading it would give numbers about the wrong code.

          Play to the moment again on this build and save it again.
        MSG
      end

      # The settling is stepped here rather than handed to the probe, so there is a moment
      # between it and the measuring for the counters to be put back to nothing.
      def self.profile_from_boot(probe, frames, settle, held, losses = nil, pressed = held, gap_ends: [])
        step_past_power_on(probe, held, at_least: settle) if settle.positive?
        clear_losses(probe, losses)
        probe.profile(frames: frames, keys: pressed, gap_ends: gap_ends)
      end

      # Run the game until its first pass has ended, and at least +at_least+ frames. What a game
      # does before its first pass it does once: copying its pictures in, and looking every copy
      # of its save records over, which is a read of each byte and can take the console most of a
      # second. A window of frames that lands on that reads as a slow game, and a player who has
      # just turned the console on never sees it again.
      #
      # Watched, not counted, because how long it takes is the game's own: it grows with what the
      # records keep. A frame at a time, since all that asks is whether a pass ended in it. A game
      # that never ends a pass (one that halts at once) is given POWER_ON_LIMIT frames and measured
      # from there.
      def self.step_past_power_on(probe, held, at_least:)
        stepped = (1..POWER_ON_LIMIT).find { probe.profile(frames: 1, keys: held).passes.any? } || POWER_ON_LIMIT
        probe.step(at_least - stepped, keys: held) if stepped < at_least
      end

      # The word to write to put the game in a named scene, as [[address, value]] (none for no
      # scene) — so `scene: :playing` can hold the game there. A friendly error for a name the
      # game does not have, since the alternative is silently measuring whatever screen it
      # happened to boot to.
      def self.scene_state(rom, scene)
        return [] unless scene

        held = compiled_scene_words(rom)[scene.to_sym]
        return held if held

        dispatch = Analyzer.scenes(rom.built.source_program)
        raise ArgumentError, "this game has no scenes, so there is no #{scene.inspect} to profile. " \
                             "To profile it as it boots, leave `scene:` out." unless dispatch

        value = dispatch[:scenes][scene.to_sym]
        unless value
          raise ArgumentError, "this game has no scene called #{scene.inspect}. Its scenes are: " \
                               "#{dispatch[:scenes].keys.map(&:inspect).join(', ')}."
        end

        address = rom.built.var_addresses[dispatch[:selector]]
        raise ArgumentError, "this game's scenes are not held in a variable this can reach." unless address

        [[address, value]]
      end

      # What holds each screen of a game on the plain Ruby compiler that runs its screens with `update` (see
      # Analyzer.compiled_scene_holds), as [[address, value]], by the screen's name.
      def self.compiled_scene_words(rom)
        addresses = rom.built.var_addresses
        Analyzer.compiled_scene_holds(rom.built.source_program).transform_values do |words|
          words.filter_map { |variable, value| [addresses[variable], value] if addresses[variable] }
        end.reject { |_, words| words.empty? }
      end

      # Hold the game in one scene and measure that, without playing it there.
      #
      # A profile of a title screen is a profile of the wrong thing, and holding a button will
      # not get past one — a menu reads the press edge, so a held button is one press however
      # long it is held. But which scene a game is in is just a variable, and the build knows
      # where that variable lives. So it is written, and the next frame is the scene asked for.
      #
      # Writing it once is not enough, and finding that out is what this method is. A game left
      # to itself leaves the scene almost at once: put snake into its playing scene with nobody
      # holding a direction and the snake is dead within a few frames, so what gets measured is
      # the game-over screen under the playing scene's name. Measured on examples/snake_buffered.rb,
      # where every scene reported the same routines and the busiest one in the game — the
      # repaint — never appeared at all.
      #
      # So it is written again before every frame, and the game is held there. What that measures
      # is "the routines this scene runs", which is the question the placement is asking. It is
      # not a game anybody could play — a snake that dies and is forced back is nonsense as a
      # game — and it does not need to be.
      #
      # +writes+ are whole words, [address, value], and the scene is one of them. The others
      # hold a collection full the same way (see FullCollections): a list the game pops from is
      # back at its capacity on the next frame. +starting+ are words written once, as the
      # measured frames begin, rather than held: a save set running (see SaveStarts), which goes
      # on by itself from there. +settle+ is how long the scene runs before those frames.
      #
      # +presses+ (a {ScenePresses}, or nil) are pressed from the frame the scene is put up, a
      # frame of them at a time and round again after the last. A tape longer than the settling
      # and the measured frames together settles for longer, so the frames measured are always
      # its last: a tape that walks into a fight and then fights is measured fighting.
      def self.profile_holding_words(probe, writes, frames, settle, held, losses = nil, starting = [], pressed = held,
                                     presses = nil, gap_ends: [])
        step_past_power_on(probe, held, at_least: BOOT_FRAMES)
        writes.each { |address, value| probe.write32(address, value) }
        if presses
          settle = [settle, presses.length - frames].max
          settle.times { |frame| probe.step(1, keys: held | presses.buttons_on(frame)) }
        elsif settle.positive?
          probe.step(settle, keys: held)
        end
        clear_losses(probe, losses) # the scene starts here; what it lost before it does not count
        starting.each { |address, value| probe.write32(address, value) }

        frames.times.map do |frame|
          writes.each { |address, value| probe.write32(address, value) }
          probe.profile(frames: 1, keys: presses ? pressed | presses.buttons_on(settle + frame) : pressed,
                        gap_ends: gap_ends)
        end.reduce { |a, b| add_profiles(a, b) }
      end

      # What a scene is pressed while the build measures it, from the scene's `measure_holding:`.
      # +frames+ is a list of the buttons down on each frame, played round: one frame for buttons
      # held the whole time, a tape's frames for a tape.
      ScenePresses = Data.define(:frames) do
        def length = frames.size

        # The buttons down on +frame+, counted from nought at the frame the scene is put up.
        def buttons_on(frame) = frames[frame % frames.size]

        # What a report says the scene was measured doing, as `profile` says what it held.
        def description
          return "holding #{frames.first.map(&:to_s).join(' + ').upcase}" if frames.uniq.one?

          "playing a tape of #{frames.size} frames"
        end
      end

      # Each scene's {ScenePresses}, by the scene's name, for the scenes of +program+ that set
      # `measure_holding:`. A scene that sets none is not in it, and is measured standing still.
      def self.scene_presses(program)
        program.walk.each_with_object({}) do |node, by_scene|
          next unless node.kind == :func && node.measure_holding && node.name.to_s.start_with?("_scene_")

          by_scene[node.name.to_s.delete_prefix("_scene_").to_sym] = ScenePresses.new(frames: node.measure_holding)
        end
      end

      # Two runs' counts as one. Straight sums, since each is a count of the same things.
      def self.add_profiles(a, b)
        a.with(frames: a.frames + b.frames, samples: a.samples + b.samples,
               halted: a.halted + b.halted, elsewhere: a.elsewhere + b.elsewhere,
               finished: a.finished + b.finished,
               pc: a.pc.merge(b.pc) { |_, x, y| x + y },
               cycles: a.cycles.merge(b.cycles) { |_, x, y| x + y }, late: a.late + b.late,
               passes: a.passes + b.passes, gap_writes_missed: a.gap_writes_missed + b.gap_writes_missed,
               touches: a.touches.merge(b.touches) { |_, x, y| x + y })
      end

      # How many times the run read or wrote each list, by the list's name, out of the console's
      # count of every word touched. A list holds its items from its base, a whole word at a time,
      # in every slot it has (a list shifted from has more than its capacity). Its length, and the
      # place of its oldest where it keeps one, go wherever the list goes, and nearly every use of
      # the list reads them, so they are counted with it.
      def self.touches_by_list(touches, lists)
        lists.to_h do |name, place|
          words = ((place.slots * place.stride) + 3) / 4
          items = (0...words).sum { |word| touches.fetch(place.base + (word * 4), 0) }
          [name, items + [place.length_at, place.head_at].compact.sum { |at| touches.fetch(at, 0) }]
        end
      end

      # How many times the run read or wrote each variable that was touched, by the variable's name, out of the
      # console's count of every word touched. Nothing is counted for a variable placed where the count does not
      # reach (a name with no address, or one in the cartridge).
      def self.touches_by_variable(touches, var_addresses)
        var_addresses.each_with_object({}) do |(name, address), counted|
          next unless address.is_a?(Integer)

          times = touches.fetch(address, 0)
          counted[name] = times if times.positive?
        end
      end

      # Frames to run before setting the scene, so the game is past its own start-up and the
      # variable exists to be written.
      BOOT_FRAMES = 8

      # The most frames power-on is waited for (see #step_past_power_on): five seconds, a good deal
      # longer than reading the largest save memory takes.
      POWER_ON_LIMIT = 300

      # Each screen of the game in +rom+ with the words to write to hold the game in it (+nil+ for a game of no
      # screens, played as it is), and the address of the one variable that picks the screen where there is one: a
      # game's `case` on a number (Analyzer.scenes), or a compiled game's screens run by `update` under tests of a
      # variable of its own (Analyzer.compiled_scene_holds).
      def self.scenes_to_play(rom)
        return [compiled_scene_words(rom), true] unless Analyzer.compiled_scene_holds(rom.built.source_program).empty?

        addresses = rom.built.var_addresses

        dispatch = Analyzer.scenes(rom.built.source_program)
        address = dispatch && addresses[dispatch[:selector]]
        [address ? dispatch[:scenes].to_h { |name, value| [name, [[address, value]]] } : { nil => [] }, address]
      end

      # Measure the whole game, one scene at a time, and answer what it spends its frames on.
      #
      # This is what lets the build measure rather than guess, with nobody having to play the
      # game first. A game keeps which screen it is on in a variable; the build knows where that
      # variable lives; so each scene is entered by writing it and then profiled.
      #
      # The scenes are added up, each counted once. What is being decided is which routines are
      # worth the console's quick memory, and what a routine is worth is the work it does over
      # the whole game — so one that runs on every screen counts once for each of them, and one
      # that carries a single screen counts that screen in full.
      #
      # Taking each routine's BUSIEST scene, which is what this did before, weighed the game
      # loop — on every frame the player ever sees — as though it ran on one screen, the same
      # as a file-select screen seen once. On a real cartridge that screen's sprite routine
      # outranked a game loop doing about two thirds as much on each of five screens, and the
      # loop was the one left in the cartridge.
      #
      # An average would come out in the same order and read as a smaller number than any
      # routine really runs, so it is a sum. Each scene's part of it is scaled by how short of frame
      # the scene is (#sum_work_across_scenes), so a screen waiting on a button adds little.
      #
      # A game with no scenes at all is measured as it boots, which is the whole of it.
      #
      # Answers a {Survey}: instructions-a-frame per routine, which is what {RoutineProfile}
      # keeps, and what each scene measured, which is what the build warns from.
      #
      # +progress+ is told which scene is being played, one of how many: playing them all takes
      # a while, and a build that says nothing meanwhile looks as if it has hung.
      def self.survey_scenes(rom, frames: FRAMES, keys: [], progress: Messages::Progress.silent)
        scenes, address = scenes_to_play(rom)
        # What a scene names to press while it is measured (`measure_holding:`); one held in
        # nobody's hands otherwise stands still, and what only a press runs measures at nothing.
        presses = address ? scene_presses(rom.built.source_program) : {}
        saving = {}
        measured = scenes.each_with_index.to_h do |(name, writes), at|
          progress.report_count(at + 1, scenes.size, name ? "scene #{name.inspect}" : "the game")
          holding = writes.empty? ? nil : writes
          # ...and once more with a save running, for a scene that saves (see SaveStarts).
          starting = name ? SaveStarts.words(rom.built, name) : []
          unless starting.empty?
            saving[name] = run(rom, frames: frames, keys: keys, picture: false, split_hints: false, holding: holding,
                                    starting: starting, presses: presses[name])
          end
          [name, run(rom, frames: frames, keys: keys, picture: false, split_hints: false, holding: holding,
                          presses: presses[name])]
        end
        collections = FullCollections.of(rom.built)
        growths = scenes.filter_map do |name, writes|
          growth_in(rom, name, writes, measured[name], collections, frames: frames, keys: keys, presses: presses[name])
        end
        Survey.new(work: sum_work_across_scenes(measured.merge(saving).values), scenes: measured, saving: saving,
                   growths: growths, late_hand_overs: HandOvers.late(rom, keys: keys))
      end

      # What a whole game measured, scene by scene. +work+ is what the placement is decided
      # from; +scenes+ is each scene's own reading, kept because the build warns from it — a
      # game that misses 60 frames a second is worth saying so at build time, and the build has
      # just run it, so that costs nothing extra. +growths+ are the scenes that keep up as the
      # game stands and would not with its collections full (see #growth_in), and
      # +late_hand_overs+ the scenes that run late on the frame the game hands over to them
      # (see HandOvers).
      #
      # +saving+ is a scene that saves measured again with a save running (see SaveStarts), by the
      # scene's name. It is what the placement weighs that scene by — +work+ is added up from it
      # in place of the scene's plain reading — and never what the build warns from: a save is a
      # few passes now and then, and a scene that keeps up between them is not a slow scene.
      Survey = Data.define(:work, :scenes, :saving, :growths, :late_hand_overs) do
        def initialize(work:, scenes:, saving: {}, growths: [], late_hand_overs: [])
          super
        end

        # Each scene's reading as the placement weighs it: the one with a save running, where
        # the scene saves.
        def placement_readings = scenes.merge(saving)

        # The scenes that did not keep up, slowest first. A game is only ever in one scene at a
        # time, so one slow scene is a slow game whatever the others do.
        def slow_scenes = scenes.reject { |_, r| r.frames.zero? || !r.dropping_frames? }
                               .sort_by { |_, r| r.fps }
      end

      # A scene that keeps up now and falls behind once its collections fill. +reading+ is the
      # scene measured with every collection held full; +collections+ are the ones that run
      # used most, which can be none where filling them changed how long a loop runs and no
      # item was touched.
      Growth = Data.define(:scene, :reading, :collections)

      # How many collections a warning names. A warning naming all twenty-five a scene walks says
      # nothing, and the first few are where a reader would start anyway.
      COLLECTIONS_NAMED = 3

      # Whether a scene keeps up with every collection full, measured: the scene again, with each
      # list and pool the game declared held at its capacity. Only a scene that keeps up as it
      # stands is asked — one that does not is already said, and full only makes it worse.
      #
      # One run, however many collections the game has. Every build pays for this and a run plays
      # the scene in the emulator, so holding each collection full on its own to see which does
      # it cost a game with dozens of them minutes on every build, for a warning it already had.
      # The run with all of them full counts what it read and wrote anyway (see #touches_by_list),
      # which is enough to say where to look.
      #
      # What that names is what was used most, not what cost most. A long walk of cheap items
      # counts more than a short walk of dear ones, so the warning says "uses most" and leaves
      # `rom.profile` to say where the time went.
      def self.growth_in(rom, scene, writes, now, collections, frames:, keys:, presses: nil)
        return nil if collections.empty? || now.frames.zero? || now.dropping_frames?

        full = run(rom, frames: frames, keys: keys, picture: false, split_hints: false,
                        holding: writes + collections.flat_map(&:writes), presses: presses)
        # Held full, a scene that adds to a list or pool without testing its size stops the game,
        # as it would on the day it filled: that day it stops rather than slows, so there is no
        # speed to warn of.
        return nil if full.stopped? || !full.dropping_frames?

        Growth.new(scene: scene, reading: full,
                   collections: collections.one? ? collections : collections_used_more(collections, now, full, rom.built.source_program.array_names))
      end

      # The collections +full+ read and wrote more of a frame than +now+ did, most first, up to
      # {COLLECTIONS_NAMED}. Risen rather than plain most: a list read once a frame beside a walk
      # of a thousand items has a count too, and filling it changed nothing.
      def self.collections_used_more(collections, now, full, arrays)
        before = touches_by_collection(now, arrays)
        after = touches_by_collection(full, arrays)
        risen = collections.uniq(&:label).to_h { |collection| [collection, after[collection.label] - before[collection.label]] }
        risen.select { |_, more| more.positive? }.max_by(COLLECTIONS_NAMED) { |_, more| more }.map(&:first)
      end

      # How many times a frame of +reading+ read or wrote each collection, by what a report calls
      # it, since a pool is several lists and an author declared one thing.
      def self.touches_by_collection(reading, arrays)
        touches_in(reading).each_with_object(Hash.new(0)) do |(list, touches), total|
          total[Messages::MadeNames.collection_words(list, arrays)] += touches
        end
      end

      # The scenes' work added up, each scene's counted as much as the scene needs the quick memory.
      #
      # Code in the quick memory runs faster, and that is worth something only where a frame is short of
      # time: a screen that waits on a button runs the same routine in a frame with plenty to spare either
      # way. So each scene's counts are scaled by its frame pressure, the share of the frame it spent
      # awake (the rest is the wait for the next frame), against the most pressed scene's. The most pressed
      # scene counts in full, so a game of one scene, or of scenes alike in pressure, is weighed as before.
      #
      # The scale is the square of that share. A scene that spends a tenth of the frame has nine tenths to
      # spare, and what its routines save is not missed there; a straight share still counted a title screen
      # at its tenth, and its few busy routines then outranked the game loop of the scene that is short of
      # frame. Squared, a scene half as pressed as the busiest counts for a quarter.
      #
      # The square is not tuned to one game. What the quick memory saves is felt only when a pass nears
      # the end of its frame: a half-full frame absorbs a slow routine, while the chance of running over
      # climbs steeply as the frame fills. A weight that fell evenly with pressure would still let a
      # bigger routine on a half-pressed screen outrank a smaller one on the screen nearest the edge.
      def self.sum_work_across_scenes(results)
        pressures = results.map { |r| frame_pressure(r) }
        busiest = pressures.max.to_f
        results.each_with_index.map do |r, at|
          scale = busiest.zero? ? 1.0 : (pressures[at] / busiest)**2
          work_in(r).transform_values { |count| (count * scale).ceil }
        end.reduce({}) { |total, scene| total.merge(scene) { |_, a, b| a + b } }
      end

      # How much of its frame a scene spent running rather than waiting for the next one, 0 to 1.
      def self.frame_pressure(result) = result.frames.zero? ? 0.0 : 1.0 - result.idle_share

      # ...and how many times a frame read or wrote each list, added up over the scenes the same
      # way: a list every scene walks is worth the quick memory to each of them.
      def self.sum_touches_across_scenes(results)
        results.map { |r| touches_in(r) }.reduce({}) { |total, scene| total.merge(scene) { |_, a, b| a + b } }
      end

      # How many times a frame of +result+ read or wrote each list, as #work_in counts instructions.
      def self.touches_in(result)
        return {} if result.frames.zero?

        result.list_touches.transform_values { |touches| (touches.to_f / result.frames).round }
      end

      # How many instructions a frame each routine ran, counted rather than shared out. Straight
      # off the sample counts, so a scene measured over a different number of frames than another
      # still gives a number the two can be compared on.
      def self.work_in(result)
        return {} if result.frames.zero?

        result.lines.reject { |line| OUTSIDE.key?(line.name) }
              .to_h { |line| [line.name, (line.samples.to_f / result.frames).round] }
      end

      def self.build_result(profile, routines, held, reached = Reached.new(how: :boot, detail: nil),
                            tearing = nil, flicker = nil, tick_rates = [],
                            sound_drops = SoundDrops::Reading.unmeasured, video_copies = [], arrays: {})
        tally, outside = tally_by_routine(profile.pc, routines)
        time, time_outside = tally_by_routine(profile.cycles, routines)
        total = profile.samples
        awake = profile.cycles.sum { |_, spent| spent }

        lines = tally.sort_by { |_, seen| -seen }.map do |name, seen|
          Line.new(name: name, label: Messages::PlainWords.routine(name, arrays), samples: seen,
                   share: share(seen, total), time_share: share(time[name], awake),
                   where: where_of(routines[name]))
        end
        lines += outside.sort_by { |_, seen| -seen }.map do |region, seen|
          Line.new(name: region, label: OUTSIDE.fetch(region), samples: seen,
                   share: share(seen, total), time_share: share(time_outside[region], awake), where: region)
        end

        Result.new(frames: profile.frames, samples: total, fps: pictures_per_second(profile, 0),
                   idle_share: profile.idle_share.round(4), lines: lines,
                   unattributed: share(outside.sum { |_, seen| seen }, total), keys: held,
                   reached: reached, tearing: tearing, flicker: flicker, tick_rates: tick_rates,
                   sound_drops: sound_drops, video_copies: video_copies, late_passes: profile.late)
      end

      # What ran that is not a routine the author wrote, named by where it ran rather than
      # lumped together, because the difference is the whole use of the line. Code in the
      # console's own memory is the BIOS — which on this machine means the divide routine
      # almost every time, and that is worth knowing, since a hot divide is something an
      # author can do about (a table, or a different sum). "Somewhere else" is neither, and
      # if it is ever more than a rounding error something is wrong with the routine map.
      OUTSIDE = { bios: "the console's own code (mostly dividing)",
                  unmapped: "code with no routine recorded for it" }.freeze

      # Put each sampled address back against the routine whose span covers it. Routines never
      # overlap one another, but the setting up before the game loop holds the loops in it that
      # fill a list (see IR::Backends::GBA#setting_up_addresses), so the narrowest span that covers
      # an address is the one it is counted to. Returns the routines and, separately, what fell
      # outside them grouped by the memory it ran in.
      #
      # The spans' edges cut the addresses into cells, and every address in one cell is covered by
      # the same spans, so which routine a cell belongs to is worked out once — by the narrowest
      # span that covers it — and an address finds its cell by binary search. Looking through
      # every routine for every address cost most of a measured build of a big game. The tally is
      # filled in the order the addresses first reach each routine, as it always was.
      def self.tally_by_routine(counts, routines)
        narrowest_first = routines.sort_by { |_, span| [span.size, span.begin] }
        edges = routines.values.flat_map { |span| [span.begin, span.exclude_end? ? span.end : span.end + 1] }.uniq.sort
        owners = {}
        tally = Hash.new(0)
        outside = Hash.new(0)
        counts.each do |address, seen|
          cell_end = edges.bsearch_index { |edge| edge > address } # the edge that ends this address's cell
          owner = if cell_end&.positive?
                    owners.fetch(cell_end) { owners[cell_end] = narrowest_first.find { |_, span| span.cover?(address) }&.first }
                  end
          if owner
            tally[owner] += seen
          else
            outside[address < 0x0100_0000 ? :bios : :unmapped] += seen
          end
        end
        [tally, outside]
      end

      def self.share(part, total) = total.zero? ? 0.0 : (100.0 * part / total).round(1)

      # Which memory a routine ran from, worked out from the address it ran at.
      def self.where_of(span)
        return :unknown if span.nil?

        (span.begin & 0xFF00_0000) == Console::Hardware::IWRAM_START ? :quick_memory : :cartridge
      end

      def self.in_temp_rom(rom)
        Dir.mktmpdir do |dir|
          path = File.join(dir, "profile.gba")
          rom.write(path)
          return yield(path)
        end
      end

      # Print a profile: what the build made, then what the run measured — the dearest line
      # first, because that is the one worth looking at.
      def self.render(result, out: $stdout, rom: nil)
        printer = IR::Printer.for(out)
        # What the build made comes first, and it is here rather than under a verb of its own
        # because the two halves answer one question between them. The build says a routine
        # missed the quick memory by four tenths of a kilobyte; the run says that routine is
        # most of the frame. Either alone sends a reader the wrong way.
        if rom
          BuildReport.render(rom, out: out)
          printer.puts("")
          HiddenVariables.render(rom, printer)
          InstanceVariableNumbers.render(rom, printer)
        end
        printer.puts("where your frames went, measured over #{result.frames} frames#{held_keys_suffix(result.keys)}")
        # Which moment this is of, said out loud: the same cartridge measured on its title screen
        # and measured in its boss fight are different numbers about different code.
        printer.puts("  #{result.reached}")
        printer.puts("")
        printer.puts("  #{result.fps} frames a second#{frame_drop_suffix(result)}")
        printer.puts("  #{(result.idle_share * 100).round(1)}% of each frame spare")
        power_on_pass_line(result.power_on_pass, printer, result.frames)
        late_pass_line(result.late_passes, printer)
        gap_overrun_lines(result.gap_overruns, printer)
        gap_into_picture_lines(result.gaps_into_picture, result.gap_writes_missed, printer)
        shown_at_once_line(result, printer)
        result.late_hand_overs.each { |late| printer.puts("  #{HandOvers.message(late)}") }
        tearing_line(result.tearing, printer)
        flicker_line(result.flicker, printer)
        tick_rate_lines(result.tick_rates, printer)
        sound_drop_lines(result.sound_drops, printer)
        cut_off = Clipping.message(result.sound_cut_off)
        printer.puts("  #{cut_off}", severity: :bad) if cut_off
        colors_short_line(result.colors_short, printer)
        sprites_left_out_line(result.sprites_left_out, printer)
        video_copy_lines(result.video_copies, printer)
        printer.puts("")

        result.lines.each do |line|
          printer.cost_line(label_for(line), "#{line.share}% of the instructions, #{line.time_share}% of the time")
        end
        # A routine is called here by what the report's own lines call it.
        labels = result.lines.to_h { |line| [line.name, line.label] }
        split_hint_lines(result.split_hints, printer, labels)
        routine_line_lines(result.routine_lines, printer, labels)
      end

      # How many lines of one routine the report names; the rest are counted together.
      LINES_NAMED = 10

      # Each routine `lines:` asked for, by line (see RoutineLines): its part of the frame, then
      # each line with its part of the routine's time and of the frame's, busiest first.
      def self.routine_line_lines(routines, printer, labels = {})
        routines.each do |routine|
          printer.puts("")
          words = labels.fetch(routine.routine.to_s) { RoutineLines.words_for(routine.routine) }
          printer.puts("  #{words}, by line: #{routine.frame_share}% of the frame's time")
          width = routine.lines.first(LINES_NAMED).map { |line| line.source.length }.max.to_i
          routine.lines.first(LINES_NAMED).each do |line|
            printer.puts("    #{line.source.ljust(width)}  #{line.share}% of its time, #{line.frame_share}% of the frame's, " \
                         "#{counted(line.instructions, 'instruction')} a frame")
          end
          rest = routine.lines.drop(LINES_NAMED)
          unless rest.empty?
            printer.puts("    #{counted(rest.size, 'more line')}: #{rest.sum(&:share).round(1)}% of its time")
          end
          next if routine.outside_lines_share.zero?

          printer.puts("    entering and leaving it, outside every line: #{routine.outside_lines_share}% of its time")
        end
      end

      # Which part of a routine that missed the quick memory to make a `func` of (see
      # SplitHints): said by the line that wrote it, with how much of the time it holds and
      # whether it would fit. Said only where there is such a part.
      def self.split_hint_lines(hints, printer, labels = {})
        return if hints.nil? || hints.empty?

        printer.puts("")
        printer.puts("  these parts run from the cartridge, inside code too big for the quick memory:")
        hints.each do |hint|
          size = format("%.1fK", hint.bytes / 1024.0)
          words = labels.fetch(hint.routine.to_s) { Messages::PlainWords.routine(hint.routine) }
          printer.puts("    #{hint.source}, in #{words}: #{hint.share}% of " \
                       "that code's time and #{hint.frame_share}% of the frame's, #{size}.")
          if hint.fits
            printer.puts("      It fits in the quick memory. To make it run there, put this code in a `func`.")
          else
            printer.puts("      It does not fit: there is #{format('%.1fK', hint.room / 1024.0)} for it. " \
                         "To fit it, make a smaller part of it a `func`.")
          end
        end
      end

      # A routine's line says which memory it ran from, because that is worth about two and a
      # third times its speed and an author never chose it. What is not a routine says nothing —
      # its own name already shows where it was.
      def self.label_for(line)
        return line.label if OUTSIDE.key?(line.name)

        "#{line.label} — #{words_for(line.where)}"
      end

      def self.words_for(where)
        { quick_memory: "quick memory", cartridge: "cartridge" }.fetch(where, "somewhere else")
      end

      # Said only about passes that ended late. A pass waits for the next break between pictures,
      # so one that ends a line after a break began sleeps a whole picture; said as how many lines
      # sooner it had to end, because that is what keeps the picture.
      def self.late_pass_line(late, printer)
        return if late.nil? || late.empty?

        printer.puts("  #{late_pass_message(late)}", severity: :bad)
      end

      # The words for passes that ended +late+ lines into a break between pictures (each pass's lines).
      # The PlayStation's profile says them too (PS1Profiler).
      def self.late_pass_message(late)
        passes = late.one? ? "1 pass" : "#{late.size} passes"
        "#{passes} ended after the break between pictures began. Each one then waited a whole picture for " \
          "the next break. Ending #{lines_phrase(late)} sooner keeps the picture."
      end

      # Said only about passes whose gap after the wait ran past the next break (see GapOverrun):
      # the pass may have ended in time, so the late passes above do not name it, and the frame rate
      # alone says a picture was lost but not where.
      def self.gap_overrun_lines(overruns, printer)
        return if overruns.nil? || overruns.empty?

        printer.puts("  #{gap_overrun_message(overruns)}", severity: :bad)
      end

      # How many passes the gap line names by number before it counts the rest: a game whose every
      # gap runs over would otherwise list every pass of the run.
      GAP_OVERRUNS_NAMED = 5

      # The words for +overruns+, each a GapOverrun. A pass is named by its number in the run.
      def self.gap_overrun_message(overruns)
        lines = overruns.map(&:lines)
        lost = overruns.one? ? "there" : "each time"
        "In #{passes_named(overruns.map(&:pass))}, the screen updates after the wait ran #{lines_phrase(lines)} " \
          "past the next break between pictures. So the game lost a picture #{lost}. Ending these updates " \
          "#{counted(lines.max, 'line')} sooner keeps the picture."
      end

      # "pass 3", "passes 3, 4 and 9", "passes 3, 4, 5, 6, 7 and 12 more": +passes+ by number, the
      # first GAP_OVERRUNS_NAMED of them named.
      def self.passes_named(passes)
        if passes.one? then "pass #{passes.first}"
        elsif passes.size <= GAP_OVERRUNS_NAMED then "passes #{passes[0...-1].join(', ')} and #{passes.last}"
        else "passes #{passes.first(GAP_OVERRUNS_NAMED).join(', ')} and #{passes.size - GAP_OVERRUNS_NAMED} more"
        end
      end

      # Said only about passes whose gap after the wait changed the display on a row of the picture
      # (see GapIntoPicture): what changed late, and the rows, across every such pass. Each one is a
      # picture that can show a seam, however much time the pass had to spare.
      # +missed+ is how many runs of changes the emulator had no room for; above nought, a line says
      # the list is cut short.
      def self.gap_into_picture_lines(gaps, missed, printer)
        return if gaps.nil? || gaps.empty?

        gap_into_picture_message(gaps).each_line(chomp: true) { |line| printer.puts("  #{line}", severity: :bad) }
        return unless missed.to_i.positive?

        printer.puts("  This list is not complete: there was no room for #{counted(missed, 'more run')} of changes.",
                     severity: :bad)
      end

      # The words for +gaps+, each a GapIntoPicture: one line naming the passes, a line for each part
      # of the display with the rows it changed on in all of them, and what to do.
      def self.gap_into_picture_message(gaps)
        parts = gaps.flat_map(&:writes).group_by(&:part).map do |part, writes|
          rows = writes.map { |write| write.rows.first }.min..writes.map { |write| write.rows.last }.max
          "  #{LATE_WRITE_WORDS.fetch(part)}: #{rows_phrase(rows)}"
        end
        <<~WORDS.chomp
          In #{passes_named(gaps.map(&:pass))}, the screen updates after the wait went on into the picture. The screen drew some rows before these changed, so the picture can tear:
          #{parts.join("\n")}
          These must change in the break between pictures. Do less work between pictures, or do a big copy over more frames.
        WORDS
      end

      # "row 20", "rows 20 to 31".
      def self.rows_phrase(rows) = rows.first == rows.last ? "row #{rows.first}" : "rows #{rows.first} to #{rows.last}"

      # "3 lines", "1 to 9 lines": the least and the most of +lines+.
      def self.lines_phrase(lines) = "#{lines.minmax.uniq.join(' to ')} #{lines.max == 1 ? 'line' : 'lines'}"

      # How close the first pass after power-on came to one more break, said only on a run that saw
      # it whole. The setting up is in that pass, so it is the one a game makes longer each time it
      # declares more. Setting up that runs through a break or two is a choice a game can make; a
      # pass that ends a few lines into a break is not, since it loses a whole picture for those
      # lines, so only that one is said as bad.
      def self.power_on_pass_line(pass, printer, frames)
        return if pass.nil?

        unless pass.finished?
          return printer.puts("  the first pass after power-on did not end in the #{counted(frames, 'frame')} measured. " \
                              "To see how close it came to the break, measure more frames.")
        end

        later = pass.missed == 1 ? "a picture later" : "#{pass.missed} pictures later"
        if pass.ended_before.negative?
          lines = counted(-pass.ended_before, "line")
          printer.puts("  the first pass after power-on ended #{lines} into the break between pictures, so " \
                       "the game showed its first picture #{later}. Ending #{lines} sooner shows it a picture sooner.",
                       severity: :bad)
        elsif pass.missed.zero?
          printer.puts("  the first pass after power-on ended #{counted(pass.ended_before, 'line')} before the break " \
                       "between pictures")
        else
          printer.puts("  the first pass after power-on ran through #{counted(pass.missed, 'break')} between pictures, " \
                       "so the game showed its first picture #{later}. It ended " \
                       "#{counted(pass.ended_before, 'line')} before the next break")
        end
      end

      # "1 line", "3 lines".
      def self.counted(count, word) = count == 1 ? "1 #{word}" : "#{count} #{word}s"

      # What `late:` on a tear-free screen did over the measured frames: the pages it showed as
      # soon as they were done, which is what it buys, and how many of those were shown part way
      # down the picture, which is what it costs: each is a frame that may have torn.
      def self.shown_at_once_line(result, printer)
        shown = result.pages_shown_at_once
        return if shown.zero?

        pages = shown == 1 ? "1 page was" : "#{shown} pages were"
        part_way = result.pages_shown_part_way
        words = ["#{pages} late and shown at once, as `late:` says, in #{result.frames} frames.",
                 "Each one was not a whole picture late."]
        if part_way.positive?
          torn = part_way == 1 ? "1 of them was" : "#{part_way} of them were"
          words << "#{torn} shown part way down the picture, so the picture can tear on those frames."
        end
        words << if part_way.zero? then "All of them were shown between pictures, where nothing tears."
                 elsif part_way < shown then "The others were shown between pictures, where nothing tears."
                 end
        printer.puts("  #{words.compact.join(' ')}")
      end

      # Said only where a tear could be looked for. A screen that cannot tear says nothing here,
      # because "we did not look" must never read as "nothing was wrong".
      def self.tearing_line(tear, printer)
        return if tear.nil?

        if tear.torn?
          printer.puts("  the picture tore on #{tear.torn} of the #{tear.looked} frames looked " \
                       "at — up to #{tear.worst} rows showed before the game finished them",
                       severity: :bad)
        else
          printer.puts("  the picture held together on all #{tear.looked} frames looked at")
        end
      end

      # Said about a timer whose rate did not all arrive. One keeping up says nothing, and
      # neither does one too slow to judge over the window — a reading nobody could take must
      # never read as a clean one.
      #
      # What it does not claim, and why it is worded as a fact rather than a fault. The ticks
      # are counted, so the shortfall is real. Its CAUSE is not decidable from this number: a
      # handler too long to finish between two ticks drops them, and so does drawing, because a
      # transfer stalls the console and holds interrupts off while it runs — measured, an
      # ordinary full-screen clear costs about a fifth of a 4kHz timer's ticks all by itself.
      # Naming the handler would send somebody to rewrite the wrong code. See {TickRate}.
      def self.tick_rate_lines(ticks, printer)
        Array(ticks).select(&:short?).each do |tick|
          printer.puts("  the timer :#{tick.name} asked for #{tick.asked} ticks a second and is " \
                       "getting #{tick.got} — a tick that arrives while the last one is still " \
                       "being answered is dropped")
          printer.puts("  either the `on_tick` body is too long to finish between two ticks, or " \
                       "drawing is holding interrupts off — a transfer stalls the console while " \
                       "it runs")
        end
      end

      # Said about sounds the game asked for and did not get. A run that lost none says nothing,
      # and neither does a game that plays no samples — "we could not tell" must never read as
      # "nothing was wrong".
      #
      # The split is the second line because it is the only part the author can act on. How many
      # voices were sounding is not worth printing: a drop means all of them were, every time.
      # Who had them is what varies, and a song holding most of them is a decision somebody made
      # and can revisit — see {SoundDrops} for why this reports and does not warn.
      #
      # Said only where songs or sound effects really held some. With neither sounding the split is
      # "the game had all of them", which the first line has already said, and "held 0" is a
      # sentence about nothing. A song or effect note that finds no voice counts in the first line
      # the same as a game sound does.
      # Each kind of copy into video memory, dearest first. It is time the frame spends that no
      # routine line shows on its own, since the copy runs while the processor waits.
      def self.video_copy_lines(copies, printer)
        copies.each do |copy|
          printer.puts("  #{copy.bytes_per_frame} bytes a frame copied into video memory by #{copy.source} " \
                       "(#{copy.copies} copies)")
        end
      end

      # A sprite in another list's colours. The console lends the groups its sprites' own
      # colours leave over to the lists things on screen wear, and with more lists on screen at
      # once than groups the extra things are drawn in whatever a group holds. Said only when it
      # happened; a game that lends nothing has no count to say.
      def self.colors_short_line(short, printer)
        return if short.nil? || short.zero?

        printer.puts("  #{short} times, a sprite was drawn in the wrong colors: more lists of colors were on " \
                     "screen at once than the console has groups for", severity: :bad)
        printer.puts("  Each time is one sprite on one frame. To fix this, show fewer things with different " \
                     "lists at once, or give more of them the same list.")
      end

      # Sprites left out of a full table. A game with more sprites than the console's 128 places
      # copies the ones that show into the table each frame, front to back, and with more than
      # 128 showing the ones furthest back are not drawn on that frame. Said only when it
      # happened; a game whose sprites fit the table has no count to say.
      def self.sprites_left_out_line(left_out, printer)
        return if left_out.nil? || left_out.zero?

        printer.puts("  #{left_out} times, a sprite was not drawn: more than 128 sprites showed at once, and " \
                     "the console draws 128", severity: :bad)
        printer.puts("  Each time is one sprite on one frame, and the sprites furthest back are the ones left " \
                     "out. To fix this, show fewer things at once.")
      end

      def self.sound_drop_lines(drops, printer)
        return if drops.nil? || !drops.any?

        printer.puts("  #{drops.dropped} sounds did not play — every one of the " \
                     "#{drops.voices} mixer voices was busy", severity: :bad)
        return if drops.music_held.zero?

        printer.puts("  the music held #{drops.music_held} of them at the worst moment, and the game's own " \
                     "sounds held #{drops.game_held}. A recorded part of a song or a sound effect keeps a " \
                     "voice while its note sounds.")
      end

      # Said only on the screen where drawing can be lost — the tear-free one. Every other
      # screen says nothing, because "we did not look" must never read as "nothing was wrong".
      #
      # The wording is the author's, not the hardware's: they are told what the player sees
      # (pixels that change every frame and are never put right), where to look, and the two
      # things that fix it. "Page" does not appear, because nobody has to know the word to
      # understand that a screen holding two pictures needs the drawing put in both.
      def self.flicker_line(flicker, printer)
        return if flicker.nil? || !flicker.measured?

        unless flicker.losing?
          return printer.puts("  every drawing reached both of the screen's pictures")
        end

        at = flicker.first
        printer.puts("  #{flicker.pixels} pixels flicker — they show one thing on one frame and " \
                     "another on the next, starting at (#{at[0]}, #{at[1]})",
                     severity: :bad)
        printer.puts("  this screen keeps two pictures and shows them in turn, so drawing that " \
                     "ADDS to what is already there reaches only one of them")
        printer.puts("  to fix this, draw the whole picture every frame — or, for a part that " \
                     "changes now and then, use `redraw_on_change`")
      end

      def self.held_keys_suffix(keys) = keys.empty? ? "" : ", holding #{keys.map(&:to_s).join(' + ').upcase}"

      def self.frame_drop_suffix(result)
        result.dropping_frames? ? " — the game is not finishing its work in every frame" : ""
      end
    end
  end
end
