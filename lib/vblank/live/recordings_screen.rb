# frozen_string_literal: true

module VBlank
  module Live
    # The screen of recordings: how it behaves, and where each box and word of it goes. It lists
    # the recordings (RecordingList), newest first, and Enter on one makes its video, or opens the
    # folder once the video is made. Nothing here knows about a window, so it is played in tests
    # with none; it is laid out for whatever width and height it is drawn at, and does not know
    # whether that is a window of its own or the game's (RecordingsWindow).
    #
    # A video goes on being made while the screen is shut: the window keeps one screen and calls
    # #tick as the game plays.
    class RecordingsScreen
      include MenuPainting

      BACKGROUND = [18, 18, 18, 255].freeze # Solid, so a game under the screen does not show through
      TITLE = "Recordings"
      BACK = "Back"
      HINT = "Enter or A: make the video, or open its folder. Esc or B: back."
      STOP_QUESTION = "Stop making this video?"
      MORE_HINT = "Up and down: read more."
      DIALOG_HINTS = { notice: "Press Enter, A, Esc or B.", retry: "Enter or A: try again. Esc or B: go back.",
                       stop: "Enter or A: stop. Esc or B: go on making it." }.freeze
      STATUS_WORDS = { ready: "Make video", made: "Video made", other_version: "Made on another version of the game",
                       damaged: "Damaged", recording: "Recording now", unread: "Reading", failed: "Video not made" }.freeze
      # Why a row's video cannot be made, said when it is chosen.
      REFUSALS = {
        other_version: "This recording was made on another version of the game, so its video cannot be made.",
        damaged: "This recording is damaged, so its video cannot be made.",
        recording: "This recording is still going on. Stop it first."
      }.freeze

      # A box of words over the list: +kind+ is :notice (words to read), :retry (why the video of
      # +path+ was not made) or :stop (whether to stop it).
      Dialog = Data.define(:kind, :text, :path)

      # +list+ is a RecordingList. +record_key+ is the name of the player's key that starts a
      # recording, nil for none. +start_video+ is called with a recording's path and gives a job
      # (VideoJob) or raises RecordingVideo::Failed; +open_folder+ is called to show the folder.
      # +videos+ is the window's VideoMaker.
      def initialize(list:, record_key:, start_video:, open_folder:, videos: VideoMaker.new)
        @list = list
        @record_key = record_key
        @start_video = start_video
        @open_folder = open_folder
        @videos = videos
        @dialog = nil
        @dialog_scroll = 0
        @drawn_size = nil
        @selected = @first = 0
        @open = false
        @rows_shown = 1
        @row_boxes = []
        @back_box = nil
      end

      def open? = @open

      # The words of the box over the list, or nil with none.
      def dialog_text = @dialog&.text

      # The path of the recording chosen, or nil with none.
      def chosen_path = @list.paths[@selected]

      # The width and height the screen was last drawn at, or nil before.
      attr_reader :drawn_size

      # Shows the screen, the folder's names read again, with the newest recording chosen.
      def open
        @list.refresh
        @open = true
        @selected = @first = 0
        @dialog = nil
      end

      def close = @open = false

      # One of :up, :down, :enter or :close.
      def press(key)
        return press_dialog(key) if @dialog

        case key
        when :up then select(@selected - 1)
        when :down then select(@selected + 1)
        when :enter then activate
        when :close then close
        end
      end

      # A click at +x+, +y+, in the pixels of the last drawing. A click on the row chosen already
      # does what Enter does; a click on another chooses it.
      def click(x, y)
        return @dialog = nil if @dialog
        return close if inside?(@back_box, x, y)

        at = @row_boxes.index { |box| inside?(box, x, y) } or return
        return activate if @first + at == @selected

        select(@first + at)
      end

      # The mouse wheel turned +steps+ rows, down being more.
      def wheel(steps)
        return @dialog_scroll += steps if @dialog

        @first = (@first + steps).clamp(0, last_first)
        @selected = @selected.clamp(@first, @first + @rows_shown - 1)
      end

      # A little work: reads one row in view that has not been read, and takes a finished video.
      # Gives whether anything changed.
      def tick
        finished = @videos.tick
        answer_finished(finished) if finished
        path = @open ? unread_in_view : nil
        return !finished.nil? unless path

        @list.read(path)
        true
      end

      # Whether #tick has more to do, so the window must come back without waiting for a button.
      def busy? = @videos.busy? || (@open && !unread_in_view.nil?)

      # Boxes and words for a screen +width+ by +height+ pixels at +density+, back to front.
      def drawing(width:, height:, density:)
        @drawn_size = [width, height]
        @out = []
        @density = density
        @font = Graphics::MenuFont.load
        @out << WindowMenu::Box.new(x: 0, y: 0, width: width, height: height, radius: 0, color: BACKGROUND)
        top = draw_title(width)
        @row_boxes = []
        if @dialog then draw_dialog(width, top, height)
        elsif @list.paths.empty? then draw_text_block(empty_words, width, top)
        else draw_rows(width, top, height)
        end
        @out
      end

      private

      def inside?(box, x, y) = box && x >= box[0] && x < box[0] + box[2] && y >= box[1] && y < box[1] + box[3]

      def press_dialog(key)
        dialog = @dialog
        case key
        when :up then @dialog_scroll -= 1
        when :down then @dialog_scroll += 1
        when :close then @dialog = nil
        when :enter
          @dialog = nil
          case dialog.kind
          when :retry then start(dialog.path)
          when :stop then @videos.stop
          end
        end
      end

      def show_dialog(kind, text, path = nil)
        @dialog = Dialog.new(kind: kind, text: text, path: path)
        @dialog_scroll = 0
      end

      # A video that has ended: the question about stopping it goes, and why it was not made is
      # shown where the screen is up.
      def answer_finished(finished)
        @dialog = nil if @dialog&.kind == :stop && @dialog.path == finished.path
        show_dialog(:retry, finished.outcome.words, finished.path) if @open && finished.outcome.state == :failed
      end

      def select(at)
        return if @list.paths.empty?

        @selected = at.clamp(0, @list.paths.size - 1)
        @first = @first.clamp(@selected - @rows_shown + 1, @selected).clamp(0, last_first)
      end

      def last_first = [@list.paths.size - @rows_shown, 0].max

      def unread_in_view
        @list.paths[@first, @rows_shown].to_a.find { |path| @list.row(path).nil? }
      end

      def activate
        path = @list.paths[@selected] or return
        return show_dialog(:stop, STOP_QUESTION, path) if @videos.making?(path)

        row = @list.row(path) || @list.read(path)
        return show_dialog(:notice, REFUSALS.fetch(row.status)) if REFUSALS.key?(row.status)
        return @open_folder.call if row.status == :made

        failure = @videos.failure(path)
        return show_dialog(:retry, failure, path) if failure

        start(path)
      end

      def start(path)
        @videos.start(path) { @start_video.call(path) }
      rescue RecordingVideo::Failed => e
        show_dialog(:notice, e.message)
      end

      def empty_words
        how = @record_key ? "Press #{@record_key} while you play to start one. Press it again to stop." : "Use Start recording in the menu."
        ["No recordings yet.", "", how]
      end

      # The bar along the top: the title, which recording is chosen, and Back. Gives how tall it is.
      def draw_title(width)
        bar = size(:bar)
        pad = size(:pad)
        add_box(0, 0, width, bar, 0, :bar)
        add_words_in_row(TITLE, pad, 0, bar, :text)
        wide = width_of(BACK) + (2 * pad)
        @back_box = [width - wide, 0, wide, bar]
        add_box(*@back_box, 0, :open)
        add_words_in_row(BACK, width - wide + pad, 0, bar, :text)
        place = "#{@selected + 1} of #{@list.paths.size}"
        x = width - wide - pad - width_of(place)
        add_words_in_row(place, x, 0, bar, :dim) if !@list.paths.empty? && x > (2 * pad) + width_of(TITLE)
        bar
      end

      def draw_text_block(texts, width, top)
        pad = size(:pad)
        lines = texts.flat_map { |text| text.empty? ? [""] : wrap_lines(text, width - (2 * pad)) }
        draw_lines_down(lines, pad, top + pad, :text)
      end

      def draw_lines_down(lines, x, y, color_name)
        lines.each_with_index do |line, at|
          add_words(line, x, y + (at * size(:status_line)), color_name) unless line.empty?
        end
      end

      # The words of the box, as much of them as fits above the words that say how to go on, which
      # are always in view; up and down move through the rest.
      def draw_dialog(width, top, height)
        pad = size(:pad)
        line = size(:status_line)
        room = width - (2 * pad)
        words = wrap_lines(@dialog.text, room)
        hint = wrap_lines(DIALOG_HINTS.fetch(@dialog.kind), room)
        hint += wrap_lines(MORE_HINT, room) if words.size > lines_above(top, height, hint.size)
        shown = lines_above(top, height, hint.size)
        @dialog_scroll = @dialog_scroll.clamp(0, [words.size - shown, 0].max)
        draw_lines_down(words[@dialog_scroll, shown], pad, top + pad, :text)
        foot = height - (hint.size * line) - pad
        add_box(pad, foot - (pad / 2), room, pixels(1), 0, :border)
        draw_lines_down(hint, pad, foot, :dim)
      end

      # How many lines of a box's words fit over +hint_lines+ lines of its hint.
      def lines_above(top, height, hint_lines)
        [(height - top - (3 * size(:pad)) - (hint_lines * size(:status_line))) / size(:status_line), 1].max
      end

      def draw_rows(width, top, height)
        pad = size(:pad)
        two_lines = width < one_line_width
        tall = two_lines ? 2 * size(:status_line) : size(:row)
        hint = wrap_lines(HINT, width - (2 * pad))
        foot = (hint.size * size(:status_line)) + pad
        foot = 0 if height - top - foot < 3 * tall
        @rows_shown = [(height - top - foot) / tall, 1].max
        select(@selected)
        @list.paths[@first, @rows_shown].each_with_index do |path, index|
          y = top + (index * tall)
          @row_boxes << [0, y, width, tall]
          add_box(pad / 2, y, width - pad, tall, size(:frame_corner), :chosen) if @first + index == @selected
          draw_row(path, pad, y, width - (2 * pad), two_lines, chosen: @first + index == @selected)
        end
        return if foot.zero?

        add_box(pad, height - foot, width - (2 * pad), pixels(1), 0, :border)
        hint.each_with_index { |line, at| add_words(line, pad, height - foot + (pad / 2) + (at * size(:status_line)), :dim) }
      end

      def one_line_width
        (2 * size(:pad)) + width_of("0000-00-00 00:00") + width_of("0:00:00") + width_of(STATUS_WORDS[:other_version]) +
          (2 * size(:label_gap))
      end

      def draw_row(path, x, y, wide, two_lines, chosen:)
        row = @list.row(path)
        line = two_lines ? size(:status_line) : size(:row)
        stamp = stamp_words(path, row)
        length = row&.seconds ? length_words(row.seconds) : ""
        status, color_name = status_words(path, row)
        color_name = :text if chosen && color_name == :dim
        after = x + width_of("0000-00-00 00:00") + size(:label_gap)
        stamp_room = two_lines ? wide - width_of(length) - size(:label_gap) : after - x - (size(:label_gap) / 2)
        add_words_in_row(fit(stamp, stamp_room), x, y, line, :text)
        add_words_in_row(length, two_lines ? x + wide - width_of(length) : after, y, line, chosen ? :text : :dim) unless length.empty?
        return add_words_in_row(status, x + wide - width_of(status), y, line, color_name) unless two_lines

        add_words_in_row(fit(status, wide), x, y + line, line, color_name)
      end

      def fit(words, room)
        return words if width_of(words) <= room

        words = words[0...-1] while words.length > 1 && width_of("#{words}...") > room
        "#{words}..."
      end

      def stamp_words(path, row)
        return row.made[0, 16] if row&.made

        name = RecordingList.shown_name(path)
        stamp = name[/\A\d{4}-\d\d-\d\d \d\d-\d\d/]
        stamp ? "#{stamp[0, 10]} #{stamp[11, 2]}:#{stamp[14, 2]}" : name
      end

      def length_words(seconds)
        minutes, rest = seconds.round.divmod(60)
        hours, minutes = minutes.divmod(60)
        hours.zero? ? format("%d:%02d", minutes, rest) : format("%d:%02d:%02d", hours, minutes, rest)
      end

      def status_words(path, row)
        return ["Making the video #{@videos.percent}%", :paused] if @videos.making?(path)

        status = row ? row.status : :unread
        status = :failed if status == :ready && @videos.failure(path)
        [STATUS_WORDS.fetch(status), %i[ready made].include?(status) ? :text : :dim]
      end
    end
  end
end
