# frozen_string_literal: true

require "zlib"

module VBlank
  module Playthroughs
    # The presses of a playthrough, written down: which buttons were down on each frame, and
    # the frame each named moment fell on.
    #
    # A script sets out what to do; a tape records what was done. The difference matters the moment
    # a script watches the game: "walk right until the door" is as many frames as this game
    # took to reach the door, and the tape holds that number. So a tape is the same presses
    # on the same frames whatever it is played on — which is what lets two cartridges be
    # given exactly the same game to play, and their pictures laid side by side.
    #
    #   tape = walk.play(cartridge).tape
    #   tape.write("walk.tape")
    #   Tape.read("walk.tape").play(another_cartridge) { |moment, game| ... }
    #
    # It is plain text, a line for each stretch of frames with the same buttons down, so a
    # person can read one and a change to one shows as a change to a few lines:
    #
    #   vblank tape 1
    #   recorded on: HERO 0x5C0FFEE5
    #   starts from: power-on
    #
    #   10 -
    #   1 down
    #   1 -
    #   20 right up
    #   moment walked
    #
    # Three lines of heading, always those three and in that order. Then a count and the
    # buttons down for that many frames, `-` for none; and a moment on a line of its own,
    # naming the frame the line before it ended on.
    #
    # What it was recorded on is for a person. The cartridge's title and a checksum of its
    # bytes show which game and which build the tape came from. Nothing checks them against
    # the cartridge it is played on: playing a tape on a different cartridge is the point.
    #
    # Where it started is held to. The third line reads `power-on`, or `a save` for a
    # cartridge that held one when the console was switched on, and either can end
    # ` after a lead-in`. The same presses from anywhere else are a different game, so a
    # tape recorded from a save is played from one, and one recorded after a lead-in
    # after one.
    #
    # +steps+ are the lines in order — each a Hold, a Moment or, on a tape of passes, an Until: the
    # same steps a script is made of, so a tape is played by the same playing a script is.
    #
    # A tape can count passes of the game loop in place of frames (+in_passes+, and see
    # PassStepper), and then a line's count is passes and a moment names a pass. One extra
    # line of heading marks it, `counts: passes`, or `counts: variable steps` for a variable of the
    # game. Such a tape plays the same game at any speed on any way of running it, where a tape of
    # frames holds its presses to one cartridge's timing. A tape of frames does not have the line.
    #
    # A tape of passes can wait on the game, for a stretch its count does not move on (a title, a fade,
    # a tally): a line `until screen is 3: 1 start, 1 -` repeats the presses after the colon, counted
    # in frames, until the variable reads the number (Playthrough::Until). It is the same line on any
    # build, however long that build's stretch, so it is kept as it is. A tape of frames has no such
    # line: what it holds is the frames the step took.
    #
    # A tape of a match played by several machines (Network::Lockstep#tape) holds the match as well
    # (+match+, a Match), on a line of heading after the counts: `match: 2 players, seed 1234567`.
    # Every machine of a match sees all its players connected from the first pass that reads
    # buttons, whoever has pressed one, and adds the host's seed to the game's random numbers once the
    # game has set itself up; the same presses without either are another game. Only the interpreter
    # plays a game as a match (Reference#play_as_match), so a tape of one plays there and is refused
    # anywhere else. A tape with no such line, every tape written before matches kept theirs, has none.
    #
    # A tape of a playing given a seed of its own (Playthrough#play's `seed:`) holds it (+seed+), on a
    # line of heading after the match's: `seed: 4`. The seed is added to the game's random numbers once
    # the game has set itself up, so the same presses without it are another game: such a tape plays
    # with its seed, on the ways that take one (Playthrough::SEEDED_WAYS), and is refused anywhere else.
    Tape = Data.define(:title, :checksum, :starts_from, :steps, :in_passes, :match, :seed)

    class Tape
      # What a tape's file opens with: what it is, and which way of writing one this is.
      FIRST_LINE = "vblank tape 1"

      # How a stretch of frames with no button down is written.
      NOTHING_DOWN = "-"

      # The line of heading a tape of passes has, and what it can hold.
      COUNTS = "counts: "
      COUNTS_PASSES = "passes"
      COUNTS_VARIABLE = "variable "

      # The word a line of a tape of passes starts with when it waits on the game (Playthrough::Until),
      # and the line as a whole: `until screen is 3 within 600: 1 start, 1 -`, where the within and the
      # presses after the colon can each be left out.
      UNTIL_WORD = "until"
      UNTIL_LINE = /\Auntil (\S+) is (-?\d+)(?: within ([1-9]\d*))?(?::(.*))?\z/

      # What a variable of the game can be called, as a tape names it.
      VARIABLE_NAME = /\A[A-Za-z_][A-Za-z0-9_]*\z/

      # The match a tape replays: how many players it had, and the seed the host picked.
      Match = Data.define(:players, :seed) do
        def heading_line = "#{MATCH_LINE}#{players} players, seed #{seed}"
      end

      # The line of heading a tape of a match has, and what follows it.
      MATCH_LINE = "match: "
      MATCH_SAID = /\A(\d+) players, seed (-?\d+)\z/

      # The way of running a game that plays it as a match, which a tape of a match plays on.
      MATCH_WAY = "interpreter"

      # The line of heading a tape of a seeded playing has, and what follows it.
      SEED_LINE = "seed: "
      SEED_SAID = /\A-?\d+\z/

      # Where a playthrough starts, as the tape records it: the console switched on with a
      # cartridge nobody has played, or with one holding a save. A save is recorded with a
      # checksum of its bytes, like the cartridge's, for a person to tell which save the
      # tape goes with. The save itself is not in the tape: a tape is the presses, and
      # played on another cartridge it wants that one's own.
      #
      # And it records whether a lead-in was played first, with ` after a lead-in` on the
      # end of either. The lead-in's presses are not on the tape — a lead-in is how this
      # cartridge gets to where the playing begins, and another cartridge has its own —
      # so all the tape can record is that there was one.
      POWER_ON = "power-on"
      A_SAVE = /\Aa save 0x\h{8}\z/
      AFTER_A_LEAD_IN = " after a lead-in"

      # The tape of +steps+ played on +cartridge+. What it records as its cartridge is the
      # title in the cartridge's own header and a checksum of every byte of it. +save+ is
      # the save memory the cartridge held when the console was switched on, or nil, and
      # +led_in+ whether a lead-in was played before the first of the steps. +in_passes+ is
      # what the tape counts, nil for frames, +match+ the Match it replays, nil for none, and +seed+ the
      # playing's own seed, nil for none.
      def self.recorded_on(cartridge, steps, save:, led_in: false, in_passes: nil, match: nil, seed: nil)
        title, checksum = title_and_checksum_of(cartridge)
        new(title: title, checksum: checksum, starts_from: start_said(save: save, led_in: led_in), steps: steps,
            in_passes: in_passes, match: match, seed: seed)
      end

      # Where a playing started, as a tape records it. +save+ is the save memory the
      # cartridge held as the console was switched on, or nil, and +led_in+ whether a
      # lead-in was played first.
      def self.start_said(save:, led_in:)
        from = save ? format("a save 0x%08X", Zlib.crc32(save.to_sav)) : POWER_ON
        "#{from}#{AFTER_A_LEAD_IN if led_in}"
      end

      # Whether +said+ is a way a tape can record where it started.
      def self.valid_start?(said)
        from = said.delete_suffix(AFTER_A_LEAD_IN)
        from == POWER_ON || A_SAVE.match?(from)
      end

      # The same presses, marked as started somewhere else: what a comparison writes
      # down for a cartridge it started its own way.
      def started_from(save:, led_in:) = with(starts_from: Tape.start_said(save: save, led_in: led_in))

      # What a person tells one cartridge from another by: the title in its own heading,
      # and a checksum of every byte of it, which shows which build of that game it is.
      # Each kind of cartridge keeps its title somewhere else in its header, so it is asked.
      # A game that was not built into a cartridge has no bytes, and gives a checksum of its own.
      def self.title_and_checksum_of(cartridge)
        checksum = cartridge.is_a?(UnbuiltGame) ? cartridge.checksum : Zlib.crc32(cartridge.buffer)
        [printable(cartridge.header_title), checksum]
      end

      # Those two as they are written for a person, on a tape and in a report: `HERO 0x5C0FFEE5`.
      def self.label(title, checksum) = "#{title} #{format('0x%08X', checksum)}"
      def self.label_of(cartridge) = label(*title_and_checksum_of(cartridge))

      # The cartridge this tape was recorded on, written the same way.
      def recorded_on_label = Tape.label(title, checksum)

      # A header's title as a line a person can read. The header holds twelve bytes, padded
      # with noughts, and a cartridge somebody else made can hold anything in them — so a
      # byte that is not a printable letter is written as `?`.
      def self.printable(header_title)
        header_title.b.delete("\0").gsub(/[^\x20-\x7E]/n, "?").strip.encode("UTF-8")
      end

      # The tape in the file at +path+.
      def self.read(path)
        raise ArgumentError, "There is no tape file at #{path}. Give the path of a file that `Tape#write` wrote." unless File.file?(path)

        parse(File.read(path), from: path)
      end

      # The tape +text+ is. +from+ names where the text came from, for an error to name.
      def self.parse(text, from: "This text") = Reader.new(text, from).read_tape

      # A tape holds nothing but names and numbers, and is made so that every core can read
      # it: it can be kept in a constant, and handed from one Ractor to another.
      def initialize(title:, checksum:, starts_from:, steps:, in_passes: nil, match: nil, seed: nil)
        super(**Ractor.make_shareable({ title: title.dup, checksum: checksum, starts_from: starts_from.dup, steps: steps.dup,
                                        in_passes: in_passes, match: match, seed: seed }))
      end

      # A tape of a seeded playing plays only where the seed is added, which nothing that plays a
      # cartridge frame by frame does. +what+ names what was asked, in the middle of a sentence.
      def refuse_seed_frame_by_frame!(what)
        return if seed.nil?

        raise ArgumentError, "This tape starts the random numbers at seed #{seed}, and #{what} plays a cartridge, which " \
                             "cannot add a seed. To fix this, record the tape with no seed, on a cartridge built " \
                             "with the seed it needs."
      end

      # Play the tape on +cartridge+, exactly as a playthrough plays its script: the block is
      # handed each moment's name and the running cartridge, and what comes back is the same.
      #
      # A tape recorded from a save is played from one, and one recorded after a lead-in
      # is played after one: from anywhere else it would be the same presses on a
      # different game.
      #
      # +starting_after+ is a frame of the tape, by its number or by the name of one of its moments,
      # that the playing starts after: the cartridge is brought to that frame without being looked
      # at, and played on from the frame after. With +snapshots+ (a SnapshotCache) it is put there
      # from a snapshot of its console, made the first time and loaded every time after, so a
      # playing of a moment deep in a tape costs the frames after it; without, it is played there
      # from power-on. The tape, the moments and the game at the end are the same as from power-on.
      # A moment at or before the start is on the tape that comes back, and its block is not handed
      # the game, which is not there yet; it has no picture either. Only the cartridge in its
      # emulator starts so, from power-on or a save, with no lead-in and no window.
      def play(cartridge, save: nil, lead_in: nil, pictures_in: nil, on: nil, window: nil, starting_after: nil,
               snapshots: nil, progress: Messages::Progress.silent, on_crowded_row: nil, &at_each_moment)
        refuse_missing_save!(save)
        refuse_missing_lead_in!(lead_in)
        refuse_match_elsewhere!(on)
        start = start_for_playing(starting_after, snapshots, lead_in: lead_in, on: on, window: window)
        Playthrough::Playing.play(title, steps, cartridge, save: save, lead_in: lead_in, pictures_in: pictures_in, on: on,
                                                           window: window, in_passes: in_passes, match: match, seed: seed,
                                                           start: start, progress: progress, on_crowded_row: on_crowded_row,
                     &at_each_moment)
      end

      # A start a tape can give is a frame of it, a whole number 1 or more, or a moment's name; nil is
      # none. What a comparison, a probe, a playing and a film side each take as `starting_after:`.
      def self.refuse_unusable_start!(starting_after)
        return if starting_after.nil? || starting_after.is_a?(Symbol) || (starting_after.is_a?(Integer) && starting_after >= 1)

        raise ArgumentError, "`starting_after:` was #{starting_after.inspect}. It must be a frame of the tape, a whole " \
                             "number 1 or more, or the name of one of its moments."
      end

      # The frame +starting_after+ names on this tape: a number, or the frame of the moment it names;
      # 0 for nil, which is power-on. +last_allowed+ is the last frame a start can be.
      def start_frame(starting_after, last_allowed: frames)
        Tape.refuse_unusable_start!(starting_after)
        return 0 if starting_after.nil?

        frame = if starting_after.is_a?(Symbol)
                  moments.fetch(starting_after) do
                    raise ArgumentError, "`starting_after:` names the moment #{starting_after.inspect}, and the tape has " \
                                         "no moment of that name. Its moments are #{moments.keys.map(&:inspect).join(', ')}."
                  end
                else
                  starting_after
                end
        return frame if frame <= last_allowed

        left = last_allowed < frames ? " Nothing is left to play after the tape's last." : ""
        raise ArgumentError, "`starting_after:` is frame #{frame}, and the tape plays #{frames} frames.#{left} " \
                             "To fix this, give a frame of the tape, #{last_allowed} or less."
      end

      # Where a playing of this tape starts (a Playthrough::StartAfter), or nil for power-on.
      private def start_for_playing(starting_after, snapshots, lead_in:, on:, window:)
        Playthrough.refuse_unusable_start!(starting_after, snapshots, what: "The playing")
        return nil if starting_after.nil?

        said = []
        said << "`lead_in:`" if lead_in
        said << "`on: #{on.inspect}`" if on && on != LoweredGame::EMULATOR
        said << "`window:`" if window
        said << "a tape that counts passes" if in_passes
        unless said.empty?
          raise ArgumentError, "The playing was given `starting_after:` and #{said.join(' and ')}. A playing that starts " \
                               "after a frame plays the cartridge in its emulator, from power-on or a save. Remove " \
                               "#{said.size == 1 ? 'it' : 'them'}, or remove `starting_after:`."
        end
        frame = start_frame(starting_after)
        Playthrough::StartAfter.new(frame: frame, presses: SnapshotCache.presses_up_to(self, frame), snapshots: snapshots)
      end

      # A tape of a match plays the same game only where the game is played as that match.
      private def refuse_match_elsewhere!(on)
        return if match.nil? || on == MATCH_WAY

        raise ArgumentError, "This tape is of a match. Only the interpreter plays a game as a match, with the seed and " \
                             "the players of the match. On #{on || 'the emulator'}, the same presses play a different " \
                             "game. To fix this, play the tape on the interpreter: `on: \"#{MATCH_WAY}\"`, or " \
                             "`--on #{MATCH_WAY}`."
      end

      # Play the tape on +first+ and on +second+ together, comparing the two pictures after
      # every frame. +settings+ set how alike they have to be, and which stretches of the
      # tape are not looked at (see Comparison).
      #
      # A tape recorded from a save is compared from one (`save:`), and one recorded after
      # a lead-in with a lead-in for each cartridge (`lead_ins:`).
      def compare(first, second, **settings)
        refuse_seed_frame_by_frame!("a comparison")
        refuse_compare_of_passes!
        refuse_missing_save!(save_for_both(settings), "tape.compare(first, second, save: ...)")
        refuse_missing_lead_in!(Array(settings[:lead_ins]).compact.first, "tape.compare(first, second, lead_ins: [..., ...])")
        refuse_settings_of_scripts!(settings)
        Comparison.new(first, second, moments.keys, **settings).run(self)
      end

      # Write one picture of one frame on two cartridges at +path+: the tape played on
      # +first+ and on +second+ as far as the frame +at+, and their two screens there side
      # by side with the difference between them (see Comparison::PictureRequest). +at+ is
      # the frame, by its number or by the name of a moment, and +difference+ whether the
      # picture marks where the two differ. +settings+ are the ones of a comparison that a
      # picture has a use for (see Comparison::PICTURE_SETTINGS). The path is handed back.
      #
      # A tape recorded from a save or after a lead-in is given them here, as it is for a
      # comparison.
      def write_side_by_side_picture(first, second, path, at: nil, difference: true, **settings)
        refuse_seed_frame_by_frame!("a picture of two cartridges")
        refuse_compare_of_passes!
        refuse_missing_save!(save_for_both(settings),
                             "tape.write_side_by_side_picture(first, second, path, at: ..., save: ...)")
        refuse_missing_lead_in!(Array(settings[:lead_ins]).compact.first,
                                "tape.write_side_by_side_picture(first, second, path, at: ..., lead_ins: [..., ...])")
        request = Comparison::PictureRequest.new(path, at: at, difference: difference)
        Comparison.for_picture(first, second, moments.keys, **settings).write_picture_of_tape(self, request)
      end

      # A comparison looks at two cartridges frame by frame, and two cartridges take different
      # frames over the same passes.
      private def refuse_compare_of_passes!
        return unless in_passes

        raise ArgumentError, "This tape counts passes, and a comparison plays two cartridges frame by frame. To compare " \
                             "two cartridges, use a tape of frames, or `same: :script` on the playthrough."
      end

      # The same game as a tape of frames, for +cartridge+ alone: a tape of passes played once on it,
      # with each line holding the frames its passes took there. A tape of frames comes back as it
      # is. What comes back is as strict as any tape of frames, and this tape stays the master.
      def in_frames_on(cartridge)
        refuse_seed_frame_by_frame!("writing it as frames")
        return self unless in_passes

        cartridge = Playthrough.cartridge_from(cartridge)
        refuse_export_from_elsewhere!
        refuse_match_elsewhere!(nil)
        Playthrough.refuse_unusable_pass_count!(cartridge, in_passes)
        running = Playthrough.power_on(cartridge, count_passes: in_passes == true)
        stepper = PassStepper.new(running, in_passes)
        taping = Taping.new
        steps.each do |step|
          case step
          when Playthrough::Moment then taping.moment(step.name)
          when Playthrough::Until then repeat_until_on(running, step, taping)
          else hold_on(stepper, step, taping)
          end
        end
        Tape.recorded_on(cartridge, taping.steps, save: nil)
      end

      # A step that waits on the game, played a frame at a time, its frames on the tape of frames.
      private def repeat_until_on(running, step, taping)
        held = step.play_pattern(running, running) { |buttons| taping.hold(buttons, 1) }
        raise step.gave_up(title: title, frame: taping.frames, game: running) unless held
      end

      # Whether a line of the tape waits on the game (Playthrough::Until), which only a playing that reads
      # the game can play.
      def waits_on_game? = steps.any?(Playthrough::Until)

      private def hold_on(stepper, step, taping)
        before = stepper.frames_played
        stepper.step(step.frames, keys: Playthrough.key_mask(step.buttons))
        taping.hold(step.buttons, stepper.frames_played - before)
      end

      # Write the tape as a script for mGBA at +path+ (see TapeExport), for +cartridge+. +pictures_in+
      # is a folder for mGBA to write the screen at each moment into, to lay beside the pictures
      # here. The path is handed back.
      def write_mgba_script(cartridge, path, pictures_in: nil)
        File.binwrite(path, TapeExport.mgba_script(exported_on(cartridge), pictures_in: pictures_in))
        path
      end

      # Write the tape as a BizHawk movie at +path+ (see TapeExport), for +cartridge+. The path is
      # handed back.
      def write_bizhawk_movie(cartridge, path)
        cartridge = Playthrough.cartridge_from(cartridge)
        File.binwrite(path, TapeExport.bizhawk_movie(exported_on(cartridge), cartridge))
        path
      end

      private def exported_on(cartridge)
        cartridge = Playthrough.cartridge_from(cartridge)
        refuse_export_from_elsewhere!
        unless cartridge.console == Console::ADVANCE.name
          raise ArgumentError, "A tape is written out for another emulator for a Game Boy Advance cartridge only, and this " \
                               "one is for #{cartridge.console}. To fix this, give a Game Boy Advance cartridge."
        end
        in_frames_on(cartridge)
      end

      private def refuse_export_from_elsewhere!
        return unless recorded_from_save? || recorded_after_lead_in?

        raise ArgumentError, "This tape starts from #{starts_from}. An export starts from power-on with empty save memory, " \
                             "so it would play another game. To fix this, record a tape from power-on."
      end

      # The settings that only mean something of a script played on each cartridge by
      # itself. They are refused here, as a tape's own mistake, before the comparison
      # reads the rest and says something about a script that is not there.
      private def refuse_settings_of_scripts!(settings)
        asked = if settings[:same] == :script
                  "`same: :script`"
                elsif settings.key?(:frames_apart)
                  "`frames_apart:`"
                end
        return unless asked

        raise ArgumentError, "#{asked} was given to a tape. A tape holds the presses that were made and no script, " \
                             "so it cannot play each cartridge by itself. Compare the playthrough's script: " \
                             "`walk.compare(first, second, same: :script)`."
      end

      def recorded_from_save? = !starts_from.start_with?(POWER_ON)
      def recorded_after_lead_in? = starts_from.end_with?(AFTER_A_LEAD_IN)

      # +how+ is how the call that was made is written with the save in it.
      # A comparison's save as far as a tape recorded from a save needs one: `save:`, or `saves:`
      # when it gives one to each cartridge, since each plays the tape from its own start.
      private def save_for_both(settings)
        saves = settings[:saves]
        return settings[:save] unless saves.is_a?(Array) && saves.size == 2

        saves if saves.all?
      end

      private def refuse_missing_save!(save, how = "tape.play(cartridge, save: ...)")
        return unless recorded_from_save? && save.nil?

        raise ArgumentError, "This tape was recorded on a cartridge that started from a save. From power-on, the same " \
                             "presses play a different game. Give the save to start from: `#{how}`."
      end

      private def refuse_missing_lead_in!(lead_in, how = "tape.play(cartridge, lead_in: ...)")
        return unless recorded_after_lead_in? && lead_in.nil?

        raise ArgumentError, "This tape was recorded after a lead-in, which is not on the tape. With no lead-in, the same " \
                             "presses start in a different place. Give the lead-in to play first: `#{how}`."
      end

      # The tape as far as +frame+ and no further: the same presses, ending on that frame. It
      # is how a moment part way through is got back to — play this, and the cartridge is
      # on that frame. A hold the frame falls inside is cut short there. A moment is kept
      # when the frame it names was played, the last frame included. A frame past the end
      # of the tape is the whole tape.
      def up_to(frame)
        refuse_frame_below_one!(frame)
        with(steps: steps_up_to(frame))
      end

      private def refuse_frame_below_one!(frame)
        return if frame.is_a?(Integer) && frame >= 1

        raise ArgumentError, "A tape was asked for its frames up to #{frame.inspect}. Frames are counted from 1, " \
                             "so give a whole number, 1 or more."
      end

      # A moment after a hold that was cut short named a later frame than the cut, so
      # nothing after the cut is kept. One after a hold that ended on the frame names that
      # frame, and is.
      private def steps_up_to(frame)
        played = 0
        steps.each_with_object([]) do |step, kept|
          left = frame - played
          return kept if left.zero? && step.frames.positive?
          return kept << step.with(frames: left) if step.frames > left

          kept << step
          played += step.frames
        end
      end

      # A run of frames with the same buttons down: +frames+ is the range of them,
      # counted from 1, and +buttons+ what was down.
      Stretch = Data.define(:frames, :buttons)

      # What was down on each of the frames +frames+, a range of frame numbers: one
      # Stretch for each run of them with the same buttons down, in order. A moment
      # between two lines of the same buttons does not split a run, since a moment is
      # no frames long; and a run that reaches outside the range is cut to it.
      def presses_within(frames)
        ends_on = 0
        steps.each_with_object([]) do |step, runs|
          next if step.frames.zero?

          starts_on = ends_on + 1
          ends_on += step.frames
          inside = [starts_on, frames.begin].max..[ends_on, frames.end].min
          next if inside.none?

          longer = runs.last&.buttons == step.buttons
          longer ? runs[-1] = runs.last.with(frames: runs.last.frames.begin..inside.end) : runs << Stretch.new(frames: inside, buttons: step.buttons)
        end
      end

      # How many frames the tape plays.
      def frames = steps.sum(&:frames)

      # The frame each named moment falls on, counted from 1.
      def moments
        played = 0
        steps.each_with_object({}) do |step, found|
          played += step.frames
          step.names.each { |name| found[name] = played }
        end
      end

      # The tape as the text of a file.
      def to_s
        heading = [FIRST_LINE, "recorded on: #{recorded_on_label}", "starts from: #{starts_from}", *counts_line,
                   *match&.heading_line, *("#{SEED_LINE}#{seed}" if seed), ""]
        (heading + steps.map(&:tape_line)).join("\n") << "\n"
      end

      # What a tape of passes records that it counts, and nothing for a tape of frames.
      private def counts_line
        return [] unless in_passes

        ["#{COUNTS}#{in_passes == true ? COUNTS_PASSES : "#{COUNTS_VARIABLE}#{in_passes}"}"]
      end

      # Write the tape to +path+, which is handed back.
      def write(path)
        File.binwrite(path, to_s)
        path
      end

      # A tape being made, a line at a time — by a playing as it plays, and by a file as it
      # is read. Frames with the same buttons down run on from the ones before, so a wait
      # that watched the game for ninety frames is one line of ninety and not ninety of one;
      # and the buttons of a line are in the console's own order, so the same presses are
      # the same tape however they were written.
      class Taping
        attr_reader :steps, :frames

        def initialize
          @steps = []
          @frames = 0
        end

        def hold(buttons, frames)
          held = Playthrough.in_console_order(buttons)
          longer = @steps.last&.extended_by(held, frames)
          longer ? @steps[-1] = longer : @steps << Playthrough::Hold.new(buttons: held, frames: frames)
          @frames += frames
        end

        # Takes off the end of the last hold the frames after +frames+, for a game that stopped with
        # an error part way through it.
        def end_at(frames)
          extra = @frames - frames
          return unless extra.positive?

          last = @steps.pop
          @steps << last.with(frames: last.frames - extra)
          @frames = frames
        end

        def moment(name) = @steps << Playthrough::Moment.new(name: name)

        # A step that waits on the game, for a tape of passes, where it is a line of its own.
        def add_until(step) = @steps << step

        # Whether a line that plays has been written: a moment needs one before it.
        def any_played? = @frames.positive? || @steps.any?(Playthrough::Until)

        # Every moment named so far.
        def names = @steps.flat_map(&:names)

        # The buttons held on each frame so far, one key mask a frame.
        def keys_by_frame
          @steps.grep(Playthrough::Hold).flat_map { |hold| Array.new(hold.frames, Playthrough.key_mask(hold.buttons)) }
        end
      end

      # One reading of a tape's text. A tape is written by a program and read back by one, but
      # it is also a file a person can open and change, so every line that cannot be read is
      # an error saying which line, what is on it, and what a line there has to look like.
      class Reader
        def initialize(text, from)
          @lines = text.lines.map(&:strip)
          @from = from
          @taping = Taping.new
        end

        def read_tape
          refuse_unknown_first_line!
          title, checksum = read_recorded_on
          starts_from = read_starts_from
          @heading_lines = HEADING_LINES
          in_passes = @in_passes = read_counts
          match = read_match
          seed = read_seed
          @lines.each_with_index.drop(@heading_lines).each { |line, at| read_step(line, at + 1) }
          Tape.new(title: title, checksum: checksum, starts_from: starts_from, steps: @taping.steps, in_passes: in_passes,
                   match: match, seed: seed)
        end

        private

        HEADING_LINES = 3
        private_constant :HEADING_LINES

        def refuse_unknown_first_line!
          return if @lines.first == FIRST_LINE

          found = @lines.empty? ? "The file is empty." : "Line 1 is #{@lines.first.inspect}."
          raise ArgumentError, "#{@from} is not a tape. A tape starts with the line `#{FIRST_LINE}`. #{found}"
        end

        def read_recorded_on
          said = @lines[1].to_s.match(/\Arecorded on: (.*) 0x(\h{8})\z/) or
            raise_unreadable_line!(2, "Line 2 must say what the tape was recorded on, like `recorded on: HERO 0x5C0FFEE5`.")
          [said[1], said[2].to_i(16)]
        end

        def read_starts_from
          said = @lines[2].to_s.delete_prefix("starts from: ")
          return said if @lines[2] != said && Tape.valid_start?(said)

          raise_unreadable_line!(3, "Line 3 must say where the playthrough starts: `starts from: #{POWER_ON}`, " \
                                    "or `starts from: a save 0x5C0FFEE5` with the checksum of the save. " \
                                    "Either can end with `#{AFTER_A_LEAD_IN.strip}`.")
        end

        # What the optional fourth line names as what the tape counts, or nil for frames.
        def read_counts
          line = @lines[@heading_lines].to_s
          return unless line.start_with?(COUNTS)

          @heading_lines += 1
          said = line.delete_prefix(COUNTS)
          return true if said == COUNTS_PASSES

          name = said.delete_prefix(COUNTS_VARIABLE)
          return name.to_sym if said != name && !name.empty?

          raise_unreadable_line!(@heading_lines, "Line 4 must say what the tape counts: `#{COUNTS}#{COUNTS_PASSES}`, " \
                                                 "or `#{COUNTS}#{COUNTS_VARIABLE}steps` with the name of a variable.")
        end

        # The match the tape replays, from the optional line after the counts, or nil for none.
        def read_match
          line = @lines[@heading_lines].to_s
          return unless line.start_with?(MATCH_LINE)

          @heading_lines += 1
          said = line.delete_prefix(MATCH_LINE).match(MATCH_SAID)
          return Match.new(players: said[1].to_i, seed: said[2].to_i) if said

          raise_unreadable_line!(@heading_lines, "This line must give the players and the seed of the match, " \
                                                 "like `#{Match.new(players: 2, seed: 1_234_567).heading_line}`.")
        end

        # The playing's own seed, from the optional line after the match's, or nil for none.
        def read_seed
          line = @lines[@heading_lines].to_s
          return unless line.start_with?(SEED_LINE)

          @heading_lines += 1
          said = line.delete_prefix(SEED_LINE)
          return said.to_i if SEED_SAID.match?(said)

          raise_unreadable_line!(@heading_lines, "This line must give the seed the playing added to the random " \
                                                 "numbers, as a whole number, like `#{SEED_LINE}4`.")
        end

        def read_step(line, number)
          return if line.empty? || line.start_with?("#")

          first, *rest = line.split
          return read_moment(rest.join(" "), number) if first == "moment"
          return read_until(line, number) if first == UNTIL_WORD

          unless first.match?(/\A[1-9]\d*\z/)
            raise_unreadable_line!(number, "A line must start with how many frames it lasts, as a whole number, 1 or more.")
          end
          @taping.hold(buttons_named(rest, number), first.to_i)
        end

        UNTIL_EXAMPLE = "`until screen is 3: 1 start, 1 -`"
        private_constant :UNTIL_EXAMPLE

        # A line that waits on the game. Its presses are counted in frames, as the step plays them, so
        # it is read only on a tape of passes: a tape of frames holds the frames such a step took.
        def read_until(line, number)
          unless @in_passes
            raise_unreadable_line!(number, "An `#{UNTIL_WORD}` line plays only on a tape that counts passes. Add the " \
                                           "line `#{COUNTS}#{COUNTS_PASSES}` or `#{COUNTS}#{COUNTS_VARIABLE}steps` " \
                                           "after line 3, or write the frames as counts.")
          end
          said = line.match(UNTIL_LINE)
          unless said && VARIABLE_NAME.match?(said[1])
            raise_unreadable_line!(number, "An `#{UNTIL_WORD}` line names a variable and a whole number, then " \
                                           "the presses to repeat after a colon, like #{UNTIL_EXAMPLE}. " \
                                           "Without a colon, nothing is pressed.")
          end
          @taping.add_until(Playthrough::Until.new(var: said[1].to_sym, value: said[2].to_i,
                                                   pattern: pattern_said(said[4], number),
                                                   within: said[3] ? said[3].to_i : Playthrough::Until::LONGEST))
        end

        # The presses after an `until` line's colon: holds parted by commas, each written as a line of
        # frames is.
        def pattern_said(text, number)
          return [] if text.nil?

          text.split(",").map do |hold|
            count, *words = hold.split
            unless count&.match?(/\A[1-9]\d*\z/)
              raise_unreadable_line!(number, "After the colon, each press starts with how many frames it lasts, " \
                                             "as a whole number, 1 or more, like #{UNTIL_EXAMPLE}.")
            end
            Playthrough::Hold.new(buttons: Playthrough.in_console_order(buttons_named(words, number)), frames: count.to_i)
          end
        end

        def buttons_named(words, number)
          raise_unreadable_line!(number, "After the count, name the buttons that are down, or write `#{NOTHING_DOWN}` for none.") if words.empty?
          return [] if words == [NOTHING_DOWN]

          if words.include?(NOTHING_DOWN)
            raise_unreadable_line!(number, "`#{NOTHING_DOWN}` means no button is down. Write `#{NOTHING_DOWN}` alone, or name the buttons.")
          end
          names = words.map(&:to_sym)
          unknown = (names - Playthrough.pressable_buttons).first or return names

          raise_unreadable_line!(number, "#{unknown.to_s.inspect} names a button the console does not have. " \
                                         "The buttons are #{Playthrough.pressable_button_words(as_symbols: false)}.")
        end

        # The rules are Moment's own, shared with a script; the words are a tape's.
        def read_moment(name, number)
          problem = Playthrough::Moment.problem_with(name.to_sym, named: @taping.names, any_frames: @taping.any_played?)
          return @taping.moment(name.to_sym) unless problem

          raise_unreadable_line!(number, format(MOMENT_PROBLEMS.fetch(problem), name: name))
        end

        MOMENT_PROBLEMS = {
          not_a_plain_name: "A moment needs a name made of letters, digits and underscores, like `moment at_the_door`.",
          before_any_frame: "A moment names the frame the line before it ended on. No line of frames comes before " \
                            "this one. Put the moment after a line of frames.",
          named_already: "The tape already has a moment named %<name>s. A name must mean one frame. " \
                         "Give this moment a different name.",
        }.freeze
        private_constant :MOMENT_PROBLEMS

        def raise_unreadable_line!(number, advice)
          raise ArgumentError, "#{@from} cannot be read at line #{number}: #{@lines[number - 1].to_s.inspect}. #{advice}"
        end
      end
    end
  end
end
