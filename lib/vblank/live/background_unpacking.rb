# frozen_string_literal: true

module VBlank
  module Live
    # A shell's unpacking played away from the window. The unpacking is a game of its own built as
    # Ruby (Live::Shell), and played on the window's thread it can show a frame only when it waits
    # for one: a routine that works for a second between writes (a port rendering music) freezes
    # the window for that second. So it plays in a thread of its own instead, as fast as it goes,
    # and the window plays this in its place: a game that shows, each frame, the newest picture the
    # unpacking has drawn (its progress bar), and stops when the unpacking does.
    #
    # ### Why a thread and not a Ractor
    #
    # It played in a Ractor once, on another core. In Ruby 4.1.0-preview2 that took gigabytes: while
    # a second Ractor is alive, each first call of a method copies the whole call-cache table of its
    # class (vm_populate_cc and rb_vm_cc_table_dup in vm_insnhelper.c), so a routine calling
    # thousands of different methods made memory grow with the square of that number, and the
    # garbage was collected only when something called GC.start. A port's unpacking took 11 GB in
    # 30 seconds. A pure Ruby script of 12000 methods and no VBlank shows it:
    # +tools/ractor_call_cache_growth.rb+. On the window's own Ractor, with no second one alive,
    # the table is changed in place and the same game takes none. The window thread still has the
    # frame: PictureSender passes the processor to it after each picture.
    #
    # What the thread hands the window is pictures, at most one a frame (PictureSender), and at the
    # end what the shell keeps (Outcome). Closing the window closes the queue they come by, and the
    # unpacking stops at its next frame and keeps nothing.
    #
    # It answers what Live::Session asks of a game (LiveGame's #play and the rest), so the window
    # plays it as it plays anything else: uncapped, since the pace is this loop's own, a picture
    # each time the unpacking sends one or a frame's time goes by without one.
    class BackgroundUnpacking
      # What the unpacking left once it stopped itself: +finished+ and +fault_kind+, the unpacking's
      # two numbers a shell checks, and +bytes+, the pack's bytes as a String.
      Outcome = Data.define(:finished, :fault_kind, :bytes)

      # The unpacking's size and pace, sent once its game is made.
      Facts = Data.define(:width, :height, :sound_rate, :frame_seconds)

      # Ruby's sound for a frame with nothing to hear: the unpacking makes none worth handing on.
      SILENCE = [].freeze

      # +source+ is the unpacking as Ruby (Backends::Ruby#live_source), +copy+ the copy's bytes,
      # and +names+ the unpacking's names a shell reads (ShellFacts::UnpackingNames). The thread
      # starts here, and this waits for its game to be made.
      def initialize(source, copy, names)
        @inbox = Thread::Queue.new
        @thread = start_thread(source, copy, names)
        @outcome = nil
        message = next_message(nil)
        if message in [:facts, Facts => facts]
          @facts = facts
        else
          collect_outcome # raises what stopped the unpacking's game being made
          raise ArgumentError, "the unpacking stopped before it began"
        end
      end

      def width = @facts.width
      def height = @facts.height
      def sound_rate = @facts.sound_rate
      def frame_seconds = @facts.frame_seconds

      # The unpacking seats no players, 0 as for a game that names none: it is played with no
      # buttons (PictureSender), so a window seats every gamepad as player 1 while it shows.
      def seats = 0

      # The unpacking keeps no save memory.
      def save_size = 0
      def save_file_due? = false
      def save_unwritten? = false

      # What the unpacking left (Outcome), once #play has given back a picture.
      attr_reader :outcome

      # Shows +player+ the unpacking's newest picture each frame, until the unpacking stops, when
      # it gives back the last picture, or the player stops it, when it gives back nil.
      #
      # A stopped unpacking ends at its next frame, not at once: the routine is checked only where
      # it waits for a frame. Until then it works on, and what it makes is thrown away.
      def play(player, match_seed: nil, local_player: nil) # rubocop:disable Lint/UnusedMethodArgument -- what Session hands a game
        shown = Array.new(width * height, 0)
        loop do
          case next_message(frame_seconds)
          in [:picture, pixels] then shown = pixels
          in [:done, nil]
            collect_outcome
            return shown
          in [:done, last]
            # Shown once, as the unpacking showed it before it stopped (a full bar).
            player.buttons_after(last, SILENCE, SILENCE)
            collect_outcome
            return last
          in nil then nil
          end
          return nil if player.buttons_after(shown, SILENCE, SILENCE).nil?
        end
      ensure
        stop_receiving
      end

      private

      # The unpacking's game, made and played in a thread, sending its facts, then its pictures,
      # then :done to +@inbox+; its value is the Outcome, or nil when the window stopped it.
      def start_thread(source, copy, names)
        inbox = @inbox
        thread = Thread.new do
          last = nil # the picture the unpacking stopped on, sent with :done, since PictureSender may have skipped it
          game = IR::Backends::Ruby::LiveGame.new(source).hand_file(copy)
          inbox << [:facts, Facts.new(width: game.width, height: game.height, sound_rate: game.sound_rate,
                                      frame_seconds: game.frame_seconds)]
          last = game.play(PictureSender.new(inbox, game.frame_seconds))
          unless last.nil?
            # A list of bytes is read back as its String: as numbers, a pack of tens of
            # megabytes took seconds to read and pack again, and many times its size.
            state = game.state(byte_lists_packed: true)
            Outcome.new(finished: state.vars.fetch(names.finished), fault_kind: state.vars.fetch(names.fault_kind),
                        bytes: state.lists.fetch(names.bytes).b)
          end
        ensure
          begin
            inbox << [:done, last]
          rescue ClosedQueueError
            nil # the window stopped listening
          end
        end
        thread.report_on_exception = false # collect_outcome raises it where the window plays
        # A thread works for 100 ms before another gets the processor, a routine that works between
        # frames would show the window about ten frames a second; at -3 its turns are an eighth
        # as long (Ruby shifts the turn's length by the priority).
        thread.priority = -3
        thread
      end

      # The window stops listening, once: the queue is closed, so the unpacking's next picture
      # finds it closed and stops the unpacking. What is in it can still be taken.
      def stop_receiving
        @inbox.close
      end

      # The newest message waiting, waiting up to +seconds+ for one (nil: as long as it takes); nil
      # when none came. Older pictures are passed over; :facts and :done never are, and nothing
      # comes after :done.
      def next_message(seconds)
        message = @inbox.pop(timeout: seconds)
        message = @inbox.pop while (message in [:picture, _]) && !@inbox.empty?
        message
      end

      # The unpacking stopped itself: its Outcome kept, or the error it stopped with raised as it
      # was (also where its game could not be made, before any picture), its class, words and
      # backtrace from the thread.
      def collect_outcome
        @outcome = @thread.value
      ensure
        stop_receiving
      end

      # Who plays the unpacking in its thread: it holds no buttons, and sends the window the picture
      # at most once every +seconds+, which is all a window can show; the rest of the unpacking's
      # frames are played as fast as they come. Once the window has closed the queue, it stops the
      # play.
      # It asks for the picture only on a frame it sends one, and never for sound, so the runtime
      # builds neither on the other frames (LiveGame says how it is asked).
      class PictureSender
        NO_BUTTONS = [].freeze

        def initialize(inbox, seconds)
          @inbox = inbox
          @seconds = seconds
          @sent_at = nil
        end

        def take_state_request = nil
        def sound_wanted? = false
        def picture_wanted? = @sent_at.nil? || now - @sent_at >= @seconds

        # +pixels+ is the picture where #picture_wanted? asked for it, else nil. It is sent as a
        # copy, since the game goes on drawing into its own, and the window's thread is handed the
        # processor so that it shows the picture at once, not after the thread's turn is up.
        def buttons_after(pixels, _left, _right)
          if pixels
            @inbox << [:picture, pixels.dup]
            @sent_at = now
            Thread.pass
          end
          NO_BUTTONS
        rescue ClosedQueueError
          nil
        end

        private

        def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
