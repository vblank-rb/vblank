# frozen_string_literal: true

module VBlank
  module Playthroughs
    class Comparison
      # Two cartridges lined up by the game's own passes, asked for with `by_passes:`.
      #
      # What a pass is. A game runs one loop over and over: read the buttons, move everything,
      # draw. One run of it is a pass. Most passes take one frame, but a pass with a lot to do
      # takes two or three, and then the screen shows the same pass for that many frames. An
      # original game does this now and then; a port of it may do it on other passes, or never.
      # Frame by frame such a pair is out of step from the first slow pass, and nothing after it
      # is like with like. `frames_in_a_row:` only forgives a difference for a few frames, which
      # is not the same thing.
      #
      # So each cartridge reports its own count of passes, read after every frame, the way a reading
      # is read (see Readings): a variable's name, a block handed the running cartridge, or one
      # of those for each. `true` is the game loop's own count, which a cartridge built here keeps
      # (Diagnostics::Verifier#passes). An original keeps a counter somewhere in its memory, and a
      # block reads it by its address. A counter kept in a byte comes back round to nought, and
      # `pass_count_wraps_at: 256` counts it on past that, on both cartridges.
      #
      # How the two are played. The first cartridge plays the tape frame by frame, as it always
      # does. A frame on which its count shows a pass it has not shown before is that pass's
      # first frame; the other frames of a slow pass are not looked at. The second cartridge is
      # then played on until its own count shows that pass too, and the two are compared there,
      # each on the first frame it showed it. The second is held, on each frame it plays, the
      # buttons the first held on the frame it showed that pass, so a press lands on the same
      # pass on both, wherever it lands in frames. A game that reads its buttons once a pass never
      # reads what the first is held on the later frames of a slow pass, and the second is not
      # given it either: a press of one frame that falls there reaches neither game. A game that
      # reads them every frame does read it, and with `reads_buttons_every_frame: true` the second
      # is given every frame's buttons in turn (see LinedUp, the buttons).
      #
      # At the end of each pass, asked for with `passes_compared_at: :end`. A slow pass's count can go
      # up before the pass's work is done: an original counts the pass at the top of its loop, then
      # runs over the frame. On the first frame that shows the pass, that cartridge is half way
      # through it, and a port that finished the pass in one frame is reported as different. At the
      # end, each pass is compared once the cartridge has gone on to a later one: its readings as they
      # were on the last frame that showed the pass, and its picture on the frame after that one,
      # since a frame is drawn from the numbers of the frame before. The first cartridge's frame of a
      # drift there is the frame of the picture. The last pass the tape shows has no end on it and is
      # not compared: a tape that is to compare it plays a frame past it. The buttons are given as at
      # the start (see LinedUp, the buttons).
      #
      # After a lead-in (`lead_ins:`), comparing starts on the first cartridge's pass as its lead-in
      # left it, and the second is played on to that pass, from its own lead-in's end or from
      # power-on. One that runs late on frames the other does not is passes behind after a lead-in of
      # the same frames, and no pass of either is left out between them. The pass the first is part
      # way through is not compared, since its first frame is behind it: comparing starts at the next
      # pass. At the end of each pass it is compared, since its end is still ahead. A second whose
      # lead-in left it past that pass is refused (SecondAheadAfterLeadIns): lead it in for fewer
      # frames, or not at all (see LinedUp#start_after_lead_ins!).
      #
      # A count that comes back round is told from one the game sets back (a new game) only by
      # `pass_count_wraps_at:`: with it, any fall is a lap; without it, a fall is an error.
      # Two counts that never show the same pass compare nothing, and that is an error too.
      #
      # A pass that one of them does not show — its count goes past it in one frame — is passed
      # over, and is not looked at, the way a frame `ignoring_frames:` leaves out is not.
      # `frames_in_a_row:` counts the passes the first shows, and frame numbers in the other
      # settings (`ignoring_frames:`, a part of the screen for a stretch of frames) are the first
      # cartridge's frames.
      #
      # +way+ is the count as `by_passes:` was written, and +wraps_at+ is `pass_count_wraps_at:`,
      # or nil for a count that never comes round.
      class Passes
        # The name the count is read under, as a reading. A comparison's own readings can never
        # have it, since none can be called this.
        COUNT = :pass

        # What a reading of the game loop's own count calls on the running cartridge.
        GameLoopCount = Data.define do
          def call(game) = game.passes
        end
        private_constant :GameLoopCount

        SIDES = %w[first second].freeze
        private_constant :SIDES

        # Where in each pass the two can be compared (`passes_compared_at:`): on the first frame
        # that shows it, or at its end (see at the end of each pass above).
        PLACES_IN_PASS = %i[start end].freeze
        private_constant :PLACES_IN_PASS

        # The count of +by_passes+, or nil for a comparison frame by frame. +every_frame+ is
        # `reads_buttons_every_frame:` (see LinedUp, the buttons), and +compared_at+ is
        # `passes_compared_at:`, nil for the first frame of each pass.
        def self.from(by_passes, wraps_at, every_frame: false, compared_at: nil)
          if by_passes.nil?
            given = { "`pass_count_wraps_at:`" => wraps_at, "`reads_buttons_every_frame:`" => every_frame,
                      "`passes_compared_at:`" => compared_at }.select { |_name, value| value }.keys.first
            return nil unless given

            raise ArgumentError, "#{given} was given, and `by_passes:` was not. It is a setting of a comparison lined up " \
                                 "by the game's passes. Give `by_passes:` too, or remove #{given}."
          end

          new(by_passes, wraps_at, every_frame, compared_at || :start)
        end

        def initialize(way, wraps_at, every_frame, compared_at)
          refuse_malformed_way!(way)
          refuse_unusable_wrap!(wraps_at)
          refuse_unknown_compared_at!(compared_at)
          ways = way.is_a?(Array) ? way : [way, way]
          @game_loop_sides = ways.each_index.select { |side| ways[side] == true }
          @reading = Readings.new(COUNT => ways.map { |one| one == true ? GameLoopCount.new : one })
          @wraps_at = wraps_at
          refuse_unusable_every_frame!(every_frame)
          @every_frame = every_frame
          @at_end = compared_at == :end
        end

        # Whether the cartridge on +side+ (0 or 1) is read by the game loop's own count, which
        # the reader of an Advance cartridge has to be told to keep before it is switched on.
        def game_loop_count?(side) = @game_loop_sides.include?(side)

        # The count is looked at on the two cartridges before a frame is played: a variable they
        # do not have, and the game loop's count on a cartridge that was not built here.
        def refuse_unreadable_on!(cartridges)
          @reading.refuse_unreadable_on!(cartridges)
          @game_loop_sides.each do |side|
            next if cartridges[side].built

            raise ArgumentError, "`by_passes:` reads the game loop's own count from the #{SIDES[side]} cartridge. That " \
                                 "cartridge was not built here, so it does not keep that count. Give that cartridge a " \
                                 "block that reads its own counter by its address: `->(game) { game.mem8(address) }`."
          end
        end

        # The two running cartridges, lined up.
        # (A pass is counted by the game, so +_part+, the part of the screen looked at, has
        # nothing to say about it.)
        def lined_up_on(first, second, _part)
          LinedUp.new(Count.new(@reading, 0, @wraps_at, first), Count.new(@reading, 1, @wraps_at, second), passes: true,
                                                                                                  every_frame: @every_frame,
                                                                                                  at_end: @at_end)
        end

        # The setting's name, for an error about settings it cannot be used with.
        def setting_name = "`by_passes:`"

        private def refuse_unusable_every_frame!(every_frame)
          return if [true, false, nil].include?(every_frame) || every_frame.respond_to?(:call)

          raise ArgumentError, "`reads_buttons_every_frame:` was #{every_frame.inspect}. It must be `true`, or a block that " \
                               "is given the first cartridge and answers whether the frame it just played read the buttons."
        end

        # Whether a comparison lined up this way can start after a frame of its tape (`starting_after:`):
        # each cartridge's count at the start is read off the console put there.
        def starts_after_a_frame? = true

        # One cartridge's count of passes as it plays, counted on past each wrap so that a later
        # pass is always a bigger number. +side+ is 0 for the first cartridge and 1 for the second.
        class Count
          def initialize(reading, side, wraps_at, game)
            @reading = reading
            @side = side
            @wraps_at = wraps_at
            @game = game
            @last = nil
            @laps = 0
            @current = nil
          end

          # The pass the cartridge showed after the last frame read, or nil before any was.
          def current_step = @current

          # What it counts, for a message: "passes".
          def counted_words = "passes"

          # The pass the cartridge shows after the frame it has just played, read off it and
          # counted on past a wrap since the frame before. It is read once after every frame
          # the cartridge plays, so no wrap is missed.
          def read_after_frame!
            raw = @reading.values_from(@game, @side).fetch(COUNT)
            refuse_count_not_whole!(raw)
            raw %= @wraps_at if @wraps_at
            if @last && raw < @last
              refuse_fallen_count!(raw)
              @laps += @wraps_at
            end
            @last = raw
            @current = raw + @laps
          end

          # The count as the cartridge last showed it, before it was counted on past any wrap: the
          # number a person reading the game's own counter sees.
          def count_as_read = @last

          # Whether the frame just played read the buttons, as +reads_on+ answers when it is given the
          # running cartridge.
          def reads_buttons_on_last_frame?(reads_on) = reads_on.call(@game)

          # This count, read once, put in the same lap as +pass+, the other cartridge's count read at
          # the same point, and answered. Each count is counted on from its own first reading, so
          # two counts that wrap can read 250 and 3 when the second is 9 passes ahead. Of the passes
          # this one can be, a whole number of laps apart, it is the one nearer to +pass+: ahead of
          # it by less than half a lap, or behind it by less than half. A count exactly half a lap
          # away is taken as ahead, which is refused, and not as behind, which would compare passes
          # half a lap apart. A count that never wraps is answered as read.
          def count_in_lap_of!(pass)
            return @current unless @wraps_at

            ahead = (@current - pass) % @wraps_at
            ahead -= @wraps_at if ahead * 2 > @wraps_at
            @laps += pass + ahead - @current
            @current = pass + ahead
          end

          # Play the cartridge one frame, holding +keys+, and read the pass it shows after it.
          def step_and_read!(keys)
            @game.step(1, keys: keys)
            read_after_frame!
          end

          # Play the cartridge one frame, holding +crossing+ if that frame takes its count past
          # +step+ and +keys+ if it does not. Only the frame that goes past the pass is where its
          # game reads the buttons for the next pass, so that frame alone is given the press. Which
          # frame that is shows only once it is played, so a frame played with +keys+ that went
          # past +step+ is taken back (Verifier#try_frame) and played again holding +crossing+.
          def step_giving_press_on_pass_end!(keys, crossing, step)
            return step_and_read!(keys) if keys == crossing

            counted = [@last, @laps, @current]
            kept = @game.try_frame(keys: keys) do
              read_after_frame!
              @current <= step
            end
            return if kept

            @last, @laps, @current = counted
            step_and_read!(crossing)
          end

          # +past+ marks that the first went past +wanted+ (each pass compared at its end), and the
          # second had to go past it too.
          def refuse_stood_still!(wanted, past: false)
            first_did = past ? "went past pass #{wanted}" : "showed pass #{wanted}"
            raise PassNotReached, "The second cartridge's count of passes stopped at #{@current}, and the first cartridge " \
                                  "#{first_did}. The count did not move in #{LinedUp::MOST_FRAMES_STILL} frames, " \
                                  "so the comparison stopped. The second game ended there, or its count does not move on " \
                                  "that stretch. Make the tape end sooner, or count something that goes on moving there."
          end

          private

          def which = SIDES[@side]

          def refuse_count_not_whole!(raw)
            return if raw.is_a?(Integer)

            raise ReadingFailed, "`by_passes:` read #{raw.inspect} from the #{which} cartridge as its count of passes. A " \
                                 "count of passes must be a whole number."
          end

          def refuse_fallen_count!(raw)
            return if @wraps_at

            raise PassCountFell, "The #{which} cartridge's count of passes went back from #{@last} to #{raw}. A count of " \
                                 "passes must go up. If the count comes back round to nought, give the number it comes " \
                                 "round at, like `pass_count_wraps_at: 256` for a count kept in a byte."
          end
        end
        private_constant :Count

        private

        def refuse_malformed_way!(way)
          return if way_to_count?(way) || (way.is_a?(Array) && way.size == 2 && way.all? { |one| way_to_count?(one) })

          raise ArgumentError, "`by_passes:` was #{way.inspect}. That is not a way to count passes. It can be `true`, for " \
                               "the game loop's own count on a cartridge built here. It can be the name of a variable, or a " \
                               "block that is given the running cartridge. It can be a list of two of those, one for each " \
                               "cartridge. Write it like `by_passes: [:passes, ->(game) { game.mem8(0xFF9B) }]`."
        end

        def way_to_count?(way) = way == true || way.is_a?(Symbol) || way.respond_to?(:call)

        def refuse_unknown_compared_at!(compared_at)
          return if PLACES_IN_PASS.include?(compared_at)

          raise ArgumentError, "`passes_compared_at:` was #{compared_at.inspect}. It must be `:start` or `:end`. `:start` " \
                               "compares each pass on the first frame that shows it. `:end` compares the readings on the " \
                               "last frame that shows it, and the picture on the frame after that."
        end

        def refuse_unusable_wrap!(wraps_at)
          return if wraps_at.nil? || (wraps_at.is_a?(Integer) && wraps_at > 1)

          raise ArgumentError, "`pass_count_wraps_at:` was #{wraps_at.inspect}. It must be a whole number above 1. It is " \
                               "the number a count of passes comes back round to nought at, like 256 for a count kept in a byte."
        end
      end
      private_constant :Passes

      # A count of passes that went down, on a cartridge `by_passes:` lines up, where nothing set where
      # it comes back round. The message says which cartridge and how to set where it wraps.
      class PassCountFell < StandardError; end

      # The second cartridge never showed a pass the first did: its count stood still for a minute
      # of frames short of it, or it showed none of the first's passes at all. The message says
      # which pass and where the count was.
      class PassNotReached < StandardError; end

      # The second cartridge's lead-in left it past the first's pass, where the comparison starts:
      # its passes before that one could not be compared with the first's. The message names both
      # passes and how to lead the second in less far.
      class SecondAheadAfterLeadIns < StandardError; end
    end
  end
end
